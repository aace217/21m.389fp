`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// test_wave_w
//   Plain-Verilog wrapper (for block-design module references) around
//   test_wave. See test_wave.sv for details. WAVE_FNAME (a string) is not
//   exposed: the module's default picks the right path for simulation and
//   synthesis (test_wave.mem).
//
//   Clock:  clk  - 74.25 MHz system clock (CLK_HZ)
//   Reset:  rst  - active high, synchronous to clk
//
//   sample    : 16-bit SIGNED (two's complement) 440 Hz sine centered at 0
//               (peak amplitude 0x4000). Feed to fir_128 / max5216_*, which
//               handle the DAC bias.
//   valid_out : one-clock strobe, once per CLK_HZ*440/(SR*FREQ_HZ) clocks
//               (9281 clocks = ~8 kHz by default), marking a fresh sample
// ============================================================================
module test_wave_w #(
    parameter N_SAMPLES = 8000,
    parameter CLK_HZ    = 74_250_000,
    parameter SR        = 8000,
    parameter FREQ_HZ   = 440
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
        .SR(SR),
        .FREQ_HZ(FREQ_HZ)
    ) u_test_wave (
        .clk(clk),
        .rst(rst),
        .sample(sample),
        .valid_out(valid_out)
    );

endmodule

`default_nettype wire
