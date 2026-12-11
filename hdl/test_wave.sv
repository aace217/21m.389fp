`timescale 1ns / 1ps

`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else 
`define FPATH(X) `"../data/X`"
`endif

// ============================================================================
// test_wave  (DAC "spam" version)
//   Sine test tone from a 32-entry BRAM (data/test_wave.mem), stored as
//   unsigned offset-binary: 16'h8000 + 16'h4000 * sin(2*pi*n/32), i.e. a DC
//   bias of half of full scale and a peak amplitude of a quarter of full
//   scale (range 0x4000..0xC000). This is already the format the MAX5216
//   wants, so do NOT flip the sign bit downstream.
//
//   Deliberately NOT rate limited: the table index advances EVERY clock and
//   valid_out is held high (after reset), so a new sample is presented on
//   every clock. At 100 MHz that is a 100e6 / 32 = 3.125 MHz tone, and a
//   downstream DAC writer will see sample_valid constantly (it drops samples
//   that arrive while it is busy).
// ============================================================================
module test_wave #(
        parameter WAVE_FNAME = `FPATH(test_wave.mem),
        parameter N_SAMPLES = 32
    )(
        input logic clk,
        input logic rst,
        output logic [15:0] sample,
        output logic valid_out
    );

    logic [$clog2(N_SAMPLES)-1:0] mem_i;
    logic [15:0] dout;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(16),
        .RAM_DEPTH(N_SAMPLES),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(WAVE_FNAME)
    ) test_wave_mem (
        .addra(mem_i),
        .dina('0),
        .clka(clk),
        .wea(1'b0),
        .ena(1'b1),
        .rsta(rst),
        .regcea(1'b1),
        .douta(dout)
    );

    // The index steps every clock; the BRAM (2-clock read latency) is simply
    // pipelined, so the output is the table delayed by a fixed 2 clocks.
    always_ff @(posedge clk) begin
        if (rst) begin
            mem_i <= '0;
            sample <= 16'h8000;     // mid-scale = DC bias, i.e. silence
            valid_out <= 1'b0;
        end else begin
            mem_i <= (mem_i == N_SAMPLES - 1) ? '0 : mem_i + 1'b1;
            sample <= dout;
            valid_out <= 1'b1;
        end
    end

endmodule
