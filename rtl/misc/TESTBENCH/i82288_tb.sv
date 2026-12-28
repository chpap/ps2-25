//
// 82288 regression: every cycle type, wait states, CMDLY, CENL, CEN.
//
//   iverilog -g2012 -o /tmp/i82288_tb.vvp i82288_tb.sv ../i82288.sv && vvp /tmp/i82288_tb.vvp
//

`timescale 1ns/1ps

module i82288_tb;

    logic   clock = 1'b0;
    logic   s0_n = 1'b1;
    logic   s1_n = 1'b1;
    logic   m_io = 1'b1;
    logic   ready_n = 1'b1;
    logic   cenl = 1'b1;
    logic   cen = 1'b1;
    logic   cmdly = 1'b0;
    wire    mrdc_n, mwtc_n, iorc_n, iowc_n, inta_n, ale, den, dt_r, mce;

    i82288 dut (.*);

    always #25 clock = ~clock;

    integer errors = 0;
    string  name;

    task automatic check(input integer actual, input integer expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s: %s - expected %b, got %b", name, what, expected, actual);
            errors = errors + 1;
        end
    endtask

    wire [4:0] commands = ~{inta_n, iorc_n, iowc_n, mrdc_n, mwtc_n};

    // Steps through a bus cycle one CLK at a time. `delay` is how many periods CMDLY
    // holds the command back.
    task automatic cycle(input logic [2:0] status, input logic [4:0] command,
                         input integer waits, input integer delay);
        logic   write;
        logic   none;
        integer phase;
        write = (status[1:0] == 2'b10);
        none  = (command == 5'b00000);

        {m_io, s1_n, s0_n} = status;                    // Ts phase 1
        #1 check(ale, 0, "ALE waits for phase 2");
        @(posedge clock) #1;                            // Ts phase 2
        check(ale, 1, "ALE in phase 2 of Ts");
        check(commands, 0, "no command in Ts");
        check(dt_r, write, "DT/R#");
        check(den, write, "DEN in Ts only for a write");
        check(mce, status == 3'b000, "MCE in Ts of an INTA cycle");
        cmdly = (delay > 0);
        @(posedge clock) #1 {s1_n, s0_n} = 2'b11;       // Tc phase 1
        for (phase = 0; phase < 2 * (waits + 1); phase++) begin
            cmdly   = (delay > phase + 1);
            ready_n = ~(phase == 2 * waits + 1);
            check(ale, 0, "ALE is over in Tc");
            check(commands, (phase >= delay) ? command : 5'd0, "command");
            check(den, !none, "DEN in Tc");
            @(posedge clock) #1;
        end
        ready_n = 1'b1;
        check(commands, 0, "command ends with the cycle");
        check(den, 0, "DEN ends with the cycle");
        repeat (2) @(posedge clock);
        #1;
    endtask

    initial begin
        repeat (2) @(posedge clock);
        #1;
        for (int waits = 0; waits < 3; waits++)
            for (int delay = 0; delay < 2 * waits + 2; delay++) begin
                name = "INTA";          cycle(3'b000, 5'b10000, waits, delay);
                name = "I/O read";      cycle(3'b001, 5'b01000, waits, delay);
                name = "I/O write";     cycle(3'b010, 5'b00100, waits, delay);
                name = "halt";          cycle(3'b100, 5'b00000, waits, delay);
                name = "memory read";   cycle(3'b101, 5'b00010, waits, delay);
                name = "memory write";  cycle(3'b110, 5'b00001, waits, delay);
            end

        // Not selected
        name = "CENL low";
        cenl = 1'b0;
        {m_io, s1_n, s0_n} = 3'b110;
        @(posedge clock) #1 check(ale, 1, "ALE does not need CENL");
        @(posedge clock) #1 {s1_n, s0_n} = 2'b11;
        repeat (3) begin
            check(commands, 0, "no command");
            check(den, 0, "no DEN");
            @(posedge clock) #1;
        end
        ready_n = 1'b0;
        repeat (2) @(posedge clock);
        #1 ready_n = 1'b1;
        cenl = 1'b1;

        // CEN acts at once
        name = "CEN";
        {m_io, s1_n, s0_n} = 3'b101;
        repeat (2) @(posedge clock);
        #1 {s1_n, s0_n} = 2'b11;
        check(commands, 5'b00010, "command on");
        cen = 1'b0;
        #1 check(commands, 0, "command off");
        check(den, 0, "DEN off");
        cen = 1'b1;
        #1 check(commands, 5'b00010, "command back");

        if (errors == 0)
            $display("PASS: 82288 commands, ALE, DEN, CMDLY, CENL and CEN");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
