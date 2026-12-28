//
// IBM_VGA
// IBM VGA GATE ARRAY, 15F6864
//
// The video controller of the board: ZM18 of schematic sheet 6. There is no data sheet
// of the chip. It follows the registers of the VGA as IBM describes them for
// programmers, and the pins of the schematic.
//
//   3C0h/3C1h  attribute controller     3C2h, 3CCh  miscellaneous output
//   3C2h       input status 0           3C3h        video subsystem enable
//   3C4h/3C5h  sequencer                3CAh        feature control, read
//   3CEh/3CFh  graphics controller      3C6h-3C9h   strobes for the palette chip
//   3D4h/3D5h  CRT controller           3DAh        input status 1, feature control
//   102h       in setup mode, bit 0 turns the VGA on
//
// 3Dxh are at 3Bxh in monochrome modes. The video memory is at A0000h-BFFFFh or in a
// part of it.
//
//   this file              processor side: registers, and the way to the memory
//   ibm_vga_crtc.sv        display side: counters, sync and addresses
//   ibm_vga_pixels.sv      display side: from memory to pixels
//
// Bus
//   8 bits. a, m_io, setup_n and meg_n must stay for one clock after a command, as
//   must d_in. The chip acts as a write command ends. A read of the memory has its data
//   3 clocks after the command starts.
//
// Clocks
//   The processor side runs on clock, the display side on dot_clock, 25.175 or
//   28.322 MHz, which clock_select asks for. The registers cross over through two
//   flip-flops for each bit.
//
// Differences from the real chip
//   - The display has a port of the memory of its own, so the processor never waits and
//     there is no READY pin.
//   - All the memory is in the modes with 256 KB. Bit 1 of sequencer 04h (extended
//     memory) reads back and does nothing, and so do the bits of sequencer 01h that
//     load the shift registers less often. Only modes for less memory use those.
//   - Bit 2 of CRT controller 17h (count two lines as one) does nothing, nor do the
//     refresh bits. Neither does the blink bit of the attribute controller in graphics
//     modes.
//   - Sequencer 00h blanks the picture, but does not stop the counters.
//

