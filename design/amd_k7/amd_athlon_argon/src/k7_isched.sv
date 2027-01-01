// One integer queue: six MacroOps, each with up to three operations that leave when their operands are there
// (specification 8.1, 8.2).
module k7_isched
    import k7_pkg::*;
#(
    parameter int N = 6
) (
    input  logic        clk, rst_n,
    input  kill_t       kill,
    output logic        room,
    input  logic        in_v,
    input  ent_t        in,
    // Results: 0 to 2 IEUs, 3 to 5 LEA, 6 and 7 loads that hit. `early`: loads in $, before RESP
    input  res_t [7:0]  res,
    input  res_t [1:0]  early,
    input  logic [1:0]  miss,                   // the load that was early one clock ago
    // Result buses that are taken 1 to 5 clocks from now, of this pipe and of pipe 1
    input  logic [5:1]  taken, taken1,
    input  logic        busy,                   // the IEU works on something longer
    input  logic        div_busy,
    // Leaves at the end of the clock. `*_void`: what left one clock ago has to start again
    output logic        x_v, a_v, s_v,
    output xop_t        x,
    output aop_t        a,
    output lss_t        s,
    output logic        x_void, a_void, s_void
);
    typedef logic [N-1:0] set_t;
    ent_t [N-1:0] q;
    set_t         v;
    set_t         tx, ta, ts;                   // still to be started
    set_t         px, pa, ps;                   // started one clock ago
    set_t [N-1:0] older;                        // older[i][j]: j is older than i
    logic [1:0]   wx, wa, ws;                   // these used the early load 0 or 1

    // ---- Operands ----
    logic [N-1:0][3:0]       have;
    logic [N-1:0][3:0]       got;               // from something that stays
    logic [N-1:0][3:0][31:0] kept, value;       // value: also from an early load
    logic [N-1:0][3:0][1:0]  spec;
    logic [N-1:0][2:0]       have_f;
    flags_t [N-1:0]          value_f;
    logic [N-1:0]            own_v;             // operand 3 has come
    logic [N-1:0][31:0]      own;
    always_comb
        for (int i = 0; i < N; i++) begin
            for (int o = 0; o < 4; o++) begin
                logic pend;
                tag_t t;
                pend = o == 3 ? !own_v[i] : q[i].r[o & 3].pend;
                t    = o == 3 ? q[i].tag : q[i].r[o & 3].tag;
                kept[i][o]  = o == 3 ? own[i] : q[i].r[o & 3].val;
                got[i][o]   = !pend;
                spec[i][o]  = '0;
                for (int b = 0; b < 8; b++)
                    if (pend && res[b].v && res[b].own == (o == 3) && res[b].tag == t) begin
                        got[i][o] = 1'b1; kept[i][o] = res[b].data;
                    end
                have[i][o] = got[i][o]; value[i][o] = kept[i][o];
                for (int b = 0; b < 2; b++)
                    if (pend && early[b].v && early[b].own == (o == 3) && early[b].tag == t) begin
                        have[i][o] = 1'b1; value[i][o] = early[b].data; spec[i][o][b] = 1'b1;
                    end
            end
            value_f[i] = q[i].f.val;
            for (int g = 0; g < 3; g++) begin
                have_f[i][g] = !q[i].f.pend[g];
                for (int b = 0; b < 3; b++)
                    if (q[i].f.pend[g] && res[b].v && res[b].tag == q[i].f.tag[g]) begin
                        have_f[i][g] = 1'b1;
                        value_f[i] = value_f[i] & ~group_mask(3'(1 << g)) | res[b].f & group_mask(3'(1 << g));
                    end
            end
        end

    // ---- Choice: the oldest that is ready. ASSUMPTION A25 ----
    function automatic set_t oldest(set_t r, set_t [N-1:0] o);
        set_t p;
        for (int i = 0; i < N; i++) p[i] = r[i] && (r & o[i]) == '0;
        return p;
    endfunction
    set_t rx, ra, rs, gx, ga, gs;
    always_comb begin
        for (int i = 0; i < N; i++) begin
            logic mul, bus;
            mul = q[i].op inside {I_MUL, I_IMUL};
            // The result needs a bus
            if (q[i].op inside {I_DIV, I_IDIV}) bus = !div_busy;     // it reserves its buses itself
            else if (mul) bus = q[i].sz == 2'd2 ? !(taken[4] && q[i].dv) && !taken1[4] : !(taken[3] && q[i].dv) && !taken1[3];
            else if (q[i].ssz && q[i].op inside {I_RCL, I_RCR}) bus = !taken[5];
            else bus = !taken[1];
            rx[i] = v[i] && tx[i] && (have[i] | ~q[i].nx) == '1 && (have_f[i] | ~q[i].nf) == '1 && bus && !busy;
            ra[i] = v[i] && ta[i] && (have[i] | ~q[i].na) == '1;
            rs[i] = v[i] && ts[i] && (have[i][0] || q[i].bi);
        end
        gx = oldest(rx, older);
        ga = oldest(ra, older);
        x = '0; a = '0; s = '0; wx = '0; wa = '0; ws = '0;
        for (int i = 0; i < N; i++) begin
            ent_t e;
            e = q[i];
            if (gx[i]) begin
                x.tag = e.tag; x.op = e.op; x.sz = e.sz; x.ssz = e.ssz; x.ah = e.ah && !e.ma; x.bh = e.bh && !e.mb && !e.bi; x.dh = e.dh;
                x.st = e.st && !e.push; x.cc = e.cc; x.fw = e.fw; x.f = value_f[i]; x.dv = e.dv; x.d = e.d;
                x.a    = e.ma ? value[i][3] : e.push ? value[i][2] : value[i][0];
                x.b    = e.push ? e.disp : e.bi ? e.imm : e.mb ? value[i][3] : e.agu ? value[i][0] : value[i][1];
                x.old  = e.push ? value[i][2] : value[i][0];
                x.old2 = value[i][2];
                x.dv2 = e.dv2; x.hi2 = e.hi2; x.d2 = e.d2; x.fw2 = e.fw2; x.imm = e.imm;
                for (int o = 0; o < 4; o++) if (e.nx[o]) wx = wx | spec[i][o];
            end
            if (ga[i]) begin
                a.tag = e.tag; a.lea = e.op == I_LEA; a.pref = e.op == I_PREF; a.rd = e.ld; a.io = e.io; a.wr = e.st || e.push || e.wchk; a.d = e.d; a.seg = e.seg; a.scale = e.scale; a.a32 = e.a32; a.msz = e.msz;
                a.base = e.basev ? value[i][2] : 32'd0;
                a.idx  = e.idxv ? value[i][1] : 32'd0;
                a.disp = e.disp;
                for (int o = 0; o < 4; o++) if (e.na[o]) wa = wa | spec[i][o];
            end
        end
        x_v = gx != '0 && !killed(x.tag, kill); a_v = ga != '0 && !killed(a.tag, kill);
        // ASSUMPTION A22: a result that is stored takes the same path
        gs = gx != '0 && x.st ? '0 : oldest(rs, older);
        for (int i = 0; i < N; i++) if (gs[i]) begin
            s.tag  = q[i].tag;
            s.data = q[i].bi ? q[i].imm : q[i].bh ? 32'(value[i][0][15:8]) : value[i][0];
            if (!q[i].bi) ws = spec[i][0];
        end
        s_v = gs != '0 && !killed(s.tag, kill);
    end

    // ---- State ----
    logic [1:0] ux, ua, us;
    assign x_void = (ux & miss) != '0;
    assign a_void = (ua & miss) != '0;
    assign s_void = (us & miss) != '0;
    assign room   = v != '1;

    always_ff @(posedge clk) begin
        set_t nx, na, ns, slot;
        nx = (tx & ~gx) | (x_void ? px : '0);
        na = (ta & ~ga) | (a_void ? pa : '0);
        ns = (ts & ~gs) | (s_void ? ps : '0);
        px <= gx; pa <= ga; ps <= gs;
        ux <= wx; ua <= wa; us <= ws;
        slot = ~v & (v + 1'b1);                 // the first free one
        for (int i = 0; i < N; i++) begin
            for (int o = 0; o < 3; o++) begin q[i].r[o].pend <= !got[i][o]; q[i].r[o].val <= kept[i][o]; end
            q[i].f.pend <= ~have_f[i]; q[i].f.val <= value_f[i];
            own_v[i] <= got[i][3]; own[i] <= kept[i][3];
            tx[i] <= nx[i]; ta[i] <= na[i]; ts[i] <= ns[i];
            // An entry stays one clock longer than its last operation, which may have to start again
            v[i]  <= v[i] && !killed(q[i].tag, kill) && (nx[i] || na[i] || ns[i] || gx[i] || ga[i] || gs[i]);
            if (in_v && slot[i]) begin
                q[i] <= in; v[i] <= 1'b1; own_v[i] <= 1'b0;
                tx[i] <= in.x; ta[i] <= in.a; ts[i] <= in.s;
                older[i] <= v;
            end else if (in_v) older[i] <= older[i] & ~slot;
        end
        if (!rst_n) begin v <= '0; {ux, ua, us} <= '0; end
    end

`ifdef FORMAL
    // Part 0 proves the invariant. The others assume it and prove the rules
`ifndef F_PART
 `define F_PART 0
`endif
`define F_INV(x) if (`F_PART == 0) assert (x); else assume (x);
    // One arbitrary entry: each operation starts once with the right operands; the oldest ready one is chosen
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    logic [2:0]       f_s;
    ent_t             g_e;
    logic             g_v;
    logic [2:0]       g_todo, g_try;            // arithmetic, address, store data: not started; started one clock ago
    logic [2:0][1:0]  g_from;                   // which early loads they took
    logic [3:0]       g_have;
    logic [3:0][31:0] g_val;
    logic [2:0]       g_havef;
    logic [3:0]       c_have, c_can;            // now: to keep; also from early loads
    logic [3:0][31:0] c_val, c_use;
    logic [3:0][1:0]  c_from;
    logic [2:0]       c_go, c_void;
    function automatic logic from_(res_t r, int o, ent_t e);
        return r.v && (o == 3 ? r.own && r.tag == e.tag : !r.own && r.tag == e.r[o & 3].tag);
    endfunction
    always_comb begin
        assume (!in_v || (room && (in.x || in.a || in.s)));
        // A value has one source (tb_core.sv checks what is assumed here)
        for (int i = 0; i < 8; i++) for (int j = 0; j < i; j++) assume (!(res[i].v && res[j].v && res[i].tag == res[j].tag && res[i].own == res[j].own));
        assume (!(early[0].v && early[1].v && early[0].tag == early[1].tag && early[0].own == early[1].own));
        for (int i = 0; i < 8; i++) for (int j = 0; j < 2; j++)
            assume (!(res[i].v && early[j].v && res[i].tag == early[j].tag && res[i].own == early[j].own));
        for (int o = 0; o < 4; o++) begin
            c_have[o] = g_have[o]; c_val[o] = g_val[o];
            for (int b = 0; b < 8; b++) if (!g_have[o] && from_(res[b], o, g_e)) begin c_have[o] = 1'b1; c_val[o] = res[b].data; end
            c_can[o] = c_have[o]; c_use[o] = c_val[o]; c_from[o] = '0;
            for (int b = 0; b < 2; b++) if (!g_have[o] && from_(early[b], o, g_e)) begin
                c_can[o] = 1'b1; c_use[o] = early[b].data; c_from[o][b] = 1'b1;
            end
        end
        c_go = {gs[f_s], ga[f_s], gx[f_s]};
        for (int n = 0; n < 3; n++) c_void[n] = g_try[n] && (g_from[n] & miss) != '0;
    end
    always_ff @(posedge clk) begin
        g_have <= c_have; g_val <= c_val;
        for (int g = 0; g < 3; g++)
            for (int b = 0; b < 3; b++) if (res[b].v && res[b].tag == g_e.f.tag[g]) g_havef[g] <= 1'b1;
        g_try  <= c_go;
        g_todo <= (g_todo & ~c_go) | c_void;
        g_from[0] <= ({2{g_e.nx[0]}} & c_from[0]) | ({2{g_e.nx[1]}} & c_from[1]) | ({2{g_e.nx[2]}} & c_from[2]) | ({2{g_e.nx[3]}} & c_from[3]);
        g_from[1] <= ({2{g_e.na[0]}} & c_from[0]) | ({2{g_e.na[1]}} & c_from[1]) | ({2{g_e.na[2]}} & c_from[2]) | ({2{g_e.na[3]}} & c_from[3]);
        g_from[2] <= {2{!g_e.bi}} & c_from[0];
        if ((g_todo | c_void) == '0 || killed(g_e.tag, kill)) g_v <= 1'b0;
        if (in_v && !v[f_s] && (v | ~((set_t'(1) << f_s) - 1'b1)) == '1) begin
            g_v <= 1'b1; g_e <= in; g_todo <= {in.s, in.a, in.x}; g_try <= '0;
            g_have <= {1'b0, !in.r[2].pend, !in.r[1].pend, !in.r[0].pend}; g_havef <= ~in.f.pend;
            for (int o = 0; o < 3; o++) g_val[o] <= in.r[o].val;
        end
        if (!rst_n) begin g_v <= 1'b0; f_s <= miss == 2'd3 ? 3'd0 : {1'b0, miss} + {1'b0, busy, 1'b0} > 3'd5 ? 3'd0 : {1'b0, miss} + {1'b0, busy, 1'b0}; end
    end
    always_comb if (past) begin
        `F_INV(f_s < 3'(N) && v[f_s] == g_v)
        // The matrix is an order, so exactly one is the oldest
        for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) if (i != j && v[i] && v[j]) begin
            `F_INV(older[i][j] != older[j][i])
            for (int k = 0; k < N; k++) if (v[k] && older[i][j] && older[j][k]) `F_INV(older[i][k] && k != i)
        end
        for (int i = 0; i < N; i++) if (v[i]) `F_INV(!older[i][i])
        if (g_v) begin
            `F_INV({ts[f_s], ta[f_s], tx[f_s]} == g_todo && {ps[f_s], pa[f_s], px[f_s]} == g_try)
            if (g_try[0]) `F_INV(ux == g_from[0])
            if (g_try[1]) `F_INV(ua == g_from[1])
            if (g_try[2]) `F_INV(us == g_from[2])
            `F_INV(q[f_s].tag == g_e.tag && {q[f_s].nx, q[f_s].na, q[f_s].nf, q[f_s].bi} == {g_e.nx, g_e.na, g_e.nf, g_e.bi})
            for (int o = 0; o < 3; o++) begin
                `F_INV(q[f_s].r[o].pend == !g_have[o] && q[f_s].r[o].tag == g_e.r[o].tag)
                if (g_have[o]) `F_INV(q[f_s].r[o].val == g_val[o])
            end
            for (int g = 0; g < 3; g++) `F_INV(q[f_s].f.pend[g] == !g_havef[g] && q[f_s].f.tag[g] == g_e.f.tag[g])
            `F_INV(own_v[f_s] == g_have[3] && (!g_have[3] || own[f_s] == g_val[3]))
        end
        // The rules
        if (`F_PART == 1) begin
            assert ((gx & (gx - 1'b1)) == '0 && (ga & (ga - 1'b1)) == '0 && (gs & (gs - 1'b1)) == '0);
            assert ((gx != '0) == (rx != '0) && (ga != '0) == (ra != '0));
            if (gx[f_s]) assert ((older[f_s] & rx) == '0);
        end
        if (`F_PART == 2) for (int n = 0; n < 3; n++) if (c_go[n]) assert (g_v && g_todo[n]);
        for (int o = 0; o < 4; o++) if (`F_PART == 3 + o && ((gx[f_s] && g_e.nx[o]) || (ga[f_s] && g_e.na[o]) || (gs[f_s] && o == 0 && !g_e.bi)))
            assert (c_can[o] && value[f_s][o] == c_use[o]);
        if (`F_PART == 2 && gx[f_s]) assert (x_v == !killed(g_e.tag, kill) && x.tag == g_e.tag);
        if (`F_PART == 2 && ga[f_s]) assert (a_v == !killed(g_e.tag, kill) && a.tag == g_e.tag);
        if (`F_PART == 2 && gs[f_s]) assert (s_v == !killed(g_e.tag, kill) && s.tag == g_e.tag);
    end
    (* keep *) logic cov;                       // starts again after a miss while an older entry still waits
    assign cov = past && g_v && x_void && g_try[0] && (older[f_s] & v) != '0 && v[N-1] && g_e.nx[3];
`endif
endmodule
