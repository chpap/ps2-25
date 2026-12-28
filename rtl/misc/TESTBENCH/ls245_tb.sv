//
// LS245 regression: both directions, isolation, never driving both sides.
//
//   iverilog -g2012 -o /tmp/ls245_tb.vvp ls245_tb.sv ../ls245.sv && vvp /tmp/ls245_tb.vvp
//

`timescale 1ns/1ps

module ls245_tb;

    logic           dir = 1'b0;
    logic           oe_n = 1'b1;
    logic   [7:0]   a_in = 8'h00;
    logic   [7:0]   b_in = 8'h00;
    wire    [7:0]   a_out;
    wire    [7:0]   b_out;
    wire            a_oe;
    wire            b_oe;

    ls245 dut (.*);

    // What each bus carries, floating when nothing drives it
    wire    [7:0]   a_bus = a_oe ? a_out : 8'hzz;
    wire    [7:0]   b_bus = b_oe ? b_out : 8'hzz;

    integer errors = 0;

    task automatic check(input logic [7:0] actual, input logic [7:0] expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %h, got %h", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    initial begin
        for (int i = 0; i < 256; i++) begin
            a_in = i[7:0];
            b_in = i[7:0] ^ 8'h5a;

            oe_n = 1'b0; dir = 1'b1;
            #1;
            check(b_bus, a_in, "A to B drives B");
            check(a_bus, 8'hzz, "A to B leaves A alone");

            dir = 1'b0;
            #1;
            check(a_bus, b_in, "B to A drives A");
            check(b_bus, 8'hzz, "B to A leaves B alone");

            oe_n = 1'b1;
            for (int j = 0; j < 2; j++) begin
                dir = j[0];
                #1;
                check(a_bus, 8'hzz, "disabled isolates A");
                check(b_bus, 8'hzz, "disabled isolates B");
            end
        end

        if (errors == 0)
            $display("PASS: LS245 drives one side at a time and isolates when disabled");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
