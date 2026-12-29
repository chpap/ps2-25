//
// i8042 regression: every command, scan code translation, both device lines in both
// directions, time-outs, parity, arbitration and the password lock.
//
//   iverilog -g2012 -o /tmp/i8042_tb.vvp i8042_tb.sv ../i8042.sv && vvp /tmp/i8042_tb.vvp
//

`timescale 1ns/1ps

module i8042_tb;

    localparam  CLOCK_HZ = 4_000_000;           // 250 ns
    localparam  US = 1000;

    logic           clock = 1'b0;
    logic           reset_n = 1'b0;
    logic           cs_n = 1'b1;
    logic           a0 = 1'b0;
    logic           rd_n = 1'b1;
    logic           wr_n = 1'b1;
    logic   [7:0]   d_in = 8'h00;
    wire    [7:0]   d_out;
    wire            d_oe;
    wire    [7:0]   p2_out;

    // Lines, open drain. Index 0 is the keyboard, 1 the mouse.
    logic   [1:0]   dev_clock = 2'b11;
    logic   [1:0]   dev_data = 2'b11;
    logic   [1:0]   stuck_clock = 2'b00;
    logic   [1:0]   stuck_data = 2'b00;
    wire    [1:0]   clk_line = dev_clock & ~{p2_out[3], p2_out[6]} & ~stuck_clock;
    wire    [1:0]   dat_line = dev_data  & ~{p2_out[2], p2_out[7]} & ~stuck_data;

    i8042 #(.CLOCK_HZ(CLOCK_HZ)) dut (
        .test0  (clk_line[0]),
        .test1  (clk_line[1]),
        .p1_in  ({6'b101101, dat_line[1], dat_line[0]}),
        .*
    );

    always #125 clock = ~clock;

    integer errors = 0;

    task automatic check(input integer got, input integer want, input [8*48-1:0] what);
        if (got !== want) begin
            errors++;
            $display("FAIL: %0s: %0h, expected %0h", what, got, want);
        end
    endtask

    //
    // Host
    //
    task automatic host_out(input logic port_64, input logic [7:0] value);
        @(negedge clock);
        cs_n = 1'b0; a0 = port_64; d_in = value;
        @(negedge clock) wr_n = 1'b0;
        repeat (2) @(negedge clock);
        wr_n = 1'b1;
        @(negedge clock) cs_n = 1'b1;
        repeat (3) @(negedge clock);
    endtask

    task automatic host_in(input logic port_64, output logic [7:0] value);
        @(negedge clock);
        cs_n = 1'b0; a0 = port_64;
        @(negedge clock) rd_n = 1'b0;
        repeat (2) @(negedge clock);
        check(d_oe, 1, "data driven in a read");
        value = d_out;
        rd_n = 1'b1;
        @(negedge clock) cs_n = 1'b1;
        repeat (3) @(negedge clock);
    endtask

    logic   [7:0]   status;

    task automatic wait_in_empty;
        integer n;
        n = 0;
        status = 8'h02;
        while (status[1] && n < 30000) begin host_in(1'b1, status); n = n + 1; end
        check(status[1], 0, "input buffer empties");
    endtask

    task automatic command(input logic [7:0] value);
        wait_in_empty;
        host_out(1'b1, value);
    endtask

    task automatic data(input logic [7:0] value);
        wait_in_empty;
        host_out(1'b0, value);
    endtask

    // Waits for a byte. status is from before the read
    task automatic expect_byte(input logic [7:0] want, input logic from_mouse, input [8*48-1:0] what);
        logic [7:0] got;
        integer n;
        n = 0;
        status = 8'h00;
        while (~status[0] && n < 30000) begin host_in(1'b1, status); n = n + 1; end
        if (~status[0]) begin
            errors++;
            $display("FAIL: %0s: no byte", what);
        end
        else begin
            check(status[5], from_mouse, what);
            host_in(1'b0, got);
            check(got, want, what);
        end
    endtask

    task automatic expect_none(input integer us, input [8*48-1:0] what);
        #(us * US);
        host_in(1'b1, status);
        check(status[0], 0, what);
    endtask

    //
    // Device: sends a byte, and again from the start if the host stops it
    //
    integer         stopped = 0;

    task automatic device_send(input integer who, input logic [7:0] value, input logic bad_parity);
        logic [10:0] frame;
        logic        done;
        integer      i;
        frame = {1'b1, ~^value ^ bad_parity, value, 1'b0};
        done = 1'b0;
        while (~done) begin
            // The bus is free once the clock has been high for 50 us
            i = 0;
            while (i < 50) begin
                #(1 * US);
                i = clk_line[who] ? i + 1 : 0;
            end
            done = 1'b1;
            for (i = 0; i < 11 && done; i = i + 1) begin
                dev_data[who] = frame[i];
                #(20 * US);
                if (~clk_line[who]) done = 1'b0;
                else begin
                    dev_clock[who] = 1'b0;
                    #(40 * US);
                    dev_clock[who] = 1'b1;
                    #(20 * US);
                end
            end
            dev_data[who] = 1'b1;
            if (~done) stopped = stopped + 1;
        end
    endtask

    // Takes a byte from the host
    task automatic device_receive(input integer who, output logic [7:0] value);
        logic [9:0] frame;
        integer     i;
        wait (~clk_line[who]);
        wait (clk_line[who] & ~dat_line[who]);
        for (i = 0; i < 10; i = i + 1) begin
            #(30 * US) dev_clock[who] = 1'b0;
            #(40 * US) dev_clock[who] = 1'b1;
            #(10 * US) frame[i] = dat_line[who];
        end
        value = frame[7:0];
        check(^frame[8:0], 1, "parity to a device");
        check(frame[9], 1, "stop bit to a device");
        dev_data[who] = 1'b0;
        #(20 * US) dev_clock[who] = 1'b0;
        #(40 * US) dev_clock[who] = 1'b1;
        dev_data[who] = 1'b1;
        #(50 * US);
    endtask

    integer     irq1 = 0, irq12 = 0, resets = 0;
    always @(posedge p2_out[4]) irq1  = irq1 + 1;
    always @(posedge p2_out[5]) irq12 = irq12 + 1;
    always @(negedge p2_out[0]) resets = resets + 1;

    logic   [7:0]   got;
    integer         count;
    time            pulse_start;

    initial begin
        repeat (10) @(negedge clock);
        check(clk_line, 2'b00, "clocks held in reset");
        check(p2_out[1:0], 2'b11, "P20 and P21 in reset");
        reset_n = 1'b1;
        #(200 * US);
        check(clk_line, 2'b00, "clocks held until the devices are on");
        host_in(1'b1, status);
        check(status, 8'h10, "status after reset");

        // Self test and the command byte
        command(8'hAA);
        check(status[3], 0, "before a command");
        expect_byte(8'h55, 0, "self test");
        check(status[3], 1, "last write was a command");
        command(8'h20); expect_byte(8'h70, 0, "command byte after the self test");
        command(8'h60); data(8'hFF);
        command(8'h20); expect_byte(8'h77, 0, "command byte, bits 3 and 7 are 0");
        host_in(1'b1, status);
        check(status[2], 1, "system flag");
        command(8'h60); data(8'h74);
        command(8'h65); data(8'hC3);
        command(8'h7F); data(8'h3C);
        command(8'h25); expect_byte(8'hC3, 0, "RAM 5");
        command(8'h3F); expect_byte(8'h3C, 0, "RAM 1F");

        // Ports. With both devices off their clocks are low
        command(8'hC0); expect_byte(8'hB7, 0, "input port");
        command(8'hC1); host_in(1'b1, status); check(status[7:4], 4'h7, "input port 3-0 in the status");
        command(8'hC2); host_in(1'b1, status); check(status[7:4], 4'hB, "input port 7-4 in the status");
        command(8'hE0); expect_byte(8'h00, 0, "test pins, devices off");
        command(8'hD0); expect_byte(8'h4B, 0, "output port");
        command(8'hD1); data(8'hFD);
        #(1 * US) check(p2_out[1:0], 2'b01, "A20 off");
        command(8'hD1); data(8'hFF);
        #(1 * US) check(p2_out[1:0], 2'b11, "A20 on");
        check(resets, 0, "no CPU reset yet");
        command(8'hFF);
        #(10 * US) check(resets, 0, "FF pulses nothing");
        command(8'hFE);
        wait (~p2_out[0]) pulse_start = $time;
        check(p2_out[1], 1, "FE leaves A20");
        wait (p2_out[0]);
        check(($time - pulse_start) >= 5 * US && ($time - pulse_start) <= 7 * US, 1, "pulse of 6 us");
        check(resets, 1, "FE resets the CPU");

        // Line tests
        command(8'hAB); expect_byte(8'h00, 0, "keyboard lines");
        command(8'hA9); expect_byte(8'h00, 0, "mouse lines");
        stuck_clock = 2'b01; command(8'hAB); expect_byte(8'h01, 0, "keyboard clock stuck");
        command(8'hA9); expect_byte(8'h00, 0, "mouse lines are other ones");
        stuck_clock = 2'b00; stuck_data = 2'b10;
        command(8'hA9); expect_byte(8'h03, 0, "mouse data stuck");
        stuck_data = 2'b00;

        // Keyboard to host, translated
        command(8'h60); data(8'h65);            // keyboard on, mouse off, interrupt on
        #(200 * US);
        irq1 = 0;
        command(8'hE0); expect_byte(8'h01, 0, "test pins, keyboard on");
        command(8'h20); expect_byte(8'h65, 0, "command byte with the interrupt on");
        command(8'hC0); expect_byte(8'hB7, 0, "input port with the interrupt on");
        command(8'hD0); expect_byte(8'h4B, 0, "output port with the interrupt on");
        check(irq1, 0, "no interrupt for the answers to 20, C0, D0 and E0");
        command(8'hA9); expect_byte(8'h00, 0, "mouse lines with the interrupt on");
        command(8'hAB); expect_byte(8'h00, 0, "keyboard lines with the interrupt on");
        command(8'hA4); expect_byte(8'hF1, 0, "password with the interrupt on");
        command(8'hD2); data(8'h1E); expect_byte(8'h1E, 0, "byte as if from the keyboard");
        check(irq1, 4, "interrupts for the answers to A9, AB, A4 and D2");
        irq1 = 0;
        fork
            device_send(0, 8'h1C, 1'b0);        // A down
            expect_byte(8'h1E, 0, "A down, set 1");
        join
        check(irq1, 1, "keyboard interrupt");
        fork
            begin device_send(0, 8'hF0, 1'b0); device_send(0, 8'h1C, 1'b0); end
            expect_byte(8'h9E, 0, "A up, set 1");
        join
        fork
            begin
                device_send(0, 8'hE0, 1'b0); device_send(0, 8'hF0, 1'b0); device_send(0, 8'h75, 1'b0);
                device_send(0, 8'h83, 1'b0); device_send(0, 8'hAA, 1'b0);
            end
            begin
                expect_byte(8'hE0, 0, "E0 stays");
                expect_byte(8'hC8, 0, "cursor up released");
                expect_byte(8'h41, 0, "F7");
                expect_byte(8'hAA, 0, "AA stays");
            end
        join
        command(8'h60); data(8'h25);            // no translation
        fork
            begin device_send(0, 8'hF0, 1'b0); device_send(0, 8'h1C, 1'b0); end
            begin
                expect_byte(8'hF0, 0, "F0, set 2");
                expect_byte(8'h1C, 0, "A, set 2");
            end
        join
        fork
            device_send(0, 8'h1C, 1'b1);
            expect_byte(8'hFF, 0, "bad parity");
        join
        check(status[7:6], 2'b10, "parity bit");
        command(8'h60); data(8'h65);

        // A full output buffer holds the clocks
        #(200 * US);
        command(8'hD2); data(8'h77);
        #(20 * US);
        check(clk_line, 2'b00, "clocks held while the buffer is full");
        expect_byte(8'h77, 0, "D2");
        command(8'hD3); data(8'h88); expect_byte(8'h88, 1, "D3");

        // A command stops a byte, which comes later
        #(300 * US);
        stopped = 0;
        fork
            device_send(0, 8'h32, 1'b0);
            begin
                #(400 * US);
                command(8'h20); expect_byte(8'h65, 0, "command byte in the middle of a key");
                command(8'h66); data(8'h00);
                expect_byte(8'h30, 0, "the key after it");
            end
        join
        check(stopped >= 1, 1, "the keyboard was stopped");

        // Off: the byte waits until the keyboard is on
        command(8'hAD);
        fork
            device_send(0, 8'h21, 1'b0);
            begin
                expect_none(2000, "keyboard off");
                command(8'hAE);
                expect_byte(8'h2E, 0, "keyboard on");
            end
        join

        // Host to keyboard, which turns it on
        command(8'hAD);
        fork
            begin
                device_receive(0, got);
                check(got, 8'hED, "byte to the keyboard");
                device_send(0, 8'hFA, 1'b0);
                device_receive(0, got);
                check(got, 8'h02, "second byte to the keyboard");
                device_send(0, 8'hFA, 1'b0);
            end
            begin
                data(8'hED);
                expect_byte(8'hFA, 0, "keyboard acknowledges");
                data(8'h02);
                expect_byte(8'hFA, 0, "keyboard acknowledges again");
            end
        join
        check(status[6], 0, "no time-out");
        command(8'h20); expect_byte(8'h65, 0, "a byte to the keyboard turns it on");

        // Mouse: bytes are not translated
        command(8'h60); data(8'h47);            // both on, both interrupts
        irq1 = 0; irq12 = 0;
        fork
            begin
                device_receive(1, got);
                check(got, 8'hFF, "byte to the mouse");
                device_send(1, 8'hFA, 1'b0);
                device_send(1, 8'hAA, 1'b0);
                device_send(1, 8'h1C, 1'b0);
            end
            begin
                command(8'hD4); data(8'hFF);
                expect_byte(8'hFA, 1, "mouse acknowledges");
                expect_byte(8'hAA, 1, "mouse self test");
                expect_byte(8'h1C, 1, "mouse bytes stay as they are");
            end
        join
        check(irq12, 3, "mouse interrupts");
        check(irq1, 0, "no keyboard interrupt for them");
        host_in(1'b1, status);
        check(status[5], 1, "the mouse bit stays after the read");

        // Both at once: nothing is lost
        #(300 * US);
        got = 8'h00;
        fork
            device_send(0, 8'h16, 1'b0);
            device_send(1, 8'h5A, 1'b0);
            for (count = 0; count < 2; count = count + 1) begin : both
                logic [7:0] value;
                status = 8'h00;
                while (~status[0]) host_in(1'b1, status);
                host_in(1'b0, value);
                check(value, status[5] ? 8'h5A : 8'h02, "byte of one of two devices");
                got[status[5]] = 1'b1;
            end
        join
        check(got, 8'h03, "both devices heard");

        // Nobody there
        command(8'hD4); data(8'hF4);
        expect_byte(8'hFE, 1, "no mouse");
        check(status[7:6], 2'b01, "time-out bit");
        fork
            device_receive(0, got);
            begin data(8'hF4); expect_byte(8'hFE, 0, "keyboard without an answer"); end
        join
        check(status[6], 1, "time-out bit of the keyboard");

        // Password: 2 scan codes and Enter
        command(8'hA4); expect_byte(8'hF1, 0, "no password");
        command(8'hA6);
        host_in(1'b1, status); check(status[4], 1, "no lock without a password");
        command(8'h73); data(8'hE1);
        command(8'h74); data(8'hE2);
        command(8'h76); data(8'h2A);
        command(8'h77); data(8'h36);
        command(8'hA5); data(8'h1E); data(8'h30); data(8'h1C); data(8'h00);
        command(8'hA4); expect_byte(8'hFA, 0, "password loaded");
        command(8'hA6); expect_byte(8'hE1, 0, "lock message");
        host_in(1'b1, status); check(status[4], 0, "locked");
        device_send(0, 8'h1C, 1'b0);            // A, then a wrong C, then A B Enter
        device_send(0, 8'h21, 1'b0);
        device_send(0, 8'h1C, 1'b0);
        device_send(0, 8'hF0, 1'b0); device_send(0, 8'h1C, 1'b0);
        device_send(0, 8'h12, 1'b0);            // Shift is ignored
        device_send(1, 8'h08, 1'b0);
        device_send(0, 8'h32, 1'b0);
        expect_none(100, "nothing passes the lock");
        device_send(0, 8'h5A, 1'b0);
        expect_byte(8'hE2, 0, "unlock message");
        host_in(1'b1, status); check(status[4], 1, "unlocked");
        fork
            device_send(0, 8'h1C, 1'b0);
            expect_byte(8'h1E, 0, "keys pass again");
        join

        if (errors == 0) $display("PASS");
        else             $display("%0d FAILED", errors);
        $finish;
    end

    initial begin
        #(2_000_000 * US);
        $display("FAIL: time limit");
        $finish;
    end

endmodule
