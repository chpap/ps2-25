//
// IMSG171 regression: addresses for writing and reading, how they step, the mask, and
// the way of a pixel.
//
//   iverilog -g2012 -o /tmp/imsg171_tb.vvp imsg171_tb.sv ../imsg171.sv && vvp /tmp/imsg171_tb.vvp
//

`timescale 1ns/1ps

module imsg171_tb;

    logic           clock = 1'b0;
    logic           pclk = 1'b0;
    logic           wr_n = 1'b1;
    logic           rd_n = 1'b1;
    logic   [1:0]   rs = 2'b00;
    logic   [7:0]   d_in = 8'h00;
    wire    [7:0]   d_out;
    wire            d_oe;
    logic   [7:0]   p = 8'h00;
    logic           blank_n = 1'b1;
    wire    [5:0]   r, g, b;

    integer         errors = 0;
    logic   [7:0]   data;

    always #25 clock = ~clock;
    always #18 pclk = ~pclk;

    imsg171 dut (.*);

    task check(input string what, input integer got, input integer want);
        if (got !== want) begin
            errors = errors + 1;
            $display("FAIL: %s: %h, not %h", what, got, want);
        end
    endtask

    task write(input logic [1:0] register, input logic [7:0] value);
        @(posedge clock); #1 rs = register; d_in = value; wr_n = 1'b0;
        repeat (4) @(posedge clock);
        #1 wr_n = 1'b1;
        @(posedge clock); #1 d_in = 8'hXX;
        repeat (4) @(posedge clock);
    endtask

    task read(input logic [1:0] register);
        @(posedge clock); #1 rs = register; rd_n = 1'b0;
        repeat (4) @(posedge clock);
        data = d_out;
        check("output enable", d_oe, 1);
        #1 rd_n = 1'b1;
        repeat (4) @(posedge clock);
    endtask

    // Three different parts for every address
    function [17:0] colour(input [7:0] n);
        colour = {n[5:0], n[7:2], ~n[5:0]};
    endfunction

    task pixel(input logic [7:0] value, input logic [17:0] want, input string what);
        @(posedge pclk); #1 p = value;
        @(posedge pclk); #1 p = ~value;
        repeat (2) @(posedge pclk);
        #1 check(what, {r, g, b}, want);
    endtask

    initial begin
        repeat (3) @(posedge clock);
        check("output enable at rest", d_oe, 0);

        write(2'b00, 8'hFE);                        // from FE over the end to 01
        for (int i = 8'hFE; i < 8'hFE + 256; i++) begin
            write(2'b01, {2'b11, 6'(colour(8'(i)) >> 12)});
            write(2'b01, {2'b11, 6'(colour(8'(i)) >> 6)});
            write(2'b01, {2'b11, 6'(colour(8'(i)))});
        end
        read(2'b00);    check("address after 256 colours", data, 8'hFE);

        write(2'b11, 8'h33);
        read(2'b11);    check("address for reading, one higher", data, 8'h34);
        for (int i = 8'h33; i < 8'h38; i++) begin
            read(2'b01);    check("red",   data, colour(8'(i)) >> 12);
            read(2'b01);    check("green", data, (colour(8'(i)) >> 6) & 63);
            read(2'b01);    check("blue",  data, colour(8'(i)) & 63);
        end
        read(2'b00);    check("address after five colours", data, 8'h39);

        // An address starts again with red
        write(2'b00, 8'h40);
        write(2'b01, 8'h01);
        write(2'b00, 8'h41);
        write(2'b01, 8'h02);
        write(2'b01, 8'h03);
        write(2'b01, 8'h04);
        write(2'b11, 8'h40);
        read(2'b01);    check("colour 40 is untouched", data, colour(8'h40) >> 12);
        pixel(8'h41, {6'd2, 6'd3, 6'd4}, "colour 41");

        for (int i = 0; i < 256; i += 5)
            if (i != 8'h41) pixel(8'(i), colour(8'(i)), "pixel");
        blank_n = 1'b0;
        pixel(8'h55, 18'h0, "blank");
        blank_n = 1'b1;

        write(2'b10, 8'h0F);
        read(2'b10);    check("mask", data, 8'h0F);
        pixel(8'hA7, colour(8'h07), "pixel through the mask");

        if (errors == 0) $display("PASS");
        else             $display("FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
