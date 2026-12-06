module video_sig_gen
#(
  parameter ACTIVE_H_PIXELS = 1280,
  parameter H_FRONT_PORCH = 110,
  parameter H_SYNC_WIDTH = 40,
  parameter H_BACK_PORCH = 220,
  parameter ACTIVE_LINES = 720,
  parameter V_FRONT_PORCH = 5,
  parameter V_SYNC_WIDTH = 5,
  parameter V_BACK_PORCH = 20,
  parameter FPS = 60)
(
  input wire pixel_clk,
  input wire rst,
  output logic [$clog2(TOTAL_PIXELS)-1:0] h_count,
  output logic [$clog2(TOTAL_LINES)-1:0] v_count,
  output logic v_sync, //vertical sync out
  output logic h_sync, //horizontal sync out
  output logic active_draw,
  output logic new_frame, //single cycle enable signal
  output logic [5:0] frame_count); //frame

  localparam TOTAL_PIXELS = ACTIVE_H_PIXELS + H_FRONT_PORCH + H_SYNC_WIDTH + H_BACK_PORCH; //figure this out
  localparam TOTAL_LINES = ACTIVE_LINES + V_FRONT_PORCH + V_SYNC_WIDTH + V_BACK_PORCH; //figure this out

  //your code here

  // combinational intermediate signals
  logic end_of_hline;
  assign end_of_hline = h_count == (TOTAL_PIXELS - 1);
  logic end_of_frame;
  assign end_of_frame = (v_count == (TOTAL_LINES - 1)) & end_of_hline;

  // combinationally-assigned outputs
  assign active_draw = (h_count < ACTIVE_H_PIXELS) & (v_count < ACTIVE_LINES) & ~rst;
  assign h_sync = (h_count > (ACTIVE_H_PIXELS + H_FRONT_PORCH - 1)) & (h_count < (ACTIVE_H_PIXELS + H_FRONT_PORCH + H_SYNC_WIDTH)) & ~rst;
  assign v_sync = (v_count > (ACTIVE_LINES + V_FRONT_PORCH - 1)) & (v_count < (ACTIVE_LINES + V_FRONT_PORCH + V_SYNC_WIDTH)) & ~rst;

  assign new_frame = (h_count == ACTIVE_H_PIXELS) & (v_count == ACTIVE_LINES - 1) & ~rst; 

  // sequentially-assigned outputs
  always_ff @(posedge pixel_clk) begin
    if (rst) begin
      h_count <= '0;
      v_count <= '0;
      frame_count <= '0;
    end else begin
        // h and v count
      if (end_of_hline) begin
        h_count <= '0;
        v_count <= end_of_frame ? '0 : v_count + 1'b1;
      end else begin
        h_count <= h_count + 1'b1;
      end

      // need to look for this a cycle early
      if ((h_count == ACTIVE_H_PIXELS - 1) & (v_count == ACTIVE_LINES - 1)) begin
        frame_count <= frame_count == FPS - 1 ? '0 : frame_count + 1'b1;
      end 
    end
  end
  

endmodule
