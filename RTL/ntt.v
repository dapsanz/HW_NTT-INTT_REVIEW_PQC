`timescale 1ns / 1ps

module ntt_engine (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire        mode,      // 0 = NTT, 1 = INTT
    output reg         done,
    
    // ====================================================
    // Optimization 5: Ping-Pong RAM Interface (Zhang et al. / Mao et al. / HOPE)
    // Optimization 6: Dual-Butterfly (2x BU) with 128x32-bit Packed {odd, even} Words
    // ram_sel = 0: Read RAM0, Write RAM1 | ram_sel = 1: Read RAM1, Write RAM0
    // ====================================================
    output reg         ram_sel,

    // Read RAM Interface
//    output reg  [7:0]  addr_a,
//    output reg  [7:0]  addr_b,
//    output reg  [7:0]  rd_addr_a,
//    output reg  [7:0]  rd_addr_b,
//    input  wire [15:0] din_a,
//    input  wire [15:0] din_b,
    output reg  [6:0]  rd_addr_a, // Optimization 6: 128 packed pairs (7-bit addr)
    output reg  [6:0]  rd_addr_b, // Optimization 6
    input  wire [31:0] din_a,     // Optimization 6: {odd_coeff, even_coeff}
    input  wire [31:0] din_b,     // Optimization 6

    // Write RAM Interface
//    output reg         we_a,
//    output reg         we_b,
//    output reg  [7:0]  wr_addr_a,
//    output reg  [7:0]  wr_addr_b,
//    output reg  [15:0] dout_a,
//    output reg  [15:0] dout_b,
    output reg         wr_en,
    output reg  [6:0]  wr_addr_a, // Optimization 6
    output reg  [6:0]  wr_addr_b, // Optimization 6
    output reg  [31:0] dout_a,    // Optimization 6: {odd_coeff, even_coeff}
    output reg  [31:0] dout_b,    // Optimization 6
    
    // ROM Interface
    output reg  [7:0]  addr_zeta,
    input  wire [15:0] zeta
);

// OBSOLETE - Single-RAM Multi-Cycle FSM States (Optimized Below - Optimization 5)
//    localparam S_IDLE        = 4'd0;
//    localparam S_OUTER_LOOP  = 4'd1;
//    localparam S_INNER_READ  = 4'd2;
//    localparam S_INNER_WAIT  = 4'd3;
//    localparam S_INNER_CALC  = 4'd4;
//    localparam S_INNER_PIPE  = 4'd5;
//    localparam S_INNER_WRITE = 4'd6;
//    localparam S_DONE        = 4'd7;
//    reg [2:0] state;

    // Optimization 5: Streaming Ping-Pong FSM States
    localparam S_IDLE        = 2'd0;
    localparam S_RUN_STAGE   = 2'd1;
    localparam S_DRAIN_STAGE = 2'd2;
    localparam S_DONE        = 2'd3;

    reg [1:0] state;
//    reg [7:0] len;
//    reg [7:0] j_start;
//    reg [7:0] j;
    reg [6:0] len;     // Optimization 6: Pair stride (64 down to 1 for NTT, 1 up to 64 for INTT)
    reg [6:0] j_start; // Optimization 6: Pair group start (0..126)
    reg [6:0] j;       // Optimization 6: Current pair index (0..126)
    reg [7:0] k; 

    // Optimization 4 (Part 2), Optimization 5, & Optimization 6:
    // 6-Stage Address/Valid Shift Register + 3-bit Drain Counter 
    // Aligns write-back addresses with BRAM read (1 cyc) + 5-Stage Butterfly (4 internal regs + 1 output reg)
//    reg [1:0] drain_cnt;
//    reg [2:0] v_pipe;
//    reg [7:0] addr_a_p0, addr_a_p1, addr_a_p2;
//    reg [7:0] addr_b_p0, addr_b_p1, addr_b_p2;
//    reg [4:0] v_pipe;
//    reg [7:0] addr_a_p0, addr_a_p1, addr_a_p2, addr_a_p3, addr_a_p4;
//    reg [7:0] addr_b_p0, addr_b_p1, addr_b_p2, addr_b_p3, addr_b_p4;
//    reg [7:0] addr_a_p0, addr_a_p1, addr_a_p2, addr_a_p3, addr_a_p4, addr_a_p5;
//    reg [7:0] addr_b_p0, addr_b_p1, addr_b_p2, addr_b_p3, addr_b_p4, addr_b_p5;
    reg [2:0] drain_cnt;
    reg [5:0] v_pipe;
    reg [6:0] addr_a_p0, addr_a_p1, addr_a_p2, addr_a_p3, addr_a_p4, addr_a_p5; // Optimization 6
    reg [6:0] addr_b_p0, addr_b_p1, addr_b_p2, addr_b_p3, addr_b_p4, addr_b_p5; // Optimization 6

//    wire [8:0] j_end        = {1'b0, j_start} + {1'b0, len} - 9'd1;
//    wire [8:0] next_j_start = {1'b0, j_start} + {len, 1'b0};
//    wire       last_stage   = (mode == 1'b0) ? (len == 8'd2) : (len == 8'd128);
    wire [7:0] j_end        = {1'b0, j_start} + {1'b0, len} - 8'd1;                 // Optimization 6
    wire [7:0] next_j_start = {1'b0, j_start} + {len, 1'b0};                        // Optimization 6
    wire       last_stage   = (mode == 1'b0) ? (len == 7'd1) : (len == 7'd64);      // Optimization 6
    
//    wire [15:0] calc_out_a;
//    wire [15:0] calc_out_b;

    // Optimization 6: Dual Butterfly Units (Even lane [15:0] & Odd lane [31:16] share same zeta)
    wire [15:0] calc_out_a_even, calc_out_b_even;
    wire [15:0] calc_out_a_odd,  calc_out_b_odd;

//    wire scale = (mode == 1 && len == 8'd128);
//    butterfly u_math_core (
////        .scale(scale),
//        .clk(clk),
//        .rst(rst),
//        .mode(mode),
//        .din_a(din_a),
//        .din_b(din_b),
//        .zeta(zeta),
//        .dout_a(calc_out_a),
//        .dout_b(calc_out_b)
//    );

    // Optimization 6: Butterfly 0 (Even Coefficients)
    butterfly u_math_core_even (
        .clk(clk),
        .rst(rst),
        .mode(mode),
        .din_a(din_a[15:0]),
        .din_b(din_b[15:0]),
        .zeta(zeta),
        .dout_a(calc_out_a_even),
        .dout_b(calc_out_b_even)
    );

    // Optimization 6: Butterfly 1 (Odd Coefficients)
    butterfly u_math_core_odd (
        .clk(clk),
        .rst(rst),
        .mode(mode),
        .din_a(din_a[31:16]),
        .din_b(din_b[31:16]),
        .zeta(zeta),
        .dout_a(calc_out_a_odd),
        .dout_b(calc_out_b_odd)
    );

    // ====================================================
    // Optimization 5 & 6: Continuous Streaming Dual-BU Ping-Pong FSM
    // ====================================================
    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            done      <= 1'b0;
            ram_sel   <= 1'b0;
            wr_en     <= 1'b0;
//            v_pipe    <= 3'b000;
//            drain_cnt <= 2'd0;
//            v_pipe    <= 5'b00000;
            v_pipe    <= 6'b000000; // Optimization 4 (Part 2 - Pre-DSP Stage)
            drain_cnt <= 3'd0;      // Optimization 4 (Part 2)
//            rd_addr_a <= 8'd0;
//            rd_addr_b <= 8'd0;
//            wr_addr_a <= 8'd0;
//            wr_addr_b <= 8'd0;
//            dout_a    <= 16'd0;
//            dout_b    <= 16'd0;
            rd_addr_a <= 7'd0;      // Optimization 6
            rd_addr_b <= 7'd0;      // Optimization 6
            wr_addr_a <= 7'd0;      // Optimization 6
            wr_addr_b <= 7'd0;      // Optimization 6
            addr_zeta <= 8'd0;
            dout_a    <= 32'd0;     // Optimization 6
            dout_b    <= 32'd0;     // Optimization 6
        end else begin
            // Shift write-back addresses & valid flag alongside data pipeline
            v_pipe[1] <= v_pipe[0];
            v_pipe[2] <= v_pipe[1];
            v_pipe[3] <= v_pipe[2]; // Optimization 4 (Part 2)
            v_pipe[4] <= v_pipe[3]; // Optimization 4 (Part 2)
            v_pipe[5] <= v_pipe[4]; // Optimization 4 (Part 2 - Pre-DSP Stage)

            addr_a_p1 <= addr_a_p0;
            addr_a_p2 <= addr_a_p1;
            addr_a_p3 <= addr_a_p2; // Optimization 4 (Part 2)
            addr_a_p4 <= addr_a_p3; // Optimization 4 (Part 2)
            addr_a_p5 <= addr_a_p4; // Optimization 4 (Part 2 - Pre-DSP Stage)

            addr_b_p1 <= addr_b_p0;
            addr_b_p2 <= addr_b_p1;
            addr_b_p3 <= addr_b_p2; // Optimization 4 (Part 2)
            addr_b_p4 <= addr_b_p3; // Optimization 4 (Part 2)
            addr_b_p5 <= addr_b_p4; // Optimization 4 (Part 2 - Pre-DSP Stage)

            // Register butterfly outputs and write controls into destination RAM
//            wr_en     <= v_pipe[2];
//            wr_addr_a <= addr_a_p2;
//            wr_addr_b <= addr_b_p2;
//            wr_en     <= v_pipe[4];
//            wr_addr_a <= addr_a_p4;
//            wr_addr_b <= addr_b_p4;
            wr_en     <= v_pipe[5]; // Optimization 4 (Part 2 - Pre-DSP Stage)
            wr_addr_a <= addr_a_p5; // Optimization 4 (Part 2 - Pre-DSP Stage)
            wr_addr_b <= addr_b_p5; // Optimization 4 (Part 2 - Pre-DSP Stage)
//            dout_a    <= calc_out_a;
//            dout_b    <= calc_out_b;
            dout_a    <= {calc_out_a_odd, calc_out_a_even}; // Optimization 6: Pack {odd, even}
            dout_b    <= {calc_out_b_odd, calc_out_b_even}; // Optimization 6: Pack {odd, even}

            case (state)
                S_IDLE: begin
                    done      <= 1'b0;
                    v_pipe[0] <= 1'b0;
                    if (start) begin
                        ram_sel <= 1'b0; // Always start reading RAM0, writing RAM1
//                        j_start <= 8'd0;
//                        j       <= 8'd0;
                        j_start <= 7'd0; // Optimization 6
                        j       <= 7'd0; // Optimization 6
                        if (mode == 1'b0) begin
//                            len <= 8'd128;
                            len <= 7'd64; // Optimization 6: 64 pairs per half
                            k   <= 8'd1;
                        end else begin
//                            len <= 8'd2;
                            len <= 7'd1;  // Optimization 6: Pair distance 1
                            k   <= 8'd127;
                        end
                        state <= S_RUN_STAGE;
                    end
                end

                S_RUN_STAGE: begin
                    // Issue 2 parallel butterflies (1 packed pair read) every clock cycle
                    rd_addr_a <= j;
                    rd_addr_b <= j + len;
                    addr_zeta <= k;

                    v_pipe[0] <= 1'b1;
                    addr_a_p0 <= j;
                    addr_b_p0 <= j + len;

                    // Advance butterfly pair indices 
                    if ({1'b0, j} < j_end) begin
//                        j <= j + 8'd1;
                        j <= j + 7'd1; // Optimization 6
                    end else begin
                        k <= (mode == 1'b0) ? (k + 8'd1) : (k - 8'd1);
//                        if (next_j_start < 9'd256) begin
//                            j_start <= next_j_start[7:0];
//                            j       <= next_j_start[7:0];
                        if (next_j_start < 8'd128) begin // Optimization 6: 128 packed pairs total
                            j_start <= next_j_start[6:0];
                            j       <= next_j_start[6:0];
                        end else begin
                            // All 64 dual-butterfly cycles (128 butterflies) issued -> drain pipeline
//                            j_start   <= 8'd0;
//                            j         <= 8'd0;
                            j_start   <= 7'd0; // Optimization 6
                            j         <= 7'd0; // Optimization 6
//                            drain_cnt <= 2'd0;
                            drain_cnt <= 3'd0; // Optimization 4 (Part 2)
                            state     <= S_DRAIN_STAGE;
                        end
                    end
                end

                S_DRAIN_STAGE: begin
                    // Wait 7 cycles for the final butterfly pair to commit to Write RAM
                    v_pipe[0] <= 1'b0;
//                    if (drain_cnt == 2'd3) begin
//                    if (drain_cnt == 3'd5) begin
                    if (drain_cnt == 3'd6) begin
                        ram_sel <= ~ram_sel; // Swap Read/Write banks for next stage
                        if (last_stage) begin
                            state <= S_DONE;
                        end else begin
                            len   <= (mode == 1'b0) ? (len >> 1) : (len << 1);
                            state <= S_RUN_STAGE;
                        end
                    end else begin
//                        drain_cnt <= drain_cnt + 2'd1;
                        drain_cnt <= drain_cnt + 3'd1;
                    end
                end

                S_DONE: begin
                    v_pipe[0] <= 1'b0;
                    done      <= 1'b1;
                    state     <= S_IDLE;
                end
            endcase
        end
    end
// Obsolote FSM - Stalling
//    always @(posedge clk) begin
//            if (rst) begin
//                state <= S_IDLE;
//                done  <= 0;
//                we_a  <= 0;
//                we_b  <= 0;
//            end else begin
//                case (state)
//                    S_IDLE: begin
//                        done <= 0;
//                        we_a <= 0;
//                        we_b <= 0;
//                        if (start) begin
//                            if (mode == 0) begin
//                                len <= 8'd128;
//                                k   <= 8'd1;
//                            end else begin
//                                len <= 8'd2;
//                                k   <= 8'd127; 
//                            end
//                            j_start <= 8'd0;
//                            state   <= S_OUTER_LOOP;
//                        end
//                    end
//                    S_OUTER_LOOP: begin
//                        we_a <= 0;
//                        we_b <= 0;
//                        if (mode == 0 && len == 1 || mode == 1 && len == 0) begin
//                            state <= S_DONE;
//                        end else begin
//                            j <= j_start;
//                            addr_zeta <= k; 
//                            state <= S_INNER_READ;
//                        end
//                    end
    
//                    S_INNER_READ: begin
//                        addr_a <= j;
//                        addr_b <= j + len;
//                        we_a   <= 0;
//                        we_b   <= 0;
//                        state  <= S_INNER_WAIT; 
//                    end
    
//                    S_INNER_WAIT: begin
//                        state <= S_INNER_CALC;
//                    end
    
//                    S_INNER_CALC: begin
//    //                    dout_a <= calc_out_a;
//    //                    dout_b <= calc_out_b;
//    //                    state  <= S_INNER_WRITE;
//                        state <= S_INNER_PIPE;
//                    end
//                    S_INNER_PIPE: begin
//                        dout_a <= calc_out_a;
//                        dout_b <= calc_out_b;
//                        state  <= S_INNER_WRITE;
//                    end
    
//                    S_INNER_WRITE: begin
//                        we_a <= 1;
//                        we_b <= 1;
                        
//                        if (j < j_start + len - 1) begin
//                            j     <= j + 1;
//                            state <= S_INNER_READ;
//                        end else begin
//                            k <= (mode == 0) ? k + 1 : k - 1;
//                            if (j_start + 2 * len < 256) begin
//                                j_start <= j_start + 2 * len;
//                                state   <= S_OUTER_LOOP;
//                            end else begin
//                                j_start <= 8'd0;
//                                len     <= (mode == 0) ? (len >> 1) : (len << 1);
//                                state   <= S_OUTER_LOOP;
//                            end
//                        end
//                    end
//                    S_DONE: begin
//                        we_a  <= 0;
//                        we_b  <= 0;
//                        done  <= 1;
//                        state <= S_IDLE;
//                    end
//                endcase
//            end
//        end
endmodule