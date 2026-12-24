// Random instruction streams on two p5_fpu instances with REF = 0. `seq` runs
// one instruction after the other through go and fin; that path is checked
// against an Intel processor (tb/test_fpu_hw.py). `dut` takes the same stream
// through the pipelined interface, as fast as it accepts it, with FXCH paired
// when it allows it, and through go for the rest. Whenever `dut` is idle its
// registers, tags, FSW, FCW and instruction pointers must equal those of
// `seq`, and every FST and FNSTSW must deliver the same data.
//   +seed=N +count=N
/* verilator lint_off UNUSEDSIGNAL */
module tb_fpu_pipe;
    import p5_pkg::*;
    logic clk = 0, rst_n = 0;
    always #1 clk = !clk;
    typedef struct packed {
        logic [10:0] opc;
        logic memop;
        logic [79:0] mval;
        logic [31:0] ip;
        logic [15:0] cs, ds;
        logic [31:0] dp;
    } ins_t;
    ins_t q[$];                      // stream; q[0] is next for dut
    ins_t cur, nxt, si;
    logic go = 0, fin = 0, sgo = 0, sfin = 0, x_fire = 0, x_xch = 0;
    logic done, sdone, x_wait, x_ok, x_pair, idle, sidle, nostore, snostore, ud, unsup;
    logic [63:0] x_store;
    logic [79:0] sval, ssval;
    logic [15:0] fsw, sfsw, fcw, sfcw;
    logic [7:0][79:0] st, sst;
    logic [7:0] empty, sempty;
    p5_fpu dut (.clk, .rst_n, .go, .opc(cur.opc), .memop(cur.memop), .mval(cur.mval), .done, .ud(ud), .unsup(unsup),
        .sval, .nostore, .fin, .fip_in(cur.ip), .fdp_in(cur.dp), .fcs_in(cur.cs), .fds_in(cur.ds),
        .env_real(1'b0), .env_32(1'b1), .env_rd_idx(3'd0), .env_rd(), .st_idx(3'd0), .st_rd(),
        .env_wr(1'b0), .env_wdata(32'd0), .st_wr(1'b0), .st_wdata(80'd0), .fsw, .fcw_out(fcw), .st_out(st), .empty_out(empty),
        .x_opc(cur.opc), .x_memop(cur.memop), .x_mem(cur.mval[63:0]), .x_wait, .x_ok, .x_pair, .x_store, .x_fire, .x_xch,
        .x_xi(nxt.opc[2:0]), .x_ip(cur.ip), .x_xip(nxt.ip), .x_dp(cur.dp), .x_cs(cur.cs), .x_ds(cur.ds), .idle);
    p5_fpu seq (.clk, .rst_n, .go(sgo), .opc(si.opc), .memop(si.memop), .mval(si.mval), .done(sdone), .ud(), .unsup(),
        .sval(ssval), .nostore(snostore), .fin(sfin), .fip_in(si.ip), .fdp_in(si.dp), .fcs_in(si.cs), .fds_in(si.ds),
        .env_real(1'b0), .env_32(1'b1), .env_rd_idx(3'd0), .env_rd(), .st_idx(3'd0), .st_rd(),
        .env_wr(1'b0), .env_wdata(32'd0), .st_wr(1'b0), .st_wdata(80'd0), .fsw(sfsw), .fcw_out(sfcw), .st_out(sst), .empty_out(sempty),
        .x_opc(11'd0), .x_memop(1'b0), .x_mem(64'd0), .x_wait(), .x_ok(), .x_pair(), .x_store(), .x_fire(1'b0), .x_xch(1'b0),
        .x_xi(3'd0), .x_ip(32'd0), .x_xip(32'd0), .x_dp(32'd0), .x_cs(16'd0), .x_ds(16'd0), .idle(sidle));
    packet_t pk, pn;
    uop_t uc, un;
    always_comb begin
        pk = '0; pn = '0;
        pk.valid = 1; pk.op = {5'b11011, cur.opc[10:8]}; pk.modrm = cur.opc[7:0]; pk.has_modrm = 1; pk.osz = 1; pk.asz = 1;
        pn.valid = 1; pn.op = {5'b11011, nxt.opc[10:8]}; pn.modrm = nxt.opc[7:0]; pn.has_modrm = 1; pn.osz = 1; pn.asz = 1;
    end
    p5_uop dc (.d(pk), .u(uc));
    p5_uop dn (.d(pn), .u(un));

    function automatic int rnd(input int n);
        rnd = int'($urandom_range(n - 1));
    endfunction
    function automatic logic [79:0] f64(input int mode);
        logic [10:0] e;
        logic [51:0] m;
        m = {$urandom, 20'($urandom)};
        if (rnd(3) == 0) m = m & {12'hfff, 40'b0};
        if (rnd(12) == 0) m = rnd(2) == 0 ? 0 : ~52'd0;
        e = 11'(1023 - 4 + rnd(9));
        if (mode == 1) case (rnd(8))
            0: e = 0;
            1: e = 11'h7ff;
            2: e = 11'($urandom);
            default: ;
        endcase
        if (rnd(10) == 0) begin e = 0; m = 0; end
        f64 = {16'b0, 1'($urandom), e, m};
    endfunction
    function automatic logic [79:0] f80(input int mode);
        logic [14:0] e;
        e = 15'(16383 - 4 + rnd(9));
        if (mode != 0) case (rnd(5))
            0: e = 15'(rnd(80));                          // underflow
            1: e = 15'(32766 - rnd(80));                  // overflow
            2: e = 15'(16'h2001 - 2 + rnd(4));            // bounds of the safe range
            3: e = 15'(16'h5ffd - 2 + rnd(4));
            default: ;
        endcase
        f80 = {1'($urandom), e, 1'b1, 31'($urandom), $urandom};
        if (rnd(4) == 0) f80[62:0] = f80[62:0] & {31'h7fffffff, 32'b0};
        if (mode != 0 && rnd(20) == 0) f80[63:0] = {$urandom, $urandom};
        if (rnd(20) == 0) f80[62:0] = 0;
    endfunction
    int blocks = 0;
    int mode, depth;                 // 0 ordinary code, 1 special operands, 2 unmasked exceptions
    function automatic ins_t draw;
        ins_t i;
        logic [2:0] r;
        i = '0;
        r = 3'(rnd(depth > 5 ? 5 : depth < 1 ? 1 : depth));
        i.ip = $urandom; i.dp = $urandom; i.cs = 16'(blocks); i.ds = 16'($urandom);
        i.mval = f64(mode);
        case (rnd(38))
            0, 1, 2: begin i.opc = {3'd5, 8'h06}; i.memop = 1; end                         // FLD m64
            3, 4: begin i.opc = {3'd1, 8'h06}; i.memop = 1; i.mval = {48'b0, f64(mode)[63], 8'(127 - 4 + rnd(9)), 23'($urandom)};
                        if (mode == 1 && rnd(6) == 0) i.mval[30:23] = rnd(2) == 0 ? 8'h0 : 8'hff; end   // FLD m32
            5: begin i.opc = {3'd3, 8'h2e}; i.memop = 1; i.mval = f80(mode); end            // FLD m80
            6, 7: begin i.opc = rnd(3) == 0 ? {3'd7, 8'h2e} : rnd(2) == 0 ? {3'd3, 8'h06} : {3'd7, 8'h06}; i.memop = 1;
                        i.mval = 80'({$urandom, $urandom}) >> rnd(60); end                 // FILD
            8, 9: i.opc = {3'd1, 8'(8'hc0 + r)};                                           // FLD ST(i)
            10, 11, 12, 13, 14, 15: i.opc = {3'd1, 8'(8'hc8 + r)};                         // FXCH
            16, 17, 18, 19: begin                                                          // D8, DC: ST(i)
                logic [2:0] f;
                f = 3'(rnd(8));
                if ((f[2:1] == 3) && rnd(3) != 0) f = 1;
                i.opc = f[2:1] == 1 || rnd(2) == 0 ? {3'd0, 2'b11, f, r} : {3'd4, 2'b11, f, r};
            end
            20, 21, 22: begin                                                              // DE: pop
                logic [2:0] f;
                f = 3'(rnd(8));
                if (f[2:1] == 1) f = 0;
                if ((f[2:1] == 3) && rnd(3) != 0) f = 1;
                i.opc = {3'd6, 2'b11, f, r == 0 ? 3'd1 : r};
            end
            23, 24, 25: begin                                                              // D8, DC: memory
                i.opc = {rnd(2) == 0 ? 3'd4 : 3'd0, 2'b00, 3'(rnd(8)), 3'd6}; i.memop = 1;
                if (i.opc[10] == 0) i.mval = {48'b0, i.mval[63], 8'(127 - 4 + rnd(9)), 23'($urandom)};
            end
            26: i.opc = rnd(2) == 0 ? {3'd5, 8'(8'he0 + r)} : {3'd5, 8'(8'hd0 + r)};        // FUCOM, FST ST(i)
            27, 28: i.opc = {3'd5, 8'(8'hd8 + r)};                                         // FSTP ST(i)
            29, 30: begin i.opc = {rnd(2) == 0 ? 3'd5 : 3'd1, 2'b00, rnd(2) == 0 ? 3'd3 : 3'd2, 3'd6}; i.memop = 1; end  // FST, FSTP
            31: i.opc = {3'd1, rnd(2) == 0 ? 8'he0 : 8'he1};                               // FCHS, FABS
            32: i.opc = rnd(2) == 0 ? {3'd1, 8'he4} : rnd(2) == 0 ? {3'd6, 8'hd9} : {3'd2, 8'he9};  // FTST, FCOMPP, FUCOMPP
            33: i.opc = {3'd1, rnd(2) == 0 ? 8'he8 : 8'hee};                               // FLD1, FLDZ
            34: i.opc = {3'd7, 8'he0};                                                     // FNSTSW AX
            35: case (rnd(6))
                0: i.opc = {3'd1, 8'hfa};                                                  // FSQRT
                1: i.opc = {3'd1, 8'hfc};                                                  // FRNDINT
                2: i.opc = {3'd1, 8'hd0};                                                  // FNOP
                3: i.opc = {3'd1, 8'he5};                                                  // FXAM
                4: i.opc = {3'd1, 8'hfd};                                                  // FSCALE
                default: begin i.opc = {3'd6, 8'h06}; i.memop = 1; end                     // FIADD m16
            endcase
            36: if (rnd(4) == 0) begin                                                     // FLDCW
                i.opc = {3'd1, 8'h2e}; i.memop = 1;
                i.mval = 80'({4'b0, 2'(rnd(4)), 2'(rnd(4) == 1 ? 2 : rnd(2) == 0 ? 3 : 2), 2'b01, mode == 2 ? 6'($urandom | $urandom) : 6'h3f});
                if (rnd(4) == 0) i.mval[9:8] = 0;
            end else i.opc = {3'd1, 8'hc9};
            default: i.opc = rnd(3) == 0 ? {3'd3, 8'he3} : {3'd3, 8'he2};                  // FNINIT, FNCLEX
        endcase
        if (depth > 6 && rnd(3) != 0) begin i.memop = 0; i.opc = {3'd5, 8'hd8}; end         // keep the stack in range
        if (depth < 2 && rnd(4) != 0) begin i.memop = 1; i.opc = {3'd5, 8'h06}; i.mval = f64(mode); end
        draw = i;
    endfunction

    // Run one instruction on `seq` and keep what it delivered.
    typedef struct packed {logic store; logic nostore; logic [79:0] sval; logic [15:0] fsw;} res_t;
    res_t exp_q[$];
    logic [7:0][79:0] w_st;
    logic [7:0] w_empty;
    logic [15:0] w_fsw, w_fcw, w_fcs, w_fds;
    logic [31:0] w_fip, w_fdp;
    logic [10:0] w_fpop;
    task automatic step_seq(input ins_t i);
        res_t r;
        si = i;
        sgo = 1;
        @(negedge clk);
        sgo = 0;
        while (!sdone) @(negedge clk);
        r.store = i.memop && (i.opc[10:8] == 1 || i.opc[10:8] == 5) && i.opc[5:4] == 1;
        r.nostore = snostore; r.sval = ssval; r.fsw = sfsw;
        exp_q.push_back(r);
        sfin = 1;
        @(negedge clk);
        sfin = 0;
        @(negedge clk);
    endtask
    int fired = 0, paired = 0, slow = 0, checks = 0, back = 0, clocks = 0, held = 0, maxrun = 0, run = 0, refused = 0;
    task automatic fail(input string what);
        $display("%s: opc %h memop %0d mval %h next %h", what, cur.opc, cur.memop, cur.mval, nxt.opc);
        $display("  fsw %h expected %h, fcw %h expected %h, empty %h expected %h", fsw, w_fsw, fcw, w_fcw, empty, w_empty);
        $display("  fip %h expected %h, fdp %h expected %h, op %h expected %h", dut.fpip, w_fip, dut.fpdp, w_fdp, dut.fpop, w_fpop);
        for (int i = 0; i < 8; i++) $display("  R%0d %h expected %h%s", i, st[i], w_st[i], st[i] != w_st[i] ? "  <--" : "");
        $fatal(1, "after %0d instructions", fired + paired + slow);
    endtask
    task automatic compare;
        checks++;
        if (fsw != w_fsw || fcw != w_fcw || empty != w_empty || st != w_st || dut.fpip != w_fip || dut.fpdp != w_fdp ||
            dut.fpop != w_fpop || dut.fpcs != w_fcs || dut.fpds != w_fds) fail("state");
    endtask
    task automatic save_seq;
        w_st = sst; w_empty = sempty; w_fsw = sfsw; w_fcw = sfcw; w_fip = seq.fpip; w_fdp = seq.fpdp;
        w_fcs = seq.fpcs; w_fds = seq.fpds; w_fpop = seq.fpop;
    endtask
    initial begin
        int seed, count;
        logic last, es_pend;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("count=%d", count)) count = 200000;
        void'($urandom(seed));
        cur = '0; nxt = '0; si = '0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        blocks = 0;
        es_pend = 0;
        while (fired + paired + slow < count) begin
            // Draw a block, run it on the sequential unit, then on the pipeline.
            blocks++;
            mode = blocks % 4 == 0 ? 1 : blocks % 4 == 1 ? 2 : 0;
            for (int n = 0; n < 1 + rnd(24); n++) begin
                ins_t i;
                depth = 0;
                for (int j = 0; j < 8; j++) depth += int'(!sempty[j]);
                // An unmasked exception must be cleared before the next
                // instruction that waits (the core raises #MF there).
                i = draw();
                if (sfsw[7]) begin i = '0; i.opc = {3'd3, rnd(8) == 0 ? 8'he3 : 8'he2}; end
                q.push_back(i);
                step_seq(i);
            end
            save_seq();
            while (q.size() != 0) begin
                res_t e;
                cur = q[0];
                nxt = q.size() > 1 ? q[1] : '0;
                e = exp_q[0];
                last = 0;
                if (es_pend) begin
                    // The instruction before left an unmasked exception. A
                    // waiting instruction offered straight behind it must be
                    // refused, so that the core reports #MF.
                    es_pend = 0;
                    cur = '0;
                    cur.opc = {3'd1, 8'hc8};
                    #0.1;
                    while (x_wait) begin @(negedge clk); #0.1; end
                    if (x_ok) fail("instruction accepted after an unmasked exception");
                    refused++;
                    cur = q[0];
                end
                if (rnd(12) == 0) repeat (rnd(4)) @(negedge clk);          // an integer instruction or a miss
                #0.1;
                if (uc.fp) begin
                    while (x_wait) begin
                        run = 0;
                        held++;
                        if (++clocks > 100000000) $fatal(1, "no progress");
                        @(negedge clk);
                        #0.1;
                    end
                    if (x_ok) begin
                        if (e.store && (cur.opc[10] ? x_store : {32'b0, x_store[31:0]}) != e.sval[63:0]) begin
                            $display("stored %h, expected %h nostore %0d", x_store, e.sval, e.nostore);
                            fail("store");
                        end
                        if (e.store && e.nostore) fail("store of a faulting FST");
                        if (cur.opc == 11'h7e0 && fsw != e.fsw) begin
                            $display("FNSTSW %h, expected %h", fsw, e.fsw);
                            fail("FNSTSW");
                        end
                        x_fire = 1;
                        x_xch = q.size() > 1 && uc.fset && un.fxch && x_pair && rnd(8) != 0;
                        fired++;
                        if (++run > maxrun) maxrun = run;
                        es_pend = e.fsw[7];
                        void'(q.pop_front()); void'(exp_q.pop_front());
                        if (x_xch) begin paired++; void'(q.pop_front()); void'(exp_q.pop_front()); end
                        @(negedge clk);
                        x_fire = 0; x_xch = 0;
                        clocks++;
                        last = 1;
                    end
                end
                if (!last) begin
                    run = 0;
                    while (!idle) @(negedge clk);
                    slow++;
                    go = 1;
                    @(negedge clk);
                    go = 0;
                    while (!done) @(negedge clk);
                    if (e.store && (nostore != e.nostore || (!nostore && sval != e.sval))) fail("slow store");
                    fin = 1;
                    @(negedge clk);
                    fin = 0;
                    es_pend = e.fsw[7];
                    void'(q.pop_front()); void'(exp_q.pop_front());
                end
            end
            while (!idle) @(negedge clk);
            #0.1;
            compare();
        end
        if (fired < count / 2 || paired < count / 100 || slow < count / 50 || maxrun < 8 || refused < count / 1000)
            $fatal(1, "poor coverage: %0d %0d %0d %0d", fired, paired, slow, maxrun);
        $display("tb_fpu: PASS %0d pipelined, %0d paired FXCH, %0d sequential, %0d comparisons, %0d refused after an exception, %0d clocks held in E, longest run %0d",
                 fired, paired, slow, checks, refused, held, maxrun);
        $finish;
    end
endmodule
/* verilator lint_on UNUSEDSIGNAL */
