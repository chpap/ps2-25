//
// Bench for sheet 6, the VGA: sb6 with everything on it.
//
// Writes and reads its registers and memory like the processor does, sets the modes
// that the BIOS has, and compares every pixel of the picture with what a model in this
// file expects. It measures the sync signals too.
//
// Run it with run_tests.sh. +ppm also writes the pictures, as vga_*.ppm.
//

`timescale 1ns/1ps

module vga_tb;

    integer errors = 0;
    integer checks = 0;

    logic           clock = 1'b0;
    logic           clock_25 = 1'b0;
    logic           clock_28 = 1'b0;
    logic           reset = 1'b1;
    logic   [23:0]  sa = 24'h0;
    logic           aen = 1'b0;
    logic           memr_n = 1'b1, memw_n = 1'b1, ior_n = 1'b1, iow_n = 1'b1;
    logic   [7:0]   sd_in = 8'h00;
    wire    [7:0]   sd_out;
    wire            sd_oe;
    logic           setup_n = 1'b1;
    wire            vga_irq;
    wire            dot_clock_28;
    wire    [5:0]   red, green, blue;
    wire            hsync, vsync;

    always #25      clock = ~clock;
    always #19.861  clock_25 = ~clock_25;
    always #17.654  clock_28 = ~clock_28;

    wire            dot_clock = dot_clock_28 ? clock_28 : clock_25;

    sb6 dut (
        .clock(clock), .reset(reset), .sa(sa), .aen(aen),
        .memr_n(memr_n), .memw_n(memw_n), .ior_n(ior_n), .iow_n(iow_n),
        .sd_in(sd_in), .sd_out(sd_out), .sd_oe(sd_oe),
        .vga_setup_n(setup_n), .vga_irq(vga_irq),
        .dot_clock_28(dot_clock_28), .dot_clock(dot_clock),
        .red(red), .green(green), .blue(blue), .hsync(hsync), .vsync(vsync)
    );

    task check(input string what, input integer got, input integer want);
        checks++;
        if (got !== want) begin
            errors++;
            if (errors < 30) $display("FAIL %s: %h, not %h", what, got, want);
        end
    endtask


    //
    // Bus cycles, with the times of an 8-bit cycle of sheet 2
    //
    logic   [7:0]   data;
    logic           answered;

    task cycle(input logic memory, input logic is_read, input logic [23:0] address, input logic [7:0] value);
        @(posedge clock); #1;
        sa    = address;
        sd_in = value;
        @(posedge clock); #1;
        if (memory) begin memr_n = ~is_read; memw_n = is_read; end
        else        begin ior_n  = ~is_read; iow_n  = is_read; end
        repeat (8) @(posedge clock);
        data     = sd_out;
        answered = sd_oe;
        #1 memr_n = 1'b1; memw_n = 1'b1; ior_n = 1'b1; iow_n = 1'b1;
        @(posedge clock); #1;
        sa = 24'hFFFFFF;
        sd_in = 8'hXX;
    endtask

    task out(input logic [15:0] port, input logic [7:0] value);
        cycle(1'b0, 1'b0, {8'h00, port}, value);
    endtask
    task in(input logic [15:0] port);
        cycle(1'b0, 1'b1, {8'h00, port}, 8'h00);
    endtask
    task poke(input logic [23:0] address, input logic [7:0] value);
        cycle(1'b1, 1'b0, address, value);
    endtask
    task peek(input logic [23:0] address);
        cycle(1'b1, 1'b1, address, 8'h00);
    endtask
    task out_index(input logic [15:0] port, input logic [7:0] index, input logic [7:0] value);
        out(port, index);
        out(port + 16'd1, value);
    endtask
    task out_attr(input logic [7:0] index, input logic [7:0] value);
        in(16'h03DA);
        out(16'h03C0, index);
        out(16'h03C0, value);
        out(16'h03C0, 8'h20);
    endtask


    //
    // Modes. misc, sequencer 1-4, CRT controller 0-18, graphics 0-8, attribute 10-14
    //
    typedef struct packed {
        logic   [7:0]       misc;
        logic   [31:0]      seq;
        logic   [199:0]     crtc;
        logic   [71:0]      gc;
        logic   [39:0]      attr;
        integer             width, height;      // of the picture
        integer             line, lines;        // whole, with the blank part
        integer             sync;               // width of HSYNC, in dot clocks
    } mode_t;

    mode_t modes [0:5];
    mode_t m;

    initial begin
        // 3: text, 80 x 25, characters of 9 x 16
        modes[0] = '{8'h67, 32'h00_03_00_02,
            200'h5F4F50825581BF1F_004F0D0E00000000_9C8E8F281F96B9A3_FF,
            72'h00_00_00_00_00_10_0E_00_FF, 40'h0C_00_0F_08_00, 720, 400, 900, 449, 108};
        // 4: 320 x 200, 4 colours, the CGA way
        modes[1] = '{8'h63, 32'h09_03_00_02,
            200'h2D2728902B80BF1F_00C1000000000000_9C8E8F140096B9A2_FF,
            72'h00_00_00_00_00_30_0F_00_FF, 40'h01_00_03_00_00, 640, 400, 800, 449, 112};
        // Dh: 320 x 200, 16 colours
        modes[2] = '{8'h63, 32'h09_0F_00_06,
            200'h2D2728902B80BF1F_00C0000000000000_9C8E8F140096B9E3_FF,
            72'h00_00_00_00_00_00_05_0F_FF, 40'h01_00_0F_00_00, 640, 400, 800, 449, 112};
        // 12h: 640 x 480, 16 colours
        modes[3] = '{8'hE3, 32'h01_0F_00_06,
            200'h5F4F508254800B3E_0040000000000000_EA8CDF2800E704E3_FF,
            72'h00_00_00_00_00_00_05_0F_FF, 40'h01_00_0F_00_00, 640, 480, 800, 525, 96};
        // 13h: 320 x 200, 256 colours
        modes[4] = '{8'h63, 32'h01_0F_00_0E,
            200'h5F4F50825480BF1F_0041000000000000_9C8E8F284096B9A3_FF,
            72'h00_00_00_00_00_40_05_0F_FF, 40'h41_00_0F_00_00, 640, 400, 800, 449, 96};
        // The same, with the maps not chained
        modes[5] = '{8'h63, 32'h01_0F_00_06,
            200'h5F4F50825480BF1F_0041000000000000_9C8E8F280096B9E3_FF,
            72'h00_00_00_00_00_40_05_0F_FF, 40'h41_00_0F_00_00, 640, 400, 800, 449, 96};
    end

    task set_mode(input integer n);
        m = modes[n];
        out_index(16'h03C4, 8'h00, 8'h01);
        out(16'h03C2, m.misc);
        for (int i = 0; i < 4; i++) out_index(16'h03C4, 8'(i+1), m.seq[(3-i)*8 +: 8]);
        out_index(16'h03C4, 8'h00, 8'h03);
        out_index(16'h03D4, 8'h11, 8'h00);
        for (int i = 0; i < 25; i++) out_index(16'h03D4, 8'(i), m.crtc[(24-i)*8 +: 8]);
        for (int i = 0; i < 9; i++) out_index(16'h03CE, 8'(i), m.gc[(8-i)*8 +: 8]);
        for (int i = 0; i < 16; i++) out_attr(8'(i), 8'(i));
        for (int i = 0; i < 5; i++) out_attr(8'(i+16), m.attr[(4-i)*8 +: 8]);
    endtask


    //
    // Picture: one whole frame from the pins, and what the model says of it
    //
    logic   [17:0]  frame    [0:479][0:719];
    logic   [17:0]  colours  [0:255];
    logic   [7:0]   maps     [0:3][0:65535];    // what the video memory should hold
    logic   [3:0]   shown = 4'h0;               // display enable, as late as the pixels
    integer         x, y, clocks, lines, sync_width, back;

    always @(posedge dot_clock)
        shown <= {shown[2:0], dut.zm18_vga.u_pixels.display_pipe[8]};

    wire hs = hsync ^ m.misc[6];
    wire vs = vsync ^ m.misc[7];

    task capture;
        logic last_hs, started;
        @(posedge vs);
        @(posedge vs);
        x = 0; y = 0; clocks = 0; lines = 0; sync_width = 0; back = -1;
        last_hs = 1'b0; started = 1'b0;
        // To the next VSYNC. Line and sync lengths come from the lines with a picture
        while (~vs | (lines < 10)) begin
            @(negedge dot_clock);
            clocks++;
            if (hs) sync_width++;
            if (hs & ~last_hs) begin
                lines++;
                if (started) begin
                    check("dots across", x, m.width);
                    check("dot clocks in a line", clocks, m.line);
                    y++;
                end
                clocks = 0; sync_width = 1; x = 0; started = 1'b0;
            end
            if (~hs & last_hs) check("width of HSYNC", sync_width, m.sync);
            last_hs = hs;
            if (shown[3]) begin
                if (~started) back = clocks;
                started = 1'b1;
                if (y < 480 && x < 720) frame[y][x] = {red, green, blue};
                x++;
            end
            else check("blank or border is black", {red, green, blue}, 0);
        end
        check("lines in the picture", y, m.height);
        check("lines in all", lines, m.lines);
        $display("  %0d x %0d, line %0d, %0d lines, picture starts %0d after HSYNC", m.width, m.height, m.line, lines, back);
        checks++;
        if (back < m.sync || back + m.width > m.line) begin errors++; $display("FAIL picture under HSYNC"); end
    endtask

    task save(input string name);
        integer file;
        if ($test$plusargs("ppm")) begin
            file = $fopen(name, "wb");
            $fwrite(file, "P6\n%0d %0d\n255\n", m.width, m.height);
            for (int j = 0; j < m.height; j++)
                for (int i = 0; i < m.width; i++)
                    $fwrite(file, "%c%c%c", {frame[j][i][17:12], 2'b00}, {frame[j][i][11:6], 2'b00}, {frame[j][i][5:0], 2'b00});
            $fclose(file);
        end
    endtask

    function automatic logic [7:0] glyph(input logic [7:0] c, input integer row);
        return (c * 8'd29) ^ (8'(row) * 8'd83) ^ (c >> 3);
    endfunction

    // The address of the picture's first byte, panning in dots, and the split screen
    integer start = 0, pan = 0, split = 1023;

    function automatic logic [7:0] pixel(input integer n, input integer px, input integer py);
        integer sx, sy, at;
        logic [7:0] c, a, dots;
        logic bit_on;
        sy = py; at = start; sx = px + pan;
        if (py > split) begin sy = py - split - 1; at = 0; sx = px; end
        case (n)
            0: begin
                at = (at + (sy/16)*80 + sx/9) * 2;
                c  = maps[0][at[15:0]];
                a  = maps[1][at[15:0]];
                dots = glyph(c, sy % 16);
                bit_on = (sx % 9 == 8) ? (dots[0] && c >= 8'hC0 && c < 8'hE0) : dots[7 - sx % 9];
                return bit_on ? {4'h0, a[3:0]} : {5'h00, a[6:4]};
            end
            1: begin
                at = ((sy/2)/2)*80 + ((sy/2)%2)*8192 + (sx/2)/4;
                c  = maps[at%2][16'(at - at%2)];
                return {6'h00, c[(3 - (sx/2)%4)*2 +: 2]};
            end
            2: begin
                at = at + (sy/2)*40 + (sx/2)/8;
                c  = 8'h00;
                for (int i = 0; i < 4; i++) c[i] = maps[i][at[15:0]][7 - (sx/2)%8];
                return c;
            end
            3: begin
                at = at + sy*80 + sx/8;
                c  = 8'h00;
                for (int i = 0; i < 4; i++) c[i] = maps[i][at[15:0]][7 - sx%8];
                return c;
            end
            4: begin
                at = (sy/2)*320 + sx/2;
                return maps[at%4][16'(at - at%4 + (at >> 14)%4)];
            end
            default: begin
                at = at + (sy/2)*80 + (sx/2)/4;
                return maps[(sx/2)%4][at[15:0]];
            end
        endcase
    endfunction

    task compare(input integer n, input string name);
        integer wrong;
        wrong = 0;
        capture;
        for (int j = 0; j < m.height; j++)
            for (int i = 0; i < m.width; i++) begin
                if (frame[j][i] !== colours[pixel(n, i, j)]) begin
                    if (wrong < 5) $display("  %s, x %0d y %0d: %h, not %h", name, i, j, frame[j][i], colours[pixel(n, i, j)]);
                    wrong++;
                end
            end
        check({"wrong pixels, ", name}, wrong, 0);
        save({"vga_", name, ".ppm"});
    endtask


    //
    // The tests
    //
    integer seed = 25;
    logic [7:0] value;
    logic [7:0] latch [0:3];
    logic [7:0] want;

    task load_palette;
        out(16'h03C8, 8'h00);
        for (int i = 0; i < 256; i++) begin
            // The first 16 are the usual ones, the others a sweep
            if (i < 16)
                colours[i] = {({6{i[2]}} & 6'h2A) | ({6{i[3]}} & 6'h15), ({6{i[1]}} & 6'h2A) | ({6{i[3]}} & 6'h15),
                              ({6{i[0]}} & 6'h2A) | ({6{i[3]}} & 6'h15)};
            else
                colours[i] = 18'(i * 32'd12347 + 7);
            out(16'h03C9, {2'b00, colours[i][17:12]});
            out(16'h03C9, {2'b00, colours[i][11:6]});
            out(16'h03C9, {2'b00, colours[i][5:0]});
        end
    endtask

    // Straight into the memory, to save time. The bus has tests of its own.
    task fill_random;
        for (int i = 0; i < 65536; i++) begin
            maps[0][i] = 8'($random(seed)); maps[1][i] = 8'($random(seed));
            maps[2][i] = 8'($random(seed)); maps[3][i] = 8'($random(seed));
            dut.map[0].dram.mem[i] = maps[0][i]; dut.map[1].dram.mem[i] = maps[1][i];
            dut.map[2].dram.mem[i] = maps[2][i]; dut.map[3].dram.mem[i] = maps[3][i];
        end
    endtask

    task registers_test(input logic [15:0] port, input integer first, input integer last);
        logic [7:0] mask;
        for (int i = first; i <= last; i++)
            for (int k = 0; k < 4; k++) begin
                value = (k == 0) ? 8'h55 : (k == 1) ? 8'hAA : (k == 2) ? 8'hFF : 8'h00;
                if (port == 16'h03C0) begin
                    in(16'h03DA); out(16'h03C0, 8'(i)); out(16'h03C0, value);
                    in(16'h03C1);
                    mask = (i < 16) ? 8'h3F : (i == 16) ? 8'hEF : (i == 17) ? 8'hFF : (i == 18) ? 8'h3F : 8'h0F;
                end
                else begin
                    if (port == 16'h03D4 && i < 8) out_index(port, 8'h11, 8'h00);
                    out_index(port, 8'(i), value);
                    in(port + 16'd1);
                    mask = 8'hFF;
                    if (port == 16'h03C4) mask = (i == 0) ? 8'h03 : (i == 1) ? 8'h3F : (i == 2) ? 8'h0F : (i == 3) ? 8'h3F : 8'h0E;
                    if (port == 16'h03CE) mask = (i == 3) ? 8'h1F : (i == 4) ? 8'h03 : (i == 5) ? 8'h7F : (i == 8) ? 8'hFF : 8'h0F;
                end
                check($sformatf("port %h register %h", port, i), {24'h0, data}, {24'h0, value & mask});
            end
    endtask

    initial begin
        for (int i = 0; i < 256; i++) colours[i] = 18'h0;
        m = modes[3];
        repeat (10) @(posedge clock);
        reset = 1'b0;

        //
        $display("Off after reset, and on");
        in(16'h03CC);           check("answer while off", {31'h0, answered}, 0);
        in(16'h0102);           check("answer at 102h without setup", {31'h0, answered}, 0);
        setup_n = 1'b0;
        out(16'h0102, 8'hFF);
        in(16'h0102);           check("102h", {23'h0, answered, data}, 32'h101);
        in(16'h03C3);           check("answer at 3C3h in setup", {31'h0, answered}, 0);
        setup_n = 1'b1;
        in(16'h03C3);           check("3C3h after reset", {23'h0, answered, data}, 32'h101);
        out(16'h03C3, 8'h00);
        in(16'h03C3);           check("3C3h", {23'h0, answered, data}, 32'h100);
        in(16'h03CC);           check("answer while 3C3h is off", {31'h0, answered}, 0);
        out(16'h03C3, 8'h01);
        in(16'h03DA);           check("3DAh in a monochrome mode", {31'h0, answered}, 0);
        in(16'h03BA);           check("3BAh in a monochrome mode", {31'h0, answered}, 1);
        out(16'h03C2, 8'hE3);
        in(16'h03DA);           check("3DAh in a colour mode", {31'h0, answered}, 1);
        in(16'h03BA);           check("3BAh in a colour mode", {31'h0, answered}, 0);
        in(16'h03CC);           check("3CCh", {23'h0, answered, data}, 32'h1E3);
        in(16'h07CC);           check("answer at 7CCh", {31'h0, answered}, 0);

        //
        $display("Registers");
        registers_test(16'h03C4, 0, 4);
        registers_test(16'h03CE, 0, 8);
        registers_test(16'h03D4, 0, 24);
        registers_test(16'h03C0, 0, 20);
        out_index(16'h03D4, 8'h07, 8'h00);
        out_index(16'h03D4, 8'h00, 8'h12);
        out_index(16'h03D4, 8'h11, 8'h80);
        out_index(16'h03D4, 8'h00, 8'h34);
        in(16'h03D5);           check("CRT controller 00h, protected", {24'h0, data}, 32'h12);
        out_index(16'h03D4, 8'h07, 8'hFF);
        in(16'h03D5);           check("CRT controller 07h, protected", {24'h0, data}, 32'h10);

        //
        $display("Palette");
        load_palette;
        out(16'h03C7, 8'h00);
        in(16'h03C7);           check("3C7h after an address for reading", {24'h0, data}, 32'h03);
        in(16'h03C8);           check("3C8h after an address for reading", {24'h0, data}, 32'h01);
        for (int i = 0; i < 256; i++) begin
            in(16'h03C9);       check("red", {24'h0, data}, {26'h0, colours[i][17:12]});
            in(16'h03C9);       check("green", {24'h0, data}, {26'h0, colours[i][11:6]});
            in(16'h03C9);       check("blue", {24'h0, data}, {26'h0, colours[i][5:0]});
        end
        out(16'h03C8, 8'h77);
        in(16'h03C7);           check("3C7h after an address for writing", {24'h0, data}, 32'h00);
        in(16'h03C8);           check("3C8h", {24'h0, data}, 32'h77);
        out(16'h03C6, 8'h5A);
        in(16'h03C6);           check("3C6h", {24'h0, data}, 32'h5A);
        out(16'h03C6, 8'hFF);

        //
        $display("Memory: windows, chains, read and write modes");
        set_mode(3);
        fill_random;
        for (int k = 0; k < 4; k++) begin
            out_index(16'h03CE, 8'h06, 8'(k * 4 + 1));
            peek(24'h09FFFF);   check("9FFFF", {31'h0, answered}, 0);
            peek(24'h0A0000);   check("A0000", {31'h0, answered}, (k < 2) ? 1 : 0);
            peek(24'h0AFFFF);   check("AFFFF", {31'h0, answered}, (k < 2) ? 1 : 0);
            peek(24'h0B0000);   check("B0000", {31'h0, answered}, (k == 0 || k == 2) ? 1 : 0);
            peek(24'h0B8000);   check("B8000", {31'h0, answered}, (k == 0 || k == 3) ? 1 : 0);
            peek(24'h0C0000);   check("C0000", {31'h0, answered}, 0);
            peek(24'h1A0000);   check("1A0000", {31'h0, answered}, 0);
        end
        out_index(16'h03CE, 8'h06, 8'h05);
        out(16'h03C2, 8'hE1);
        peek(24'h0A0000);       check("memory off", {31'h0, answered}, 0);
        out(16'h03C2, 8'hE3);

        for (int k = 0; k < 400; k++) begin
            integer at, wm, func, rot, cmp, care, rm;
            logic [3:0] sr, esr, planes;
            logic [7:0] bits, msk;
            at = $random(seed) & 'hFFFF; wm = $random(seed) & 3; func = $random(seed) & 3; rot = $random(seed) & 7;
            sr = 4'($random(seed)); esr = 4'($random(seed)); planes = 4'($random(seed)); bits = 8'($random(seed)); value = 8'($random(seed));
            cmp = $random(seed) & 15; care = $random(seed) & 15; rm = $random(seed) & 3;
            out_index(16'h03CE, 8'h00, {4'h0, sr});
            out_index(16'h03CE, 8'h01, {4'h0, esr});
            out_index(16'h03CE, 8'h02, 8'(cmp));
            out_index(16'h03CE, 8'h03, 8'(func * 8 + rot));
            out_index(16'h03CE, 8'h04, 8'(rm));
            out_index(16'h03CE, 8'h05, 8'(wm));
            out_index(16'h03CE, 8'h07, 8'(care));
            out_index(16'h03CE, 8'h08, bits);
            out_index(16'h03C4, 8'h02, {4'h0, planes});

            peek({8'h0A, 16'(at)});
            check("read mode 0", {24'h0, data}, {24'h0, maps[rm][at]});
            for (int i = 0; i < 4; i++) latch[i] = maps[i][at];
            out_index(16'h03CE, 8'h05, 8'(wm + 8));
            peek({8'h0A, 16'(at)});
            want = 8'hFF;
            for (int b = 0; b < 8; b++)
                for (int i = 0; i < 4; i++)
                    if (care[i] && latch[i][b] != cmp[i]) want[b] = 1'b0;
            check("read mode 1", {24'h0, data}, {24'h0, want});

            // The write goes to another address, so the latches show
            at = (at + 77) & 'hFFFF;
            poke({8'h0A, 16'(at)}, value);
            for (int i = 0; i < 4; i++) begin
                logic [7:0] turned, v;
                turned = (value >> rot) | 8'({8'h00, value} << (8 - rot));
                msk = (wm == 3) ? bits & turned : bits;
                v = (wm == 2) ? {8{value[i]}} : (wm == 3) ? {8{sr[i]}} : esr[i] ? {8{sr[i]}} : turned;
                case (func)
                    1: v &= latch[i];
                    2: v |= latch[i];
                    3: v ^= latch[i];
                    default: ;
                endcase
                v = (wm == 1) ? latch[i] : (v & msk) | (latch[i] & ~msk);
                if (planes[i]) maps[i][at] = v;
            end
            repeat (3) @(posedge clock);
            for (int i = 0; i < 4; i++) begin
                case (i)
                    0:       want = dut.map[0].dram.mem[at];
                    1:       want = dut.map[1].dram.mem[at];
                    2:       want = dut.map[2].dram.mem[at];
                    default: want = dut.map[3].dram.mem[at];
                endcase
                check($sformatf("write mode %0d, function %0d, map %0d", wm, func, i), {24'h0, want}, {24'h0, maps[i][at]});
            end
        end

        //
        $display("Text");
        set_mode(0);
        fill_random;
        // Characters through the bus: 80 x 25, all 256 of them, no blinking ones
        for (int i = 0; i < 2000; i++) begin
            poke(24'h0B8000 + 24'(2*i), 8'(i * 7));
            poke(24'h0B8001 + 24'(2*i), 8'(i / 5) & 8'h7F);
            maps[0][2*i] = 8'(i * 7);
            maps[1][2*i] = 8'(i / 5) & 8'h7F;
        end
        for (int i = 0; i < 2000; i += 37) begin
            peek(24'h0B8000 + 24'(2*i));    check("character", {24'h0, data}, {24'h0, maps[0][2*i]});
            peek(24'h0B8001 + 24'(2*i));    check("attribute", {24'h0, data}, {24'h0, maps[1][2*i]});
        end
        // Character generators 0 and 5, the second one for bit 3 of the attribute
        out_index(16'h03C4, 8'h02, 8'h04);
        out_index(16'h03C4, 8'h04, 8'h06);
        out_index(16'h03CE, 8'h05, 8'h00);
        out_index(16'h03CE, 8'h06, 8'h04);
        for (int i = 0; i < 256; i++)
            for (int j = 0; j < 16; j++) begin
                poke(24'h0A0000 + 24'(i*32 + j), glyph(8'(i), j));
                poke(24'h0A6000 + 24'(i*32 + j), glyph(8'(i), j));
            end
        out_index(16'h03C4, 8'h03, 8'h24);
        out_index(16'h03C4, 8'h02, 8'h03);
        out_index(16'h03C4, 8'h04, 8'h02);
        out_index(16'h03CE, 8'h05, 8'h10);
        out_index(16'h03CE, 8'h06, 8'h0E);
        out_index(16'h03D4, 8'h0A, 8'h2D);              // no cursor
        compare(0, "text");

        // Cursor, on characters 81: lines 13 and 14
        out_index(16'h03D4, 8'h0A, 8'h0D);
        out_index(16'h03D4, 8'h0F, 8'h51);
        dut.zm18_vga.u_crtc.frames = 5'd0;
        capture;
        for (int j = 12; j < 16; j++)
            for (int i = 0; i < 27; i++) begin
                want = pixel(0, i, 16 + j);
                if (i >= 9 && i < 18 && (j == 13 || j == 14)) want = {4'h0, maps[1][162][3:0]};
                check("cursor", {14'h0, frame[16+j][i]}, {14'h0, colours[want]});
            end
        dut.zm18_vga.u_crtc.frames = 5'd7;
        capture;
        check("cursor blinks", {14'h0, frame[29][10]}, {14'h0, colours[pixel(0, 10, 29)]});
        out_index(16'h03D4, 8'h0A, 8'h2D);

        // Start address, panning and a split screen
        start = 321; pan = 3; split = 199;
        out_index(16'h03D4, 8'h0C, 8'h01);
        out_index(16'h03D4, 8'h0D, 8'h41);
        out_index(16'h03D4, 8'h07, 8'h0F);
        out_index(16'h03D4, 8'h11, 8'h0E);
        out_index(16'h03D4, 8'h07, 8'h0F);
        out_index(16'h03D4, 8'h09, 8'h0F);
        out_index(16'h03D4, 8'h18, 8'd199);
        out_attr(8'h13, 8'h02);
        out_attr(8'h10, 8'h2C);
        for (int i = 2000; i < 2600; i++) dut.map[1].dram.mem[2*i] = dut.map[1].dram.mem[2*i] & 8'h7F;
        for (int i = 2000; i < 2600; i++) maps[1][2*i] = maps[1][2*i] & 8'h7F;
        compare(0, "split");
        start = 0; pan = 0; split = 1023;

        //
        $display("CGA graphics");
        set_mode(1);
        fill_random;
        for (int i = 0; i < 64; i++) begin
            poke(24'h0B8000 + 24'(i), 8'(i * 11));
            maps[i%2][i - i%2] = 8'(i * 11);
        end
        compare(1, "cga");

        //
        $display("16 colours");
        set_mode(2);
        fill_random;
        compare(2, "planar_320");
        set_mode(3);
        compare(3, "planar_640");
        start = 1234; pan = 5;
        out_index(16'h03D4, 8'h0C, 8'(start >> 8));
        out_index(16'h03D4, 8'h0D, 8'(start));
        out_attr(8'h13, 8'h05);
        compare(3, "planar_pan");
        start = 0; pan = 0;

        //
        $display("256 colours");
        set_mode(4);
        for (int i = 0; i < 64000; i++) begin
            value = 8'((i % 320) ^ (i / 320));
            poke(24'h0A0000 + 24'(i), value);
            maps[i%4][i - i%4 + (i >> 14)] = value;
        end
        for (int i = 0; i < 64000; i += 991) begin
            peek(24'h0A0000 + 24'(i));
            check("byte", {24'h0, data}, {24'h0, 8'((i % 320) ^ (i / 320))});
        end
        compare(4, "256");
        set_mode(5);
        fill_random;
        start = 16000; pan = 4;
        out_index(16'h03D4, 8'h0C, 8'(start >> 8));
        out_index(16'h03D4, 8'h0D, 8'(start));
        out_attr(8'h13, 8'h04);
        compare(5, "256_planar");
        start = 0; pan = 0;

        //
        $display("Status and interrupt");
        out_index(16'h03D4, 8'h11, 8'h0E);
        repeat (4) @(posedge clock);
        in(16'h03C2);           check("no interrupt yet", {24'h0, data & 8'h80}, 0);
        out_index(16'h03D4, 8'h11, 8'h1E);              // clear off, enabled
        check("interrupt line before retrace", {31'h0, vga_irq}, 0);
        @(posedge vs);
        repeat (8) @(posedge clock);
        check("interrupt line", {31'h0, vga_irq}, 1);
        in(16'h03C2);           check("interrupt flag", {24'h0, data & 8'h80}, 32'h80);
        in(16'h03DA);           check("retrace in 3DAh", {24'h0, data & 8'h09}, 32'h09);
        out_index(16'h03D4, 8'h11, 8'h0E);
        repeat (4) @(posedge clock);
        check("interrupt line, cleared", {31'h0, vga_irq}, 0);
        wait (shown[3]);
        repeat (8) @(posedge clock);
        in(16'h03DA);           check("picture in 3DAh", {24'h0, data & 8'h09}, 0);

        // Monitor sense. Colour 0 is all over a black picture.
        for (int i = 0; i < 65536; i++) begin
            dut.map[0].dram.mem[i] = 8'h00; dut.map[1].dram.mem[i] = 8'h00;
            dut.map[2].dram.mem[i] = 8'h00; dut.map[3].dram.mem[i] = 8'h00;
        end
        for (int k = 0; k < 4; k++) begin
            out(16'h03C8, 8'h00);
            out(16'h03C9, (k == 1) ? 8'h2D : 8'h14);
            out(16'h03C9, (k == 2) ? 8'h2D : 8'h14);
            out(16'h03C9, (k == 3) ? 8'h2D : 8'h14);
            wait (~shown[3]);
            wait (shown[3]);
            repeat (10) @(posedge clock);
            in(16'h03C2);       check("monitor sense", {24'h0, data & 8'h10}, (k == 0) ? 32'h10 : 32'h00);
        end

        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("FAIL: it takes too long");
        $finish;
    end

endmodule