`default_nettype none

module ibm_vga (
    input   wire            clock,
    input   wire            reset,

    // Bus
    input   wire    [19:0]  a,
    input   wire            meg_n,              // address in the first megabyte
    input   wire            m_io,               // 1 memory, 0 I/O
    input   wire            rd_n,
    input   wire            wr_n,
    input   wire            setup_n,
    input   wire    [7:0]   d_in,
    output  logic   [7:0]   d_out,
    output  wire            selected_n,         // the address is one of the VGA's
    output  wire            interrupt_n,

    // Palette chip, which has d_in and a[1:0] too
    output  wire            dac_wr_n,
    output  wire            dac_rd_n,

    // Video memory: address and write data for all maps
    output  wire    [15:0]  vram_a,
    output  logic   [3:0][7:0] vram_d,
    output  wire    [3:0]   vram_we,
    input   wire    [3:0][7:0] vram_q,

    // Display
    output  wire    [1:0]   clock_select,       // 00 25.175 MHz, 01 28.322 MHz
    input   wire            dot_clock,
    output  wire    [15:0]  dot_vram_a,
    input   wire    [3:0][7:0] dot_vram_q,
    output  wire    [7:0]   p,
    output  wire            blank_n,
    output  logic           hsync,              // with the polarity of the mode
    output  logic           vsync,
    input   wire            video_detect        // monitor sense, asynchronous
);

    //
    // Registers
    //
    logic           setup_102;
    logic           enable_3c3;
    logic   [7:0]   misc;
    logic   [7:0]   feature;

    logic   [2:0]   seq_index;
    logic   [1:0]   seq_reset;                  // 00
    logic   [5:0]   seq_clocking;               // 01
    logic   [3:0]   seq_map_mask;               // 02
    logic   [5:0]   seq_character_map;          // 03
    logic   [3:1]   seq_memory;                 // 04

    logic   [3:0]   gc_index;
    logic   [3:0]   gc_set_reset;               // 00
    logic   [3:0]   gc_enable_set_reset;        // 01
    logic   [3:0]   gc_compare;                 // 02
    logic   [4:0]   gc_function;                // 03
    logic   [1:0]   gc_read_map;                // 04
    logic   [6:0]   gc_mode;                    // 05
    logic   [3:0]   gc_misc;                    // 06
    logic   [3:0]   gc_compare_enable;          // 07
    logic   [7:0]   gc_bit_mask;                // 08

    logic   [4:0]   crtc_index;
    logic   [24:0][7:0] crtc;

    logic           attr_data;                  // the next write to 3C0h is data
    logic   [4:0]   attr_index;
    logic           attr_palette_on;
    logic   [15:0][5:0] attr_palette;           // 00 to 0F
    logic   [7:0]   attr_mode;                  // 10
    logic   [7:0]   attr_overscan;              // 11
    logic   [5:0]   attr_plane_enable;          // 12
    logic   [3:0]   attr_panning;               // 13
    logic   [3:0]   attr_color_select;          // 14


    //
    // Decode
    //
    wire            on       = setup_102 & enable_3c3 & setup_n;
    wire    [11:0]  crtc_page = misc[0] ? 12'h03D : 12'h03B;

    logic           window;                     // the address is in the video memory
    always_comb
        case (gc_misc[3:2])
            2'b00:      window = (a[19:17] == 3'b101);          // A0000-BFFFF
            2'b01:      window = (a[19:16] == 4'hA);            // A0000-AFFFF
            2'b10:      window = (a[19:15] == 5'b1011_0);       // B0000-B7FFF
            default:    window = (a[19:15] == 5'b1011_1);       // B8000-BFFFF
        endcase

    wire            sel_memory = m_io & ~meg_n & on & misc[1] & window;
    wire            sel_102    = ~m_io & ~setup_n & (a[15:0] == 16'h0102);
    wire            sel_3c3    = ~m_io & setup_n & setup_102 & (a[15:0] == 16'h03C3);
    wire            sel_3cx    = ~m_io & on & (a[15:4] == 12'h03C) & (a[3:0] != 4'h3)
                               & (a[3:0] != 4'hB) & (a[3:0] != 4'hD);
    wire            sel_crtc   = ~m_io & on & (a[15:4] == crtc_page)
                               & ((a[3:1] == 3'b010) | (a[3:0] == 4'hA));
    wire            sel_dac    = sel_3cx & ((a[3:1] == 3'b011) | (a[3:1] == 3'b100));

    assign  selected_n = ~(sel_memory | sel_102 | sel_3c3 | sel_3cx | sel_crtc);

    // Reads of 3C7h are for this chip: it knows which way the palette goes
    assign  dac_wr_n = wr_n | ~sel_dac;
    assign  dac_rd_n = rd_n | ~sel_dac | (a[3:0] == 4'h7);


    //
    // Ends of commands
    //
    logic   [19:0]  prev_a = 20'h00000;
    logic   [7:0]   prev_d = 8'h00;
    logic           prev_rd_n = 1'b1;
    logic           prev_wr_n = 1'b1;
    logic           prev_memory = 1'b0;
    logic           prev_102 = 1'b0;
    logic           prev_3c3 = 1'b0;
    logic           prev_3cx = 1'b0;
    logic           prev_crtc = 1'b0;

    always_ff @(posedge clock) begin
        prev_a      <= a;
        prev_d      <= d_in;
        prev_rd_n   <= rd_n;
        prev_wr_n   <= wr_n;
        prev_memory <= sel_memory;
        prev_102    <= sel_102;
        prev_3c3    <= sel_3c3;
        prev_3cx    <= sel_3cx;
        prev_crtc   <= sel_crtc;
    end

    wire            write_end = wr_n & ~prev_wr_n;
    wire            read_end  = rd_n & ~prev_rd_n;


    //
    // Register writes
    //
    logic           dac_reading;                // 3C7h was the last address written

    always_ff @(posedge clock) begin
        if (write_end) begin
            if (prev_102) setup_102  <= prev_d[0];
            if (prev_3c3) enable_3c3 <= prev_d[0];

            if (prev_3cx)
                case (prev_a[3:0])
                    4'h0: begin
                        attr_data <= ~attr_data;
                        if (~attr_data) begin
                            attr_index      <= prev_d[4:0];
                            attr_palette_on <= prev_d[5];
                        end
                        else if (~attr_index[4])
                            attr_palette[attr_index[3:0]] <= prev_d[5:0];
                        else
                            case (attr_index[3:0])
                                4'h0:       attr_mode         <= prev_d & 8'hEF;
                                4'h1:       attr_overscan     <= prev_d;
                                4'h2:       attr_plane_enable <= prev_d[5:0];
                                4'h3:       attr_panning      <= prev_d[3:0];
                                4'h4:       attr_color_select <= prev_d[3:0];
                                default:    ;
                            endcase
                    end
                    4'h2:   misc        <= prev_d & 8'hEF;
                    4'h4:   seq_index   <= prev_d[2:0];
                    4'h5:
                        case (seq_index)
                            3'd0:       seq_reset         <= prev_d[1:0];
                            3'd1:       seq_clocking      <= prev_d[5:0];
                            3'd2:       seq_map_mask      <= prev_d[3:0];
                            3'd3:       seq_character_map <= prev_d[5:0];
                            3'd4:       seq_memory        <= prev_d[3:1];
                            default:    ;
                        endcase
                    4'h7:   dac_reading <= 1'b1;
                    4'h8:   dac_reading <= 1'b0;
                    4'hE:   gc_index    <= prev_d[3:0];
                    4'hF:
                        case (gc_index)
                            4'd0:       gc_set_reset        <= prev_d[3:0];
                            4'd1:       gc_enable_set_reset <= prev_d[3:0];
                            4'd2:       gc_compare          <= prev_d[3:0];
                            4'd3:       gc_function         <= prev_d[4:0];
                            4'd4:       gc_read_map         <= prev_d[1:0];
                            4'd5:       gc_mode             <= prev_d[6:0];
                            4'd6:       gc_misc             <= prev_d[3:0];
                            4'd7:       gc_compare_enable   <= prev_d[3:0];
                            4'd8:       gc_bit_mask         <= prev_d;
                            default:    ;
                        endcase
                    default:    ;
                endcase

            if (prev_crtc)
                case (prev_a[3:0])
                    4'h4:   crtc_index <= prev_d[4:0];
                    4'h5:
                        // Bit 7 of 11h protects 00h-07h, but for the line compare bit
                        if (crtc[8'h11][7] & (crtc_index <= 5'h07)) begin
                            if (crtc_index == 5'h07)
                                crtc[7][4] <= prev_d[4];
                        end
                        else if (crtc_index <= 5'h18)
                            crtc[crtc_index] <= prev_d;
                    default:
                            feature <= prev_d;
                endcase
        end

        if (read_end & prev_crtc & (prev_a[3:0] == 4'hA))
            attr_data <= 1'b0;

        if (reset) begin
            setup_102           <= 1'b0;
            enable_3c3          <= 1'b1;        // POST tests the VGA before it writes 3C3h
            misc                <= 8'h00;
            feature             <= 8'h00;
            seq_index           <= '0;
            seq_reset           <= '0;
            seq_clocking        <= '0;
            seq_map_mask        <= '0;
            seq_character_map   <= '0;
            seq_memory          <= '0;
            gc_index            <= '0;
            gc_set_reset        <= '0;
            gc_enable_set_reset <= '0;
            gc_compare          <= '0;
            gc_function         <= '0;
            gc_read_map         <= '0;
            gc_mode             <= '0;
            gc_misc             <= '0;
            gc_compare_enable   <= '0;
            gc_bit_mask         <= '0;
            crtc_index          <= '0;
            crtc                <= '0;
            attr_data           <= 1'b0;
            attr_index          <= '0;
            attr_palette_on     <= 1'b0;
            attr_palette        <= '0;
            attr_mode           <= '0;
            attr_overscan       <= '0;
            attr_plane_enable   <= '0;
            attr_panning        <= '0;
            attr_color_select   <= '0;
            dac_reading         <= 1'b0;
        end
    end

    assign  clock_select = misc[3:2];


    //
    // Video memory
    //
    // The address in the maps depends on how the four maps share the addresses of the
    // processor. The low bits of the address that pick a map are free, and take
    // high ones, the same as in ibm_vga_crtc.sv.
    //
    //   chain 4     each byte in the next map
    //   odd/even    even bytes in maps 0 and 2, odd ones in 1 and 3
    //   neither     a byte in all maps, and the registers say which
    //
    wire            chain_4       = seq_memory[3];
    wire            odd_even      = ~seq_memory[2];
    wire            read_odd_even = gc_mode[4];
    wire            chain_a0      = gc_misc[1];
    wire            high_bit      = (gc_misc[3:2] == 2'b00) ? prev_a[16] : ~misc[5];
    wire            a15           = prev_a[15] & ~gc_misc[3];       // 32 KB at B0000 or B8000

    assign  vram_a = chain_4  ? {a15, prev_a[14:2], a15, prev_a[14]}  :
                     chain_a0 ? {a15, prev_a[14:1], high_bit}         : {a15, prev_a[14:0]};

    assign  vram_we = {4{write_end & prev_memory}} & seq_map_mask &
                      (chain_4  ? 4'b0001 << prev_a[1:0]               :
                       odd_even ? {prev_a[0], ~prev_a[0], prev_a[0], ~prev_a[0]} : 4'b1111);


    //
    // Reads: all four maps go into the latches, and the processor gets one byte
    //
    logic           read_wait = 1'b0;
    logic   [3:0][7:0] latches = '0;

    always_ff @(posedge clock) begin
        read_wait <= ~prev_rd_n & prev_memory;
        if (read_wait & ~prev_rd_n)
            latches <= vram_q;
    end

    wire    [1:0]   read_map = chain_4       ? prev_a[1:0]                :
                               read_odd_even ? {gc_read_map[1], prev_a[0]} : gc_read_map;
    logic   [7:0]   memory_out;

    always_comb begin
        memory_out = latches[read_map];
        if (gc_mode[3])
            for (int i = 0; i < 8; i++)         // read mode 1: 1 where the colour matches
                memory_out[i] = (({latches[3][i], latches[2][i], latches[1][i], latches[0][i]}
                                  ^ gc_compare) & gc_compare_enable) == 4'h0;
    end


    //
    // Writes
    //
    wire    [15:0]  rotate_in = {prev_d, prev_d} >> gc_function[2:0];
    wire    [7:0]   rotated   = rotate_in[7:0];
    wire    [1:0]   write_mode = gc_mode[1:0];
    wire    [7:0]   write_mask = (write_mode == 2'd3) ? gc_bit_mask & rotated : gc_bit_mask;

    always_comb
        for (int i = 0; i < 4; i++) begin
            logic   [7:0]   value;

            case (write_mode)
                2'd2:       value = {8{prev_d[i]}};
                2'd3:       value = {8{gc_set_reset[i]}};
                default:    value = gc_enable_set_reset[i] ? {8{gc_set_reset[i]}} : rotated;
            endcase
            case (gc_function[4:3])
                2'd1:       value = value & latches[i];
                2'd2:       value = value | latches[i];
                2'd3:       value = value ^ latches[i];
                default:    ;
            endcase
            vram_d[i] = (write_mode == 2'd1) ? latches[i]
                                             : (value & write_mask) | (latches[i] & ~write_mask);
        end


    //
    // Status, from the display side
    //
    wire            display;
    wire            vsync_raw;
    wire    [1:0]   pixel_test;
    logic   [3:0]   status_dot = 4'd0;          // display, vsync, two bits of a pixel
    (* ASYNC_REG = "TRUE" *)
    logic   [4:0]   status_meta = 5'd0;
    (* ASYNC_REG = "TRUE" *)
    logic   [4:0]   status = 5'd0;              // the same, with the monitor sense on top
    logic           prev_vsync = 1'b0;
    logic           retrace_flag = 1'b0;

    always_ff @(posedge dot_clock)
        status_dot <= {display, vsync_raw, pixel_test};

    always_ff @(posedge clock) begin
        status_meta <= {video_detect, status_dot};
        status      <= status_meta;
        prev_vsync  <= status[2];

        // Bit 4 of CRT controller 11h, when 0, clears the interrupt
        if (reset | ~crtc[8'h11][4])
            retrace_flag <= 1'b0;
        else if (status[2] & ~prev_vsync)
            retrace_flag <= 1'b1;
    end

    assign  interrupt_n = ~(retrace_flag & ~crtc[8'h11][5]);


    //
    // Register reads
    //
    logic   [7:0]   seq_out;
    logic   [7:0]   gc_out;
    logic   [7:0]   attr_out;

    always_comb begin
        case (seq_index)
            3'd0:       seq_out = {6'h00, seq_reset};
            3'd1:       seq_out = {2'b00, seq_clocking};
            3'd2:       seq_out = {4'h0, seq_map_mask};
            3'd3:       seq_out = {2'b00, seq_character_map};
            3'd4:       seq_out = {4'h0, seq_memory, 1'b0};
            default:    seq_out = 8'h00;
        endcase

        case (gc_index)
            4'd0:       gc_out = {4'h0, gc_set_reset};
            4'd1:       gc_out = {4'h0, gc_enable_set_reset};
            4'd2:       gc_out = {4'h0, gc_compare};
            4'd3:       gc_out = {3'h0, gc_function};
            4'd4:       gc_out = {6'h00, gc_read_map};
            4'd5:       gc_out = {1'b0, gc_mode};
            4'd6:       gc_out = {4'h0, gc_misc};
            4'd7:       gc_out = {4'h0, gc_compare_enable};
            4'd8:       gc_out = gc_bit_mask;
            default:    gc_out = 8'h00;
        endcase

        if (~attr_index[4])
            attr_out = {2'b00, attr_palette[attr_index[3:0]]};
        else
            case (attr_index[3:0])
                4'h0:       attr_out = attr_mode;
                4'h1:       attr_out = attr_overscan;
                4'h2:       attr_out = {2'b00, attr_plane_enable};
                4'h3:       attr_out = {4'h0, attr_panning};
                4'h4:       attr_out = {4'h0, attr_color_select};
                default:    attr_out = 8'h00;
            endcase

        d_out = 8'h00;
        if (sel_memory)
            d_out = memory_out;
        else if (sel_102)
            d_out = {7'h00, setup_102};
        else if (sel_3c3)
            d_out = {7'h00, enable_3c3};
        else if (sel_crtc)
            case (a[3:0])
                4'h4:       d_out = {3'b000, crtc_index};
                4'h5:       d_out = (crtc_index <= 5'h18) ? crtc[crtc_index] : 8'h00;
                default:    d_out = {2'b00, status[1:0], status[2], 2'b00, ~status[3]};
            endcase
        else
            case (a[3:0])
                4'h0:       d_out = {2'b00, attr_palette_on, attr_index};
                4'h1:       d_out = attr_out;
                4'h2:       d_out = {retrace_flag, 2'b00, status[4], 4'h0};
                4'h4:       d_out = {5'h00, seq_index};
                4'h5:       d_out = seq_out;
                4'h7:       d_out = {6'h00, {2{dac_reading}}};
                4'hA:       d_out = feature;
                4'hC:       d_out = misc;
                4'hE:       d_out = {4'h0, gc_index};
                4'hF:       d_out = gc_out;
                default:    ;
            endcase
    end


    //
    // Display side. It gets the registers two dot clocks later.
    //
    localparam  BITS = 25*8 + 16*6 + 46;

    wire    [BITS-1:0]  registers = {crtc, attr_palette,
                                     attr_mode, attr_overscan, attr_plane_enable, attr_panning,
                                     attr_color_select, attr_palette_on,
                                     seq_character_map, seq_clocking[5], seq_clocking[3], seq_clocking[0],
                                     &seq_reset, misc[7:6], gc_mode[6:5], gc_misc[0]};
    (* ASYNC_REG = "TRUE" *)
    logic   [BITS-1:0]  registers_meta = '0;
    (* ASYNC_REG = "TRUE" *)
    logic   [BITS-1:0]  registers_dot = '0;

    always_ff @(posedge dot_clock) begin
        registers_meta <= registers;
        registers_dot  <= registers_meta;
    end

    wire    [24:0][7:0] dot_crtc;
    wire    [15:0][5:0] dot_palette;
    wire    [7:0]   dot_mode;
    wire    [7:0]   dot_overscan;
    wire    [5:0]   dot_plane_enable;
    wire    [3:0]   dot_panning;
    wire    [3:0]   dot_color_select;
    wire            dot_palette_on;
    wire    [5:0]   dot_character_map;
    wire            dot_screen_off;
    wire            dot_half_rate;
    wire            dot_eight_dots;
    wire            dot_running;
    wire            dot_vsync_low;
    wire            dot_hsync_low;
    wire            dot_shift_256;
    wire            dot_interleaved;
    wire            dot_graphics;

    assign  {dot_crtc, dot_palette,
             dot_mode, dot_overscan, dot_plane_enable, dot_panning,
             dot_color_select, dot_palette_on,
             dot_character_map, dot_screen_off, dot_half_rate, dot_eight_dots,
             dot_running, dot_vsync_low, dot_hsync_low, dot_shift_256, dot_interleaved,
             dot_graphics} = registers_dot;

    wire            dot_ce;
    wire    [3:0]   dot;
    wire            char_ce;
    wire    [15:0]  ma;
    wire    [4:0]   row;
    wire            blank;
    wire            cursor;
    wire            below_split;
    wire            hsync_raw;
    wire            blink;

    ibm_vga_crtc u_crtc (
        .dot_clock      (dot_clock),
        .cr             (dot_crtc),
        .eight_dots     (dot_eight_dots),
        .half_rate      (dot_half_rate),
        .dot_ce         (dot_ce),
        .dot            (dot),
        .char_ce        (char_ce),
        .ma             (ma),
        .row            (row),
        .display        (display),
        .blank          (blank),
        .cursor         (cursor),
        .below_split    (below_split),
        .hsync          (hsync_raw),
        .vsync          (vsync_raw),
        .blink          (blink)
    );

    ibm_vga_pixels u_pixels (
        .dot_clock      (dot_clock),
        .graphics       (dot_graphics),
        .interleaved    (dot_interleaved),
        .shift_256      (dot_shift_256),
        .eight_dots     (dot_eight_dots),
        .screen_off     (dot_screen_off | ~dot_running),
        .character_map  (dot_character_map),
        .underline_row  (dot_crtc[8'h14][4:0]),
        .palette        (dot_palette),
        .mode           (dot_mode),
        .overscan       (dot_overscan),
        .plane_enable   (dot_plane_enable[3:0]),
        .pel_panning    (dot_panning),
        .color_select   (dot_color_select),
        .palette_on     (dot_palette_on),
        .dot_ce         (dot_ce),
        .dot            (dot),
        .char_ce        (char_ce),
        .ma             (ma),
        .row            (row),
        .display        (display),
        .blank          (blank),
        .cursor         (cursor),
        .below_split    (below_split),
        .blink          (blink),
        .vram_a         (dot_vram_a),
        .vram_q         (dot_vram_q),
        .p              (p),
        .blank_n        (blank_n)
    );

    // Two bits of the pixels that a program can read in 3DAh, to test the way there
    assign  pixel_test = (dot_plane_enable[5:4] == 2'd0) ? {p[2], p[0]} :
                             (dot_plane_enable[5:4] == 2'd1) ? {p[5], p[4]} :
                             (dot_plane_enable[5:4] == 2'd2) ? {p[3], p[1]} : {p[7], p[6]};

    // In step with p at the output of the palette chip
    logic   [2:0]   hsync_pipe = 3'b000;
    logic   [2:0]   vsync_pipe = 3'b000;

    initial hsync = 1'b0;
    initial vsync = 1'b0;

    always_ff @(posedge dot_clock) begin
        hsync_pipe <= {hsync_pipe[1:0], hsync_raw};
        vsync_pipe <= {vsync_pipe[1:0], vsync_raw};
        hsync      <= hsync_pipe[2] ^ dot_hsync_low;
        vsync      <= vsync_pipe[2] ^ dot_vsync_low;
    end

endmodule

`default_nettype wire
