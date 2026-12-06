`timescale 1ns / 1ps
`default_nettype none

module tm_choice (
        input wire [7:0] d, //data byte in
        output logic [8:0] q_m //transition minimized output
    );
    
    logic [3:0] sumones;
    always_comb begin
        q_m[0] = d[0];
        sumones = $countones(d);
        if ((sumones > 4'b0100) | ((sumones == 4'b0100) & ~d[0])) begin
            for (int i = 1; i < 8; i++) begin
                q_m[i] = ~(q_m[i-1] ^ d[i]);
            end
          q_m[8] = 1'b0;
        end else begin
            for (int i = 1; i < 8; i++) begin
                q_m[i] = q_m[i-1] ^ d[i];
            end  
            q_m[8] = 1'b1;
        end    
     end        
endmodule

module tmds_encoder(
        input wire clk,
        input wire rst,
        input wire [7:0] video_data,  // video data (red, green or blue)
        input wire [1:0] control,   //for blue set to {vs,hs}, else will be 0
        input wire video_enable,    //choose between control (0) or video (1)
        output logic [9:0] tmds
    );
    logic [8:0] q_m;
 
    tm_choice mtm(
        .d(video_data),
        .q_m(q_m)
    );
 
  //your code here.
  // MY CODE WILL HAVE WIDER TABS 

    logic [4:0] tally;
    logic [4:0] nzeros;
    logic [4:0] nones;

    assign nones = $countones(q_m[7:0]);
    assign nzeros = 4'd8 - nones; // bc qm is a 9-bit signal
    
    logic check_1;
    assign check_1 = (tally == 0) | (nzeros == nones);
    logic check_2b; // if we followed FALSE at check 2
    assign check_2b = ((~tally[4]) & (nones > nzeros)) | ((tally[4]) & (nzeros > nones)); // using two's complement trick here

    always_ff @(posedge clk) begin
        if (rst) begin
            tmds <= '0;
            tally <= '0;
        end else begin
            if (~video_enable) begin
                tally <= '0;
                case (control)
                    2'b00 : tmds <= 10'b1101010100; 
                    2'b01 : tmds <= 10'b0010101011;
                    2'b10 : tmds <= 10'b0101010100;
                    2'b11 : tmds <= 10'b1010101011;
                endcase
            end else begin
                // normal behavior in here
                if (check_1) begin
                    tmds[9] <= ~q_m[8];
                    tmds[8] <= q_m[8];

                    if (~q_m[8]) begin
                        tmds[7:0] <= ~q_m[7:0];
                        tally <= tally + (nzeros - nones);
                    end else begin
                        tmds[7:0] <= q_m[7:0];
                        tally <= tally + (nones - nzeros);
                    end
                end else begin
                    // check 2b
                    if (check_2b) begin
                        tmds[9] <= 1'b1;
                        tmds[8] <= q_m[8];
                        tmds[7:0] <= ~q_m[7:0];
                        tally <= tally + (q_m[8] << 1) + (nzeros - nones);
                    end else begin
                        tmds[9] <= 1'b0;
                        tmds[8] <= q_m[8];
                        tmds[7:0] <= q_m[7:0];
                        tally <= tally - ((!q_m[8]) << 1) + (nones - nzeros);
                    end
                end
            end
        end            
    end 

endmodule
 
`default_nettype wire
