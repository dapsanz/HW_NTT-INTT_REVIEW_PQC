`timescale 1ns / 1ps

module tb_ntt_top();

    reg clk;
    reg rst;
    reg start;
    reg mode;
    wire done;

    reg         we;
    reg  [6:0]  addr; 
    reg  [31:0] din;  
    wire [31:0] dout; 

    ntt_top uut (
        .clk(clk), .rst(rst), .start(start), .mode(mode), .done(done),
        .we(we), .addr(addr), .din(din), .dout(dout)
    );

    reg [15:0] input_ram    [0:255]; // Holds ntt_poly_in.mem (also golden output for INTT)
    reg [15:0] expected_ram [0:255]; // Holds ntt_expected_poly_out.mem
    reg [31:0] ram_word;             // Temp 32-bit word for unpacking during verify 
    reg [15:0] hw_val;               // Unpacked 16-bit hardware coefficient

    integer hw_mod_q;
    integer exp_mod_q;

    initial clk = 0;
    always #5 clk = ~clk;

    integer i = 0;
    integer errors = 0;

    integer cycle_counter = 0;
    reg is_running = 0;

    always @(posedge clk) begin
        if (is_running) begin
            cycle_counter = cycle_counter + 1;
        end
    end

    initial begin
        we = 0; addr = 0; din = 0;

        // 1. TEST FORWARD NTT (using ntt_poly_in.mem -> ntt_expected_poly_out.mem)
        $readmemh("ntt_poly_in.mem", input_ram);
        for (i = 0; i < 128; i = i + 1) begin
            uut.poly_ram_0.ram[i] = {input_ram[2*i + 1], input_ram[2*i]};
        end
        $readmemh("ntt_expected_poly_out.mem", expected_ram);

        rst = 1; start = 0; mode = 0; // mode 0 = NTT
        #20;
        rst = 0;
        #20;

        $display("Starting Hardware Kyber NTT...");
        cycle_counter = 0;
        is_running = 1;

        start = 1;
        #10;
        start = 0;

        wait(done == 1'b1);
        is_running = 0;
        #20;

        $display("NTT Completed in %0d cycles", cycle_counter);
        $display("Verifying NTT ..");
        errors = 0;
        for (i = 0; i < 256; i = i + 1) begin
            ram_word = uut.poly_ram_1.ram[i >> 1];
            hw_val   = i[0] ? ram_word[31:16] : ram_word[15:0];
            if (hw_val !== expected_ram[i]) begin
                $display("ERROR at index %0d: Hardware = %04X, Expected = %04X", i, hw_val, expected_ram[i]);
                errors = errors + 1;
            end
        end

        if (errors == 0) begin
            $display("========================================");
            $display("NTT KAT PASSED");
            for (i = 0; i < 5; i = i + 1) begin
                ram_word = uut.poly_ram_1.ram[i >> 1];
                hw_val   = i[0] ? ram_word[31:16] : ram_word[15:0];
                $display("  Index %0d: Hardware = %04X | Expected = %04X", i, hw_val, expected_ram[i]);
            end
            $display("========================================");
        end else begin
            $display("NTT KAT FAILED with %0d errors.", errors);
        end

        // 2. TEST INVERSE NTT (NTT Output in Bank 1 -> INTT -> ntt_poly_in.mem)
        // Feed NTT result directly from Bank 1 back into Bank 0
        for (i = 0; i < 128; i = i + 1) begin
            uut.poly_ram_0.ram[i] = uut.poly_ram_1.ram[i];
        end

        errors = 0;
        rst = 1; start = 0; mode = 1; // mode 1 = INTT
        #20;
        rst = 0;
        #20;

        $display("Starting Hardware Kyber INTT...");
        cycle_counter = 0;
        is_running = 1;

        start = 1;
        #10;
        start = 0;

        wait(done == 1'b1);
        is_running = 0;
        #20;

        $display("INTT Completed in %0d cycles", cycle_counter);
        $display("Verifying INTT ...");
        for (i = 0; i < 256; i = i + 1) begin
            ram_word = uut.poly_ram_1.ram[i >> 1];
            hw_val   = i[0] ? ram_word[31:16] : ram_word[15:0];

            // Wrap signed negative outputs into [0, 3328] 
            if ($signed(hw_val) < 0)
                hw_mod_q = $signed(hw_val) + 3329;
            else
                hw_mod_q = $signed(hw_val);
            if ($signed(input_ram[i]) < 0)
                exp_mod_q = $signed(input_ram[i]) + 3329;
            else
                exp_mod_q = $signed(input_ram[i]);
            if ((hw_val !== input_ram[i]) && (hw_mod_q !== exp_mod_q)) begin
                $display("ERROR at index %0d: Hardware = %0d (%04X, mod q=%0d), Expected = %0d (%04X)",
                         i, $signed(hw_val), hw_val, hw_mod_q, $signed(input_ram[i]), input_ram[i]);
                errors = errors + 1;
            end
        end

        if (errors == 0) begin
            $display("========================================");
            $display("INTT KAT PASSED");
            for (i = 0; i < 5; i = i + 1) begin
                ram_word = uut.poly_ram_1.ram[i >> 1];
                hw_val   = i[0] ? ram_word[31:16] : ram_word[15:0];
                if ($signed(hw_val) < 0)
                    hw_mod_q = $signed(hw_val) + 3329;
                else
                    hw_mod_q = $signed(hw_val);
                $display("  Index %0d: Hardware = %04X | Expected = %04X", i, hw_mod_q[15:0], input_ram[i]);
            end
            $display("========================================");
        end else begin
            $display("INTT KAT FAILED with %0d errors.", errors);
        end

        $finish;
    end
endmodule