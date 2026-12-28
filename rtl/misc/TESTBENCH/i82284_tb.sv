//
// 82284 regression: RESET, phase of PCLK, SRDY# and ARDY#.
//
//   iverilog -g2012 -o /tmp/i82284_tb.vvp i82284_tb.sv ../i82284.sv && vvp /tmp/i82284_tb.vvp
//

`timescale 1ns/1ps

module i82284_tb;

    logic   clock = 1'b0;
    logic   res_n = 1'b0;
    logic   s0_n = 1'b1;
    logic   s1_n = 1'b1;
    logic   srdy_n = 1'b1;
    logic   srdyen_n = 1'b0;
    logic   ardy_n = 1'b1;
    logic   ardyen_n = 1'b0;
    wire    reset, ready_n, pclk;

    i82284 dut (.*);

    always #25 clock = ~clock;

    integer errors = 0;

    task automatic check(input integer actual, input integer expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %0d, got %0d", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    // Runs a bus cycle, with ready from Tc number `waits` on. Inputs change right
    // after a rising edge. Returns the number of Tcs.
    task automatic cycle(input integer waits, input logic use_ardy, input logic enable, output integer tcs);
        logic done;
        s1_n = 1'b0;                                    // Ts phase 1
        @(posedge clock) #1 check(pclk, 1, "pclk is high in phase 2 of Ts");
        @(posedge clock) #1 s1_n = 1'b1;                // Tc phase 1
        srdyen_n = ~enable;
        ardyen_n = ~enable;
        tcs = 0;
        done = 1'b0;
        while (!done) begin
            check(pclk, 0, "pclk is low in phase 1 of Tc");
            check(ready_n, 1, "not ready in phase 1");
            if (tcs >= waits) begin
                if (use_ardy) ardy_n = 1'b0; else srdy_n = 1'b0;
            end
            tcs = tcs + 1;
            @(posedge clock) #1;                        // Tc phase 2
            done = ~ready_n || tcs > 8;
            if (!done) @(posedge clock) #1;
        end
        @(posedge clock) #1;
        srdy_n = 1'b1;
        ardy_n = 1'b1;
        check(ready_n, 1, "ready lasts one phase");
    endtask

    integer tcs;

    initial begin
        repeat (3) @(posedge clock);
        #1 check(reset, 1, "reset while RES# is low");
        res_n = 1'b1;
        #1 check(reset, 1, "reset is synchronous");
        @(posedge clock) #1 check(reset, 0, "reset released");

        // From both phases of a free running pclk
        for (int offset = 0; offset < 2; offset++) begin
            repeat (3 + offset) @(posedge clock);
            #1;
            for (int waits = 0; waits < 4; waits++) begin
                cycle(waits, 1'b0, 1'b1, tcs);
                check(tcs, waits + 1, "Tcs with SRDY#");
                cycle(waits, 1'b1, 1'b1, tcs);
                check(tcs, waits + 2, "Tcs with ARDY#, one more to synchronize");
            end
        end

        cycle(0, 1'b0, 1'b0, tcs);
        check(tcs, 9, "SRDY# does nothing without SRDYEN#");

        res_n = 1'b0;
        @(posedge clock) #1 check(reset, 1, "reset asserted");

        if (errors == 0)
            $display("PASS: 82284 RESET, PCLK and READY#");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
