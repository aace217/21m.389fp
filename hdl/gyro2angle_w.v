`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// gyro2angle_w
//   Plain-Verilog wrapper (for block-design module references) around
//   gyro2angle. See gyro2angle.sv for details. Integer parameters are exposed
//   with the same defaults as gyro2angle. SENS_DPS (real) is not exposed
//   because real parameters don't work in a BD; change it in gyro2angle.sv.
//   INVERT is exposed as a plain 0/1 parameter (gyro2angle uses `bit`).
//
//   Clock:  clk       - 100 MHz system clock
//   Reset:  rst       - active high, synchronous to clk
//
//   gyro_in    : L3GD20H X-axis rate, signed 16-bit (from accelerometer_talker_w)
//   accel_in   : accelerometer X, signed 16-bit (unused by gyro2angle)
//   recenter   : holds angle at 0 while high
//   angle      : head angle in degrees, 0-359 (unsigned 16-bit)
//   cal_done   : high once startup calibration is finished
// ============================================================================
module gyro2angle_w #(
    parameter CLK_HZ      = 100_000_000,
    parameter INT_HZ      = 1000,
    parameter CAL_DELAY   = 500,
    parameter CAL_SAMPLES = 1024,
    parameter DEADBAND    = 64,
    parameter INVERT      = 0
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire               clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire               rst,
    input  wire signed [15:0] gyro_in,
    input  wire signed [15:0] accel_in,
    input  wire               recenter,
    output wire        [15:0] angle,
    output wire               cal_done
);

    gyro2angle #(
        .CLK_HZ(CLK_HZ),
        .INT_HZ(INT_HZ),
        .CAL_DELAY(CAL_DELAY),
        .CAL_SAMPLES(CAL_SAMPLES),
        .DEADBAND(DEADBAND),
        .INVERT(INVERT != 0)
    ) u_gyro2angle (
        .clk(clk),
        .rst(rst),
        .gyro_in(gyro_in),
        .accel_in(accel_in),
        .recenter(recenter),
        .angle(angle),
        .cal_done(cal_done)
    );

endmodule

`default_nettype wire
