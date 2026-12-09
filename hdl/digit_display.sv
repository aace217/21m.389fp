`timescale 1ns / 1ps
`default_nettype none

`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else /* ! SYNTHESIS */
`define FPATH(X) `"../data/X`"
`endif  /* ! SYNTHESIS */

// Renders a 3-digit decimal readout (0-359) of `angle`, top-left corner
// at (TEXT_X, TEXT_Y), using a BRAM-backed 5x7 font (one row of 5 pixels
// per word, addressed by digit*7+row, MSB = leftmost column). SCALE must
// be a power of 2 (SCALE_LOG2 = $clog2(SCALE)) -- each font pixel becomes
// a SCALE x SCALE block on screen.
//
// Fully pipelined, LATENCY = 6 cycles from h_count/v_count to text_on:
//   1: bounds, rel_x, rel_y
//   2: cell index/offset (compares against the fixed cell width, no
//      divider), font row
//   3: font column, digit select, font BRAM address
//   4-5: font BRAM (2-cycle read latency)
//   6: text_on
// `angle` is expected to change at most once per frame (draw_circle
// latches it on new_frame); the decimal digits are extracted over two
// register stages and are only meaningful ~2 cycles after it changes.
module digit_display #(
        parameter FONT_FNAME = `FPATH(font.mem),
        parameter TEXT_X = 1100,
        parameter TEXT_Y = 20,
        parameter SCALE = 4,
        parameter SCALE_LOG2 = 2,
        parameter CHAR_SPACING = 1  // blank font-pixel columns between digits
    ) (
        input wire clk, rst,
        input wire [10:0] h_count,
        input wire [9:0] v_count,
        input wire [15:0] angle,  // 0-359
        output logic text_on
    );

    localparam LATENCY = 6;

    localparam GLYPH_W = 5;
    localparam GLYPH_H = 7;
    localparam CELL_W = GLYPH_W + CHAR_SPACING;
    localparam CELL_PX = CELL_W * SCALE;
    localparam TEXT_W = CELL_PX * 3;
    localparam TEXT_H = GLYPH_H * SCALE;

    // ---------------------------------------------------------------
    // decimal digits of the angle (quasi-static), over two stages with
    // only compares/subtracts and a tiny /10, never a wide divider
    // ---------------------------------------------------------------
    logic [8:0] angle9;
    assign angle9 = angle[8:0];

    logic [3:0] hundreds_s1, hundreds, tens, ones;
    logic [7:0] rem_s1;

    always_ff @(posedge clk) begin
        if (rst) begin
            hundreds_s1 <= 4'd0;
            rem_s1 <= 8'd0;
            hundreds <= 4'd0;
            tens <= 4'd0;
            ones <= 4'd0;
        end else begin
            // stage 1: hundreds digit and remainder
            if (angle9 >= 9'd300) begin
                hundreds_s1 <= 4'd3;
                rem_s1 <= 8'(angle9 - 9'd300);
            end else if (angle9 >= 9'd200) begin
                hundreds_s1 <= 4'd2;
                rem_s1 <= 8'(angle9 - 9'd200);
            end else if (angle9 >= 9'd100) begin
                hundreds_s1 <= 4'd1;
                rem_s1 <= 8'(angle9 - 9'd100);
            end else begin
                hundreds_s1 <= 4'd0;
                rem_s1 <= 8'(angle9);
            end
            // stage 2: tens and ones from the (small) remainder
            hundreds <= hundreds_s1;
            tens <= 4'((rem_s1 / 8'd10) % 8'd10);
            ones <= 4'(rem_s1 % 8'd10);
        end
    end

    // ---------------------------------------------------------------
    // per-pixel pipeline
    // ---------------------------------------------------------------
    // stage 1
    logic in_bounds_s1;
    logic [10:0] rel_x_s1;
    logic [9:0] rel_y_s1;

    always_ff @(posedge clk) begin
        in_bounds_s1 <= (h_count >= TEXT_X) && (h_count < (TEXT_X + TEXT_W)) &&
                        (v_count >= TEXT_Y) && (v_count < (TEXT_Y + TEXT_H));
        rel_x_s1 <= h_count - TEXT_X;
        rel_y_s1 <= v_count - TEXT_Y;
    end

    // stage 2
    logic in_bounds_s2;
    logic [1:0] cell_idx_s2;
    logic [10:0] cell_x_s2;
    logic [2:0] font_row_s2;

    always_ff @(posedge clk) begin
        in_bounds_s2 <= in_bounds_s1;
        font_row_s2 <= 3'(rel_y_s1 >> SCALE_LOG2);
        if (rel_x_s1 >= 2 * CELL_PX) begin
            cell_idx_s2 <= 2'd2;
            cell_x_s2 <= rel_x_s1 - 2 * CELL_PX;
        end else if (rel_x_s1 >= CELL_PX) begin
            cell_idx_s2 <= 2'd1;
            cell_x_s2 <= rel_x_s1 - CELL_PX;
        end else begin
            cell_idx_s2 <= 2'd0;
            cell_x_s2 <= rel_x_s1;
        end
    end

    // stage 3
    logic [3:0] digit_sel;
    always_comb begin
        case (cell_idx_s2)
            2'd0: digit_sel = hundreds;
            2'd1: digit_sel = tens;
            default: digit_sel = ones;
        endcase
    end

    logic [2:0] font_col_w;
    assign font_col_w = 3'(cell_x_s2 >> SCALE_LOG2);

    logic in_glyph_s3;
    logic [2:0] font_col_s3;
    logic [6:0] font_addr_s3;

    always_ff @(posedge clk) begin
        in_glyph_s3 <= in_bounds_s2 && (font_col_w < GLYPH_W);
        font_col_s3 <= font_col_w;
        font_addr_s3 <= 7'(digit_sel * GLYPH_H + font_row_s2);
    end

    // stages 4-5: font BRAM, 2-cycle read latency
    logic [4:0] font_row_bits;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(5),
        .RAM_DEPTH(70),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(FONT_FNAME)
    ) font_BRAM (
        .addra(font_addr_s3),
        .dina(5'b0),
        .clka(clk),
        .wea(1'b0),
        .ena(1'b1),
        .rsta(rst),
        .regcea(1'b1),
        .douta(font_row_bits)
    );

    logic in_glyph_d;
    logic [2:0] font_col_d;

    pipeline #(.STAGES(2), .DATA_SIZE(1)) in_glyph_pipe (
        .clk(clk), .rst(rst), .in_val(in_glyph_s3), .out_val(in_glyph_d)
    );

    pipeline #(.STAGES(2), .DATA_SIZE(3)) font_col_pipe (
        .clk(clk), .rst(rst), .in_val(font_col_s3), .out_val(font_col_d)
    );

    // stage 6
    always_ff @(posedge clk) begin
        text_on <= in_glyph_d && font_row_bits[4 - font_col_d];
    end

endmodule

`default_nettype wire
