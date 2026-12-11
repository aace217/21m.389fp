`timescale 1ns / 1ps

`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else 
`define FPATH(X) `"../data/X`"
`endif

// ============================================================================
// test_wave
//   440 Hz sine test tone, following the scheme of sine_example.sv:
//     - data/test_wave.mem holds 8000 precomputed samples = 1 second of a
//       440 Hz sine at 8 kHz (exactly 440 cycles, so the wrap is seamless),
//       stored as signed 16-bit two's complement: 16'h4000*sin(...), i.e.
//       centered at 0 with a peak amplitude of a quarter of full scale
//       (range -0x4000..+0x4000). Same format as sound.sv / crumble.mem and
//       what fir_128 expects; max5216_tx adds the DC bias (flips the sign
//       bit) itself, so do NOT bias the signal here.
//     - the table is read at CYCLES_TO_WAIT = CLK_HZ*440 / (8000*FREQ_HZ)
//       clocks per sample (same formula as sine_example.sv, done in 64-bit
//       math so CLK_HZ*440 can't overflow, truncated once at the end).
//       FREQ_HZ = 440, SR = 8000, CLK_HZ = 74.25 MHz -> 9281 clocks per
//       sample (9281.25 truncated: 8000.27 Hz, 440.015 Hz tone).
//       (Other FREQ_HZ values transpose the stored 440 Hz tone by changing
//       the read rate.)
//
//   sample changes only when valid_out pulses (once every CYCLES_TO_WAIT
//   clocks, for exactly one clock), and holds its value in between.
// ============================================================================
module test_wave #(
        parameter WAVE_FNAME = `FPATH(test_wave.mem),
        parameter N_SAMPLES = 8000,
        parameter CLK_HZ = 74_250_000,
        parameter SR = 8000,
        parameter FREQ_HZ = 440
    )(
        input logic clk,
        input logic rst,
        output logic [15:0] sample,
        output logic valid_out
    );

    localparam int CYCLES_TO_WAIT = (64'(CLK_HZ) * 440) / (SR * FREQ_HZ);

    logic [$clog2(N_SAMPLES)-1:0] sample_count;
    logic [$clog2(CYCLES_TO_WAIT)-1:0] counter;
    logic [15:0] dout;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(16),
        .RAM_DEPTH(N_SAMPLES),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(WAVE_FNAME)
    ) test_wave_mem (
        .addra(sample_count),
        .dina('0),
        .clka(clk),
        .wea(1'b0),
        .ena(1'b1),
        .rsta(rst),
        .regcea(1'b1),
        .douta(dout)
    );

    // sample_count is stable for CYCLES_TO_WAIT clocks, so dout (2-clock read
    // latency) has long settled to BRAM[smple_count] when the tick captures it
    always_ff @(posedge clk) begin
        if (rst) begin
            sample_count <= '0;
            counter <= '0;
            sample <= 16'h0000;     // zero = silence
            valid_out <= 1'b0;
        end else if (counter == CYCLES_TO_WAIT - 1) begin
            counter <= '0;
            sample <= dout;
            valid_out <= 1'b1;
            sample_count <= (sample_count == N_SAMPLES - 1) ? '0 : sample_count + 1'b1;
        end else begin
            counter <= counter + 1'b1;
            valid_out <= 1'b0;
        end
    end

endmodule
