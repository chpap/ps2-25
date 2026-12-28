//
// LS373 regression: transparency, hold and output control.
//
//   iverilog -g2012 -o /tmp/ls373_tb.vvp ls373_tb.sv ../ls373.sv && vvp /tmp/ls373_tb.vvp
//

`timescale 1ns/1ps

module ls373_tb;

    logic           clock = 1'b0;
    logic           g = 1'b0;
    logic           oe_n = 1'b0;
    logic   [7:0]   d = 8'h00;
    wire    [7:0]   q;
    wire            q_oe;

    always #5 clock = ~clock;

    ls373 dut (.*);

    integer errors = 0;

    task automatic check(input logic [7:0] actual, input logic [7:0] expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %h, got %h", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    initial begin
        #1 check(q, 8'hxx, "unknown before the first latch");

        // Transparent: q follows d with no clock edge in between
        @(negedge clock);
        g = 1'b1;
        for (int i = 0; i < 256; i++) begin
            d = i[7:0];
            #0.01 check(q, i[7:0], "transparent");
        end

        // Every value is held once g falls
        for (int i = 0; i < 256; i++) begin
            @(negedge clock);
            g = 1'b1;
            d = i[7:0];
            @(negedge clock);
            g = 1'b0;
            d = ~i[7:0];
            #1 check(q, i[7:0], "held after g falls");
            repeat (2) @(negedge clock);
            check(q, i[7:0], "still held");
        end

        // d changing on the edge that drops g is not captured
        @(negedge clock);
        g = 1'b1;
        d = 8'h3c;
        @(posedge clock);
        g <= 1'b0;
        d <= 8'hc3;
        #1 check(q, 8'h3c, "d changes together with g");

        // Output control only moves q_oe
        check({7'b0, q_oe}, 8'h01, "outputs on");
        @(negedge clock);
        oe_n = 1'b1;
        #1 check({7'b0, q_oe}, 8'h00, "outputs off");
        repeat (2) @(negedge clock);
        oe_n = 1'b0;
        #1 check(q, 8'h3c, "held byte survives outputs off");

        // A byte can be latched while the outputs are off
        @(negedge clock);
        oe_n = 1'b1;
        g    = 1'b1;
        d    = 8'ha5;
        @(negedge clock);
        g    = 1'b0;
        d    = 8'h00;
        oe_n = 1'b0;
        #1 check(q, 8'ha5, "latched with the outputs off");

        if (errors == 0)
            $display("PASS: LS373 follows, holds and gates its outputs");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
