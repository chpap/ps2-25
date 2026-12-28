//
// LS245
// 74LS245-LIKE OCTAL BUS TRANSCEIVER
//
//   oe_n   dir
//   L      H     a drives b
//   L      L     b drives a
//   H      X     both sides isolated
//
// Each bidirectional side is split into the level seen on the bus (_in), the
// byte the transceiver puts on it (_out) and whether it is driving (_oe),
// since FPGAs have no internal 3-state buses. Where the real pins would float,
// _oe is low and whatever merges the bus must ignore _out. At most one side
// drives at a time.
//
// Purely combinational, as on the real part. a_out never depends on a_in, nor
// b_out on b_in, but a board that feeds both merged buses straight back into
// _in can still form a combinational loop on paper: a_in -> b_out -> b_in ->
// a_out -> a_in. Merge each _in from the other drivers only.
//

module ls245 (
    input   logic           dir,        // pin 1,  high = A to B
    input   logic           oe_n,       // pin 19, enable
    input   logic   [7:0]   a_in,       // A8..A1
    output  logic   [7:0]   a_out,
    output  logic           a_oe,       // a_out is driving the A bus
    input   logic   [7:0]   b_in,       // B8..B1
    output  logic   [7:0]   b_out,
    output  logic           b_oe        // b_out is driving the B bus
);

    assign a_out = b_in;
    assign a_oe  = ~oe_n & ~dir;

    assign b_out = a_in;
    assign b_oe  = ~oe_n & dir;

endmodule
