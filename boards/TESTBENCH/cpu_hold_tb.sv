//
// cpu_hold_tb
// Test of rtl/misc/spk286_native.sv: HOLD and HLDA with a program that uses XCHG
//
// XCHG with memory locks the bus. HOLD comes at random times and lasts for random times.
// HLDA must not fall before HOLD does, the CPU must stay off the bus until then, and HLDA
// must not come between the read and the write of an XCHG.
//

`default_nettype none
`timescale 1ns/1ps

module cpu_hold_tb;

    localparam logic [23:0] LOCKED = 24'h000400;
    localparam logic [23:0] FAILED = 24'h000402;

    logic           clock = 1'b0;
    logic           reset = 1'b1;
    logic           ready_n = 1'b1;
    logic           hold = 1'b0;
    logic   [15:0]  d_in = 16'h0000;
    wire    [23:0]  a;
    wire    [15:0]  d_out;
    wire            bhe_n, s1_n, s0_n, m_io, cod_inta_n, bus_oe, hlda, halted, shutdown;

    spk286_native dut (
        .clk(clock), .reset(reset), .timing_policy(2'd0),
        .a(a), .bhe_n(bhe_n), .s1_n(s1_n), .s0_n(s0_n), .m_io(m_io),
        .cod_inta_n(cod_inta_n), .bus_oe(bus_oe),
        .d_in(d_in), .d_out(d_out), .d_oe(), .lock_n(),
        .ready_n(ready_n), .hold(hold), .hlda(hlda), .intr(1'b0), .nmi(1'b0),
        .pereq(1'b0), .busy_n(1'b1), .error_n(1'b1), .peack_n(),
        .halted(halted), .shutdown(shutdown)
    );

    always #25 clock = ~clock;

    integer errors = 0;
    integer grants = 0;
    integer exchanges = 0;

    task automatic fail(input string message);
        errors = errors + 1;
        if (errors <= 10) $display("FAIL: %s at %0t", message, $time);
    endtask

    //
    // Memory, 64 KB that repeats
    //
    logic   [7:0]   memory [0:65535];

    // 0100: XOR AX,AX; MOV DS,AX
    // 0104: MOV AL,AH; XOR AL,1; XCHG AL,[0400h]; CMP AL,AH; JNE 0117; XOR AH,1; JMP 0104
    // 0117: MOV [0402h],AL; HLT
    localparam logic [7:0] PROGRAM [0:26] = '{
        8'h31, 8'hC0, 8'h8E, 8'hD8,
        8'h88, 8'hE0, 8'h34, 8'h01, 8'h86, 8'h06, 8'h00, 8'h04, 8'h38, 8'hE0,
        8'h75, 8'h07, 8'h80, 8'hF4, 8'h01, 8'hEB, 8'hEF, 8'h90, 8'h90,
        8'hA2, 8'h02, 8'h04, 8'hF4};

    initial begin
        for (int i = 0; i < 65536; i++) memory[i] = 8'h00;
        for (int i = 0; i < 27; i++) memory[16'h0100 + i] = PROGRAM[i];
        // FFFFF0: JMP 0000:0100
        memory[16'hFFF0] = 8'hEA;
        memory[16'hFFF2] = 8'h01;
    end

    //
    // Bus cycles with one wait state. The status is on the pins for two clocks
    //
    logic           in_cycle = 1'b0;
    logic           half_exchange = 1'b0;
    logic           is_write;
    logic   [23:0]  address;
    logic           high, low;
    integer         clocks;

    always @(negedge clock) begin
        ready_n <= 1'b1;
        if (reset)
            in_cycle <= 1'b0;
        else if (!in_cycle && bus_oe && !(s1_n && s0_n)) begin
            if (hlda) fail("CPU cycle during HLDA");
            in_cycle <= 1'b1;
            clocks   <= 0;
            is_write <= m_io && !cod_inta_n && !s0_n && s1_n;
            address  <= a;
            high     <= !bhe_n;
            low      <= !a[0];
            d_in     <= {memory[{a[15:1], 1'b1}], memory[{a[15:1], 1'b0}]};
        end else if (in_cycle) begin
            clocks <= clocks + 1;
            if (clocks == 3 || clocks == 4) ready_n <= 1'b0;
            if (clocks == 5) begin
                in_cycle <= 1'b0;
                if (is_write && high) memory[{address[15:1], 1'b1}] <= d_out[15:8];
                if (is_write && low)  memory[{address[15:1], 1'b0}] <= d_out[7:0];
                if (address == LOCKED) begin
                    half_exchange <= !is_write;
                    if (is_write) exchanges = exchanges + 1;
                end
                if (address == FAILED && is_write) fail("XCHG read a wrong value");
            end
        end
    end

    //
    // HOLD
    //
    logic           prev_hlda = 1'b0;
    integer         wait_clocks = 100;

    always @(negedge clock) if (!reset) begin
        prev_hlda <= hlda;
        if (hlda && !prev_hlda) begin
            grants = grants + 1;
            if (half_exchange) fail("HLDA inside an XCHG");
        end
        if (prev_hlda && !hlda && hold) fail("HLDA fell before HOLD");
        if (hold != hlda) begin             // HOLD changes only after the answer to the last change
            wait_clocks <= $urandom_range(2, 60);
        end else if (wait_clocks > 0)
            wait_clocks <= wait_clocks - 1;
        else begin
            hold <= !hold;
            wait_clocks <= $urandom_range(2, 60);
        end
    end

    initial begin
        repeat (40) @(negedge clock);
        reset = 1'b0;
        repeat (1_000_000) @(negedge clock);
        if (exchanges < 2000) fail("too few XCHG");
        if (grants < 5000) fail("too few HLDA");
        if (halted || shutdown) fail("CPU stopped");
        $display("%0d XCHG, %0d HLDA", exchanges, grants);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule

`default_nettype wire
