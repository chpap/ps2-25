//
// An SD card in SPI mode, for the benches. It checks the commands that it gets, and answers
// the way the SD specification says. A bench may change data, inserted, byte_addressed and
// refuse_data as it likes, and call replace for another card.
//

`timescale 1ns/1ps

module sd_card #(
    parameter   int     BLOCKS = 10240
) (
    input   wire        power_n,
    input   wire        sck,
    input   wire        cs_n,
    input   wire        mosi,
    output  logic       miso
);

    logic   [7:0]   data [0:BLOCKS*512-1];
    bit             inserted = 1'b1;
    bit             byte_addressed = 1'b0;      // a card of 2 GB or less
    bit             refuse_data = 1'b0;
    int             errors = 0;
    int             reads = 0, writes = 0;

    byte unsigned   reply [$];
    byte unsigned   frame [0:5];
    int             frame_bytes = 0;
    bit             spi_mode = 1'b0, started = 1'b0, app = 1'b0;
    int             start_tries = 0;
    int             receive = -1;               // where the data of a write is in its block
    int             write_block = 0;

    initial miso = 1'b1;

    task check(input string what, input int got, input int expected);
        if (got !== expected) begin
            $display("FAIL: SD card: %s: %0h, expected %0h", what, got, expected);
            errors++;
        end
    endtask

    // Another card in the slot: it is not in SPI mode yet
    task replace;
        spi_mode = 0;
        started  = 0;
    endtask

    task load(input string name);
        int file, got;
        file = $fopen(name, "rb");
        if (file == 0) begin
            $display("FAIL: cannot open %s", name);
            errors++;
        end
        else begin
            got = $fread(data, file);
            $fclose(file);
        end
    endtask

    task card_command;
        int number, argument, block;
        number   = frame[0] & 8'h3F;
        argument = {frame[1], frame[2], frame[3], frame[4]};
        block    = byte_addressed ? argument / 512 : argument;
        reply.push_back(8'hFF);
        if (number == 0) begin
            check("CRC of CMD0", frame[5], 8'h95);
            spi_mode = 1; started = 0; start_tries = 0;
            reply.push_back(8'h01);
        end
        else if (!spi_mode) ;                   // a card in its own mode says nothing here
        else case (number)
            8: begin
                check("argument of CMD8", argument, 32'h1AA);
                check("CRC of CMD8", frame[5], 8'h87);
                reply = {reply, 8'h01, 8'h00, 8'h00, 8'h01, 8'hAA};
            end
            55: reply.push_back(started ? 8'h00 : 8'h01);
            41: begin
                check("CMD55 comes before ACMD41", app, 1);
                check("HCS", argument, 32'h40000000);
                started = (start_tries == 2);
                start_tries++;
                reply.push_back(started ? 8'h00 : 8'h01);
            end
            58: reply = {reply, 8'h00, byte_addressed ? 8'h80 : 8'hC0, 8'hFF, 8'h80, 8'h00};
            16: begin
                check("block size", argument, 512);
                reply.push_back(8'h00);
            end
            17: begin
                if (byte_addressed) check("byte address", argument % 512, 0);
                check("block is on the card", block >= 0 && block < BLOCKS, 1);
                reads++;
                reply = {reply, 8'h00, 8'hFF, 8'hFF, 8'hFE};
                for (int i = 0; i < 512; i++) reply.push_back(data[block*512 + i]);
                reply = {reply, 8'h12, 8'h34};
            end
            24: begin
                check("block is on the card", block >= 0 && block < BLOCKS, 1);
                writes++;
                write_block = block;
                receive = -2;
                reply.push_back(8'h00);
            end
            default: check("unknown command", number, -1);
        endcase
        app = (number == 55);
    endtask

    int             bits = 0;
    logic   [7:0]   in_byte, out_byte = 8'hFF;

    always @(posedge power_n) begin
        spi_mode = 0; started = 0;
        reply.delete();
    end

    always @(posedge cs_n) begin
        bits = 0; frame_bytes = 0; receive = -1;
        reply.delete();
        out_byte = 8'hFF;
        miso <= 1'b1;
    end

    always @(posedge sck) if (!cs_n && !power_n && inserted) begin
        in_byte = {in_byte[6:0], mosi};
        bits++;
        if (bits == 8) begin
            bits = 0;
            if (receive == -2) begin
                if (in_byte == 8'hFE) receive = 0;
            end
            else if (receive >= 0) begin
                if (receive < 512 && !refuse_data) data[write_block*512 + receive] = in_byte;
                receive++;
                if (receive == 514) begin
                    receive = -1;
                    reply = {reply, refuse_data ? 8'hED : 8'hE5};
                    for (int i = 0; i < 20; i++) reply.push_back(8'h00);
                end
            end
            else if (frame_bytes != 0 || in_byte[7:6] == 2'b01) begin
                frame[frame_bytes] = in_byte;
                frame_bytes++;
                if (frame_bytes == 6) begin
                    frame_bytes = 0;
                    card_command;
                end
            end
            out_byte = (reply.size() != 0) ? reply.pop_front() : 8'hFF;
        end
    end

    // The output changes 14 ns after the clock falls, the slowest that a card may be
    always @(negedge sck)
        miso <= #14 (cs_n || !inserted) ? 1'b1 : out_byte[7 - bits];

endmodule
