//
// i8042
// 8042 / 8742 WITH THE PS/2 KEYBOARD AND MOUSE PROGRAM
//
// The real part is a small computer with a program by IBM. This is that program
// written as hardware: it has the pins of the part and does what the program is
// documented to do, for the machines with ISA slots ("type 1" controller). It has
// no 8042 processor and no IBM code.
//
// Host side
//   a0 = 0  port 60h    read the output buffer, write data
//   a0 = 1  port 64h    read the status, write a command
//
//   Status  0 output buffer full    4 not locked by the password
//           1 input buffer full     5 the byte is from the mouse
//           2 system flag           6 time-out
//           3 last write was to 64h 7 parity error
//
//   20-3F   read a byte of internal RAM. 20h is the command byte
//   60-7F   write one, from port 60h
//             command byte  0 keyboard interrupt    4 keyboard off
//                           1 mouse interrupt       5 mouse off
//                           2 system flag           6 translate scan codes
//   A4      is there a password? FAh yes, F1h no
//   A5      load a password, up to 8 scan codes from port 60h, 0 ends it
//   A6      lock until the password is typed
//   A7, A8  mouse off, on                 A9  test the mouse lines, 0 is good
//   AA      self test, 55h is good        AB  test the keyboard lines, 0 is good
//   AD, AE  keyboard off, on              C0  read the input port, P1
//   C1, C2  show P1 bits 3-0, or 7-4, in status bits 7-4 until the next command
//   D0      read the output port, P2      D1  write it: only P20 and P21 change
//   D2, D3  return the next byte as if it came from the keyboard, the mouse
//   D4      send the next byte to the mouse
//   E0      read the test pins: 0 keyboard clock, 1 mouse clock
//   F0-FF   pull P20 and P21 low for 6 us where bits 0 and 1 are 0. FEh resets
//           the CPU
//
//   A byte to port 60h that no command waits for goes to the keyboard.
//
//   Internal RAM 13h and 14h are bytes to return when the password locks and
//   unlocks, unless 0. 16h and 17h are two scan codes to ignore while locked.
//
// Pins
//   test0   keyboard clock      p1_in[0]  keyboard data    p2_out[0]  0 resets the CPU
//   test1   mouse clock         p1_in[1]  mouse data       p2_out[1]  A20 gate
//                               p1_in[7:2]  read by C0h    p2_out[2]  mouse data
//                                                          p2_out[3]  mouse clock
//   p2_out[4] and [5] are high while a byte of the         p2_out[6]  keyboard clock
//   keyboard or the mouse waits and its interrupt is on    p2_out[7]  keyboard data
//
//   The answers to A4, A6, A9 and AB raise the keyboard interrupt too, but those to 20-3F, AA,
//   C0, D0 and E0 do not (PS/1 Technical Reference, pages 3-6 to 3-9). IBM's diagnostics send
//   20h with interrupts on, and would lose the answer to the BIOS.
//
//   p2_out[7:6] and [3:2] go through inverters that pull the lines low, so 1 pulls
//   and 0 releases. The other pins are true.
//
// Keyboard and mouse
//   One byte moves at a time. The clocks of both are held low, which makes them
//   wait, while the output buffer is full or the other one is talking. A command
//   from the host stops a byte that is under way, and the device sends it again.
//
//   The byte that answers a command comes 50 us after the input buffer empties. The
//   BIOS needs this: it empties the output buffer once more after its commands.
//
//   A byte that a device does not take, or does not answer in 25 ms, returns FEh
//   with the time-out bit. A byte with bad parity returns FFh with the parity bit.
//
// All inputs but test0, test1 and p1_in must be synchronous to clock. Read and write
// strobes need one period of clock between them.
//

