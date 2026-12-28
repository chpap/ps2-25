//
// VRAM64KX8
// 64 KB OF VIDEO MEMORY: ONE MAP OF THE VGA
//
// Stands for two 64K x 4 DRAMs. The real chips have one port, which the VGA shares
// between the processor and the display. This is block RAM with two ports, so each has
// its own, with its own clock. The data follows the address one clock later.
//
// ADDR_BITS = 15 makes half of it, for an FPGA with little block RAM. The upper half
// then shows the lower half again.
//

`default_nettype none

module vram64kx8 #(
    parameter   ADDR_BITS   = 16
) (
    // Processor
    input   wire            clock,
    input   wire            we,
    input   wire    [15:0]  a,
    input   wire    [7:0]   d,
    output  logic   [7:0]   q,

    // Display
    input   wire            dot_clock,
    input   wire    [15:0]  dot_a,
    output  logic   [7:0]   dot_q
);

    (* ram_style = "block" *)
    logic   [7:0]   mem [0:2**ADDR_BITS-1] = '{default: 8'h00};

    always_ff @(posedge clock) begin
        if (we) mem[a[ADDR_BITS-1:0]] <= d;
        q <= mem[a[ADDR_BITS-1:0]];
    end

    always_ff @(posedge dot_clock)
        dot_q <= mem[dot_a[ADDR_BITS-1:0]];

endmodule

`default_nettype wire
