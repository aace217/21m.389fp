`timescale 1ns / 1ps
`default_nettype none

module fir_128
    #(
        parameter int NUM_COEFFS = 128,
        parameter int COEFF_WIDTH = 16
    )
    (
        input  wire clk,
        input  wire rst,
        input  wire signed [31:0] data_in,
        input  wire data_in_valid,
        input  wire signed [NUM_COEFFS-1:0][COEFF_WIDTH-1:0] coeffs,
        output logic signed [31:0] data_out,
        output logic data_out_valid
    );

    // ff[0] is the output end, ff[NUM_COEFFS-1] is the input end
    logic signed [31:0] ff [NUM_COEFFS];

    // Fill tracker: bit NUM_COEFFS goes high after NUM_COEFFS+1 valid samples and stays high
    logic [NUM_COEFFS:0] output_pipe;

    // one multiply-accumulate stage per tap
    genvar i;
    generate
        for (i = 0; i < NUM_COEFFS; i++) begin : g_tap
            always_ff @(posedge clk) begin
                if (rst) begin
                    ff[i] <= '0;
                end else if (data_in_valid) begin
                    if (i == NUM_COEFFS-1) begin
                        ff[i] <= data_in * $signed(coeffs[i]);
                    end else begin
                        ff[i] <= (data_in * $signed(coeffs[i])) + ff[i+1];
                    end
                end
            end
        end
    endgenerate

    // output register and valid pipeline
    always_ff @(posedge clk) begin
        if (rst) begin
            data_out       <= '0;
            data_out_valid <= 1'b0;
            output_pipe    <= '0;
        end else begin
            if (data_in_valid) begin
                data_out    <= ff[0];
                output_pipe <= {output_pipe[NUM_COEFFS-1:0], 1'b1};
            end
            data_out_valid <= output_pipe[NUM_COEFFS];
        end
    end

endmodule

`default_nettype wire