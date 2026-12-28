//
// ROM64KX16
// 128 KB ROM WITH A 16-BIT DATA BUS, LIKE THE TC531024
//
// The real part is asynchronous. Here it is block RAM: the outputs follow the
// address one clock later, so the address must be there one clock before the data
// is needed.
//
// MEM_FILE is a $readmemh file with one 16-bit word per line, made by
// scripts/rom_to_mem.sh. If it is empty every word reads FFFF, like an empty
// socket with pull-ups.
//

module rom64kx16 #(
    parameter   MEM_FILE    = ""
) (
    input   logic           clock,
    input   logic           ce_n,
    input   logic           oe_n,
    input   logic   [15:0]  a,
    output  logic   [15:0]  d,
    output  logic           d_oe            // d is driving the bus
);

    (* rom_style = "block" *)
    logic   [15:0]  mem [0:65535];

    initial begin
        if (MEM_FILE != "")
            $readmemh(MEM_FILE, mem);
        else
            for (int i = 0; i < 65536; i++) mem[i] = 16'hFFFF;
    end

    always_ff @(posedge clock)
        d <= mem[a];

    assign  d_oe = ~ce_n & ~oe_n;

endmodule
