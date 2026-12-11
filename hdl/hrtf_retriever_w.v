`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// hrtf_retriever_w
//   Plain-Verilog wrapper (for block-design module references) around
//   hrtf_retriever. See hrtf_retriever.sv for details. The integer parameters
//   are exposed with the same defaults. HRTF_L_FNAME / HRTF_R_FNAME (strings)
//   are not exposed: the module's defaults already pick the right path for
//   simulation and synthesis (hrtf_l.mem / hrtf_r.mem); change them in
//   hrtf_retriever.sv.
//
//   Plain Verilog ports can't be packed 2-D arrays, so o_hrtf_l / o_hrtf_r are
//   flat NUM_COEFFS*COEFF_WIDTH-bit vectors with coefficient k in
//   [k*COEFF_WIDTH +: COEFF_WIDTH] (coefficient 0 in the low bits). That is the
//   layout fir_128_w expects on its coeffs port, so they connect directly.
//
//   Clock:  clk  - 100 MHz system clock
//   Reset:  rst  - active high, synchronous to clk
//
//   i_angle   : head-relative source angle in degrees (quantized in 5-degree
//               steps internally)
//   o_hrtf_l  : left-ear HRTF coefficients (signed Q1.15)
//   o_hrtf_r  : right-ear HRTF coefficients (signed Q1.15)
// ============================================================================
module hrtf_retriever_w #(
    parameter COEFF_WIDTH     = 16,
    parameter COEFFS_PER_LINE = 4,
    parameter NUM_COEFFS      = 128
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire                                clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire                                rst,
    input  wire [15:0]                         i_angle,
    output wire [NUM_COEFFS*COEFF_WIDTH-1:0]   o_hrtf_l,
    output wire [NUM_COEFFS*COEFF_WIDTH-1:0]   o_hrtf_r
);

    hrtf_retriever #(
        .COEFF_WIDTH(COEFF_WIDTH),
        .COEFFS_PER_LINE(COEFFS_PER_LINE),
        .NUM_COEFFS(NUM_COEFFS)
    ) u_hrtf_retriever (
        .clk(clk),
        .rst(rst),
        .i_angle(i_angle),
        .o_hrtf_l(o_hrtf_l),
        .o_hrtf_r(o_hrtf_r)
    );

endmodule

`default_nettype wire
