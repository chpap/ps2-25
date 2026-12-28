//
// LS74
// 74LS74-LIKE D FLIP-FLOP WITH PRESET AND CLEAR
//
// This is one of the two independent flip-flops in the package, since the
// schematics draw and place each half on its own. Use two for a whole part.
//
//   pr_n   clr_n   clk       q   q_n
//   L      H       X         H   L
//   H      L       X         L   H
//   L      L       X         H   H
//   H      H       rising    d   ~d
//   H      H       else      unchanged
//
// clk is a signal here, not an FPGA clock: it is sampled by clock and its rising
// edges are detected, so each of its levels must last at least one period of
// clock, and all inputs must be synchronous to clock.
//
// The outputs change one clock after clk rises or pr_n or clr_n falls. They
// take d as it was before clk rose, so d may change together with clk. Because
// preset and clear are registered too, a board may feed q or q_n back to them
// without making a combinational loop.
//
// If pr_n and clr_n are released on the same clock the real part settles either
// way. Here it settles set. As on the real part, q is unknown until the first
// preset, clear or clock edge.
//

module ls74 (
    input   logic           clock,
    input   logic           pr_n,       // pin 4 or 10, preset
    input   logic           clr_n,      // pin 1 or 13, clear
    input   logic           clk,        // pin 3 or 11
    input   logic           d,          // pin 2 or 12
    output  logic           q,          // pin 5 or 9
    output  logic           q_n         // pin 6 or 8
);

    logic   prev_clk = 1'b1;
    logic   prev_d;

    always_ff @(posedge clock) begin
        prev_clk <= clk;
        prev_d   <= d;
    end

    always_ff @(posedge clock) begin
        if (~pr_n | ~clr_n) begin
            q   <= ~pr_n;
            q_n <= ~clr_n;
        end
        else if (clk & ~prev_clk) begin
            q   <= prev_d;
            q_n <= ~prev_d;
        end
        else if (q & q_n)
            q_n <= 1'b0;
    end

endmodule
