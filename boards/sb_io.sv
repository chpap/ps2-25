//
// sb_io
// PS/2 MODEL 25 286 SYSTEM BOARD: CLOCK/CALENDAR AND SYSTEM CONTROL PORTS
//
//   ZM35  DS1287      clock, calendar and setup RAM         ds1287
//   SP1               speaker                               in this file
//
//   061       system control port B
//               write  0 timer 2 gate, 1 speaker data, 2 parity check off,
//                      3 channel check off
//               read   the same, 4 refresh toggle, 5 timer 2 out,
//                      6 channel check, 7 parity check
//   070, 071  DS1287 address and data. Bit 7 of 70h masks NMI
//   080, 190  POST code display, write only here. The BIOS of this machine
//             uses 190h, software for the PC/AT 80h
//   092       system control port A
//               0 reset the CPU, 1 gate A20, 3 lock the password in the DS1287,
//               6 and 7 fixed disk light
//   094       setup enable: bit 7 low opens the system board's setup registers,
//             bit 5 low those of the VGA
//   102-104   setup registers of the system board
//
// The setup registers hold what POST writes, tests and reads back (33F5381,
// F000:0272 to F000:02EA). They do nothing yet, because the serial and parallel
// ports that 102h places are not here. The 8042 is not here either: a20_gate is
// only what port 92h asks for.
//

`default_nettype none

module sb_io #(
    parameter   CLOCK_HZ        = 20_000_000,
    parameter   RTC_XTAL_HZ     = 32_768        // A bench raises it
) (
    input   wire            clock,
    input   wire            reset,

    input   wire    [9:0]   sa,
    input   wire            aen,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   sd_in,
    output  logic   [7:0]   sd_out,
    output  wire            sd_oe,

    // System control
    output  wire            a20_gate,
    output  wire            hot_reset,
    output  wire            nmi,
    input   wire            io_ch_ck_n,         // Error on an adapter card

    // Timer and speaker
    input   wire            refresh_req,
    output  wire            timer_2_gate,
    input   wire            timer_2_out,
    output  wire            speaker,

    output  wire            irq8_n,
    output  logic   [7:0]   post_code
);

    //
    // Decode. A register takes the data as IOW# goes high.
    //
    logic           prev_iow_n = 1'b1;
    logic   [7:0]   prev_sd;

    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_sd    <= sd_in;
    end

    wire            write     = iow_n & ~prev_iow_n;

    wire            port_61   = ~aen & (sa == 10'h061);
    wire            port_70   = ~aen & (sa == 10'h070);
    wire            port_71   = ~aen & (sa == 10'h071);
    wire            port_92   = ~aen & (sa == 10'h092);
    wire            port_94   = ~aen & (sa == 10'h094);
    wire            port_post = ~aen & (sa == 10'h080 | sa == 10'h190);


    //
    // Registers
    //
    logic   [3:0]   control_b;
    logic   [7:0]   control_a;
    logic           nmi_off;

    always_ff @(posedge clock) begin
        if (reset) begin
            control_b <= 4'b0000;
            control_a <= 8'h00;
            nmi_off   <= 1'b1;
            post_code <= 8'h00;
        end
        else if (write) begin
            if (port_61)    control_b <= prev_sd[3:0];
            if (port_70)    nmi_off   <= prev_sd[7];
            if (port_post)  post_code <= prev_sd;
            // The lock can only be set. Only a reset of the whole machine clears it
            if (port_92)    control_a <= {prev_sd[7:6], 2'b00, prev_sd[3] | control_a[3],
                                          1'b0, prev_sd[1:0]};
        end
    end

    // Setup. Bit 3 of 102h always reads 1.
    logic   [1:0]   setup_n;                    // bits 7 and 5 of 94h
    logic   [7:0]   setup_102;
    logic   [3:0]   setup_103;
    logic   [4:0]   setup_104;

    wire            port_setup = ~aen & ~setup_n[1] & (sa >= 10'h102) & (sa <= 10'h104);

    always_ff @(posedge clock) begin
        if (reset) begin
            setup_n   <= 2'b11;
            setup_102 <= 8'h00;
            setup_103 <= 4'h0;
            setup_104 <= 5'h00;
        end
        else if (write) begin
            if (port_94)
                setup_n <= {prev_sd[7], prev_sd[5]};
            if (port_setup)
                case (sa[2:0])
                    3'd2:       setup_102 <= prev_sd;
                    3'd3:       setup_103 <= prev_sd[3:0];
                    default:    setup_104 <= prev_sd[4:0];
                endcase
        end
    end

    assign  hot_reset    = control_a[0];
    assign  a20_gate     = control_a[1];
    assign  timer_2_gate = control_b[0];
    assign  speaker      = control_b[1] & timer_2_out;


    //
    // Refresh toggle: changes with every request of timer 1
    //
    logic           refresh_toggle = 1'b0;
    logic           prev_refresh_req = 1'b0;

    always_ff @(posedge clock) begin
        prev_refresh_req <= refresh_req;
        if (refresh_req & ~prev_refresh_req)
            refresh_toggle <= ~refresh_toggle;
    end


    //
    // NMI: the channel check, held until port 61h turns it off. There is no parity
    //
    logic           channel_check;

    always_ff @(posedge clock) begin
        if (reset | control_b[3])
            channel_check <= 1'b0;
        else if (~io_ch_ck_n)
            channel_check <= 1'b1;
    end

    assign  nmi = channel_check & ~nmi_off;


    //
    // ZM35: DS1287
    //
    // The lock hides the password, in 38h-3Fh, until the machine is reset.
    //
    logic           password = 1'b0;
    wire            locked = password & control_a[3];
    wire    [7:0]   rtc_d;
    wire            rtc_oe;

    always_ff @(posedge clock)
        if (write & port_70) password <= (prev_sd[6:3] == 4'b0111);

    ds1287 #(
        .CLOCK_HZ       (CLOCK_HZ),
        .XTAL_HZ        (RTC_XTAL_HZ)
    ) zm35_ds1287 (
        .clock          (clock),
        .reset_n        (~reset),
        .cs_n           (locked),
        .as             (port_70 & ~iow_n),
        .rd_n           (~port_71 | ior_n),
        .wr_n           (~port_71 | iow_n),
        .ad_in          (sd_in),
        .ad_out         (rtc_d),
        .ad_oe          (rtc_oe),
        .irq_n          (irq8_n)
    );


    //
    // Reads
    //
    always_comb
        if (rtc_oe)
            sd_out = rtc_d;
        else if (port_61)
            sd_out = {1'b0, channel_check, timer_2_out, refresh_toggle, control_b};
        else if (port_94)
            sd_out = {setup_n[1], 1'b1, setup_n[0], 5'b11111};
        else if (port_setup)
            case (sa[2:0])
                3'd2:       sd_out = setup_102 | 8'h08;
                3'd3:       sd_out = {4'h0, setup_103};
                default:    sd_out = {3'b000, setup_104};
            endcase
        else
            sd_out = control_a;

    assign  sd_oe = rtc_oe | (~ior_n & (port_61 | port_92 | port_94 | port_setup));

endmodule

`default_nettype wire
