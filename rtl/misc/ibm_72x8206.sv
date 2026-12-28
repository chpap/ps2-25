//
// ibm_72x8206
// IBM GATE ARRAY BETWEEN THE uPD765 AND THE DISKETTE DRIVES
//
// ZM14 on sheet 3 of the PS/2 30-286 schematic. There is no data sheet for it. The pins
// are those of the sheet, and the registers are the ones known as "Model 30 mode" in the
// Intel 82077AA. The BIOS (33F5381) agrees where it uses them: POST at F000:1B2E to
// F000:1B97, INT 13h at E000:09CC, E000:0A1E and E000:0DD6.
//
//   3F0  R  status register A   7 interrupt   6 DRQ      5 a step went out (kept)
//                               4 track 0     3 head 0   2 index
//                               1 write protected        0 direction, 1 = to track 0
//   3F1  R  status register B   7 second drive#          6 drive select 1#
//                               5 drive select 0#        4 write data (kept)
//                               3 read data (kept)       2 write enable (kept)
//                               1 drive select 3#        0 drive select 2#
//   3F2  W  digital output      5, 4 motors of drives 1 and 0
//                               3 DMA and interrupt on   2 0 = reset the uPD765
//                               1, 0 drive
//   3F7  R  digital input       7 0 = the diskette was changed
//                               3 bit 3 of 3F2h          2 no write precompensation
//                               1, 0 data rate
//   3F7  W  configuration       2 no write precompensation
//                               1, 0 data rate: 00 = 500, 01 = 300, 10 = 250 kbit/s
//
// The kept bits stay until a read of 3F7h or a reset. On an AT bit 7 of 3F7h is 1 for a
// change. On this machine it is the other way around.
//
// ZM14 selects a drive only while its motor is on: one wire of the sheet goes to both pins
// of the drive.
//
// Not here: the data separator with its PLL (ZM32), the write precompensation and the
// clock of the uPD765, as the drives hand over whole sectors (upd765.sv). reading and
// writing say when they do. Nothing turns, so index is always 0.
//

`default_nettype none

module ibm_72x8206 (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire            cs_n,               // FLOPPY DECODE#: 3F0h-3F7h
    input   wire    [2:0]   a,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   d_in,
    output  logic   [7:0]   d_out,
    output  wire            d_oe,               // 3F0h, 3F1h and 3F7h only
    input   wire            dack_n,             // DACK2#
    input   wire            tc,
    output  wire            drq,
    output  wire            irq,

    // uPD765
    output  wire            fdc_reset,
    output  wire            fdc_dack_n,
    output  wire            fdc_tc,
    input   wire            fdc_drq,
    input   wire            fdc_int,
    input   wire            fdc_seek,           // RW/SEEK
    input   wire            fdc_step,           // FR/STEP
    input   wire            fdc_direction,      // LCT/DIR, 1 = away from track 0
    input   wire            fdc_head,
    output  wire            fdc_track0,         // FLT/TR0
    output  wire            fdc_write_protect,  // WP/TS

    // In place of the read and write data
    input   wire            reading,
    input   wire            writing,
    output  logic   [1:0]   data_rate,          // also DENSITY SEL#

    // Drives, J12
    output  wire    [1:0]   select_n,
    output  wire            step_n,
    output  wire            direction_n,        // 0 = away from track 0
    output  wire            head_1_n,
    input   wire            track_0_n,
    input   wire            write_protect_n,
    input   wire            disk_change_n
);

    //
    // Registers. They take the data as IOW# goes high
    //
    logic   [5:0]   dor;
    logic           no_precomp;
    logic           prev_write;
    logic   [2:0]   prev_a;
    logic   [7:0]   prev_d;
    logic           prev_read_dir;

    wire            write    = ~cs_n & ~iow_n;
    wire            read_dir = ~cs_n & ~ior_n & (a == 3'd7);

    always_ff @(posedge clock) begin
        if (reset) begin
            dor           <= 6'h00;
            data_rate     <= 2'b10;
            no_precomp    <= 1'b0;
            prev_write    <= 1'b0;
            prev_read_dir <= 1'b0;
        end
        else begin
            prev_write    <= write;
            prev_read_dir <= read_dir;
            if (prev_write & ~write) begin
                if (prev_a == 3'd2) dor <= prev_d[5:0];
                if (prev_a == 3'd7) {no_precomp, data_rate} <= prev_d[2:0];
            end
        end
        prev_a <= a;
        prev_d <= d_in;
    end


    //
    // uPD765
    //
    wire            dma_on = dor[3];

    assign  fdc_reset         = reset | ~dor[2];
    assign  fdc_dack_n        = dack_n | ~dma_on;
    assign  fdc_tc            = tc & ~fdc_dack_n;
    assign  fdc_track0        = ~track_0_n & fdc_seek;
    assign  fdc_write_protect = ~write_protect_n;
    assign  drq               = fdc_drq & dma_on;
    assign  irq               = fdc_int & dma_on;


    //
    // Drives
    //
    assign  select_n[0] = ~(dor[1:0] == 2'd0 & dor[4]);
    assign  select_n[1] = ~(dor[1:0] == 2'd1 & dor[5]);
    assign  step_n      = ~(fdc_step & fdc_seek);
    assign  direction_n = ~fdc_direction;
    assign  head_1_n    = ~fdc_head;


    //
    // What the processor reads
    //
    logic           step_seen;
    logic           read_seen;
    logic           write_seen;

    always_ff @(posedge clock) begin
        if (reset | (prev_read_dir & ~read_dir)) begin
            step_seen  <= 1'b0;
            read_seen  <= 1'b0;
            write_seen <= 1'b0;
        end
        else begin
            if (~step_n) step_seen  <= 1'b1;
            if (reading) read_seen  <= 1'b1;
            if (writing) write_seen <= 1'b1;
        end
    end

    // Drives 2 and 3 cannot be connected, but their selects can be read
    wire    [3:0]   drive_n = ~(4'b0001 << dor[1:0]);

    always_comb
        case (a)
            3'd0:       d_out = {fdc_int, fdc_drq, step_seen, ~track_0_n, head_1_n,
                                 1'b0, ~write_protect_n, direction_n};
            3'd1:       d_out = {1'b0, drive_n[1:0], write_seen, read_seen, write_seen, drive_n[3:2]};
            default:    d_out = {disk_change_n, 3'b000, dma_on, no_precomp, data_rate};
        endcase

    assign  d_oe = ~cs_n & ~ior_n & (a == 3'd0 | a == 3'd1 | a == 3'd7);

endmodule

`default_nettype wire
