`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// max5216_stereo
//   Two max5216_tx channels (left / right MAX5216 Pmods) sharing one
//   sample_valid strobe. Each DAC has its own SS / SCK / MOSI pins, so the two
//   frames go out in parallel. See max5216_tx.sv for the protocol details.
//
//   sample_l / sample_r : signed 16-bit, one from each ear's fir_128
//   sample_valid        : one-clock strobe at the sample rate (16 kHz); both
//                         FIRs should pulse data_out_valid on the same clock
//   busy_*, dropped_*   : per-channel status (dropped is a one-clock pulse)
// ============================================================================
module max5216_stereo #(
    parameter int CLK_DIV       = 5,
    parameter int CS_GAP_CYCLES = 12
) (
    input  wire               clk,
    input  wire               rst,
    input  wire signed [15:0] sample_l,
    input  wire signed [15:0] sample_r,
    input  wire               sample_valid,

    output wire               ss_n_l,
    output wire               sck_l,
    output wire               mosi_l,
    output wire               ss_n_r,
    output wire               sck_r,
    output wire               mosi_r,

    output wire               busy_l,
    output wire               busy_r,
    output wire               dropped_l,
    output wire               dropped_r
);

    max5216_tx #(
        .CLK_DIV(CLK_DIV),
        .CS_GAP_CYCLES(CS_GAP_CYCLES)
    ) u_left (
        .clk(clk),
        .rst(rst),
        .sample(sample_l),
        .sample_valid(sample_valid),
        .ss_n(ss_n_l),
        .sck(sck_l),
        .mosi(mosi_l),
        .busy(busy_l),
        .dropped(dropped_l)
    );

    max5216_tx #(
        .CLK_DIV(CLK_DIV),
        .CS_GAP_CYCLES(CS_GAP_CYCLES)
    ) u_right (
        .clk(clk),
        .rst(rst),
        .sample(sample_r),
        .sample_valid(sample_valid),
        .ss_n(ss_n_r),
        .sck(sck_r),
        .mosi(mosi_r),
        .busy(busy_r),
        .dropped(dropped_r)
    );

endmodule

`default_nettype wire
