//
// ddr2_ram
// SYSTEM RAM IN THE DDR2 OF THE NEXYS A7
//
// Takes the place of the SIMMs in J9 and J10. The DDR2 is fast, but slow to start: a
// single word would take several wait states. So there is a cache of 4 KB, and a word
// that is in it comes with the one wait state of the real board. For others, ready
// holds the bus.
//
//   Cache   256 lines of 16 bytes, each with one place to be in. 16 bytes is one
//           burst of the DDR2.
//   Reads   a miss fetches the line.
//   Writes  go to the DDR2 as the bus cycle ends, and to the cache if the line is
//           there. The next cycle waits only if it needs the DDR2 too.
//
// DMA uses the same bus, so the cache is always right. It starts empty when the FPGA
// is loaded. Nothing else clears it, and nothing has to.
//
// Bus side: synchronous to clock. a, cs_n and the byte enables must hold while rd_n or
// wr_n is low. Write data counts at the end of wr_n, as DMA brings it late.
//
// DDR2 side: the user interface of the Xilinx MIG, at a 4:1 clock ratio with 16 data
// pins, in its own clock. One request crosses at a time: it holds still while a toggle
// goes over and another one comes back.
//

`default_nettype none

module ddr2_ram (
    // System bus
    input   wire            clock,
    input   wire            cs_n,
    input   wire    [22:0]  a,                  // bytes. a[0] is not used
    input   wire    [1:0]   be_n,
    input   wire            rd_n,
    input   wire            wr_n,
    input   wire    [15:0]  d_in,
    output  logic   [15:0]  d_out,
    output  wire            ready,

    // MIG user interface
    input   wire            ui_clk,
    input   wire            ui_reset,
    output  logic   [26:0]  app_addr,           // 16-bit words
    output  logic   [2:0]   app_cmd,
    output  logic           app_en,
    input   wire            app_rdy,
    output  logic   [127:0] app_wdf_data,
    output  logic   [15:0]  app_wdf_mask,       // 1 = keep the byte
    output  logic           app_wdf_wren,
    output  wire            app_wdf_end,
    input   wire            app_wdf_rdy,
    input   wire    [127:0] app_rd_data,
    input   wire            app_rd_data_valid
);

    localparam  TAG_BITS = 23 - 12;

    //
    // Bus side
    //
    wire            rd = ~cs_n & ~rd_n;
    wire            wr = ~cs_n & ~wr_n;

    // As it was one clock ago, for the end of a write
    logic           prev_wr = 1'b0;
    logic   [22:0]  prev_a;
    logic   [1:0]   prev_be;
    logic   [15:0]  prev_d;
    logic           prev_hit;

    // Request to the other clock
    logic           host_toggle = 1'b0;
    logic           host_write;
    logic   [22:1]  host_a;
    logic   [1:0]   host_be;
    logic   [15:0]  host_d;
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]   ack_sync = 2'b00;
    logic           ui_toggle = 1'b0;
    logic   [127:0] ui_line;

    wire            busy = (host_toggle != ack_sync[1]);
    logic           fetching = 1'b0;            // the request is a read, for the cache


    //
    // Cache. It reads the line of the address all the time.
    //
    (* ram_style = "block" *)       logic   [127:0]         lines [0:255];
    (* ram_style = "distributed" *) logic   [TAG_BITS:0]    tags  [0:255];     // bit 11: valid
    logic   [127:0]         line;
    logic   [TAG_BITS:0]    tag;
    logic                   seen = 1'b0;        // line and tag are of this address

    initial
        for (int i = 0; i < 256; i++)
            tags[i] = '0;

    wire            write_end = prev_wr & ~wr;
    wire            fill      = fetching & ~busy;
    wire            hit       = tag == {1'b1, a[22:12]};

    wire    [7:0]   write_index = fill ? host_a[11:4] : prev_a[11:4];
    wire    [127:0] write_line  = fill ? ui_line : {8{prev_d}};
    logic   [15:0]  write_bytes;

    always_comb begin
        write_bytes = 16'h0000;
        if (fill)
            write_bytes = 16'hFFFF;
        else if (write_end & prev_hit)
            write_bytes[{prev_a[3:1], 1'b0} +: 2] = prev_be;
    end

    always_ff @(posedge clock) begin
        for (int i = 0; i < 16; i++)
            if (write_bytes[i])
                lines[write_index][8*i +: 8] <= write_line[8*i +: 8];
        line <= lines[a[11:4]];
    end

    always_ff @(posedge clock) begin
        if (fill)
            tags[host_a[11:4]] <= {1'b1, host_a[22:12]};
        tag <= tags[a[11:4]];
    end

    assign  d_out = line[{a[3:1], 4'b0000} +: 16];

    // A write may end once the DDR2 can take it
    assign  ready = ~(rd | wr) | (rd & seen & hit) | (wr & seen & ~busy & ~fetching);

    always_ff @(posedge clock) begin
        ack_sync <= {ack_sync[0], ui_toggle};

        prev_wr  <= wr;
        prev_a   <= a;
        prev_be  <= ~be_n;
        prev_d   <= d_in;
        prev_hit <= seen & hit;

        // Not in the clock after the cache changed, as line and tag are older
        seen <= (rd | wr) & ~fill & ~write_end;

        if (fill)
            fetching <= 1'b0;

        if (write_end) begin
            host_toggle <= ~host_toggle;
            host_write  <= 1'b1;
            host_a      <= prev_a[22:1];
            host_be     <= prev_be;
            host_d      <= prev_d;
        end
        else if (rd & seen & ~hit & ~busy & ~fetching) begin
            host_toggle <= ~host_toggle;
            host_write  <= 1'b0;
            host_a      <= a[22:1];
            fetching    <= 1'b1;
        end
    end


    //
    // DDR2 side
    //
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]   req_sync = 2'b00;

    // The data goes first: the MIG allows it at most two clocks after the command
    typedef enum logic [1:0] {READY, SEND_DATA, SEND_COMMAND, READ} state_t;
    state_t         state;

    always_ff @(posedge ui_clk) begin
        req_sync <= {req_sync[0], host_toggle};

        case (state)
            READY:
                if (req_sync[1] != ui_toggle) begin
                    app_addr     <= {5'd0, host_a[22:4], 3'b000};
                    app_cmd      <= host_write ? 3'b000 : 3'b001;
                    app_wdf_data <= {8{host_d}};
                    app_wdf_mask <= 16'hFFFF;
                    app_wdf_mask[{host_a[3:1], 1'b0} +: 2] <= ~host_be;
                    app_wdf_wren <= host_write;
                    app_en       <= ~host_write;
                    state        <= host_write ? SEND_DATA : SEND_COMMAND;
                end
            SEND_DATA:
                if (app_wdf_rdy) begin
                    app_wdf_wren <= 1'b0;
                    app_en       <= 1'b1;
                    state        <= SEND_COMMAND;
                end
            SEND_COMMAND:
                if (app_rdy) begin
                    app_en <= 1'b0;
                    if (app_cmd[0])
                        state <= READ;
                    else begin
                        ui_toggle <= ~ui_toggle;
                        state     <= READY;
                    end
                end
            default:
                if (app_rd_data_valid) begin
                    ui_line   <= app_rd_data;
                    ui_toggle <= ~ui_toggle;
                    state     <= READY;
                end
        endcase

        if (ui_reset) begin
            state        <= READY;
            app_en       <= 1'b0;
            app_wdf_wren <= 1'b0;
        end
    end

    assign  app_wdf_end = app_wdf_wren;

endmodule

`default_nettype wire
