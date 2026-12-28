//
// LS373
// 74LS373-LIKE OCTAL TRANSPARENT LATCH
//
//   g   q
//   H   d (transparent)
//   L   d as it was when g fell
//
// The real part has no clock. Here the held byte lives in a flip-flop instead
// of an inferred latch, so it times cleanly on an FPGA. While g is high, d
// still reaches q combinationally. d and g must be synchronous to clock, and g
// must be high across at least one rising edge. If d changes on the same edge
// that drops g, the byte from before the edge is the one held.
//
// The 3-state outputs are split into q and q_oe, since FPGAs have no internal
// 3-state buses: where the real outputs would float, q_oe is low and whatever
// merges the bus must ignore q. As on the real part, oe_n does not affect the
// latch itself.
//
// There is no reset, as on the real part: q is unknown until the first latch.
//

module ls373 (
    input   logic           clock,
    input   logic           g,          // pin 11, latch enable
    input   logic           oe_n,       // pin 1,  output control
    input   logic   [7:0]   d,          // 8D..1D
    output  logic   [7:0]   q,          // 8Q..1Q
    output  logic           q_oe        // q is driving the bus
);

    logic   [7:0]   held;

    always_ff @(posedge clock) begin
        if (g)
            held <= d;
    end

    assign q    = g ? d : held;
    assign q_oe = ~oe_n;

endmodule
