`default_nettype none
`timescale 1ns / 1ps

// Is (h_count, v_count) within RADIUS pixels of (x, y)? (x, y) can be a
// static or a (quasi-static, e.g. once-per-frame) dynamic position -- this
// is reused for the stationary center/ear dots as well as the moving
// head-direction dot.
//
// Fully pipelined, LATENCY = 5 cycles from h_count/v_count to dot_on:
//   1: dx, dy        2: dx^2, dy^2        3: sum        4: compare
//   5: (padding so every shape in draw_circle has the same latency)
module filled_dot #(
        parameter RADIUS = 6
    ) (
        input wire clk,
        input wire signed [11:0] x, y,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic dot_on
    );

    localparam LATENCY = 5;

    logic signed [12:0] dx_r, dy_r;
    logic signed [25:0] dx2_r, dy2_r;
    logic signed [26:0] sum_r;
    logic on_r;

    always_ff @(posedge clk) begin
        dx_r <= $signed({2'b0, h_count}) - x;
        dy_r <= $signed({3'b0, v_count}) - y;
        dx2_r <= dx_r * dx_r;
        dy2_r <= dy_r * dy_r;
        sum_r <= dx2_r + dy2_r;
        on_r <= sum_r <= (RADIUS * RADIUS);
    end

    pipeline #(.STAGES(1), .DATA_SIZE(1)) pad_pipe (
        .clk(clk), .rst(1'b0), .in_val(on_r), .out_val(dot_on)
    );

endmodule

`default_nettype wire
