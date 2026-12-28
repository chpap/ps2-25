//
// Stand-ins for the Xilinx primitives in nexys_a7_top.sv, for simulation only.
//

`timescale 1ns/1ps

// Only as good as the benches need. The frequency of CLKOUT0 follows the
// parameters that the top file sets.
module MMCME2_BASE #(
    parameter real  CLKIN1_PERIOD       = 0.0,
    parameter       DIVCLK_DIVIDE       = 1,
    parameter real  CLKFBOUT_MULT_F     = 5.0,
    parameter real  CLKOUT0_DIVIDE_F    = 1.0
) (
    input   CLKIN1, CLKFBIN, PWRDWN, RST,
    output  CLKFBOUT, CLKFBOUTB,
    output  CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
    output  CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6,
    output  LOCKED
);
    reg     out0 = 1'b0;
    reg     lock = 1'b0;

    always #(CLKIN1_PERIOD * DIVCLK_DIVIDE * CLKOUT0_DIVIDE_F / CLKFBOUT_MULT_F / 2.0) out0 = ~out0;
    initial #500 lock = 1'b1;

    assign  CLKOUT0  = out0;
    assign  CLKFBOUT = CLKIN1;
    assign  LOCKED   = lock;
endmodule

module BUFG (input I, output O);
    assign O = I;
endmodule
