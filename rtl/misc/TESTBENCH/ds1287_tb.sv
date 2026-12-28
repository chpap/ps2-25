//
// DS1287 regression: RAM, calendar in both number formats and both hour formats,
// SET, UIP, the three interrupts and their flags.
//
//   iverilog -g2012 -o /tmp/ds1287_tb.vvp ds1287_tb.sv ../ds1287.sv && vvp /tmp/ds1287_tb.vvp
//

`timescale 1ns/1ps

module ds1287_tb;

    // Four clocks for each crystal period, so a second is 131072 clocks
    localparam  SECOND = 131072;

    logic           clock = 1'b0;
    logic           reset_n = 1'b0;
    logic           cs_n = 1'b1;
    logic           as = 1'b0;
    logic           rd_n = 1'b1;
    logic           wr_n = 1'b1;
    logic   [7:0]   ad_in = 8'h00;
    wire    [7:0]   ad_out;
    wire            ad_oe;
    wire            irq_n;

    ds1287 #(.CLOCK_HZ(SECOND), .XTAL_HZ(32768)) dut (.*);

    always #5 clock = ~clock;

    integer errors = 0;

    task automatic check(input integer actual, input integer expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %h, got %h", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    task automatic address(input logic [7:0] value);
        @(negedge clock) as = 1'b1; ad_in = value;
        @(negedge clock) as = 1'b0;
        @(negedge clock) ad_in = 8'hXX;
    endtask

    task automatic write(input logic [7:0] register, input logic [7:0] value);
        address(register);
        cs_n = 1'b0; wr_n = 1'b0; ad_in = value;
        repeat (2) @(negedge clock);
        wr_n = 1'b1;
        @(negedge clock) cs_n = 1'b1; ad_in = 8'hXX;
        @(negedge clock);
    endtask

    task automatic read(input logic [7:0] register, output logic [7:0] value);
        address(register);
        cs_n = 1'b0; rd_n = 1'b0;
        repeat (2) @(negedge clock);
        check(ad_oe, 1, "drives the bus in a read");
        value = ad_out;
        rd_n = 1'b1;
        @(negedge clock) cs_n = 1'b1;
        @(negedge clock) check(ad_oe, 0, "releases the bus");
    endtask

    task automatic expect_reg(input logic [7:0] register, input logic [7:0] expected, input string what);
        logic [7:0] value;
        read(register, value);
        check(value, expected, what);
    endtask

    // Set year to seconds, let one update pass, and compare
    task automatic rollover(input logic [7:0] mode, input logic [55:0] from, input logic [55:0] to,
                            input string what);
        logic [55:0] got;
        logic [7:0] got_byte;
        // year month day weekday h m s
        logic [55:0] r;
        r = 56'h09_08_07_06_04_02_00;
        write(8'h0B, mode | 8'h80);
        for (int i = 0; i < 7; i++) write(r[8*(6-i) +: 8], from[8*(6-i) +: 8]);
        write(8'h0A, 8'h70);                            // divider in reset
        write(8'h0B, mode);
        write(8'h0A, 8'h20);
        repeat (SECOND / 2 + 100) @(negedge clock);
        for (int i = 0; i < 7; i++) begin
            read(r[8*(6-i) +: 8], got_byte);
            got = {got[47:0], got_byte};
        end
        if (got !== to) begin
            $display("FAIL: %s - expected %h, got %h", what, to, got);
            errors = errors + 1;
        end
    endtask

    logic [7:0] value;
    integer     clocks;

    initial begin
        repeat (4) @(negedge clock);
        reset_n = 1'b1;

        expect_reg(8'h0D, 8'h00, "VRT is off after power-up");
        expect_reg(8'h0D, 8'h80, "VRT is on after a read");

        for (int i = 14; i < 128; i++) write(8'(i), 8'(i * 7 + 3));
        for (int i = 14; i < 128; i++) expect_reg(8'(i), 8'(i * 7 + 3), "RAM");

        // BCD, 24 hours. mode 02
        rollover(8'h02, 56'h89_12_31_01_23_59_59, 56'h90_01_01_02_00_00_00, "end of a year");
        rollover(8'h02, 56'h99_12_31_07_23_59_59, 56'h00_01_01_01_00_00_00, "end of a century");
        rollover(8'h02, 56'h88_02_28_01_23_59_59, 56'h88_02_29_02_00_00_00, "28 February, leap year");
        rollover(8'h02, 56'h92_02_29_07_23_59_59, 56'h92_03_01_01_00_00_00, "29 February, leap year");
        rollover(8'h02, 56'h89_02_28_03_23_59_59, 56'h89_03_01_04_00_00_00, "28 February");
        rollover(8'h02, 56'h90_02_28_03_23_59_59, 56'h90_03_01_04_00_00_00, "28 February 1990");
        rollover(8'h02, 56'h89_11_30_05_23_59_59, 56'h89_12_01_06_00_00_00, "30 November");
        rollover(8'h02, 56'h89_10_30_05_19_09_59, 56'h89_10_30_05_19_10_00, "BCD minutes");
        rollover(8'h02, 56'h89_10_30_05_09_59_59, 56'h89_10_30_05_10_00_00, "BCD hours");
        // Binary, 24 hours. mode 06
        rollover(8'h06, 56'h59_0B_1E_05_17_3B_3B, 56'h59_0C_01_06_00_00_00, "binary, 30 November");
        rollover(8'h06, 56'h58_02_1C_05_17_3B_3B, 56'h58_02_1D_06_00_00_00, "binary, leap year");
        // BCD, 12 hours. mode 00
        rollover(8'h00, 56'h89_06_15_05_11_59_59, 56'h89_06_15_05_92_00_00, "11 AM to noon");
        rollover(8'h00, 56'h89_06_15_05_92_59_59, 56'h89_06_15_05_81_00_00, "noon to 1 PM");
        rollover(8'h00, 56'h89_06_15_05_91_59_59, 56'h89_06_16_06_12_00_00, "11 PM to midnight");
        rollover(8'h00, 56'h89_06_15_05_12_59_59, 56'h89_06_15_05_01_00_00, "midnight to 1 AM");

        // SET holds the time
        write(8'h0B, 8'h82);
        write(8'h00, 8'h30);
        repeat (2 * SECOND) @(negedge clock);
        expect_reg(8'h00, 8'h30, "SET stops the clock");

        // UIP: up for 8 crystal periods before an update
        write(8'h0A, 8'h70);
        write(8'h0B, 8'h02);
        write(8'h0A, 8'h20);
        address(8'h0A);
        wait (ad_out[7]);
        clocks = $time;
        wait (~ad_out[7]);
        check(($time - clocks) / 10, 32, "length of UIP in clocks");
        expect_reg(8'h00, 8'h31, "updated when UIP falls");

        // Periodic interrupt, rate 6: 32 crystal periods
        write(8'h0A, 8'h26);
        read(8'h0C, value);
        check(irq_n, 1, "no interrupt while disabled");
        write(8'h0B, 8'h42);
        for (int i = 0; i < 3; i++) begin
            wait (~irq_n);
            if (i > 0) check(($time - clocks) / 10, 128, "periodic interrupt, clocks");
            clocks = $time;
            expect_reg(8'h0C, 8'hC0, "IRQF and PF");
            check(irq_n, 1, "reading 0C ends the interrupt");
        end

        // Alarm at 12:00:05 with every hour and every minute
        write(8'h0A, 8'h70);
        write(8'h0B, 8'h82);
        write(8'h00, 8'h03);
        write(8'h01, 8'h05);
        write(8'h03, 8'hC0);
        write(8'h05, 8'hFF);
        write(8'h0B, 8'h22);
        write(8'h0A, 8'h20);
        read(8'h0C, value);
        wait (~irq_n);
        @(negedge clock) expect_reg(8'h00, 8'h05, "alarm at 5 seconds");
        expect_reg(8'h0C, 8'hB0, "IRQF, AF and UF");

        // Update interrupt, and what turns it off
        write(8'h0B, 8'h12);
        wait (~irq_n);
        expect_reg(8'h0C, 8'h90, "IRQF and UF");
        write(8'h0B, 8'h92);
        expect_reg(8'h0B, 8'h82, "SET clears UIE");
        write(8'h0B, 8'h72);
        @(negedge clock) reset_n = 1'b0;
        @(negedge clock) reset_n = 1'b1;
        expect_reg(8'h0B, 8'h02, "RESET clears the enables");

        if (errors == 0)
            $display("PASS: DS1287 RAM, calendar and interrupts");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    initial begin
        #100_000_000;
        $display("FAIL: TIMEOUT");
        $finish;
    end

endmodule
