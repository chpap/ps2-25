//
// sd_diskette
// TWO DISKETTE DRIVES THAT READ AND WRITE DISKETTE IMAGES ON AN SD CARD
//
// This takes the place of the 3 1/2-inch drives A and B on J12 of sheet 3 (sb3.sv). It uses
// the SD card in SPI mode, one 512-byte block for each diskette sector. What the machine
// writes goes to the card at once. It comes from chpap/PCXT, with these changes:
// disk_change_n, data_rate, drive_b_installed, and the times for 20 MHz.
//
// The card
//   scripts/make_sd_image.sh makes it, in the layout of PCXT. It has no file system.
//   Block 0 describes the two diskettes, and the images are at the blocks it gives:
//
//     byte 0 to 7      "PCXTDISK"
//     byte 8           1, the version of this layout
//     byte 16 to 23    drive A
//     byte 24 to 31    drive B
//
//   Each drive has:
//
//     byte 0           bit 0: there is a diskette. Bit 1: it is write-protected
//     byte 1           tracks on a side
//     byte 2           sides
//     byte 3           sectors on a track
//     byte 4 to 7      first block of the image, low byte first
//
//   An image holds the sectors in the usual order: track 0 side 0, track 0 side 1,
//   track 1 side 0, and so on.
//
// Data rate
//   A diskette with up to 11 sectors on a track (720 KB) can be read at 250 kbit/s only, and
//   one with more (1.44 MB) at 500 kbit/s only. At the wrong rate it looks unformatted, and
//   that is how the BIOS finds out which one it is.
//
// Changing the card
//   When a transfer fails, the card is switched off and on and started again. Until that
//   works, it is tried again every half a second. So a new card can go in while the
//   machine runs: the first access after that fails or waits. disk_change_n then stays low
//   until a step of the head with a diskette in the drive, as on a real one, so that DOS
//   reads the directory again.
//
// Drive interface
//   The cable has the drawing's signals for selecting, stepping and sensing, active low.
//   Whole sectors take the place of the read and write data: see upd765.sv. There is one
//   buffer for both drives, and the head positions are kept here. busy also covers the
//   start of the card, which takes at most about a second.
//
// SPI
//   312 kHz while the card starts, and 5 MHz after that, from clock at 20 MHz. The card
//   changes its output at the falling edge of sd_sck and it is read at the rising one,
//   100 ns later, so the delays of the pins do not matter. CRCs are not checked.
//   SD, SDHC and SDXC cards work. MMC cards do not.
//
// clock is 20 MHz, and all inputs but sd_miso must be synchronous to it. reset is the
// FPGA's own and not the machine's, so that CPU RESET does not cut a write short.
//
// Bench: boards/TESTBENCH/diskette_tb.sv
//

