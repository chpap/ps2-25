//
// LS74 regression: clocking, preset, clear, and the two feedback circuits that
// sheet 4 of the 5150 system board builds from it.
//
//   iverilog -g2012 -o /tmp/ls74_tb.vvp ls74_tb.sv ../ls74.sv ../ls175.sv && vvp /tmp/ls74_tb.vvp
//

`timescale 1ns/1ps

module ls74_tb;

    logic   clock = 1'b0;
    logic   pr_n = 1'b1;
    logic   clr_n = 1'b1;
    logic   clk = 1'b1;
    logic   d = 1'b0;
    wire    q, q_n;

    always #5 clock = ~clock;

    ls74 dut (.*);

    //
    // Sheet 4, U67: q_n feeds its own preset, so once set only clear resets it
    //
    logic   hold_clr_n = 1'b0;
    logic   hold_clk = 1'b0;
    logic   hold_d = 1'b0;
    wire    hold_q, hold_q_n;

    ls74 hold (.clock(clock), .pr_n(hold_q_n), .clr_n(hold_clr_n), .clk(hold_clk),
               .d(hold_d), .q(hold_q), .q_n(hold_q_n));

    //
    // Sheet 4, wait generator: a bus command sets the LS74, and the LS175 stage
    // after it clears it one cpu_clk later. channel_ready low holds it set.
    //
    logic       channel_ready = 1'b1;
    logic       command = 1'b0;
    logic       cpu_clk = 1'b0;
    logic       system_reset_n = 1'b0;
    wire        waiting, waiting_n;
    wire [3:0]  stage, stage_n;

    ls74 wait_ff (.clock(clock), .pr_n(channel_ready), .clr_n(stage_n[2]), .clk(command),
                  .d(1'b1), .q(waiting), .q_n(waiting_n));
    ls175 stages (.clock(clock), .clr_n(system_reset_n), .clk(cpu_clk),
                  .d({1'b0, waiting, 2'b00}), .q(stage), .q_n(stage_n));

    integer errors = 0;

    task automatic check(input logic [1:0] actual, input logic [1:0] expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %b, got %b", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    task automatic settle; repeat (4) @(negedge clock); endtask

    // One clk pulse with d changing on the very edge that raises clk
    task automatic pulse(input logic value);
        @(posedge clock);
        clk <= 1'b0;
        d   <= value;
        repeat (2) @(posedge clock);
        clk <= 1'b1;
        d   <= ~value;
        repeat (2) @(negedge clock);
    endtask

    task automatic hold_pulse(input logic value);
        @(negedge clock) hold_d = value;
        settle; hold_clk = 1'b1;
        settle; hold_clk = 1'b0;
        settle;
    endtask

    task automatic cpu_pulse;
        @(negedge clock) cpu_clk = 1'b1;
        settle; cpu_clk = 1'b0;
        settle;
    endtask

    initial begin
        repeat (3) @(negedge clock);
        check({q, q_n}, 2'bxx, "clk high at power-up is not an edge");

        for (int i = 0; i < 8; i++) begin
            pulse(i[0] ^ i[1]);
            check({q, q_n}, {i[0] ^ i[1], ~(i[0] ^ i[1])}, "takes d from before the edge");
            settle;
            check({q, q_n}, {i[0] ^ i[1], ~(i[0] ^ i[1])}, "holds while clk stays high");
            clk = 1'b0;
            settle;
            check({q, q_n}, {i[0] ^ i[1], ~(i[0] ^ i[1])}, "falling edge does nothing");
        end

        // Preset and clear, without and against a clk edge
        pr_n = 1'b0; @(negedge clock); check({q, q_n}, 2'b10, "preset");
        pulse(1'b0);                   check({q, q_n}, 2'b10, "preset wins over clk");
        pr_n = 1'b1; settle;           check({q, q_n}, 2'b10, "preset released");
        clr_n = 1'b0; @(negedge clock); check({q, q_n}, 2'b01, "clear");
        pulse(1'b1);                   check({q, q_n}, 2'b01, "clear wins over clk");
        clr_n = 1'b1; settle;          check({q, q_n}, 2'b01, "clear released");

        // Both at once
        {pr_n, clr_n} = 2'b00; settle; check({q, q_n}, 2'b11, "both outputs high");
        pr_n = 1'b1; settle;           check({q, q_n}, 2'b01, "preset released first");
        {pr_n, clr_n} = 2'b00; settle;
        clr_n = 1'b1; settle;          check({q, q_n}, 2'b10, "clear released first");
        {pr_n, clr_n} = 2'b00; settle;
        {pr_n, clr_n} = 2'b11; settle; check({q, q_n}, 2'b10, "released together, complementary again");

        // U67
        settle;                        check({hold_q, hold_q_n}, 2'b01, "hold: cleared");
        hold_clr_n = 1'b1;
        hold_pulse(1'b0);              check({hold_q, hold_q_n}, 2'b01, "hold: d low keeps it clear");
        hold_pulse(1'b1);              check({hold_q, hold_q_n}, 2'b10, "hold: set");
        hold_pulse(1'b0);              check({hold_q, hold_q_n}, 2'b10, "hold: stays set with d low");
        hold_clr_n = 1'b0; settle;     check({hold_q, hold_q_n}, 2'b01, "hold: only clear resets it");

        // Wait generator: one wait per command
        cpu_pulse;
        system_reset_n = 1'b1;
        channel_ready = 1'b0; settle; channel_ready = 1'b1;
        repeat (3) cpu_pulse;          check({waiting, waiting_n}, 2'b01, "wait: idle");
        command = 1'b1; settle;        check({waiting, waiting_n}, 2'b10, "wait: command starts a wait");
        cpu_pulse;                     check({waiting, waiting_n}, 2'b01, "wait: ends after one cpu_clk");
        repeat (3) cpu_pulse;          check({waiting, waiting_n}, 2'b01, "wait: only one per command");
        command = 1'b0; settle;

        // channel_ready stretches it
        command = 1'b1; settle;
        channel_ready = 1'b0; settle;
        repeat (4) begin
            cpu_pulse;                 check({1'b0, waiting}, 2'b01, "wait: held while channel_ready is low");
        end
        channel_ready = 1'b1; settle;
        cpu_pulse;                     check({waiting, waiting_n}, 2'b01, "wait: ends after channel_ready");

        if (errors == 0)
            $display("PASS: LS74 clocks, presets, clears and works in the sheet 4 loops");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
