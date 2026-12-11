`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// test_wave_w
//   Plain-Verilog wrapper (for block-design module references) around
//   test_wave. See test_wave.sv for details. WAVE_FNAME (a string) is not
//   exposed: the module's default picks the right path for simulation and
//   synthesis (test_wave.mem).
//
//   Clock:  clk  - 100 MHz system clock (CLK_HZ)
//   Reset:  rst  - active high, synchronous to clk
//
//   sample    : 16-bit UNSIGNED offset-binary 500 Hz sine (DC bias 0x8000,
//               peak amplitude 0x4000). Feed straight to the DAC; do not flip
//               the sign bit.
//   valid_out : one-clock strobe, SR times per second (16 kHz), marking a
//               fresh sample
// ============================================================================
module test_wave_w #(
    parameter N_SAMPLES = 32,
    parameter CLK_HZ    = 100_000_000,
    parameter SR        = 16000
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire        clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire        rst,
    output wire [15:0] sample,
    output wire        valid_out
);

    test_wave #(
        .N_SAMPLES(N_SAMPLES),
        .CLK_HZ(CLK_HZ),
        .SR(SR)
    ) u_test_wave (
        .clk(clk),
        .rst(rst),
        .sample(sample),
        .valid_out(valid_out)
    );

endmodule

`default_nettype wire
