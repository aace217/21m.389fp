`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// accelerometer_talker
//   Configures an L3GD20 (gyro) and an LSM303DLHC (accelerometer) over I2C,
//   then continuously reads the X axis of each.
//
//   gryo_out  : L3GD20 X-axis rate, signed 16-bit two's complement
//   accel_out : LSM303DLHC X-axis accel, signed 16-bit two's complement
//               (left-justified 12-bit data in normal mode, as in the datasheet)
// ============================================================================
module accelerometer_talker #(
    parameter int     CLK_HZ     = 100_000_000,
    parameter int     I2C_HZ     = 100_000,
    parameter [6:0]   GYRO_ADDR  = 7'h6B,   // L3GD20: 0x6B if SA0=1, 0x6A if SA0=0
    parameter [6:0]   ACCEL_ADDR = 7'h19    // LSM303DLHC accelerometer (fixed)
)(
    input  wire        clk_100mhz,
    inout  wire        sda,
    inout  wire        scl,
    output logic [15:0] accel_out,
    output logic [15:0] gryo_out
);

    // ------------------------------------------------------------------
    // Byte-level I2C master
    // ------------------------------------------------------------------
    localparam logic [1:0] CMD_START = 2'd0;
    localparam logic [1:0] CMD_STOP  = 2'd1;
    localparam logic [1:0] CMD_WRITE = 2'd2;
    localparam logic [1:0] CMD_READ  = 2'd3;

    logic       m_valid = 1'b0;
    logic [1:0] m_cmd;
    logic [7:0] m_tx;
    logic       m_nack;        // for READ: 0 = send ACK, 1 = send NACK
    logic       m_done;
    logic [7:0] m_rx;
    logic       m_ack_recv;    // for WRITE: 0 = slave ACKed, 1 = NACK

    i2c_byte_master #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ)) u_master (
        .clk      (clk_100mhz),
        .cmd_valid(m_valid),
        .cmd      (m_cmd),
        .tx_data  (m_tx),
        .ack_send (m_nack),
        .done     (m_done),
        .rx_data  (m_rx),
        .ack_recv (m_ack_recv),
        .sda      (sda),
        .scl      (scl)
    );

    // ------------------------------------------------------------------
    // Register map constants
    // ------------------------------------------------------------------
    localparam [7:0] REG_CTRL1      = 8'h20;  // CTRL_REG1 (L3GD20) / CTRL_REG1_A (LSM303DLHC)
    localparam [7:0] REG_OUT_X_L_AI = 8'h28 | 8'h80; // MSB set = auto-increment

    localparam [7:0] GYRO_CTRL1_VAL  = 8'h0F; // 95 Hz, normal mode, X/Y/Z enabled
    localparam [7:0] ACCEL_CTRL1_VAL = 8'h57; // 100 Hz, normal mode, X/Y/Z enabled

    wire [7:0] GYRO_W  = {GYRO_ADDR,  1'b0};
    wire [7:0] GYRO_R  = {GYRO_ADDR,  1'b1};
    wire [7:0] ACCEL_W = {ACCEL_ADDR, 1'b0};
    wire [7:0] ACCEL_R = {ACCEL_ADDR, 1'b1};

    // ------------------------------------------------------------------
    // Sequence ROM
    //   0-4   : gyro  init   (write CTRL_REG1)
    //   5-9   : accel init   (write CTRL_REG1_A)
    //   10-17 : gyro  read   X_L, X_H   (repeated start)
    //   18-25 : accel read   X_L, X_H   (repeated start)
    //   then loops back to 10
    // ------------------------------------------------------------------
    localparam logic [4:0] LOOP_PC = 5'd10;
    localparam logic [4:0] LAST_PC = 5'd25;

    typedef struct packed {
        logic [1:0] cmd;
        logic [7:0] data;
        logic       nack;   // READ only
        logic [2:0] cap;    // 1=gyro lo, 2=gyro hi, 3=accel lo, 4=accel hi
    } step_t;

    function automatic step_t rom(input logic [4:0] i);
        step_t s;
        s = '{cmd: CMD_START, data: 8'h00, nack: 1'b0, cap: 3'd0};
        case (i)
            // gyro init
            5'd0 : s.cmd = CMD_START;
            5'd1 : begin s.cmd = CMD_WRITE; s.data = GYRO_W;          end
            5'd2 : begin s.cmd = CMD_WRITE; s.data = REG_CTRL1;       end
            5'd3 : begin s.cmd = CMD_WRITE; s.data = GYRO_CTRL1_VAL;  end
            5'd4 : s.cmd = CMD_STOP;
            // accel init
            5'd5 : s.cmd = CMD_START;
            5'd6 : begin s.cmd = CMD_WRITE; s.data = ACCEL_W;         end
            5'd7 : begin s.cmd = CMD_WRITE; s.data = REG_CTRL1;       end
            5'd8 : begin s.cmd = CMD_WRITE; s.data = ACCEL_CTRL1_VAL; end
            5'd9 : s.cmd = CMD_STOP;
            // gyro read
            5'd10: s.cmd = CMD_START;
            5'd11: begin s.cmd = CMD_WRITE; s.data = GYRO_W;          end
            5'd12: begin s.cmd = CMD_WRITE; s.data = REG_OUT_X_L_AI;  end
            5'd13: s.cmd = CMD_START;                                  // repeated start
            5'd14: begin s.cmd = CMD_WRITE; s.data = GYRO_R;          end
            5'd15: begin s.cmd = CMD_READ;  s.nack = 1'b0; s.cap = 3'd1; end // X_L, ACK
            5'd16: begin s.cmd = CMD_READ;  s.nack = 1'b1; s.cap = 3'd2; end // X_H, NACK
            5'd17: s.cmd = CMD_STOP;
            // accel read
            5'd18: s.cmd = CMD_START;
            5'd19: begin s.cmd = CMD_WRITE; s.data = ACCEL_W;         end
            5'd20: begin s.cmd = CMD_WRITE; s.data = REG_OUT_X_L_AI;  end
            5'd21: s.cmd = CMD_START;                                  // repeated start
            5'd22: begin s.cmd = CMD_WRITE; s.data = ACCEL_R;         end
            5'd23: begin s.cmd = CMD_READ;  s.nack = 1'b0; s.cap = 3'd3; end
            5'd24: begin s.cmd = CMD_READ;  s.nack = 1'b1; s.cap = 3'd4; end
            5'd25: s.cmd = CMD_STOP;
            default: s.cmd = CMD_STOP;
        endcase
        return s;
    endfunction

    // ------------------------------------------------------------------
    // Sequencer FSM
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        T_POWERUP,      // wait for devices to power up (also used as error back-off)
        T_ISSUE,        // issue current step to the byte master
        T_WAIT,         // wait for completion
        T_ERR_ISSUE,    // slave NACKed: send STOP
        T_ERR_WAIT
    } top_state_t;

    top_state_t tstate = T_POWERUP;
    logic [4:0]  pc = 5'd0;
    logic [23:0] delay_cnt = '0;
    logic [7:0]  gyro_lo = '0, accel_lo = '0;

    localparam int POWERUP_CYCLES = CLK_HZ / 100;   // 10 ms

    step_t cur_step;
    always_comb cur_step = rom(pc);

    initial begin
        accel_out = '0;
        gryo_out  = '0;
    end

    always_ff @(posedge clk_100mhz) begin
        m_valid <= 1'b0;   // single-cycle pulse by default

        case (tstate)
            T_POWERUP: begin
                pc <= 5'd0;
                if (delay_cnt >= POWERUP_CYCLES) begin
                    delay_cnt <= '0;
                    tstate    <= T_ISSUE;
                end else begin
                    delay_cnt <= delay_cnt + 1'b1;
                end
            end

            T_ISSUE: begin
                m_valid <= 1'b1;
                m_cmd   <= cur_step.cmd;
                m_tx    <= cur_step.data;
                m_nack  <= cur_step.nack;
                tstate  <= T_WAIT;
            end

            T_WAIT: begin
                if (m_done) begin
                    if (cur_step.cmd == CMD_WRITE && m_ack_recv) begin
                        // Slave didn't ACK: release bus and retry from the top
                        tstate <= T_ERR_ISSUE;
                    end else begin
                        case (cur_step.cap)
                            3'd1: gyro_lo  <= m_rx;
                            3'd2: gryo_out <= {m_rx, gyro_lo};
                            3'd3: accel_lo <= m_rx;
                            3'd4: accel_out <= {m_rx, accel_lo};
                            default: ;
                        endcase
                        pc     <= (pc == LAST_PC) ? LOOP_PC : pc + 1'b1;
                        tstate <= T_ISSUE;
                    end
                end
            end

            T_ERR_ISSUE: begin
                m_valid   <= 1'b1;
                m_cmd     <= CMD_STOP;
                tstate    <= T_ERR_WAIT;
            end

            T_ERR_WAIT: begin
                if (m_done) begin
                    delay_cnt <= '0;
                    tstate    <= T_POWERUP;   // back off 10 ms, re-init
                end
            end

            default: tstate <= T_POWERUP;
        endcase
    end

endmodule


// ============================================================================
// i2c_byte_master
//   Executes one primitive at a time: START (also repeated start), STOP,
//   WRITE byte (reads slave ACK), READ byte (sends ACK/NACK).
//   Open-drain outputs, supports clock stretching. Each I2C bit = 4 ticks.
// ============================================================================
module i2c_byte_master #(
    parameter int CLK_HZ = 100_000_000,
    parameter int I2C_HZ = 100_000
)(
    input  wire        clk,
    input  wire        cmd_valid,   // pulse while idle to start a command
    input  wire [1:0]  cmd,
    input  wire [7:0]  tx_data,
    input  wire        ack_send,    // READ: 0 = ACK, 1 = NACK
    output logic       done,        // one-cycle pulse when command completes
    output logic [7:0] rx_data,
    output logic       ack_recv,    // WRITE: 0 = ACK from slave, 1 = NACK
    inout  wire        sda,
    inout  wire        scl
);

    localparam logic [1:0] CMD_START = 2'd0;
    localparam logic [1:0] CMD_STOP  = 2'd1;
    localparam logic [1:0] CMD_WRITE = 2'd2;
    localparam logic [1:0] CMD_READ  = 2'd3;

    localparam int QDIV = CLK_HZ / (I2C_HZ * 4);   // clocks per quarter bit

    typedef enum logic [1:0] {S_IDLE, S_START, S_STOP, S_BIT} state_t;

    state_t state    = S_IDLE;
    logic [1:0] phase = 2'd0;
    logic [3:0] bit_cnt = 4'd0;
    logic [7:0] shreg = 8'd0;
    logic       is_read = 1'b0;
    logic       nack_r  = 1'b0;
    logic       sda_low = 1'b0;
    logic       scl_low = 1'b0;
    logic [$clog2(QDIV)-1:0] cnt = '0;

    initial begin
        done     = 1'b0;
        rx_data  = 8'd0;
        ack_recv = 1'b0;
    end

    // Open-drain drivers
    assign sda = sda_low ? 1'b0 : 1'bz;
    assign scl = scl_low ? 1'b0 : 1'bz;

    // Input synchronizers
    logic sda_s1 = 1'b1, sda_s = 1'b1, scl_s1 = 1'b1, scl_s = 1'b1;
    always_ff @(posedge clk) begin
        sda_s1 <= sda;  sda_s <= sda_s1;
        scl_s1 <= scl;  scl_s <= scl_s1;
    end

    // Phase 2 follows SCL release; hold there while a slave stretches the clock
    wire stretch = (phase == 2'd2) && !scl_s;
    wire tick    = (cnt == QDIV-1) && !stretch;

    always_ff @(posedge clk) begin
        done <= 1'b0;

        case (state)
            S_IDLE: begin
                cnt     <= '0;
                phase   <= 2'd0;
                bit_cnt <= 4'd0;
                if (cmd_valid) begin
                    shreg   <= tx_data;
                    nack_r  <= ack_send;
                    is_read <= (cmd == CMD_READ);
                    case (cmd)
                        CMD_START: state <= S_START;
                        CMD_STOP : state <= S_STOP;
                        default  : state <= S_BIT;
                    endcase
                end
            end

            default: begin
                // Tick generator (holds at QDIV-1 while clock is stretched)
                if (cnt == QDIV-1) begin
                    if (!stretch) cnt <= '0;
                end else begin
                    cnt <= cnt + 1'b1;
                end

                if (tick) begin
                    phase <= phase + 1'b1;

                    case (state)
                        // START / repeated START
                        S_START: case (phase)
                            2'd0: sda_low <= 1'b0;          // release SDA
                            2'd1: scl_low <= 1'b0;          // release SCL
                            2'd2: sda_low <= 1'b1;          // SDA falls while SCL high = START
                            2'd3: begin
                                scl_low <= 1'b1;
                                done    <= 1'b1;
                                state   <= S_IDLE;
                            end
                        endcase

                        // STOP
                        S_STOP: case (phase)
                            2'd0: sda_low <= 1'b1;
                            2'd1: scl_low <= 1'b0;
                            2'd2: sda_low <= 1'b0;          // SDA rises while SCL high = STOP
                            2'd3: begin
                                done  <= 1'b1;
                                state <= S_IDLE;
                            end
                        endcase

                        // 8 data bits + 1 ACK bit
                        S_BIT: case (phase)
                            2'd0: begin
                                if (bit_cnt < 4'd8) begin
                                    sda_low <= is_read ? 1'b0 : ~shreg[7];
                                end else begin
                                    // ACK slot: write -> listen, read -> drive ACK(0)/NACK(1)
                                    sda_low <= is_read ? ~nack_r : 1'b0;
                                end
                            end
                            2'd1: scl_low <= 1'b0;
                            2'd2: begin
                                if (bit_cnt < 4'd8) begin
                                    if (is_read) shreg <= {shreg[6:0], sda_s};
                                end else if (!is_read) begin
                                    ack_recv <= sda_s;
                                end
                            end
                            2'd3: begin
                                scl_low <= 1'b1;
                                if (bit_cnt == 4'd8) begin
                                    rx_data <= shreg;
                                    done    <= 1'b1;
                                    state   <= S_IDLE;
                                end else begin
                                    bit_cnt <= bit_cnt + 1'b1;
                                    if (!is_read) shreg <= {shreg[6:0], 1'b0};
                                end
                            end
                        endcase

                        default: state <= S_IDLE;
                    endcase
                end
            end
        endcase
    end

endmodule

`default_nettype wire