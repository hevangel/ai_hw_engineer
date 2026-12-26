// Simulation testbench for DEC CFPA 78134 (DC513 / DC581) vs SIMH /usr/bin/vax oracle
// Also asserts every floating/integer multiply completes in <= 6 cycles (4-cycle radix-16 datapath).

module tb_dec_78134;
    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        cmd_valid = 1'b0;
    logic        cmd_ready;
    logic [5:0]  cmd_op = 6'd0;
    logic [1:0]  cmd_fmt = 2'd0;
    logic [63:0] op_a = 64'd0;
    logic [63:0] op_b = 64'd0;
    logic [31:0] op_c = 32'd0;
    logic        fu_en = 1'b0;
    logic        iv_en = 1'b0;
    logic        resp_valid;
    logic [63:0] res_lo;
    logic [31:0] res_hi;
    logic [3:0]  cc_nzvc;
    logic [3:0]  trap_code;

    dec_78134 dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .cmd_valid (cmd_valid),
        .cmd_ready (cmd_ready),
        .cmd_op    (cmd_op),
        .cmd_fmt   (cmd_fmt),
        .op_a      (op_a),
        .op_b      (op_b),
        .op_c      (op_c),
        .fu_en     (fu_en),
        .iv_en     (iv_en),
        .resp_valid(resp_valid),
        .res_lo    (res_lo),
        .res_hi    (res_hi),
        .cc_nzvc   (cc_nzvc),
        .trap_code (trap_code)
    );

    task automatic step();
        #5 clk = 1'b1;
        #5 clk = 1'b0;
    endtask

    int fd_in, fd_out;
    int rc, op_i, fmt_i, fu_i, iv_i;
    logic [63:0] a_i, b_i;
    logic [31:0] c_i;
    string line;
    int count = 0;
    int max_mul_cyc = 0;
    int max_div_cyc = 0;
    int cyc;

    initial begin
        fd_in  = $fopen("design/dec_cvax/dec_78134/work/fpu_vecs.hex", "r");
        fd_out = $fopen("design/dec_cvax/dec_78134/work/fpu_resp.hex", "w");
        if (fd_in == 0 || fd_out == 0) begin
            $display("ERROR: cannot open fpu_vecs.hex or fpu_resp.hex");
            $finish;
        end

        rst_n = 1'b0;
        repeat (4) step();
        rst_n = 1'b1;

        while ($fgets(line, fd_in) != 0) begin
            rc = $sscanf(line, "%h %d %h %h %h %d %d", op_i, fmt_i, a_i, b_i, c_i, fu_i, iv_i);
            if (rc == 7) begin
                while (!cmd_ready) step();
                cmd_valid = 1'b1;
                cmd_op    = op_i[5:0];
                cmd_fmt   = fmt_i[1:0];
                op_a      = a_i;
                op_b      = b_i;
                op_c      = c_i;
                fu_en     = fu_i[0];
                iv_en     = iv_i[0];
                step();
                cmd_valid = 1'b0;
                cyc = 1;
                while (!resp_valid && cyc < 200) begin
                    step();
                    cyc = cyc + 1;
                end
                if (!resp_valid) begin
                    $display("TIMEOUT on vec %0d op=%0d fmt=%0d", count, op_i, fmt_i);
                    $finish;
                end
                // CFPA radix-16 multiply check (FOP_MUL=3, FOP_MULL=14, FOP_EMUL=16)
                if (op_i == 3 || op_i == 14 || op_i == 16) begin
                    if (cyc > max_mul_cyc) max_mul_cyc = cyc;
                    if (cyc > 6) begin
                        $display("LATENCY FAIL vec %0d op=%0d mul took %0d cycles (>6)", count, op_i, cyc);
                        $fatal(1);
                    end
                end
                // CFPA radix-4 divide check (FOP_DIV=4, FOP_DIVL=15, FOP_EDIV=17)
                if (op_i == 4 || op_i == 15 || op_i == 17) begin
                    if (cyc > max_div_cyc) max_div_cyc = cyc;
                    if (cyc > 36) begin
                        $display("LATENCY FAIL vec %0d op=%0d div took %0d cycles (>36)", count, op_i, cyc);
                        $fatal(1);
                    end
                end
                $fwrite(fd_out, "%016h %08h %01h %0d\n", res_lo, res_hi, cc_nzvc, trap_code);
                count = count + 1;
            end
        end

        $fclose(fd_in);
        $fclose(fd_out);
        $display("CFPA_DONE vectors=%0d max_mul_cyc=%0d max_div_cyc=%0d", count, max_mul_cyc, max_div_cyc);
        $finish;
    end
endmodule
