//
// i82288
// 82288-LIKE BUS CONTROLLER FOR THE 80286
//
// Turns the status pins of the 80286 into ALE and the command lines. It has the
// local bus mode of the real part (MB pin low). MULTIBUS mode is not here.
//
// clock is CLK, twice the processor clock. All inputs must be synchronous to it
// and all outputs come from registers. The timing, in periods of CLK:
//
//             | Ts phase 1 | Ts phase 2 | Tc phase 1 | Tc phase 2 | next
//   S1#, S0#  |  active    |  active    |  passive   |            |
//   ALE       |            |  high      |            |            |
//   command   |            |            |  low ................... high
//   DEN read  |            |            |  high .................. low
//   DEN write |            |  high ............................... low
//
// READY# is sampled at the end of every Tc phase 2, and while it is high Tc
// repeats. A write command and DEN of a write end together here. The real DEN
// stays on for one more phase.
//
// cmdly is sampled at the end of each period of CLK from Ts phase 2, for as long
// as the command has not started. While it is high the command waits.
//
// A halt or shutdown cycle makes an ALE but no command, as on the real part.
//

module i82288 (
    input   logic           clock,          // pin 2,  CLK

    // From the 80286 and the 82284
    input   logic           s0_n,           // pin 19
    input   logic           s1_n,           // pin 3
    input   logic           m_io,           // pin 18
    input   logic           ready_n,        // pin 1

    // Options
    input   logic           cenl,           // pin 15, sampled at the end of Ts
    input   logic           cen,            // pin 14, low turns them off at once
    input   logic           cmdly,          // pin 7

    // Commands
    output  logic           mrdc_n,         // pin 8
    output  logic           mwtc_n,         // pin 9
    output  logic           iorc_n,         // pin 12
    output  logic           iowc_n,         // pin 11
    output  logic           inta_n,         // pin 13

    // Address latch and data transceivers
    output  logic           ale,            // pin 5
    output  logic           den,            // pin 16
    output  logic           dt_r,           // pin 17, high = write
    output  logic           mce             // pin 4,  first half of an INTA cycle
);

    typedef enum logic [1:0] {IDLE, TS2, TC1, TC2} state_t;
    typedef enum logic [2:0] {NONE, INTA, IOR, IOW, MEMR, MEMW} cycle_t;

    state_t state = IDLE;
    cycle_t cycle = NONE;

    // Commands before CEN
    logic   command = 1'b0;
    logic   selected = 1'b0;
    logic   data = 1'b0;

    initial begin
        ale  = 1'b0;
        dt_r = 1'b1;
        mce  = 1'b0;
    end

    always_ff @(posedge clock) begin
        ale <= 1'b0;

        case (state)
            IDLE:
                if (~s0_n | ~s1_n) begin
                    state <= TS2;
                    ale   <= 1'b1;
                    case ({m_io, s1_n, s0_n})
                        3'b000:     cycle <= INTA;
                        3'b001:     cycle <= IOR;
                        3'b010:     cycle <= IOW;
                        3'b101:     cycle <= MEMR;
                        3'b110:     cycle <= MEMW;
                        default:    cycle <= NONE;      // halt or shutdown
                    endcase
                    dt_r <= ({s1_n, s0_n} == 2'b10);
                    data <= ({s1_n, s0_n} == 2'b10);
                    mce <= {m_io, s1_n, s0_n} == 3'b000;
                end

            TS2: begin
                state    <= TC1;
                selected <= cenl;
                command  <= cenl & ~cmdly & (cycle != NONE);
                data     <= cenl & (cycle != NONE);
                mce      <= 1'b0;
            end

            TC1: begin
                state <= TC2;
                if (selected & ~cmdly & (cycle != NONE))
                    command <= 1'b1;
            end

            TC2:
                if (~ready_n) begin
                    state   <= IDLE;
                    command <= 1'b0;
                    data    <= 1'b0;
                    dt_r    <= 1'b1;
                end
                else begin
                    state <= TC1;
                    if (selected & ~cmdly & (cycle != NONE))
                        command <= 1'b1;
                end
        endcase
    end

    assign  mrdc_n = ~(command & cen & (cycle == MEMR));
    assign  mwtc_n = ~(command & cen & (cycle == MEMW));
    assign  iorc_n = ~(command & cen & (cycle == IOR));
    assign  iowc_n = ~(command & cen & (cycle == IOW));
    assign  inta_n = ~(command & cen & (cycle == INTA));
    assign  den    = data & cen;

endmodule
