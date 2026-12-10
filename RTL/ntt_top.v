`timescale 1ns / 1ps

module ntt_top (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire        mode,
    output wire        done,
    
    input  wire        we,
//    input  wire [7:0]  addr,
//    input  wire [15:0] din,
//    output wire [15:0] dout
    input  wire [6:0]  addr, // Optimization 6: 128 packed pairs
    input  wire [31:0] din,  // Optimization 6: {odd_coeff, even_coeff}
    output wire [31:0] dout  // Optimization 6: {odd_coeff, even_coeff}
);

// OBSOLETE - Single-RAM Interface Wires (Optimized Below - Optimization 5)
//    wire [7:0]  addr_a, addr_b, addr_zeta;
//    wire        we_a, we_b;
    wire        ram_sel;
//    wire [7:0]  rd_addr_a, rd_addr_b;
//    wire [7:0]  wr_addr_a, wr_addr_b;
    wire [6:0]  rd_addr_a, rd_addr_b; // Optimization 6
    wire [6:0]  wr_addr_a, wr_addr_b; // Optimization 6
    wire        wr_en;
    wire [7:0]  addr_zeta;

//    wire [15:0] dout_a, dout_b; 
//    wire [15:0] din_a, din_b;   
    wire [31:0] dout_a, dout_b;       // Optimization 6
    wire [31:0] din_a, din_b;         // Optimization 6
    wire [15:0] zeta;

    // ====================================================
    // Optimization 5 & 6: Ping-Pong Dual-BRAM Steering (128x32-bit Packed)
    // ram_sel = 0: Read RAM0, Write RAM1 | ram_sel = 1: Read RAM1, Write RAM0
    // ====================================================
//    wire [15:0] ram0_doa, ram0_dob;
//    wire [15:0] ram1_doa, ram1_dob;
    wire [31:0] ram0_doa, ram0_dob;   // Optimization 6
    wire [31:0] ram1_doa, ram1_dob;   // Optimization 6

//    wire        mux_we_a   = we ? 1'b1 : we_a;
//    wire [7:0]  mux_addr_a = we ? addr : addr_a;
//    wire [15:0] mux_din_a  = we ? din : dout_a;
//    assign dout = din_a; 

    // Bank 0 Steering (external 'we' always loads input polynomial into RAM0)
    wire        ram0_wea   = we ? 1'b1 : (ram_sel ? wr_en     : 1'b0);
    wire        ram0_web   =             (ram_sel ? wr_en     : 1'b0);
//    wire [7:0]  ram0_addra = we ? addr : (ram_sel ? wr_addr_a : rd_addr_a);
//    wire [7:0]  ram0_addrb =             (ram_sel ? wr_addr_b : rd_addr_b);
//    wire [15:0] ram0_dia   = we ? din  : dout_a;
//    wire [15:0] ram0_dib   = dout_b;
    wire [6:0]  ram0_addra = we ? addr : (ram_sel ? wr_addr_a : rd_addr_a); // Optimization 6
    wire [6:0]  ram0_addrb =             (ram_sel ? wr_addr_b : rd_addr_b); // Optimization 6
    wire [31:0] ram0_dia   = we ? din  : dout_a;                            // Optimization 6
    wire [31:0] ram0_dib   = dout_b;                                        // Optimization 6

    // Bank 1 Steering
    wire        ram1_wea   =             (ram_sel ? 1'b0      : wr_en);
    wire        ram1_web   =             (ram_sel ? 1'b0      : wr_en);
//    wire [7:0]  ram1_addra =             (ram_sel ? rd_addr_a : wr_addr_a);
//    wire [7:0]  ram1_addrb =             (ram_sel ? rd_addr_b : wr_addr_b);
//    wire [15:0] ram1_dia   = dout_a;
//    wire [15:0] ram1_dib   = dout_b;
    wire [6:0]  ram1_addra =             (ram_sel ? rd_addr_a : wr_addr_a); // Optimization 6
    wire [6:0]  ram1_addrb =             (ram_sel ? rd_addr_b : wr_addr_b); // Optimization 6
    wire [31:0] ram1_dia   = dout_a;                                        // Optimization 6
    wire [31:0] ram1_dib   = dout_b;                                        // Optimization 6

    // Active Read Bank -> Butterfly Engine
    assign din_a = (ram_sel == 1'b0) ? ram0_doa : ram1_doa;
    assign din_b = (ram_sel == 1'b0) ? ram0_dob : ram1_dob;
    assign dout  = din_a;

    // Optimization 5 & 6: Ping-Pong Bank 0 (128x32-bit Packed Input Bank)
    dual_bram #(
//        .WIDTH(16),
//        .LENGTH(256),
        .WIDTH(32),   // Optimization 6: {odd, even} pair per word (same 0.5 BRAM!)
        .LENGTH(128), // Optimization 6
        .INIT_FILE("") 
    ) poly_ram_0 (
        .clka(clk),
        .clkb(clk),
        .ena(1'b1),
        .enb(1'b1),
        .wea(ram0_wea),
        .web(ram0_web),
        .addra(ram0_addra),
        .addrb(ram0_addrb),
        .dia(ram0_dia),
        .dib(ram0_dib),
        .doa(ram0_doa),
        .dob(ram0_dob)
    );

    // Optimization 5 & 6: Ping-Pong Bank 1 (128x32-bit Final Output Bank after 7 Kyber stages)
    dual_bram #(
//        .WIDTH(16),
//        .LENGTH(256),
        .WIDTH(32),   // Optimization 6
        .LENGTH(128), // Optimization 6
        .INIT_FILE("") 
    ) poly_ram_1 (
        .clka(clk),
        .clkb(clk),
        .ena(1'b1),
        .enb(1'b1),
        .wea(ram1_wea),
        .web(ram1_web),
        .addra(ram1_addra),
        .addrb(ram1_addrb),
        .dia(ram1_dia),
        .dib(ram1_dib),
        .doa(ram1_doa),
        .dob(ram1_dob)
    );

    dual_rom #(
        .WIDTH(16),
        .LENGTH(128),
        .INIT_FILE("zetas.mem")
    ) zeta_rom_inst (
        .clk(clk),
        .en(1'b1),
        .addra(addr_zeta[6:0]),
        .addrb(7'd0),
        .doa(zeta),
        .dob()
    );

    ntt_engine u_engine (
        .clk(clk),
        .rst(rst),
        .start(start),
        .mode(mode),
        .done(done),
//        .addr_a(addr_a),
//        .addr_b(addr_b),
//        .we_a(we_a),
//        .we_b(we_b),
        .ram_sel(ram_sel),
        .rd_addr_a(rd_addr_a),
        .rd_addr_b(rd_addr_b),
        .wr_en(wr_en),
        .wr_addr_a(wr_addr_a),
        .wr_addr_b(wr_addr_b),
        .dout_a(dout_a),
        .dout_b(dout_b),
        .din_a(din_a),
        .din_b(din_b),
        .addr_zeta(addr_zeta),
        .zeta(zeta)
    );

endmodule