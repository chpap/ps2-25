//
// sb4
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 4 OF 6: SYSTEM I/O
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 4. The Model 25 286 has nearly the same board.
//
//   ZM2   VL82C100    DMA, interrupts and timer        vl82c100
//   ZM31  85D9232     IBM gate array                   in this file
//   ZM10  LS245       buffer to sheets 3 and 5         not here yet
//
//   080, 190  POST code display, write only here. The BIOS of this machine
//             uses 190h, software for the PC/AT 80h
//   092       system control port A
//               0 reset the CPU, 1 gate A20, 3 lock the password in the DS1287,
//               6 and 7 fixed disk light
//   094       setup enable: bit 7 low opens the system board's setup registers,
//             bit 5 low those of the VGA
//   102-104   setup registers of the system board
//
// Interrupts, as this sheet wires them
//   1 keyboard   4 serial     6 diskette   7 parallel   8 DS1287
//   9 VGA       12 mouse     13 80287     14 fixed disk
// DMA channel 2 is the diskette, 3 the fixed disk.
//
// There is no data sheet for ZM31. Its ports hold what POST writes, tests and reads
// back (33F5381, F000:0272 to F000:02EA). 103h and 104h set the RAM, as its code at
// F000:0D52 and F000:0DAA uses them. POST leaves 1Fh in 104h before it tests RAM, so
// a 1 there puts a bank on. That it starts with 1Fh is a guess. 102h does nothing yet,
// because the serial and parallel ports that it places are not here.
//

`default_nettype none

module sb4 (
    input   wire            clock,
    input   wire            reset,

    // Interrupts. 0 and 2 are used in ZM2.
    input   wire    [15:0]  irq,
    input   wire            inta_n,
    output  wire            intr,

    // DMA
    output  wire            hold,
    input   wire            hlda,
    input   wire            io_ch_rdy,
    input   wire    [7:0]   drq,
    output  wire    [7:0]   dack_n,
    output  wire            tc,
    output  wire            aen,                // a DMA controller has the bus

    // Timer
    input   wire            timer_clk,          // 1.193182 MHz
    output  wire            refresh_req,        // timer 1
    output  wire            timer_2_out,

    // System bus. sa_out and the _out commands count while aen is high.
    input   wire    [9:0]   sa_in,
    output  wire    [23:0]  sa_out,
    output  wire            sbhe_n_out,
    input   wire            ior_n,
    input   wire            iow_n,
    output  wire            ior_n_out,
    output  wire            iow_n_out,
    output  wire            memr_n_out,
    output  wire            memw_n_out,
    input   wire    [7:0]   sd_in,
    output  logic   [7:0]   sd_out,
    output  wire            sd_oe,

    // System control. The 8042 on sheet 3 asks for the same as port 92h.
    input   wire            kbc_reset_n,        // P20
    input   wire            kbc_a20,            // P21
    output  wire            a20_gate,
    output  wire            cpu_reset_req,
    output  wire            password_lock,

    // RAM, sheet 1
    output  wire    [2:0]   ram_sel,
    output  wire    [4:0]   bank_on,

    // VGA, sheet 6
    output  wire            vga_setup_n,

    output  logic   [7:0]   post_code
);

    //
    // ZM2
    //
    // It would answer at 090h-09Fh with its page registers, where ZM31 has ports.
    // XA9 of ZM2 comes from ZM31, which is taken to be what keeps ZM2 out of there.
    //
    wire            zm31_range = (sa_in[9:4] == 6'h09);
    wire    [7:0]   zm2_d;
    wire            zm2_oe;

    vl82c100 zm2 (
        .clock          (clock),
        .reset          (reset),
        .irq            (irq),
        .inta_n         (inta_n),
        .intr           (intr),
        .hold           (hold),
        .hlda           (hlda),
        .io_ch_rdy      (io_ch_rdy),
        .drq            (drq),
        .dack_n         (dack_n),
        .tc             (tc),
        .aen            (aen),
        .timer_clk      (timer_clk),
        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),
        .sa_in          ({sa_in[9] | zm31_range, sa_in[8:0]}),
        .sa_out         (sa_out),
        .sbhe_n_out     (sbhe_n_out),
        .ior_n          (ior_n),
        .iow_n          (iow_n),
        .ior_n_out      (ior_n_out),
        .iow_n_out      (iow_n_out),
        .memr_n_out     (memr_n_out),
        .memw_n_out     (memw_n_out),
        .sd_in          (sd_in),
        .sd_out         (zm2_d),
        .sd_oe          (zm2_oe)
    );


    //
    // ZM31: decode. A register takes the data as IOW# goes high.
    //
    logic           prev_iow_n = 1'b1;
    logic   [7:0]   prev_sd;

    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_sd    <= sd_in;
    end

    wire            write     = iow_n & ~prev_iow_n;

    wire            port_92   = ~aen & (sa_in == 10'h092);
    wire            port_94   = ~aen & (sa_in == 10'h094);
    wire            port_post = ~aen & (sa_in == 10'h080 | sa_in == 10'h190);


    //
    // ZM31: system control port A
    //
    logic   [7:0]   control_a;

    always_ff @(posedge clock) begin
        if (reset) begin
            control_a <= 8'h00;
            post_code <= 8'h00;
        end
        else if (write) begin
            if (port_post)  post_code <= prev_sd;
            // The lock can only be set. Only a reset of the whole machine clears it
            if (port_92)    control_a <= {prev_sd[7:6], 2'b00, prev_sd[3] | control_a[3],
                                          1'b0, prev_sd[1:0]};
        end
    end

    assign  cpu_reset_req = control_a[0] | ~kbc_reset_n;
    assign  a20_gate      = control_a[1] | kbc_a20;
    assign  password_lock = control_a[3];


    //
    // ZM31: setup. Bit 3 of 102h always reads 1.
    //
    logic   [1:0]   setup_n;                    // bits 7 and 5 of 94h
    logic   [7:0]   setup_102;
    logic   [3:0]   setup_103;
    logic   [4:0]   setup_104;

    wire            port_setup = ~aen & ~setup_n[1] & (sa_in >= 10'h102) & (sa_in <= 10'h104);

    always_ff @(posedge clock) begin
        if (reset) begin
            setup_n   <= 2'b11;
            setup_102 <= 8'h00;
            setup_103 <= 4'h0;
            setup_104 <= 5'h1F;
        end
        else if (write) begin
            if (port_94)
                setup_n <= {prev_sd[7], prev_sd[5]};
            if (port_setup)
                case (sa_in[2:0])
                    3'd2:       setup_102 <= prev_sd;
                    3'd3:       setup_103 <= prev_sd[3:0];
                    default:    setup_104 <= prev_sd[4:0];
                endcase
        end
    end


    assign  ram_sel  = setup_103[2:0];
    assign  bank_on = setup_104;

    assign  vga_setup_n = setup_n[0];


    //
    // Data
    //
    always_comb
        if (zm2_oe)
            sd_out = zm2_d;
        else if (port_94)
            sd_out = {setup_n[1], 1'b1, setup_n[0], 5'b11111};
        else if (port_setup)
            case (sa_in[2:0])
                3'd2:       sd_out = setup_102 | 8'h08;
                3'd3:       sd_out = {4'h0, setup_103};
                default:    sd_out = {3'b000, setup_104};
            endcase
        else
            sd_out = control_a;

    assign  sd_oe = zm2_oe | (~ior_n & (port_92 | port_94 | port_setup));

endmodule

`default_nettype wire
