//
// sb1
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 1 OF 6: SYSTEM RAM AND ROM
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 1, and the VL82C102A data sheet. The Model 25 286 has nearly
// the same board. Its BIOS is in one ROM, ZM46, instead of ZM11 and ZM12.
//
//   ZM3      VL82C102A    memory controller                 in this file
//              decodes for RAM, ROM and the DS1287
//              port 61h, NMI and speaker data
//   ZM46     TC531024     128 KB BIOS ROM, 64K x 16         rom64kx16
//   J9, J10  30-pin SIMMs system RAM                        in this file
//
//   000000-09FFFF   RAM, as much of it as RAM_KB
//   0E0000-0FFFFF   ROM
//   FE0000-FFFFFF   ROM again, where the 80286 starts
//
//   061       port B
//               write  0 timer 2 gate, 1 speaker data, 2 parity check off,
//                      3 channel check off
//               read   the same, 4 refresh toggle, 5 timer 2 out,
//                      6 channel check, 7 parity check
//   070, 071  DS1287 address and data, on sheet 5. Bit 7 of 70h masks NMI
//
// The RAM is block RAM that stands in for the SIMMs, so there is no RAS and CAS
// timing, refresh or parity. The Artix-7 100T has about 600 KB of block RAM in
// all. The 512 KB to 4 MB of the real machine need the DDR2 of the Nexys A7,
// which this module does not use yet.
//
// RAM and ROM have 16 bits. Read data is ready one clock after the address. The
// address A0 and SBHE# choose the byte lanes of a write. A read always drives both.
//
// The A20 gate of ZM3 is on sheet 2, where the address is made. On the real board
// ZM3 also selects the 8042, which is not here yet.
//

`default_nettype none

module sb1 #(
    parameter   ROM_FILE    = "",
    parameter   RAM_KB      = 256               // up to 640, in steps of 64
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire    [23:0]  sa,
    input   wire            sbhe_n,
    input   wire            aen,
    input   wire    [15:0]  sd_in,
    output  wire    [15:0]  sd_out,
    output  wire            sd_oe,
    input   wire            memr_n,
    input   wire            memw_n,
    input   wire            ior_n,
    input   wire            iow_n,

    // Sheet 2
    output  wire            rom_cs_n,
    output  wire            f16,                // RAM or ROM of this board, 16 bits
    output  wire            nmi,

    // Sheet 4
    input   wire            refresh_req,
    input   wire            timer_2_out,
    input   wire            password_lock,

    // Sheet 5: the strobes of the DS1287
    output  wire            rtc_as,
    output  wire            rtc_ds_n,           // read
    output  wire            rtc_rw_n,           // write

    input   wire            io_ch_ck_n,         // error on an adapter card
    output  wire            speaker
);

    //
    // ZM3: memory decode
    //
    assign  rom_cs_n = ~((sa[23:17] == 7'b0000_111) | (sa[23:17] == 7'b1111_111));
    wire            ram_cs_n = ~(sa < 24'(RAM_KB * 1024));

    assign  f16      = ~rom_cs_n | ~ram_cs_n;

    //
    // ZM46: ROM
    //
    wire    [15:0]  rom_d;
    wire            rom_oe;

    rom64kx16 #(
        .MEM_FILE       (ROM_FILE)
    ) zm46_rom (
        .clock          (clock),
        .ce_n           (rom_cs_n),
        .oe_n           (memr_n),
        .a              (sa[16:1]),
        .d              (rom_d),
        .d_oe           (rom_oe)
    );


    //
    // J9 and J10: RAM, a block for each byte lane
    //
    localparam  WORDS = RAM_KB * 512;
    localparam  BITS  = $clog2(WORDS);

    (* ram_style = "block" *)   logic   [7:0]   ram_low  [0:WORDS-1];
    (* ram_style = "block" *)   logic   [7:0]   ram_high [0:WORDS-1];
    logic   [15:0]  ram_d;

    wire    [BITS-1:0]  ram_a = sa[BITS:1];
    wire            write = ~ram_cs_n & ~memw_n;

    always_ff @(posedge clock) begin
        if (write & ~sa[0])
            ram_low[ram_a] <= sd_in[7:0];
        ram_d[7:0] <= ram_low[ram_a];
    end

    always_ff @(posedge clock) begin
        if (write & ~sbhe_n)
            ram_high[ram_a] <= sd_in[15:8];
        ram_d[15:8] <= ram_high[ram_a];
    end


    //
    // ZM3: port B and the NMI mask. A register takes the data as IOW# goes high.
    //
    logic           prev_iow_n = 1'b1;
    logic   [7:0]   prev_sd;
    logic   [3:0]   control_b;
    logic           nmi_off;
    logic           password;                   // 70h points at 38h-3Fh

    wire            port_61 = ~aen & (sa[9:0] == 10'h061);
    wire            port_70 = ~aen & (sa[9:0] == 10'h070);
    wire            port_71 = ~aen & (sa[9:0] == 10'h071);

    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_sd    <= sd_in[7:0];
        if (reset) begin
            control_b <= 4'b0000;
            nmi_off   <= 1'b1;
            password  <= 1'b0;
        end
        else if (iow_n & ~prev_iow_n) begin
            if (port_61)
                control_b <= prev_sd[3:0];
            if (port_70) begin
                nmi_off  <= prev_sd[7];
                password <= (prev_sd[6:3] == 4'b0111);
            end
        end
    end

    assign  speaker = control_b[1] & timer_2_out;

    // Changes with every refresh request of timer 1
    logic           refresh_toggle = 1'b0;
    logic           prev_refresh_req = 1'b0;

    always_ff @(posedge clock) begin
        prev_refresh_req <= refresh_req;
        if (refresh_req & ~prev_refresh_req)
            refresh_toggle <= ~refresh_toggle;
    end

    // The channel check holds until port 61h turns it off. There is no parity.
    logic           channel_check;

    always_ff @(posedge clock) begin
        if (reset | control_b[3])
            channel_check <= 1'b0;
        else if (~io_ch_ck_n)
            channel_check <= 1'b1;
    end

    assign  nmi = channel_check & ~nmi_off;


    //
    // ZM3: strobes of the DS1287
    //
    // The lock hides the password, in 38h-3Fh, until the machine is reset. CS# of
    // the DS1287 is grounded, so the lock works on the strobes here. The schematic
    // does not show how the real board does it.
    //
    wire            locked = password & password_lock;

    assign  rtc_as   = port_70 & ~iow_n;
    assign  rtc_ds_n = ~port_71 | ior_n | locked;
    assign  rtc_rw_n = ~port_71 | iow_n | locked;


    //
    // Data
    //
    wire            port_61_oe = port_61 & ~ior_n;

    assign  sd_out = port_61_oe ? {8'hFF, 1'b0, channel_check, timer_2_out, refresh_toggle, control_b} :
                     rom_oe     ? rom_d : ram_d;
    assign  sd_oe  = port_61_oe | rom_oe | (~ram_cs_n & ~memr_n);

endmodule

`default_nettype wire
