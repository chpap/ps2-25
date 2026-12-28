//
// sb1
// PS/2 MODEL 25 286 SYSTEM BOARD, SHEET 1 OF 6: SYSTEM RAM AND ROM
//
// Source: PS/2 30-286 schematic, PN 34F0046, Maintenance Information Technologies,
// November 1991, sheet 1, and the VL82C102A data sheet. The Model 25 286 has nearly
// the same board. Its BIOS is in one ROM, ZM46, instead of ZM11 and ZM12.
//
//   ZM3      VL82C102A    memory controller                 in this file
//              decodes for RAM, ROM, the 8042 and the DS1287
//              port 61h, NMI and speaker data
//   ZM46     TC531024     128 KB BIOS ROM, 64K x 16         rom64kx16
//   J9, J10  30-pin SIMMs system RAM                        ddr2_ram, in the top file
//
//   000000-09FFFF   RAM
//   0E0000-0FFFFF   ROM
//   100000-         RAM
//   FE0000-FFFFFF   ROM again, where the 80286 starts
//
// How much RAM answers comes from sheet 4, where the BIOS writes it to the setup
// registers 103h and 104h:
//   ram_sel   0  512 KB       1  640 KB
//             2  640 KB, and 384 KB from 100000
//             3  640 KB, and 1408 KB from 100000
//             4  640 KB, and 3456 KB from 100000
//             as figure 1 of the VL82C102A data sheet has it
//   bank_off  a bit for each 128 KB below 640 KB, bit 0 the lowest: 1 = no RAM there
//
//   061       port B
//               write  0 timer 2 gate, 1 speaker data, 2 parity check off,
//                      3 channel check off
//               read   the same, 4 refresh toggle, 5 timer 2 out,
//                      6 channel check, 7 parity check
//   060, 064  8042, on sheet 3
//   070, 071  DS1287 address and data, on sheet 5. Bit 7 of 70h masks NMI
//
// The DDR2 of the Nexys A7 stands in for the SIMMs, so there is no RAS and CAS timing
// and no parity here.
//
// RAM and ROM have 16 bits. The address A0 and SBHE# choose the byte lanes of a write.
// A read always drives both.
//
// The A20 gate of ZM3 is on sheet 2, where the address is made.
//

`default_nettype none

module sb1 #(
    parameter   ROM_FILE    = ""
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire    [23:0]  sa,
    input   wire            sbhe_n,
    input   wire            aen,
    input   wire    [15:0]  sd_in,
    output  wire    [15:0]  sd_out,
    output  wire            sd_oe,
    input   wire            memr_n,
    input   wire            memw_n,
    input   wire            ior_n,
    input   wire            iow_n,

    // RAM
    output  wire            ram_cs_n,
    input   wire    [15:0]  md_in,

    // Sheet 2
    output  wire            rom_cs_n,
    output  wire            f16,                // RAM or ROM of this board, 16 bits
    output  wire            nmi,

    // Sheet 3
    output  wire            kybd_cs_n,

    // Sheet 4
    input   wire            refresh_req,
    input   wire            timer_2_out,
    input   wire            password_lock,
    input   wire    [2:0]   ram_sel,
    input   wire    [4:0]   bank_off,

    // Sheet 5: the strobes of the DS1287
    output  wire            rtc_as,
    output  wire            rtc_ds_n,           // read
    output  wire            rtc_rw_n,           // write

    input   wire            io_ch_ck_n,         // error on an adapter card
    output  wire            speaker
);

    //
    // ZM3: memory decode
    //
    assign  rom_cs_n = ~((sa[23:17] == 7'b0000_111) | (sa[23:17] == 7'b1111_111));

    logic           ram_here;

    always_comb begin
        ram_here = 1'b0;
        if (sa < 24'h0A0000)
            ram_here = ~bank_off[sa[19:17]] & ((ram_sel != 3'd0) | (sa < 24'h080000));
        else if (sa >= 24'h100000)
            case (ram_sel)
                3'd2:       ram_here = (sa < 24'h160000);
                3'd3:       ram_here = (sa < 24'h260000);
                3'd4:       ram_here = (sa < 24'h460000);
                default:    ram_here = 1'b0;
            endcase
    end

    assign  ram_cs_n = ~ram_here;

    assign  f16      = ~rom_cs_n | ~ram_cs_n;

    //
    // ZM46: ROM
    //
    wire    [15:0]  rom_d;
    wire            rom_oe;

    rom64kx16 #(
        .MEM_FILE       (ROM_FILE)
    ) zm46_rom (
        .clock          (clock),
        .ce_n           (rom_cs_n),
        .oe_n           (memr_n),
        .a              (sa[16:1]),
        .d              (rom_d),
        .d_oe           (rom_oe)
    );


    //
    // ZM3: port B and the NMI mask. A register takes the data as IOW# goes high.
    //
    logic           prev_iow_n = 1'b1;
    logic   [7:0]   prev_sd;
    logic   [3:0]   control_b;
    logic           nmi_off;
    logic           password;                   // 70h points at 38h-3Fh

    wire            port_61 = ~aen & (sa[9:0] == 10'h061);
    wire            port_70 = ~aen & (sa[9:0] == 10'h070);
    wire            port_71 = ~aen & (sa[9:0] == 10'h071);

    assign  kybd_cs_n = aen | ~(sa[9:0] == 10'h060 | sa[9:0] == 10'h064);

    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_sd    <= sd_in[7:0];
        if (reset) begin
            control_b <= 4'b0000;
            nmi_off   <= 1'b1;
            password  <= 1'b0;
        end
        else if (iow_n & ~prev_iow_n) begin
            if (port_61)
                control_b <= prev_sd[3:0];
            if (port_70) begin
                nmi_off  <= prev_sd[7];
                password <= (prev_sd[6:3] == 4'b0111);
            end
        end
    end

    assign  speaker = control_b[1] & timer_2_out;

    // Changes with every refresh request of timer 1
    logic           refresh_toggle = 1'b0;
    logic           prev_refresh_req = 1'b0;

    always_ff @(posedge clock) begin
        prev_refresh_req <= refresh_req;
        if (refresh_req & ~prev_refresh_req)
            refresh_toggle <= ~refresh_toggle;
    end

    // The channel check holds until port 61h turns it off. There is no parity.
    logic           channel_check;

    always_ff @(posedge clock) begin
        if (reset | control_b[3])
            channel_check <= 1'b0;
        else if (~io_ch_ck_n)
            channel_check <= 1'b1;
    end

    assign  nmi = channel_check & ~nmi_off;


    //
    // ZM3: strobes of the DS1287
    //
    // The lock hides the password, in 38h-3Fh, until the machine is reset. CS# of
    // the DS1287 is grounded, so the lock works on the strobes here. The schematic
    // does not show how the real board does it.
    //
    wire            locked = password & password_lock;

    assign  rtc_as   = port_70 & ~iow_n;
    assign  rtc_ds_n = ~port_71 | ior_n | locked;
    assign  rtc_rw_n = ~port_71 | iow_n | locked;


    //
    // Data
    //
    wire            port_61_oe = port_61 & ~ior_n;

    assign  sd_out = port_61_oe ? {8'hFF, 1'b0, channel_check, timer_2_out, refresh_toggle, control_b} :
                     rom_oe     ? rom_d : md_in;
    assign  sd_oe  = port_61_oe | rom_oe | (~ram_cs_n & ~memr_n);

endmodule

`default_nettype wire
