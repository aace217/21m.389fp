`default_nettype none
`timescale 1ns / 1ps

// Combinational: is (h_count, v_count) within RADIUS pixels of (x, y)?
// (x, y) can be a dynamic (wire) or static position -- this is reused for
// the stationary center/ear dots as well as the moving head-direction dot.
module filled_dot #(
        parameter RADIUS = 6
    ) (
        input wire signed [11:0] x, y,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic dot_on
    );

    logic signed [12:0] dx, dy;
    assign dx = $signed({2'b0, h_count}) - x;
    assign dy = $signed({3'b0, v_count}) - y;

    assign dot_on = (dx * dx + dy * dy) <= (RADIUS * RADIUS);

endmodule

`default_nettype wire
