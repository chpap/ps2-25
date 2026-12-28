//
// IBM_VGA_PIXELS
// THE SEQUENCER AND ATTRIBUTE CONTROLLER OF THE VGA GATE ARRAY, DISPLAY SIDE
//
// Part of ibm_vga.sv, in the dot clock domain. Reads the video memory at the address
// from ibm_vga_crtc.sv and turns it into the 8-bit pixels for the palette chip.
//
// Every character takes two reads: one of all four maps, and in text modes one of the
// character generator in map 2. The dots of a character come out during the next one:
//
//   dots of character N      read its memory
//   dots of character N+1    pick its pixels, one for a dot
//   8 dots later             out, or earlier by the pel panning
//
// Text              map 0 has the characters, map 1 the attributes
// Planar            a bit of each map for a pixel, 16 colours
// CGA, 4 colours    two bits of a map for a pixel, maps in turn
// 256 colours       a byte for a pixel, maps in turn, two dots for a pixel
//

`default_nettype none

module ibm_vga_pixels (
    input   wire            dot_clock,

    // Registers
    input   wire            graphics,           // graphics controller 06h
    input   wire            interleaved,        // graphics controller 05h
    input   wire            shift_256,          // graphics controller 05h
    input   wire            eight_dots,         // sequencer 01h
    input   wire            screen_off,         // sequencer 01h
    input   wire    [5:0]   character_map,      // sequencer 03h
    input   wire    [4:0]   underline_row,      // CRT controller 14h
    input   wire    [15:0][5:0] palette,        // attribute controller 00h to 0Fh
    input   wire    [7:0]   mode,               // attribute controller 10h
    input   wire    [7:0]   overscan,           // attribute controller 11h
    input   wire    [3:0]   plane_enable,       // attribute controller 12h
    input   wire    [3:0]   pel_panning,        // attribute controller 13h
    input   wire    [3:0]   color_select,       // attribute controller 14h
    input   wire            palette_on,         // palette address source

    // From the CRT controller
    input   wire            dot_ce,
    input   wire    [3:0]   dot,
    input   wire            char_ce,
    input   wire    [15:0]  ma,
    input   wire    [4:0]   row,
    input   wire            display,
    input   wire            blank,
    input   wire            cursor,
    input   wire            below_split,
    input   wire            blink,

    // Video memory, data one clock after the address
    output  wire    [15:0]  vram_a,
    input   wire    [3:0][7:0] vram_q,

    // Pixels
    output  logic   [7:0]   p,
    output  logic           blank_n
);

    wire            line_graphics  = mode[2];
    wire            blink_on       = mode[3];
    wire            pan_top_only   = mode[5];
    wire            pixels_256     = mode[6];
    wire            select_p5_p4   = mode[7];


    //
    // Memory
    //
    // Attribute bit 3 picks one of two character generators. Those are 8 KB each, and
    // numbers 4 to 7 lie between 0 to 3.
    //
    logic   [3:0][7:0]  maps = '0;
    logic   [7:0]       glyph = 8'h00;

    wire    [7:0]   character = maps[0];
    wire    [7:0]   attribute = maps[1];
    wire    [2:0]   generator = attribute[3] ? {character_map[5], character_map[3:2]}
                                             : {character_map[4], character_map[1:0]};

    assign  vram_a = (dot < 4'd3) ? ma : {generator[1:0], generator[2], character, row};

    always_ff @(posedge dot_clock) begin
        if (dot == 4'd1) maps  <= vram_q;
        if (dot == 4'd5) glyph <= vram_q[2];
    end


    //
    // The character whose dots are coming out
    //
    logic   [3:0][7:0]  out_maps = '0;
    logic   [7:0]       out_glyph = 8'h00;
    logic               out_ninth = 1'b0;
    logic               out_solid = 1'b0;
    logic   [3:0]       out_foreground = 4'h0;
    logic   [3:0]       out_background = 4'h0;
    logic               out_display = 1'b0;
    logic               out_blank = 1'b1;

    wire            hidden    = blink_on & attribute[7] & blink;
    wire            underline = ({attribute[6:4], attribute[2:0]} == 6'b000_001) & (row == underline_row);

    always_ff @(posedge dot_clock)
        if (char_ce) begin
            out_maps       <= maps;
            out_glyph      <= hidden ? 8'h00 : glyph;
            // The ninth dot repeats the eighth in the line drawing characters
            out_ninth      <= ~hidden & line_graphics & (character[7:5] == 3'b110) & glyph[0];
            out_solid      <= cursor | (underline & ~hidden);
            out_foreground <= attribute[3:0];
            out_background <= {attribute[7] & ~blink_on, attribute[6:4]};
            out_display    <= display;
            out_blank      <= blank;
        end


    //
    // One dot
    //
    logic   [7:0]   dot_pixel;
    wire    [2:0]   bit_n = ~dot[2:0];              // the left dot is bit 7
    wire            text_dot = out_solid | (dot[3] ? out_ninth : out_glyph[bit_n]);
    wire            cga_map  = dot[2];
    wire    [2:0]   cga_bit  = {~dot[1:0], 1'b0};

    always_comb
        if (~graphics)
            dot_pixel = {4'h0, text_dot ? out_foreground : out_background};
        else if (shift_256)
            dot_pixel = out_maps[dot[2:1]];
        else if (interleaved)
            dot_pixel = {4'h0, out_maps[{1'b1, cga_map}][cga_bit | 3'd1], out_maps[{1'b1, cga_map}][cga_bit],
                               out_maps[{1'b0, cga_map}][cga_bit | 3'd1], out_maps[{1'b0, cga_map}][cga_bit]};
        else
            dot_pixel = {4'h0, out_maps[3][bit_n], out_maps[2][bit_n],
                               out_maps[1][bit_n], out_maps[0][bit_n]};


    //
    // Pel panning
    //
    // Pixels wait 8 dots, or fewer to move the picture to the left. The border does not
    // move. With 9 dots, 8 means no panning and 0 to 7 mean 1 to 8 dots.
    //
    logic   [8:0][7:0]  pixel_pipe = '0;
    logic   [8:0]       display_pipe = 9'd0;
    logic   [8:0]       blank_pipe = 9'h1FF;
    logic   [3:0]       pan;

    always_comb
        if (below_split & pan_top_only)
            pan = 4'd0;
        else if (eight_dots)
            pan = {1'b0, pel_panning[2:0]};
        else
            pan = pel_panning[3] ? 4'd0 : pel_panning + 4'd1;

    always_ff @(posedge dot_clock)
        if (dot_ce) begin
            pixel_pipe   <= {pixel_pipe[7:0], dot_pixel};
            display_pipe <= {display_pipe[7:0], out_display};
            blank_pipe   <= {blank_pipe[7:0], out_blank};
        end


    //
    // Colours
    //
    wire    [7:0]   pixel   = pixel_pipe[4'd8 - pan];
    wire    [5:0]   color_l = palette[pixel[3:0] & plane_enable];
    wire    [5:0]   color_h = palette[pixel[7:4] & plane_enable];

    initial p = 8'h00;
    initial blank_n = 1'b0;

    always_ff @(posedge dot_clock) begin
        blank_n <= ~blank_pipe[8] & ~screen_off;
        if (~display_pipe[8] | ~palette_on)
            p <= overscan;
        else if (pixels_256)
            p <= {color_h[3:0], color_l[3:0]};
        else
            p <= {color_select[3:2], select_p5_p4 ? color_select[1:0] : color_l[5:4], color_l[3:0]};
    end

endmodule

`default_nettype wire
