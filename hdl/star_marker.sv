`default_nettype none
`timescale 1ns / 1ps

// Combinational: is (h_count, v_count) part of a 6-point asterisk/star
// centered at (x, y), spanning +/-SIZE pixels along each of 3 axes (0,
// 60, 120 degrees -- each axis covers both its angle and its +180
// opposite, giving 6 points total) with stroke THICKNESS?
//
// The three direction vectors are fixed compile-time constants (Q7 fixed
// point, +/-127 ~= +/-1.0, same scale as util/trig_to_mem.py's table)
// since this star's shape never rotates -- only its center moves.
module star_marker #(
        parameter SIZE = 10,
        parameter THICKNESS = 2
    ) (
        input wire signed [11:0] x, y,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic star_on
    );

    localparam signed [7:0] COS0 = 8'sd127, SIN0 = 8'sd0;
    localparam signed [7:0] COS60 = 8'sd64, SIN60 = 8'sd110;
    localparam signed [7:0] COS120 = -8'sd64, SIN120 = 8'sd110;

    logic signed [12:0] dx, dy;
    assign dx = $signed({2'b0, h_count}) - x;
    assign dy = $signed({3'b0, v_count}) - y;

    logic signed [22:0] proj0_s, perp0_s, proj60_s, perp60_s, proj120_s, perp120_s;
    assign proj0_s = dx * COS0 + dy * SIN0;
    assign perp0_s = dx * SIN0 - dy * COS0;
    assign proj60_s = dx * COS60 + dy * SIN60;
    assign perp60_s = dx * SIN60 - dy * COS60;
    assign proj120_s = dx * COS120 + dy * SIN120;
    assign perp120_s = dx * SIN120 - dy * COS120;

    logic signed [15:0] proj0, perp0, proj60, perp60, proj120, perp120;
    assign proj0 = 16'(proj0_s >>> 7);
    assign perp0 = 16'(perp0_s >>> 7);
    assign proj60 = 16'(proj60_s >>> 7);
    assign perp60 = 16'(perp60_s >>> 7);
    assign proj120 = 16'(proj120_s >>> 7);
    assign perp120 = 16'(perp120_s >>> 7);

    logic on0, on60, on120;
    assign on0 = (proj0 >= -SIZE) && (proj0 <= SIZE) && ((perp0 * perp0) <= (THICKNESS * THICKNESS));
    assign on60 = (proj60 >= -SIZE) && (proj60 <= SIZE) && ((perp60 * perp60) <= (THICKNESS * THICKNESS));
    assign on120 = (proj120 >= -SIZE) && (proj120 <= SIZE) && ((perp120 * perp120) <= (THICKNESS * THICKNESS));

    assign star_on = on0 | on60 | on120;

endmodule

`default_nettype wire
