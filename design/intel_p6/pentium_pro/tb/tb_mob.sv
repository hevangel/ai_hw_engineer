`timescale 1ns/1ps
// Memory order buffer and data cache behind the out-of-order engine. Random
// loads and stores of all sizes with overlaps, late addresses, misses, page
// faults, mispredictions and a second processor that writes the same lines.
// Values are compared with a sequential memory at retirement.
module tb_mob;
    import p6_pkg::*;
    parameter int MSHR = 4;
    parameter bit FORWARD = 1;
    localparam int ROB_N = 40;
    logic clk = 0, rst_n = 0;
    always #0.5 clk = !clk;

    uop_t [2:0] q; logic [1:0] q_n, q_pop;
    logic [4:0] ready; iss_t [4:0] iss; wb_t [2:0] wb;
    logic [1:0] fin_v, fin_fault; tag_t [1:0] fin_tag;
    logic hold = 0, boundary, restart, clear, fault, flush, nuke, refetch;
    logic [2:0] rt_v; tag_t [2:0] rt_tag; uop_t [2:0] rt_u; tag_t restart_tag, head, tail, nuke_tag;
    logic [4:0] lb_room, sb_room;
    logic empty;
    logic [5:0] fp_mask = '1;
    logic fp_ne = 1, ignne_n = 1, fp_abort;
    logic fsw_clex = 0, fsw_init = 0, fsw_we = 0, sy_fpwe = 0; logic [10:0] fsw, fsw_d = 0;
    logic [2:0] sy_fsel = 0; logic [79:0] sy_fpd = 0, sy_frd;
    logic [ROB_N-1:0] seg_bad = 0, unaligned = 0;
    logic shadow = 0, at_boundary, int_take = 0;
    logic [31:0] sy_eax, sy_ecx, sy_edx, sy_esi, sy_edi, sy_ebx, sy_ebp;
    logic sy_we = 0, sy_w16 = 0, sy_fwe = 0; lreg_t sy_r = 0; logic [31:0] sy_d = 0, sy_esp, sy_t0, sy_t1; logic [5:0] sy_f = 0, sy_af;
    logic [ROB_N-1:0] code_store;
    logic fetch_v = 0, fetch_reset = 0, fetch_wait;
    logic [35:5] fetch_line = 0;
    logic [31:0] head_eip, branch_target;
    logic branch_taken, branch_miss, taken_miss, rep_exit, resource_stall, partial_stall;
    p6_ooo dut (.*, .warm(1'b0));
    logic ld_ready, sta_ready, ld_v, sta_v, std_v; tag_t ld_tag, sta_tag, std_tag; logic [31:0] ld_la, sta_la; logic [63:0] std_d;
    logic t_rmw;
    logic [1:0] t_v, t_hit, t_fault; logic [1:0][31:0] t_la; logic [1:0][35:12] t_pa; logic t_wake;
    wb_t ld_wb; logic sta_fin, std_fin, sta_fault; tag_t sta_ftag, std_ftag; logic sb_empty;
    logic rq_v, rq_own, rq_ready, rs_v = 0, rs_shared = 0, ev_v, ev_ready, sn_v = 0, sn_inv = 0, sn_hit, sn_hitm;
    logic [1:0] rq_id, rs_id = 0, rs_chunk = 0; logic [35:3] rq_pa; logic [63:0] rs_d = 0;
    logic [35:5] ev_pa, sn_pa = 0; logic [255:0] ev_d, sn_d;
    // The page walker's port: see below
    logic [1:0] t_old; logic w_wr = 0; logic [7:0] w_be = 0; logic [63:0] w_wd = 0; logic w_v = 0, w_hi = 0, w_ack; logic [35:3] w_pa = 0; logic [6:5] w_set = 0; logic [31:0] w_exp = 0; logic [63:0] w_d;
    logic [1:0][2:0] data_type = {2{MT_WB}};
    logic direct_inv = 0; logic [35:5] direct_inv_pa = 0;
    logic direct_load, direct_store, direct_ack = 0;
    logic [255:0] direct_data = 0, direct_wdata;
    logic [35:5] direct_pa;
    logic [31:0] direct_mask;
    logic [2:0] direct_type;
    logic apic_en = 0, apic_ready = 0, apic_req, apic_write, apic_dword;
    logic [35:12] apic_page = 0;
    logic [11:0] apic_addr;
    logic [31:0] apic_wdata, apic_rdata = 0;
    logic data_empty, cache_req = 0, cache_wb = 0;
    p6_mob #(.MSHR(MSHR), .FORWARD(FORWARD)) mob (.*, .al_u(q), .al_n(q_pop));

    function automatic logic [DW-1:0] res(input uop_t u, input logic [DW-1:0] a, b);
        logic [DW-1:0] x;
        x = (u.a.v ? a : 80'h5) + {(u.b.v || u.bimm ? b[DW-2:0] : 79'h0), 1'b0} + 80'(u.op);
        if (u.d.r[4:3] == 0) case (u.d.sz) 0: x = 80'(x[7:0]); 1: x = 80'(x[15:0]); default: x = 80'(x[31:0]); endcase
        return x;
    endfunction
    // Linear address of a load or store address micro-op
    function automatic logic [31:0] addr(input uop_t u, input logic [DW-1:0] a);
        return u.imm + (u.a.v ? 32'(a[4:0]) : 0);
    endfunction
    // Pages map to other places in memory
    function automatic logic [35:0] phys(input logic [31:0] la);
        return {4'h9, la[31:12] ^ 20'h00055, la[11:0]};
    endfunction

    // Execution
    iss_t e0, e1, e2, e3, e4; int dly; bit slow [int unsigned]; bit bad_of [int unsigned], flt_of [int unsigned];
    int unsigned hold0 = 0;
    always_ff @(posedge clk) begin
        e1 <= iss[1]; e2 <= iss[2]; e3 <= iss[3]; e4 <= iss[4];
        if (hold0 == 0) begin e0 <= iss[0]; hold0 <= iss[0].v && slow.exists(iss[0].u.eip) ? 12 : 0; end else hold0 <= hold0 - 1;
        if (!rst_n) begin e0 <= '0; e1 <= '0; e2 <= '0; e3 <= '0; e4 <= '0; hold0 <= 0; end
        else if (clear) begin e0.v <= 0; hold0 <= 0; end
        else if (restart && e0.v && hold0 != 0 && ag(e0.tag) > ag(restart_tag)) begin e0.v <= 0; hold0 <= 0; end
    end
    function automatic int unsigned ag(input tag_t t);
        return t >= head ? 32'(t) - 32'(head) : 32'(t) + ROB_N - 32'(head);
    endfunction
    always_comb begin
        ready = {1'b1, sta_ready, ld_ready, 1'b1, hold0 == 0};
        wb = '0;
        wb[0].v = e0.v && hold0 == 0; wb[0].tag = e0.tag; wb[0].d = res(e0.u, e0.a, e0.b);
        wb[1].v = e1.v; wb[1].tag = e1.tag; wb[1].d = res(e1.u, e1.a, e1.b);
        wb[1].bad = e1.u.br && (e1.u.eip[31] ? e1.u.op[0] : bad_of.exists(e1.u.eip));
        wb[2] = ld_wb;
        ld_v = e2.v; ld_tag = e2.tag; ld_la = addr(e2.u, e2.a);
        sta_v = e3.v; sta_tag = e3.tag; sta_la = addr(e3.u, e3.a);
        std_v = e4.v; std_tag = e4.tag; std_d = e4.b[63:0];
        fin_v = {std_fin, sta_fin}; fin_tag = {std_ftag, sta_ftag}; fin_fault = {1'b0, sta_fault};
    end

    // Translation: pages drop out at random and come back after a while
    bit present [64]; bit bad_page [64]; int walk = 0; int mode;
    always_comb for (int k = 0; k < 2; k++) begin
        t_hit[k] = present[t_la[k][17:12]]; t_fault[k] = bad_page[t_la[k][17:12]];
        t_pa[k] = 24'(phys(t_la[k]) >> 12);
    end
    always_ff @(posedge clk) begin
        t_wake <= 0;
        if (mode == 0 && $urandom_range(300) == 0) present[$urandom_range(63)] <= 0;
        if (walk > 0) begin walk <= walk - 1; if (walk == 1) begin for (int i = 0; i < 64; i++) present[i] <= 1; t_wake <= 1; end end
        else if ((t_v[0] && !t_hit[0]) || (t_v[1] && !t_hit[1])) walk <= $urandom_range(20, 2);
        if (!rst_n) begin for (int i = 0; i < 64; i++) present[i] <= 1; walk <= 0; end
    end

    // Second-level cache with random latency; beats of one line together
    logic [255:0] mem [logic [30:0]];
    function automatic logic [255:0] line(input logic [30:0] a);
        if (!mem.exists(a)) mem[a] = {8{a ^ 32'h5a5a1234}};
        return mem[a];
    endfunction
    typedef struct {logic [1:0] id; logic [35:3] pa; bit own; int due;} rq_t;
    rq_t rqs [$]; int beat = 0; int l2lat = 0; rq_t cur; logic [255:0] curd; bit cursh;
    bit other [logic [30:0]];                    // the other processor has a shared copy
    logic evr = 1, rqr = 1; assign ev_ready = evr && !sn_v; assign rq_ready = rqr && !sn_v;
    int unsigned now = 0, misses = 0, evs = 0, snoops = 0, hitms = 0;
    // The other processor: raises X, then Y, in different lines. Our program also writes to those lines.
    logic [31:0] xn = 0, yn = 0; int turn = 0; bit agent;
    // X is the last word of its line and Y the first, so that loads across two lines can read them
    localparam logic [31:0] XLA = 32'h2001c, YLA = 32'h20120;
    always @(negedge clk) begin
        now++;
        rs_v = 0; sn_v = 0;
        if (rst_n) begin
            evr = mode != 0 || $urandom_range(9) == 0; rqr = mode != 0 || $urandom_range(3) != 0;
            if (beat == 0 && rqs.size() != 0 && rqs[0].due <= now) begin
                cur = rqs.pop_front(); curd = line(cur.pa[35:5]); cursh = !cur.own && mode == 0 && (other.exists(cur.pa[35:5]) || $urandom_range(2) == 0); beat = 4;
                if (cursh) other[cur.pa[35:5]] = 1; else other.delete(cur.pa[35:5]);
            end
            if (beat != 0) begin
                rs_v = 1; rs_id = cur.id; rs_chunk = cur.pa[4:3] ^ 2'(4 - beat); rs_d = curd[64*rs_chunk +: 64]; rs_shared = cursh;
                beat--;
            end else if (agent && ev_v && $urandom_range(3) == 0) begin
                // It also reads lines on their way out, which takes their data over
                sn_v = 1; sn_inv = 0; sn_pa = ev_pa; snoops++;
                #0.1;
                if (!sn_hitm) fail($sformatf("line %h is being written back and the snoop says clean", sn_pa));
                mem[sn_pa] = sn_d; hitms++; other[sn_pa] = 1;
            end else if (agent && $urandom_range(12) == 0) begin
                sn_v = 1; sn_inv = $urandom_range(3) != 0; sn_pa = 31'(phys(turn == 0 ? XLA : YLA) >> 5);
                snoops++;
                #0.1;
                if (sn_hitm) begin mem[sn_pa] = sn_d; hitms++; end
                void'(line(sn_pa));
                if (sn_inv) other.delete(sn_pa); else other[sn_pa] = 1;
                if (sn_inv) begin
                    if (turn == 0) begin xn++; mem[sn_pa][255:224] = xn; end else begin yn = xn; mem[sn_pa][31:0] = yn; end
                    turn = 1 - turn;
                end
            end
        end
    end
    always @(posedge clk) if (rst_n) begin
        if (mob.cneed && other.exists(mob.cpa)) fail($sformatf("write to line %h, which is shared", mob.cpa));
        if (ev_v && ev_ready && other.exists(ev_pa)) fail($sformatf("write back of line %h, which the other processor holds", ev_pa));
        if (ev_v && ev_ready) begin mem[ev_pa] = ev_d; evs++; end
        if (rq_v && rq_ready) begin rq_t r; r = '{id: rq_id, pa: rq_pa, own: rq_own, due: now + (mode == 0 ? $urandom_range(15, 1) : l2lat)}; rqs.push_back(r); misses++; end
    end

    // Reads and marks of page table entries, in lines that the program does not
    // touch but that share its cache sets
    logic [31:0] wm [logic [35:2]];              // words that have been marked
    int unsigned walks = 0, walk_marks = 0;
    function automatic logic [31:0] ww(input logic [35:2] a);
        logic [31:0] v; v = 32'(a[35:5]) ^ 32'h5a5a1234;
        return wm.exists(a) ? wm[a] : v;
    endfunction
    function automatic logic [35:2] wword(input logic [35:3] a, input logic hi);
        return {a, hi};
    endfunction
    always @(negedge clk) begin
        if (!rst_n || mode != 0) w_v = 0;
        else if (!w_v && $urandom_range(5) == 0) begin
            w_v = 1; w_pa = {24'h000700, 2'($urandom), 4'($urandom), 3'($urandom)}; w_hi = 1'($urandom);
            w_set = $urandom_range(1) == 0 ? 2'b0 : {1'($urandom), 1'b1};
            w_exp = ww(wword(w_pa, w_hi)) ^ ($urandom_range(5) == 0 ? 32'h1000 : 32'h0);
        end
    end
    always @(posedge clk) if (rst_n && w_v && w_ack) begin
        logic [35:2] a; a = wword(w_pa, w_hi);
        if (mob.wwrite && mob.cneed) fail("a mark and a store write the cache in one clock");
        if (w_d[31:0] !== ww({w_pa, 1'b0}) || w_d[63:32] !== ww({w_pa, 1'b1})) fail($sformatf("walker reads %h at %h", w_d, w_pa));
        if (w_set != 0 && ((ww(a) ^ w_exp) & ~32'h60) == 0) begin wm[a] = ww(a) | {25'b0, w_set, 5'b0}; walk_marks++; end
        walks++;
        w_v <= 0;
    end

    // Programs and the sequential model
    uop_t prog [$]; logic [31:0][DW-1:0] mr; logic [7:0] mm [logic [31:0]];
    int unsigned n, seed, pc, wrong, done_n, clocks, stalls, loads, bads, nukes, faults, xseen, yseen;
    bit onwrong; logic [31:0] pa_sta; logic [1:0] sz_sta;
    function automatic logic [7:0] rb(input logic [31:0] la);
        logic [35:0] p; logic [31:0] w;
        if (mm.exists(la)) return mm[la];
        p = phys(la); w = 32'(p[35:5]) ^ 32'h5a5a1234;
        return w[8*la[1:0] +: 8];
    endfunction
    function automatic logic [DW-1:0] rd(input opnd_t o);
        if (!o.v) return 0;
        if (o.r[4:3] != 0) return mr[o.r];
        return o.sz == 0 ? 80'(o.hi ? mr[o.r][15:8] : mr[o.r][7:0]) : o.sz == 1 ? 80'(mr[o.r][15:0]) : 80'(mr[o.r][31:0]);
    endfunction
    function automatic opnd_t g(input int r, input int sz = 2);
        return '{v: 1'b1, r: 5'(r), sz: 2'(sz), hi: 1'b0};
    endfunction
    function automatic logic [31:0] place();
        case ($urandom_range(9))
            0, 1, 2, 3: return 32'h10000 + $urandom_range(40);           // many overlaps
            4, 8: return 32'h11000 + $urandom_range(40);                    // same offsets, other page
            // Across a page, or a third line for the same set
            5: return $urandom_range(1) == 0 ? 32'h12fe0 + $urandom_range(60) : 32'h13000 + $urandom_range(40);
            6: return 32'h20000 + $urandom_range(20);                      // shared with the other processor
            7: return YLA + 4 + $urandom_range(20);
            default: return 32'h14000 + $urandom_range(32'h3fff);        // more than the cache holds
        endcase
    endfunction
    // One operation: a load, a store (address and data) or arithmetic
    function automatic void add(ref uop_t p [$], input logic [31:0] id);
        uop_t u; int k; logic [1:0] s;
        u = '0; u.last = 1; k = $urandom_range(19); s = 2'($urandom_range(3));
        u.imm = place(); u.op[1:0] = s;
        if ($urandom_range(3) == 0) u.a = g($urandom_range(7));
        if (u.imm[31:12] == 32'h20) u.a = '0;
        if (k < 8) begin
            u.port = P_LD;
            if (agent && $urandom_range(5) == 0) begin
                u.a = '0; u.op = 2; u.imm = $urandom_range(1) == 0 ? XLA : YLA; u.d = g(31);
                if ($urandom_range(1) == 0) begin u.op = 3; if (u.imm == YLA) u.imm = YLA - 4; end u.eip = id; p.push_back(u); return;
            end
            u.d = s == 3 ? g(16 + $urandom_range(7)) : g($urandom_range(7), 2);
            if (s < 2 && $urandom_range(1) == 0) begin u.op[2] = 1; if ($urandom_range(1) == 0) u.d.sz = 1; end
            else if (s < 2 && $urandom_range(1) == 0) u.d.sz = s;
        end else if (k < 14) begin
            u.port = P_STA; u.last = 0; u.eip = id; p.push_back(u);
            u.port = P_STD; u.a = '0; u.last = 1; id = id + 1; u.b = s == 3 ? g(16 + $urandom_range(7)) : g($urandom_range(7));
        end else if (k < 19) begin
            u.port = $urandom_range(3) == 0 ? P_0 : P_01; u.a = g($urandom_range(7)); u.b = g($urandom_range(23)); u.d = g($urandom_range(3) == 0 ? 16 + $urandom_range(7) : $urandom_range(7));
        end else begin u.port = P_1; u.br = 1; u.a = g($urandom_range(7)); end
        u.eip = id; p.push_back(u);
    endfunction
    uop_t wq [$];
    function automatic void fail(input string s);
        $display("FAIL seed %0d clock %0d micro-op %0d: %s", seed, clocks, done_n, s); $fatal(1);
    endfunction
    always @(negedge clk) if (rst_n) begin
        int unsigned p, wi; bit w;
        p = pc; w = onwrong; q_n = 0; wi = 0;
        // A wrong path starts with a whole instruction
        if (!w) while (wq.size() != 0 && wq[0].port == P_STD) void'(wq.pop_front());
        while (wq.size() < 6) begin add(wq, 32'h80000000 | (wrong & 32'hffffff)); wrong = wrong + 2; end
        for (int i = 0; i < 3; i++) if (w || p < n) begin
            q[i] = w ? wq[wi] : prog[p]; q_n = 2'(i + 1);
            if (w) wi++; else begin if (bad_of.exists(p)) w = 1; p++; end
        end else break;
    end
    always @(posedge clk) if (rst_n) begin
        uop_t u; logic [DW-1:0] r; logic [63:0] d; logic [31:0] la; bit chk;
        clocks <= clocks + 1; chk = 0;
        for (int i = 0; i < 3; i++) if (2'(i) < q_pop) begin
            if (q[i].eip[31]) void'(wq.pop_front());
            else begin pc = q[i].eip + 1; if (bad_of.exists(q[i].eip)) onwrong = 1; end
        end
        for (int i = 0; i < 3; i++) if (rt_v[i]) begin
            chk = 1;
            if (rt_u[i].eip != done_n) fail($sformatf("retired %0h", rt_u[i].eip));
            u = prog[done_n]; la = addr(u, rd(u.a)); r = 0;
            case (u.port)
                P_LD: begin
                    loads <= loads + 1;
                    d = 0; for (int b = 0; b < (1 << u.op[1:0]); b++) d[8*b +: 8] = rb(la + b);
                    if (u.op[2]) begin d = u.op[1:0] == 0 ? {{56{d[7]}}, d[7:0]} : {{48{d[15]}}, d[15:0]}; d = u.d.sz == 1 ? 64'(d[15:0]) : 64'(d[31:0]); end
                    r = 80'(d);
                    if (u.d.r == 31 && agent) begin
                        logic [31:0] v;
                        r = dut.u_rob.rob[rt_tag[i]].d; v = la == YLA - 4 ? r[63:32] : r[31:0];
                        // Processor ordering: never older than what an earlier load has shown
                        if (la == XLA) begin if (v < xseen || v < yseen) fail($sformatf("X = %0d after X = %0d, Y = %0d", v, xseen, yseen)); xseen = v; end
                        else begin if (v < yseen) fail($sformatf("Y = %0d after %0d", v, yseen)); yseen = v; end
                    end
                end
                P_STA: begin pa_sta = la; sz_sta = u.op[1:0]; end
                P_STD: begin d = 64'(rd(u.b)); for (int b = 0; b < (1 << sz_sta); b++) mm[pa_sta + b] = d[8*b +: 8]; end
                default: r = res(u, rd(u.a), rd(u.b));
            endcase
            if (u.d.v) begin
                if (u.d.r[4:3] != 0) mr[u.d.r] = r;
                else case (u.d.sz) 0: mr[u.d.r][7:0] = r[7:0]; 1: mr[u.d.r][15:0] = r[15:0]; default: mr[u.d.r][31:0] = r[31:0]; endcase
            end
            done_n++;
        end
        if (restart && !clear) begin
            bads <= bads + 1;
            if (!dut.u_rob.rou[restart_tag].eip[31]) begin onwrong = 0; pc = dut.u_rob.rou[restart_tag].eip + 1; end
        end
        if (fault) begin
            faults <= faults + 1;
            if (!(prog[done_n].port inside {P_LD, P_STA})) fail("unexpected fault");
            for (int i = 0; i < 64; i++) bad_page[i] <= 0;
        end
        if (refetch) nukes <= nukes + 1;
        if (fault || refetch) begin onwrong = 0; pc = done_n; end
        if (mode == 0 && $urandom_range(3000) == 0) bad_page[$urandom_range(63)] <= 1;
        if (chk) begin
            #0.1;
            for (int k = 0; k < 32; k++) if (dut.u_rob.rrf[k] !== mr[k]) begin for (int j = done_n > 14 ? done_n - 14 : 0; j < done_n; j++) $display("  %0d %s op %0d d%0d a%0d.%0d imm %h", j, prog[j].port.name(), prog[j].op, prog[j].d.r, prog[j].a.v, prog[j].a.r, prog[j].imm); fail($sformatf("%s: register %0d is %h, expected %h", prog[done_n-1].port.name(), k, dut.u_rob.rrf[k], mr[k])); end
            stalls = 0;
        end else begin stalls++; if (stalls > 2000) fail("no progress"); end
    end
    task automatic run(output int unsigned c);
        n = prog.size();
        foreach (prog[i]) prog[i].eip = i;
        if (agent) begin
            void'(line(31'(phys(XLA) >> 5))); mem[31'(phys(XLA) >> 5)][255:224] = 0; void'(line(31'(phys(YLA) >> 5))); mem[31'(phys(YLA) >> 5)][31:0] = 0;
        end
        rst_n = 0; pc = 0; done_n = 0; wm.delete(); onwrong = 0; mr = '0; stalls = 0; q_n = 0; beat = 0; rqs.delete(); wq.delete(); other.delete();
        repeat (3) @(posedge clk);
        #0.2 clocks = 0; rst_n = 1;
        while (done_n < n || !sb_empty) @(posedge clk);
        #0.2 c = clocks;
    endtask
    task automatic timing(input string name, input int lo, input int hi);
        int unsigned c; bit b;
        run(c); b = MSHR != 4 || !FORWARD;
        $display("%-52s %0d clocks%s", name, c, b ? "" : (c < lo || c > hi) ? "  FAIL" : "  ok");
        if (!b && (c < lo || c > hi)) $fatal(1);
        prog.delete(); mm.delete(); mem.delete();
    endtask
    function automatic uop_t mk(input port_t p, input opnd_t d, input opnd_t a, input opnd_t b, input logic [31:0] imm = 0, input int sz = 2);
        uop_t u; u = '0; u.port = p; u.d = d; u.a = a; u.b = b; u.last = 1; u.imm = imm; u.op = 7'(sz); return u;
    endfunction
    initial begin
        int unsigned c; opnd_t z; z = '0;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("mode=%d", mode)) mode = 0;
        if (!$value$plusargs("n=%d", n)) n = 100000;
        agent = $test$plusargs("agent");
        void'($urandom(seed));
        if (mode == 0) begin
            while (prog.size() < n) add(prog, prog.size());
            foreach (prog[i]) begin if (prog[i].br && $urandom_range(3) == 0) bad_of[i] = 1; if (prog[i].port == P_0 && $urandom_range(1) == 0) slow[i] = 1; end
            run(c);
            // What is left in the cache and memory
            for (int s = 0; s < 128; s++) for (int w = 0; w < DC_WAYS; w++) if (mob.ms[s][w] == 3) mem[{mob.tg[s][w], 7'(s)}] = mob.da[s][w];
            if (mob.ew) mem[mob.ewa] = mob.ewd;
            foreach (mm[a]) begin
                logic [35:0] p; logic [255:0] l; p = phys(a); l = line(p[35:5]);
                if (l[8*p[4:0] +: 8] !== mm[a]) fail($sformatf("memory at %h is %h, expected %h", a, l[8*p[4:0] +: 8], mm[a]));
            end
            foreach (wm[a]) begin
                logic [255:0] l; l = line(a[35:5]);
                if (l[32*a[4:2] +: 32] !== wm[a]) fail($sformatf("marked word %h is %h, expected %h", a, l[32*a[4:2] +: 32], wm[a]));
            end
            if (walks == 0 || walk_marks == 0) fail("the walker's port was not used");
            $display("mob: PASS seed %0d: %0d micro-ops, %0d loads, %0d clocks, %0d lines read, %0d written back, %0d snoops (%0d modified), %0d mispredicted, %0d faults, %0d loads repeated for order",
                     seed, n, loads, c, misses, evs, snoops, hitms, bads, faults, nukes);
        end else begin
            l2lat = 6;
            for (int i = 0; i < 301; i++) prog.push_back(mk(P_LD, g(i % 8), z, z, 32'h10000 + 4 * (i % 8)));
            timing("300 independent loads, hits", 300, 325);
            for (int i = 0; i < 200; i++) prog.push_back(mk(P_LD, g(i % 8), z, z, 32'h14000 + 32 * i));
            timing("200 loads from different lines, L2 latency 6", 800, 1000);
            l2lat = 40;
            for (int i = 0; i < 100; i++) prog.push_back(mk(P_LD, g(i % 8), z, z, 32'h14000 + 32 * i));
            timing("100 loads from different lines, latency 40", 1000, 1500);
            // 20 misses one after the other would need more than 880 clocks
            for (int i = 0; i < 20; i++) begin
                prog.push_back(mk(P_LD, g(0), z, z, 32'h14000 + 32 * i));
                for (int j = 0; j < 30; j++) prog.push_back(j % 3 == 0 ? mk(P_LD, g(1 + j % 7), z, z, 32'h10000 + 4 * (j % 8)) : mk(P_01, g(1 + j % 7), g(1 + j % 7), z));
            end
            timing("20 misses of 40 clocks, each before 10 hits, 20 ALU", 400, 880);
            l2lat = 6;
            for (int i = 0; i < 200; i++) begin prog.push_back(mk(P_STA, z, z, z, 32'h10000)); prog.push_back(mk(P_STD, z, z, g(0))); prog.push_back(mk(P_LD, g(0), z, z, 32'h10000)); end
            timing("200 stores, each read back at once", 600, 1050);
            for (int i = 0; i < 200; i++) begin prog.push_back(mk(P_STA, z, z, z, 32'h10000, 0)); prog.push_back(mk(P_STD, z, z, g(0))); prog.push_back(mk(P_LD, g(0), z, z, 32'h10000)); end
            timing("200 byte stores read back as doublewords", 1400, 3400);
            for (int k = 0; k < 2; k++) begin
                for (int i = 0; i < 200; i++) begin
                    prog.push_back(mk(P_STA, z, z, z, 32'h10000 + 4 * (i % 4))); prog.push_back(mk(P_STD, z, z, g(0)));
                    prog.push_back(mk(P_LD, g(1), z, z, (k == 0 ? 32'h10050 : 32'h10040) + 4 * (i % 4)));
                end
                timing(k == 0 ? "200 stores and 200 loads in different banks" : "200 stores and 200 loads in the same banks", k == 0 ? 200 : 260, k == 0 ? 260 : 420);
            end
        end
        $finish;
    end
endmodule
