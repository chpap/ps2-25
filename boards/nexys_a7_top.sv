//
// nexys_a7_top
// TOP LEVEL FOR THE DIGILENT NEXYS A7 (ARTIX-7, FORMERLY NEXYS 4 DDR)
//
// IBM PS/2 Model 25 286 (8525-006/-036). This file holds what the FPGA board has
// to provide in place of the crystals and the power supply, and joins the parts of
// the system board. Those are split by sheet of the Model 30 286 schematic:
// sb1 memory, sb2 processor, sb3 keyboard, mouse and diskette, sb4 system I/O, sb5
// clock/calendar and sb6 VGA.
//
//   clock      20 MHz: CLK of the 80286, which runs at 10 MHz. All of the
//              system board uses it
//   dot_clock  25.175 or 28.322 MHz, for the picture. The VGA picks one
//   pwr_good   POWER GOOD from the power supply; pressing CPU RESET drops it,
//              like switching the machine off and on again
//
// The BIOS ROM is a file made by scripts/download_roms.sh and
// scripts/rom_to_mem.sh.
//
// The keyboard is a USB one in the USB HOST connector. The board turns it into a PS/2
// keyboard. The mouse is a PS/2 one, on a Pmod PS2 in the top row of JA.
//
// The diskettes are images on the SD card, which scripts/make_sd_image.sh makes. The
// machine boots from drive A. SW[0] up means that there is a drive B: set it before power
// on or CPU RESET.
//
// Not here yet: the fixed disk controller, the serial and parallel
// ports, the 80287 and the expansion slots. Their interrupts and DMA requests are tied
// off, reads from them return FF, and writes to them do nothing.
//
// RAM is in the DDR2 of the board, up to 4 MB, through the memory controller that
// scripts/create_mig.tcl makes in Vivado.
//
// The VGA connector has 4 bits for each colour. The palette of the VGA has 6, and the
// lower two are left out.
//
// Pins are in nexys_a7.xdc, but those of the DDR2 are in the memory controller.
// Benches: boards/TESTBENCH/run_tests.sh
//

