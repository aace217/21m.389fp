`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// tb_top_level  (simulation only -- do not add to the Vivado build)
//
//   Connects the signal-processing pipeline for sim/test_top_level.py:
//
//     sound --sample--> fir_128 (L) --> fir_l_out / fir_l_valid
//       |      \--valid--> fir_128 (R) --> fir_r_out / fir_r_valid
//       |
//     hrtf_retriever(i_angle) --o_hrtf_l--> L coeffs, --o_hrtf_r--> R coeffs
//
//   `sound` is mono and feeds both FIRs; they differ only in their HRTF.
//   All modules use their default parameters (16 kHz sound, 100 MHz clock,
//   data/crumble.mem, data/hrtf_{l,r}.mem), so no parameter overrides are
//   passed from Python (see tb_sound.sv for why).
//
//   hrtf_loaded is high once either coefficient set is non-zero, so the test
//   can tell the retriever delivered coefficients without reading the 2048-bit
//   packed ports through vicoco.
// ============================================================================
module tb_top_level (
    input  wire               clk,
    input  wire               rst,
    input  wire        [15:0] i_angle,

    output wire        [15:0] sample,
    output wire               sound_valid,
    output wire signed [15:0] fir_l_out,
    output wire               fir_l_valid,
    output wire signed [15:0] fir_r_out,
    output wire               fir_r_valid,
    output wire               hrtf_loaded
);

    logic [127:0][15:0] hrtf_l, hrtf_r;

    sound sound_i (
        .clk       (clk),
        .rst       (rst),
        .sample    (sample),
        .valid_out (sound_valid)
    );

    hrtf_retriever hrtf_i (
        .clk       (clk),
        .rst       (rst),
        .i_angle   (i_angle),
        .o_hrtf_l  (hrtf_l),
        .o_hrtf_r  (hrtf_r)
    );

    fir_128 fir_l (
        .clk            (clk),
        .rst            (rst),
        .data_in        (sample),
        .data_in_valid  (sound_valid),
        .coeffs         (hrtf_l),
        .data_out       (fir_l_out),
        .data_out_valid (fir_l_valid)
    );

    fir_128 fir_r (
        .clk            (clk),
        .rst            (rst),
        .data_in        (sample),
        .data_in_valid  (sound_valid),
        .coeffs         (hrtf_r),
        .data_out       (fir_r_out),
        .data_out_valid (fir_r_valid)
    );

    assign hrtf_loaded = (|hrtf_l) | (|hrtf_r);

endmodule

`default_nettype wire
