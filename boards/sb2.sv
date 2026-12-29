//
// sb2
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 2 OF 6: PROCESSOR AND BUS CONTROL
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 2, and the VL82C101B data sheet. The Model 25 286 has nearly
// the same board.
//
//   ZM36  80286          SPK286 with 80286 pins             spk286_native, in rtl/misc
//   ZM1   80287          empty socket                       not here
//   ZM6   VL82C101B      system controller: ready, reset    i82284
//                        and bus commands                   i82288
//                        wait states and 8-bit cycles       in this file
//   ZM4   VL82C103A      address buffer                     ls373
//   ZM5   VL82C104       data buffer                        in this file
//
// The VLSI chips are built from the discrete PC/AT parts that they replace.
//
// What it does
//   - Runs the 80286 and turns its status into ALE and the command lines.
//   - Adds the wait states of the VL82C101B, as this board straps it: 1 for RAM
//     (RAM_WTST high) and for 16-bit devices, 2 for the ROM (ROM_WTST low) and 4 for
//     8-bit devices and interrupt acknowledges. IO CH RDY can stretch any cycle.
//   - Splits a word access to an 8-bit device into two byte cycles, with SA0 low
//     and then high, and puts odd bytes on the lane that the device uses.
//   - Resets the CPU alone for port 92h and after a shutdown cycle, which is how
//     286 software gets back to real mode.
//
// Clocks
//   clock is CLK, 20 MHz, twice the speed of the 80286, and runs everything.
//   All inputs must be synchronous to it.
//
// Differences from the real machine
//   - spk286_native puts an idle and an address-setup clock between bus cycles.
//     A memory cycle with one wait state takes 5 processor clocks, not 3.
//

