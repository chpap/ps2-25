//
// LS175 regression: clocking, hold, clear, chained stages.
//
//   iverilog -g2012 -o /tmp/ls175_tb.vvp ls175_tb.sv ../ls175.sv && vvp /tmp/ls175_tb.vvp
//

`timescale 1ns/1ps

module ls175_tb;

    localparam int WIDTH = 4;

    logic               clock = 1'b0;
    logic               clr_n = 1'b1;
    logic               clk = 1'b1;
    logic   [WIDTH-1:0] d = '0;
    wire    [WIDTH-1:0] q;
    wire    [WIDTH-1:0] q_n;

    always #5 clock = ~clock;

    ls175 dut (.*);

    // Wired as a shift register: each output feeds the next input
    logic               serial = 1'b0;
    wire    [WIDTH-1:0] chain;
    ls175 shifter (.clock(clock), .clr_n(clr_n), .clk(clk),
                   .d({chain[WIDTH-2:0], serial}), .q(chain), .q_n());

    integer errors = 0;

    task automatic check(input logic [WIDTH-1:0] actual, input logic [WIDTH-1:0] expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %b, got %b", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    task automatic check_q(input logic [WIDTH-1:0] expected, input string what);
        check(q, expected, what);
        check(q_n, ~expected, {what, " (q_n)"});
    endtask

    // One clk pulse with d changing on the very edge that raises clk
    task automatic pulse(input logic [WIDTH-1:0] value);
        @(posedge clock);
        clk <= 1'b0;
        d   <= value;
        repeat (2) @(posedge clock);
        clk <= 1'b1;
        d   <= ~value;
        repeat (2) @(negedge clock);
    endtask

    logic [WIDTH-1:0] pattern = 4'b1011;

    initial begin
        repeat (3) @(negedge clock);
        check(q, 'x, "clk high at power-up is not an edge");

        for (int i = 0; i < (1 << WIDTH); i++) begin
            pulse(i[WIDTH-1:0]);
            check_q(i[WIDTH-1:0], "takes d from before the edge");
            repeat (3) @(negedge clock);
            check_q(i[WIDTH-1:0], "holds while clk stays high");
            clk = 1'b0;
            repeat (3) @(negedge clock);
            check_q(i[WIDTH-1:0], "falling edge does nothing");
        end

        // Clear needs no clk edge, and wins over one
        pulse('1);
        check_q('1, "all ones");
        clr_n = 1'b0;
        @(negedge clock);
        check_q('0, "clear without a clk edge");
        pulse('1);
        check_q('0, "clear wins over clk");
        clr_n = 1'b1;
        repeat (3) @(negedge clock);
        check_q('0, "releasing clear with clk high is not an edge");
        check(chain, '0, "chain cleared");

        // Chained stages move one place per edge
        for (int i = WIDTH - 1; i >= 0; i--) begin
            serial = pattern[i];
            pulse('0);
            check(chain, pattern >> i, "shift register moves one stage per edge");
        end

        if (errors == 0)
            $display("PASS: LS175 clocks, holds, clears and chains");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
