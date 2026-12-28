//
// IMSG171
// INMOS IMSG171-LIKE COLOUR PALETTE AND DAC
//
// Turns the 8-bit pixels of the VGA into colours, through a table of 256 colours of
// 18 bits. The real part ends in three 6-bit DACs. Here r, g and b are the numbers
// that would go into them.
//
//   rs    port     register
//   00    3C8h     address, for writing colours
//   01    3C9h     colour: red, green, blue, 6 bits each
//   10    3C6h     pixel mask
//   11    3C7h     address, for reading colours
//
// The address steps to the next colour after every third access to the colour
// register. An address for reading loads its colour right away and steps then, so it
// reads back one higher, as on the real part.
//
// The processor side runs on clock. Writes, and the step after a read, happen as the
// command ends. The pixel side runs on pclk. Pixels take 3 periods of it, and
// blank_n is delayed as much. The table has a port for each side, so a write never
// disturbs the picture. On the real part it can make snow.
//

`default_nettype none

module imsg171 (
    // Processor
    input   wire            clock,
    input   wire            wr_n,
    input   wire            rd_n,
    input   wire    [1:0]   rs,
    input   wire    [7:0]   d_in,
    output  logic   [7:0]   d_out,
    output  wire            d_oe,           // d_out is driving the bus

    // Pixels
    input   wire            pclk,
    input   wire    [7:0]   p,
    input   wire            blank_n,
    output  logic   [5:0]   r,
    output  logic   [5:0]   g,
    output  logic   [5:0]   b
);

    localparam  RS_WRITE = 2'b00, RS_COLOUR = 2'b01, RS_MASK = 2'b10, RS_READ = 2'b11;

    logic   [17:0]  palette [0:255];

    initial
        for (int i = 0; i < 256; i++) palette[i] = 18'h00000;


    //
    // Processor side
    //
    logic           prev_wr_n = 1'b1;
    logic           prev_rd_n = 1'b1;
    logic   [1:0]   prev_rs = 2'b00;
    logic   [7:0]   prev_d = 8'h00;

    always_ff @(posedge clock) begin
        prev_wr_n <= wr_n;
        prev_rd_n <= rd_n;
        prev_rs   <= rs;
        prev_d    <= d_in;
    end

    wire            write = wr_n & ~prev_wr_n;
    wire            read  = rd_n & ~prev_rd_n;

    logic   [7:0]   address = 8'h00;
    logic   [7:0]   mask = 8'hFF;
    logic   [1:0]   part = 2'd0;            // 0 red, 1 green, 2 blue
    logic   [17:0]  colour = 18'h00000;     // the one on its way in or out
    logic   [17:0]  palette_q = 18'h00000;
    logic           store = 1'b0;
    logic   [1:0]   load = 2'b00;           // one clock for the table, one to take it

    always_ff @(posedge clock) begin
        store <= 1'b0;
        load  <= {load[0], 1'b0};

        if (write)
            case (prev_rs)
                RS_WRITE: begin
                    address <= prev_d;
                    part    <= 2'd0;
                end
                RS_READ: begin
                    address <= prev_d;
                    part    <= 2'd0;
                    load    <= 2'b01;
                end
                RS_MASK:
                    mask    <= prev_d;
                default: begin
                    colour  <= {colour[11:0], prev_d[5:0]};
                    part    <= (part == 2'd2) ? 2'd0 : part + 2'd1;
                    store   <= (part == 2'd2);
                end
            endcase
        else if (read & (prev_rs == RS_COLOUR)) begin
            colour <= {colour[11:0], 6'h00};
            part   <= (part == 2'd2) ? 2'd0 : part + 2'd1;
            if (part == 2'd2)
                load <= 2'b01;
        end

        if (load[1])
            colour <= palette_q;
        if (store | load[1])
            address <= address + 8'd1;
    end

    always_ff @(posedge clock) begin
        if (store) palette[address] <= colour;
        palette_q <= palette[address];
    end

    always_comb
        case (rs)
            RS_COLOUR:  d_out = {2'b00, colour[17:12]};
            RS_MASK:    d_out = mask;
            default:    d_out = address;
        endcase

    assign  d_oe = ~rd_n;


    //
    // Pixel side
    //
    (* ASYNC_REG = "TRUE" *)
    logic   [7:0]   mask_meta = 8'hFF;
    (* ASYNC_REG = "TRUE" *)
    logic   [7:0]   mask_sync = 8'hFF;
    logic   [7:0]   pixel = 8'h00;
    logic   [17:0]  pixel_colour = 18'h00000;
    logic   [1:0]   blank_n_pipe = 2'b00;

    always_ff @(posedge pclk) begin
        mask_meta    <= mask;
        mask_sync    <= mask_meta;

        pixel        <= p & mask_sync;
        pixel_colour <= palette[pixel];
        blank_n_pipe <= {blank_n_pipe[0], blank_n};
        {r, g, b}    <= blank_n_pipe[1] ? pixel_colour : 18'h00000;
    end

endmodule

`default_nettype wire
