`default_nettype none
`timescale 1ns / 1ps

//   Integrates the L3GD20 X-axis rate (mounted vertically = yaw) into a head
//   angle in whole degrees, 0..359, increasing counter-clockwise from above.
//   Startup angle is 0.
//
//   Startup: waits CAL_DELAY ticks for the sensor to settle, then averages
//   CAL_SAMPLES gyro readings (head must be still) to get the zero-rate
//   offset. After that, every tick integrates (gyro - offset), with readings
//   inside +/-DEADBAND treated as zero to limit drift.
//
//   The accumulator is a binary angle: 2^ACC_W == 360 degrees, so wrapping
//   is free on overflow. K scales one gyro LSB over one tick to that unit.
//
//   accel_in is unused: gravity does not change with yaw, so the
//   accelerometer cannot correct yaw drift.

module gyro2angle #(
    parameter int  CLK_HZ      = 100_000_000,
    parameter int  INT_HZ      = 1000,      // integration rate
    parameter real SENS_DPS    = 0.00875,   // L3GD20 at +/-250 dps: 8.75 mdps/LSB
    parameter int  CAL_DELAY   = 500,       // ticks before calibration starts
    parameter int  CAL_SAMPLES = 1024,      // must be a power of 2
    parameter int  DEADBAND    = 64,        // |rate| < DEADBAND LSB -> 0
    parameter bit  INVERT      = 1'b0       // set if gyro X points down
)(
    input  wire                clk,
    input  wire                rst,
    input  wire  signed [15:0] gyro_in,
    input  wire  signed [15:0] accel_in,    // unused (see above)
    input  wire                recenter,    // holds angle at 0 while high
    output logic        [15:0] angle,       // 0..359 degrees
    output logic               cal_done
);

    localparam int  TICK_DIV  = CLK_HZ / INT_HZ;
    localparam int  TICK_W    = $clog2(TICK_DIV);
    localparam int  CAL_SHIFT = $clog2(CAL_SAMPLES);
    localparam int  CNT_W     = $clog2(CAL_DELAY + CAL_SAMPLES + 1);
    localparam int  ACC_W     = 48;
    localparam int  PROD_W    = 17 + 25;
    localparam real K_REAL    = SENS_DPS * (2.0 ** ACC_W) / (360.0 * INT_HZ);
    localparam logic signed [24:0] K = 25'($rtoi(K_REAL + 0.5));

    if (TICK_DIV < 2) begin : g_tick_check
        $error("gyro2angle: CLK_HZ must be at least 2 * INT_HZ");
    end
    if ((1 << CAL_SHIFT) != CAL_SAMPLES) begin : g_cal_check
        $error("gyro2angle: CAL_SAMPLES must be a power of 2");
    end
    if (K_REAL >= 2.0 ** 24) begin : g_k_check
        $error("gyro2angle: K does not fit in 24 bits, raise INT_HZ");
    end

    
    // integration tick
    logic [TICK_W-1:0] tick_cnt;
    logic              tick;

    always_ff @(posedge clk) begin
        if (rst) begin
            tick_cnt <= '0;
            tick     <= 1'b0;
        end else begin
            tick     <= (tick_cnt == TICK_W'(TICK_DIV - 1));
            tick_cnt <= (tick_cnt == TICK_W'(TICK_DIV - 1)) ? '0 : tick_cnt + 1'b1;
        end
    end

    // startup calibration 
    typedef enum logic [1:0] {S_DELAY, S_CAL, S_RUN} state_t;

    state_t                         state;
    logic [CNT_W-1:0]               cal_cnt;
    logic signed [16+CAL_SHIFT-1:0] cal_sum;
    logic signed [15:0]             offset;

    assign cal_done = (state == S_RUN);

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_DELAY;
            cal_cnt <= '0;
            cal_sum <= '0;
            offset  <= '0;
        end else if (tick) begin
            case (state)
                S_DELAY: begin
                    if (cal_cnt == CNT_W'(CAL_DELAY - 1)) begin
                        cal_cnt <= '0;
                        state   <= S_CAL;
                    end else begin
                        cal_cnt <= cal_cnt + 1'b1;
                    end
                end
                S_CAL: begin
                    cal_sum <= cal_sum + gyro_in;
                    if (cal_cnt == CNT_W'(CAL_SAMPLES - 1)) begin
                        offset <= 16'((cal_sum + gyro_in) >>> CAL_SHIFT);
                        state  <= S_RUN;
                    end else begin
                        cal_cnt <= cal_cnt + 1'b1;
                    end
                end
                default: ;
            endcase
        end
    end

    // integration pipeline 
    localparam logic signed [16:0] DB = 17'(DEADBAND);

    logic signed [16:0]       rate_raw;
    logic signed [16:0]       rate_r;
    logic                     rate_v;
    logic signed [PROD_W-1:0] prod_r;
    logic                     prod_v;
    logic        [ACC_W-1:0]  acc;

    assign rate_raw = gyro_in - offset;

    always_ff @(posedge clk) begin
        if (rst) begin
            rate_r <= '0;
            rate_v <= 1'b0;
            prod_r <= '0;
            prod_v <= 1'b0;
            acc    <= '0;
        end else begin
            // stage 1 - offset removal, deadband, sign 
            rate_v <= tick && (state == S_RUN);
            if ((rate_raw < DB) && (rate_raw > -DB)) rate_r <= '0;
            else if (INVERT)                         rate_r <= -rate_raw;
            else                                     rate_r <= rate_raw;

            // stage 2 - scale by K
            prod_v <= rate_v;
            prod_r <= rate_r * K;

            // stage 3 - accumulate 
            if (recenter)    acc <= '0;
            else if (prod_v) acc <= acc + {{(ACC_W-PROD_W){prod_r[PROD_W-1]}}, prod_r};
        end
    end

    // convert binary angle to degrees
    logic [24:0] deg_prod;
    assign deg_prod = acc[ACC_W-1 -: 16] * 25'd360;

    always_ff @(posedge clk) begin
        if (rst) angle <= '0;
        else     angle <= {7'b0, deg_prod[24:16]};
    end

endmodule

`default_nettype wire
