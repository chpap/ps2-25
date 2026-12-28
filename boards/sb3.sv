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
//   ZM19  uPD765A     diskette controller              not here yet
//   J11   fixed disk                                   not here yet
//
//   060  data
//   064  status and commands. A0 of ZM33 is address line 2
//
// A read of port 60h clears both interrupts.
//
// Inputs of ZM33 that are not lines:
//   P12  fuse of the keyboard supply, 1 = good     P15, P14  size of the SIMMs
//   P16  type of the diskette drive, pulled up     P13, P17  not connected
//

`default_nettype none

module sb3 #(
    parameter   CLOCK_HZ    = 20_000_000
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire            kybd_cs_n,          // sheet 1
    input   wire            sa2,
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

    // Sheet 4
    output  wire            kbc_reset_n,        // P20
    output  wire            kbc_a20,            // P21
    output  wire            keyboard_irq,       // IRQ1
    output  wire            mouse_irq           // IRQ12
);

    //
    // ZM33
    //
    wire    [7:0]   p2;

    i8042 #(
        .CLOCK_HZ       (CLOCK_HZ)
    ) zm33 (
        .clock          (clock),
        .reset_n        (~reset),
        .cs_n           (kybd_cs_n),
        .a0             (sa2),
        .rd_n           (ior_n),
        .wr_n           (iow_n),
        .d_in           (sd_in),
        .d_out          (sd_out),
        .d_oe           (sd_oe),
        .test0          (kb_clock_in),
        .test1          (ms_clock_in),
        .p1_in          ({1'b1, 1'b1, presence_detect, 1'b1, 1'b1, ms_data_in, kb_data_in}),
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
    wire            zm45_n = kybd_cs_n | sa2 | ior_n;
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

endmodule

`default_nettype wire