`default_nettype none

module sb2 #(
    // Wait states in processor clocks, from table 1 of the VL82C101B data sheet
    parameter   RAM_WAIT    = 1,                // and other 16-bit devices
    parameter   ROM_WAIT    = 2,
    parameter   BYTE_WAIT   = 4                 // 8-bit devices, memory or I/O
) (
    input   wire            clock,

    // Reset
    input   wire            pwr_good,
    output  wire            reset,              // everything but the CPU
    input   wire            hot_reset,          // rising edge: reset the CPU alone

    // Interrupts and hold
    input   wire            intr,
    input   wire            nmi,
    input   wire            hold,
    output  wire            hlda,

    // Cycle control
    input   wire            a20_gate,           // 0 forces A20 low
    input   wire            cs16_n,             // the addressed device has 16 bits
    input   wire            rom_cs_n,
    input   wire            io_ch_rdy,          // 0 = extend the cycle

    // System bus. The _oe is off while a DMA controller has it.
    output  wire    [23:0]  sa,
    output  wire            sbhe_n,
    output  wire            sa_oe,
    input   wire    [15:0]  sd_in,
    output  wire    [15:0]  sd_out,
    output  wire            sd_oe,
    output  wire            memr_n,
    output  wire            memw_n,
    output  wire            ior_n,
    output  wire            iow_n,
    output  wire            inta_n,
    output  wire            ale,

    output  wire            halted
);

    //
    // ZM36: 80286
    //
    wire    [23:0]  cpu_a;
    wire            cpu_bhe_n;
    wire            cpu_s1_n;
    wire            cpu_s0_n;
    wire            m_io;
    wire            cod_inta_n;
    wire    [15:0]  cpu_d_in;
    wire    [15:0]  cpu_d_out;
    wire            ready_n;
    wire            cpu_reset;

    spk286_native zm36_80286 (
        .clk            (clock),
        .reset          (cpu_reset),
        .timing_policy  (2'b00),
        .a              (cpu_a),
        .bhe_n          (cpu_bhe_n),
        .s1_n           (cpu_s1_n),
        .s0_n           (cpu_s0_n),
        .m_io           (m_io),
        .cod_inta_n     (cod_inta_n),
        .bus_oe         (),
        .d_in           (cpu_d_in),
        .d_out          (cpu_d_out),
        .d_oe           (sd_oe),
        .lock_n         (),
        .ready_n        (ready_n),
        .hold           (hold),
        .hlda           (hlda),
        .intr           (intr),
        .nmi            (nmi),
        .pereq          (1'b0),
        .busy_n         (1'b1),
        .error_n        (1'b1),
        .peack_n        (),
        .halted         (halted),
        .shutdown       ()
    );

    // The outputs of spk286_native are low until its first clock in reset, which
    // would look like a bus cycle that never ends
    wire            s1_n = cpu_s1_n | reset;
    wire            s0_n = cpu_s0_n | reset;


    //
    // ZM6: 82284 half
    //
    wire            srdy_n;
    wire            pclk;

    i82284 zm6_82284 (
        .clock          (clock),
        .res_n          (pwr_good),
        .reset          (reset),
        .s0_n           (s0_n),
        .s1_n           (s1_n),
        .srdy_n         (srdy_n),
        .srdyen_n       (1'b0),
        .ardy_n         (1'b1),
        .ardyen_n       (1'b1),
        .ready_n        (ready_n),
        .pclk           (pclk)
    );


    //
    // ZM6: 82288 half
    //
    wire            mrdc_n;
    wire            mwtc_n;
    wire            iorc_n;
    wire            iowc_n;

    i82288 zm6_82288 (
        .clock          (clock),
        .s0_n           (s0_n),
        .s1_n           (s1_n),
        .m_io           (m_io),
        .ready_n        (ready_n),
        .cenl           (1'b1),
        .cen            (1'b1),
        .cmdly          (1'b0),
        .mrdc_n         (mrdc_n),
        .mwtc_n         (mwtc_n),
        .iorc_n         (iorc_n),
        .iowc_n         (iowc_n),
        .inta_n         (inta_n),
        .ale            (ale),
        .den            (),
        .dt_r           (),
        .mce            ()
    );


    //
    // ZM4: address latch
    //
    // SA0 comes from the 8-bit cycle logic below instead of straight from here.
    //
    wire    [23:0]  la;
    wire            la_oe;

    ls373 zm4_low  (.clock(clock), .g(ale), .oe_n(hlda), .d(cpu_a[7:0]),   .q(la[7:0]),   .q_oe(la_oe));
    ls373 zm4_mid  (.clock(clock), .g(ale), .oe_n(hlda), .d(cpu_a[15:8]),  .q(la[15:8]),  .q_oe());
    ls373 zm4_high (.clock(clock), .g(ale), .oe_n(hlda), .d(cpu_a[23:16]), .q(la[23:16]), .q_oe());

    logic           bhe_n_latch = 1'b1;

    always_ff @(posedge clock)
        if (ale) bhe_n_latch <= cpu_bhe_n;

    wire            la_bhe_n = ale ? cpu_bhe_n : bhe_n_latch;


    //
    // ZM6: wait states and 8-bit cycles
    //
    // in_tc is on from the first Tc to the end of the bus cycle. count is the
    // number of periods of CLK since the command started.
    //
    // A word cycle to an 8-bit device runs its command twice. The gap between them
    // is three periods of CLK: the address changes in the middle of it, so that it
    // holds for one after the first command and is ready for one before the second.
    //
    logic           in_tc = 1'b0;
    logic   [3:0]   count = 4'd0;
    logic           second_byte = 1'b0;
    logic   [1:0]   gap = 2'd0;
    logic   [7:0]   low_byte;

    wire            memory  = ~mrdc_n | ~mwtc_n;
    wire            io      = ~iorc_n | ~iowc_n;
    wire            split   = (memory | io) & cs16_n & ~la_bhe_n & ~la[0];

    // No wait states in a halt or shutdown cycle, which has no command
    wire    [2:0]   waits   = ~(memory | io | ~inta_n)  ? 3'd0            :
                              ~inta_n | cs16_n          ? 3'(BYTE_WAIT)   :
                              memory & ~rom_cs_n        ? 3'(ROM_WAIT)    : 3'(RAM_WAIT);
    wire            done    = in_tc & (gap == 2'd0) & (count >= {waits, 1'b0}) & io_ch_rdy;

    // READY ends a Tc at the end of its phase 2
    wire            cycle_end = ~ready_n & pclk;

    always_ff @(posedge clock) begin
        if (ale) begin
            in_tc       <= 1'b1;
            count       <= 4'd0;
            second_byte <= 1'b0;
            gap         <= 2'd0;
        end
        else if (in_tc) begin
            if (cycle_end)
                in_tc <= 1'b0;
            else if (gap != 2'd0) begin
                gap   <= gap - 2'd1;
                count <= 4'd0;
                if (gap == 2'd3)
                    second_byte <= 1'b1;
            end
            else if (done & split & ~second_byte) begin
                gap      <= 2'd3;
                low_byte <= sd_in[7:0];
            end
            else if (~&count)
                count <= count + 4'd1;
        end

        if (reset)
            in_tc <= 1'b0;
    end

    assign  srdy_n = ~(done & (~split | second_byte));

    wire            pause = (gap != 2'd0);

    assign  memr_n = mrdc_n | pause;
    assign  memw_n = mwtc_n | pause;
    assign  ior_n  = iorc_n | pause;
    assign  iow_n  = iowc_n | pause;

    assign  sa     = {la[23:21], la[20] & a20_gate, la[19:1], la[0] | second_byte};
    assign  sbhe_n = la_bhe_n;
    assign  sa_oe  = la_oe;


    //
    // ZM5: data transceivers
    //
    // An 8-bit device is on SD7-SD0 at odd addresses too.
    //
    wire            swap = cs16_n & sa[0];

    assign  sd_out   = {cpu_d_out[15:8], swap ? cpu_d_out[15:8] : cpu_d_out[7:0]};
    assign  cpu_d_in = {swap ? sd_in[7:0] : sd_in[15:8],
                        split ? low_byte : sd_in[7:0]};


    //
    // ZM6: CPU reset
    //
    // The 80286 needs 16 periods of CLK. 64 also lets a bus cycle that the reset
    // cuts short come to its end, as the 82288 does not see this reset.
    //
    logic   [6:0]   cpu_reset_count = 7'd0;
    logic           prev_hot_reset = 1'b0;

    wire            shutdown_cycle = ale & ({cod_inta_n, m_io} == 2'b01) & ~s1_n & ~s0_n & ~cpu_a[1];

    always_ff @(posedge clock) begin
        prev_hot_reset <= hot_reset;
        if (reset)
            cpu_reset_count <= 7'd0;
        else if (shutdown_cycle | (hot_reset & ~prev_hot_reset))
            cpu_reset_count <= 7'd64;
        else if (cpu_reset_count != 7'd0)
            cpu_reset_count <= cpu_reset_count - 7'd1;
    end

    assign  cpu_reset = reset | (cpu_reset_count != 7'd0);

endmodule

`default_nettype wire
