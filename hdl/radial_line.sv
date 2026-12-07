`default_nettype none
`timescale 1ns / 1ps

// Combinational: is (h_count, v_count) on the line segment from (CX, CY)
// out to length LENGTH, pointing along direction (cos_a, sin_a) -- signed
// Q7 fixed point, +/-127 ~= +/-1.0 -- with stroke THICKNESS? Tests the
// projection of the pixel onto the direction vector (must land within
// [0, LENGTH]) and the perpendicular distance from the infinite line
// through that direction (must be within THICKNESS).
module radial_line #(
        parameter CX = 640,
        parameter CY = 360,
        parameter LENGTH = 200,
        parameter THICKNESS = 2
    ) (
        input wire signed [7:0] cos_a, sin_a,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic line_on
    );

    logic signed [12:0] dx, dy;
    assign dx = $signed({2'b0, h_count}) - CX;
    assign dy = $signed({3'b0, v_count}) - CY;

    logic signed [22:0] proj_scaled, perp_scaled;
    assign proj_scaled = dx * cos_a + dy * sin_a;
    assign perp_scaled = dx * sin_a - dy * cos_a;

    logic signed [15:0] proj, perp;
    assign proj = 16'(proj_scaled >>> 7);
    assign perp = 16'(perp_scaled >>> 7);

    assign line_on = (proj >= 0) && (proj <= LENGTH) &&
                      ((perp * perp) <= (THICKNESS * THICKNESS));

endmodule

`default_nettype wire
