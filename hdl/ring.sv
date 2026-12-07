`default_nettype none
`timescale 1ns / 1ps

// Combinational: is (h_count, v_count) on the stationary ring of outer
// radius OUTER_R and the given THICKNESS, centered at (CX, CY)?
module ring #(
        parameter CX = 640,
        parameter CY = 360,
        parameter OUTER_R = 200,
        parameter THICKNESS = 2
    ) (
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic ring_on
    );

    localparam INNER_R = (OUTER_R > THICKNESS) ? (OUTER_R - THICKNESS) : 0;

    logic signed [12:0] dx, dy;
    logic [25:0] dist2;
    assign dx = $signed({2'b0, h_count}) - CX;
    assign dy = $signed({3'b0, v_count}) - CY;
    assign dist2 = dx * dx + dy * dy;

    assign ring_on = (dist2 <= (OUTER_R * OUTER_R)) && (dist2 >= (INNER_R * INNER_R));

endmodule

`default_nettype wire
