`default_nettype none
`timescale 1ns / 1ps

module pipeline #(
        parameter STAGES = 1,
        parameter DATA_SIZE = 1
    ) (
        input wire clk,
        input wire rst,
        input wire [DATA_SIZE-1:0] in_val,
        output logic [DATA_SIZE-1:0] out_val
    );
    logic [DATA_SIZE-1:0] pipe [STAGES-1:0];

    assign out_val = pipe[STAGES-1];

    always_ff @(posedge clk)begin
        if (rst) begin
            for (integer i = 0; i < STAGES; i = i + 1) begin
                pipe[i] <= 0;
            end
        end else begin
            pipe[0] <= in_val;
        end
        for (int i=1; i<STAGES; i = i+1)begin
            pipe[i] <= pipe[i-1];
        end
    end
endmodule

`default_nettype wire