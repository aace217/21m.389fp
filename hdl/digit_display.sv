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
// The font BRAM has a 2-cycle read latency, so `text_on` is internally
// delayed by 2 cycles relative to h_count/v_count. Callers must delay any
// signal they combine text_on with (e.g. active_draw, other shapes) by
// the same 2 cycles -- e.g. with the `pipeline` module.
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

    localparam GLYPH_W = 5;
    localparam GLYPH_H = 7;
    localparam CELL_W = GLYPH_W + CHAR_SPACING;
    localparam TEXT_W = CELL_W * 3 * SCALE;
    localparam TEXT_H = GLYPH_H * SCALE;

    // decompose angle (0-359) into its 3 decimal digits
    logic [3:0] hundreds, tens, ones;
    assign hundreds = 4'((angle / 16'd100) % 16'd10);
    assign tens = 4'((angle / 16'd10) % 16'd10);
    assign ones = 4'(angle % 16'd10);

    logic in_bounds;
    assign in_bounds = (h_count >= TEXT_X) && (h_count < (TEXT_X + TEXT_W)) &&
                        (v_count >= TEXT_Y) && (v_count < (TEXT_Y + TEXT_H));

    logic [10:0] rel_x;
    logic [9:0] rel_y;
    assign rel_x = h_count - TEXT_X;
    assign rel_y = v_count - TEXT_Y;

    logic [1:0] cell_idx;
    logic [10:0] cell_x;
    assign cell_idx = 2'(rel_x / (CELL_W * SCALE));
    assign cell_x = rel_x - (cell_idx * (CELL_W * SCALE));

    logic [3:0] digit_sel;
    always_comb begin
        case (cell_idx)
            2'd0: digit_sel = hundreds;
            2'd1: digit_sel = tens;
            default: digit_sel = ones;
        endcase
    end

    logic [2:0] font_row, font_col;
    logic in_glyph;
    assign font_row = 3'(rel_y >> SCALE_LOG2);
    assign font_col = 3'(cell_x >> SCALE_LOG2);
    assign in_glyph = in_bounds && (font_col < GLYPH_W);

    logic [6:0] font_addr;
    assign font_addr = 7'(digit_sel * GLYPH_H + font_row);

    logic [4:0] font_row_bits;

    xilinx_single_port_ram_read_first #(
        .RAM_WIDTH(5),
        .RAM_DEPTH(70),
        .RAM_PERFORMANCE("HIGH_PERFORMANCE"),
        .INIT_FILE(FONT_FNAME)
    ) font_BRAM (
        .addra(font_addr),
        .dina(5'b0),
        .clka(clk),
        .wea(1'b0),
        .ena(1'b1),
        .rsta(rst),
        .regcea(1'b1),
        .douta(font_row_bits)
    );

    // font BRAM read latency is 2 cycles; delay everything else to match
    logic in_glyph_d;
    logic [2:0] font_col_d;

    pipeline #(.STAGES(2), .DATA_SIZE(1)) in_glyph_pipe (
        .clk(clk), .rst(rst), .in_val(in_glyph), .out_val(in_glyph_d)
    );

    pipeline #(.STAGES(2), .DATA_SIZE(3)) font_col_pipe (
        .clk(clk), .rst(rst), .in_val(font_col), .out_val(font_col_d)
    );

    assign text_on = in_glyph_d && font_row_bits[4 - font_col_d];

endmodule

`default_nettype wire
