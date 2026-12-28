//
// sb_mem
// PS/2 MODEL 25 286 SYSTEM BOARD: MEMORY
//
//   ZM46     TC531024     128 KB BIOS ROM, 64K x 16         rom64kx16
//   ZM3      VL82C102A    memory controller: the decode     in this file
//   J9, J10  30-pin SIMMs system RAM                        in this file
//
//   000000-09FFFF   RAM, as much of it as RAM_KB
//   0E0000-0FFFFF   ROM
//   FE0000-FFFFFF   ROM again, where the 80286 starts
//
// The RAM is block RAM that stands in for the SIMMs, so there is no RAS and CAS
// timing, refresh or parity. The Artix-7 100T has about 600 KB of block RAM in
// all. The 512 KB to 4 MB of the real machine need the DDR2 of the Nexys A7,
// which this module does not use yet.
//
// Everything here has 16 bits. Read data is ready one clock after the address.
// The address A0 and SBHE# choose the byte lanes of a write. A read always drives
// both.
//

`default_nettype none

module sb_mem #(
    parameter   ROM_FILE    = "",
    parameter   RAM_KB      = 256               // up to 640, in steps of 64
) (
    input   wire            clock,

    input   wire    [23:0]  sa,
    input   wire            sbhe_n,
    input   wire    [15:0]  sd_in,
    output  wire    [15:0]  sd_out,
    output  wire            sd_oe,
    input   wire            memr_n,
    input   wire            memw_n
);

    //
    // ZM3: decode
    //
    wire            rom_cs_n = ~((sa[23:17] == 7'b0000_111) | (sa[23:17] == 7'b1111_111));
    wire            ram_cs_n = ~(sa < 24'(RAM_KB * 1024));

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


    assign  sd_out = rom_oe ? rom_d : ram_d;
    assign  sd_oe  = rom_oe | (~ram_cs_n & ~memr_n);

endmodule

`default_nettype wire
