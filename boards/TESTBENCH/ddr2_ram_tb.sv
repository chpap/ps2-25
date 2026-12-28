//
// ddr2_ram regression: random bus cycles over addresses that share cache lines, with
// the MIG stand-in, against a plain memory.
//
//   ./run_tests.sh ddr2_ram
//

`timescale 1ns/1ps

module ddr2_ram_tb;

    logic           clock = 1'b0;
    logic           clock_200 = 1'b0;
    logic           cs_n = 1'b1;
    logic   [22:0]  a = '0;
    logic   [1:0]   be_n = 2'b11;
    logic           rd_n = 1'b1;
    logic           wr_n = 1'b1;
    logic   [15:0]  d_in = '0;
    wire    [15:0]  d_out;
    wire            ready;

    wire            ui_clk, ui_reset, app_en, app_rdy, app_wdf_wren, app_wdf_end, app_wdf_rdy, app_rd_data_valid;
    wire    [26:0]  app_addr;
    wire    [2:0]   app_cmd;
    wire    [127:0] app_wdf_data, app_rd_data;
    wire    [15:0]  app_wdf_mask;
    wire            calibrated;

    ddr2_ram dut (.*);

    mig_ddr2 mig (
        .ddr2_dq(), .ddr2_dqs_p(), .ddr2_dqs_n(), .ddr2_addr(), .ddr2_ba(), .ddr2_ras_n(), .ddr2_cas_n(),
        .ddr2_we_n(), .ddr2_ck_p(), .ddr2_ck_n(), .ddr2_cke(), .ddr2_cs_n(), .ddr2_dm(), .ddr2_odt(),
        .sys_clk_i(clock_200), .sys_rst(1'b1), .init_calib_complete(calibrated),
        .ui_clk_sync_rst(ui_reset), .app_rd_data_end(),
        .app_sr_req(1'b0), .app_ref_req(1'b0), .app_zq_req(1'b0),
        .app_sr_active(), .app_ref_ack(), .app_zq_ack(), .*
    );

    always #25   clock = ~clock;
    always #2.5  clock_200 = ~clock_200;

    integer         errors = 0;
    integer         hits = 0, reads = 0;
    logic   [15:0]  model [logic [21:0]];
    logic   [22:0]  address;
    logic   [15:0]  value, want;
    logic   [1:0]   lanes;
    integer         clocks;

    initial begin
        wait (calibrated);
        for (int n = 0; n < 60000; n++) begin
            // 4 tags, 8 lines, all words. A little of it is far away
            address = {9'($urandom_range(3)), 2'b00, 5'($urandom_range(7)), 7'($urandom)};
            address = {address[22:14], address[13:12], 2'd0, address[9:7], address[6:1], 1'b0};
            address[13:12] = 2'b00;
            if ($urandom_range(20) == 0) address[22:14] = 9'($urandom);
            if (!model.exists(address[22:1])) model[address[22:1]] = 16'hxxxx;
            @(negedge clock);
            a      = address;
            cs_n   = 1'b0;
            clocks = 0;
            if ($urandom_range(2) == 0 || $isunknown(model[address[22:1]]) || model[address[22:1]] === 16'h0) begin
                // Data only at the end, as in DMA
                lanes = (model[address[22:1]] === 16'hxxxx || model[address[22:1]] === 16'h0) ? 2'b11 : 2'($urandom_range(3));
                value = 16'($urandom_range(65535, 1));
                be_n  = ~lanes;
                wr_n  = 1'b0;
                d_in  = ~value;
                @(negedge clock);
                while (~ready) begin @(negedge clock); clocks++; end
                repeat ($urandom_range(2)) @(negedge clock);
                d_in = value;
                @(negedge clock);
                wr_n = 1'b1;
                if (lanes[0]) model[address[22:1]][7:0]  = value[7:0];
                if (lanes[1]) model[address[22:1]][15:8] = value[15:8];
            end
            else begin
                rd_n = 1'b0;
                @(negedge clock);
                while (~ready) begin @(negedge clock); clocks++; end
                want = model[address[22:1]];
                repeat (2) begin
                    if (d_out !== want || ~ready) begin
                        errors++;
                        if (errors < 10) $display("FAIL: cycle %0d, %06h: %04h, expected %04h", n, address, d_out, want);
                    end
                    @(negedge clock);
                end
                rd_n = 1'b1;
                reads++;
                if (clocks == 0) hits++;
            end
            if (clocks > 60) begin errors++; $display("FAIL: %0d clocks", clocks); end
            // The address may change with the end of the command
            a    = 23'($urandom);
            cs_n = 1'($urandom);
            repeat ($urandom_range(2)) @(negedge clock);
        end
        if (hits < reads / 10 || hits > reads - 100) begin errors++; $display("FAIL: %0d hits in %0d reads", hits, reads); end
        if (errors == 0) $display("PASS (%0d hits in %0d reads)", hits, reads);
        $finish;
    end

endmodule
