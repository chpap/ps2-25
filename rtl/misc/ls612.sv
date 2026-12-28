//
// LS612
// 74LS612-LIKE MEMORY MAPPER
//
// Sixteen registers of twelve bits with one port for the CPU and one that puts
// the register chosen by MA on the MO outputs. An AT uses it for the DMA page
// registers, at I/O ports 80h to 8Fh, and connects only eight of the bits.
//
//   cs_n   strobe_n   rw
//   L      L          L     register rs takes d
//   L      X          H     register rs is read on d_out
//
// The real part has pass mode too (MM# high), which puts MA on the outputs
// instead of a register. No AT uses it, so it is not here.
//
// The strobe is a level on the real part. Here the register is written on every
// rising edge of clock while it is low, so rs and d must hold until it goes high.
// The 3-state outputs are split into a value and an _oe. There is no reset, as on
// the real part, but an FPGA starts the registers at zero.
//

module ls612 (
    input   logic           clock,

    // CPU port
    input   logic           cs_n,           // pin 4
    input   logic           strobe_n,       // pin 5
    input   logic           rw,             // pin 6,  high = read
    input   logic   [3:0]   rs,             // RS3..RS0
    input   logic   [11:0]  d_in,           // D11..D0
    output  logic   [11:0]  d_out,
    output  logic           d_oe,           // d_out is driving the bus

    // Map port
    input   logic           me_n,           // pin 21, enables the outputs
    input   logic   [3:0]   ma,             // MA3..MA0
    output  logic   [11:0]  mo,             // MO11..MO0
    output  logic           mo_oe           // mo is driving the bus
);

    logic   [11:0]  map [0:15];

    initial
        for (int i = 0; i < 16; i++) map[i] = 12'h000;

    always_ff @(posedge clock) begin
        if (~cs_n & ~strobe_n & ~rw)
            map[rs] <= d_in;
    end

    assign  d_out = map[rs];
    assign  d_oe  = ~cs_n & rw;

    assign  mo    = map[ma];
    assign  mo_oe = ~me_n;

endmodule
