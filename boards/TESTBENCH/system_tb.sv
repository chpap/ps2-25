//
// System board of the Model 25 286 in nexys_a7_top, running system_test.S from the
// ROM socket.
//
// This bench is the FPGA board and an adapter card: it answers DMA, pulls IO CH CK
// and holds the 8042's A20 pin low, so that port 92h can be seen to work. There is an SD card
// with a diskette in its slot.
//
//   ./run_tests.sh system
//

`timescale 1ns/1ps

module system_tb;

    logic       clk100 = 1'b0;
    logic       button_n = 1'b1;
    wire  [6:0] led;
    wire  [7:0] an;
    wire        ca, cb, cc, cd, ce, cf, cg, dp, aud_pwm, aud_sd;
    integer     errors = 0;
    integer     wrong_bytes = 0;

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

    // SD card with 1.44 MB in drive A
    wire            sd_power_n, sd_sck, sd_cmd, sd_miso;
    wire    [3:0]   sd_dat;

    assign  sd_dat[0] = sd_miso;

    localparam logic [63:0]  MAGIC  = "PCXTDISK";
    localparam logic [127:0] DRIVES = 128'h0150_0212_0008_0000_0000_0000_0000_0000;

    sd_card sd (.power_n(sd_power_n), .sck(sd_sck), .cs_n(sd_dat[3]), .mosi(sd_cmd), .miso(sd_miso));

    initial begin
        for (int i = 0; i < 6144*512; i++) sd.data[i] = 8'(i * 167 ^ (i >> 8) * 59);
        for (int i = 0; i < 8; i++) sd.data[i] = MAGIC[8*(7-i) +: 8];
        sd.data[8] = 8'd1;
        for (int i = 0; i < 16; i++) sd.data[16+i] = DRIVES[8*(15-i) +: 8];
    end

    nexys_a7_top #(
        .PWR_GOOD_BITS  (6),
        .ROM_FILE       ("system_test.bin.mem"),
        .RTC_XTAL_HZ    (3_276_800),
        .SD_CLOCKS_PER_MS (200)
    ) dut (
        .CLK100MHZ  (clk100),
        .CPU_RESETN (button_n),
        .SW         (1'b0),
        .LED        (led),
        .SD_RESET(sd_power_n), .SD_SCK(sd_sck), .SD_CMD(sd_cmd), .SD_DAT(sd_dat),
        .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp),
        .AN         (an),
        .PS2_CLK    (ps2_clk),
        .PS2_DATA   (ps2_data),
        .MOUSE_CLK  (mouse_clk),
        .MOUSE_DATA (mouse_data),
        .ddr2_dq(), .ddr2_dqs_p(), .ddr2_dqs_n(), .ddr2_addr(), .ddr2_ba(), .ddr2_ras_n(), .ddr2_cas_n(),
        .ddr2_we_n(), .ddr2_ck_p(), .ddr2_ck_n(), .ddr2_cke(), .ddr2_cs_n(), .ddr2_dm(), .ddr2_odt(),
        .VGA_R(), .VGA_G(), .VGA_B(), .VGA_HS(), .VGA_VS(),
        .AUD_PWM    (aud_pwm),
        .AUD_SD     (aud_sd)
    );

    always #5 clk100 = ~clk100;

    wire clock = dut.clock;

    task check(input integer got, input integer want, input string what);
        if (got !== want) begin
            errors = errors + 1;
            $display("FAIL: %s: got %0h, expected %0h", what, got, want);
        end
    endtask


    //
    // Adapter card
    //
    logic           prev_iow_n = 1'b1;
    logic           card_from_card = 1'b0;  // channel 2: card to memory
    integer         card_left = 0;          // transfers still to ask for
    logic           card_words = 1'b0;
    logic [7:0]     card_next = 8'h40;
    logic [7:0]     card_wrong = 8'h00;
    logic           card_oe = 1'b0;
    logic [15:0]    card_d = 16'hFFFF;
    logic [7:0]     card_drq = 8'h00;
    logic           card_ck_n = 1'b1;
    logic           prev_dack = 1'b1;
    logic [7:0]     card_seen = 8'h00;
    integer         tc_count = 0;
    logic           prev_tc = 1'b0;

    wire            dack = dut.dack_n[2] & dut.dack_n[5];

    always @(posedge clock) begin
        prev_iow_n   <= dut.cpu_iow_n;
        prev_dack    <= dack;
        prev_tc      <= dut.tc;
        card_ck_n    <= 1'b1;

        if (dut.tc & ~prev_tc) tc_count <= tc_count + 1;

        if (~dut.cpu_iow_n & prev_iow_n) begin
            case (dut.cpu_sa[15:0])
                16'h02F0: card_ck_n <= 1'b0;
                16'h02F1: begin card_left <= 7; card_from_card <= 1; card_words <= 0; card_next <= 8'h40; end
                16'h02F2: begin card_left <= 7; card_from_card <= 0; card_words <= 0; card_next <= 8'h40; card_wrong <= 0; end
                16'h02F3: begin card_left <= 4; card_from_card <= 1; card_words <= 1; card_next <= 8'h40; end
                default: ;
            endcase
        end

        // DRQ drops at DACK, and comes back once that transfer is over
        card_drq <= 8'h00;
        if (card_left > 0 && dack && prev_dack) card_drq[card_words ? 5 : 2] <= 1'b1;

        if (dut.aen & ~dut.dma_iow_n) card_seen <= dut.sd[7:0];

        if (dack & ~prev_dack) begin
            card_left <= card_left - 1;
            card_next <= card_next + (card_words ? 8'd2 : 8'd1);
            if (~card_from_card && card_seen !== card_next) card_wrong <= card_wrong + 1;
        end
    end

    always_comb begin
        card_d  = {card_words ? card_next + 8'd1 : 8'hFF, card_next};
        card_oe = ~dut.ior_n & ~dack;
        if (~dut.cpu_ior_n && dut.cpu_sa[15:0] == 16'h02F4) begin
            card_d  = {8'hFF, card_wrong};
            card_oe = 1'b1;
        end
    end

    // A force takes its value only once in Verilator, so force again on each change
    always @(card_d, card_oe, card_drq, card_ck_n) begin
        force dut.slot_sd    = card_d;
        force dut.slot_sd_oe = card_oe;
        force dut.slot_drq   = card_drq;
        force dut.io_ch_ck_n = card_ck_n;
    end


    //
    // Bus checks: only one driver, one command at a time, and the address and data
    // hold while a command is on
    //
    logic           prev_command = 1'b0;
    logic [23:0]    prev_sa;
    integer         bus_cycles = 0;
    integer         cpu_resets = 0;
    logic           prev_cpu_reset = 1'b1;

    wire    [4:0]   cpu_commands = ~{dut.cpu_memr_n, dut.cpu_memw_n, dut.cpu_ior_n, dut.cpu_iow_n, dut.inta_n};
    wire            command = |cpu_commands;

    always @(negedge clock) begin
        if ($countones(cpu_commands) > 1) check($countones(cpu_commands), 1, "CPU commands at once");
        if (dut.aen && command) check(1, 0, "CPU command during DMA");
        if ($countones({dut.sb1_sd_oe, dut.sb3_sd_oe, dut.sb4_sd_oe, dut.sb5_sd_oe, dut.sb6_sd_oe, card_oe}) > 1 && ~dut.aen)
            check(1, 0, "two drivers on the data bus");
        if (command && prev_command) check(dut.sa, prev_sa, "address during a command");
        prev_command = command;
        prev_sa      = dut.sa;
        if (dut.ale) bus_cycles++;
        if (dut.u_sb2.cpu_reset & ~prev_cpu_reset) cpu_resets++;
        prev_cpu_reset = dut.u_sb2.cpu_reset;
    end


    //
    // First fetch, and wait states
    //
    integer     ram_max = 0;
    integer     first_a = -1;
    integer     command_clocks = 0;
    logic       timing_io = 1'b0;
    logic       timing_inta = 1'b0;
    logic       timing_rom = 1'b0;
    logic       timing_empty = 1'b0;
    integer     ram_min = 99, rom_min = 99, empty_min = 99, io_min = 99;

    always @(negedge clock) begin
        if (first_a < 0 && ~dut.cpu_memr_n) first_a = dut.sa;
        if (command) begin
            command_clocks++;
            timing_io    = ~dut.cpu_ior_n | ~dut.cpu_iow_n;
            timing_inta  = ~dut.inta_n;
            timing_rom   = ~dut.rom_cs_n;
            timing_empty = ~dut.f16;
        end
        else begin
            if (command_clocks > 0) begin
                if (timing_io) begin if (command_clocks < io_min) io_min = command_clocks; end
                else if (~timing_inta) begin
                    if (timing_rom)        begin if (command_clocks < rom_min)   rom_min   = command_clocks; end
                    else if (timing_empty) begin if (command_clocks < empty_min) empty_min = command_clocks; end
                    else begin
                        if (command_clocks < ram_min) ram_min = command_clocks;
                        if (command_clocks > ram_max) ram_max = command_clocks;
                    end
                end
            end
            command_clocks = 0;
        end
    end


    logic [7:0] code = 8'h00;
    logic [7:0] step = 8'h00;

    initial begin
        #400;
        check(led[0], 0, "POWER GOOD before the clock is locked");
        wait (dut.locked);
        wait (dut.u_sb2.reset === 1'b0);
        check(led[0], 1, "POWER GOOD");

        while (code != 8'hAA && code != 8'hFF) begin
            @(dut.post_code);
            code = dut.post_code;
            if (code != 8'hFF) step = code;
            // From the second step on, port 92h alone controls A20
            if (code == 8'h02) force dut.kbc_a20 = 1'b0;
            if (code == 8'h10) release dut.kbc_a20;
        end

        if (code == 8'hFF) begin
            errors++;
            $display("FAIL: program step %02h", step);
        end
        repeat (1000) @(negedge clock);
        check(led[1], 1, "halted LED at the end");
        check(first_a, 24'hFFFFF0, "first fetch");
        check(ram_min, 4, "clocks of a RAM command, one wait state");
        check(ram_max > 10 && ram_max < 40, 1, "clocks of the slowest RAM command");
        $display("slowest RAM command: %0d clocks", ram_max);
        check(rom_min, 6, "clocks of a ROM command, two wait states");
        check(empty_min, 9, "clocks of the first byte of a word from empty memory, four wait states");
        check(io_min, 9, "clocks of the first byte of a word I/O cycle, four wait states");
        check(tc_count, 5, "terminal counts");
        check(cpu_resets, 3, "CPU resets by shutdown, port 92h and the 8042");
        check(keyboard.last_received, 8'hFF, "byte that the keyboard got");
        check(mouse.last_received, 8'hF4, "byte that the mouse got");
        // Track 1: sector 5 of side 0, which was copied to sector 6 of side 1
        for (int i = 0; i < 512; i++)
            if (sd.data[(2048 + 36 + 18 + 5)*512 + i] !== sd.data[(2048 + 36 + 4)*512 + i]) wrong_bytes++;
        check(wrong_bytes, 0, "bytes that differ on the diskette");
        check(sd.writes, 1, "sectors written to the diskette");
        check(sd.errors, 0, "errors of the SD card");
        check(led[4], 1, "light for the SD card");
        check(aud_sd, 1, "speaker amplifier on");

        // The display shows A twice
        for (int i = 0; i < 2; i++) begin
            wait (an == (i == 0 ? 8'hFE : 8'hFD));
            @(negedge clock) check({cg, cf, ce, cd, cc, cb, ca}, 7'b0001000, "display");
        end

        // The button is a power switch
        button_n = 1'b0;
        repeat (6) @(negedge clock);
        check(led[0], 0, "button drops POWER GOOD");
        button_n = 1'b1;
        first_a = -1;
        repeat (300) @(negedge clock);
        check(led[0], 1, "POWER GOOD returns");
        check(first_a, 24'hFFFFF0, "first fetch after the button");

        if (errors == 0)
            $display("RESULT: PASS (%0d bus cycles)", bus_cycles);
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    initial begin
        #120_000_000;
        $display("FAIL: TIMEOUT in step %02h at %06h", step, dut.sa);
        $display("RESULT: FAIL");
        $finish;
    end

endmodule
