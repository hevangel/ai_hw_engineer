// Unit bench for p5_fpu: replays tb/test_fpu_unit.py vectors (Unicorn 2.1.4
// results, REF = 1) or tb/test_fpu_hw.py vectors (Intel processor, REF = 0). For each vector it loads the state as FRSTOR does, runs the
// instruction (go, then fin) and compares the state as FNSAVE stores it.
/* verilator lint_off UNUSEDSIGNAL */
module tb_fpu #(parameter bit REF = 1);
    logic clk = 0, rst_n = 0;
    logic go = 0, fin = 0, env_wr = 0, st_wr = 0, memop = 0;
    logic [10:0] opc = 0;
    logic [79:0] mval = 0, st_wdata = 0;
    logic [2:0] env_rd_idx = 0, st_idx = 0;
    logic [15:0] env_wdata = 0;
    logic done, ud, unsup;
    logic [79:0] sval, st_rd;
    logic [31:0] env_rd;
    logic [15:0] fsw, fcw_out;
    logic [7:0][79:0] st_out;
    logic [7:0] empty_out;

    logic nostore;
    // Distance of two results in units of the last place
    function automatic logic near(input logic [79:0] a, input logic [79:0] b, input logic [31:0] tol);
        logic [79:0] d;
        // significands without the integer bit, so that binades follow each other
        d = {a[79:64], a[62:0], 1'b0} > {b[79:64], b[62:0], 1'b0} ? {a[79:64], a[62:0], 1'b0} - {b[79:64], b[62:0], 1'b0}
                                                               : {b[79:64], b[62:0], 1'b0} - {a[79:64], a[62:0], 1'b0};
        near = a == b || (d >> 1) <= tol;
    endfunction
    // +pipe: run what the pipelined interface accepts there instead
    logic x_wait, x_ok, x_pair, x_fire = 0, idle, x_set;
    logic [63:0] x_store;
    p5_pkg::packet_t xpk;
    p5_pkg::uop_t xuop;
    always_comb begin
        xpk = '0;
        xpk.valid = 1; xpk.op = {5'b11011, opc[10:8]}; xpk.modrm = opc[7:0]; xpk.has_modrm = 1; xpk.osz = 1; xpk.asz = 1;
    end
    p5_uop xdec (.d(xpk), .u(xuop));
    assign x_set = xuop.fp;
    p5_fpu #(.REF(REF)) dut (.nostore, .env_real(1'b0), .env_32(1'b1),
        .clk, .rst_n, .go, .opc, .memop, .mval, .done, .ud, .unsup, .sval, .fin,
        .fip_in(32'h0), .fdp_in(32'h0), .fcs_in(16'h0), .fds_in(16'h0),
        .env_rd_idx, .env_rd, .st_idx, .st_rd, .env_wr, .env_wdata, .st_wr, .st_wdata,
        .fsw, .fcw_out, .st_out, .empty_out,
        .x_opc(opc), .x_memop(memop), .x_mem(mval[63:0]), .x_wait, .x_ok, .x_pair, .x_store, .x_fire,
        .x_xch(1'b0), .x_xi(3'd0), .x_ip(32'h0), .x_xip(32'h0), .x_dp(32'h0), .x_cs(16'h0), .x_ds(16'h0), .idle
    );
    always #1 clk = !clk;

    initial begin
        int fd, n, errors, cycles, piped;
        logic pipe;
        logic [31:0] v_opc, v_mem, cw, sw, tag, ocw, osw, otag, store, undef, stay, tol;
        logic [79:0] v_mval, sv;
        logic [79:0] regs[8], oregs[8];
        string path;
        if (!$value$plusargs("vectors=%s", path)) $fatal(1, "+vectors= missing");
        fd = $fopen(path, "r");
        if (fd == 0 || $fscanf(fd, "%d", n) != 1) $fatal(1, "cannot read %s", path);
        errors = 0; piped = 0;
        pipe = $test$plusargs("pipe") != 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        for (int t = 0; t < n; t++) begin
            if ($fscanf(fd, "%h %h %h %h %h %h", v_opc, v_mem, v_mval, cw, sw, tag) != 6) $fatal(1, "vector %0d", t);
            for (int i = 0; i < 8; i++) void'($fscanf(fd, "%h", regs[i]));
            void'($fscanf(fd, "%h %h %h", ocw, osw, otag));
            for (int i = 0; i < 8; i++) void'($fscanf(fd, "%h", oregs[i]));
            void'($fscanf(fd, "%h %h", store, sv));
            undef = 0; stay = 0; tol = 0;
            if (!REF) void'($fscanf(fd, "%h %h %h", undef, stay, tol));
            // FRSTOR: FCW, FSW (sets TOP), tags, then ST(i)
            @(negedge clk);
            env_rd_idx = 0; env_wdata = cw[15:0]; env_wr = 1;
            @(negedge clk);
            env_rd_idx = 1; env_wdata = sw[15:0];
            @(negedge clk);
            env_rd_idx = 2; env_wdata = tag[15:0];
            @(negedge clk);
            env_wr = 0;
            for (int i = 0; i < 8; i++) begin
                st_idx = 3'(i); st_wdata = regs[i]; st_wr = 1;
                @(negedge clk);
            end
            st_wr = 0;
            if (dut.ud || dut.unsup) $fatal(1, "vector %0d: opcode %h flagged ud=%0d unsup=%0d", t, v_opc, ud, unsup);
            opc = v_opc[10:0]; memop = v_mem[0]; mval = v_mval;
            #0.1;
            if (x_wait) $fatal(1, "vector %0d: idle unit not ready", t);
            if (pipe && x_set && x_ok) begin
                logic [63:0] xs;
                xs = x_store;
                x_fire = 1;
                @(negedge clk);
                x_fire = 0;
                for (cycles = 0; !idle; cycles++) begin
                    if (cycles > 100) $fatal(1, "vector %0d: pipeline not idle", t);
                    @(negedge clk);
                end
                piped++;
                if (store != 0 && (stay != 0 || (store == 4 ? {32'b0, xs[31:0]} : xs) != sv[63:0])) begin
                    $display("vector %0d opc %h: pipeline stored %h expected %h", t, v_opc, xs, sv);
                    errors++;
                end
            end else begin
            go = 1;
            @(negedge clk);
            go = 0;
            cycles = 0;
            while (!done) begin
                @(negedge clk);
                if (++cycles > 1000) $fatal(1, "vector %0d: no done", t);
            end
            if (!REF && store != 0 && nostore != stay[0]) begin
                $display("vector %0d opc %h: nostore %0d, expected %0d", t, v_opc, nostore, stay);
                errors++;
            end else if (store != 0 && stay == 0) begin
                logic [79:0] mask;
                mask = store == 10 ? {80{1'b1}} : (80'd1 << (8 * store)) - 80'd1;
                if ((sval & mask) != sv) begin
                    $display("vector %0d opc %h: stored %h expected %h", t, v_opc, sval & mask, sv);
                    errors++;
                end
            end
            fin = 1;
            @(negedge clk);
            fin = 0;
            @(negedge clk);
            end
            begin
                logic bad;
                bad = dut.fpuc != ocw[15:0] || ((dut.fsw ^ osw[15:0]) & ~undef[15:0]) != 0 || dut.tagword != otag[15:0];
                for (int i = 0; i < 8; i++) if (st_out[3'(dut.top + 3'(i))] != oregs[i]) bad = 1;
                if (REF == 0) begin
                    bad = dut.fpuc != ocw[15:0] || ((dut.fsw ^ osw[15:0]) & ~undef[15:0]) != 0 || dut.tagword != otag[15:0];
                    for (int i = 0; i < 8; i++) if (!near(st_out[3'(dut.top + 3'(i))], oregs[i], tol)) bad = 1;
                end
                if (bad) begin
                    errors++;
                    $display("vector %0d opc %h mem %0d mval %h cw %h sw %h tag %h", t, v_opc, v_mem, v_mval, cw, sw, tag);
                    for (int i = 0; i < 8; i++) $display("   in  ST%0d %h", i, regs[i]);
                    $display("   fcw %h expected %h", dut.fpuc, ocw[15:0]);
                    $display("   fsw %h expected %h", dut.fsw, osw[15:0]);
                    $display("   tag %h expected %h", dut.tagword, otag[15:0]);
                    for (int i = 0; i < 8; i++)
                        $display("   ST%0d %h expected %h%s", i, st_out[3'(dut.top + 3'(i))], oregs[i],
                                 st_out[3'(dut.top + 3'(i))] != oregs[i] ? "  <--" : "");
                end
            end
            if (errors >= 40) $fatal(1, "stopping after %0d mismatches", errors);
        end
        if (errors != 0) $fatal(1, "%0d mismatches", errors);
        $display("tb_fpu: PASS %0d vectors, %0d through the pipeline", n, piped);
        $finish;
    end
endmodule
/* verilator lint_on UNUSEDSIGNAL */
