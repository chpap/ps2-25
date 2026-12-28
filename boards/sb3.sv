//
// sb3
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 3 OF 6: DRIVES AND KEYBOARD
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 3. The Model 25 286 has nearly the same board.
//
//   ZM33  8742        keyboard and mouse controller    i8042
//   ZM34  S05         open collector line drivers      in this file (four of six)
//   ZM44  ALS74       interrupt latches                ls74 (twice)
//   ZM45  ALS32       clears the latches               in this file (two of four)
//   J1    keyboard
//   J2    mouse
//   ZM19  uPD765A     diskette controller              upd765
//   ZM14  72X8206     IBM gate array beside it         ibm_72x8206
//   ZM32  17F7706     data separator                   not needed, see upd765
//   J12   diskette drives                              sd_diskette, in nexys_a7_top
//   J11   fixed disk                                   not here yet
//
//   060  data
//   064  status and commands. A0 of ZM33 is address line 2
//   3F0, 3F1, 3F2, 3F7  ZM14
//   3F4  status of ZM19
//   3F5  commands and data of ZM19
//
// A read of port 60h clears both interrupts.
//
// Inputs of ZM33 that are not lines:
//   P12  fuse of the keyboard supply, 1 = good     P15, P14  size of the SIMMs
//   P16  type of the diskette drive, pin 4 of J12  P13, P17  not connected
//
// P16 has a pull-up, and is 0 here. The BIOS (F000:1B58) then takes the drives for 1.44 MB
// ones. With 1 they would be 720 KB ones.
//
// The address decode for ZM14 and ZM19 comes from ZM31 on sheet 4. It is done here.
//

