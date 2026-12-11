`timescale 1ns / 1ps

`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else 
`define FPATH(X) `"../data/X`"
`endif

module hrtf_retriever #(
        parameter HRTF_L_FNAME = `FPATH(hrtf_l.mem),
        parameter HRTF_R_FNAME = `FPATH(hrtf_r.mem),
        parameter COEFF_WIDTH = 16,
        parameter COEFFS_PER_LINE = 4,
        parameter NUM_COEFFS = 128
    )(
        input logic clk,
        input logic rst,
        input logic [15:0] i_angle, // THIS IS A PLACEHOLDER, do not know details of this signal yet.
        output logic [NUM_COEFFS-1:0] [COEFF_WIDTH-1:0] o_hrtf_l,
        output logic [NUM_COEFFS-1:0] [COEFF_WIDTH-1:0] o_hrtf_r
    );

    logic [15:0] angle_div_old;
    logic [15:0] angle_div;
    assign angle_div = i_angle / 5; // angle / 5 * 128

    typedef enum {
        IDLE = 0, // waiting
        READ = 1,  // reading from BRAMs (128 cylces)
        FINAL_READ = 2, // edge cases for reading from BRAMs
        REGISTER = 3 // registering output
    } hrtf_state;

    hrtf_state state;

    // block rams
    // these BRAMS will contain "chunks" of HRTF coefficients, defined by the parameter
    // COEFFS_PER_LINE. this is in effort to slightly reduce latency of the module
    // and make it simpler. each BRAM line contains COEFFS_PER_LINE contiguous coefficients,
    // which are then read into packed arrays of coefficients.
    localparam COEFF_MEM_DEPTH = (NUM_COEFFS / COEFFS_PER_LINE) * 72;
    logic [$clog2(COEFF_MEM_DEPTH)-1:0] mem_read_i; // read index
    logic [$clog2(NUM_COEFFS/COEFFS_PER_LINE):0] i; // tracks number of reads. NOT SUBBING 1 bc we need a few extra counts.
    logic [NUM_COEFFS-1:0] [COEFF_WIDTH-1:0] hrtf_l_tmp;
    logic [NUM_COEFFS-1:0] [COEFF_WIDTH-1:0] hrtf_r_tmp;
    logic [COEFF_WIDTH*COEFFS_PER_LINE-1:0] hrtf_l_dout;
    logic [COEFF_WIDTH*COEFFS_PER_LINE-1:0] hrtf_r_dout;
    logic brams_en;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(COEFF_WIDTH * COEFFS_PER_LINE),
        .RAM_DEPTH(COEFF_MEM_DEPTH),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(HRTF_L_FNAME)
    ) hrtf_l_mem (
        .addra(mem_read_i),
        .dina(1'b0),
        .clka(clk),
        .wea(1'b0),
        .ena(brams_en),
        .rsta(rst),
        .regcea(1'b1),
        .douta(hrtf_l_dout)
    );

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(COEFF_WIDTH * COEFFS_PER_LINE),
        .RAM_DEPTH(COEFF_MEM_DEPTH),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(HRTF_R_FNAME)
    ) hrtf_r_mem (
        .addra(mem_read_i),
        .dina(1'b0),
        .clka(clk),
        .wea(1'b0),
        .ena(brams_en),
        .rsta(rst),
        .regcea(1'b1),
        .douta(hrtf_r_dout)
    );

    // instantaneous changes based on angle, but it's quantized a bit by the / 5
    // hopefuly will be enough to avoid very rapid switching that could make it
    // seem like the sound is moving back and forth when it shouldn't be
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            angle_div_old <= '0;

            mem_read_i <= '0;
            i <= '0;
            brams_en <= 1'b0;
            hrtf_r_tmp <= '0;
            hrtf_l_tmp <= '0;

            o_hrtf_l <= '0;
            o_hrtf_r <= '0;
        end else begin
            case (state)
                IDLE : begin
                    angle_div_old <= angle_div;
                    if (angle_div != angle_div_old) begin
                        mem_read_i <= angle_div * (NUM_COEFFS / COEFFS_PER_LINE);
                        i <= '0;
                        brams_en <= 1'b1;
                        state <= READ;
                    end else begin
                        brams_en <= 1'b0;
                    end
                end
                
                READ : begin
                    mem_read_i <= mem_read_i + 1;
                    i <= i + 1; 

                    // shift buffer logic - first req is IN at i=0.
                    // so we get it back at i=2.
                    if (i > 1) begin
                        // newer values shifted in later - grab everything except bottom
                        hrtf_l_tmp <= {hrtf_l_dout, hrtf_l_tmp[(NUM_COEFFS-1):COEFFS_PER_LINE]};
                        hrtf_r_tmp <= {hrtf_r_dout, hrtf_r_tmp[(NUM_COEFFS-1):COEFFS_PER_LINE]};
                    end

                    // last one, state change logic
                    if (i == (NUM_COEFFS / COEFFS_PER_LINE)-1) begin
                        state <= FINAL_READ;
                    end
                end

                FINAL_READ : begin
                    i <= i + 1; 
                    // all bram reqs are already in, so we don't need to add more.
                    
                    // continuing shift buffer logic
                    hrtf_l_tmp <= {hrtf_l_dout, hrtf_l_tmp[(NUM_COEFFS-1):COEFFS_PER_LINE]}; 
                    hrtf_r_tmp <= {hrtf_r_dout, hrtf_r_tmp[(NUM_COEFFS-1):COEFFS_PER_LINE]};

                    // last one, state change logic
                    if (i == (NUM_COEFFS / COEFFS_PER_LINE)+1) begin
                        state <= REGISTER;
                        brams_en <= 1'b0;
                    end
                end
                
                REGISTER : begin
                    brams_en <= 1'b0;
                    o_hrtf_l <= hrtf_l_tmp;
                    o_hrtf_r <= hrtf_r_tmp;
                    state <= IDLE;
                    i <= 0;
                end
            endcase
        end
    end

endmodule
