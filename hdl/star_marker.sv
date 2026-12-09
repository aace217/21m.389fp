`default_nettype none
`timescale 1ns / 1ps

// Is (h_count, v_count) part of a 6-point asterisk/star centered at
// (x, y), spanning +/-SIZE pixels along each of 3 axes (0, 60, 120 degrees
// -- each axis covers both its angle and its +180 opposite, giving 6
// points total) with stroke THICKNESS?
//
// The three direction vectors are fixed compile-time constants (Q7 fixed
// point, +/-127 ~= +/-1.0, same scale as util/trig_to_mem.py's table)
// since this star's shape never rotates -- only its center moves. Each
// axis is one symmetric radial_line; star_on is just their OR.
//
// LATENCY = 5 cycles (that of radial_line; the final OR is combinational).
module star_marker #(
        parameter SIZE = 10,
        parameter THICKNESS = 2
    ) (
        input wire clk,
        input wire signed [11:0] x, y,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        output logic star_on
    );

    localparam LATENCY = 5;

    logic on0, on60, on120;

    radial_line #(.LENGTH(SIZE), .THICKNESS(THICKNESS), .PROJ_MIN(-SIZE), .PROJ_MAX(SIZE))
        axis0 (.clk(clk), .cx(x), .cy(y), .cos_a(8'sd127), .sin_a(8'sd0),
               .h_count(h_count), .v_count(v_count), .line_on(on0));

    radial_line #(.LENGTH(SIZE), .THICKNESS(THICKNESS), .PROJ_MIN(-SIZE), .PROJ_MAX(SIZE))
        axis60 (.clk(clk), .cx(x), .cy(y), .cos_a(8'sd64), .sin_a(8'sd110),
                .h_count(h_count), .v_count(v_count), .line_on(on60));

    radial_line #(.LENGTH(SIZE), .THICKNESS(THICKNESS), .PROJ_MIN(-SIZE), .PROJ_MAX(SIZE))
        axis120 (.clk(clk), .cx(x), .cy(y), .cos_a(-8'sd64), .sin_a(8'sd110),
                 .h_count(h_count), .v_count(v_count), .line_on(on120));

    assign star_on = on0 | on60 | on120;

endmodule

`default_nettype wire
