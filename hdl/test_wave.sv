`timescale 1ns / 1ps

`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else 
`define FPATH(X) `"../data/X`"
`endif

// ============================================================================
// test_wave
//   500 Hz sine test tone at a 16 kHz sample rate (SR / N = 16000 / 32 = 500).
//   One period is stored in a 32-entry BRAM (data/test_wave.mem) as unsigned
//   offset-binary: 16'h8000 + 16'h4000 * sin(2*pi*n/32), i.e. a DC bias of
//   half of full scale and a peak amplitude of a quarter of full scale
//   (range 0x4000..0xC000). This is already the format the MAX5216 wants, so
//   do NOT flip the sign bit downstream.
//
//   sample changes only when valid_out pulses (once every CLK_HZ/SR clocks,
//   for exactly one clock), and holds its value in between.
// ============================================================================
module test_wave #(
        parameter WAVE_FNAME = `FPATH(test_wave.mem),
        parameter N_SAMPLES = 32,
        parameter CLK_HZ = 100_000_000,
        parameter SR = 16000
    )(
        input logic clk,
        input logic rst,
        output logic [15:0] sample,
        output logic valid_out
    );

    localparam CYCLES_TO_WAIT = CLK_HZ / SR;

    logic [$clog2(N_SAMPLES)-1:0] mem_i;
    logic [$clog2(CYCLES_TO_WAIT)-1:0] counter;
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

    // mem_i is stable for CYCLES_TO_WAIT clocks, so dout (2-clock read latency)
    // has long settled to BRAM[mem_i] when the tick captures it.
    always_ff @(posedge clk) begin
        if (rst) begin
            mem_i <= '0;
            counter <= '0;
            sample <= 16'h8000;     // mid-scale = DC bias, i.e. silence
            valid_out <= 1'b0;
        end else if (counter == CYCLES_TO_WAIT - 1) begin
            counter <= '0;
            sample <= dout;
            valid_out <= 1'b1;
            mem_i <= (mem_i == N_SAMPLES - 1) ? '0 : mem_i + 1'b1;
        end else begin
            counter <= counter + 1'b1;
            valid_out <= 1'b0;
        end
    end

endmodule
