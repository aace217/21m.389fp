`timescale 1ns / 1ps
`default_nettype none

// Transposed-form FIR. Coefficients are Q1.15 (COEFF_FRAC fractional bits),
// so the output is at the same scale as the input. Taps keep full precision;
// the result is rounded and saturated to DATA_WIDTH bits.
//
// Latency: data_out = y[n] and data_out_valid pulses for one cycle, 2 clocks
// after sample x[n] is accepted. The first valid output is for the
// NUM_COEFFS-th sample (all taps filled with real samples).
module fir_128
    #(
        parameter int NUM_COEFFS = 128,
        parameter int COEFF_WIDTH = 16,
        parameter int DATA_WIDTH = 16,
        parameter int COEFF_FRAC = 15
    )
    (
        input  wire clk,
        input  wire rst,
        input  wire signed [DATA_WIDTH-1:0] data_in,
        input  wire data_in_valid,
        input  wire signed [NUM_COEFFS-1:0][COEFF_WIDTH-1:0] coeffs,
        output logic signed [DATA_WIDTH-1:0] data_out,
        output logic data_out_valid
    );

    // full-precision accumulator: product width + log2(NUM_COEFFS) growth
    localparam int PROD_W = DATA_WIDTH + COEFF_WIDTH;
    localparam int ACC_W  = PROD_W + $clog2(NUM_COEFFS);
    localparam int RND_W  = ACC_W - COEFF_FRAC;

    if (COEFF_FRAC < 1 || COEFF_FRAC >= ACC_W - DATA_WIDTH) begin : g_frac_check
        $error("fir_128: COEFF_FRAC out of range");
    end

    // ff[0] is the output end, ff[NUM_COEFFS-1] is the input end
    logic signed [ACC_W-1:0] ff [NUM_COEFFS];

    // fill tracker: bit NUM_COEFFS-2 is high once NUM_COEFFS-1 samples have been accepted
    logic [NUM_COEFFS-2:0] output_pipe;

    // one multiply-accumulate stage per tap
    genvar i;
    generate
        for (i = 0; i < NUM_COEFFS; i++) begin : g_tap
            logic signed [PROD_W-1:0] prod;
            assign prod = data_in * $signed(coeffs[i]);

            always_ff @(posedge clk) begin
                if (rst) begin
                    ff[i] <= '0;
                end else if (data_in_valid) begin
                    if (i == NUM_COEFFS-1) begin
                        ff[i] <= prod;
                    end else begin
                        ff[i] <= prod + ff[i+1];
                    end
                end
            end
        end
    endgenerate

    // round (half up) and drop the Q1.15 fractional bits, then saturate
    localparam logic signed [ACC_W-1:0] RND_HALF = ACC_W'(1) <<< (COEFF_FRAC-1);
    localparam logic signed [RND_W-1:0] OUT_MAX  = (RND_W'(1) <<< (DATA_WIDTH-1)) - 1;
    localparam logic signed [RND_W-1:0] OUT_MIN  = -(RND_W'(1) <<< (DATA_WIDTH-1));

    logic signed [ACC_W-1:0] rounded;
    logic signed [RND_W-1:0] scaled;

    assign rounded = ff[0] + RND_HALF;
    assign scaled  = rounded[ACC_W-1:COEFF_FRAC];

    // output register and valid pipeline
    logic ff_valid;  // ff[0] holds a fresh y[n] with all taps filled

    always_ff @(posedge clk) begin
        if (rst) begin
            data_out       <= '0;
            data_out_valid <= 1'b0;
            ff_valid       <= 1'b0;
            output_pipe    <= '0;
        end else begin
            ff_valid <= data_in_valid && output_pipe[NUM_COEFFS-2];
            if (data_in_valid) begin
                output_pipe <= {output_pipe[NUM_COEFFS-3:0], 1'b1};
            end

            data_out_valid <= ff_valid;
            if (ff_valid) begin
                if      (scaled > OUT_MAX) data_out <= OUT_MAX[DATA_WIDTH-1:0];
                else if (scaled < OUT_MIN) data_out <= OUT_MIN[DATA_WIDTH-1:0];
                else                       data_out <= scaled[DATA_WIDTH-1:0];
            end
        end
    end

endmodule

`default_nettype wire
