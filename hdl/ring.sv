`default_nettype none
`timescale 1ns / 1ps

// Is (h_count, v_count) on the stationary ring of outer radius OUTER_R and
// the given THICKNESS, centered at (CX, CY)?
//
// Fully pipelined, LATENCY = 5 cycles (same stages as filled_dot).
module ring #(
        parameter CX = 640,
        parameter CY = 360,
        parameter OUTER_R = 200,
        parameter THICKNESS = 2
    ) (
        input wire clk,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic ring_on
    );

    localparam LATENCY = 5;
    localparam INNER_R = (OUTER_R > THICKNESS) ? (OUTER_R - THICKNESS) : 0;

    logic signed [12:0] dx_r, dy_r;
    logic signed [25:0] dx2_r, dy2_r;
    logic signed [26:0] dist2_r;
    logic on_r;

    always_ff @(posedge clk) begin
        dx_r <= $signed({2'b0, h_count}) - CX;
        dy_r <= $signed({3'b0, v_count}) - CY;
        dx2_r <= dx_r * dx_r;
        dy2_r <= dy_r * dy_r;
        dist2_r <= dx2_r + dy2_r;
        on_r <= (dist2_r <= (OUTER_R * OUTER_R)) && (dist2_r >= (INNER_R * INNER_R));
    end

    pipeline #(.STAGES(1), .DATA_SIZE(1)) pad_pipe (
        .clk(clk), .rst(1'b0), .in_val(on_r), .out_val(ring_on)
    );

endmodule

`default_nettype wire
