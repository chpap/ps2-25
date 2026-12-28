//
// nexys_a7_top
// TOP LEVEL FOR THE DIGILENT NEXYS A7 (ARTIX-7, FORMERLY NEXYS 4 DDR)
//
// IBM PS/2 Model 25 286 (8525-006/-036). This file holds what the FPGA board has
// to provide in place of the crystals and the power supply, and joins the parts of
// the system board. Those are split by sheet of the Model 30 286 schematic:
// sb1 memory, sb2 processor, sb4 system I/O and sb5 clock/calendar. Sheet 3, the
// drives and the keyboard, and sheet 6, the VGA, are still to come.
//
//   clock      20 MHz: CLK of the 80286, which runs at 10 MHz. All of the
//              system board uses it
//   pwr_good   POWER GOOD from the power supply; pressing CPU RESET drops it,
//              like switching the machine off and on again
//
// The BIOS ROM is a file made by scripts/download_roms.sh and
// scripts/rom_to_mem.sh.
//
// Not here yet: the 8042 with keyboard and mouse, the VGA, the diskette and fixed
// disk controllers, the serial and parallel ports, the 80287 and the expansion
// slots. Their interrupts and DMA requests are tied off, reads from them return
// FF, and writes to them do nothing.
//
// Pins are in nexys_a7.xdc. Benches: boards/TESTBENCH/run_tests.sh
//

`default_nettype none

module nexys_a7_top #(
    // POWER GOOD delay is 2^PWR_GOOD_BITS clocks: 210 ms, which also debounces
    // the button. The benches shorten it.
    parameter   PWR_GOOD_BITS   = 22,

    // The file in the ROM socket, empty for an empty socket. 33F5381 (06/28/89)
    // or 27F4092 (08/25/88).
    parameter   ROM_FILE        = "33f5381.zm46.mem",

    // System RAM in block RAM, up to 640 in simulation. 256 and the ROM take 93 of
    // the 135 blocks of the A7-100T. The A7-50T has 75, enough for 128.
    parameter   RAM_KB          = 256,

    // Crystal of the clock/calendar. The benches raise it.
    parameter   RTC_XTAL_HZ     = 32_768
) (
    input   wire            CLK100MHZ,
    input   wire            CPU_RESETN,     // red button, low when pressed

    output  wire    [3:0]   LED,

    // Seven segment display: the POST code
    output  wire            CA, CB, CC, CD, CE, CF, CG, DP,
    output  logic   [7:0]   AN,

    // Headphone jack: the speaker
    output  wire            AUD_PWM,
    output  wire            AUD_SD
);

    localparam  CLOCK_HZ = 20_000_000;

    //
    // 100 MHz -> 20 MHz
    //
    wire            clkfb_out;
    wire            clkfb;
    wire            clock_mmcm;
    wire            clock;
    wire            locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD      (10.0),
        .DIVCLK_DIVIDE      (1),
        .CLKFBOUT_MULT_F    (10.0),         // VCO at 1000 MHz
        .CLKOUT0_DIVIDE_F   (50.0)
    ) u_mmcm (
        .CLKIN1     (CLK100MHZ),
        .CLKFBIN    (clkfb),
        .CLKFBOUT   (clkfb_out),
        .CLKFBOUTB  (),
        .CLKOUT0    (clock_mmcm),
        .CLKOUT0B   (),
        .CLKOUT1    (),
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


    //
    // POWER GOOD: goes high once the clock is locked and the button has been up
    // for the whole delay
    //
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]                   locked_sync = 2'b00;
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]                   button_n_sync = 2'b00;
    logic   [PWR_GOOD_BITS-1:0]     pwr_good_count = '0;
    logic                           pwr_good = 1'b0;

    always_ff @(posedge clock) begin
        locked_sync   <= {locked_sync[0], locked};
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
    wire    [7:0]   sb4_sd;
    wire            sb4_sd_oe;
    wire    [7:0]   sb5_sd;
    wire            sb5_sd_oe;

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

    // The 8042 gates A20 and resets the CPU too. Its pins are high from reset. A20 has
    // to be, or the 80286 could not fetch from FFFFF0.
    wire            kbc_a20     = 1'b1;
    wire            kbc_reset_n = 1'b1;

    // DMA 1 moves bytes on SD7-SD0, but odd bytes of memory are on SD15-SD8, so
    // they cross over
    wire            dma_byte    = aen & (dack_n[7:5] == 3'b111);
    wire            dma_odd     = dma_byte & sa[0];

    // Data that a card gets
    wire    [15:0]  read_sd     = sb1_sd_oe  ? sb1_sd :
                                  sb4_sd_oe  ? {8'hFF, sb4_sd} :
                                  sb5_sd_oe  ? {8'hFF, sb5_sd} :
                                  slot_sd_oe ? slot_sd : 16'hFFFF;
    wire    [15:0]  sd          = ~aen & (~memw_n | ~iow_n) ? cpu_sd :
                                  dma_odd & sb1_sd_oe ? {sb1_sd[15:8], sb1_sd[15:8]} : read_sd;

    // Data that memory gets
    wire    [15:0]  write_sd    = ~aen    ? cpu_sd :
                                  dma_odd ? {slot_sd[7:0], slot_sd[7:0]} : slot_sd;


    //
    // Sheet 1: RAM, ROM, port 61h and NMI
    //
    wire            refresh_req;
    wire            timer_2_out;
    wire            speaker;
    wire            rtc_as;
    wire            rtc_ds_n;
    wire            rtc_rw_n;

    sb1 #(
        .ROM_FILE       (ROM_FILE),
        .RAM_KB         (RAM_KB)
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

        .rom_cs_n       (rom_cs_n),
        .f16            (f16),
        .nmi            (nmi),

        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),
        .password_lock  (password_lock),

        .rtc_as         (rtc_as),
        .rtc_ds_n       (rtc_ds_n),
        .rtc_rw_n       (rtc_rw_n),

        .io_ch_ck_n     (io_ch_ck_n),
        .speaker        (speaker)
    );


    //
    // Sheet 2: processor and bus control
    //
    // The RAM and ROM of the board have 16 bits. All I/O so far has 8, and so does an
    // address with nothing there, as no card pulls MEM CS16 or I/O CS16.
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
        .io_ch_rdy      (io_ch_rdy),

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
    // Sheet 4: interrupts, DMA, timer and system control
    //
    wire            rtc_irq;
    wire    [7:0]   post_code;

    sb4 u_sb4 (
        .clock          (clock),
        .reset          (reset),

        .irq            ({7'b0000000, rtc_irq, 8'b00000000}),
        .inta_n         (inta_n),
        .intr           (intr),

        .hold           (hold),
        .hlda           (hlda),
        .io_ch_rdy      (io_ch_rdy),
        .drq            (slot_drq),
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
    //
    logic   [24:0]  blink_count = 25'd0;
    logic   [20:0]  ale_count = 21'd0;

    always_ff @(posedge clock) begin
        blink_count <= blink_count + 1'b1;
        if (ale)
            ale_count <= ale_count + 1'b1;
    end

    assign  LED = {ale_count[20], blink_count[24], halted, pwr_good};

endmodule

`default_nettype wire