`default_nettype none

module i8042 #(
    parameter   CLOCK_HZ    = 20_000_000
) (
    input   wire            clock,
    input   wire            reset_n,            // pin 4

    // Host
    input   wire            cs_n,               // pin 6
    input   wire            a0,                 // pin 9
    input   wire            rd_n,               // pin 8
    input   wire            wr_n,               // pin 10
    input   wire    [7:0]   d_in,               // pins 19-12
    output  wire    [7:0]   d_out,
    output  wire            d_oe,

    input   wire            test0,              // pin 1
    input   wire            test1,              // pin 39
    input   wire    [7:0]   p1_in,              // pins 34-27
    output  logic   [7:0]   p2_out              // pins 38-35, 24-21
);

    //
    // Time base: 1 us
    //
    localparam  US_CLOCKS = CLOCK_HZ / 1_000_000;

    logic   [$clog2(US_CLOCKS)-1:0]     us_count = '0;
    wire                                us_tick = (us_count == US_CLOCKS - 1);

    always_ff @(posedge clock)
        us_count <= us_tick ? '0 : us_count + 1'b1;

    // Times in us
    localparam  INHIBIT     = 15'd100;          // clock low, to stop a device
    localparam  TX_CLOCK    = 15'd120;          // clock low before a byte to a device
    localparam  START_LIMIT = 15'd15_000;       // for a device to start its clock
    localparam  FRAME_LIMIT = 15'd2_000;        // for a whole byte
    localparam  REPLY_LIMIT = 15'd25_000;       // for a device to answer
    localparam  PULSE       = 15'd6;
    localparam  SETTLE      = 15'd20;           // line tests
    localparam  THINK       = 15'd50;           // from a command to its byte


    //
    // Line inputs: synchronized, and a level counts once it holds for 8 clocks
    //
    // 0 keyboard clock, 1 mouse clock, 2 keyboard data, 3 mouse data
    //
    (* ASYNC_REG = "TRUE" *)    logic   [3:0]   sync_1 = 4'b1111;
    (* ASYNC_REG = "TRUE" *)    logic   [3:0]   sync_2 = 4'b1111;
    logic   [3:0]   lines = 4'b1111;
    logic   [2:0]   line_count [0:3];
    logic   [1:0]   prev_clocks = 2'b11;

    initial
        for (int i = 0; i < 4; i++)
            line_count[i] = 3'd0;

    always_ff @(posedge clock) begin
        sync_1      <= {p1_in[1:0], test1, test0};
        sync_2      <= sync_1;
        prev_clocks <= lines[1:0];
        for (int i = 0; i < 4; i++)
            if (sync_2[i] == lines[i])
                line_count[i] <= 3'd0;
            else begin
                line_count[i] <= line_count[i] + 3'd1;
                if (&line_count[i])
                    lines[i] <= sync_2[i];
            end
    end


    //
    // Host registers
    //
    // A write counts as the strobe ends. So does a read, which empties the output
    // buffer.
    //
    logic           prev_write = 1'b0;
    logic           prev_read = 1'b0;
    logic           prev_a0;
    logic   [7:0]   prev_d;

    always_ff @(posedge clock) begin
        prev_write <= ~cs_n & ~wr_n;
        prev_read  <= ~cs_n & ~rd_n;
        prev_a0    <= a0;
        prev_d     <= d_in;
    end

    wire            host_write = prev_write & (cs_n | wr_n);
    wire            host_read  = prev_read  & (cs_n | rd_n) & ~prev_a0;

    logic   [7:0]   in_buffer;
    logic           in_full;
    logic           in_command;                 // written to 64h
    logic   [7:0]   out_buffer;
    logic           out_full;
    logic           out_mouse;
    logic           out_quiet;                  // no interrupt for this byte
    logic           out_timeout;
    logic           out_parity;

    logic   [7:0]   ram [0:31];
    logic   [7:0]   command_byte;               // RAM 0
    logic   [1:0]   poll;                       // C1 and C2
    logic           locked;

    wire    [7:0]   p1 = {p1_in[7:2], lines[3:2]};

    wire    [3:0]   status_high = poll[0] ? p1[3:0] :
                                  poll[1] ? p1[7:4] : {out_parity, out_timeout, out_mouse, ~locked};
    wire    [7:0]   status = {status_high, in_command, command_byte[2], in_full, out_full};

    assign  d_out = a0 ? status : out_buffer;
    assign  d_oe  = ~cs_n & ~rd_n;


    //
    // Scan code set 2 to set 1. Codes from 80h up stay as they are, but for two.
    //
    function automatic logic [7:0] translate(input logic [7:0] code);
        case (code)
            8'h00: translate = 8'hFF;   8'h01: translate = 8'h43;   8'h02: translate = 8'h41;   8'h03: translate = 8'h3F;
            8'h04: translate = 8'h3D;   8'h05: translate = 8'h3B;   8'h06: translate = 8'h3C;   8'h07: translate = 8'h58;
            8'h08: translate = 8'h64;   8'h09: translate = 8'h44;   8'h0A: translate = 8'h42;   8'h0B: translate = 8'h40;
            8'h0C: translate = 8'h3E;   8'h0D: translate = 8'h0F;   8'h0E: translate = 8'h29;   8'h0F: translate = 8'h59;
            8'h10: translate = 8'h65;   8'h11: translate = 8'h38;   8'h12: translate = 8'h2A;   8'h13: translate = 8'h70;
            8'h14: translate = 8'h1D;   8'h15: translate = 8'h10;   8'h16: translate = 8'h02;   8'h17: translate = 8'h5A;
            8'h18: translate = 8'h66;   8'h19: translate = 8'h71;   8'h1A: translate = 8'h2C;   8'h1B: translate = 8'h1F;
            8'h1C: translate = 8'h1E;   8'h1D: translate = 8'h11;   8'h1E: translate = 8'h03;   8'h1F: translate = 8'h5B;
            8'h20: translate = 8'h67;   8'h21: translate = 8'h2E;   8'h22: translate = 8'h2D;   8'h23: translate = 8'h20;
            8'h24: translate = 8'h12;   8'h25: translate = 8'h05;   8'h26: translate = 8'h04;   8'h27: translate = 8'h5C;
            8'h28: translate = 8'h68;   8'h29: translate = 8'h39;   8'h2A: translate = 8'h2F;   8'h2B: translate = 8'h21;
            8'h2C: translate = 8'h14;   8'h2D: translate = 8'h13;   8'h2E: translate = 8'h06;   8'h2F: translate = 8'h5D;
            8'h30: translate = 8'h69;   8'h31: translate = 8'h31;   8'h32: translate = 8'h30;   8'h33: translate = 8'h23;
            8'h34: translate = 8'h22;   8'h35: translate = 8'h15;   8'h36: translate = 8'h07;   8'h37: translate = 8'h5E;
            8'h38: translate = 8'h6A;   8'h39: translate = 8'h72;   8'h3A: translate = 8'h32;   8'h3B: translate = 8'h24;
            8'h3C: translate = 8'h16;   8'h3D: translate = 8'h08;   8'h3E: translate = 8'h09;   8'h3F: translate = 8'h5F;
            8'h40: translate = 8'h6B;   8'h41: translate = 8'h33;   8'h42: translate = 8'h25;   8'h43: translate = 8'h17;
            8'h44: translate = 8'h18;   8'h45: translate = 8'h0B;   8'h46: translate = 8'h0A;   8'h47: translate = 8'h60;
            8'h48: translate = 8'h6C;   8'h49: translate = 8'h34;   8'h4A: translate = 8'h35;   8'h4B: translate = 8'h26;
            8'h4C: translate = 8'h27;   8'h4D: translate = 8'h19;   8'h4E: translate = 8'h0C;   8'h4F: translate = 8'h61;
            8'h50: translate = 8'h6D;   8'h51: translate = 8'h73;   8'h52: translate = 8'h28;   8'h53: translate = 8'h74;
            8'h54: translate = 8'h1A;   8'h55: translate = 8'h0D;   8'h56: translate = 8'h62;   8'h57: translate = 8'h6E;
            8'h58: translate = 8'h3A;   8'h59: translate = 8'h36;   8'h5A: translate = 8'h1C;   8'h5B: translate = 8'h1B;
            8'h5C: translate = 8'h75;   8'h5D: translate = 8'h2B;   8'h5E: translate = 8'h63;   8'h5F: translate = 8'h76;
            8'h60: translate = 8'h55;   8'h61: translate = 8'h56;   8'h62: translate = 8'h77;   8'h63: translate = 8'h78;
            8'h64: translate = 8'h79;   8'h65: translate = 8'h7A;   8'h66: translate = 8'h0E;   8'h67: translate = 8'h7B;
            8'h68: translate = 8'h7C;   8'h69: translate = 8'h4F;   8'h6A: translate = 8'h7D;   8'h6B: translate = 8'h4B;
            8'h6C: translate = 8'h47;   8'h6D: translate = 8'h7E;   8'h6E: translate = 8'h7F;   8'h6F: translate = 8'h6F;
            8'h70: translate = 8'h52;   8'h71: translate = 8'h53;   8'h72: translate = 8'h50;   8'h73: translate = 8'h4C;
            8'h74: translate = 8'h4D;   8'h75: translate = 8'h48;   8'h76: translate = 8'h01;   8'h77: translate = 8'h45;
            8'h78: translate = 8'h57;   8'h79: translate = 8'h4E;   8'h7A: translate = 8'h51;   8'h7B: translate = 8'h4A;
            8'h7C: translate = 8'h37;   8'h7D: translate = 8'h49;   8'h7E: translate = 8'h46;   8'h7F: translate = 8'h54;
            8'h83: translate = 8'h41;   8'h84: translate = 8'h54;
            default: translate = code;
        endcase
    endfunction


    //
    // Program
    //
    typedef enum logic [3:0] {
        IDLE,           // waits for the host or a device
        RECEIVE,        // a device is sending
        RECEIVED,
        RETURN_BYTE,    // waits for an empty output buffer
        SEND_HOLD,      // clock low, then data low too: request to send
        SEND,           // the device clocks the byte in
        SEND_RELEASE,   // until the device lets go of both lines
        REPLY,          // waits for the answer
        TEST_LINES,
        PULSE_PORT
    } state_t;

    state_t         state;
    logic           mouse;                      // the device in use
    logic           answer;                     // the byte under way is an answer
    logic   [14:0]  timer;                      // us
    logic   [3:0]   bit_count;
    logic   [9:0]   shifter;
    logic   [7:0]   pending;                    // command that waits for data, 0 = none
    logic           data_low;                   // our side of the data line
    logic   [1:0]   port;                       // P21, P20
    logic   [1:0]   pulse_low;
    logic           key_up;                     // F0h came before

    logic   [7:0]   result;                     // for RETURN_BYTE
    logic           result_mouse;
    logic           result_quiet;
    logic           result_timeout;
    logic           result_parity;

    // Password
    logic   [7:0]   password [0:7];
    logic   [3:0]   password_length;
    logic   [3:0]   password_load;
    logic           password_loaded;
    logic   [2:0]   password_place;

    // The clocks. Outside of IDLE only the device in use has its clock. After a
    // clock was held it stays so for INHIBIT, so that the device sees it.
    logic   [1:0]   clock_open;                 // released
    logic   [1:0]   want_open;
    logic   [6:0]   inhibit [0:1];
    logic   [1:0]   armed;                      // released, and seen high since
    wire    [1:0]   fall = armed & prev_clocks & ~lines[1:0];
    logic   [1:0]   start;                      // a device has started a byte

    // The host stops a byte that is under way
    wire            give_way = (state == RECEIVE) & in_full & ~answer & (bit_count < 4'd9);

    always_comb begin
        want_open = 2'b00;
        case (state)
            IDLE:
                want_open = {~command_byte[5], ~command_byte[4]} & {2{~out_full}};
            RECEIVE:
                want_open[mouse] = ~give_way;
            SEND, SEND_RELEASE, REPLY, TEST_LINES:
                want_open[mouse] = 1'b1;
            default: ;
        endcase
    end

    always_ff @(posedge clock)
        for (int i = 0; i < 2; i++) begin
            if (~reset_n) begin
                clock_open[i] <= 1'b0;
                inhibit[i]    <= INHIBIT[6:0];
            end
            else if (~want_open[i]) begin
                clock_open[i] <= 1'b0;
                if (clock_open[i])
                    inhibit[i] <= INHIBIT[6:0];
                else if (us_tick & (inhibit[i] != 7'd0))
                    inhibit[i] <= inhibit[i] - 7'd1;
            end
            else if (inhibit[i] == 7'd0)
                clock_open[i] <= 1'b1;
            else if (us_tick)
                inhibit[i] <= inhibit[i] - 7'd1;

            // Not armed before the filter can have seen the release
            armed[i] <= clock_open[i] & want_open[i] & (armed[i] | (lines[i] & sync_2[i]));
            start[i] <= clock_open[i] & want_open[i] & (state == IDLE) & (start[i] | fall[i]);
        end

    wire            data_line   = mouse ? lines[3] : lines[2];
    wire            clock_line  = mouse ? lines[1] : lines[0];
    wire            clock_fall  = mouse ? fall[1]  : fall[0];

    wire    [7:0]   code        = shifter[7:0];
    wire    [7:0]   set_1       = (command_byte[6] & ~mouse) ? translate(code) | {key_up, 7'd0} : code;

    always_ff @(posedge clock) begin
        if (us_tick & (timer != 15'd0))
            timer <= timer - 15'd1;

        //
        // Host accesses. A read of the output buffer in the clock that fills it is
        // of the old byte.
        //
        if (host_read)
            out_full <= 1'b0;

        case (state)
            IDLE: begin
                answer       <= 1'b0;
                result_quiet <= 1'b0;
                if (in_full & ~in_command) begin
                    //
                    // Data
                    //
                    in_full <= 1'b0;
                    pending <= 8'h00;
                    casez (pending)
                        8'b011?_????: begin
                            ram[pending[4:0]] <= in_buffer;
                            if (pending[4:0] == 5'd0)
                                command_byte <= in_buffer & 8'h77;
                        end
                        8'hA5: begin
                            if (in_buffer == 8'h00) begin
                                password_length <= password_load;
                                password_loaded <= (password_load != 4'd0);
                            end
                            else begin
                                pending <= 8'hA5;
                                if (~password_load[3]) begin
                                    password[password_load[2:0]] <= in_buffer;
                                    password_load <= password_load + 4'd1;
                                end
                            end
                        end
                        8'hD1:
                            port <= in_buffer[1:0];
                        8'hD2, 8'hD3: begin
                            result         <= in_buffer;
                            result_mouse   <= pending[0];
                            result_timeout <= 1'b0;
                            result_parity  <= 1'b0;
                            timer          <= THINK;
                            state          <= RETURN_BYTE;
                        end
                        default: begin
                            // D4: to the mouse. No command: to the keyboard
                            mouse   <= (pending == 8'hD4);
                            shifter <= {1'b1, ~^in_buffer, in_buffer};
                            timer   <= TX_CLOCK;
                            key_up  <= 1'b0;
                            state   <= SEND_HOLD;
                            if (pending != 8'hD4)
                                command_byte[4] <= 1'b0;
                        end
                    endcase
                end
                else if (in_full) begin
                    //
                    // Commands
                    //
                    in_full        <= 1'b0;
                    pending        <= 8'h00;
                    poll           <= 2'b00;
                    result_mouse   <= 1'b0;
                    result_timeout <= 1'b0;
                    result_parity  <= 1'b0;
                    timer          <= THINK;
                    casez (in_buffer)
                        8'b001?_????: begin
                            result       <= (in_buffer[4:0] == 5'd0) ? command_byte : ram[in_buffer[4:0]];
                            result_quiet <= 1'b1;
                            state        <= RETURN_BYTE;
                        end
                        8'b011?_????, 8'hD1, 8'hD2, 8'hD3, 8'hD4:
                            pending <= in_buffer;
                        8'hA4: begin
                            result <= password_loaded ? 8'hFA : 8'hF1;
                            state  <= RETURN_BYTE;
                        end
                        8'hA5: begin
                            pending         <= in_buffer;
                            password_loaded <= 1'b0;
                            password_load   <= 4'd0;
                        end
                        8'hA6:
                            if (password_loaded) begin
                                locked         <= 1'b1;
                                password_place <= 3'd0;
                                result         <= ram[5'h13];
                                if (ram[5'h13] != 8'h00)
                                    state <= RETURN_BYTE;
                            end
                        8'hA7:  command_byte[5] <= 1'b1;
                        8'hA8:  command_byte[5] <= 1'b0;
                        8'hAD:  command_byte[4] <= 1'b1;
                        8'hAE:  command_byte[4] <= 1'b0;
                        8'hAA: begin
                            command_byte <= 8'h70;
                            port         <= 2'b11;
                            result       <= 8'h55;
                            result_quiet <= 1'b1;
                            state        <= RETURN_BYTE;
                        end
                        8'hA9, 8'hAB: begin
                            mouse <= ~in_buffer[1];
                            timer <= INHIBIT + SETTLE;
                            state <= TEST_LINES;
                        end
                        8'hC0: begin
                            result       <= p1;
                            result_quiet <= 1'b1;
                            state        <= RETURN_BYTE;
                        end
                        8'hC1, 8'hC2:
                            poll <= in_buffer[1:0];
                        8'hD0: begin
                            result       <= p2_out;
                            result_quiet <= 1'b1;
                            state        <= RETURN_BYTE;
                        end
                        8'hE0: begin
                            result       <= {6'd0, lines[1:0]};
                            result_quiet <= 1'b1;
                            state        <= RETURN_BYTE;
                        end
                        8'b1111_????: begin
                            pulse_low <= ~in_buffer[1:0];
                            timer     <= PULSE;
                            state     <= PULSE_PORT;
                        end
                        default: ;
                    endcase
                end
                else if (|start) begin
                    // The keyboard goes first
                    mouse     <= ~start[0];
                    timer     <= FRAME_LIMIT;
                    bit_count <= 4'd0;
                    state     <= RECEIVE;
                end
            end

            //
            // From a device: 8 data bits, odd parity and a stop bit, after a start
            // bit whose clock has gone by
            //
            RECEIVE:
                if (give_way)
                    state <= IDLE;              // the device sends it again
                else if (clock_fall) begin
                    shifter   <= {data_line, shifter[9:1]};
                    bit_count <= bit_count + 4'd1;
                    if (bit_count == 4'd9)
                        state <= RECEIVED;
                end
                else if (timer == 15'd0) begin
                    // Not a byte. Only somebody who waits for an answer hears of it
                    result         <= 8'hFE;
                    result_mouse   <= mouse;
                    result_timeout <= 1'b1;
                    result_parity  <= 1'b0;
                    state          <= answer ? RETURN_BYTE : IDLE;
                end

            RECEIVED: begin
                result_mouse   <= mouse;
                result_timeout <= 1'b0;
                result_parity  <= 1'b0;
                timer          <= 15'd0;
                state          <= RETURN_BYTE;
                if (~^shifter[8:0]) begin
                    result        <= 8'hFF;
                    result_parity <= 1'b1;
                    key_up        <= 1'b0;
                end
                else if (~mouse & command_byte[6] & (code == 8'hF0)) begin
                    key_up <= 1'b1;
                    state  <= IDLE;
                end
                else begin
                    result <= set_1;
                    if (~mouse)
                        key_up <= 1'b0;
                end

                // Locked: compare the keys that go down, and return nothing
                if (locked & ~answer) begin
                    state <= IDLE;
                    if (~mouse & ^shifter[8:0] & ~set_1[7] & (set_1 != ram[5'h16]) & (set_1 != ram[5'h17])) begin
                        if (set_1 != password[password_place])
                            password_place <= 3'd0;
                        else if ({1'b0, password_place} + 4'd1 != password_length)
                            password_place <= password_place + 3'd1;
                        else begin
                            locked       <= 1'b0;
                            result       <= ram[5'h14];
                            result_mouse <= 1'b0;
                            if (ram[5'h14] != 8'h00)
                                state <= RETURN_BYTE;
                        end
                    end
                end
            end

            RETURN_BYTE:
                // A host that writes again does not want the byte in the buffer
                if ((timer == 15'd0) & (~out_full | in_full)) begin
                    out_buffer  <= result;
                    out_mouse   <= result_mouse;
                    out_quiet   <= result_quiet;
                    out_timeout <= result_timeout;
                    out_parity  <= result_parity;
                    out_full    <= 1'b1;
                    state       <= IDLE;
                end

            //
            // To a device
            //
            SEND_HOLD: begin
                if (timer < 15'd20)
                    data_low <= 1'b1;           // the start bit
                if (timer == 15'd0) begin
                    bit_count <= 4'd0;
                    timer     <= START_LIMIT;
                    state     <= SEND;
                end
            end

            SEND:
                if (clock_fall) begin
                    bit_count <= bit_count + 4'd1;
                    if (bit_count == 4'd0)
                        timer <= FRAME_LIMIT;
                    if (bit_count == 4'd10) begin
                        // The device pulls data low if it has the byte
                        timer <= FRAME_LIMIT;
                        state <= SEND_RELEASE;
                        if (data_line)
                            timer <= 15'd0;
                    end
                    else begin
                        data_low <= ~shifter[0];
                        shifter  <= {1'b1, shifter[9:1]};
                    end
                end
                else if (timer == 15'd0) begin
                    data_low <= 1'b0;
                    state    <= SEND_RELEASE;
                end

            SEND_RELEASE:
                if (timer == 15'd0) begin
                    result         <= 8'hFE;
                    result_mouse   <= mouse;
                    result_timeout <= 1'b1;
                    result_parity  <= 1'b0;
                    state          <= RETURN_BYTE;
                end
                else if (clock_line & data_line) begin
                    timer <= REPLY_LIMIT;
                    state <= REPLY;
                end

            REPLY:
                if (clock_fall) begin
                    answer    <= 1'b1;
                    timer     <= FRAME_LIMIT;
                    bit_count <= 4'd0;
                    state     <= RECEIVE;
                end
                else if (timer == 15'd0)
                    state <= SEND_RELEASE;      // the time-out there

            //
            // Both lines have pull-ups, so a line that is low now is stuck
            //
            TEST_LINES:
                if (timer == 15'd0) begin
                    result <= ~clock_line ? 8'h01 : ~data_line ? 8'h03 : 8'h00;
                    state  <= RETURN_BYTE;
                end

            PULSE_PORT:
                if (timer == 15'd0) begin
                    pulse_low <= 2'b00;
                    state     <= IDLE;
                end

            default:
                state <= IDLE;
        endcase

        // A write that comes before the last one was taken replaces it
        if (host_write) begin
            in_buffer  <= prev_d;
            in_command <= prev_a0;
            in_full    <= 1'b1;
        end

        if (~reset_n) begin
            state           <= IDLE;
            in_full         <= 1'b0;
            in_command      <= 1'b0;
            out_full        <= 1'b0;
            out_mouse       <= 1'b0;
            out_quiet       <= 1'b0;
            out_timeout     <= 1'b0;
            out_parity      <= 1'b0;
            command_byte    <= 8'h70;
            pending         <= 8'h00;
            poll            <= 2'b00;
            locked          <= 1'b0;
            password_loaded <= 1'b0;
            data_low        <= 1'b0;
            port            <= 2'b11;
            pulse_low       <= 2'b00;
            key_up          <= 1'b0;
            for (int i = 5'h13; i < 5'h18; i++)
                ram[i] <= 8'h00;
        end
    end


    //
    // P2. From registers, as the lines go to other chips.
    //
    always_ff @(posedge clock)
        if (~reset_n)
            p2_out <= 8'b0100_1011;             // both clocks held low
        else
            p2_out <= {data_low & ~mouse, ~clock_open[0],
                       out_full & out_mouse & command_byte[1],
                       out_full & ~out_mouse & ~out_quiet & command_byte[0],
                       ~clock_open[1], data_low & mouse,
                       port & ~pulse_low};

endmodule

`default_nettype wire
