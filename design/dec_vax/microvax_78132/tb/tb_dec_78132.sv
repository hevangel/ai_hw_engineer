// Simulation testbench for DEC MicroVAX 78132 (DC337) FPU
// Reads hex vectors from +vec=<file> and writes responses to +out=<file>.
// Vector line format: op fmt op_a op_b op_c fu_en iv_en
// Output line format: res_lo res_hi cc_nzvc trap_code

module tb_dec_78132;
    import dec_78132_pkg::*;

    logic        clk;
    logic        rst_n;
    logic        cmd_valid;
    logic        cmd_ready;
    logic [5:0]  cmd_op;
    logic [1:0]  cmd_fmt;
    logic [63:0] op_a;
    logic [63:0] op_b;
    logic [31:0] op_c;
    logic        fu_en;
    logic        iv_en;
    logic        resp_valid;
    logic [63:0] res_lo;
    logic [31:0] res_hi;
    logic [3:0]  cc_nzvc;
    logic [3:0]  trap_code;

    dec_78132 dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .cmd_valid  (cmd_valid),
        .cmd_ready  (cmd_ready),
        .cmd_op     (cmd_op),
        .cmd_fmt    (cmd_fmt),
        .op_a       (op_a),
        .op_b       (op_b),
        .op_c       (op_c),
        .fu_en      (fu_en),
        .iv_en      (iv_en),
        .resp_valid (resp_valid),
        .res_lo     (res_lo),
        .res_hi     (res_hi),
        .cc_nzvc    (cc_nzvc),
        .trap_code  (trap_code)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    string vec_path;
    string out_path;
    integer fd_in, fd_out, n_scan, n_vecs, wait_cyc;
    integer v_op, v_fmt, v_fu, v_iv;
    logic [63:0] v_a, v_b;
    logic [31:0] v_c;

    string line;
    initial begin
        if (!$value$plusargs("vec=%s", vec_path)) vec_path = "vectors.hex";
        if (!$value$plusargs("out=%s", out_path)) out_path = "responses.hex";

        rst_n     = 1'b0;
        cmd_valid = 1'b0;
        cmd_op    = 6'd0;
        cmd_fmt   = 2'd0;
        op_a      = 64'd0;
        op_b      = 64'd0;
        op_c      = 32'd0;
        fu_en     = 1'b0;
        iv_en     = 1'b0;

        repeat (3) @(posedge clk);
        if (!cmd_ready || resp_valid) begin
            $display("FAIL: bad reset state cmd_ready=%0b resp_valid=%0b", cmd_ready, resp_valid);
            $fatal(1);
        end
        rst_n = 1'b1;
        @(posedge clk);

        fd_in  = $fopen(vec_path, "r");
        fd_out = $fopen(out_path, "w");
        if (fd_in == 0 || fd_out == 0) begin
            $display("FAIL: could not open vec=%s or out=%s", vec_path, out_path);
            $fatal(1);
        end

        n_vecs = 0;
        while ($fgets(line, fd_in) != 0) begin
            n_scan = $sscanf(line, "%h %h %h %h %h %h %h",
                             v_op, v_fmt, v_a, v_b, v_c, v_fu, v_iv);
            if (n_scan == 7) begin
                while (!cmd_ready) @(posedge clk);
                cmd_op    <= v_op[5:0];
                cmd_fmt   <= v_fmt[1:0];
                op_a      <= v_a;
                op_b      <= v_b;
                op_c      <= v_c;
                fu_en     <= v_fu[0];
                iv_en     <= v_iv[0];
                cmd_valid <= 1'b1;
                @(posedge clk);
                cmd_valid <= 1'b0;

                wait_cyc = 0;
                while (!resp_valid) begin
                    @(posedge clk);
                    wait_cyc = wait_cyc + 1;
                    if (wait_cyc > 80) begin
                        $display("FAIL: timeout on vec %0d (op=%0d)", n_vecs, v_op);
                        $fatal(1);
                    end
                end
                $fwrite(fd_out, "%016h %08h %01h %01h\n", res_lo, res_hi, cc_nzvc, trap_code);
                n_vecs = n_vecs + 1;
            end
        end

        $fclose(fd_in);
        $fclose(fd_out);
        $display("PASS: tb_dec_78132 executed %0d vectors cleanly", n_vecs);
        $finish;
    end
endmodule