`default_nettype none

module sd_diskette #(
    parameter   int             CLOCKS_PER_MS = 20000   // the bench shortens it
) (
    input   wire            clock,
    input   wire            reset,

    input   wire            drive_b_installed,

    // Cable. ZM14 selects a drive only while its motor is on
    input   wire    [1:0]   drive_select_n,     // drives B and A
    input   wire            step_n,             // low for one clock for each step
    input   wire            direction_n,        // 0 = away from track 0
    input   wire            select_head_1_n,
    output  logic           track_0_n,
    output  logic           write_protect_n,
    output  logic           disk_change_n,
    input   wire    [1:0]   data_rate,          // 00 = 500, 10 = 250 kbit/s

    // Sectors, in place of the read and write data on the cable
    output  logic   [6:0]   track,
    output  logic   [7:0]   sectors,
    input   wire            start,
    input   wire            write_sector,
    input   wire    [7:0]   sector,
    output  logic           busy,
    output  logic           done,
    output  logic           error,
    input   wire    [8:0]   buffer_address,
    input   wire    [7:0]   buffer_wdata,
    input   wire            buffer_write,
    output  logic   [7:0]   buffer_rdata,

    output  logic           ready,              // a card with diskettes is in the slot

    // SD card
    output  logic           sd_power_n,
    output  logic           sd_sck,
    output  logic           sd_cs_n,
    output  logic           sd_mosi,
    input   wire            sd_miso
);

    //
    // The diskettes, from block 0 of the card
    //
    logic   [63:0]  diskette [0:1];             // the eight bytes, the first at the left

    wire            unit      = ~drive_select_n[1];
    wire            selected  = unit ? drive_b_installed : ~drive_select_n[0];
    wire            head      = ~select_head_1_n;
    wire    [63:0]  current   = diskette[unit];

    wire            present   = current[56];
    wire            protect   = current[57];
    wire    [6:0]   tracks    = current[54:48];
    wire    [1:0]   sides     = current[41:40];
    wire    [5:0]   per_track = current[37:32];
    wire    [31:0]  first_block = {current[7:0], current[15:8], current[23:16], current[31:24]};


    //
    // The heads. A real drive stops at a track a little after the last one
    //
    localparam  logic   [6:0]   LAST_POSITION = 7'd82;

    logic   [6:0]   position [0:1];

    always_ff @(posedge clock) begin
        if (reset) begin
            position[0] <= 7'd0;
            position[1] <= 7'd0;
        end
        else if (~step_n & selected) begin
            if (~direction_n & position[unit] != LAST_POSITION)
                position[unit] <= position[unit] + 1'b1;
            if (direction_n & position[unit] != 7'd0)
                position[unit] <= position[unit] - 1'b1;
        end
    end

    wire            medium_in = ready & present;
    wire            rate_good = (data_rate == ((per_track > 6'd11) ? 2'b00 : 2'b10));

    assign  track           = position[unit];
    assign  track_0_n       = ~(selected & (track == 7'd0));
    assign  write_protect_n = ~(selected & medium_in & protect);
    assign  sectors         = (selected & medium_in & rate_good & track < tracks
                                & {1'b0, head} < sides) ? {2'b00, per_track} : 8'd0;

    // A drive says that its diskette was changed until it has one and gets a step
    logic   [1:0]   changed;

    always_ff @(posedge clock) begin
        if (reset | ~ready)
            changed <= 2'b11;
        else if (~step_n & selected & medium_in)
            changed[unit] <= 1'b0;
    end

    assign  disk_change_n   = ~(selected & changed[unit]);


    //
    // One sector
    //
    logic           card_write;                 // the buffer's port, while busy
    logic   [8:0]   card_address;
    logic   [7:0]   card_wdata;

    logic   [7:0]   buffer [0:511];

    wire    [8:0]   ram_address = busy ? card_address : buffer_address;
    wire    [7:0]   ram_wdata   = busy ? card_wdata   : buffer_wdata;
    wire            ram_write   = busy ? card_write   : buffer_write;

    always_ff @(posedge clock) begin
        if (ram_write)
            buffer[ram_address] <= ram_wdata;
        buffer_rdata <= buffer[ram_address];
    end


    //
    // SPI, mode 0: one byte at a time, high bit first
    //
    logic           go;                         // one clock: send tx
    logic   [7:0]   tx;
    logic   [7:0]   rx;
    logic           fast;
    logic   [3:0]   edges_left;                 // edges of sd_sck to go, less one
    logic           sending;
    logic   [5:0]   sck_timer;
    logic   [7:0]   shift;

    wire            sck_edge = (sck_timer == (fast ? 6'd1 : 6'd31));

    always_ff @(posedge clock) begin
        if (reset) begin
            sending    <= 1'b0;
            sd_sck     <= 1'b0;
            sck_timer  <= 6'd0;
            edges_left <= 4'd0;
            shift      <= 8'hFF;
            rx         <= 8'hFF;
        end
        else if (go) begin
            sending    <= 1'b1;
            sck_timer  <= 6'd0;
            edges_left <= 4'd15;
            shift      <= tx;
        end
        else if (sending) begin
            sck_timer <= sck_edge ? 6'd0 : sck_timer + 1'b1;
            if (sck_edge) begin
                sd_sck     <= ~sd_sck;
                edges_left <= edges_left - 1'b1;
                if (~sd_sck)
                    rx <= {rx[6:0], sd_miso};
                else
                    shift <= {shift[6:0], 1'b1};
                if (edges_left == 4'd0)
                    sending <= 1'b0;
            end
        end
    end

    // While the card is off, nothing may feed it through its data pins
    assign  sd_mosi = shift[7] & ~sd_power_n;

    logic           cs_n;
    assign  sd_cs_n = cs_n & ~sd_power_n;


    //
    // The card
    //
    typedef enum logic [4:0] {
        POWER_OFF,
        POWER_ON,
        WAKE,               // 80 clocks without CS
        COMMAND,            // send a command
        RESPONSE,           // wait for its first response byte, then go to after
        IDLE_DONE,          // CMD0
        VERSION_DONE,       // CMD8
        VERSION_CHECK,
        START_PREFIX,       // CMD55, which goes before
        START_CARD,         // ACMD41
        START_DONE,
        SIZE_DONE,          // CMD58
        SIZE_CHECK,
        BLOCK_READ,         // CMD17
        READ_DATA,
        BLOCK_WRITE,        // CMD24
        WRITE_DATA,
        WRITE_BUSY,
        CLOSE,              // eight more clocks, which let the card finish
        IDLE,
        LOCATE,
        FAILED
    } state_t;

    localparam  logic   [5:0]   GO_IDLE     = 6'd0,
                                IF_COND     = 6'd8,
                                BLOCK_SIZE  = 6'd16,
                                READ_BLOCK  = 6'd17,
                                WRITE_BLOCK = 6'd24,
                                OP_COND     = 6'd41,
                                APP_COMMAND = 6'd55,
                                READ_OCR    = 6'd58;

    localparam  logic   [63:0]  MAGIC = "PCXTDISK";

    state_t         state;
    state_t         after;
    logic   [9:0]   count;
    logic   [5:0]   command;
    logic   [31:0]  argument;
    logic   [7:0]   status;                     // the first response byte. FF: none came
    logic           new_kind;                   // the card knows CMD8
    logic           by_block;                   // SDHC and SDXC count in blocks, SD in bytes
    logic           header;                     // reading block 0
    logic           header_good;
    logic           token_seen;
    logic   [31:0]  block;
    logic           request;                    // the controller waits for done
    logic           writing;
    logic   [7:0]   request_sector;

    // The time in the present state, in ms
    logic   [$clog2(CLOCKS_PER_MS)-1:0] ms_timer;
    logic   [9:0]   ms;
    wire            ms_end = (ms_timer == CLOCKS_PER_MS - 1);

    wire            spi_free = ~go & ~sending;

    // The command's bytes. The first one goes out without CS, to separate the commands.
    // Only CMD0 and CMD8 need a right CRC, and their arguments never change
    logic   [7:0]   command_byte;

    always_comb begin
        case (count[2:0])
            3'd1:    command_byte = {2'b01, command};
            3'd2:    command_byte = argument[31:24];
            3'd3:    command_byte = argument[23:16];
            3'd4:    command_byte = argument[15:8];
            3'd5:    command_byte = argument[7:0];
            3'd6:    command_byte = (command == GO_IDLE) ? 8'h95 :
                                    (command == IF_COND) ? 8'h87 : 8'hFF;
            default: command_byte = 8'hFF;
        endcase
    end

    // Where a sector is. sector counts from 1
    logic   [7:0]   side_number;                // tracks of one side before this one
    logic   [13:0]  sector_number;

    always_ff @(posedge clock) begin
        side_number   <= sides[1] ? {track, head} : {1'b0, track};
        sector_number <= side_number * per_track + {6'd0, request_sector} - 1'b1;
        block         <= first_block + {18'd0, sector_number};
    end

    wire            header_byte_good =
                        (count >= 10'd8 || rx == MAGIC[8*(7-count[2:0]) +: 8])
                        && (count != 10'd8 || rx == 8'd1);

    task automatic send(input logic [7:0] value);
        tx <= value;
        go <= 1'b1;
    endtask

    task automatic run(input logic [5:0] number, input logic [31:0] value, input state_t next);
        command  <= number;
        argument <= value;
        after    <= next;
        count    <= 10'd0;
        state    <= COMMAND;
    endtask

    assign  busy = (state != IDLE);

    always_ff @(posedge clock) begin
        go         <= 1'b0;
        card_write <= 1'b0;
        done       <= 1'b0;

        if (ms_end) begin
            ms_timer <= '0;
            ms       <= ms + 1'b1;
        end
        else
            ms_timer <= ms_timer + 1'b1;

        if (reset) begin
            state      <= POWER_OFF;
            sd_power_n <= 1'b1;
            cs_n       <= 1'b1;
            fast       <= 1'b0;
            ready      <= 1'b0;
            request    <= 1'b0;
            writing    <= 1'b0;
            header     <= 1'b0;
            error      <= 1'b0;
            count      <= 10'd0;
            ms_timer   <= '0;
            ms         <= 10'd0;
        end
        else if (state == IDLE) begin
            if (start & ready) begin
                request        <= 1'b1;
                writing        <= write_sector;
                request_sector <= sector;
                count          <= 10'd0;
                state          <= LOCATE;
            end
            else if (start) begin
                done  <= 1'b1;
                error <= 1'b1;
            end
            else if (~ready & ms == 10'd500) begin
                ms       <= 10'd0;
                ms_timer <= '0;
                state    <= POWER_OFF;
            end
        end
        else if (state == LOCATE) begin         // the calculation above takes three clocks
            count <= count + 1'b1;
            if (count == 10'd3)
                run(writing ? WRITE_BLOCK : READ_BLOCK, by_block ? block : {block[22:0], 9'd0},
                    writing ? BLOCK_WRITE : BLOCK_READ);
        end
        else if (state == FAILED) begin
            // Ends in IDLE for the controller's sake, which then starts the card again
            ready <= 1'b0;
            cs_n  <= 1'b1;
            done  <= request;
            error <= 1'b1;
            request  <= 1'b0;
            header   <= 1'b0;
            ms       <= request ? 10'd500 : 10'd0;
            ms_timer <= '0;
            state    <= IDLE;
        end
        else if (spi_free)                      // rx is the answer to the last send
            case (state)
                POWER_OFF: begin
                    sd_power_n <= 1'b1;
                    cs_n       <= 1'b1;
                    fast       <= 1'b0;
                    if (ms == 10'd50) begin
                        sd_power_n <= 1'b0;
                        ms         <= 10'd0;
                        state      <= POWER_ON;
                    end
                end

                POWER_ON:
                    if (ms == 10'd10) begin
                        count <= 10'd0;
                        state <= WAKE;
                    end

                WAKE: begin
                    send(8'hFF);
                    count <= count + 1'b1;
                    if (count == 10'd9)
                        run(GO_IDLE, 32'd0, IDLE_DONE);
                end

                COMMAND: begin
                    cs_n  <= (count == 10'd0);
                    send(command_byte);
                    count <= count + 1'b1;
                    if (count == 10'd6) begin
                        count <= 10'd0;
                        state <= RESPONSE;
                    end
                end

                RESPONSE:                       // the first rx is from the command itself
                    if (count != 10'd0 & ~rx[7] | count == 10'd17) begin
                        status <= rx;
                        count  <= 10'd0;
                        ms     <= (after == START_DONE | after == START_CARD) ? ms : 10'd0;
                        state  <= after;
                    end
                    else begin
                        send(8'hFF);
                        count <= count + 1'b1;
                    end

                IDLE_DONE:
                    if (status == 8'h01)
                        run(IF_COND, 32'h000001AA, VERSION_DONE);
                    else
                        state <= FAILED;

                VERSION_DONE: begin
                    ms <= 10'd0;                // the card has a second to start
                    if (status[7])
                        state <= FAILED;
                    else if (status[2]) begin   // illegal command: an old card
                        new_kind <= 1'b0;
                        state    <= START_PREFIX;
                    end
                    else begin
                        new_kind <= 1'b1;
                        send(8'hFF);
                        state    <= VERSION_CHECK;
                    end
                end

                VERSION_CHECK:                  // four bytes, and the last one is AA
                    if (count != 10'd3) begin
                        send(8'hFF);
                        count <= count + 1'b1;
                    end
                    else
                        state <= (rx == 8'hAA) ? START_PREFIX : FAILED;

                START_PREFIX:
                    run(APP_COMMAND, 32'd0, START_CARD);

                START_CARD:
                    run(OP_COND, {1'b0, new_kind, 30'd0}, START_DONE);

                START_DONE:
                    if (status == 8'h00)
                        run(READ_OCR, 32'd0, SIZE_DONE);
                    else if (status == 8'h01 & ms < 10'd1000)
                        state <= START_PREFIX;
                    else
                        state <= FAILED;

                SIZE_DONE:
                    if (status != 8'h00)
                        state <= FAILED;
                    else begin
                        send(8'hFF);
                        state <= SIZE_CHECK;
                    end

                SIZE_CHECK: begin               // four bytes. Bit 6 of the first one counts
                    if (count == 10'd0)
                        by_block <= rx[6] & new_kind;
                    if (count != 10'd3) begin
                        send(8'hFF);
                        count <= count + 1'b1;
                    end
                    else begin
                        fast        <= 1'b1;
                        header      <= 1'b1;
                        header_good <= 1'b1;
                        // An SD card with its size in bytes needs to know the block size.
                        // The others do not mind
                        run(BLOCK_SIZE, 32'd512, BLOCK_READ);
                    end
                end

                BLOCK_READ:
                    if (status != 8'h00)
                        state <= FAILED;
                    else if (command == BLOCK_SIZE)
                        run(READ_BLOCK, 32'd0, BLOCK_READ);
                    else begin
                        send(8'hFF);
                        token_seen <= 1'b0;
                        ms         <= 10'd0;
                        state      <= READ_DATA;
                    end

                READ_DATA:
                    if (~token_seen) begin
                        if (rx == 8'hFE) begin
                            token_seen <= 1'b1;
                            send(8'hFF);
                        end
                        else if (rx != 8'hFF | ms == 10'd300)
                            state <= FAILED;
                        else
                            send(8'hFF);
                    end
                    else begin                  // 512 bytes and two of CRC
                        if (count < 10'd512 & ~header) begin
                            card_address <= count[8:0];
                            card_wdata   <= rx;
                            card_write   <= 1'b1;
                        end
                        if (header) begin
                            if (~header_byte_good)
                                header_good <= 1'b0;
                            if (count[9:3] == 7'd2)
                                diskette[0] <= {diskette[0][55:0], rx};
                            if (count[9:3] == 7'd3)
                                diskette[1] <= {diskette[1][55:0], rx};
                        end
                        count <= count + 1'b1;
                        if (count == 10'd513)
                            state <= CLOSE;
                        else
                            send(8'hFF);
                    end

                BLOCK_WRITE:
                    if (status != 8'h00)
                        state <= FAILED;
                    else begin
                        // One byte of nothing, the token, 512 bytes and two of CRC
                        send(count == 10'd1 ? 8'hFE : 8'hFF);
                        card_address <= 9'd0;
                        count        <= count + 1'b1;
                        if (count == 10'd1) begin
                            count <= 10'd0;
                            state <= WRITE_DATA;
                        end
                    end

                WRITE_DATA: begin               // buffer_rdata is ready long before spi_free
                    send(count < 10'd512 ? buffer_rdata : 8'hFF);
                    card_address <= card_address + 1'b1;
                    count        <= count + 1'b1;
                    if (count == 10'd514) begin     // the last send gets the card's answer
                        ms         <= 10'd0;
                        token_seen <= 1'b0;
                        state      <= WRITE_BUSY;
                    end
                end

                WRITE_BUSY: begin               // the card holds its output low
                    token_seen <= 1'b1;
                    if (~token_seen & rx[4:0] != 5'b00101)
                        state <= FAILED;
                    else if (token_seen & rx == 8'hFF)
                        state <= CLOSE;
                    else if (ms == 10'd700)
                        state <= FAILED;
                    else
                        send(8'hFF);
                end

                CLOSE: begin
                    cs_n <= 1'b1;
                    send(8'hFF);
                    if (header) begin
                        header <= 1'b0;
                        ready  <= header_good;
                        ms     <= 10'd0;
                    end
                    done    <= request;
                    error   <= 1'b0;
                    request <= 1'b0;
                    state   <= IDLE;
                end

                default:
                    state <= FAILED;
            endcase
    end

endmodule

`default_nettype wire
