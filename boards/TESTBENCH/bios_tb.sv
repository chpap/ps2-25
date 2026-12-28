//
// Runs the real BIOS in nexys_a7_top and reports what it does: POST codes, the I/O
// ports it uses, and where it stops. It is a report, not a test.
//
// 33F5381 now gets through its first nine POST steps: ROM checksums, setup
// registers, clock/calendar, timer, DMA and page registers, and the refresh bit. In
// step 0Ah it waits for the 8042, which is not here yet. The checksums take 200 ms.
//
//   ./run_bios_tb.sh [milliseconds]
//

`timescale 1ns/1ps

module bios_tb;

    logic       clk100 = 1'b0;
    wire  [3:0] led;
    integer     limit_ms = 100;

    nexys_a7_top #(
        .PWR_GOOD_BITS  (6),
        .ROM_FILE       ("bios.mem"),
        .RAM_KB         (640)
    ) dut (
        .CLK100MHZ  (clk100),
        .CPU_RESETN (1'b1),
        .LED        (led),
        .CA(), .CB(), .CC(), .CD(), .CE(), .CF(), .CG(), .DP(), .AN(), .AUD_PWM(), .AUD_SD()
    );

    always #5 clk100 = ~clk100;

    wire clock = dut.clock;

    // Ports, counted by direction. Repeats of the last access are not printed.
    integer         port_count [0:1][0:1023];
    logic   [27:0]  last_access = '1;
    integer         repeats = 0;
    logic   [23:0]  fetch_a = '0;
    integer         lines = 0;

    initial
        for (int i = 0; i < 1024; i++) begin port_count[0][i] = 0; port_count[1][i] = 0; end

    task access(input logic is_read, input logic [15:0] port, input logic [7:0] data);
        port_count[is_read][port[9:0]]++;
        if ({is_read, port, data} === last_access[24:0]) repeats++;
        else begin
            if (repeats > 0 && lines < 400) $display("               ... %0d more times", repeats);
            repeats = 0;
            lines++;
            if (lines < 400 || (~is_read && port == 16'h0190))
                $display("%9.1f us  %s %04X %s %02X   near %06X", $realtime / 1000.0,
                         is_read ? "in " : "out", port, is_read ? "->" : "<-", data, fetch_a);
        end
        last_access = {3'b000, is_read, port, data};
    endtask

    wire    io_end = (dut.u_sb_cpu.cycle_end & dut.u_sb_cpu.in_tc) | (dut.u_sb_cpu.gap == 2'd3);

    always @(negedge clock) begin
        if (dut.ale & dut.u_sb_cpu.cod_inta_n & dut.u_sb_cpu.m_io) fetch_a = dut.u_sb_cpu.cpu_a;
        if (io_end & ~dut.u_sb_cpu.iorc_n) access(1'b1, dut.sa[15:0], dut.read_sd[7:0]);
        if (io_end & ~dut.u_sb_cpu.iowc_n) access(1'b0, dut.sa[15:0], dut.cpu_sd[7:0]);
    end

    initial begin
        void'($value$plusargs("ms=%d", limit_ms));
        for (int i = 0; i < limit_ms; i++) begin
            #1_000_000;
        end
        $display("%9.1f us  stopped here, last fetch %06X, POST code %02X, halted %b",
                 $realtime / 1000.0, fetch_a, dut.post_code, led[1]);
        for (int i = 0; i < 1024; i++)
            if (port_count[0][i] + port_count[1][i] > 0)
                $display("  port %03X: %0d writes, %0d reads", i, port_count[0][i], port_count[1][i]);
        $finish;
    end

endmodule
