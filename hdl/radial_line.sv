`default_nettype none
`timescale 1ns / 1ps

// Is (h_count, v_count) on the line segment starting at (cx, cy), pointing
// along direction (cos_a, sin_a) -- signed Q7 fixed point, +/-127 ~= +/-1.0
// -- with stroke THICKNESS? Tests the projection of the pixel onto the
// direction vector (must land within [PROJ_MIN, PROJ_MAX]) and the
// perpendicular distance from the infinite line through that direction
// (must be within THICKNESS).
//
// Defaults give a ray from the center out to LENGTH: PROJ_MIN = 0,
// PROJ_MAX = LENGTH. star_marker overrides them to get a symmetric
// segment (PROJ_MIN = -SIZE, PROJ_MAX = SIZE).
//
// cx/cy/cos_a/sin_a may be static or quasi-static (once per frame); they
// are not pipelined with the pixel coordinates.
//
// Fully pipelined, LATENCY = 5 cycles from h_count/v_count to line_on:
//   1: dx, dy   2: projection/perpendicular products   3: >>>7, range check
//   4: perp^2   5: compare
module radial_line #(
        parameter LENGTH = 200,
        parameter THICKNESS = 2,
        parameter PROJ_MIN = 0,
        parameter PROJ_MAX = LENGTH
    ) (
        input wire clk,
        input wire signed [11:0] cx, cy,
        input wire signed [7:0] cos_a, sin_a,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic line_on
    );

    localparam LATENCY = 5;

    logic signed [12:0] dx_r, dy_r;
    logic signed [22:0] proj_scaled_r, perp_scaled_r;
    logic proj_ok_r, proj_ok_d;
    logic signed [15:0] perp_r;
    logic signed [31:0] perp_sq_r;

    logic signed [15:0] proj;
    assign proj = 16'(proj_scaled_r >>> 7);

    always_ff @(posedge clk) begin
        // 1
        dx_r <= $signed({2'b0, h_count}) - cx;
        dy_r <= $signed({3'b0, v_count}) - cy;
        // 2
        proj_scaled_r <= dx_r * cos_a + dy_r * sin_a;
        perp_scaled_r <= dx_r * sin_a - dy_r * cos_a;
        // 3
        proj_ok_r <= (proj >= PROJ_MIN) && (proj <= PROJ_MAX);
        perp_r <= 16'(perp_scaled_r >>> 7);
        // 4
        perp_sq_r <= perp_r * perp_r;
        proj_ok_d <= proj_ok_r;
        // 5
        line_on <= proj_ok_d && (perp_sq_r <= (THICKNESS * THICKNESS));
    end

endmodule

`default_nettype wire
