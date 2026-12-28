//
// i82284
// 82284-LIKE CLOCK GENERATOR AND READY/RESET SYNCHRONIZER
//
// CLK is twice the processor clock: 20 MHz for a 10 MHz 80286. The real part
// makes CLK from a crystal or from EFI. Here clock is CLK itself, made by the
// FPGA board, so there are no oscillator pins.
//
// A processor clock is two periods of CLK, called phase 1 and phase 2. The 80286
// starts phase 1 of a bus cycle by pulling S0# or S1# low, and this module finds
// the phase from that. pclk is low in phase 1 and high in phase 2. Between bus
// cycles it keeps running, and it is right only after the first bus cycle.
//
// ready_n is low for phase 2 of the processor clock in which SRDY# or ARDY# was
// seen, so the 80286 and the 82288 both sample it at the end of that phase.
//
//   srdy_n, srdyen_n    sampled at the end of phase 1
//   ardy_n, ardyen_n    the same, after one more register. As the real ARDY#,
//                       this costs one period of CLK more
//

module i82284 (
    input   logic           clock,          // pin 10, CLK

    // Reset
    input   logic           res_n,          // pin 11
    output  logic           reset,          // pin 12

    // Bus cycle status from the 80286
    input   logic           s0_n,           // pin 16
    input   logic           s1_n,           // pin 15

    // Ready
    input   logic           srdy_n,         // pin 2
    input   logic           srdyen_n,       // pin 3
    input   logic           ardy_n,         // pin 1
    input   logic           ardyen_n,       // pin 17
    output  logic           ready_n,        // pin 4

    output  logic           pclk            // pin 13
);

    wire    status = ~s0_n | ~s1_n;
    logic   prev_status = 1'b0;

    initial begin
        reset   = 1'b1;
        ready_n = 1'b1;
        pclk    = 1'b0;
    end

    always_ff @(posedge clock)
        reset <= ~res_n;

    always_ff @(posedge clock) begin
        prev_status <= status;

        // The first period of CLK with a status is phase 1
        if (status & ~prev_status)
            pclk <= 1'b1;
        else
            pclk <= ~pclk;
    end

    // A new status always means that no cycle can end yet
    logic   ardy_ff = 1'b0;

    always_ff @(posedge clock) begin
        ardy_ff <= ~ardy_n & ~ardyen_n;

        if (~pclk & ~status)
            ready_n <= ~((~srdy_n & ~srdyen_n) | ardy_ff);
        else
            ready_n <= 1'b1;
    end

endmodule
