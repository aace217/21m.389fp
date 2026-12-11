`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// max5216_tx
//   Serial transmitter for ONE MAX5216 16-bit DAC (MAX5216PMB1 Pmod).
//
//   Each pulse of sample_valid latches `sample` (signed 16-bit, e.g. the FIR
//   output) and sends it as one 24-bit "write through" word (MAX5214/MAX5216
//   datasheet, Table 2), MSB first:
//
//       [23:22] = 2'b01        control bits: write through (output updates on
//                              the 24th SCLK falling edge)
//       [21:6]  = sample ^ 0x8000   16 data bits, offset binary (the DAC code
//                              is unsigned: 0x0000 = 0 V, 0x8000 = VREF/2).
//                              Flipping the sign bit puts digital silence at
//                              mid-scale.
//       [5:0]   = 0            don't care
//
//   Bus protocol (datasheet p.3-4, 12-14):
//     - DIN is latched on the SCLK FALLING edge. SCLK idles low; DIN changes
//       on SCLK rising edges only (bit 23 is already present when CS falls),
//       so setup/hold to the sampling edge is half an SCLK period.
//     - CS must stay low through the 24th falling edge (CS high earlier
//       discards the frame).
//     - tCSS0 >= 8 ns: CS fall -> first SCLK fall. Here: one SCLK half period.
//     - tCH, tCL >= 8 ns, fSCLK <= 50 MHz: set by CLK_DIV (default: 10 MHz).
//     - tCSH1 >= 0 / tCSA <= 12 ns: CS rises exactly one system clock after
//       the 24th falling edge (10 ns at 100 MHz), which satisfies the
//       datasheet whichever way the "CS rise vs SCLK fall" spec is read.
//     - tCSF >= 100 ns: last SCLK fall -> next CS fall, and tCSPW >= 20 ns:
//       CS high time. Both are guaranteed by CS_GAP_CYCLES (default 12 =
//       120 ns of CS high, so 130 ns from the last SCLK fall).
//
//   A frame takes 24 * 2 * CLK_DIV + 1 + CS_GAP_CYCLES clocks (253 = 2.53 us
//   at the defaults), far inside the 62.5 us period of a 16 kHz stream.
//
//   If sample_valid arrives while a frame is in flight the new sample is
//   dropped (the frame in flight is never corrupted) and `dropped` pulses
//   for one clock.
//
//   Clock:  clk  - 100 MHz system clock (timing comments assume 100 MHz)
//   Reset:  rst  - active high, synchronous. Holds CS high / SCLK low.
//
//   Pmod wiring: ss_n -> SS (pin 1), mosi -> MOSI (pin 2), sck -> SCK (pin 4).
//   The module's CLR pin (J2) is pulled up on the Pmod; leave it unconnected.
// ============================================================================
module max5216_tx #(
    parameter int CLK_DIV        = 5,   // system clocks per SCLK half period (>= 1)
    parameter int CS_GAP_CYCLES  = 12   // CS-high clocks between frames (>= 12 at 100 MHz)
) (
    input  wire               clk,
    input  wire               rst,
    input  wire signed [15:0] sample,
    input  wire               sample_valid,
    output logic              ss_n,
    output logic              sck,
    output wire               mosi,
    output wire               busy,
    output logic              dropped
);

    typedef enum logic [2:0] {
        S_IDLE,   // CS high, SCLK low, waiting for sample_valid
        S_LOW,    // SCLK low half period (data for bit `bitn` is stable)
        S_HIGH,   // SCLK high half period; ends with the sampling (falling) edge
        S_TAIL,   // one clock after the 24th falling edge, then CS rises
        S_GAP     // CS high, enforcing tCSF / tCSPW
    } state_t;

    state_t      state;
    logic [23:0] shift;       // shift[23] is the bit currently on DIN
    logic [4:0]  bitn;        // index of the bit being clocked, 0..23
    logic [15:0] cnt;

    assign mosi = shift[23];
    assign busy = (state != S_IDLE);

    always_ff @(posedge clk) begin
        dropped <= 1'b0;

        if (rst) begin
            state <= S_IDLE;
            ss_n  <= 1'b1;
            sck   <= 1'b0;
            shift <= '0;
            bitn  <= '0;
            cnt   <= '0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (sample_valid) begin
                        // {2'b01, sign-flipped sample, 6 don't-cares}
                        shift <= {2'b01, ~sample[15], sample[14:0], 6'b000000};
                        ss_n  <= 1'b0;
                        bitn  <= '0;
                        cnt   <= '0;
                        state <= S_LOW;
                    end
                end

                S_LOW: begin
                    if (cnt == CLK_DIV - 1) begin
                        cnt   <= '0;
                        sck   <= 1'b1;
                        // bit 23 is already on DIN; later bits move on SCLK rising
                        if (bitn != 0) shift <= shift << 1;
                        state <= S_HIGH;
                    end else begin
                        cnt <= cnt + 1'b1;
                    end
                end

                S_HIGH: begin
                    if (cnt == CLK_DIV - 1) begin
                        cnt <= '0;
                        sck <= 1'b0;                 // falling edge: DAC latches DIN
                        if (bitn == 5'd23) begin
                            state <= S_TAIL;
                        end else begin
                            bitn  <= bitn + 1'b1;
                            state <= S_LOW;
                        end
                    end else begin
                        cnt <= cnt + 1'b1;
                    end
                end

                S_TAIL: begin
                    ss_n  <= 1'b1;                   // 1 clock after the 24th fall
                    cnt   <= '0;
                    state <= S_GAP;
                end

                S_GAP: begin
                    if (cnt == CS_GAP_CYCLES - 1) begin
                        cnt   <= '0;
                        state <= S_IDLE;
                    end else begin
                        cnt <= cnt + 1'b1;
                    end
                end

                default: state <= S_IDLE;
            endcase

            if (sample_valid && state != S_IDLE) dropped <= 1'b1;
        end
    end

endmodule

`default_nettype wire
