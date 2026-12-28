//
// vl82c100
// VLSI PC/AT-COMPATIBLE PERIPHERAL CONTROLLER
//
// Built from the parts that it replaces:
//   two 8237A     DMA controllers           KF8237
//   two 8259A     interrupt controllers     KF8259
//   8254          timer                     KF8253
//   74LS612       DMA page registers        ls612
//
// Address decode, from table 1 of the data sheet. Registers repeat in each range.
//   000-01F  DMA 1, channels 0-3, bytes       061      bit 0: gate of timer 2
//   020-03F  interrupts 0-7                   080-09F  DMA page registers
//   040-05F  timer                            0A0-0BF  interrupts 8-15
//                                             0C0-0DF  DMA 2, channels 5-7, words
//
// Port 61h is in the VL82C102A. This chip has a copy of its bit 0, write only.
//
// All of it has 8 bits, on SD7-SD0, but DMA 2 moves words between a 16-bit device
// and memory. The one wait state of every DMA transfer is in the KF8237.
//
// Differences from the real chip
//   - KF8253 is an 8253. The read-back command of the 8254 does nothing.
//   - No refresh cycles: timer 1 only gives refresh_req.
//

`default_nettype none

module vl82c100 (
    input   wire            clock,              // 20 MHz
    input   wire            reset,

    // Interrupts. 0 and 2 are used here.
    input   wire    [15:0]  irq,
    input   wire            inta_n,
    output  wire            intr,

    // DMA arbitration and channels. Channel 4 joins the two controllers.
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
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe
);

    //
    // Decode
    //
    wire            io      = ~aen & (sa_in[9:8] == 2'b00);

    wire            dma1_cs_n = ~(io & (sa_in[7:5] == 3'b000));
    wire            pic1_cs_n = ~(io & (sa_in[7:5] == 3'b001));
    wire            pit_cs_n  = ~(io & (sa_in[7:5] == 3'b010));
    wire            page_cs_n = ~(io & (sa_in[7:5] == 3'b100));
    wire            pic2_cs_n = ~(io & (sa_in[7:5] == 3'b101));
    wire            dma2_cs_n = ~(io & (sa_in[7:5] == 3'b110));


    //
    // DMA clock: CLK / 4, 5 MHz. The enables mark its edges.
    //
    logic   [1:0]   dma_div = 2'd0;

    always_ff @(posedge clock)
        dma_div <= dma_div + 2'd1;

    wire            dma_posedge = (dma_div == 2'd0);
    wire            dma_negedge = (dma_div == 2'd2);


    //
    // DMA 1: bytes. It asks for the bus through channel 4 of DMA 2.
    //
    wire    [7:0]   dma1_d;
    wire    [15:0]  dma1_a;
    wire            dma1_hrq;
    wire            dma1_eop_n;
    wire            dma1_aen;
    wire            dma1_ior_n;
    wire            dma1_ior_release;
    wire            dma1_iow_n;
    wire            dma1_iow_release;
    wire            dma1_memr_n;
    wire            dma1_memw_n;

    KF8237 u_dma1 (
        .clock                  (clock),
        .cpu_ce_posedge         (dma_posedge),
        .cpu_ce_negedge         (dma_negedge),
        .reset                  (reset),
        .chip_select_n          (dma1_cs_n),
        .ready                  (io_ch_rdy),
        .hold_acknowledge       (~dack_n[4]),
        .dma_request            (drq[3:0]),
        .data_bus_in            (sd_in),
        .data_bus_out           (dma1_d),
        .io_read_n_in           (ior_n),
        .io_read_n_out          (dma1_ior_n),
        .io_read_n_io           (dma1_ior_release),
        .io_write_n_in          (iow_n),
        .io_write_n_out         (dma1_iow_n),
        .io_write_n_io          (dma1_iow_release),
        .end_of_process_n_in    (1'b1),
        .end_of_process_n_out   (dma1_eop_n),
        .address_in             (sa_in[3:0]),
        .address_out            (dma1_a),
        .output_highst_address  (),
        .hold_request           (dma1_hrq),
        .dma_acknowledge        (dack_n[3:0]),
        .address_enable         (dma1_aen),
        .address_strobe         (),
        .memory_read_n          (dma1_memr_n),
        .memory_write_n         (dma1_memw_n)
    );


    //
    // DMA 2: words. Its registers are at even addresses.
    //
    wire    [7:0]   dma2_d;
    wire    [15:0]  dma2_a;
    wire            dma2_eop_n;
    wire            dma2_aen;
    wire            dma2_ior_n;
    wire            dma2_ior_release;
    wire            dma2_iow_n;
    wire            dma2_iow_release;
    wire            dma2_memr_n;
    wire            dma2_memw_n;

    KF8237 u_dma2 (
        .clock                  (clock),
        .cpu_ce_posedge         (dma_posedge),
        .cpu_ce_negedge         (dma_negedge),
        .reset                  (reset),
        .chip_select_n          (dma2_cs_n),
        .ready                  (io_ch_rdy),
        .hold_acknowledge       (hlda),
        .dma_request            ({drq[7:5], dma1_hrq}),
        .data_bus_in            (sd_in),
        .data_bus_out           (dma2_d),
        .io_read_n_in           (ior_n),
        .io_read_n_out          (dma2_ior_n),
        .io_read_n_io           (dma2_ior_release),
        .io_write_n_in          (iow_n),
        .io_write_n_out         (dma2_iow_n),
        .io_write_n_io          (dma2_iow_release),
        .end_of_process_n_in    (1'b1),
        .end_of_process_n_out   (dma2_eop_n),
        .address_in             (sa_in[4:1]),
        .address_out            (dma2_a),
        .output_highst_address  (),
        .hold_request           (hold),
        .dma_acknowledge        (dack_n[7:4]),
        .address_enable         (dma2_aen),
        .address_strobe         (),
        .memory_read_n          (dma2_memr_n),
        .memory_write_n         (dma2_memw_n)
    );

    assign  aen = dma1_aen | dma2_aen;
    assign  tc  = (dma1_aen & ~dma1_eop_n) | (dma2_aen & ~dma2_eop_n);

    assign  ior_n_out  = dma1_aen ? dma1_ior_n | dma1_ior_release : dma2_ior_n | dma2_ior_release;
    assign  iow_n_out  = dma1_aen ? dma1_iow_n | dma1_iow_release : dma2_iow_n | dma2_iow_release;
    assign  memr_n_out = dma1_aen ? dma1_memr_n : dma2_memr_n;
    assign  memw_n_out = dma1_aen ? dma1_memw_n : dma2_memw_n;


    //
    // DMA page registers
    //
    // The PC/AT wires them so that the channels are at these addresses. The other
    // registers are free for software, and 80h is where a PC/AT shows POST codes.
    //
    logic   [3:0]   page_ma;
    wire    [11:0]  page_d;
    wire            page_oe;
    wire    [11:0]  page_mo;

    always_comb
        case (dack_n)
            8'b1110_1110:   page_ma = 4'h7;     // Channel 0. DACK4 is on as well
            8'b1110_1101:   page_ma = 4'h3;     // 1
            8'b1110_1011:   page_ma = 4'h1;     // 2
            8'b1110_0111:   page_ma = 4'h2;     // 3
            8'b1101_1111:   page_ma = 4'hB;     // 5
            8'b1011_1111:   page_ma = 4'h9;     // 6
            8'b0111_1111:   page_ma = 4'hA;     // 7
            default:        page_ma = 4'hF;     // Refresh
        endcase

    ls612 u_page (
        .clock          (clock),
        .cs_n           (page_cs_n),
        .strobe_n       (iow_n),
        .rw             (iow_n),
        .rs             (sa_in[3:0]),
        .d_in           ({4'h0, sd_in}),
        .d_out          (page_d),
        .d_oe           (page_oe),
        .me_n           (~aen),
        .ma             (page_ma),
        .mo             (page_mo),
        .mo_oe          ()
    );

    // DMA 2 counts words, so its address moves up by one bit
    assign  sa_out     = dma1_aen ? {page_mo[7:0], dma1_a} : {page_mo[7:1], dma2_a, 1'b0};
    assign  sbhe_n_out = dma1_aen & ~dma1_a[0];


    //
    // Interrupt controllers
    //
    wire    [7:0]   pic1_d;
    wire            pic1_release;
    wire    [7:0]   pic2_d;
    wire            pic2_release;
    wire    [2:0]   cascade;
    wire            pic2_int;
    wire            timer_0_out;

    KF8259 u_pic1 (
        .clock                  (clock),
        .reset                  (reset),
        .chip_select_n          (pic1_cs_n),
        .read_enable_n          (ior_n),
        .write_enable_n         (iow_n),
        .address                (sa_in[0]),
        .data_bus_in            (sd_in),
        .data_bus_out           (pic1_d),
        .data_bus_io            (pic1_release),
        .cascade_in             (3'b000),
        .cascade_out            (cascade),
        .cascade_io             (),
        .slave_program_n        (1'b1),
        .buffer_enable          (),
        .slave_program_or_enable_buffer (),
        .interrupt_acknowledge_n    (inta_n),
        .interrupt_to_cpu       (intr),
        .interrupt_request      ({irq[7:3], pic2_int, irq[1], timer_0_out})
    );

    KF8259 u_pic2 (
        .clock                  (clock),
        .reset                  (reset),
        .chip_select_n          (pic2_cs_n),
        .read_enable_n          (ior_n),
        .write_enable_n         (iow_n),
        .address                (sa_in[0]),
        .data_bus_in            (sd_in),
        .data_bus_out           (pic2_d),
        .data_bus_io            (pic2_release),
        .cascade_in             (cascade),
        .cascade_out            (),
        .cascade_io             (),
        .slave_program_n        (1'b0),
        .buffer_enable          (),
        .slave_program_or_enable_buffer (),
        .interrupt_acknowledge_n    (inta_n),
        .interrupt_to_cpu       (pic2_int),
        .interrupt_request      (irq[15:8])
    );


    //
    // Timer. 0 is the tick, 1 asks for refresh, 2 is the speaker.
    //
    wire    [7:0]   pit_d;
    logic           timer_2_gate;
    logic           prev_iow_n = 1'b1;
    logic           prev_d0;

    // Port 61h takes the data as IOW# goes high
    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_d0    <= sd_in[0];
        if (reset)
            timer_2_gate <= 1'b0;
        else if (iow_n & ~prev_iow_n & io & (sa_in[7:0] == 8'h61))
            timer_2_gate <= prev_d0;
    end

    KF8253 u_pit (
        .clock                  (clock),
        .reset                  (reset),
        .chip_select_n          (pit_cs_n),
        .read_enable_n          (ior_n),
        .write_enable_n         (iow_n),
        .address                (sa_in[1:0]),
        .data_bus_in            (sd_in),
        .data_bus_out           (pit_d),
        .counter_0_clock        (timer_clk),
        .counter_0_gate         (1'b1),
        .counter_0_out          (timer_0_out),
        .counter_1_clock        (timer_clk),
        .counter_1_gate         (1'b1),
        .counter_1_out          (refresh_req),
        .counter_2_clock        (timer_clk),
        .counter_2_gate         (timer_2_gate),
        .counter_2_out          (timer_2_out)
    );


    //
    // Data. The 8259As also drive it in an interrupt acknowledge.
    //
    wire            read = ~ior_n;

    assign  sd_out = ~pic1_release          ? pic1_d :
                     ~pic2_release          ? pic2_d :
                     ~dma1_cs_n             ? dma1_d :
                     ~dma2_cs_n             ? dma2_d :
                     ~pit_cs_n              ? pit_d  : page_d[7:0];

    assign  sd_oe  = ~pic1_release | ~pic2_release |
                     (read & (~dma1_cs_n | ~dma2_cs_n | ~pit_cs_n | (~page_cs_n & page_oe)));

endmodule

`default_nettype wire
