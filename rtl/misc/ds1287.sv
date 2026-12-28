//
// DS1287
// DS1287-LIKE (MC146818) REAL TIME CLOCK WITH 114 BYTES OF RAM
//
// The bus has Intel timing, as with the MOT pin low: the address is taken when as
// falls, and rd_n and wr_n are the strobes. A register is written when wr_n goes
// high, with the data from before that. All inputs must be synchronous to clock.
//
//   00-09  time, alarm and date      0B  control: SET PIE AIE UIE SQWE DM 24/12 DSE
//   0A     UIP, divider, rate        0C  flags, cleared by a read
//   0D     bit 7: battery is good    0E-7F  RAM
//
// Differences from the real part
//   - There is no battery. The time starts at 1 January 1980, 00:00:00, and the
//     RAM at zero, each time the FPGA is configured. bit 7 of register 0D (VRT)
//     reads 0 until register 0D has been read once, so that software can tell.
//   - Daylight saving (DSE) is a bit without an effect, and there is no SQW pin.
//   - The divider bits of register 0A run the clock only when they are 010, as on
//     the real part, and hold it in reset for any other value.
//
// The 32.768 kHz of the crystal inside the real part is made from clock with an
// accumulator, so it is as accurate as clock.
//

module ds1287 #(
    parameter   CLOCK_HZ    = 20_000_000,
    parameter   XTAL_HZ     = 32_768        // A bench raises it to make time fly
) (
    input   logic           clock,
    input   logic           reset_n,        // pin 18, clears the interrupt enables

    input   logic           cs_n,           // pin 13
    input   logic           as,             // pin 14
    input   logic           rd_n,           // pin 17, DS
    input   logic           wr_n,           // pin 15, R/W#
    input   logic   [7:0]   ad_in,
    output  logic   [7:0]   ad_out,
    output  logic           ad_oe,          // ad_out is driving the bus

    output  logic           irq_n           // pin 19
);

    //
    // Bus
    //
    logic           prev_as = 1'b0;
    logic           prev_wr = 1'b0;
    logic           prev_rd = 1'b0;
    logic   [7:0]   prev_ad;
    logic   [6:0]   address = 7'h00;

    wire            rd = ~cs_n & ~rd_n;
    wire            wr = ~cs_n & ~wr_n;

    always_ff @(posedge clock) begin
        prev_as <= as;
        prev_wr <= wr;
        prev_rd <= rd;
        prev_ad <= ad_in;
        if (prev_as & ~as)
            address <= prev_ad[6:0];
    end

    wire            write    = prev_wr & ~wr;
    wire            read_end = prev_rd & ~rd;


    //
    // Registers
    //
    logic   [7:0]   sec = 8'h00, min = 8'h00, hour = 8'h00;
    logic   [7:0]   sec_alarm = 8'h00, min_alarm = 8'h00, hour_alarm = 8'h00;
    logic   [7:0]   weekday = 8'h03, day = 8'h01, month = 8'h01, year = 8'h80;
    logic   [2:0]   divider = 3'b010;
    logic   [3:0]   rate = 4'h0;
    logic   [7:0]   control = 8'h02;
    logic           pf = 1'b0, af = 1'b0, uf = 1'b0;
    logic           vrt = 1'b0;
    logic   [7:0]   ram [0:127];

    initial
        for (int i = 0; i < 128; i++) ram[i] = 8'h00;

    wire            set       = control[7];
    wire            binary    = control[2];
    wire            hour_24   = control[1];


    //
    // 32.768 kHz, and the divider chain down to 1 Hz
    //
    logic   [31:0]  xtal_sum = 32'd0;
    logic           xtal = 1'b0;            // one clock for each crystal period
    logic   [14:0]  chain = 15'd0;
    wire            running = (divider == 3'b010);

    always_ff @(posedge clock) begin
        xtal <= 1'b0;
        if (xtal_sum >= CLOCK_HZ - XTAL_HZ) begin
            xtal_sum <= xtal_sum - (CLOCK_HZ - XTAL_HZ);
            xtal     <= 1'b1;
        end
        else
            xtal_sum <= xtal_sum + XTAL_HZ;
    end

    always_ff @(posedge clock) begin
        if (~running)
            chain <= 15'h4000;              // the first update comes after 500 ms
        else if (xtal)
            chain <= chain + 1'b1;
    end

    // The update takes place as the chain wraps. UIP comes 8 crystal periods
    // (244 us) before it.
    wire            second = running & xtal & (&chain);
    wire            uip    = running & ~set & (&chain[14:3]);

    // Rate 3 is 8192 Hz, a tick every 4 crystal periods, and each step up halves
    // it. Rates 1 and 2 are the same as 8 and 9.
    wire    [3:0]   tap = (rate == 4'd1) ? 4'd7 : (rate == 4'd2) ? 4'd8 : rate - 4'd1;
    logic           periodic;

    always_comb begin
        periodic = running & xtal & (rate != 4'd0);
        for (int i = 0; i < 15; i++)
            if (i < int'(tap) && ~chain[i]) periodic = 1'b0;
    end


    //
    // One second later
    //
    function automatic logic [7:0] increment(input logic [7:0] value, input logic bin);
        increment = (~bin && value[3:0] == 4'd9) ? {value[7:4] + 4'd1, 4'd0} : value + 8'd1;
    endfunction

    // Constants are written in decimal and turned into BCD if that is the mode
    function automatic logic [7:0] number(input logic [6:0] value, input logic bin);
        number = bin ? {1'b0, value} : {4'(value / 7'd10), 4'(value % 7'd10)};
    endfunction

    wire    [7:0]   n59 = binary ? 8'd59 : 8'h59;
    wire    [7:0]   n12 = binary ? 8'd12 : 8'h12;
    wire    [7:0]   n11 = binary ? 8'd11 : 8'h11;
    wire    [7:0]   n23 = binary ? 8'd23 : 8'h23;
    wire    [7:0]   n99 = binary ? 8'd99 : 8'h99;

    logic   [7:0]   next_sec, next_min, next_hour, next_weekday, next_day, next_month, next_year;
    logic   [7:0]   last_day;
    logic           leap;
    logic           midnight;

    always_comb begin
        // Every fourth year, by the two digits that the part keeps
        leap = binary ? (year[1:0] == 2'b00) : ({year[4], 1'b0} ^ year[1:0]) == 2'b00;

        case (month)
            8'h02:                          last_day = number(leap ? 7'd29 : 7'd28, binary);
            8'h04, 8'h06, 8'h09:            last_day = number(7'd30, binary);
            8'h0B, 8'h11:                   last_day = number(7'd30, binary);
            default:                        last_day = number(7'd31, binary);
        endcase

        next_sec     = increment(sec, binary);
        next_min     = min;
        next_hour    = hour;
        next_weekday = weekday;
        next_day     = day;
        next_month   = month;
        next_year    = year;
        midnight     = 1'b0;

        if (sec == n59) begin
            next_sec = 8'h00;
            next_min = increment(min, binary);
            if (min == n59) begin
                next_min = 8'h00;
                if (hour_24) begin
                    next_hour = increment(hour, binary);
                    if (hour == n23) begin
                        next_hour = 8'h00;
                        midnight  = 1'b1;
                    end
                end
                else if (hour[6:0] == n12[6:0])
                    next_hour = {hour[7], 7'h01};
                else begin
                    // Bit 7 is PM, and changes from 11 to 12
                    next_hour = {hour[7] ^ (hour[6:0] == n11[6:0]), 7'(increment({1'b0, hour[6:0]}, binary))};
                    midnight  = hour[7] & (hour[6:0] == n11[6:0]);
                end
            end
        end

        if (midnight) begin
            next_weekday = (weekday == 8'h07) ? 8'h01 : weekday + 8'h01;
            next_day     = increment(day, binary);
            if (day == last_day) begin
                next_day   = 8'h01;
                next_month = increment(month, binary);
                if (month == n12) begin
                    next_month = 8'h01;
                    next_year  = (year == n99) ? 8'h00 : increment(year, binary);
                end
            end
        end
    end

    // Alarm bytes from C0 to FF match anything
    wire            alarm = (&sec_alarm[7:6]  | (sec_alarm  == next_sec))
                          & (&min_alarm[7:6]  | (min_alarm  == next_min))
                          & (&hour_alarm[7:6] | (hour_alarm == next_hour));


    //
    // Writes and updates. A write to a time register wins over an update.
    //
    always_ff @(posedge clock) begin
        if (second & ~set) begin
            sec     <= next_sec;
            min     <= next_min;
            hour    <= next_hour;
            weekday <= next_weekday;
            day     <= next_day;
            month   <= next_month;
            year    <= next_year;
        end

        if (write)
            case (address)
                7'h00:  sec        <= prev_ad;
                7'h01:  sec_alarm  <= prev_ad;
                7'h02:  min        <= prev_ad;
                7'h03:  min_alarm  <= prev_ad;
                7'h04:  hour       <= prev_ad;
                7'h05:  hour_alarm <= prev_ad;
                7'h06:  weekday    <= prev_ad;
                7'h07:  day        <= prev_ad;
                7'h08:  month      <= prev_ad;
                7'h09:  year       <= prev_ad;
                7'h0A:  {divider, rate} <= prev_ad[6:0];
                7'h0B:  control    <= {prev_ad[7:5], prev_ad[4] & ~prev_ad[7], prev_ad[3:0]};
                7'h0C, 7'h0D:   ;
                default: ram[address] <= prev_ad;
            endcase

        if (~reset_n)
            control[6:3] <= 4'b0000;
    end


    //
    // Flags. A read clears only the flags that it returned.
    //
    logic   [2:0]   returned = 3'b000;

    always_ff @(posedge clock)
        if (rd) returned <= {pf, af, uf};

    always_ff @(posedge clock) begin
        if (~reset_n)
            {pf, af, uf} <= 3'b000;
        else begin
            if (read_end & (address == 7'h0C))
                {pf, af, uf} <= {pf, af, uf} & ~returned;
            if (periodic)
                pf <= 1'b1;
            if (second & ~set) begin
                uf <= 1'b1;
                if (alarm)
                    af <= 1'b1;
            end
        end

        if (read_end & (address == 7'h0D))
            vrt <= 1'b1;
    end

    wire            irqf = (pf & control[6]) | (af & control[5]) | (uf & control[4]);

    assign  irq_n = ~irqf;


    //
    // Reads. The RAM is read all the time, so that it can be block RAM or LUTs.
    //
    logic   [7:0]   ram_q;

    always_ff @(posedge clock)
        ram_q <= ram[address];

    always_comb
        case (address)
            7'h00:      ad_out = sec;
            7'h01:      ad_out = sec_alarm;
            7'h02:      ad_out = min;
            7'h03:      ad_out = min_alarm;
            7'h04:      ad_out = hour;
            7'h05:      ad_out = hour_alarm;
            7'h06:      ad_out = weekday;
            7'h07:      ad_out = day;
            7'h08:      ad_out = month;
            7'h09:      ad_out = year;
            7'h0A:      ad_out = {uip, divider, rate};
            7'h0B:      ad_out = control;
            7'h0C:      ad_out = {irqf, pf, af, uf, 4'b0000};
            7'h0D:      ad_out = {vrt, 7'b0000000};
            default:    ad_out = ram_q;
        endcase

    assign  ad_oe = rd;

endmodule
