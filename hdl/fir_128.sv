`timescale 1ns / 1ps
`default_nettype none

// Serial multiply-accumulate FIR: one DSP48 per filter instead of one per tap.
// Coefficients are Q1.15 (COEFF_FRAC fractional bits), so the output is at the
// same scale as the input. The accumulator keeps full precision; the result is
// rounded and saturated to DATA_WIDTH bits.
//
// Operation: each accepted sample is written into a circular history buffer
// and the coeffs port is latched (so the retriever may change it at any time
// without corrupting a computation in flight). A small FSM then walks the
// NUM_COEFFS taps, one multiply-accumulate per clock:
//     y[n] = sum_k coeffs[k] * x[n-k]
//
// Latency: data_out_valid pulses for one cycle LATENCY (= NUM_COEFFS + 3)
// clocks after x[n] is accepted. The first valid output is for the
// NUM_COEFFS-th sample (all taps filled with real samples).
//
// Rate limit: a new sample must not be presented until the previous one has
// finished its NUM_COEFFS + 2 clock multiply-accumulate pass. A sample that
// arrives while busy is dropped (and flagged with $error in simulation). At
// the 16 kHz / 100 MHz used here samples are 6250 clocks apart.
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
    localparam int AW     = $clog2(NUM_COEFFS);

    if (COEFF_FRAC < 1 || COEFF_FRAC >= ACC_W - DATA_WIDTH) begin : g_frac_check
        $error("fir_128: COEFF_FRAC out of range");
    end

    // ------------------------------------------------------------------
    // control: accept, history write, coefficient latch
    // ------------------------------------------------------------------
    logic busy;                  // issuing taps (k counting)
    logic v1, v2;                // pipeline valids: operand regs / product reg
    logic last1, last2;          // the in-flight tap is the final one
    logic [AW-1:0] k;            // tap being issued
    logic [AW-1:0] newest;       // history index of the most recent sample
    logic [AW-1:0] fill_cnt;     // samples accepted, saturating at NUM_COEFFS-1
    logic fill_ok;               // the sample being processed is the NUM_COEFFS-th or later

    wire in_flight = busy | v1 | v2;
    wire accept    = data_in_valid & ~in_flight;

    wire [AW-1:0] newest_nxt = (newest == AW'(NUM_COEFFS-1)) ? '0 : newest + 1'b1;

    // history buffer (no reset so it maps to RAM; stale contents are never
    // used because fill_ok gates the output)
    logic signed [DATA_WIDTH-1:0] hist [NUM_COEFFS];
    always_ff @(posedge clk) begin
        if (accept) hist[newest_nxt] <= data_in;
    end

    // coefficients held for the duration of one computation
    logic signed [NUM_COEFFS-1:0][COEFF_WIDTH-1:0] coeff_lat;
    always_ff @(posedge clk) begin
        if (accept) coeff_lat <= coeffs;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            busy     <= 1'b0;
            k        <= '0;
            newest   <= AW'(NUM_COEFFS-1);
            fill_cnt <= '0;
            fill_ok  <= 1'b0;
        end else begin
            if (accept) begin
                busy    <= 1'b1;
                k       <= '0;
                newest  <= newest_nxt;
                fill_ok <= (fill_cnt == AW'(NUM_COEFFS-1));
                if (fill_cnt != AW'(NUM_COEFFS-1)) fill_cnt <= fill_cnt + 1'b1;
            end else if (busy) begin
                k <= k + 1'b1;
                if (k == AW'(NUM_COEFFS-1)) busy <= 1'b0;
            end
        end
    end

`ifndef SYNTHESIS
    always @(posedge clk) begin
        if (!rst && data_in_valid && in_flight)
            $error("fir_128: sample dropped, arrived while previous sample still computing");
    end
`endif

    // ------------------------------------------------------------------
    // MAC pipeline: operand regs -> product reg -> accumulator (one DSP48)
    // ------------------------------------------------------------------
    // history index of x[n-k], wrapping around the circular buffer
    wire [AW:0] rd_wide = (newest >= k) ? {1'b0, newest} - {1'b0, k}
                                        : {1'b0, newest} + (AW+1)'(NUM_COEFFS) - {1'b0, k};
    wire [AW-1:0] rd_addr = rd_wide[AW-1:0];

    logic signed [DATA_WIDTH-1:0]  x_r;
    logic signed [COEFF_WIDTH-1:0] c_r;
    (* use_dsp = "yes" *) logic signed [PROD_W-1:0] p_r;
    logic signed [ACC_W-1:0] acc;

    always_ff @(posedge clk) begin
        x_r <= hist[rd_addr];
        c_r <= coeff_lat[k];
        p_r <= x_r * c_r;
        if (accept)  acc <= '0;
        else if (v2) acc <= acc + p_r;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            v1    <= 1'b0;
            v2    <= 1'b0;
            last1 <= 1'b0;
            last2 <= 1'b0;
        end else begin
            v1    <= busy;
            last1 <= busy && (k == AW'(NUM_COEFFS-1));
            v2    <= v1;
            last2 <= last1;
        end
    end

    // ------------------------------------------------------------------
    // round (half up) and drop the Q1.15 fractional bits, then saturate
    // ------------------------------------------------------------------
    localparam logic signed [ACC_W-1:0] RND_HALF = ACC_W'(1) <<< (COEFF_FRAC-1);
    localparam logic signed [RND_W-1:0] OUT_MAX  = (RND_W'(1) <<< (DATA_WIDTH-1)) - 1;
    localparam logic signed [RND_W-1:0] OUT_MIN  = -(RND_W'(1) <<< (DATA_WIDTH-1));

    logic signed [ACC_W-1:0] rounded;
    logic signed [RND_W-1:0] scaled;

    assign rounded = acc + RND_HALF;
    assign scaled  = rounded[ACC_W-1:COEFF_FRAC];

    logic ff_valid;  // acc holds a finished y[n] with all taps filled

    always_ff @(posedge clk) begin
        if (rst) begin
            data_out       <= '0;
            data_out_valid <= 1'b0;
            ff_valid       <= 1'b0;
        end else begin
            ff_valid       <= v2 && last2 && fill_ok;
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
