//
// upd765
// NEC uPD765 FLOPPY DISK CONTROLLER, FOR DRIVES THAT HAND OVER WHOLE SECTORS
//
// The processor's side is that of the chip: the main status register, the data register,
// the commands with their status bytes, INT and the DMA handshake. The drive's side is
// not. A real 765 reads and writes a stream of bits. Here the drive is something like an
// SD card that holds a diskette image, so this core asks it for one 512-byte sector at a
// time, through a buffer in the drive.
//
// Commands
//   Read Data, Read Deleted Data, Read a Track, Read ID, Write Data, Write Deleted Data,
//   Format a Track, Recalibrate, Seek, Sense Interrupt Status, Sense Drive Status and
//   Specify. The three Scan commands give the status of an invalid command, 80h.
//
// Drive interface
//   The step, direction and head lines work as on a real drive: the drive knows which
//   track its head is on, and says when that is track 0. The rest replaces the read and
//   write data lines:
//
//     track, sectors   what is under the head: the track number, and how many sectors
//                      it has. 0 sectors means nothing readable: no diskette, or a side
//                      or track that it does not have
//     start            one clock: read or write (write_sector) the given sector of the
//                      track under the head
//     busy             1 while the drive works. The buffer and start may be used, and
//                      track and sectors are right, only while it is 0
//     done, error      done is 1 for one clock at the end, with error if it failed
//     buffer_*         the sector. buffer_rdata comes one clock after buffer_address
//
// Differences from the chip
//   - Sectors are 512 bytes (N = 2) and MFM. Anything else is not found on the diskette.
//   - Nothing turns, so there is no waiting for a sector to come around, and no two
//     revolutions before an error. BYTE_CLOCKS sets the time between bytes: 8 us, where
//     a drive takes 16 at 500 kbit/s and 32 at 250. A head step takes STEP_CLOCKS, 1 ms,
//     whatever Specify says.
//   - Deleted data marks have no place in a diskette image. Write Deleted Data writes
//     ordinary data, and Read Deleted Data finds ordinary data, as a real one would.
//   - Formatting fills the sectors, but cannot change their number or size. A sector that
//     the image has no room for gives an error.
//   - DMA only. The non-DMA mode of Specify is ignored, and so is an overrun: the
//     controller waits for the DMA controller until it is reset.
//
// INT after a reset
//   RDY is pulled up on IBM's boards, so this core does not have that pin. The controller
//   sees all four drives become ready after a reset, and interrupts. Sense Interrupt Status
//   then gives C0, C1, C2 and C3, and the BIOS of the Model 25 286 asks for all four. INT
//   goes away at the first one. The others are forgotten at the next Seek or Recalibrate,
//   as some software only asks once.
//
// The same file is in chpap/PCXT, for the diskette adapter of the PC. Only the default
// times and some comments differ. clock runs everything (20 MHz), and all inputs must be
// synchronous to it.
//
// Bench: boards/TESTBENCH/diskette_tb.sv
//

