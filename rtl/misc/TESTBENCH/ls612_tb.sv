//
// LS612 regression: every register from both ports, and the selects.
//
//   iverilog -g2012 -o /tmp/ls612_tb.vvp ls612_tb.sv ../ls612.sv && vvp /tmp/ls612_tb.vvp
//

`timescale 1ns/1ps

module ls612_tb;

    logic           clock = 1'b0;
    logic           cs_n = 1'b1;
    logic           strobe_n = 1'b1;
    logic           rw = 1'b1;
    logic   [3:0]   rs = 4'h0;
    logic   [11:0]  d_in = 12'h000;
    wire    [11:0]  d_out;
    wire            d_oe;
    logic           me_n = 1'b1;
    logic   [3:0]   ma = 4'h0;
    wire    [11:0]  mo;
    wire            mo_oe;

    ls612 dut (.*);

    always #10 clock = ~clock;

    integer errors = 0;

    task automatic check(input logic [11:0] actual, input logic [11:0] expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %h, got %h", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    function automatic logic [11:0] pattern(input integer i);
        pattern = 12'(i * 12'h111) ^ 12'hA50;
    endfunction

    task automatic write(input logic [3:0] register, input logic [11:0] value, input logic select);
        @(negedge clock) rs = register; d_in = value; rw = 1'b0; cs_n = ~select; strobe_n = 1'b0;
        @(negedge clock) strobe_n = 1'b1; cs_n = 1'b1; rw = 1'b1;
    endtask

    initial begin
        for (int i = 0; i < 16; i++) write(i[3:0], pattern(i), 1'b1);
        for (int i = 0; i < 16; i++) write(i[3:0], ~pattern(i), 1'b0);      // not selected

        for (int i = 0; i < 16; i++) begin
            rs = i[3:0]; ma = ~i[3:0]; cs_n = 1'b0; me_n = 1'b0;
            #1;
            check(d_out, pattern(i), "CPU port");
            check(mo, pattern(15 - i), "map port");
            check({d_oe, mo_oe}, 2'b11, "both enabled");
            cs_n = 1'b1; me_n = 1'b1;
            #1 check({d_oe, mo_oe}, 2'b00, "both disabled");
        end

        if (errors == 0)
            $display("PASS: LS612 registers and enables");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
