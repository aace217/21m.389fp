`timescale 1ns / 1ps

`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else 
`define FPATH(X) `"../data/X`"
`endif

module sound #(
        parameter SOUND_FNAME = `FPATH(crumble.mem),
        parameter N_SAMPLES = 53917,
        parameter CLK_HZ = 100_000_000,
        parameter SR = 16000
    )(
        input logic clk,
        input logic rst,
        output logic [15:0] sample,
        output logic valid_out
    );

    logic [$clog2(N_SAMPLES)-1:0] mem_i;
    localparam CYCLES_TO_WAIT = CLK_HZ / SR;
    logic [$clog2(CYCLES_TO_WAIT)-1:0] counter;
    logic [15:0] dout;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(16),
        .RAM_DEPTH(N_SAMPLES),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(SOUND_FNAME)
    ) sound_mem (
        .addra(mem_i),
        .dina('0),
        .clka(clk),
        .wea(1'b0),
        .ena(1'b1),
        .rsta(rst),
        .regcea(1'b1),
        .douta(dout)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            mem_i <= '0;
            counter <= '0;
            sample <= '0;
        end else begin
            if (counter == CYCLES_TO_WAIT - 1) begin
                if (mem_i == N_SAMPLES - 1) begin
                    mem_i <= '0;
                end else begin
                    mem_i <= mem_i + 1'b1;
                end
                counter <= '0;
                
                sample <= dout;
                valid_out <= 1'b1;
            end else begin 
                counter <= counter + 1'b1;
                valid_out <= 1'b0;
            end
        end

    end

endmodule