`default_nettype none

module upd765 #(
    parameter   int             BYTE_CLOCKS = 160,
    parameter   int             STEP_CLOCKS = 20000
) (
    input   wire            clock,
    input   wire            reset,

    // Processor
    input   wire            cs_n,
    input   wire            a0,                 // 0 = main status, 1 = data
    input   wire            rd_n,
    input   wire            wr_n,
    input   wire    [7:0]   d_in,
    output  logic   [7:0]   d_out,
    output  logic           int_out,

    // DMA
    output  logic           drq,
    input   wire            dack_n,
    input   wire            tc,

    // Drive
    output  logic           seek,               // 1 = track0 and step mean something
    output  logic           step,               // one clock for each step
    output  logic           direction,          // 1 = towards the middle, away from track 0
    output  logic           head,
    input   wire            track0,
    input   wire            write_protect,
    input   wire    [6:0]   track,
    input   wire    [7:0]   sectors,

    output  logic           start,
    output  logic           write_sector,
    output  logic   [7:0]   sector,
    input   wire            busy,
    input   wire            done,
    input   wire            error,

    output  logic   [8:0]   buffer_address,
    output  logic   [7:0]   buffer_wdata,
    output  logic           buffer_write,
    input   wire    [7:0]   buffer_rdata
);

    // Low five bits of the first command byte
    localparam  logic   [4:0]   READ_TRACK      = 5'h02,
                                SPECIFY         = 5'h03,
                                SENSE_DRIVE     = 5'h04,
                                WRITE_DATA      = 5'h05,
                                READ_DATA       = 5'h06,
                                RECALIBRATE     = 5'h07,
                                SENSE_INTERRUPT = 5'h08,
                                WRITE_DELETED   = 5'h09,
                                READ_ID         = 5'h0A,
                                READ_DELETED    = 5'h0C,
                                FORMAT_TRACK    = 5'h0D,
                                SEEK            = 5'h0F;

    // How many bytes follow the first one
    function automatic logic [3:0] parameters(input logic [4:0] command);
        case (command)
            READ_TRACK, WRITE_DATA, READ_DATA, WRITE_DELETED, READ_DELETED:
                                            parameters = 4'd8;
            FORMAT_TRACK:                   parameters = 4'd5;
            SPECIFY, SEEK:                  parameters = 4'd2;
            SENSE_DRIVE, RECALIBRATE, READ_ID:
                                            parameters = 4'd1;
            default:                        parameters = 4'd0;
        endcase
    endfunction

    typedef enum logic [3:0] {
        COMMAND,            // idle, or taking the bytes of a command
        DECODE,
        CHECK,              // is the sector there?
        FILL,               // format: put the filler byte in the buffer
        READ_START,
        READ_WAIT,
        PACE,               // time between bytes
        REQUEST,            // DRQ, until DACK
        TRANSFER,           // DACK, until it ends
        PAD,                // write: zeros after a TC in the middle of a sector
        WRITE_START,
        WRITE_WAIT,
        NEXT_SECTOR,
        FINISH,
        RESULT
    } state_t;

    state_t         state = COMMAND;

    //
    // Bus cycles. Data is good at the end of a write, and a read has its effect when it
    // ends, so that the byte does not change under it.
    //
    wire            cpu_write = ~cs_n & a0 & ~wr_n & dack_n;
    wire            cpu_read  = ~cs_n & a0 & ~rd_n & dack_n;
    wire            dack      = ~dack_n;

    logic           prev_cpu_write;
    logic           prev_cpu_read;
    logic   [7:0]   data;                       // the last byte written

    always_ff @(posedge clock) begin
        if (reset) begin
            prev_cpu_write <= 1'b0;
            prev_cpu_read  <= 1'b0;
        end
        else begin
            prev_cpu_write <= cpu_write;
            prev_cpu_read  <= cpu_read;
        end
        if (~wr_n)
            data <= d_in;
    end

    wire            written = prev_cpu_write & ~cpu_write;
    wire            read    = prev_cpu_read  & ~cpu_read;


    //
    // The command, by the names in the data sheet
    //
    logic   [3:0]   count;                      // command bytes to come, or results left
    logic   [7:0]   command;
    logic   [7:0]   parameter_bytes [0:7];      // the last one is in [0]
    logic   [1:0]   us;
    logic           hd;
    logic   [7:0]   c;
    logic   [7:0]   h;
    logic   [7:0]   r;
    logic   [7:0]   n;
    logic   [7:0]   eot;

    wire    [4:0]   op         = command[4:0];
    wire            mt         = command[7];
    wire            mf         = command[6];
    wire            is_write   = (op == WRITE_DATA) | (op == WRITE_DELETED);
    wire            is_format  = (op == FORMAT_TRACK);
    wire            to_drive   = is_write | is_format;

    // Results, the first one to be read at the left
    logic   [55:0]  result;
    logic   [1:0]   st0_code;                   // ST0 bits 7 and 6: 0 good, 1 failed
    logic   [7:0]   st1;
    logic   [7:0]   st2;

    localparam  logic   [7:0]   ST1_END_OF_CYLINDER = 8'h80,
                                ST1_DATA_ERROR      = 8'h20,
                                ST1_NO_DATA         = 8'h04,
                                ST1_NOT_WRITABLE    = 8'h02,
                                ST1_MISSING_MARK    = 8'h01,
                                ST2_CONTROL_MARK    = 8'h40,
                                ST2_DATA_ERROR      = 8'h20,
                                ST2_WRONG_CYLINDER  = 8'h10;

    logic   [9:0]   index;                      // byte in the sector
    logic           tc_seen;
    logic           last_sector;                // stop after this one
    logic   [7:0]   format_left;
    logic   [7:0]   format_fill;
    logic   [7:0]   passing_sector;             // the one that Read ID sees next
    logic   [$clog2(BYTE_CLOCKS)-1:0]   pace;

    // For Format a Track the four bytes of a sector's ID come over DMA. For the others it
    // is the 512 data bytes.
    wire    [9:0]   transfer_length = is_format ? 10'd4 : 10'd512;


    //
    // Seeking, which goes on beside the commands
    //
    logic   [3:0]   seeking;                    // these drives are moving their heads
    logic   [3:0]   seek_done;                  // and these have an interrupt waiting
    logic   [3:0]   became_ready;               // likewise after a reset
    logic   [3:0]   recalibrating;
    logic   [3:0]   seek_failed;
    logic   [3:0]   seek_head;
    logic   [7:0]   present_track   [0:3];
    logic   [7:0]   new_track       [0:3];
    logic   [6:0]   steps;
    logic   [$clog2(STEP_CLOCKS)-1:0]   step_timer;

    wire            step_time = (step_timer == STEP_CLOCKS - 1);

    // One drive at a time. ZM14 selects the drive that gets the pulses.
    wire    [1:0]   seek_unit = seeking[0] ? 2'd0 :
                                seeking[1] ? 2'd1 :
                                seeking[2] ? 2'd2 : 2'd3;
    wire    [1:0]   done_unit = seek_done[0] ? 2'd0 :
                                seek_done[1] ? 2'd1 :
                                seek_done[2] ? 2'd2 : 2'd3;
    wire    [1:0]   ready_unit = became_ready[0] ? 2'd0 :
                                 became_ready[1] ? 2'd1 :
                                 became_ready[2] ? 2'd2 : 2'd3;

    logic           reset_seen;                 // the interrupt after a reset is to come
    logic           ready_int;
    logic           result_int;

    assign  seek = (seeking != 4'd0) | (op == SENSE_DRIVE);

    assign  int_out = result_int | ready_int | (seek_done != 4'd0);


    //
    // What the processor reads
    //
    wire            rqm = (state == COMMAND) | (state == RESULT);
    wire            dio = (state == RESULT);
    wire            cb  = (state != COMMAND) | (count != 4'd0);

    logic   [7:0]   dma_data;

    always_ff @(posedge clock) begin
        if (dack)
            d_out <= dma_data;
        else if (cs_n)
            d_out <= 8'hFF;
        else if (a0)
            d_out <= (state == RESULT) ? result[55:48] : 8'hFF;
        else
            d_out <= {rqm, dio, 1'b0, cb, seeking};
    end


    //
    // The buffer. The data of a write and the filler of a format go in; a read takes it out.
    //
    logic           fill_write;
    assign  buffer_address = index[8:0];
    assign  buffer_write   = fill_write;

    assign  head   = hd;
    assign  sector = r;


    //
    // The controller
    //
    always_ff @(posedge clock) begin
        start      <= 1'b0;
        step       <= 1'b0;
        fill_write <= 1'b0;

        if (reset) begin
            state          <= COMMAND;
            count          <= 4'd0;
            drq            <= 1'b0;
            result_int     <= 1'b0;
            ready_int      <= 1'b0;
            reset_seen     <= 1'b1;
            became_ready   <= 4'd0;
            seeking        <= 4'd0;
            seek_done      <= 4'd0;
            recalibrating  <= 4'd0;
            seek_failed    <= 4'd0;
            seek_head      <= 4'd0;
            steps          <= 7'd0;
            step_timer     <= '0;
            direction      <= 1'b0;
            hd             <= 1'b0;
            us             <= 2'd0;
            r              <= 8'd1;
            write_sector   <= 1'b0;
            passing_sector <= 8'd1;
            index          <= 10'd0;
            for (int i = 0; i < 4; i++)
                present_track[i] <= 8'd0;
        end
        else begin
            //
            // Steps
            //
            step_timer <= step_time ? '0 : step_timer + 1'b1;

            if (step_time) begin
                if (reset_seen) begin
                    reset_seen   <= 1'b0;
                    became_ready <= 4'b1111;
                    ready_int    <= 1'b1;
                end

                if (seeking != 4'd0) begin
                    if (recalibrating[seek_unit]) begin
                        // Up to 77 steps, until the drive says that it is there
                        if (track0 | steps == 7'd77) begin
                            seeking[seek_unit]       <= 1'b0;
                            recalibrating[seek_unit] <= 1'b0;
                            seek_done[seek_unit]     <= 1'b1;
                            seek_failed[seek_unit]   <= ~track0;
                            present_track[seek_unit] <= 8'd0;
                            steps                    <= 7'd0;
                        end
                        else begin
                            step      <= 1'b1;
                            direction <= 1'b0;
                            steps     <= steps + 1'b1;
                        end
                    end
                    else if (present_track[seek_unit] == new_track[seek_unit]) begin
                        seeking[seek_unit]     <= 1'b0;
                        seek_done[seek_unit]   <= 1'b1;
                        seek_failed[seek_unit] <= 1'b0;
                    end
                    else if (present_track[seek_unit] < new_track[seek_unit]) begin
                        step                     <= 1'b1;
                        direction                <= 1'b1;
                        present_track[seek_unit] <= present_track[seek_unit] + 1'b1;
                    end
                    else begin
                        step                     <= 1'b1;
                        direction                <= 1'b0;
                        present_track[seek_unit] <= present_track[seek_unit] - 1'b1;
                    end
                end
            end

            //
            // Commands
            //
            case (state)
                COMMAND:
                    if (written) begin
                        if (count == 4'd0) begin
                            command <= data;
                            count   <= parameters(data[4:0]);
                            if (parameters(data[4:0]) == 4'd0)
                                state <= DECODE;
                        end
                        else begin
                            parameter_bytes[0] <= data;
                            for (int i = 1; i < 8; i++)
                                parameter_bytes[i] <= parameter_bytes[i-1];
                            count <= count - 1'b1;
                            if (count == 4'd1)
                                state <= DECODE;
                        end
                    end

                DECODE: begin
                    st0_code    <= 2'b00;
                    st1         <= 8'h00;
                    st2         <= 8'h00;
                    tc_seen     <= 1'b0;
                    last_sector <= 1'b0;
                    index       <= 10'd0;
                    state       <= COMMAND;

                    case (op)
                        READ_DATA, READ_DELETED, READ_TRACK, WRITE_DATA, WRITE_DELETED: begin
                            {hd, us} <= parameter_bytes[7][2:0];
                            c        <= parameter_bytes[6];
                            h        <= parameter_bytes[5];
                            r        <= (op == READ_TRACK) ? 8'd1 : parameter_bytes[4];
                            n        <= parameter_bytes[3];
                            eot      <= parameter_bytes[2];
                            state    <= CHECK;
                        end

                        FORMAT_TRACK: begin
                            {hd, us}    <= parameter_bytes[4][2:0];
                            n           <= parameter_bytes[3];
                            format_left <= parameter_bytes[2];
                            format_fill <= parameter_bytes[0];
                            c           <= 8'd0;
                            h           <= 8'd0;
                            r           <= 8'd1;
                            state       <= CHECK;
                        end

                        READ_ID: begin
                            {hd, us} <= parameter_bytes[0][2:0];
                            c        <= 8'd0;
                            h        <= 8'd0;
                            r        <= 8'd1;
                            n        <= 8'd2;
                            state    <= CHECK;
                        end

                        RECALIBRATE, SEEK: begin
                            if (op == SEEK) begin
                                new_track[parameter_bytes[1][1:0]]     <= parameter_bytes[0];
                                seek_head[parameter_bytes[1][1:0]]     <= parameter_bytes[1][2];
                                recalibrating[parameter_bytes[1][1:0]] <= 1'b0;
                                seeking[parameter_bytes[1][1:0]]       <= 1'b1;
                                seek_done[parameter_bytes[1][1:0]]     <= 1'b0;
                            end
                            else begin
                                seek_head[parameter_bytes[0][1:0]]     <= 1'b0;
                                recalibrating[parameter_bytes[0][1:0]] <= 1'b1;
                                seeking[parameter_bytes[0][1:0]]       <= 1'b1;
                                seek_done[parameter_bytes[0][1:0]]     <= 1'b0;
                            end
                            became_ready <= 4'd0;
                            ready_int    <= 1'b0;
                        end

                        SENSE_INTERRUPT: begin
                            state <= RESULT;
                            count <= 4'd2;
                            if (seek_done != 4'd0) begin
                                result[55:40] <= {1'b0, seek_failed[done_unit], 1'b1,
                                                  seek_failed[done_unit], 1'b0,
                                                  seek_head[done_unit], done_unit,
                                                  present_track[done_unit]};
                                seek_done[done_unit] <= 1'b0;
                            end
                            else if (became_ready != 4'd0) begin
                                result[55:40] <= {6'b110000, ready_unit,
                                                  present_track[ready_unit]};
                                became_ready[ready_unit] <= 1'b0;
                                ready_int                <= 1'b0;
                            end
                            else begin
                                result[55:48] <= 8'h80;
                                count         <= 4'd1;
                            end
                        end

                        SENSE_DRIVE: begin
                            // Two-sided (bit 3) shares a pin with write protect, and
                            // write protect is what the board gives it
                            {hd, us}      <= parameter_bytes[0][2:0];
                            result[55:48] <= {1'b0, write_protect, 1'b1, track0,
                                              write_protect, parameter_bytes[0][2:0]};
                            count         <= 4'd1;
                            state         <= RESULT;
                        end

                        SPECIFY: ;              // the times do not matter here

                        default: begin
                            result[55:48] <= 8'h80;
                            count         <= 4'd1;
                            state         <= RESULT;
                        end
                    endcase
                end

                // The drive may still be busy with a sector from before a reset, or with a
                // new card
                CHECK:
                    if (~busy) begin
                        state <= FINISH;
                        if (~mf | sectors == 8'd0) begin
                            st0_code <= 2'b01;
                            st1      <= ST1_MISSING_MARK;
                        end
                        else if (to_drive & write_protect) begin
                            st0_code <= 2'b01;
                            st1      <= ST1_NOT_WRITABLE;
                        end
                        else if (op == READ_ID) begin
                            c <= {1'b0, track};
                            h <= {7'd0, hd};
                            r <= (passing_sector > sectors) ? 8'd1 : passing_sector;
                            passing_sector <= (passing_sector >= sectors) ? 8'd1
                                                                         : passing_sector + 1'b1;
                        end
                        else if (n != 8'd2 | (~is_format & (c != {1'b0, track} | h != {7'd0, hd}
                                                            | r == 8'd0 | r > sectors))) begin
                            st0_code <= 2'b01;
                            st1      <= ST1_NO_DATA;
                            if (~is_format & c != {1'b0, track})
                                st2 <= ST2_WRONG_CYLINDER;
                        end
                        else if (is_format) begin
                            index        <= 10'd0;
                            fill_write   <= 1'b1;
                            buffer_wdata <= format_fill;
                            state        <= (format_left == 8'd0) ? FINISH : FILL;
                        end
                        else begin
                            index <= 10'd0;
                            state <= is_write ? PACE : READ_START;
                            pace  <= '0;
                        end
                    end

                FILL:
                    if (index == 10'd511) begin
                        index <= 10'd0;
                        pace  <= '0;
                        state <= PACE;
                    end
                    else begin
                        fill_write <= 1'b1;
                        index      <= index + 1'b1;
                    end

                READ_START: begin
                    write_sector <= 1'b0;
                    start        <= 1'b1;
                    state        <= READ_WAIT;
                end

                READ_WAIT:
                    if (done) begin
                        index <= 10'd0;
                        pace  <= '0;
                        if (error) begin
                            st0_code <= 2'b01;
                            st1      <= ST1_DATA_ERROR;
                            st2      <= ST2_DATA_ERROR;
                            state    <= FINISH;
                        end
                        else begin
                            if (op == READ_DELETED) begin
                                st2         <= ST2_CONTROL_MARK;
                                last_sector <= 1'b1;
                            end
                            state <= PACE;
                        end
                    end

                PACE:
                    if (pace == BYTE_CLOCKS - 1) begin
                        pace     <= '0;
                        dma_data <= buffer_rdata;
                        drq      <= 1'b1;
                        state    <= REQUEST;
                    end
                    else
                        pace <= pace + 1'b1;

                REQUEST:
                    if (dack) begin
                        drq   <= 1'b0;
                        state <= TRANSFER;
                        if (tc)
                            tc_seen <= 1'b1;
                    end

                // Waits for DACK and not for IOR or IOW, because a DMA verify has neither
                TRANSFER:
                    if (dack) begin
                        if (tc)
                            tc_seen <= 1'b1;
                    end
                    else begin
                        if (is_format)
                            case (index[1:0])
                                2'd0: c <= data;
                                2'd1: h <= data;
                                2'd2: r <= data;
                                2'd3: n <= data;
                            endcase
                        else if (is_write) begin
                            buffer_wdata <= data;
                            fill_write   <= 1'b1;
                        end
                        state <= PAD;
                    end

                PAD:                            // one byte is done, and the buffer has it now
                    if (index + 1'b1 == transfer_length)
                        state <= to_drive ? WRITE_START : NEXT_SECTOR;
                    else begin
                        index <= index + 1'b1;
                        if (~tc_seen)
                            state <= PACE;
                        else if (is_write) begin
                            buffer_wdata <= 8'h00;
                            fill_write   <= 1'b1;
                        end
                        else
                            state <= NEXT_SECTOR;
                    end

                WRITE_START:
                    if (is_format & (n != 8'd2 | c != {1'b0, track} | h != {7'd0, hd}
                                     | r == 8'd0 | r > sectors)) begin
                        st0_code <= 2'b01;
                        st1      <= ST1_NO_DATA;
                        state    <= FINISH;
                    end
                    else begin
                        write_sector <= 1'b1;
                        start        <= 1'b1;
                        state        <= WRITE_WAIT;
                    end

                WRITE_WAIT:
                    if (done) begin
                        if (error) begin
                            st0_code <= 2'b01;
                            st1      <= ST1_DATA_ERROR;
                            st2      <= ST2_DATA_ERROR;
                            state    <= FINISH;
                        end
                        else
                            state <= NEXT_SECTOR;
                    end

                NEXT_SECTOR: begin
                    index <= 10'd0;
                    pace  <= '0;
                    if (is_format) begin
                        format_left <= format_left - 1'b1;
                        state       <= (tc_seen | format_left == 8'd1) ? FINISH : PACE;
                    end
                    else begin
                        // The ID in the results is that of the next sector
                        if (r != eot) begin
                            r     <= r + 1'b1;
                            state <= CHECK;
                        end
                        else begin
                            r <= 8'd1;
                            if (mt & op != READ_TRACK)
                                h[0] <= ~h[0];
                            if (~mt | op == READ_TRACK | hd)
                                c <= c + 1'b1;
                            if (mt & op != READ_TRACK & ~hd & ~tc_seen & ~last_sector) begin
                                hd    <= 1'b1;
                                state <= CHECK;
                            end
                            else begin
                                state <= FINISH;
                                if (~tc_seen & ~last_sector) begin
                                    st0_code <= 2'b01;
                                    st1      <= ST1_END_OF_CYLINDER;
                                end
                            end
                        end
                        if (tc_seen | last_sector)
                            state <= FINISH;
                    end
                end

                FINISH: begin
                    result     <= {st0_code, 3'b000, hd, us, st1, st2, c, h, r, n};
                    count      <= 4'd7;
                    result_int <= 1'b1;
                    state      <= RESULT;
                end

                RESULT: begin
                    if (cpu_read)
                        result_int <= 1'b0;
                    if (read) begin
                        result <= {result[47:0], 8'h00};
                        count  <= count - 1'b1;
                        if (count == 4'd1)
                            state <= COMMAND;
                    end
                end

                default:
                    state <= COMMAND;
            endcase
        end
    end

endmodule

`default_nettype wire
