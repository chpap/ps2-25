//
// sb6
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 6 OF 6: VGA
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 6. The Model 25 286 has nearly the same board.
//
//   ZM18          15F6864, IBM   VGA gate array            ibm_vga
//   ZM21, ZM22    8 x 64K x 4    256 KB of video memory    vram64kx8, one for each map
//   ZM23          IMSG171        palette and DAC           imsg171
//   ZM24          74ALS245       data buffer               ls245
//   ZM25          LM339          monitor sense             in this file
//   Y2, Y3        oscillators    25.175 and 28.322 MHz     in the top file
//
// What it does
//   - Shows the video memory on an analog monitor: text, and graphics of up to
//     640 x 480 with 16 colours or 320 x 200 with 256.
//   - An 8-bit device on the bus, like on the real board.
//   - Finds the monitor the way the BIOS expects: the comparators pull the sense line
//     low while any colour is brighter than their reference. A colour monitor halves
//     the level of all three colours, and that is what they see here.
//
// Difference from the real machine
//   - The colours leave as numbers. The board that this runs on has the DACs.
//

`default_nettype none

module sb6 #(
    parameter   MAP_ADDR_BITS   = 16            // 15 makes half of the video memory
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire    [23:0]  sa,
    input   wire            aen,                // a DMA controller has the bus
    input   wire            memr_n,
    input   wire            memw_n,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,

    input   wire            vga_setup_n,        // sheet 4, port 94h
    output  wire            vga_irq,            // sheet 4, active high

    // Oscillators
    output  wire            dot_clock_28,       // 0 asks for 25.175 MHz, 1 for 28.322 MHz
    input   wire            dot_clock,

    // J4, the monitor
    output  wire    [5:0]   red,
    output  wire    [5:0]   green,
    output  wire    [5:0]   blue,
    output  wire            hsync,
    output  wire            vsync
);

    //
    // Commands as sheet 4 makes them. The I/O command of a DMA cycle is not for the
    // address on the bus.
    //
    wire            vga_rd_n  = memr_n & (ior_n | aen);
    wire            vga_wr_n  = memw_n & (iow_n | aen);
    wire            vga_m_io  = ~memr_n | ~memw_n;


    //
    // ZM18: VGA
    //
    wire    [7:0]   vd_in;
    wire    [7:0]   zm18_d;
    wire            zm18_sel_n;
    wire            zm18_irq_n;
    wire            dac_wr_n;
    wire            dac_rd_n;
    wire    [15:0]  vram_a;
    wire    [3:0][7:0] vram_d;
    wire    [3:0]   vram_we;
    wire    [3:0][7:0] vram_q;
    wire    [15:0]  dot_vram_a;
    wire    [3:0][7:0] dot_vram_q;
    wire    [1:0]   clock_select;
    wire    [7:0]   p;
    wire            blank_n;
    logic           video_detect = 1'b1;

    ibm_vga zm18_vga (
        .clock          (clock),
        .reset          (reset),
        .a              (sa[19:0]),
        .meg_n          (sa[23:20] != 4'h0),
        .m_io           (vga_m_io),
        .rd_n           (vga_rd_n),
        .wr_n           (vga_wr_n),
        .setup_n        (vga_setup_n),
        .d_in           (vd_in),
        .d_out          (zm18_d),
        .selected_n     (zm18_sel_n),
        .interrupt_n    (zm18_irq_n),
        .dac_wr_n       (dac_wr_n),
        .dac_rd_n       (dac_rd_n),
        .vram_a         (vram_a),
        .vram_d         (vram_d),
        .vram_we        (vram_we),
        .vram_q         (vram_q),
        .clock_select   (clock_select),
        .dot_clock      (dot_clock),
        .dot_vram_a     (dot_vram_a),
        .dot_vram_q     (dot_vram_q),
        .p              (p),
        .blank_n        (blank_n),
        .hsync          (hsync),
        .vsync          (vsync),
        .video_detect   (video_detect)
    );

    assign  vga_irq      = ~zm18_irq_n;
    assign  dot_clock_28 = clock_select[0];


    //
    // ZM21 and ZM22: video memory, maps 0 to 3
    //
    generate
        for (genvar i = 0; i < 4; i++) begin : map
            vram64kx8 #(
                .ADDR_BITS  (MAP_ADDR_BITS)
            ) dram (
                .clock      (clock),
                .we         (vram_we[i]),
                .a          (vram_a),
                .d          (vram_d[i]),
                .q          (vram_q[i]),
                .dot_clock  (dot_clock),
                .dot_a      (dot_vram_a),
                .dot_q      (dot_vram_q[i])
            );
        end
    endgenerate


    //
    // ZM23: palette
    //
    wire    [7:0]   zm23_d;
    wire            zm23_oe;

    imsg171 zm23_dac (
        .clock          (clock),
        .wr_n           (dac_wr_n),
        .rd_n           (dac_rd_n),
        .rs             (sa[1:0]),
        .d_in           (vd_in),
        .d_out          (zm23_d),
        .d_oe           (zm23_oe),
        .pclk           (dot_clock),
        .p              (p),
        .blank_n        (blank_n),
        .r              (red),
        .g              (green),
        .b              (blue)
    );


    //
    // ZM24: data buffer, between SD on side A and VD on side B
    //
    ls245 zm24 (
        .dir            (vga_rd_n),
        .oe_n           (zm18_sel_n | (vga_rd_n & vga_wr_n)),
        .a_in           (sd_in),
        .a_out          (sd_out),
        .a_oe           (sd_oe),
        .b_in           (zm23_oe ? zm23_d : zm18_d),
        .b_out          (vd_in),
        .b_oe           ()
    );


    //
    // ZM25: comparators. The BIOS wants 14h below the reference and 2Dh above it.
    //
    localparam  REFERENCE = 6'h20;

    always_ff @(posedge dot_clock)
        video_detect <= (red < REFERENCE) & (green < REFERENCE) & (blue < REFERENCE);

endmodule

`default_nettype wire