`default_nettype none

module nexys_a7_top #(
    // POWER GOOD delay is 2^PWR_GOOD_BITS clocks: 210 ms, which also debounces
    // the button. The benches shorten it.
    parameter   PWR_GOOD_BITS   = 22,

    // The file in the ROM socket, empty for an empty socket. 33F5381 (06/28/89)
    // or 27F4092 (08/25/88).
    parameter   ROM_FILE        = "33f5381.zm46.mem",

    // Size of the SIMMs that the BIOS is told of: 00 = 4 MB, 01 = 2 MB, 10 = 1 MB,
    // 11 = 512 KB
    parameter   PRESENCE_DETECT = 2'b00,

    // Crystal of the clock/calendar. The benches raise it.
    parameter   RTC_XTAL_HZ     = 32_768,

    // Clocks in a millisecond of the SD card's waits. The benches shorten it.
    parameter   SD_CLOCKS_PER_MS = 20_000,

    // Video memory: 16 for 256 KB, 15 for 128 KB. The A7-50T has block RAM for 128 KB
    // only, which is enough for all modes but those of 640 x 480.
    parameter   VGA_MAP_BITS    = 16
) (
    input   wire            CLK100MHZ,
    input   wire            CPU_RESETN,     // red button, low when pressed

    input   wire            SW,             // SW[0] of the board: drive B is there

    output  wire    [6:0]   LED,

    // Seven segment display: the POST code
    output  wire            CA, CB, CC, CD, CE, CF, CG, DP,
    output  logic   [7:0]   AN,

    // USB HOST connector: the keyboard
    inout   wire            PS2_CLK,
    inout   wire            PS2_DATA,

    // Pmod JA, pins 1 and 3: the mouse
    inout   wire            MOUSE_DATA,
    inout   wire            MOUSE_CLK,

    // VGA connector
    output  logic   [3:0]   VGA_R,
    output  logic   [3:0]   VGA_G,
    output  logic   [3:0]   VGA_B,
    output  logic           VGA_HS,
    output  logic           VGA_VS,

    // SD card, in SPI mode: the diskettes
    output  wire            SD_RESET,       // 1 = the card has no power
    output  wire            SD_SCK,
    output  wire            SD_CMD,         // to the card
    inout   wire    [3:0]   SD_DAT,         // [0] from the card, [3] card select

    // DDR2 memory
    inout   wire    [15:0]  ddr2_dq,
    inout   wire    [1:0]   ddr2_dqs_p,
    inout   wire    [1:0]   ddr2_dqs_n,
    output  wire    [12:0]  ddr2_addr,
    output  wire    [2:0]   ddr2_ba,
    output  wire            ddr2_ras_n,
    output  wire            ddr2_cas_n,
    output  wire            ddr2_we_n,
    output  wire    [0:0]   ddr2_ck_p,
    output  wire    [0:0]   ddr2_ck_n,
    output  wire    [0:0]   ddr2_cke,
    output  wire    [0:0]   ddr2_cs_n,
    output  wire    [1:0]   ddr2_dm,
    output  wire    [0:0]   ddr2_odt,

    // Headphone jack: the speaker
    output  wire            AUD_PWM,
    output  wire            AUD_SD
);

    localparam  CLOCK_HZ = 20_000_000;

    //
    // 100 MHz -> 20 MHz, and 200 MHz for the DDR2 controller
    //
    wire            clkfb_out;
    wire            clkfb;
    wire            clock_mmcm;
    wire            clock;
    wire            clock_200_mmcm;
    wire            clock_200;
    wire            locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD      (10.0),
        .DIVCLK_DIVIDE      (1),
        .CLKFBOUT_MULT_F    (10.0),         // VCO at 1000 MHz
        .CLKOUT0_DIVIDE_F   (50.0),
        .CLKOUT1_DIVIDE     (5)
    ) u_mmcm (
        .CLKIN1     (CLK100MHZ),
        .CLKFBIN    (clkfb),
        .CLKFBOUT   (clkfb_out),
        .CLKFBOUTB  (),
        .CLKOUT0    (clock_mmcm),
        .CLKOUT0B   (),
        .CLKOUT1    (clock_200_mmcm),
        .CLKOUT1B   (),
        .CLKOUT2    (),
        .CLKOUT2B   (),
        .CLKOUT3    (),
        .CLKOUT3B   (),
        .CLKOUT4    (),
        .CLKOUT5    (),
        .CLKOUT6    (),
        .LOCKED     (locked),
        .PWRDWN     (1'b0),
        .RST        (1'b0)
    );

    BUFG u_bufg_fb      (.I(clkfb_out),  .O(clkfb));
    BUFG u_bufg_clock   (.I(clock_mmcm), .O(clock));
    BUFG u_bufg_200     (.I(clock_200_mmcm), .O(clock_200));


    //
    // Y2 and Y3 of sheet 6, the dot clocks: 25.1736 and 28.3203 MHz, which is 0.006%
    // less than the crystals
    //
    wire            clock_100;
    wire            clkfb_vga_out;
    wire            clkfb_vga;
    wire            clock_25_mmcm;
    wire            clock_28_mmcm;
    wire            locked_vga;
    wire            dot_clock_28;
    wire            dot_clock;

    BUFG u_bufg_100     (.I(CLK100MHZ), .O(clock_100));

    MMCME2_BASE #(
        .CLKIN1_PERIOD      (10.0),
        .DIVCLK_DIVIDE      (2),
        .CLKFBOUT_MULT_F    (18.125),       // VCO at 906.25 MHz
        .CLKOUT0_DIVIDE_F   (36.0),
        .CLKOUT1_DIVIDE     (32)
    ) u_mmcm_vga (
        .CLKIN1     (clock_100),
        .CLKFBIN    (clkfb_vga),
        .CLKFBOUT   (clkfb_vga_out),
        .CLKFBOUTB  (),
        .CLKOUT0    (clock_25_mmcm),
        .CLKOUT0B   (),
        .CLKOUT1    (clock_28_mmcm),
        .CLKOUT1B   (),
        .CLKOUT2    (),
        .CLKOUT2B   (),
        .CLKOUT3    (),
        .CLKOUT3B   (),
        .CLKOUT4    (),
        .CLKOUT5    (),
        .CLKOUT6    (),
        .LOCKED     (locked_vga),
        .PWRDWN     (1'b0),
        .RST        (1'b0)
    );

    BUFG    u_bufg_fb_vga   (.I(clkfb_vga_out), .O(clkfb_vga));
    BUFGMUX u_bufg_dot      (.I0(clock_25_mmcm), .I1(clock_28_mmcm), .S(dot_clock_28), .O(dot_clock));


    //
    // POWER GOOD: goes high once the clocks are locked, the DDR2 is ready and the button
    // has been up for the whole delay
    //
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]                   locked_sync = 2'b00;
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]                   button_n_sync = 2'b00;
    logic   [PWR_GOOD_BITS-1:0]     pwr_good_count = '0;
    logic                           pwr_good = 1'b0;
    wire                            ddr2_ready;

    always_ff @(posedge clock) begin
        locked_sync   <= {locked_sync[0], locked & locked_vga & ddr2_ready};
        button_n_sync <= {button_n_sync[0], CPU_RESETN};
    end

    always_ff @(posedge clock) begin
        if (~locked_sync[1] | ~button_n_sync[1]) begin
            pwr_good_count <= '0;
            pwr_good       <= 1'b0;
        end
        else if (&pwr_good_count)
            pwr_good       <= 1'b1;
        else
            pwr_good_count <= pwr_good_count + 1'b1;
    end


    //
    // Timer clock: 14.31818 MHz / 12 = 1.193182 MHz
    //
    // It toggles at twice that, 21/176 of 20 MHz, which is exact.
    //
    logic   [7:0]   timer_sum = 8'd0;
    logic           timer_clk = 1'b0;

    always_ff @(posedge clock) begin
        if (timer_sum >= 8'd176 - 8'd21) begin
            timer_sum <= timer_sum - (8'd176 - 8'd21);
            timer_clk <= ~timer_clk;
        end
        else
            timer_sum <= timer_sum + 8'd21;
    end


    //
    // System bus
    //
    // Released command lines read 1, so the drivers can be ANDed. Data that
    // nothing drives reads FF.
    //
    wire            reset;
    wire            hold;
    wire            hlda;
    wire            aen;
    wire            intr;
    wire            nmi;
    wire            hot_reset;
    wire            a20_gate;
    wire            password_lock;
    wire            rom_cs_n;
    wire            f16;
    wire            ram_cs_n;
    wire            ram_ready;
    wire    [15:0]  ram_d;
    wire    [2:0]   ram_sel;
    wire    [4:0]   bank_on;
    wire            ale;
    wire            halted;
    wire            inta_n;

    wire    [23:0]  cpu_sa;
    wire            cpu_sbhe_n;
    wire    [15:0]  cpu_sd;
    wire            cpu_memr_n;
    wire            cpu_memw_n;
    wire            cpu_ior_n;
    wire            cpu_iow_n;

    wire    [23:0]  dma_sa;
    wire            dma_sbhe_n;
    wire            dma_memr_n;
    wire            dma_memw_n;
    wire            dma_ior_n;
    wire            dma_iow_n;
    wire    [7:0]   dack_n;
    wire            tc;

    wire    [15:0]  sb1_sd;
    wire            sb1_sd_oe;
    wire    [7:0]   sb3_sd;
    wire            sb3_sd_oe;
    wire    [7:0]   sb4_sd;
    wire            sb4_sd_oe;
    wire    [7:0]   sb5_sd;
    wire            sb5_sd_oe;
    wire    [7:0]   sb6_sd;
    wire            sb6_sd_oe;

    wire    [23:0]  sa      = aen ? dma_sa : cpu_sa;
    wire            sbhe_n  = aen ? dma_sbhe_n : cpu_sbhe_n;
    wire            memr_n  = cpu_memr_n & (dma_memr_n | ~aen);
    wire            memw_n  = cpu_memw_n & (dma_memw_n | ~aen);
    wire            ior_n   = cpu_ior_n  & (dma_ior_n  | ~aen);
    wire            iow_n   = cpu_iow_n  & (dma_iow_n  | ~aen);

    // Expansion slots, empty. The benches force these to be an adapter card.
    wire    [15:0]  slot_sd     = 16'hFFFF;
    wire            slot_sd_oe  = 1'b0;
    wire    [7:0]   slot_drq    = 8'h00;
    wire            io_ch_rdy   = 1'b1;
    wire            io_ch_ck_n  = 1'b1;

    // DMA 1 moves bytes on SD7-SD0, but odd bytes of memory are on SD15-SD8, so
    // they cross over
    wire            dma_byte    = aen & (dack_n[7:5] == 3'b111);
    wire            dma_odd     = dma_byte & sa[0];

    // Data that a card gets
    wire    [15:0]  read_sd     = sb1_sd_oe  ? sb1_sd :
                                  sb3_sd_oe  ? {8'hFF, sb3_sd} :
                                  sb4_sd_oe  ? {8'hFF, sb4_sd} :
                                  sb5_sd_oe  ? {8'hFF, sb5_sd} :
                                  sb6_sd_oe  ? {8'hFF, sb6_sd} :
                                  slot_sd_oe ? slot_sd : 16'hFFFF;
    wire    [15:0]  sd          = ~aen & (~memw_n | ~iow_n) ? cpu_sd :
                                  dma_odd & sb1_sd_oe ? {sb1_sd[15:8], sb1_sd[15:8]} : read_sd;

    // Data that memory gets
    wire    [15:0]  dma_sd      = sb3_sd_oe ? {8'hFF, sb3_sd} : slot_sd;
    wire    [15:0]  write_sd    = ~aen    ? cpu_sd :
                                  dma_odd ? {dma_sd[7:0], dma_sd[7:0]} : dma_sd;

    // Data that the diskette controller gets: from the CPU, or from memory by DMA
    wire    [7:0]   sb3_sd_in   = ~aen      ? cpu_sd[7:0] :
                                  sb6_sd_oe ? sb6_sd :
                                  dma_odd   ? sb1_sd[15:8] : sb1_sd[7:0];


    //
    // Sheet 1: RAM, ROM, port 61h and NMI
    //
    wire            refresh_req;
    wire            timer_2_out;
    wire            speaker;
    wire            kybd_cs_n;
    wire            rtc_as;
    wire            rtc_ds_n;
    wire            rtc_rw_n;

    sb1 #(
        .ROM_FILE       (ROM_FILE)
    ) u_sb1 (
        .clock          (clock),
        .reset          (reset),

        .sa             (sa),
        .sbhe_n         (sbhe_n),
        .aen            (aen),
        .sd_in          (write_sd),
        .sd_out         (sb1_sd),
        .sd_oe          (sb1_sd_oe),
        .memr_n         (memr_n),
        .memw_n         (memw_n),
        .ior_n          (ior_n),
        .iow_n          (iow_n),

        .ram_cs_n       (ram_cs_n),
        .md_in          (ram_d),

        .rom_cs_n       (rom_cs_n),
        .f16            (f16),
        .nmi            (nmi),

        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),
        .password_lock  (password_lock),
        .ram_sel        (ram_sel),
        .bank_on        (bank_on),

        .kybd_cs_n      (kybd_cs_n),

        .rtc_as         (rtc_as),
        .rtc_ds_n       (rtc_ds_n),
        .rtc_rw_n       (rtc_rw_n),

        .io_ch_ck_n     (io_ch_ck_n),
        .speaker        (speaker)
    );


    //
    // J9 and J10 on sheet 1: RAM, in the DDR2
    //
    wire            ui_clk;
    wire            ui_reset;
    wire    [26:0]  app_addr;
    wire    [2:0]   app_cmd;
    wire            app_en;
    wire            app_rdy;
    wire    [127:0] app_wdf_data;
    wire    [15:0]  app_wdf_mask;
    wire            app_wdf_wren;
    wire            app_wdf_end;
    wire            app_wdf_rdy;
    wire    [127:0] app_rd_data;
    wire            app_rd_data_valid;

    ddr2_ram u_ddr2_ram (
        .clock              (clock),
        .cs_n               (ram_cs_n),
        .a                  (sa[22:0]),
        .be_n               ({sbhe_n, sa[0]}),
        .rd_n               (memr_n),
        .wr_n               (memw_n),
        .d_in               (write_sd),
        .d_out              (ram_d),
        .ready              (ram_ready),

        .ui_clk             (ui_clk),
        .ui_reset           (ui_reset),
        .app_addr           (app_addr),
        .app_cmd            (app_cmd),
        .app_en             (app_en),
        .app_rdy            (app_rdy),
        .app_wdf_data       (app_wdf_data),
        .app_wdf_mask       (app_wdf_mask),
        .app_wdf_wren       (app_wdf_wren),
        .app_wdf_end        (app_wdf_end),
        .app_wdf_rdy        (app_wdf_rdy),
        .app_rd_data        (app_rd_data),
        .app_rd_data_valid  (app_rd_data_valid)
    );

    mig_ddr2 u_mig (
        .ddr2_dq                (ddr2_dq),
        .ddr2_dqs_p             (ddr2_dqs_p),
        .ddr2_dqs_n             (ddr2_dqs_n),
        .ddr2_addr              (ddr2_addr),
        .ddr2_ba                (ddr2_ba),
        .ddr2_ras_n             (ddr2_ras_n),
        .ddr2_cas_n             (ddr2_cas_n),
        .ddr2_we_n              (ddr2_we_n),
        .ddr2_ck_p              (ddr2_ck_p),
        .ddr2_ck_n              (ddr2_ck_n),
        .ddr2_cke               (ddr2_cke),
        .ddr2_cs_n              (ddr2_cs_n),
        .ddr2_dm                (ddr2_dm),
        .ddr2_odt               (ddr2_odt),

        // 200 MHz, which is its reference clock too
        .sys_clk_i              (clock_200),
        .sys_rst                (locked),           // active low
        .init_calib_complete    (ddr2_ready),

        .ui_clk                 (ui_clk),
        .ui_clk_sync_rst        (ui_reset),
        .app_addr               (app_addr),
        .app_cmd                (app_cmd),
        .app_en                 (app_en),
        .app_rdy                (app_rdy),
        .app_wdf_data           (app_wdf_data),
        .app_wdf_mask           (app_wdf_mask),
        .app_wdf_wren           (app_wdf_wren),
        .app_wdf_end            (app_wdf_end),
        .app_wdf_rdy            (app_wdf_rdy),
        .app_rd_data            (app_rd_data),
        .app_rd_data_valid      (app_rd_data_valid),
        .app_rd_data_end        (),
        .app_sr_req             (1'b0),
        .app_ref_req            (1'b0),
        .app_zq_req             (1'b0),
        .app_sr_active          (),
        .app_ref_ack            (),
        .app_zq_ack             ()
    );


    //
    // Sheet 2: processor and bus control
    //
    // The RAM and ROM of the board have 16 bits. The VGA and all I/O so far have
    // 8, and so does an address with nothing there, as no card pulls MEM CS16 or I/O CS16.
    //
    wire            memory_cycle = ~cpu_memr_n | ~cpu_memw_n;

    sb2 u_sb2 (
        .clock          (clock),

        .pwr_good       (pwr_good),
        .reset          (reset),
        .hot_reset      (hot_reset),

        .intr           (intr),
        .nmi            (nmi),
        .hold           (hold),
        .hlda           (hlda),

        .a20_gate       (a20_gate),
        .cs16_n         (~(memory_cycle & f16)),
        .rom_cs_n       (rom_cs_n),
        .io_ch_rdy      (io_ch_rdy & ram_ready),

        .sa             (cpu_sa),
        .sbhe_n         (cpu_sbhe_n),
        .sa_oe          (),
        .sd_in          (read_sd),
        .sd_out         (cpu_sd),
        .sd_oe          (),
        .memr_n         (cpu_memr_n),
        .memw_n         (cpu_memw_n),
        .ior_n          (cpu_ior_n),
        .iow_n          (cpu_iow_n),
        .inta_n         (inta_n),
        .ale            (ale),

        .halted         (halted)
    );


    //
    // Sheet 3: keyboard, mouse and diskette
    //
    wire            kb_clock_low;
    wire            kb_data_low;
    wire            ms_clock_low;
    wire            ms_data_low;
    wire            kbc_reset_n;
    wire            kbc_a20;
    wire            keyboard_irq;
    wire            mouse_irq;
    wire            diskette_irq;
    wire            diskette_drq;

    wire    [1:0]   fdd_select_n;
    wire            fdd_step_n;
    wire            fdd_direction_n;
    wire            fdd_head_1_n;
    wire    [1:0]   fdd_data_rate;
    wire            fdd_track_0_n;
    wire            fdd_write_protect_n;
    wire            fdd_disk_change_n;
    wire    [6:0]   fdd_track;
    wire    [7:0]   fdd_sectors;
    wire            fdd_start;
    wire            fdd_write_sector;
    wire    [7:0]   fdd_sector;
    wire            fdd_busy;
    wire            fdd_done;
    wire            fdd_error;
    wire    [8:0]   fdd_buffer_address;
    wire    [7:0]   fdd_buffer_wdata;
    wire            fdd_buffer_write;
    wire    [7:0]   fdd_buffer_rdata;

    sb3 #(
        .CLOCK_HZ       (CLOCK_HZ)
    ) u_sb3 (
        .clock          (clock),
        .reset          (reset),

        .kybd_cs_n      (kybd_cs_n),
        .sa             (sa[9:0]),
        .aen            (aen),
        .ior_n          (ior_n),
        .iow_n          (iow_n),
        .sd_in          (sb3_sd_in),
        .sd_out         (sb3_sd),
        .sd_oe          (sb3_sd_oe),

        .presence_detect(PRESENCE_DETECT),

        .kb_clock_in    (PS2_CLK),
        .kb_clock_low   (kb_clock_low),
        .kb_data_in     (PS2_DATA),
        .kb_data_low    (kb_data_low),
        .ms_clock_in    (MOUSE_CLK),
        .ms_clock_low   (ms_clock_low),
        .ms_data_in     (MOUSE_DATA),
        .ms_data_low    (ms_data_low),

        .fdd_select_n   (fdd_select_n),
        .fdd_step_n     (fdd_step_n),
        .fdd_direction_n(fdd_direction_n),
        .fdd_head_1_n   (fdd_head_1_n),
        .fdd_data_rate  (fdd_data_rate),
        .fdd_track_0_n  (fdd_track_0_n),
        .fdd_write_protect_n    (fdd_write_protect_n),
        .fdd_disk_change_n      (fdd_disk_change_n),
        .fdd_track      (fdd_track),
        .fdd_sectors    (fdd_sectors),
        .fdd_start      (fdd_start),
        .fdd_write_sector       (fdd_write_sector),
        .fdd_sector     (fdd_sector),
        .fdd_busy       (fdd_busy),
        .fdd_done       (fdd_done),
        .fdd_error      (fdd_error),
        .fdd_buffer_address     (fdd_buffer_address),
        .fdd_buffer_wdata       (fdd_buffer_wdata),
        .fdd_buffer_write       (fdd_buffer_write),
        .fdd_buffer_rdata       (fdd_buffer_rdata),

        .dack2_n        (dack_n[2]),
        .tc             (tc),
        .diskette_drq   (diskette_drq),
        .diskette_irq   (diskette_irq),
        .kbc_reset_n    (kbc_reset_n),
        .kbc_a20        (kbc_a20),
        .keyboard_irq   (keyboard_irq),
        .mouse_irq      (mouse_irq)
    );

    // Open drain, with pull-ups in the FPGA
    assign  PS2_CLK    = kb_clock_low ? 1'b0 : 1'bz;
    assign  PS2_DATA   = kb_data_low  ? 1'b0 : 1'bz;
    assign  MOUSE_CLK  = ms_clock_low ? 1'b0 : 1'bz;
    assign  MOUSE_DATA = ms_data_low  ? 1'b0 : 1'bz;


    //
    // Diskette drives A and B: images on the SD card. They start when the clocks are locked
    // and not at CPU RESET, which would cut a write short.
    //
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]   drive_b_sync = 2'b00;
    logic           sd_reset = 1'b1;
    wire            sd_ready;

    always_ff @(posedge clock) begin
        drive_b_sync <= {drive_b_sync[0], SW};
        if (locked_sync[1])
            sd_reset <= 1'b0;
    end

    sd_diskette #(
        .CLOCKS_PER_MS      (SD_CLOCKS_PER_MS)
    ) u_sd_diskette (
        .clock              (clock),
        .reset              (sd_reset),

        .drive_b_installed  (drive_b_sync[1]),

        .drive_select_n     (fdd_select_n),
        .step_n             (fdd_step_n),
        .direction_n        (fdd_direction_n),
        .select_head_1_n    (fdd_head_1_n),
        .track_0_n          (fdd_track_0_n),
        .write_protect_n    (fdd_write_protect_n),
        .disk_change_n      (fdd_disk_change_n),
        .data_rate          (fdd_data_rate),

        .track              (fdd_track),
        .sectors            (fdd_sectors),
        .start              (fdd_start),
        .write_sector       (fdd_write_sector),
        .sector             (fdd_sector),
        .busy               (fdd_busy),
        .done               (fdd_done),
        .error              (fdd_error),
        .buffer_address     (fdd_buffer_address),
        .buffer_wdata       (fdd_buffer_wdata),
        .buffer_write       (fdd_buffer_write),
        .buffer_rdata       (fdd_buffer_rdata),

        .ready              (sd_ready),

        .sd_power_n         (SD_RESET),
        .sd_sck             (SD_SCK),
        .sd_cs_n            (SD_DAT[3]),
        .sd_mosi            (SD_CMD),
        .sd_miso            (SD_DAT[0])
    );

    // SPI mode does not use these. The pins have pull-ups
    assign  SD_DAT[2:0] = 3'bzzz;


    //
    // Sheet 4: interrupts, DMA, timer and system control
    //
    wire            rtc_irq;
    wire            vga_irq;
    wire            vga_setup_n;
    wire    [7:0]   post_code;

    sb4 u_sb4 (
        .clock          (clock),
        .reset          (reset),

        .irq            ({3'b000, mouse_irq, 2'b00, vga_irq, rtc_irq, 1'b0, diskette_irq, 4'b0000, keyboard_irq, 1'b0}),
        .inta_n         (inta_n),
        .intr           (intr),

        .hold           (hold),
        .hlda           (hlda),
        .io_ch_rdy      (io_ch_rdy & ram_ready),
        .drq            (slot_drq | {5'b00000, diskette_drq, 2'b00}),
        .dack_n         (dack_n),
        .tc             (tc),
        .aen            (aen),

        .timer_clk      (timer_clk),
        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),

        .sa_in          (cpu_sa[9:0]),
        .sa_out         (dma_sa),
        .sbhe_n_out     (dma_sbhe_n),
        .ior_n          (cpu_ior_n),
        .iow_n          (cpu_iow_n),
        .ior_n_out      (dma_ior_n),
        .iow_n_out      (dma_iow_n),
        .memr_n_out     (dma_memr_n),
        .memw_n_out     (dma_memw_n),
        .sd_in          (cpu_sd[7:0]),
        .sd_out         (sb4_sd),
        .sd_oe          (sb4_sd_oe),

        .kbc_reset_n    (kbc_reset_n),
        .kbc_a20        (kbc_a20),
        .a20_gate       (a20_gate),
        .cpu_reset_req  (hot_reset),
        .password_lock  (password_lock),
        .ram_sel        (ram_sel),
        .bank_on        (bank_on),
        .vga_setup_n    (vga_setup_n),

        .post_code      (post_code)
    );


    //
    // Sheet 5: clock/calendar
    //
    sb5 #(
        .CLOCK_HZ       (CLOCK_HZ),
        .RTC_XTAL_HZ    (RTC_XTAL_HZ)
    ) u_sb5 (
        .clock          (clock),
        .pwr_good       (pwr_good),

        .rtc_as         (rtc_as),
        .rtc_ds_n       (rtc_ds_n),
        .rtc_rw_n       (rtc_rw_n),

        .sd_in          (cpu_sd[7:0]),
        .sd_out         (sb5_sd),
        .sd_oe          (sb5_sd_oe),

        .rtc_irq        (rtc_irq)
    );


    //
    // Sheet 6: VGA
    //
    wire    [5:0]   red;
    wire    [5:0]   green;
    wire    [5:0]   blue;
    wire            hsync;
    wire            vsync;

    sb6 #(
        .MAP_ADDR_BITS  (VGA_MAP_BITS)
    ) u_sb6 (
        .clock          (clock),
        .reset          (reset),

        .sa             (sa),
        .aen            (aen),
        .memr_n         (memr_n),
        .memw_n         (memw_n),
        .ior_n          (ior_n),
        .iow_n          (iow_n),
        .sd_in          (write_sd[7:0]),
        .sd_out         (sb6_sd),
        .sd_oe          (sb6_sd_oe),

        .vga_setup_n    (vga_setup_n),
        .vga_irq        (vga_irq),

        .dot_clock_28   (dot_clock_28),
        .dot_clock      (dot_clock),

        .red            (red),
        .green          (green),
        .blue           (blue),
        .hsync          (hsync),
        .vsync          (vsync)
    );

    // Out of flip-flops, so that all pins change together
    always_ff @(posedge dot_clock) begin
        VGA_R  <= red[5:2];
        VGA_G  <= green[5:2];
        VGA_B  <= blue[5:2];
        VGA_HS <= hsync;
        VGA_VS <= vsync;
    end


    //
    // Speaker. The filter of the board pulls AUD_PWM up, so it is only ever pulled
    // low.
    //
    assign  AUD_PWM = speaker ? 1'bz : 1'b0;
    assign  AUD_SD  = 1'b1;


    //
    // POST code on the two right digits
    //
    logic   [15:0]  digit_count = 16'd0;    // 1.6 ms for each digit
    logic   [6:0]   segments_n;
    wire            digit = digit_count[15];
    wire    [3:0]   nibble = digit ? post_code[7:4] : post_code[3:0];

    always_ff @(posedge clock)
        digit_count <= digit_count + 1'b1;

    always_comb
        case (nibble)                       // GFEDCBA
            4'h0:       segments_n = 7'b1000000;
            4'h1:       segments_n = 7'b1111001;
            4'h2:       segments_n = 7'b0100100;
            4'h3:       segments_n = 7'b0110000;
            4'h4:       segments_n = 7'b0011001;
            4'h5:       segments_n = 7'b0010010;
            4'h6:       segments_n = 7'b0000010;
            4'h7:       segments_n = 7'b1111000;
            4'h8:       segments_n = 7'b0000000;
            4'h9:       segments_n = 7'b0010000;
            4'hA:       segments_n = 7'b0001000;
            4'hB:       segments_n = 7'b0000011;
            4'hC:       segments_n = 7'b1000110;
            4'hD:       segments_n = 7'b0100001;
            4'hE:       segments_n = 7'b0000110;
            default:    segments_n = 7'b0001110;
        endcase

    assign  {CG, CF, CE, CD, CC, CB, CA} = segments_n;
    assign  DP = 1'b1;
    assign  AN = {6'b111111, ~digit, digit};


    //
    // LEDs
    //
    //   0   POWER GOOD
    //   1   the 80286 is halted
    //   2   blinks at about 0.6 Hz, counted from clock
    //   3   blinks while the 80286 runs bus cycles, counted from ALE
    //   4   an SD card with diskette images is in the slot
    //   5   the light of diskette drive A
    //   6   the light of diskette drive B
    //
    logic   [24:0]  blink_count = 25'd0;
    logic   [20:0]  ale_count = 21'd0;

    always_ff @(posedge clock) begin
        blink_count <= blink_count + 1'b1;
        if (ale)
            ale_count <= ale_count + 1'b1;
    end

    assign  LED = {~fdd_select_n[1:0], sd_ready, ale_count[20], blink_count[24], halted, pwr_good};

endmodule

`default_nettype wire
