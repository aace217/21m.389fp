`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// accelerometer_talker
//   Configures an L3GD20 (gyro) and an LSM303DLHC (accelerometer) over I2C,
//   then continuously reads the X axis of each.
//
//   gryo_out  : L3GD20 X-axis rate, signed 16-bit two's complement
//   accel_out : LSM303DLHC X-axis accel, signed 16-bit two's complement
//               (left-justified 12-bit data in normal mode, as in the datasheet)
// ============================================================================
module accelerometer_talker_w #(
)(
    input  wire        clk_100mhz,
    inout  wire        sda,
    inout  wire        scl,
    output wire [15:0] accel_out,
    output wire [15:0] gryo_out
);
// CHANGE PARAMS IN ORIGINAL FILE
accelerometer_talker #(
) accel (
    .clk_100mhz(clk_100mhz),
    .sda(sda),
    .scl(scl),
    .accel_out(accel_out),
    .gyro_out(gryo_out)
);
endmodule

`default_nettype wire