`default_nettype none

module sb3 #(
    parameter   CLOCK_HZ    = 20_000_000,

    // Diskette, see upd765. The benches shorten them
    parameter   BYTE_CLOCKS = CLOCK_HZ / 125_000,   // 8 us
    parameter   STEP_CLOCKS = CLOCK_HZ / 1000       // 1 ms
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire            kybd_cs_n,          // sheet 1
    input   wire    [9:0]   sa,
    input   wire            aen,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,

    input   wire    [1:0]   presence_detect,    // sheet 1: P15, P14

    // Keyboard and mouse. _low pulls the line down.
    input   wire            kb_clock_in,
    output  wire            kb_clock_low,
    input   wire            kb_data_in,
    output  wire            kb_data_low,
    input   wire            ms_clock_in,
    output  wire            ms_clock_low,
    input   wire            ms_data_in,
    output  wire            ms_data_low,

    // Diskette drives, J12
    output  wire    [1:0]   fdd_select_n,
    output  wire            fdd_step_n,
    output  wire            fdd_direction_n,
    output  wire            fdd_head_1_n,
    output  wire    [1:0]   fdd_data_rate,      // for DENSITY SEL#
    input   wire            fdd_track_0_n,
    input   wire            fdd_write_protect_n,
    input   wire            fdd_disk_change_n,

    // Sectors, in place of the read and write data: see upd765
    input   wire    [6:0]   fdd_track,
    input   wire    [7:0]   fdd_sectors,
    output  wire            fdd_start,
    output  wire            fdd_write_sector,
    output  wire    [7:0]   fdd_sector,
    input   wire            fdd_busy,
    input   wire            fdd_done,
    input   wire            fdd_error,
    output  wire    [8:0]   fdd_buffer_address,
    output  wire    [7:0]   fdd_buffer_wdata,
    output  wire            fdd_buffer_write,
    input   wire    [7:0]   fdd_buffer_rdata,

    // Sheet 4
    input   wire            dack2_n,
    input   wire            tc,
    output  wire            diskette_drq,       // DRQ2
    output  wire            diskette_irq,       // IRQ6
    output  wire            kbc_reset_n,        // P20
    output  wire            kbc_a20,            // P21
    output  wire            keyboard_irq,       // IRQ1
    output  wire            mouse_irq           // IRQ12
);

    //
    // ZM33
    //
    wire    [7:0]   p2;
    wire    [7:0]   zm33_d;
    wire            zm33_oe;

    i8042 #(
        .CLOCK_HZ       (CLOCK_HZ)
    ) zm33 (
        .clock          (clock),
        .reset_n        (~reset),
        .cs_n           (kybd_cs_n),
        .a0             (sa[2]),
        .rd_n           (ior_n),
        .wr_n           (iow_n),
        .d_in           (sd_in),
        .d_out          (zm33_d),
        .d_oe           (zm33_oe),
        .test0          (kb_clock_in),
        .test1          (ms_clock_in),
        .p1_in          ({1'b1, 1'b0, presence_detect, 1'b1, 1'b1, ms_data_in, kb_data_in}),
        .p2_out         (p2)
    );

    assign  kbc_reset_n  = p2[0];
    assign  kbc_a20      = p2[1];

    // ZM34
    assign  ms_data_low  = p2[2];
    assign  ms_clock_low = p2[3];
    assign  kb_clock_low = p2[6];
    assign  kb_data_low  = p2[7];


    //
    // ZM44 and ZM45. The board has no reset on the latches. Here it clears them.
    //
    wire            zm45_n = kybd_cs_n | sa[2] | ior_n;
    wire            clear_n = zm45_n & ~reset;

    ls74 zm44_a (
        .clock  (clock),
        .pr_n   (1'b1),
        .clr_n  (clear_n),
        .clk    (p2[4]),
        .d      (1'b1),
        .q      (keyboard_irq),
        .q_n    ()
    );

    ls74 zm44_b (
        .clock  (clock),
        .pr_n   (1'b1),
        .clr_n  (clear_n),
        .clk    (p2[5]),
        .d      (1'b1),
        .q      (mouse_irq),
        .q_n    ()
    );


    //
    // ZM14
    //
    wire            zm14_cs_n = aen | (sa[9:3] != 7'b1111110);
    wire    [7:0]   zm14_d;
    wire            zm14_oe;

    wire            zm19_reset;
    wire            zm19_dack_n;
    wire            zm19_tc;
    wire            zm19_drq;
    wire            zm19_int;
    wire            zm19_seek;
    wire            zm19_step;
    wire            zm19_direction;
    wire            zm19_head;
    wire            zm19_track0;
    wire            zm19_write_protect;

    ibm_72x8206 zm14 (
        .clock              (clock),
        .reset              (reset),

        .cs_n               (zm14_cs_n),
        .a                  (sa[2:0]),
        .ior_n              (ior_n),
        .iow_n              (iow_n),
        .d_in               (sd_in),
        .d_out              (zm14_d),
        .d_oe               (zm14_oe),
        .dack_n             (dack2_n),
        .tc                 (tc),
        .drq                (diskette_drq),
        .irq                (diskette_irq),

        .fdc_reset          (zm19_reset),
        .fdc_dack_n         (zm19_dack_n),
        .fdc_tc             (zm19_tc),
        .fdc_drq            (zm19_drq),
        .fdc_int            (zm19_int),
        .fdc_seek           (zm19_seek),
        .fdc_step           (zm19_step),
        .fdc_direction      (zm19_direction),
        .fdc_head           (zm19_head),
        .fdc_track0         (zm19_track0),
        .fdc_write_protect  (zm19_write_protect),

        .reading            (fdd_start & ~fdd_write_sector),
        .writing            (fdd_start & fdd_write_sector),
        .data_rate          (fdd_data_rate),

        .select_n           (fdd_select_n),
        .step_n             (fdd_step_n),
        .direction_n        (fdd_direction_n),
        .head_1_n           (fdd_head_1_n),
        .track_0_n          (fdd_track_0_n),
        .write_protect_n    (fdd_write_protect_n),
        .disk_change_n      (fdd_disk_change_n)
    );


    //
    // ZM19: 3F4h and 3F5h
    //
    wire            zm19_cs_n = zm14_cs_n | (sa[2:1] != 2'b10);
    wire    [7:0]   zm19_d;
    wire            zm19_oe   = ~ior_n & (~zm19_cs_n | ~zm19_dack_n);

    upd765 #(
        .BYTE_CLOCKS    (BYTE_CLOCKS),
        .STEP_CLOCKS    (STEP_CLOCKS)
    ) zm19 (
        .clock          (clock),
        .reset          (zm19_reset),

        .cs_n           (zm19_cs_n),
        .a0             (sa[0]),
        .rd_n           (ior_n),
        .wr_n           (iow_n),
        .d_in           (sd_in),
        .d_out          (zm19_d),
        .int_out        (zm19_int),

        .drq            (zm19_drq),
        .dack_n         (zm19_dack_n),
        .tc             (zm19_tc),

        .seek           (zm19_seek),
        .step           (zm19_step),
        .direction      (zm19_direction),
        .head           (zm19_head),
        .track0         (zm19_track0),
        .write_protect  (zm19_write_protect),
        .track          (fdd_track),
        .sectors        (fdd_sectors),

        .start          (fdd_start),
        .write_sector   (fdd_write_sector),
        .sector         (fdd_sector),
        .busy           (fdd_busy),
        .done           (fdd_done),
        .error          (fdd_error),

        .buffer_address (fdd_buffer_address),
        .buffer_wdata   (fdd_buffer_wdata),
        .buffer_write   (fdd_buffer_write),
        .buffer_rdata   (fdd_buffer_rdata)
    );


    //
    // Data
    //
    assign  sd_out = zm33_oe ? zm33_d : zm14_oe ? zm14_d : zm19_d;
    assign  sd_oe  = zm33_oe | zm14_oe | zm19_oe;

endmodule

`default_nettype wire
