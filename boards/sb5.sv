//
// sb5
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 5 OF 6: CLOCK, SERIAL AND PARALLEL PORTS
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 5. The Model 25 286 has nearly the same board.
//
//   ZM35  DS1287      clock, calendar and setup RAM    ds1287
//   ZM15  F04         inverter for its interrupt       in this file (one of six)
//   ZM9   VL16C451    serial and parallel ports        not here yet
//
// The strobes of ZM35 come from ZM3 on sheet 1. Its CS# is grounded, and its RESET#
// is POWER GOOD.
//

`default_nettype none

module sb5 #(
    parameter   CLOCK_HZ        = 20_000_000,
    parameter   RTC_XTAL_HZ     = 32_768        // A bench raises it
) (
    input   wire            clock,
    input   wire            pwr_good,

    // Sheet 1
    input   wire            rtc_as,
    input   wire            rtc_ds_n,
    input   wire            rtc_rw_n,

    // System bus
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,

    output  wire            rtc_irq             // sheet 4, IRQ8
);

    wire            rtc_irq_n;

    ds1287 #(
        .CLOCK_HZ       (CLOCK_HZ),
        .XTAL_HZ        (RTC_XTAL_HZ)
    ) zm35 (
        .clock          (clock),
        .reset_n        (pwr_good),
        .cs_n           (1'b0),
        .as             (rtc_as),
        .rd_n           (rtc_ds_n),
        .wr_n           (rtc_rw_n),
        .ad_in          (sd_in),
        .ad_out         (sd_out),
        .ad_oe          (sd_oe),
        .irq_n          (rtc_irq_n)
    );

    assign  rtc_irq = ~rtc_irq_n;

endmodule

`default_nettype wire
