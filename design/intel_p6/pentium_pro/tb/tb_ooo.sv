`timescale 1ns/1ps
// Random and directed test of the out-of-order engine. Micro-ops of a random
// program, with wrong paths behind mispredicted branches, run on units with
// random latencies. A sequential model executes the same program; registers
// and flags are compared after every clock in which something retires.
module tb_ooo;
    import p6_pkg::*;
    parameter bit INORDER = 0;
    parameter int ROB_N = 40, RS_N = 20;
    logic clk = 0, rst_n = 0;
    always #0.5 clk = !clk;

    uop_t [2:0] q; logic [1:0] q_n, q_pop;
    logic [4:0] ready; iss_t [4:0] iss; wb_t [2:0] wb;
    logic [1:0] fin_v, fin_fault; tag_t [1:0] fin_tag;
    logic hold, boundary, restart, clear, fault, flush;
    logic [2:0] rt_v; tag_t [2:0] rt_tag; uop_t [2:0] rt_u; tag_t restart_tag, head;
    logic [4:0] lb_room = 16, sb_room = 12; tag_t tail, nuke_tag = 0; logic nuke = 0, refetch;
    logic empty;
    logic [5:0] fp_mask = '1;
    logic fp_ne = 1, ignne_n = 1, fp_abort;
    logic fsw_clex = 0, fsw_init = 0, fsw_we = 0, sy_fpwe = 0; logic [10:0] fsw, fsw_d = 0;
    logic [2:0] sy_fsel = 0; logic [79:0] sy_fpd = 0, sy_frd;
    logic shadow = 0, at_boundary, int_take;
    bit taking = 0; int unsigned taken_ints = 0;
    assign int_take = at_boundary && taking;
    // The system unit's way into the register file is idle here
    logic [31:0] sy_eax, sy_ecx, sy_edx, sy_esi, sy_edi, sy_ebx, sy_ebp;
    logic sy_we = 0, sy_w16 = 0, sy_fwe = 0; lreg_t sy_r = 0; logic [31:0] sy_d = 0, sy_esp, sy_t0, sy_t1; logic [5:0] sy_f = 0, sy_af;
    logic [ROB_N-1:0] code_store = '0;
    logic [31:0] head_eip, branch_target;
    logic branch_taken, branch_miss, taken_miss, rep_exit, resource_stall, partial_stall;
    p6_ooo #(.ROB_N(ROB_N), .RS_N(RS_N), .INORDER(INORDER)) dut (.*, .warm(1'b0));

    // What a micro-op computes. The value depends on every operand bit that it may read.
    function automatic logic [DW-1:0] res(input uop_t u, input logic [DW-1:0] a, b, input logic [5:0] f);
        logic [DW-1:0] x;
        x = (u.a.v ? a : 80'h5) + {(u.b.v || u.bimm ? b[DW-2:0] : 79'h0), 1'b0} + 80'(u.op);
        if (u.fr[0]) x = x + 80'(f[0]);
        if (u.fr[1]) x = x ^ 80'(f[5:1]);
        if (u.zero) x = 0;
        if (u.d.r[4:3] == 0) case (u.d.sz) 0: x = 80'(x[7:0]); 1: x = 80'(x[15:0]); default: x = 80'(x[31:0]); endcase
        return x;
    endfunction
    function automatic logic [5:0] fl(input logic [DW-1:0] x, input uop_t u);
        return x[5:0] ^ x[13:8] ^ u.op[5:0];
    endfunction

    // Program: the index is in `eip`; the wrong path has bit 31 set
    uop_t prog [$];
    logic [31:0][DW-1:0] mr; logic [5:0] mf;     // sequential model
    int unsigned n, seed, mode, pc, wrong, done_n, clocks, stalls;
    bit onwrong, cut = 0;
    int unsigned bads, faults, flushes, ooos;

    function automatic opnd_t ro(input int unsigned kinds);
        opnd_t o;
        o = '0;
        if ($urandom_range(9) == 0) return o;
        o.v = 1;
        o.r = $urandom_range(9) < 7 ? 5'($urandom_range(kinds)) : 5'($urandom_range(31));
        o.sz = 2'($urandom_range(9) < 5 ? 2 : $urandom_range(2));
        if (o.r[4:3] != 0) o.sz = 2;
        if (o.r[4:2] == 0 && o.sz == 0) o.hi = $urandom_range(1) == 1;
        if (o.r[4:2] == 1 && o.sz == 0) o.r[2] = 0;
        return o;
    endfunction
    function automatic uop_t rnd(input logic [31:0] id);
        uop_t u;
        int unsigned p;
        u = '0; u.eip = id; u.op = 7'($urandom);
        p = $urandom_range(19);
        u.port = p < 9 ? P_01 : p < 11 ? P_0 : p < 13 ? P_1 : p < 16 ? P_LD : p < 17 ? P_STA : p < 18 ? P_STD : p < 19 ? P_1 : P_NONE;
        // Every third seed has many micro-ops that need no place in the reservation station
        if (seed % 3 == 0 && $urandom_range(1) == 0) u.port = P_NONE;
        if (u.port != P_NONE) begin
            u.a = ro(7); u.b = ro(7);
            if ($urandom_range(3) == 0) begin u.b = '0; u.bimm = 1; u.imm = $urandom; end
            u.fr = $urandom_range(3) == 0 ? 2'($urandom) : 0;
            if (u.port != P_STA && u.port != P_STD) begin
                u.d = ro(7);
                u.fw = 2'($urandom_range(3) < 2 ? 3 : $urandom);
                u.zero = u.d.v && u.d.r[4:3] == 0 && u.d.sz == 2 && $urandom_range(5) == 0;
            end
            u.br = p == 18;
        end
        u.last = $urandom_range(2) != 0;
        u.fault = u.port == P_NONE && $urandom_range(seed % 3 == 0 ? 255 : 15) == 0;
        u.flush = $urandom_range(99) == 0;
        return u;
    endfunction

    // Units: port 0 with latencies 1 to 6, port 1 one clock, loads 1 to 12
    iss_t pipe [3][16]; bit pv [3][16];
    iss_t st [2]; bit sv [2];
    bit bad_of [int unsigned], flt_of [int unsigned];
    int unsigned lat [3];
    always_comb for (int k = 0; k < 3; k++) begin
        wb[k] = '0;
        if (pv[k][0]) begin
            wb[k].v = 1; wb[k].tag = pipe[k][0].tag;
            wb[k].d = res(pipe[k][0].u, pipe[k][0].a, pipe[k][0].b, pipe[k][0].f);
            wb[k].f = fl(wb[k].d, pipe[k][0].u);
            wb[k].bad = pipe[k][0].u.br && (pipe[k][0].u.eip[31] ? pipe[k][0].u.op[0] : bad_of.exists(pipe[k][0].u.eip));
            wb[k].taken = pipe[k][0].u.br && pipe[k][0].u.op[1];
            wb[k].fault = k == 2 && flt_of.exists(pipe[k][0].u.eip);
        end
    end
    always_comb begin
        for (int k = 0; k < 2; k++) begin fin_v[k] = sv[k]; fin_tag[k] = st[k].tag; end
        fin_fault = 0;
    end
    function automatic int unsigned age(input tag_t t);
        return t >= head ? 32'(t) - 32'(head) : 32'(t) + ROB_N - 32'(head);
    endfunction
    always_comb begin
        ready = 5'h1f;
        for (int k = 0; k < 3; k++) ready[k] = !pv[k][lat[k]];
    end
    always @(posedge clk) begin
        for (int k = 0; k < 3; k++) begin
            for (int j = 0; j < 15; j++) begin
                pv[k][j] <= pv[k][j+1] && !clear && !(restart && age(pipe[k][j+1].tag) > age(restart_tag));
                pipe[k][j] <= pipe[k][j+1];
            end
            pv[k][15] <= 0;
            if (iss[k].v) begin pv[k][lat[k]-1] <= 1; pipe[k][lat[k]-1] <= iss[k]; end
            if (mode == 0) lat[k] <= k == 1 ? 1 : k == 0 ? $urandom_range(6, 1) : $urandom_range($urandom_range(3) == 0 ? 12 : 3, 1);
        end
        for (int k = 0; k < 2; k++) begin sv[k] <= iss[3+k].v; st[k] <= iss[3+k]; end
        if (!rst_n) begin for (int k = 0; k < 3; k++) for (int j = 0; j < 16; j++) pv[k][j] <= 0; sv[0] <= 0; sv[1] <= 0; end
    end

    // Front end: up to three micro-ops, wrong path after a mispredicted branch
    always @(negedge clk) if (rst_n) begin
        int unsigned p; bit w;
        p = pc; w = onwrong; q_n = 0;
        for (int i = 0; i < 3; i++) if ((w || p < n) && (mode != 0 || $urandom_range(15) != 0)) begin
            q[i] = w ? rnd(32'h80000000 | (wrong + i)) : prog[p];
            q_n = 2'(i + 1);
            if (!w) begin if (bad_of.exists(p)) w = 1; p++; end
        end else break;
        hold = mode == 0 && $urandom_range(15) == 0;
        shadow = mode == 0 && $urandom_range(15) == 0;
        taking = $urandom_range(3) == 0;
    end
    function automatic void fail(input string s);
        $display("FAIL seed %0d clock %0d: %s", seed, clocks, s); $fatal(1);
    endfunction
    always @(posedge clk) if (rst_n) begin
        logic [31:0] id; logic [DW-1:0] a, b, r; uop_t u; bit chk;
        clocks <= clocks + 1; chk = 0;
        for (int i = 0; i < 3; i++) if (2'(i) < q_pop) begin
            if (q[i].eip[31]) wrong <= wrong + 3;
            else begin pc = q[i].eip + 1; if (bad_of.exists(q[i].eip)) onwrong = 1; end
        end
        if (hold && boundary && rt_v != 0) fail("retired across a held instruction boundary");
        for (int i = 1; i < 3; i++) if (hold && rt_v[i] && rt_u[i-1].last) fail("retired across a held boundary inside a group");
        for (int i = 1; i < 3; i++) if (shadow && rt_v[i] && rt_u[i-1].last) fail("two instructions retired in the shadow");
        // An interrupt: nothing retires, and the program goes on where it was
        if (int_take) begin
            if (rt_v != 0 || !hold || !boundary || dut.u_rob.cnt == 0) fail("interrupt taken at a wrong place");
            if (!rt_u[0].eip[31] && rt_u[0].eip != done_n) fail($sformatf("interrupt before %0h, expected %0h", rt_u[0].eip, done_n));
            taken_ints++;
        end
        // Cancelled micro-ops must not take a port
        if (restart) cut <= 1; else if (clear) cut <= 0;
        for (int p = 0; p < 5; p++) if (iss[p].v && age(iss[p].tag) >= 32'(dut.u_rob.cnt)) fail("cancelled micro-op issued");
        if (cut && q_pop != 0) fail("renamed before the mispredicted branch retired");
        for (int i = 0; i < 3; i++) if (rt_v[i]) begin
            chk = 1;
            if (rt_u[i].eip != done_n) fail($sformatf("retired %0h, expected %0h", rt_u[i].eip, done_n));
            u = prog[done_n];
            a = rd(u.a); b = u.bimm ? 80'(u.imm) : rd(u.b); r = res(u, a, b, mf);
            if (u.port != P_NONE && u.d.v) begin
                if (u.d.r[4:3] != 0) mr[u.d.r] = r;
                else if (u.d.hi) mr[u.d.r][15:8] = r[7:0];
                else case (u.d.sz) 0: mr[u.d.r][7:0] = r[7:0]; 1: mr[u.d.r][15:0] = r[15:0]; default: mr[u.d.r][31:0] = r[31:0]; endcase
            end
            if (u.fw[0]) mf[0] = fl(r, u) & 1;
            if (u.fw[1]) begin logic [5:0] g; g = fl(r, u); mf[5:1] = g[5:1]; end
            done_n++;
        end
        if (restart && !clear) begin
            bads <= bads + 1;
            // the branch may itself be on a wrong path: then the older one redirects later
            if (!dut.u_rob.rou[restart_tag].eip[31]) begin onwrong = 0; pc = dut.u_rob.rou[restart_tag].eip + 1; end
        end
        if (fault) begin
            faults <= faults + 1;
            if (!(flt_of.exists(done_n) || prog[done_n].fault)) fail("unexpected fault");
            flt_of.delete(done_n);
            // The handler repairs the cause; the micro-op runs again
            prog[done_n].fault = 0;
        end
        if (int_take) begin onwrong = 0; pc = done_n; end
        if (fault || flush) begin onwrong = 0; pc = done_n; flushes <= flushes + 32'(flush); end
        if (chk) begin
            #0.1;
            if (dut.u_rob.rrf !== mr) begin
                for (int r = 0; r < 32; r++) if (dut.u_rob.rrf[r] !== mr[r]) $display("register %0d: %h, expected %h", r, dut.u_rob.rrf[r], mr[r]);
                fail($sformatf("registers after %0d", done_n - 1));
            end
            if (dut.u_rob.af !== mf) fail($sformatf("flags after %0d", done_n - 1));
            stalls = 0;
        end else begin stalls++; if (stalls > 200) fail("no progress"); end
        for (int p = 0; p < 5; p++) if (iss[p].v && !iss[p].u.eip[31] && age(iss[p].tag) > 0) ooos <= ooos + 1;
    end
    function automatic logic [DW-1:0] rd(input opnd_t o);
        if (!o.v) return 0;
        if (o.r[4:3] != 0) return mr[o.r];
        if (o.hi) return 80'(mr[o.r][15:8]);
        return o.sz == 0 ? 80'(mr[o.r][7:0]) : o.sz == 1 ? 80'(mr[o.r][15:0]) : 80'(mr[o.r][31:0]);
    endfunction

    // Directed programs
    function automatic opnd_t g(input int r, input int sz = 2, input bit hi = 0);
        return '{v: 1'b1, r: 5'(r), sz: 2'(sz), hi: hi};
    endfunction
    function automatic uop_t mk(input port_t p, input opnd_t d, input opnd_t a, input opnd_t b);
        uop_t u; u = '0; u.port = p; u.d = d; u.a = a; u.b = b; u.last = 1; return u;
    endfunction
    task automatic run(output int unsigned c);
        n = prog.size();
        foreach (prog[i]) prog[i].eip = i;
        rst_n = 0; pc = 0; done_n = 0; onwrong = 0; mr = '0; mf = 0; stalls = 0; q_n = 0; hold = 0;
        repeat (3) @(posedge clk);
        #0.2 clocks = 0; rst_n = 1;
        while (done_n < n) @(posedge clk);
        #0.2 c = clocks; rst_n = 0;
        @(posedge clk);
    endtask
    task automatic timing(input string name, input int lo, input int hi);
        int unsigned c;
        run(c);
        $display("%-46s %0d clocks for %0d micro-ops%s", name, c, n, INORDER ? "" : (c < lo || c > hi) ? "  FAIL" : "  ok");
        if (!INORDER && (c < lo || c > hi)) $fatal(1);
        prog.delete();
    endtask

    initial begin
        opnd_t z; int unsigned c;
        z = '0;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("mode=%d", mode)) mode = 0;
        if (!$value$plusargs("n=%d", n)) n = 200000;
        void'($urandom(seed));
        if (mode == 0) begin
            lat = '{1, 1, 1};
            for (int i = 0; i < n; i++) begin
                prog.push_back(rnd(i));
                if (prog[i].br && $urandom_range(3) == 0) bad_of[i] = 1;
                if (prog[i].port == P_LD && $urandom_range(40) == 0) flt_of[i] = 1;
            end
            run(c);
            $display("ooo: PASS seed %0d: %0d micro-ops, %0d clocks, %0d mispredicted, %0d faults, %0d flushes, %0d left early",
                     seed, n, c, bads, faults, flushes, ooos);
        end else begin
            lat = '{1, 1, 3};
            for (int i = 0; i < 300; i++) begin prog.push_back(mk(P_01, g(i%2), z, z)); prog.push_back(mk(P_01, g(2+i%2), z, z)); prog.push_back(mk(P_LD, g(4+i%2), z, z)); end
            timing("two ALU and one load, independent", 300, 312);
            for (int i = 0; i < 900; i++) prog.push_back(mk(P_01, g(0), g(0), z));
            timing("chain of one-clock operations", 900, 912);
            for (int i = 0; i < 300; i++) prog.push_back(mk(P_LD, g(6), g(6), z));
            timing("chain of loads", 900, 912);
            for (int i = 0; i < 300; i++) begin prog.push_back(mk(P_LD, g(6), g(6), z)); for (int j = 0; j < 5; j++) prog.push_back(mk(P_01, g(j), z, z)); end
            timing("chain of loads beside independent ALU work", 895, 915);
            for (int i = 0; i < 300; i++) begin prog.push_back(mk(P_01, g(0, 0), z, z)); prog.push_back(mk(P_01, g(1), g(0), z)); end
            timing("partial register read, 300 times", 1200, 2100);
            for (int i = 0; i < 300; i++) begin prog.push_back(mk(P_01, g(0), z, z)); prog[$].zero = 1; prog.push_back(mk(P_01, g(0, 0), z, z)); prog.push_back(mk(P_01, g(1), g(0), z)); end
            timing("the same after XOR EAX,EAX", 440, 620);
            for (int i = 0; i < 300; i++) for (int j = 0; j < 3; j++) prog.push_back(mk(j == 2 ? P_LD : P_01, g(8+j), g(2*j), g(2*j+1)));
            timing("six different registers read in each group", 890, 915);
            for (int i = 0; i < 300; i++) begin prog.push_back(mk(P_1, z, z, z)); prog[$].br = 1; prog[$].op = 2; prog.push_back(mk(P_01, g(1), z, z)); prog.push_back(mk(P_LD, g(2), z, z)); end
            timing("taken branch in each group of three", 300, 316);
            // Finished work behind a slow chain: each taken branch needs a retirement clock of its own
            for (int i = 0; i < 100; i++) begin
                for (int j = 0; j < 10; j++) prog.push_back(mk(P_LD, g(6), g(6), z));
                for (int j = 0; j < 12; j++) begin prog.push_back(mk(P_1, z, z, z)); prog[$].br = 1; prog[$].op = 2; prog.push_back(mk(P_0, g(1), z, z)); end
                prog[$].flush = 1;
            end
            timing("backlog of 12 taken branches, 100 times", 4600, 4850);
            // A long wrong path must not delay the right one
            for (int i = 0; i < 100; i++) begin prog.push_back(mk(P_1, z, z, z)); prog[$].br = 1; bad_of[2*i] = 1; prog.push_back(mk(P_01, g(1), z, z)); end
            timing("misprediction every second micro-op", 500, 630);        // 609 to 621 over eight seeds
        end
        $finish;
    end
endmodule
