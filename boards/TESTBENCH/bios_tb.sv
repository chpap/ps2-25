//
// Runs the real BIOS in nexys_a7_top and reports what it does: POST codes, the I/O
// ports it uses, and where it stops. It is a report, not a test. The diskette in drive A
// is boot_test.S, or the SD card image of run_bios_tb.sh.
//
// 33F5381, in simulated time and with 512 KB:
//     0.3 s   0F   the 8042 has passed its self test
//     1.4 s   40   the test of the VGA, 0.8 s
//     2.3 s   52   the test of all RAM, which counts on the screen
// One second of it takes one to two minutes. It prints the text on the screen every
// half second, and writes the screen to screen.ppm in the build directory.
//
//   ./run_bios_tb.sh [milliseconds]
//

`timescale 1ns/1ps

module bios_tb;

    logic       clk100 = 1'b0;
    wire  [6:0] led;
    integer     limit_ms = 100;
    wire  [3:0] vga_r, vga_g, vga_b;
    wire        vga_hs, vga_vs;

    //
    // Keyboard and mouse. The pull-ups are here.
    //
    tri1            ps2_clk, ps2_data, mouse_clk, mouse_data;
    wire            kb_clock_low, kb_data_low, ms_clock_low, ms_data_low;

    assign  ps2_clk    = kb_clock_low ? 1'b0 : 1'bz;
    assign  ps2_data   = kb_data_low  ? 1'b0 : 1'bz;
    assign  mouse_clk  = ms_clock_low ? 1'b0 : 1'bz;
    assign  mouse_data = ms_data_low  ? 1'b0 : 1'bz;

    ps2_device #(.MOUSE(0)) keyboard (
        .clock_in(ps2_clk), .data_in(ps2_data), .clock_low(kb_clock_low), .data_low(kb_data_low));
    ps2_device #(.MOUSE(1)) mouse (
        .clock_in(mouse_clk), .data_in(mouse_data), .clock_low(ms_clock_low), .data_low(ms_data_low));

    //
    // SD card
    //
    wire            sd_power_n, sd_sck, sd_cmd, sd_miso;
    wire    [3:0]   sd_dat;
    string          sd_name;

    assign  sd_dat[0] = sd_miso;

    sd_card sd (.power_n(sd_power_n), .sck(sd_sck), .cs_n(sd_dat[3]), .mosi(sd_cmd), .miso(sd_miso));

    initial
        if ($value$plusargs("sd=%s", sd_name)) sd.load(sd_name);

    nexys_a7_top #(
        .PWR_GOOD_BITS  (6),
        .ROM_FILE       ("bios.mem"),
        .PRESENCE_DETECT(2'b11)                 // 512 KB, for a short memory test
    ) dut (
        .CLK100MHZ  (clk100),
        .CPU_RESETN (1'b1),
        .SW         (1'b0),
        .LED        (led),
        .SD_RESET(sd_power_n), .SD_SCK(sd_sck), .SD_CMD(sd_cmd), .SD_DAT(sd_dat),
        .ddr2_dq(), .ddr2_dqs_p(), .ddr2_dqs_n(), .ddr2_addr(), .ddr2_ba(), .ddr2_ras_n(), .ddr2_cas_n(),
        .ddr2_we_n(), .ddr2_ck_p(), .ddr2_ck_n(), .ddr2_cke(), .ddr2_cs_n(), .ddr2_dm(), .ddr2_odt(),
        .PS2_CLK    (ps2_clk),
        .PS2_DATA   (ps2_data),
        .MOUSE_CLK  (mouse_clk),
        .MOUSE_DATA (mouse_data),
        .CA(), .CB(), .CC(), .CD(), .CE(), .CF(), .CG(), .DP(), .AN(), .VGA_R(vga_r), .VGA_G(vga_g), .VGA_B(vga_b), .VGA_HS(vga_hs), .VGA_VS(vga_vs), .AUD_PWM(), .AUD_SD()
    );

    always #5 clk100 = ~clk100;

    // The keyboard reports that it is well half a second after power on
    initial begin
        #500_000_000;
        keyboard.send(8'hAA);
    end

    wire clock = dut.clock;

    // Ports, counted by direction. Repeats of the last access are not printed.
    integer         port_count [0:1][0:1023];
    logic   [27:0]  last_access = '1;
    integer         repeats = 0;
    logic   [23:0]  fetch_a = '0;
    integer         lines = 0;

    initial
        for (int i = 0; i < 1024; i++) begin port_count[0][i] = 0; port_count[1][i] = 0; end

    task access(input logic is_read, input logic [15:0] port, input logic [7:0] data);
        port_count[is_read][port[9:0]]++;
        if ({is_read, port, data} === last_access[24:0]) repeats++;
        else begin
            if (repeats > 0 && lines < 400) $display("               ... %0d more times", repeats);
            repeats = 0;
            lines++;
            if (lines < 400 || (~is_read && port == 16'h0190))
                $display("%9.1f us  %s %04X %s %02X   near %06X", $realtime / 1000.0,
                         is_read ? "in " : "out", port, is_read ? "->" : "<-", data, fetch_a);
        end
        last_access = {3'b000, is_read, port, data};
    endtask

    wire    io_end = (dut.u_sb2.cycle_end & dut.u_sb2.in_tc) | (dut.u_sb2.gap == 2'd3);

    always @(negedge clock) begin
        if (dut.ale & dut.u_sb2.cod_inta_n & dut.u_sb2.m_io) fetch_a = dut.u_sb2.cpu_a;
        if (io_end & ~dut.u_sb2.iorc_n) access(1'b1, dut.sa[15:0], dut.read_sd[7:0]);
        if (io_end & ~dut.u_sb2.iowc_n) access(1'b0, dut.sa[15:0], dut.cpu_sd[7:0]);
    end

    //
    // The screen, from the pins of the connector: a line starts with VGA_HS and a frame
    // with VGA_VS. screen.ppm gets a new one every half second, and at the end.
    //
    logic   [11:0]  screen [0:524][0:899];
    integer         x = 0, y = 0;
    logic           last_hs = 1'b0, last_vs = 1'b0;

    always @(negedge dut.dot_clock) begin
        if (y < 525 && x < 900) screen[y][x] = {vga_r, vga_g, vga_b};
        x++;
        if (vga_hs != last_hs && vga_hs == ~dut.u_sb6.zm18_vga.misc[6]) begin x = 0; y++; end
        if (vga_vs != last_vs && vga_vs == ~dut.u_sb6.zm18_vga.misc[7]) y = 0;
        last_hs = vga_hs;
        last_vs = vga_vs;
    end

    task save_screen;
        integer file;
        file = $fopen("screen.ppm", "wb");
        $fwrite(file, "P6\n900 525\n255\n");
        for (int j = 0; j < 525; j++)
            for (int i = 0; i < 900; i++)
                $fwrite(file, "%c%c%c", {2{screen[j][i][11:8]}}, {2{screen[j][i][7:4]}}, {2{screen[j][i][3:0]}});
        $fclose(file);
    endtask

    // The text on it, for the 80 column modes
    task print_text;
        logic [7:0] c;
        $display("%9.1f us  screen, POST code %02X:", $realtime / 1000.0, dut.post_code);
        for (int j = 0; j < 25; j++) begin
            $write("  |");
            for (int i = 0; i < 80; i++) begin
                c = dut.u_sb6.map[0].dram.mem[(j*80 + i) * 2];
                $write("%c", (c >= 8'h20 && c < 8'h7F) ? c : (c == 8'h00) ? 8'h20 : 8'h2E);
            end
            $display("|");
        end
    endtask

    initial begin
        void'($value$plusargs("ms=%d", limit_ms));
        for (int i = 0; i < limit_ms; i++) begin
            #1_000_000;
            if (i % 500 == 499) begin save_screen; print_text; end
        end
        save_screen;
        print_text;
        $display("SD card: %0d reads, %0d writes, %0d errors", sd.reads, sd.writes, sd.errors);
        $display("%9.1f us  stopped here, last fetch %06X, POST code %02X, halted %b",
                 $realtime / 1000.0, fetch_a, dut.post_code, led[1]);
        for (int i = 0; i < 1024; i++)
            if (port_count[0][i] + port_count[1][i] > 0)
                $display("  port %03X: %0d writes, %0d reads", i, port_count[0][i], port_count[1][i]);
        $finish;
    end

endmodule
