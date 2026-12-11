`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// fir_128_w
//   Plain-Verilog wrapper (for block-design module references) around
//   fir_128. See fir_128.sv for details. The integer parameters are exposed
//   with the same defaults as fir_128.
//
//   Plain Verilog ports can't be packed 2-D arrays, so coeffs is a flat
//   NUM_COEFFS*COEFF_WIDTH-bit vector with coefficient k in
//   coeffs[k*COEFF_WIDTH +: COEFF_WIDTH] (coefficient 0 in the low bits).
//   That is the same bit layout as hrtf_retriever_w's o_hrtf_l / o_hrtf_r, so
//   they connect directly.
//
//   Clock:  clk  - 100 MHz system clock
//   Reset:  rst  - active high, synchronous to clk
//
//   data_in / data_in_valid : signed audio sample + one-clock strobe
//   coeffs                  : signed Q1.15 taps
//   data_out / data_out_valid : y[n] and a one-clock strobe NUM_COEFFS + 3
//                               clocks after the sample is accepted (first one
//                               on the NUM_COEFFS-th sample)
//
//   Serial MAC (1 DSP): samples must be >= NUM_COEFFS + 3 clocks apart, and
//   coeffs is latched when a sample is accepted.
// ============================================================================
module fir_128_w #(
    parameter NUM_COEFFS  = 128,
    parameter COEFF_WIDTH = 16,
    parameter DATA_WIDTH  = 16,
    parameter COEFF_FRAC  = 15
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire                                clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire                                rst,
    input  wire signed [DATA_WIDTH-1:0]        data_in,
    input  wire                                data_in_valid,
    input  wire        [NUM_COEFFS*COEFF_WIDTH-1:0] coeffs,
    output wire signed [DATA_WIDTH-1:0]        data_out,
    output wire                                data_out_valid
);

    fir_128 #(
        .NUM_COEFFS(NUM_COEFFS),
        .COEFF_WIDTH(COEFF_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .COEFF_FRAC(COEFF_FRAC)
    ) u_fir_128 (
        .clk(clk),
        .rst(rst),
        .data_in(data_in),
        .data_in_valid(data_in_valid),
        .coeffs(coeffs),
        .data_out(data_out),
        .data_out_valid(data_out_valid)
    );

endmodule

`default_nettype wire
