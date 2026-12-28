//
// IBM_VGA_CRTC
// THE CRT CONTROLLER OF THE VGA GATE ARRAY
//
// Part of ibm_vga.sv, in the dot clock domain. Counts dots, characters and lines,
// makes the sync, blank and display enable signals from them, and says which address
// of the video memory and which row of the character comes next.
//
// Everything runs on dot_clock with dot_ce, which is on for every dot. A dot can take
// two clocks. char_ce is on in the last clock of a character, which has 8 or 9 dots.
// All outputs belong to the character that is being fetched, and change with char_ce.
//
// cr holds the registers 00h to 18h. They must be steady, or change only now and then:
// a wrong value for some clocks can cost a frame, and the counters get over it.
//

`default_nettype none

module ibm_vga_crtc (
    input   wire            dot_clock,

    // Registers
    input   wire    [24:0][7:0] cr,
    input   wire            eight_dots,         // characters have 8 dots, not 9
    input   wire            half_rate,          // a dot takes two clocks

    // Dots
    output  wire            dot_ce,
    output  logic   [3:0]   dot,                // 0 to 7 or 8
    output  wire            char_ce,

    // For the character that is being fetched
    output  logic   [15:0]  ma,                 // address in all four maps
    output  wire    [4:0]   row,                // of the character
    output  wire            display,
    output  wire            blank,
    output  wire            cursor,
    output  logic           below_split,        // under the line of the split screen

    output  logic           hsync,              // both active high
    output  logic           vsync,
    output  wire            blink               // characters are off
);

    //
    // Register fields, IBM's names in the comments
    //
    wire    [7:0]   h_total         = cr[8'h00];                            // in characters, minus 5
    wire    [7:0]   h_display_end   = cr[8'h01];                            // minus 1
    wire    [7:0]   h_blank_start   = cr[8'h02];
    wire    [5:0]   h_blank_end     = {cr[8'h05][7], cr[8'h03][4:0]};       // the low bits only
    wire    [1:0]   display_skew    = cr[8'h03][6:5];
    wire    [7:0]   h_retrace_start = cr[8'h04];
    wire    [4:0]   h_retrace_end   = cr[8'h05][4:0];                       // the low bits only
    wire    [1:0]   h_retrace_skew  = cr[8'h05][6:5];
    wire    [9:0]   v_total         = {cr[8'h07][5], cr[8'h07][0], cr[8'h06]};      // in lines, minus 2
    wire    [4:0]   preset_row      = cr[8'h08][4:0];
    wire    [1:0]   byte_pan        = cr[8'h08][6:5];
    wire            double_scan     = cr[8'h09][7];
    wire    [4:0]   last_row        = cr[8'h09][4:0];                       // maximum scan line
    wire            cursor_off      = cr[8'h0A][5];
    wire    [4:0]   cursor_start    = cr[8'h0A][4:0];
    wire    [4:0]   cursor_end      = cr[8'h0B][4:0];
    wire    [1:0]   cursor_skew     = cr[8'h0B][6:5];
    wire    [15:0]  start_address   = {cr[8'h0C], cr[8'h0D]};
    wire    [15:0]  cursor_address  = {cr[8'h0E], cr[8'h0F]};
    wire    [9:0]   v_retrace_start = {cr[8'h07][7], cr[8'h07][2], cr[8'h10]};
    wire    [3:0]   v_retrace_end   = cr[8'h11][3:0];                       // the low bits only
    wire    [9:0]   v_display_end   = {cr[8'h07][6], cr[8'h07][1], cr[8'h12]};      // minus 1
    wire    [7:0]   offset          = cr[8'h13];                            // half the length of a row
    wire            count_by_4      = cr[8'h14][5];
    wire            doubleword      = cr[8'h14][6];
    wire    [9:0]   v_blank_start   = {cr[8'h09][5], cr[8'h07][3], cr[8'h15]};
    wire    [7:0]   v_blank_end     = cr[8'h16];                            // the low bits only
    wire            row0_to_ma13_n  = cr[8'h17][0];                         // CMS 0
    wire            row1_to_ma14_n  = cr[8'h17][1];                         // select row scan counter
    wire            count_by_2      = cr[8'h17][3];
    wire            wrap_ma15       = cr[8'h17][5];                         // address wrap
    wire            byte_mode       = cr[8'h17][6];
    wire            retrace_on      = cr[8'h17][7];                         // hardware reset
    wire    [9:0]   line_compare    = {cr[8'h09][6], cr[8'h07][4], cr[8'h18]};


    //
    // Dots
    //
    logic           half = 1'b0;

    assign  dot_ce  = ~half_rate | half;
    assign  char_ce = dot_ce & (dot >= (eight_dots ? 4'd7 : 4'd8));

    initial dot = 4'd0;

    always_ff @(posedge dot_clock) begin
        half <= ~half;
        if (char_ce)
            dot <= 4'd0;
        else if (dot_ce)
            dot <= dot + 4'd1;
    end


    //
    // Characters along a line
    //
    logic   [8:0]   h_count = 9'd0;
    logic           h_blank = 1'b0;
    logic           h_retrace = 1'b0;

    wire            line_end = (h_count == {1'b0, h_total} + 9'd4);
    wire    [8:0]   next_h   = line_end ? 9'd0 : h_count + 9'd1;

    always_ff @(posedge dot_clock)
        if (char_ce) begin
            h_count <= next_h;

            if (next_h == {1'b0, h_blank_start})
                h_blank <= 1'b1;
            else if (next_h[5:0] == h_blank_end)
                h_blank <= 1'b0;

            if (next_h == {1'b0, h_retrace_start})
                h_retrace <= 1'b1;
            else if (next_h[4:0] == h_retrace_end)
                h_retrace <= 1'b0;
        end


    //
    // Lines
    //
    logic   [9:0]   v_count = 10'd0;
    logic           v_blank = 1'b0;
    logic           v_retrace = 1'b0;
    logic   [4:0]   frames = 5'd0;

    wire            frame_end = (v_count == v_total + 10'd1);
    wire    [9:0]   next_v    = frame_end ? 10'd0 : v_count + 10'd1;

    always_ff @(posedge dot_clock)
        if (char_ce & line_end) begin
            v_count <= next_v;

            if (next_v == v_blank_start)
                v_blank <= 1'b1;
            else if (next_v[7:0] == v_blank_end)
                v_blank <= 1'b0;

            if (next_v == v_retrace_start) begin
                v_retrace <= 1'b1;
                frames    <= frames + 5'd1;
            end
            else if (next_v[3:0] == v_retrace_end)
                v_retrace <= 1'b0;
        end


    //
    // Rows of characters. row_address is where the row on the screen starts.
    //
    // The start address is taken once for a frame, as vertical retrace starts.
    //
    logic   [15:0]  frame_address = 16'h0000;
    logic   [15:0]  row_address = 16'h0000;
    logic   [4:0]   row_count = 5'd0;
    logic           second_scan = 1'b0;
    logic   [15:0]  next_row_address;

    initial below_split = 1'b0;

    always_comb
        if (frame_end)
            next_row_address = frame_address;
        else if (v_count == line_compare)
            next_row_address = 16'h0000;
        else if ((row_count == last_row) & (second_scan | ~double_scan))
            next_row_address = row_address + {7'd0, offset, 1'b0};
        else
            next_row_address = row_address;

    always_ff @(posedge dot_clock)
        if (char_ce & line_end) begin
            row_address <= next_row_address;

            if (next_v == v_retrace_start)
                frame_address <= start_address;

            if (frame_end) begin
                row_count   <= preset_row;
                second_scan <= 1'b0;
                below_split <= 1'b0;
            end
            else if (v_count == line_compare) begin
                row_count   <= 5'd0;
                second_scan <= 1'b0;
                below_split <= 1'b1;
            end
            else if (double_scan & ~second_scan)
                second_scan <= 1'b1;
            else begin
                second_scan <= 1'b0;
                row_count   <= (row_count == last_row) ? 5'd0 : row_count + 5'd1;
            end
        end

    assign  row = row_count;


    //
    // Memory address. It steps once for a character, or once for two or four.
    //
    logic   [15:0]  address = 16'h0000;

    wire            step = count_by_4 ? (h_count[1:0] == 2'b11) :
                           count_by_2 ? h_count[0]              : 1'b1;

    always_ff @(posedge dot_clock)
        if (char_ce) begin
            if (line_end)
                address <= next_row_address + {14'd0, byte_pan};
            else if (step)
                address <= address + 16'd1;
        end

    // Word mode is for odd/even memory, doubleword mode for chained maps. The low bits
    // that they free up take high ones.
    always_comb begin
        if (doubleword)
            ma = {address[13:0], address[13:12]};
        else if (~byte_mode)
            ma = {address[14:0], wrap_ma15 ? address[15] : address[13]};
        else
            ma = address;

        if (~row0_to_ma13_n) ma[13] = row_count[0];
        if (~row1_to_ma14_n) ma[14] = row_count[1];
    end


    //
    // Outputs. The skews delay by 0 to 3 characters.
    //
    wire            raw_display = (h_count <= {1'b0, h_display_end}) & (v_count <= v_display_end);
    wire            raw_cursor  = (address == cursor_address) & ~cursor_off & ~frames[3]
                                & (row_count >= cursor_start) & (row_count <= cursor_end);
    logic   [2:0]   display_pipe = 3'b000;
    logic   [2:0]   cursor_pipe = 3'b000;
    logic   [2:0]   h_retrace_pipe = 3'b000;

    wire    [3:0]   display_taps   = {display_pipe, raw_display};
    wire    [3:0]   cursor_taps    = {cursor_pipe, raw_cursor};
    wire    [3:0]   h_retrace_taps = {h_retrace_pipe, h_retrace};

    always_ff @(posedge dot_clock)
        if (char_ce) begin
            display_pipe   <= display_taps[2:0];
            cursor_pipe    <= cursor_taps[2:0];
            h_retrace_pipe <= h_retrace_taps[2:0];
        end

    assign  display = display_taps[display_skew];
    assign  cursor  = cursor_taps[cursor_skew];
    assign  blank   = h_blank | v_blank;
    assign  blink   = frames[4];

    initial hsync = 1'b0;
    initial vsync = 1'b0;

    always_ff @(posedge dot_clock) begin
        hsync <= h_retrace_taps[h_retrace_skew] & retrace_on;
        vsync <= v_retrace & retrace_on;
    end

endmodule

`default_nettype wire
