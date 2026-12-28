//
// A PS/2 keyboard or mouse for the benches. It answers a reset with FA, AA and, as a
// mouse, 00. A mouse answers F2 with FA and its ID, 00. Any other byte gets FA. The
// bench makes it send more with send().
//

`timescale 1ns/1ps

module ps2_device #(
    parameter   MOUSE = 0
) (
    input   logic   clock_in,
    input   logic   data_in,
    output  logic   clock_low,
    output  logic   data_low
);

    logic   [7:0]   queue [$];
    integer         sent = 0;
    integer         stopped = 0;                // bytes the host interrupted
    logic   [7:0]   last_received = 8'h00;
    integer         received = 0;

    task send(input logic [7:0] value);
        queue.push_back(value);
    endtask

    logic   [10:0]  frame;
    logic   [7:0]   value;
    logic           good;
    integer         high_us;

    initial begin
        clock_low = 1'b0;
        data_low  = 1'b0;
        high_us   = 0;
        forever begin
            #1000;
            high_us = clock_in ? high_us + 1 : 0;
            if (high_us >= 5 && ~data_in) begin
                // The host has pulled data low: it sends
                value = 8'h00;
                good  = 1'b0;
                for (int i = 0; i < 10; i++) begin
                    #30_000 clock_low = 1'b1;
                    #40_000 clock_low = 1'b0;
                    #10_000;
                    if (i < 8)  value[i] = data_in;
                    if (i == 8) good = (^value ^ data_in);
                end
                data_low = 1'b1;
                #20_000 clock_low = 1'b1;
                #40_000 clock_low = 1'b0;
                data_low = 1'b0;
                queue.delete();
                last_received = value;
                received++;
                if (~good)
                    queue.push_back(8'hFE);
                else begin
                    queue.push_back(8'hFA);
                    if (value == 8'hFF) begin
                        queue.push_back(8'hAA);
                        if (MOUSE) queue.push_back(8'h00);
                    end
                    if (MOUSE && value == 8'hF2) queue.push_back(8'h00);
                end
                high_us = 0;
            end
            else if (high_us >= 50 && queue.size() > 0) begin
                frame = {1'b1, ~^queue[0], queue[0], 1'b0};
                good  = 1'b1;
                for (int i = 0; i < 11 && good; i++) begin
                    data_low = ~frame[i];
                    #20_000;
                    if (~clock_in) good = 1'b0;
                    else begin
                        clock_low = 1'b1;
                        #40_000 clock_low = 1'b0;
                        #20_000;
                    end
                end
                data_low = 1'b0;
                if (good) begin
                    void'(queue.pop_front());
                    sent++;
                end
                else stopped++;
                high_us = 0;
            end
        end
    end

endmodule
