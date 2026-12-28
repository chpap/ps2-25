//
// The diskette part of sheet 3 with the two drives on an SD card: the ports, the commands
// of the controller, DMA, and what ends up on the card.
//
//   bash run_tests.sh diskette
//
// The bench stands in for the BIOS and the DMA controller. The delays of the card and of the
// heads are shortened. It comes from diskette_adapter_tb.sv of chpap/PCXT.
//

`timescale 1ns/1ps

module diskette_tb;

    logic           clock = 1'b0;
    logic           reset = 1'b1;
    always #25 clock = ~clock;

    // The bus
    logic   [9:0]   a = 10'h3FF;
    logic   [7:0]   d = 8'hFF;
    wire    [7:0]   d_out;
    wire            d_oe;
    logic           aen = 1'b0, ior_n = 1'b1, iow_n = 1'b1;
    logic           t_c = 1'b0, dack2_n = 1'b1;
    wire            drq2, irq6;
    logic           drive_b = 1'b1;

    wire    [1:0]   select_n, data_rate;
    wire            step_n, direction_n, head_1_n, write_protect_n, track_0_n, disk_change_n;
    wire    [6:0]   track;
    wire    [7:0]   sectors, sector, buffer_wdata, buffer_rdata;
    wire    [8:0]   buffer_address;
    wire            start, write_sector, busy, done, error, buffer_write, ready;
    wire            sd_power_n, sd_sck, sd_cs_n, sd_mosi, sd_miso;

    sb3 #(.BYTE_CLOCKS(20), .STEP_CLOCKS(200)) dut (
        .clock(clock), .reset(reset),
        .kybd_cs_n(1'b1), .sa(a), .aen(aen), .ior_n(ior_n), .iow_n(iow_n),
        .sd_in(d_oe ? d_out : d), .sd_out(d_out), .sd_oe(d_oe), .presence_detect(2'b00),
        .kb_clock_in(1'b1), .kb_clock_low(), .kb_data_in(1'b1), .kb_data_low(),
        .ms_clock_in(1'b1), .ms_clock_low(), .ms_data_in(1'b1), .ms_data_low(),
        .fdd_select_n(select_n), .fdd_step_n(step_n), .fdd_direction_n(direction_n),
        .fdd_head_1_n(head_1_n), .fdd_data_rate(data_rate), .fdd_track_0_n(track_0_n),
        .fdd_write_protect_n(write_protect_n), .fdd_disk_change_n(disk_change_n),
        .fdd_track(track), .fdd_sectors(sectors), .fdd_start(start),
        .fdd_write_sector(write_sector), .fdd_sector(sector), .fdd_busy(busy),
        .fdd_done(done), .fdd_error(error), .fdd_buffer_address(buffer_address),
        .fdd_buffer_wdata(buffer_wdata), .fdd_buffer_write(buffer_write),
        .fdd_buffer_rdata(buffer_rdata),
        .dack2_n(dack2_n), .tc(t_c), .diskette_drq(drq2), .diskette_irq(irq6),
        .kbc_reset_n(), .kbc_a20(), .keyboard_irq(), .mouse_irq()
    );

    sd_diskette #(.CLOCKS_PER_MS(100)) drives (
        .drive_b_installed  (drive_b),
        .drive_select_n     (select_n),
        .select_head_1_n    (head_1_n),
        .*
    );

    sd_card sd (.power_n(sd_power_n), .sck(sd_sck), .cs_n(sd_cs_n), .mosi(sd_mosi), .miso(sd_miso));

    int errors = 0;

    task check(input string what, input int got, input int expected);
        if (got !== expected) begin
            $display("FAIL: %s: %0h, expected %0h", what, got, expected);
            errors++;
        end
    endtask


    //
    // The diskettes
    //
    localparam  BLOCKS = 10240;
    localparam  A_START = 2048, B_START = 6144;

    function byte unsigned pattern(input int address);
        return 8'((address * 167) ^ (address >> 8) * 59 ^ (address >> 16) * 13);
    endfunction

    task make_card(input bit protect);
        string magic = "PCXTDISK";
        for (int i = 0; i < BLOCKS*512; i++) sd.data[i] = pattern(i);
        for (int i = 0; i < 8; i++) sd.data[i] = magic[i];
        sd.data[8] = 1;
        // Drive A: 1.44 MB. Drive B: 720 KB
        {sd.data[16], sd.data[17], sd.data[18], sd.data[19]} = {protect ? 8'd3 : 8'd1, 8'd80, 8'd2, 8'd18};
        {sd.data[20], sd.data[21], sd.data[22], sd.data[23]} = {8'(A_START), 8'(A_START >> 8), 16'd0};
        {sd.data[24], sd.data[25], sd.data[26], sd.data[27]} = {8'd1, 8'd80, 8'd2, 8'd9};
        {sd.data[28], sd.data[29], sd.data[30], sd.data[31]} = {8'(B_START), 8'(B_START >> 8), 16'd0};
    endtask

    function int block_a(input int c, input int h, input int r);
        return A_START + (c * 2 + h) * 18 + r - 1;
    endfunction


    //
    // Bus cycles, as the system board makes them
    //
    // One process does the cycles, and another one the commands with nine bytes. Verilator
    // copies a task into every place that calls it, and compiling that would take minutes.
    int     bus_port, bus_data;
    bit     bus_write;
    event   bus_go, bus_done;

    always @(bus_go) begin
        @(posedge clock) a <= 10'(bus_port);
        if (bus_write) d <= 8'(bus_data);
        repeat (5) @(posedge clock);
        if (bus_write) iow_n <= 1'b0;
        else           ior_n <= 1'b0;
        repeat (8) @(posedge clock);
        if (!bus_write) bus_data = d_oe ? int'(d_out) : -1;
        iow_n <= 1'b1; ior_n <= 1'b1;
        @(posedge clock) a <= 10'h3FF; d <= 8'hFF;
        repeat (20) @(posedge clock);
        -> bus_done;
    end

    task out(input int port, input int value);
        bus_port = port; bus_data = value; bus_write = 1;
        -> bus_go;
        @(bus_done);
    endtask

    task in(input int port, output int value);
        bus_port = port; bus_write = 0;
        -> bus_go;
        @(bus_done);
        value = bus_data;
    endtask

    localparam  TO_MEMORY = 1, FROM_MEMORY = 2, VERIFY = 0;

    logic   [7:0]   memory [0:18431];
    int             dma_mode = TO_MEMORY, dma_count = 0, dma_moved = 0;

    always @(posedge clock) if (drq2 && dma_count != 0) begin
        repeat (10) @(posedge clock);
        aen <= 1'b1; a <= 10'(dma_moved); dack2_n <= 1'b0;
        repeat (10) @(posedge clock);
        if (dma_mode == TO_MEMORY)   ior_n <= 1'b0;
        if (dma_mode == FROM_MEMORY) begin iow_n <= 1'b0; d <= memory[dma_moved]; end
        repeat (10) @(posedge clock);
        t_c <= (dma_count == 1);
        repeat (20) @(posedge clock);
        if (dma_mode == TO_MEMORY) memory[dma_moved] = d_oe ? d_out : 8'hxx;
        ior_n <= 1'b1; iow_n <= 1'b1; t_c <= 1'b0;
        dma_moved++; dma_count--;
        repeat (5) @(posedge clock);
        dack2_n <= 1'b1; aen <= 1'b0; a <= 10'h3FF; d <= 8'hFF;
        repeat (5) @(posedge clock);
    end


    //
    // The controller, as the BIOS uses it
    //
    int     result [0:6];
    int     results;

    int     send_data, send_msr;
    event   send_go, send_done, results_go, results_done;

    always @(send_go) begin
        for (int i = 0; i < 1000; i++) begin
            in('h3F4, send_msr);
            if ((send_msr & 'hC0) == 'h80) break;
        end
        check("ready for a command byte", send_msr & 'hC0, 'h80);
        out('h3F5, send_data);
        -> send_done;
    end

    task send(input int value);
        send_data = value;
        -> send_go;
        @(send_done);
    endtask

    task wait_int(input string what);
        for (int i = 0; i < 3000000 && !irq6; i++) @(posedge clock);
        check({what, ": IRQ6"}, irq6, 1);
    endtask

    int     results_msr;

    always @(results_go) begin
        results = 0;
        forever begin
            in('h3F4, results_msr);
            if ((results_msr & 'h10) == 0 || results == 7) break;
            check("result ready", results_msr & 'hC0, 'hC0);
            in('h3F5, result[results]);
            results++;
        end
        check("not busy after the results", results_msr & 'hD0, 'h80);
        -> results_done;
    end

    task get_results;
        -> results_go;
        @(results_done);
    endtask

    task sense_interrupt(input string what, input int st0, input int pcn);
        send('h08);
        get_results;
        check({what, ": ST0"}, result[0], st0);
        check({what, ": number of results"}, results, pcn < 0 ? 1 : 2);
        if (pcn >= 0) check({what, ": track"}, result[1], pcn);
    endtask

    task seek(input int unit, input int c);
        send('h0F); send(unit); send(c);
        wait_int("seek");
        sense_interrupt("seek", 'h20 | unit, c);
    endtask

    task recalibrate(input int unit);
        send('h07); send(unit);
        wait_int("recalibrate");
        sense_interrupt("recalibrate", 'h20 | unit, 0);
    endtask

    int     nine [0:8];
    string  nine_name;
    event   nine_go, nine_done;

    always @(nine_go) begin
        for (int i = 0; i < 9; i++) send(nine[i]);
        wait_int(nine_name);
        get_results;
        -> nine_done;
    end

    task transfer(input string what, input int command, input int unit,
                  input int c, input int h, input int r, input int eot,
                  input int mode, input int bytes, input int st0, input int st1, input int st2);
        dma_mode = mode; dma_count = bytes; dma_moved = 0;
        nine = '{command, unit | h << 2, c, h, r, 2, eot, 'h2A, 'hFF};
        nine_name = what;
        -> nine_go;
        @(nine_done);
        check({what, ": number of results"}, results, 7);
        check({what, ": INT is gone"}, irq6, 0);
        check({what, ": ST0"}, result[0], st0);
        check({what, ": ST1"}, result[1], st1);
        check({what, ": ST2"}, result[2], st2);
        dma_count = 0;
    endtask

    task next_id(input string what, input int c, input int h, input int r);
        check({what, ": next C"}, result[3], c);
        check({what, ": next H"}, result[4], h);
        check({what, ": next R"}, result[5], r);
        check({what, ": N"}, result[6], 2);
    endtask

    task compare(input string what, input int block, input int bytes);
        int wrong = 0;
        for (int i = 0; i < bytes; i++) if (memory[i] !== sd.data[block*512 + i]) wrong++;
        check({what, ": bytes that differ"}, wrong, 0);
        check({what, ": bytes moved"}, dma_moved, bytes);
    endtask

    task reset_controller(input int value);
        out('h3F2, value & ~4);
        out('h3F2, value | 4);
        wait_int("reset");
    endtask

    int value;

    initial begin
        make_card(0);
        repeat (20) @(posedge clock);
        reset = 1'b0;
        repeat (20) @(posedge clock);

        // Registers
        check("DRQ2 at the start", drq2, 0);
        check("IRQ6 at the start", irq6, 0);
        in('h3E4, value); check("3E4h is not here", value, -1);
        in('h3F8, value); check("3F8h is not here", value, -1);
        in('h3F2, value); check("3F2h cannot be read", value, -1);
        out('h3F2, 'h1C); check("drive A", select_n, 2'b10);
        in('h3F1, value); check("3F1h, drive A", value, 'h43);
        out('h3F2, 'h2D); check("drive B", select_n, 2'b01);
        in('h3F1, value); check("3F1h, drive B", value, 'h23);
        out('h3F2, 'h1D); check("drive B without its motor", select_n, 2'b11);
        in('h3F7, value); check("3F7h after a reset", value, 'h8A);
        out('h3F7, 'h04);
        in('h3F7, value); check("3F7h can be written", value, 'h8C);
        out('h3F7, 'h00);

        // Reset: the BIOS asks four times
        reset_controller('h1C);
        in('h3F0, value); check("3F0h, interrupt", value & 'hC0, 'h80);
        sense_interrupt("reset", 'hC0, 0);
        check("INT is gone after one", irq6, 0);
        sense_interrupt("reset", 'hC1, 0);
        sense_interrupt("reset", 'hC2, 0);
        sense_interrupt("reset", 'hC3, 0);
        sense_interrupt("nothing left", 'h80, -1);
        send('h03); send('hAF); send('h02);

        // Interrupts and DMA off
        out('h3F2, 'h10); out('h3F2, 'h14);
        repeat (2000) @(posedge clock);
        in('h3F0, value); check("interrupt waits", value & 'h80, 'h80);
        check("but IRQ6 does not come", irq6, 0);
        out('h3F2, 'h1C); check("until bit 3", irq6, 1);
        sense_interrupt("reset", 'hC0, 0);

        // The disk change signal, and heads
        for (int i = 0; i < 200000 && busy; i++) @(posedge clock);
        check("card is ready", ready, 1);
        in('h3F7, value); check("changed at power on", value, 'h08);
        recalibrate(0);
        in('h3F7, value); check("a recalibrate without a step", value, 'h08);
        in('h3F0, value); check("3F0h at track 0", value, 'h19);
        seek(0, 10);
        in('h3F0, value); check("3F0h after steps", value, 'h28);
        in('h3F7, value); check("not changed any more", value, 'h88);
        in('h3F0, value); check("and 3F7h clears the step", value, 'h08);
        seek(0, 79);
        check("the head is there", track, 79);
        send('h04); send(0); get_results; check("ST3 away from track 0", result[0], 'h20);
        seek(0, 60);
        recalibrate(0);
        check("and back", track, 0);
        send('h04); send(4); get_results; check("ST3 at track 0", result[0], 'h34);
        in('h3F0, value); check("3F0h, head 1", value, 'h31);

        // Reading 1.44 MB
        out('h3F7, 2);
        transfer("250 kbit/s", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        out('h3F7, 1);
        transfer("300 kbit/s", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        out('h3F7, 0);
        transfer("boot sector", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 0, 0, 0);
        compare("boot sector", A_START, 512);
        next_id("boot sector", 0, 0, 2);
        in('h3F1, value); check("3F1h after a read", value, 'h4B);
        in('h3F7, value);
        in('h3F1, value); check("3F1h after 3F7h", value, 'h43);
        seek(0, 79);
        transfer("both sides", 'hE6, 0, 79, 0, 1, 18, TO_MEMORY, 18432, 4, 0, 0);
        compare("both sides", block_a(79, 0, 1), 18432);
        next_id("both sides", 80, 0, 1);
        transfer("past the end", 'h66, 0, 79, 1, 18, 18, TO_MEMORY, 1024, 'h44, 'h80, 0);
        next_id("past the end", 80, 1, 1);
        transfer("part of a sector", 'hE6, 0, 79, 0, 15, 18, TO_MEMORY, 100, 0, 0, 0);
        compare("part of a sector", block_a(79, 0, 15), 100);
        transfer("verify", 'hE6, 0, 79, 1, 3, 18, VERIFY, 1024, 4, 0, 0);
        check("verify: bytes", dma_moved, 1024);
        next_id("verify", 79, 1, 5);
        transfer("sector 19", 'hE6, 0, 79, 0, 19, 19, TO_MEMORY, 512, 'h40, 'h04, 0);
        transfer("wrong track", 'hE6, 0, 5, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h04, 'h10);
        send('h4A); send(4); wait_int("read ID"); get_results;
        check("read ID: ST0", result[0], 4);
        check("read ID: C", result[3], 79);
        check("read ID: H", result[4], 1);
        send('h1F); get_results; check("unknown command", result[0], 'h80);

        // Writing
        seek(0, 47);
        in('h3F7, value);
        for (int i = 0; i < 1024; i++) memory[i] = 8'(i * 7 + (i >> 8) + 3);
        transfer("write", 'hC5, 0, 47, 1, 4, 18, FROM_MEMORY, 1024, 4, 0, 0);
        compare("write", block_a(47, 1, 4), 1024);
        next_id("write", 47, 1, 6);
        in('h3F1, value); check("3F1h after a write", value, 'h57);
        check("the sector before", sd.data[block_a(47, 1, 4)*512 - 1],
                                   pattern(block_a(47, 1, 4)*512 - 1));
        check("the sector after", sd.data[block_a(47, 1, 6)*512], pattern(block_a(47, 1, 6)*512));
        transfer("read it back", 'hE6, 0, 47, 1, 4, 18, TO_MEMORY, 1024, 4, 0, 0);
        compare("read it back", block_a(47, 1, 4), 1024);
        transfer("short write", 'hC5, 0, 47, 0, 2, 18, FROM_MEMORY, 10, 0, 0, 0);
        check("short write: last byte", sd.data[block_a(47, 0, 2)*512 + 9], memory[9]);
        check("short write: zeros", sd.data[block_a(47, 0, 2)*512 + 10], 0);
        check("short write: end", sd.data[block_a(47, 0, 2)*512 + 511], 0);

        // Formatting 18 sectors
        for (int i = 0; i < 18; i++)
            {memory[i*4], memory[i*4+1], memory[i*4+2], memory[i*4+3]} =
                {8'd47, 8'd0, 8'(i + 1), 8'd2};
        dma_mode = FROM_MEMORY; dma_count = 4096; dma_moved = 0;
        send('h4D); send(0); send(2); send(18); send('h65); send('hF6);
        wait_int("format"); get_results;
        check("format: ST0", result[0], 0);
        check("format: bytes of DMA", dma_moved, 72);
        dma_count = 0;
        value = 0;
        for (int i = 0; i < 18*512; i++) if (sd.data[block_a(47, 0, 1)*512 + i] !== 8'hF6) value++;
        check("format: bytes that differ", value, 0);
        check("format: the other side", sd.data[block_a(47, 1, 1)*512],
                                        pattern(block_a(47, 1, 1)*512));

        // Drive B holds 720 KB, and has its own head and its own disk change signal
        out('h3F2, 'h2D);
        in('h3F7, value); check("changed, drive B", value, 'h08);
        recalibrate(1);
        seek(1, 72);
        in('h3F7, value); check("not changed, drive B", value, 'h88);
        transfer("500 kbit/s", 'hE6, 1, 72, 0, 8, 9, TO_MEMORY, 512, 'h41, 'h01, 0);
        out('h3F7, 2);
        transfer("drive B", 'hE6, 1, 72, 1, 8, 9, TO_MEMORY, 512, 5, 0, 0);
        compare("drive B", B_START + 145*9 + 7, 512);
        out('h3F2, 'h1C);
        out('h3F7, 0);
        check("the head of drive A stays", track, 47);

        // No drive B
        drive_b = 0;
        out('h3F2, 'h2D);
        send('h07); send(1); wait_int("no drive B");
        sense_interrupt("no drive B", 'h71, 0);
        drive_b = 1;
        out('h3F2, 'h1C);

        // A reset in the middle of a read
        dma_count = 0;
        send('hE6); send(0); send(47); send(0); send(1); send(2); send(18); send('h2A); send('hFF);
        repeat (2000) @(posedge clock);
        reset_controller('h1C);
        sense_interrupt("reset", 'hC0, 0);
        recalibrate(0);
        transfer("after a reset", 'hE6, 0, 0, 0, 3, 18, TO_MEMORY, 512, 0, 0, 0);
        compare("after a reset", block_a(0, 0, 3), 512);

        // No motor, no drive
        out('h3F2, 'h0C);
        send('h07); send(0); wait_int("no motor");
        sense_interrupt("no motor", 'h70, 0);
        transfer("no motor", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        out('h3F2, 'h1C);

        // The card refuses the data
        sd.refuse_data = 1;
        transfer("card error", 'hC5, 0, 0, 0, 1, 18, FROM_MEMORY, 512, 'h40, 'h20, 'h20);
        sd.refuse_data = 0;
        transfer("after the error", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 0, 0, 0);
        compare("after the error", A_START, 512);
        seek(0, 1); recalibrate(0);

        // Another card, write-protected, of the kind that counts in bytes
        make_card(1);
        sd.byte_addressed = 1; sd.replace;
        transfer("changed card", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h20, 'h20);
        in('h3F7, value); check("the change shows", value & 'h80, 0);
        transfer("changed card, again", 'hE6, 0, 0, 1, 2, 18, TO_MEMORY, 512, 4, 0, 0);
        compare("changed card", block_a(0, 1, 2), 512);
        in('h3F7, value); check("until a step", value & 'h80, 0);
        seek(0, 1);
        in('h3F7, value); check("and then not", value & 'h80, 'h80);
        recalibrate(0);
        transfer("protected", 'hC5, 0, 0, 0, 1, 18, FROM_MEMORY, 512, 'h40, 'h02, 0);
        send('h04); send(0); get_results; check("ST3 protected", result[0], 'h78);
        in('h3F0, value); check("3F0h protected", value & 'h02, 'h02);

        // No card. The second access must not wait for ever
        sd.inserted = 0;
        transfer("no card", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h20, 'h20);
        transfer("no card, again", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        check("not ready", ready, 0);
        seek(0, 1);
        in('h3F7, value); check("a step without a diskette", value & 'h80, 0);
        sd.inserted = 1; sd.replace;
        repeat (400000) @(posedge clock);
        check("ready again by itself", ready, 1);

        errors += sd.errors;
        if (errors == 0) $display("RESULT: PASS (%0d reads and %0d writes of the card)", sd.reads, sd.writes);
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    initial begin
        #1s;
        $display("FAIL: timeout");
        $display("RESULT: FAIL");
        $finish;
    end

endmodule
