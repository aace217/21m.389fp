`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// Shared I2C command encoding (single definition used by both modules)
// ============================================================================
package i2c_cmd_pkg;
    localparam logic [1:0] CMD_START = 2'd0;   // START or repeated START
    localparam logic [1:0] CMD_STOP  = 2'd1;
    localparam logic [1:0] CMD_WRITE = 2'd2;   // write byte, sample slave ACK
    localparam logic [1:0] CMD_READ  = 2'd3;   // read byte, send ACK/NACK
endpackage


// ============================================================================
// accelerometer_talker
//   Configures an L3GD20 (gyro) and an LSM303DLHC (accelerometer) over I2C,
//   then continuously reads the X axis of each.
//
//   gyro_out  : L3GD20 X-axis rate, signed 16-bit two's complement
//   accel_out : LSM303DLHC X-axis accel, signed 16-bit two's complement
//               (left-justified 12-bit data in normal mode)
//
//   Both devices are configured with BDU=1 so the L/H byte pair is always
//   from the same sample.
// ============================================================================
module accelerometer_talker #(
    parameter int   CLK_HZ     = 100_000_000,
    parameter int   I2C_HZ     = 100_000,
    parameter [6:0] GYRO_ADDR  = 7'h6B,   // L3GD20: 0x6B if SA0=1, 0x6A if SA0=0
    parameter [6:0] ACCEL_ADDR = 7'h19    // LSM303DLHC accelerometer (fixed)
)(
    input  wire                clk_100mhz,
    inout  wire                sda,        // open-drain, needs pull-up
    inout  wire                scl,        // open-drain, needs pull-up
    output logic signed [15:0] accel_out = '0,
    output logic signed [15:0] gyro_out  = '0
);
    import i2c_cmd_pkg::*;

    // ------------------------------------------------------------------
    // Byte-level I2C master
    // ------------------------------------------------------------------
    logic       m_rst      = 1'b0;
    logic       m_valid    = 1'b0;
    logic [1:0] m_cmd      = CMD_STOP;
    logic [7:0] m_tx       = 8'h00;
    logic       m_nack     = 1'b0;    // READ: 0 = send ACK, 1 = send NACK
    logic       m_done;
    logic [7:0] m_rx;
    logic       m_ack_recv;           // WRITE: 0 = slave ACKed, 1 = NACK

    i2c_byte_master #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ)) u_master (
        .clk      (clk_100mhz),
        .rst      (m_rst),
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
    // Register map
    // ------------------------------------------------------------------
    localparam logic [7:0] REG_CTRL1      = 8'h20;          // CTRL_REG1 / CTRL_REG1_A
    localparam logic [7:0] REG_CTRL4      = 8'h23;          // CTRL_REG4 / CTRL_REG4_A
    localparam logic [7:0] REG_OUT_X_L_AI = 8'h28 | 8'h80;  // MSB of SUB = auto-increment

    localparam logic [7:0] GYRO_CTRL1_VAL  = 8'h0F;  // 95 Hz, PD=1, X/Y/Z enabled
    localparam logic [7:0] GYRO_CTRL4_VAL  = 8'h80;  // BDU=1, little-endian, +/-250 dps
    localparam logic [7:0] ACCEL_CTRL1_VAL = 8'h57;  // 100 Hz, normal mode, X/Y/Z enabled
    localparam logic [7:0] ACCEL_CTRL4_VAL = 8'h80;  // BDU=1, little-endian, +/-2 g, HR=0

    localparam logic [7:0] GYRO_W  = {GYRO_ADDR,  1'b0};
    localparam logic [7:0] GYRO_R  = {GYRO_ADDR,  1'b1};
    localparam logic [7:0] ACCEL_W = {ACCEL_ADDR, 1'b0};
    localparam logic [7:0] ACCEL_R = {ACCEL_ADDR, 1'b1};

    // ------------------------------------------------------------------
    // Sequence ROM
    //   0-4   : gyro  CTRL_REG4   = BDU
    //   5-9   : gyro  CTRL_REG1   = enable
    //   10-14 : accel CTRL_REG4_A = BDU
    //   15-19 : accel CTRL_REG1_A = enable
    //   20-27 : gyro  read X_L, X_H (repeated start)
    //   28-35 : accel read X_L, X_H (repeated start)
    //   loops 35 -> 20
    // ------------------------------------------------------------------
    localparam logic [5:0] LOOP_PC = 6'd20;
    localparam logic [5:0] LAST_PC = 6'd35;

    typedef enum logic [2:0] {
        CAP_NONE, CAP_GYRO_LO, CAP_GYRO_HI, CAP_ACCEL_LO, CAP_ACCEL_HI
    } cap_t;

    typedef struct packed {
        logic [1:0] cmd;
        logic [7:0] data;
        logic       nack;   // READ only
        cap_t       cap;
    } step_t;

    localparam step_t P_START = '{CMD_START, 8'h00, 1'b0, CAP_NONE};
    localparam step_t P_STOP  = '{CMD_STOP,  8'h00, 1'b0, CAP_NONE};

    function automatic step_t rom(input logic [5:0] i);
        step_t s;
        case (i)
            // gyro CTRL_REG4
            6'd0 : s = P_START;
            6'd1 : s = '{CMD_WRITE, GYRO_W,          1'b0, CAP_NONE};
            6'd2 : s = '{CMD_WRITE, REG_CTRL4,       1'b0, CAP_NONE};
            6'd3 : s = '{CMD_WRITE, GYRO_CTRL4_VAL,  1'b0, CAP_NONE};
            6'd4 : s = P_STOP;
            // gyro CTRL_REG1
            6'd5 : s = P_START;
            6'd6 : s = '{CMD_WRITE, GYRO_W,          1'b0, CAP_NONE};
            6'd7 : s = '{CMD_WRITE, REG_CTRL1,       1'b0, CAP_NONE};
            6'd8 : s = '{CMD_WRITE, GYRO_CTRL1_VAL,  1'b0, CAP_NONE};
            6'd9 : s = P_STOP;
            // accel CTRL_REG4_A
            6'd10: s = P_START;
            6'd11: s = '{CMD_WRITE, ACCEL_W,         1'b0, CAP_NONE};
            6'd12: s = '{CMD_WRITE, REG_CTRL4,       1'b0, CAP_NONE};
            6'd13: s = '{CMD_WRITE, ACCEL_CTRL4_VAL, 1'b0, CAP_NONE};
            6'd14: s = P_STOP;
            // accel CTRL_REG1_A
            6'd15: s = P_START;
            6'd16: s = '{CMD_WRITE, ACCEL_W,         1'b0, CAP_NONE};
            6'd17: s = '{CMD_WRITE, REG_CTRL1,       1'b0, CAP_NONE};
            6'd18: s = '{CMD_WRITE, ACCEL_CTRL1_VAL, 1'b0, CAP_NONE};
            6'd19: s = P_STOP;
            // gyro read
            6'd20: s = P_START;
            6'd21: s = '{CMD_WRITE, GYRO_W,          1'b0, CAP_NONE};
            6'd22: s = '{CMD_WRITE, REG_OUT_X_L_AI,  1'b0, CAP_NONE};
            6'd23: s = P_START;                                        // repeated START
            6'd24: s = '{CMD_WRITE, GYRO_R,          1'b0, CAP_NONE};
            6'd25: s = '{CMD_READ,  8'h00,           1'b0, CAP_GYRO_LO};  // ACK
            6'd26: s = '{CMD_READ,  8'h00,           1'b1, CAP_GYRO_HI};  // NACK
            6'd27: s = P_STOP;
            // accel read
            6'd28: s = P_START;
            6'd29: s = '{CMD_WRITE, ACCEL_W,         1'b0, CAP_NONE};
            6'd30: s = '{CMD_WRITE, REG_OUT_X_L_AI,  1'b0, CAP_NONE};
            6'd31: s = P_START;                                        // repeated START
            6'd32: s = '{CMD_WRITE, ACCEL_R,         1'b0, CAP_NONE};
            6'd33: s = '{CMD_READ,  8'h00,           1'b0, CAP_ACCEL_LO}; // ACK
            6'd34: s = '{CMD_READ,  8'h00,           1'b1, CAP_ACCEL_HI}; // NACK
            6'd35: s = P_STOP;
            default: s = P_STOP;
        endcase
        return s;
    endfunction

    // ------------------------------------------------------------------
    // Sequencer FSM
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        T_POWERUP,    // power-up wait / error back-off, then (re)initialise
        T_ISSUE,      // hand current step to the byte master
        T_WAIT,       // wait for completion (with watchdog)
        T_ERR_ISSUE,  // slave NACKed: release bus with STOP
        T_ERR_WAIT
    } top_state_t;

    localparam int POWERUP_CYCLES = CLK_HZ / 100;  // 10 ms
    localparam int TIMEOUT_CYCLES = CLK_HZ / 100;  // 10 ms per primitive (stuck-bus watchdog)
    localparam int DLY_MAX = (POWERUP_CYCLES > TIMEOUT_CYCLES) ? POWERUP_CYCLES : TIMEOUT_CYCLES;
    localparam int DLY_W   = $clog2(DLY_MAX + 1);

    top_state_t       tstate    = T_POWERUP;
    logic [5:0]       pc        = '0;
    logic [DLY_W-1:0] delay_cnt = '0;
    logic [7:0]       gyro_lo   = '0;
    logic [7:0]       accel_lo  = '0;

    step_t cur_step;
    always_comb cur_step = rom(pc);

    always_ff @(posedge clk_100mhz) begin
        m_valid <= 1'b0;   // single-cycle pulses by default
        m_rst   <= 1'b0;

        case (tstate)
            T_POWERUP: begin
                pc <= '0;
                if (delay_cnt == POWERUP_CYCLES - 1) begin
                    delay_cnt <= '0;
                    tstate    <= T_ISSUE;
                end else begin
                    delay_cnt <= delay_cnt + 1'b1;
                end
            end

            T_ISSUE: begin
                m_valid   <= 1'b1;
                m_cmd     <= cur_step.cmd;
                m_tx      <= cur_step.data;
                m_nack    <= cur_step.nack;
                delay_cnt <= '0;
                tstate    <= T_WAIT;
            end

            T_WAIT: begin
                if (m_done) begin
                    delay_cnt <= '0;
                    if (cur_step.cmd == CMD_WRITE && m_ack_recv) begin
                        tstate <= T_ERR_ISSUE;          // NACK: release bus, retry
                    end else begin
                        case (cur_step.cap)
                            CAP_GYRO_LO : gyro_lo   <= m_rx;
                            CAP_GYRO_HI : gyro_out  <= {m_rx, gyro_lo};
                            CAP_ACCEL_LO: accel_lo  <= m_rx;
                            CAP_ACCEL_HI: accel_out <= {m_rx, accel_lo};
                            default: ;
                        endcase
                        pc     <= (pc == LAST_PC) ? LOOP_PC : pc + 1'b1;
                        tstate <= T_ISSUE;
                    end
                end else if (delay_cnt == TIMEOUT_CYCLES - 1) begin
                    m_rst     <= 1'b1;                  // bus stuck: reset master
                    delay_cnt <= '0;
                    tstate    <= T_POWERUP;
                end else begin
                    delay_cnt <= delay_cnt + 1'b1;
                end
            end

            T_ERR_ISSUE: begin
                m_valid   <= 1'b1;
                m_cmd     <= CMD_STOP;
                delay_cnt <= '0;
                tstate    <= T_ERR_WAIT;
            end

            T_ERR_WAIT: begin
                if (m_done || delay_cnt == TIMEOUT_CYCLES - 1) begin
                    if (!m_done) m_rst <= 1'b1;
                    delay_cnt <= '0;
                    tstate    <= T_POWERUP;             // back off 10 ms, re-init
                end else begin
                    delay_cnt <= delay_cnt + 1'b1;
                end
            end

            default: tstate <= T_POWERUP;
        endcase
    end

endmodule


// ============================================================================
// i2c_byte_master
//   One primitive at a time: START (incl. repeated START), STOP,
//   WRITE byte (samples slave ACK), READ byte (sends ACK/NACK).
//   Open-drain outputs. Clock stretching / slow rise: every SCL-high interval
//   is timed from the *observed* rising edge.
//   Timing unit = quarter bit (QDIV clocks).
//     data bit : 4 quarters  (tLOW = tHIGH = 2 quarters)
//     START    : 6 quarters  (tSU;STA = tHD;STA = 2 quarters)
//     STOP     : 6 quarters  (tSU;STO = 2 quarters, tBUF >= 1 + 4 quarters)
//   At 100 kHz a quarter is 2.5 us -> meets standard-mode minimums.
//   For fast mode keep I2C_HZ <= ~380 kHz so tLOW >= 1.3 us.
// ============================================================================
module i2c_byte_master #(
    parameter int CLK_HZ = 100_000_000,
    parameter int I2C_HZ = 100_000
)(
    input  wire        clk,
    input  wire        rst,         // synchronous, releases the bus
    input  wire        cmd_valid,   // pulse while idle to start a command
    input  wire [1:0]  cmd,
    input  wire [7:0]  tx_data,
    input  wire        ack_send,    // READ: 0 = ACK, 1 = NACK
    output logic       done     = 1'b0,   // one-cycle pulse on completion
    output logic [7:0] rx_data  = 8'h00,
    output logic       ack_recv = 1'b0,   // WRITE: 0 = ACK, 1 = NACK
    inout  wire        sda,
    inout  wire        scl
);
    import i2c_cmd_pkg::*;

    localparam int QDIV  = CLK_HZ / (I2C_HZ * 4);         // clocks per quarter bit
    localparam int CNT_W = (QDIV > 1) ? $clog2(QDIV) : 1;

    if (QDIV < 2) begin : g_param_check
        $error("i2c_byte_master: CLK_HZ must be at least 8 * I2C_HZ");
    end

    typedef enum logic [1:0] {S_IDLE, S_START, S_STOP, S_BIT} state_t;

    state_t           state   = S_IDLE;
    logic [2:0]       phase   = '0;
    logic [3:0]       bit_cnt = '0;
    logic [7:0]       shreg   = '0;
    logic             is_read = 1'b0;
    logic             nack_r  = 1'b0;
    logic             sda_low = 1'b0;
    logic             scl_low = 1'b0;
    logic [CNT_W-1:0] cnt     = '0;

    // Open-drain drivers (Vivado infers IOBUFs at the top-level pins)
    assign sda = sda_low ? 1'b0 : 1'bz;
    assign scl = scl_low ? 1'b0 : 1'bz;

    // Input synchronizers
    (* ASYNC_REG = "TRUE" *) logic sda_s1 = 1'b1, sda_s = 1'b1;
    (* ASYNC_REG = "TRUE" *) logic scl_s1 = 1'b1, scl_s = 1'b1;
    always_ff @(posedge clk) begin
        sda_s1 <= sda;  sda_s <= sda_s1;
        scl_s1 <= scl;  scl_s <= scl_s1;
    end

    // We released SCL but it still reads low (rising or stretched): freeze timing
    wire scl_wait = !scl_low && !scl_s;
    wire tick     = !scl_wait && (cnt == CNT_W'(QDIV - 1));

    always_ff @(posedge clk) begin
        done <= 1'b0;

        if (rst) begin
            state   <= S_IDLE;
            phase   <= '0;
            bit_cnt <= '0;
            cnt     <= '0;
            sda_low <= 1'b0;
            scl_low <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    cnt     <= '0;
                    phase   <= '0;
                    bit_cnt <= '0;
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
                    // Quarter-bit timer; held at 0 while waiting for SCL to go high
                    if (scl_wait || tick) cnt <= '0;
                    else                  cnt <= cnt + 1'b1;

                    if (tick) begin
                        phase <= phase + 1'b1;

                        case (state)
                            // ---------------- START / repeated START ----------------
                            S_START: case (phase)
                                3'd0: sda_low <= 1'b0;   // SDA high (SCL may be low for Sr)
                                3'd1: scl_low <= 1'b0;   // release SCL
                                3'd2: ;                  // tSU;STA
                                3'd3: sda_low <= 1'b1;   // SDA falls while SCL high = START
                                3'd4: ;                  // tHD;STA
                                default: begin
                                    scl_low <= 1'b1;
                                    done    <= 1'b1;
                                    state   <= S_IDLE;
                                end
                            endcase

                            // ---------------- STOP ----------------
                            S_STOP: case (phase)
                                3'd0: scl_low <= 1'b1;   // make sure SCL is low first
                                3'd1: sda_low <= 1'b1;   // SDA low while SCL low
                                3'd2: scl_low <= 1'b0;   // release SCL
                                3'd3: ;                  // tSU;STO
                                3'd4: sda_low <= 1'b0;   // SDA rises while SCL high = STOP
                                default: begin           // tBUF
                                    done  <= 1'b1;
                                    state <= S_IDLE;
                                end
                            endcase

                            // ---------------- 8 data bits + ACK ----------------
                            S_BIT: case (phase)
                                3'd0: begin              // SCL low: set up SDA
                                    if (bit_cnt < 4'd8)
                                        sda_low <= is_read ? 1'b0 : ~shreg[7];
                                    else // ACK slot: write -> listen, read -> ACK(0)/NACK(1)
                                        sda_low <= is_read ? ~nack_r : 1'b0;
                                end
                                3'd1: scl_low <= 1'b0;   // release SCL
                                3'd2: begin              // middle of SCL high: sample
                                    if (bit_cnt < 4'd8) begin
                                        if (is_read) shreg <= {shreg[6:0], sda_s};
                                    end else if (!is_read) begin
                                        ack_recv <= sda_s;
                                    end
                                end
                                default: begin           // SCL low, next bit or finish
                                    scl_low <= 1'b1;
                                    phase   <= 3'd0;
                                    if (bit_cnt == 4'd8) begin
                                        if (is_read) rx_data <= shreg;
                                        done  <= 1'b1;
                                        state <= S_IDLE;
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
    end

endmodule

`default_nettype wire
