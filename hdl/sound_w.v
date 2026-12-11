`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// sound_w
//   Plain-Verilog wrapper (for block-design module references) around sound.
//   See sound.sv for details. The integer parameters are exposed with the same
//   defaults. SOUND_FNAME (a string) is not exposed: the module's default
//   already picks the right path for simulation and synthesis (crumble.mem);
//   change it, and N_SAMPLES to match, in sound.sv.
//
//   Clock:  clk  - 100 MHz system clock (CLK_HZ)
//   Reset:  rst  - active high, synchronous to clk
//
//   sample    : 16-bit audio sample (two's complement; feed to fir_128_w
//               data_in, which treats it as signed)
//   valid_out : one-clock strobe, SR times per second (16 kHz), marking a
//               fresh sample
// ============================================================================
module sound_w #(
    parameter N_SAMPLES = 53917,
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

    sound #(
        .N_SAMPLES(N_SAMPLES),
        .CLK_HZ(CLK_HZ),
        .SR(SR)
    ) u_sound (
        .clk(clk),
        .rst(rst),
        .sample(sample),
        .valid_out(valid_out)
    );

endmodule

`default_nettype wire
