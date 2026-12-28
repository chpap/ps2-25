//
// Stand-ins for the Xilinx primitives in nexys_a7_top.sv, for simulation only.
//

`timescale 1ns/1ps

// Only as good as the benches need. The frequencies of CLKOUT0 and CLKOUT1 follow the
// parameters that the top file sets. A CLKOUT1 of more than 100 MHz stays low, as the
// memory controller below does not need it, and it would only take time.
module MMCME2_BASE #(
    parameter real  CLKIN1_PERIOD       = 0.0,
    parameter       DIVCLK_DIVIDE       = 1,
    parameter real  CLKFBOUT_MULT_F     = 5.0,
    parameter real  CLKOUT0_DIVIDE_F    = 1.0,
    parameter       CLKOUT1_DIVIDE      = 1
) (
    input   CLKIN1, CLKFBIN, PWRDWN, RST,
    output  CLKFBOUT, CLKFBOUTB,
    output  CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
    output  CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6,
    output  LOCKED
);
    reg     out0 = 1'b0;
    reg     out1 = 1'b0;
    reg     lock = 1'b0;

    localparam real VCO_PERIOD = CLKIN1_PERIOD * DIVCLK_DIVIDE / CLKFBOUT_MULT_F;

    always #(VCO_PERIOD * CLKOUT0_DIVIDE_F / 2.0) out0 = ~out0;
    generate
        if (VCO_PERIOD * CLKOUT1_DIVIDE > 10.0)
            always #(VCO_PERIOD * CLKOUT1_DIVIDE / 2.0) out1 = ~out1;
    endgenerate
    initial #500 lock = 1'b1;

    assign  CLKOUT0  = out0;
    assign  CLKOUT1  = out1;
    assign  CLKFBOUT = CLKIN1;
    assign  LOCKED   = lock;
endmodule

module BUFG (input I, output O);
    assign O = I;
endmodule

module BUFGMUX (input I0, I1, S, output O);
    assign O = S ? I1 : I0;
endmodule

// The memory controller, as far as ddr2_ram.sv can tell: its clock, 16 MB of memory,
// and pauses on every handshake that come and go.
module mig_ddr2 (
    inout   [15:0]  ddr2_dq,
    inout   [1:0]   ddr2_dqs_p, ddr2_dqs_n,
    output  [12:0]  ddr2_addr,
    output  [2:0]   ddr2_ba,
    output          ddr2_ras_n, ddr2_cas_n, ddr2_we_n,
    output  [0:0]   ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n,
    output  [1:0]   ddr2_dm,
    output  [0:0]   ddr2_odt,
    input           sys_clk_i, sys_rst,
    output  reg     init_calib_complete,
    output  reg     ui_clk,
    output  reg     ui_clk_sync_rst,
    input   [26:0]  app_addr,
    input   [2:0]   app_cmd,
    input           app_en,
    output  reg     app_rdy,
    input   [127:0] app_wdf_data,
    input   [15:0]  app_wdf_mask,
    input           app_wdf_wren, app_wdf_end,
    output  reg     app_wdf_rdy,
    output  reg [127:0] app_rd_data,
    output  reg     app_rd_data_valid,
    output          app_rd_data_end,
    input           app_sr_req, app_ref_req, app_zq_req,
    output          app_sr_active, app_ref_ack, app_zq_ack
);
    localparam  LATENCY = 18;                   // clocks, about 220 ns

    reg     [127:0] memory [0:(1<<20)-1];
    reg     [127:0] wdata [$];
    reg     [15:0]  wmask [$];
    reg     [19:0]  waddr [$];
    reg     [LATENCY:0]     pipe = 0;
    reg     [127:0] rdata [$];
    integer         start = 0;

    initial begin
        ui_clk = 0; ui_clk_sync_rst = 1; init_calib_complete = 0;
        app_rdy = 0; app_wdf_rdy = 0; app_rd_data_valid = 0;
    end
    always #6.154 ui_clk = ~ui_clk;

    always @(posedge ui_clk) begin
        if (sys_rst && start < 60) start <= start + 1;
        ui_clk_sync_rst     <= start < 20;
        init_calib_complete <= start == 60;
        app_rdy             <= init_calib_complete && ($urandom_range(3) != 0);
        app_wdf_rdy         <= init_calib_complete && ($urandom_range(3) != 0);

        if (app_wdf_wren && app_wdf_rdy) begin
            wdata.push_back(app_wdf_data);
            wmask.push_back(app_wdf_mask);
        end
        if (app_en && app_rdy && app_cmd == 3'b000) waddr.push_back(app_addr[22:3]);
        while (waddr.size() > 0 && wdata.size() > 0) begin
            for (int i = 0; i < 16; i++)
                if (!wmask[0][i]) memory[waddr[0]][8*i +: 8] = wdata[0][8*i +: 8];
            void'(waddr.pop_front()); void'(wdata.pop_front()); void'(wmask.pop_front());
        end

        pipe <= {pipe[LATENCY-1:0], app_en && app_rdy && app_cmd == 3'b001};
        if (app_en && app_rdy && app_cmd == 3'b001) rdata.push_back(memory[app_addr[22:3]]);
        app_rd_data_valid <= pipe[LATENCY];
        if (pipe[LATENCY]) app_rd_data <= rdata.pop_front();

        if (app_en && app_addr[2:0] != 0) $display("FAIL: DDR2 address not of a burst");
        if (app_wdf_wren != app_wdf_end)  $display("FAIL: app_wdf_end");
    end
endmodule
