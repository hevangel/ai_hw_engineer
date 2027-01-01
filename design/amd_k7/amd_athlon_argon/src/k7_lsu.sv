// Load/store unit: LS1, LS2, D-TLB and D-cache around two ports with the stages S, A, $ and RESP (specification 9.1).
module k7_lsu
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    input  logic               tlb_flush, tlb_flush_all, tlb_inv,
    input  logic [31:12]       tlb_lin,
    // Integer core
    output logic [3:0]         ls_free,
    input  lsd_t [2:0]         lsd,
    input  lsa_t [2:0]         lsa,
    input  lss_t [2:0]         lss,
    input  lsf_t               lsf,
    output res_t [1:0]         ldr,             // in $
    output logic [1:0][63:0]   ldq,             // the same with 64 bits
    output logic [1:0]         ld_miss,         // in RESP
    output exc_t [1:0]         ld_exc,
    output logic [1:0]         st_v, st_sync,
    output tag_t [1:0]         st_tag,
    output exc_t [1:0]         st_exc,
    input  kill_t              kill,
    input  logic [2:0]         safe,
    input  logic               old_v,
    input  tag_t               old,
    output pf_t                pf,              // of the oldest page fault
    output logic               empty,
    // Page walker: translations, and its accesses
    output logic               tw_v,
    output logic [31:12]       tw_lin,
    output logic               tw_wr, tw_sup, tw_dirty,
    input  logic               tw_done, tw_fault,
    input  logic [3:0]         tw_code,
    input  trans_t             tw_t,
    input  logic               m_v,
    input  logic [35:3]        m_a,
    input  logic [63:0]        m_or,
    output logic               m_go, m_rv, m_rok, m_rgot,
    output logic [63:0]        m_rd,
    output logic [2:0]         m_rid,
    // Miss unit
    output logic [1:0]         rq_v, rq_mod, rq_up,
    output logic [1:0]         rq_sh, rq_io,    // WT and WP; from a device
    output logic [1:0]         rq_move,         // it may take the line from another place in the cache
    output logic               rq_alone,        // and only it gets new lines
    output pline_t [1:0]       rq_line,
    output logic [1:0][14:12]  rq_col,
    input  logic [1:0]         rq_got,
    input  logic [1:0][2:0]    rq_id,
    input  logic [5:0]         mab_ready,
    input  logic               mab_free, gave_up,
    input  logic               ln_v,
    input  dline_t             ln,
    output logic               ln_go, ln_r, ln_hit, ln_m,
    output moesi_t             ln_st,
    input  logic               sn_v,            // this line has left the caches
    input  pline_t             sn_line,
    output logic               re_v,            // this load is to be done again
    output tag_t               re_tag,
    output pline_t             ln_a,
    output logic [511:0]       ln_d,
    input  pline_t             look,
    output logic               found,
    output logic [8:0]         found_set,
    // Uncached accesses: what to do; done, for entry `uh_i`; it has entered a write buffer
    output logic               un_v, un_strict,
    output logic [4:0]         un_i,
    output try_t               un,
    output logic               un_keep, un_took,
    input  logic               uh_v, uh_st,
    input  logic [4:0]         uh_i,
    input  logic [63:0]        uh_d,
    // Write buffers
    output logic               wb_v, wb_io,
    output comb_t              wb_kind,
    output logic [35:3]        wb_a,
    output logic [7:0]         wb_be,
    output logic [63:0]        wb_d,
    input  logic               wb_ok, wb_fits, wb_strict, wb_room,
    output logic               wt_v,            // a WT store leaves
    output pline_t             wt_line,
    input  logic               wt_ok,
    // Fetch: its lines in flight; stores to a line, accesses to a line
    output logic [1:0][1:0][35:6] cl_line,
    output logic [1:0][1:0]    cl_v,
    input  logic [1:0][1:0]    cl_hit,
    input  pline_t             cs_line, cb_line,
    output logic               cs_busy, cb_busy,
    input  logic               cs_wait,
    // Locked instructions (specification 9.11): the lines stay as they are; nothing is moving; the write buffers are empty, or should be
    output logic               keep, lk_wait,
    input  logic               steady, wb_none,
    output pm_ls_t             pm               // for the counters
);
    // An access, or one half of it, on its way through a port
    typedef struct packed {
        logic        v;
        acc_t        k;
        logic [4:0]  i;                         // place in LS2
        try_t        t;
        logic        split, part;               // two parts; this is the second one
        logic        after;                     // a store that writes only if port 0 does
    } op_t;
    function automatic logic [31:0] where(op_t o);
        return o.part ? {o.t.lin[31:3] + 29'd1, 3'd0} : o.t.lin;
    endfunction
    function automatic logic banks(op_t o);     // needs data, not only tags
        return o.v && o.k != K_PROBE;
    endfunction
    function automatic logic writes(op_t o);
        return o.v && (o.k == K_WRITE || (o.k == K_WALK && o.t.sd != '0));
    endfunction
    // Not in one clock (ASSUMPTION A30)
    function automatic logic clash(op_t x, op_t y);
        logic [31:0] a, b;
        a = where(x); b = where(y);
        if (!banks(x) || !banks(y)) return 1'b0;
        if (writes(x) && writes(y) && (a[5:3] == b[5:3] || x.t.msz > 3'd2 || y.t.msz > 3'd2 || x.split || y.split)) return 1'b1;
        return a[5:3] == b[5:3] && a[14:6] != b[14:6];
    endfunction
    // A store that also goes to the write buffers, or only there: through port 0, and no other store with it
    function automatic logic beyond(op_t o);
        return o.v && o.k == K_WRITE && (o.t.mem[0].t != T_WB || (o.split && o.t.mem[1].t != T_WB));
    endfunction
    function automatic op_t make(acc_t k, logic [4:0] i, try_t t);
        op_t o;
        o = '{v: 1'b1, k: k, i: i, t: t, split: bytes_of(t.lin[2:0], t.msz) >> 8 != '0, part: 1'b0, after: 1'b0};
        if (k == K_WRITE && t.half) o.part = 1'b1;
        return o;
    endfunction
    // Ports have a place of their own in the address space (specification 5.5, 8.8), and no translation
    // With bit 31: special cycles and the acknowledge of an interrupt (specification 8.14)
    function automatic page_t port_page(logic s, logic [16:0] p);
        return s ? 24'h1f8000 : 24'h1fc000 + 24'(p[16:12]);
    endfunction
    function automatic try_t fresh(lsq_t a);
        return '{tag: a.tag, own: a.own, d: a.d, msz: a.msz, lin: a.lin, load: a.ld, st: a.st, pref: a.pref, pw: a.pw, wr: a.wr, sup: a.sup, senior: 1'b0,
                 io: a.io, pv: a.io, page: {port_page(a.lin[31], 17'(a.lin[15:0]) + 17'd8), port_page(a.lin[31], 17'(a.lin[15:0]))},
                 mem: {2{mem_t'{t: T_UC, rd: 1'b0, wr: 1'b0}}}, nt: a.nt, bad: 1'b0, half: 1'b0, lock: a.lock, turn: 1'b0, sd: a.sd};
    endfunction

    // ---- S: who gets the ports ----
    logic [1:0]      q_v, q_go, room, try_v, try_go, wr_v, wr_go, in_v;
    lsq_t [1:0]      q, in;
    logic [1:0][4:0] next, try_i, wr_i;
    try_t [1:0]      tries, wrs;
    logic            urgent, w_fail;
    op_t [1:0]       x, a, c;
    logic            ln_a_v, ln_c_v;
    logic            first_v, first_hold;       // the oldest access
    logic [4:0]      first_i;
    pline_t [1:0]    first_line;
    // Second tries are chosen one clock before: a queue, or the older one could wait forever
    op_t [1:0]       p, p_n;
    logic [1:0]      p_go;
    always_comb begin
        op_t [6:0]  w;
        logic [6:0] go;
        logic [1:0] used;
        x = '0; used = '0; go = '0;
        // The second part of an access keeps its port
        for (int n = 0; n < 2; n++) if (a[n].v && a[n].split && !a[n].part) begin
            x[n] = a[n]; x[n].part = 1'b1; x[n].after = 1'b0;
            used[n] = 1'b1;
        end
        ln_go = ln_v && used == '0;
        if (ln_go) used = 2'b11;
        // Walker, stores if they are urgent, second tries, LS1, stores
        w = '0;
        w[0] = make(K_WALK, 5'd0, '{lin: {m_a[31:3], 3'd0}, pv: 1'b1, page: {2{m_a[35:12]}}, mem: {2{mem_t'{t: T_WB, rd: 1'b1, wr: 1'b1}}}, sd: m_or, senior: 1'b1, default: '0});
        w[0].v = m_v;
        for (int n = 0; n < 2; n++) begin
            w[1 + n] = p[n];
            w[3 + n] = make(K_WRITE, wr_i[n], wrs[n]); w[3 + n].v = wr_v[n];
            w[5 + n] = make(q[n].ld ? K_LOAD : K_PROBE, next[n], fresh(q[n])); w[5 + n].v = q_v[n] && room > 2'(n);
        end
        for (int s = 0; s < 9; s++) begin
            int   n;
            logic ok;
            n  = s == 0 ? 0 : s < 3 ? s + 2 : s < 5 ? s - 2 : s < 7 ? s : s - 4;     // stores early or at the end
            ok = w[n].v && !go[n];
            if (s == 1 || s == 2) ok = ok && urgent;
            if (n == 4) ok = ok && go[3];
            if (n == 6) ok = ok && go[5];
            if (ln_v && w[n].split) ;                                   // the line needs both ports at last
            else if (!used[0]) begin
                // Port 0 writes before port 1
                if (ok && !clash(w[n], x[1]) && !(writes(w[n]) && writes(x[1]))) begin x[0] = w[n]; used[0] = 1'b1; go[n] = 1'b1; end
            end else if (!used[1]) begin
                if (ok && !clash(w[n], x[0]) && !beyond(w[n]) && !(beyond(x[0]) && w[n].k == K_WRITE)) begin
                    x[1] = w[n]; used[1] = 1'b1; go[n] = 1'b1;
                    x[1].after = w[n].k == K_WRITE && x[0].v && x[0].k == K_WRITE;
                end
            end
            // The walker and the oldest access do not lose twice: nothing else begins, so the next clock is theirs (A38)
            if (ok && !go[n] && (n == 0 || (n < 5 && first_v && first_i == w[n].i))) used = 2'b11;
        end
        m_go = go[0]; p_go = go[2:1]; wr_go = go[4:3]; q_go = go[6:5];
        in_v = q_go; in = q;
        for (int n = 0; n < 2; n++) if (gone(x[n])) x[n].v = 1'b0;
    end
    function automatic logic gone(op_t o);      // removed, or a store behind one that could not write
        return (o.k inside {K_LOAD, K_PROBE} && !o.t.senior && killed(o.t.tag, kill)) || (o.k == K_WRITE && w_fail);
    endfunction
    always_comb begin
        logic [1:0] k;
        p_n = '0; k = '0;
        for (int n = 0; n < 2; n++) if (p[n].v && !p_go[n]) begin
            p_n[k[0]] = p[n]; p_n[k[0]].v = !gone(p[n]); k = k + 2'd1;
        end
        for (int n = 0; n < 2; n++) begin
            try_go[n] = try_v[n] && !k[1];
            if (try_go[n]) begin p_n[k[0]] = make(tries[n].load ? K_LOAD : K_PROBE, try_i[n], tries[n]); k = k + 2'd1; end
        end
    end
    always_ff @(posedge clk) begin
        p <= p_n;
        if (!rst_n) p <= '0;
    end

    // ---- A: translation ----
    logic [1:0]        t_v, t_wr, t_sup, t_ok, t_clean, a_ok, a_clean;
    logic [1:0][31:12] t_lin;
    page_t [1:0]       t_page, a_page;
    mem_t [1:0]        t_mem, a_mem, c_mem;
    logic [1:0]        tr_v, tr_ok, c_ok, c_clean;
    page_t [1:0]       c_page;
    logic [1:0][4:0]   a_i, c_i;
    always_comb
        for (int n = 0; n < 2; n++) begin
            t_lin[n] = 20'(where(a[n]) >> 12);
            t_v[n]   = a[n].v && a[n].k inside {K_LOAD, K_PROBE} && !a[n].t.io;
            t_wr[n]  = a[n].t.wr;
            t_sup[n] = a[n].t.sup;
            a_page[n]  = a[n].t.pv ? a[n].t.page[a[n].part] : t_page[n];
            a_mem[n]   = a[n].t.pv ? a[n].t.mem[a[n].part] : t_mem[n];
            // ASSUMPTION A45: MOVNTQ
            if (!a[n].t.pv && a[n].t.nt && t_mem[n].t inside {T_WB, T_WT}) a_mem[n].t = T_WC;
            a_ok[n]    = a[n].t.pv || t_ok[n];
            a_clean[n] = (t_clean[n] || !t_ok[n]) && !a[n].t.io;   // saved pages do not tell if the dirty bit is set
            tr_v[n]  = a[n].v && a[n].k inside {K_LOAD, K_PROBE} && a_ok[n];
            tr_ok[n] = !a[n].split || (a[n].part && c_ok[n]);
            a_i[n]   = a[n].i;
            c_i[n]   = c[n].i;
        end

    // ---- $ ----
    dport_t [1:0]      dp;
    logic [1:0]        hit, wrote, stored, cv, last, s_take, s_wait, s_data, w_here, u_take, past;
    moesi_t [1:0]      st;
    logic [1:0][63:0]  q64, low, s_d;
    logic [1:0][4:0]   s_on;
    typedef struct packed {
        logic       v, last;
        op_t        o;
        logic       ok, clean, hit, able;       // able: it may be written
        logic       take, wait_, data, sync;
        logic       calm;                       // no line was moving
        logic       mine, past, order;          // `uh_d` is for it; uncached; a WB store waits for the others, or the line may be there
        logic [4:0] on;
        page_t      page;
        mem_t       mem;
        logic       done;                       // written, or read for the walker
    } res3_t;
    res3_t [1:0] d;
    dline_t      dl;
    logic [1:0][7:0]  c_be;
    logic [1:0][63:0] c_d;
    always_comb
        for (int n = 0; n < 2; n++) begin
            logic [15:0]  be;
            logic [127:0] sd;
            be = bytes_of(c[n].t.lin[2:0], c[n].t.msz);
            sd = 128'(c[n].t.sd) << {c[n].t.lin[2:0], 3'd0};
            c_be[n] = c[n].part ? be[15:8] : be[7:0];
            c_d[n]  = c[n].k == K_WALK ? c[n].t.sd : c[n].part ? sd[127:64] : sd[63:0];
        end
    always_comb begin
        dl = ln; dl.v = ln_c_v;
        for (int n = 0; n < 2; n++) begin
            logic [31:0]  at;
            at      = where(c[n]);
            cv[n]   = c[n].v && !(c[n].k inside {K_LOAD, K_PROBE} && !c[n].t.senior && killed(c[n].t.tag, kill));
            last[n] = !c[n].split || c[n].part;
            past[n]   = !cached(c_mem[n]);
            u_take[n] = c[n].k == K_LOAD && uh_v && !uh_st && uh_i == c[n].i;
            dp[n] = '{v: cv[n] && c_ok[n] && !c[n].t.bad && !past[n] && !(writes(c[n]) && c_mem[n].t == T_WP), rd: c[n].k inside {K_LOAD, K_WALK}, wr: writes(c[n]), or_: c[n].k == K_WALK,
                      thru: c_mem[n].t == T_WT, after: c[n].after, set: at[14:6], page: c_page[n], bank: at[5:3], be: c_be[n], d: c_d[n]};
            w_here[n] = c[n].v && c[n].k == K_WRITE;
            cl_v[n]   = {2{c[n].v && c[n].k != K_WRITE && c[n].k != K_WALK && c[n].t.st && last[n]}} & {c[n].split, 1'b1};
        end
    end
    // Stores that are not write-back enter a write buffer, if they may
    assign wb_a    = {c_page[0], 9'(where(c[0]) >> 3)};
    assign wt_line = wb_a[35:6];
    logic nc, have, may, other;                 // other: the line lies in another place of the cache
    always_comb begin
        other = found && !hit[0];
        nc   = c[0].v && c[0].k == K_WRITE && c_mem[0].t != T_WB;
        have = uh_v && uh_st && uh_i == c[0].i;
        wb_kind = c_mem[0].t == T_WC ? B_WC : c_mem[0].t == T_WT ? B_WT : B_ONE;
        wb_io   = !c_mem[0].wr;
        wb_be   = c_be[0]; wb_d = c_d[0];
        unique case (c_mem[0].t)
            T_WC:    may = have || wb_fits;
            T_CD:    may = have;
            T_WT:    may = wt_ok && (have || !other);
            default: may = 1'b1;
        endcase
        wb_v = nc && may && wb_ok;
        un_took = wb_v && have;
        wt_v    = wb_v && c_mem[0].t == T_WT;
        // OPT table 12: a WT store does not need the line
        stored = {wrote[1], c[0].k == K_WRITE && c_mem[0].t != T_WB ? wb_v : wrote[0]};
    end
    assign w_fail = (w_here & ~stored) != '0;
    always_comb
        for (int n = 0; n < 2; n++) begin
            logic [63:0] v;
            // Loaded data
            v = 64'((c[n].split ? {q64[n], low[n]} : {64'd0, q64[n]}) >> {c[n].t.lin[2:0], 3'd0});
            if (s_take[n]) v = s_d[n];
            if (u_take[n]) v = uh_d;
            unique case (c[n].t.msz)
                3'd0:    v = {56'd0, v[7:0]};
                3'd1:    v = {48'd0, v[15:0]};
                3'd2:    v = {32'd0, v[31:0]};
                default: ;
            endcase
            ldq[n] = v;
            ldr[n] = '{v: cv[n] && c[n].k == K_LOAD && last[n], own: c[n].t.own, tag: c[n].t.tag, dv: !c[n].t.own, d: c[n].t.d,
                       data: v[31:0], default: '0};
        end
    logic [1:0] w_v, w_part;
    assign w_v    = w_here & stored;
    assign w_part = ~last;

    always_ff @(posedge clk) begin
        for (int n = 0; n < 2; n++) begin
            a[n] <= x[n];
            c[n] <= a[n]; c[n].v <= a[n].v && !gone(a[n]);
            c_ok[n] <= a_ok[n]; c_clean[n] <= a_clean[n]; c_page[n] <= a_page[n]; c_mem[n] <= a_mem[n];
            low[n] <= q64[n];
            d[n] <= '{v: cv[n], last: last[n], o: c[n], ok: c_ok[n], clean: c_clean[n], hit: hit[n], able: hit[n] && st[n] inside {L_M, L_E},
                      take: s_take[n], wait_: s_wait[n], data: s_data[n], sync: cl_hit[n][0] || (c[n].split && cl_hit[n][1]), on: s_on[n],
                      calm: steady, mine: u_take[n], past: past[n], order: c_mem[n].t == T_WB ? wb_strict : c_mem[n].t == T_WT ? have || !wt_ok || !other : have || wb_fits || !(c_mem[n].t inside {T_WC, T_CD}),
                      page: c_page[n], mem: c_mem[n], done: c[n].k == K_WALK && !writes(c[n]) ? hit[n] : stored[n]};
            d[n].o.t.sd <= q64[n];              // the walker takes it from here
        end
        ln_a_v <= ln_go; ln_c_v <= ln_a_v;
        if (!rst_n) begin
            for (int n = 0; n < 2; n++) begin a[n].v <= 1'b0; c[n].v <= 1'b0; d[n].v <= 1'b0; end
            ln_a_v <= 1'b0; ln_c_v <= 1'b0;
        end
    end
    assign ln_r = ln_c_v;

    // ---- RESP ----
    // What the first part found out
    typedef struct packed {logic ok, clean, past, miss, got, wait_, data, wb, calm; logic [2:0] id; logic [4:0] on;} half_t;
    half_t [1:0]   h, h_q;
    logic [1:0]    r_v;
    result_t [1:0] r;
    logic [1:0]    alive, miss, wb;
    logic [1:0] writes_q;
    always_comb
        for (int n = 0; n < 2; n++) begin
            alive[n] = d[n].v && !(d[n].o.k inside {K_LOAD, K_PROBE} && !d[n].o.t.senior && killed(d[n].o.t.tag, kill));
            wb[n] = d[n].mem.t == T_WB;
            unique case (d[n].o.k)
                K_LOAD:  if (d[n].o.t.lock && wb[n]) miss[n] = !d[n].able;
                         else miss[n] = !d[n].hit && !(d[n].last && d[n].take) && !d[n].mine && !d[n].past;
                K_PROBE: miss[n] = !d[n].past && (d[n].o.t.st ? wb[n] && !d[n].able : d[n].o.t.pw && wb[n] ? !d[n].able : !d[n].hit);
                K_WRITE: miss[n] = wb[n] && !d[n].able;
                default: miss[n] = !d[n].done;
            endcase
            rq_v[n]    = alive[n] && d[n].ok && !d[n].o.t.bad && miss[n];
            rq_mod[n]  = wb[n] && (d[n].o.k == K_WRITE || d[n].o.t.st || d[n].o.t.pw || d[n].o.t.lock || (d[n].o.k == K_WALK && writes_q[n]));
            rq_sh[n]   = !wb[n];
            rq_io[n]   = !d[n].mem.rd;
            rq_up[n]   = d[n].hit;
            rq_line[n] = {d[n].page, 6'(where(d[n].o) >> 6)};
            rq_move[n] = d[n].o.k == K_WALK ? !(first_hold && (rq_line[n] == first_line[0] || rq_line[n] == first_line[1]))
                                            : first_v && first_i == d[n].o.i;
            rq_col[n]  = 3'(where(d[n].o) >> 12);
        end
    // The oldest access has asked for lines so often that the others must be taking them away: then only it gets new ones
    logic [3:0] asks;
    logic [4:0] asks_i;
    logic       ask1;
    assign rq_alone = asks[3] && first_v && first_i == asks_i;
    always_comb begin
        ask1 = 1'b0;
        for (int n = 0; n < 2; n++) if (rq_v[n] && rq_got[n] && d[n].o.k != K_WALK && d[n].o.i == first_i) ask1 = 1'b1;
    end
    always_ff @(posedge clk) begin
        asks_i <= first_i;
        if (!rst_n || !first_v || first_i != asks_i) asks <= '0;
        else if (ask1 && !asks[3]) asks <= asks + 4'd1;
    end
    always_comb
        for (int n = 0; n < 2; n++) begin
            half_t f;                           // both parts together
            h[n] = '{ok: d[n].ok, clean: d[n].clean, past: d[n].past, miss: miss[n], got: rq_got[n], wait_: d[n].wait_, data: d[n].data, wb: wb[n], calm: d[n].calm, id: rq_id[n], on: d[n].on};
            f = h[n];
            if (d[n].o.split && d[n].o.k != K_WRITE) begin
                f.ok = f.ok && h_q[n].ok; f.clean = f.clean || h_q[n].clean; f.past = f.past || h_q[n].past; f.miss = f.miss || h_q[n].miss;
                f.wb = f.wb && h_q[n].wb; f.calm = f.calm && h_q[n].calm;
                if (h_q[n].miss) begin f.got = h_q[n].got; f.id = h_q[n].id; end
                // The store may have written between the parts
                if (h_q[n].wait_ || h_q[n].data) begin f.wait_ = h_q[n].wait_; f.data = h_q[n].data; f.on = h_q[n].on; end
            end
            // The result
            r[n] = '{i: d[n].o.i, w: W_NONE, on: f.on, part: d[n].o.split && h_q[n].ok && !(h[n].ok && h_q[n].clean), default: '0};
            r_v[n] = alive[n] && d[n].last && d[n].o.k inside {K_LOAD, K_PROBE};
            lk_got[n] = 1'b0; lk_soon[n] = 1'b0;
            lk_try[n] = r_v[n] && d[n].o.k == K_LOAD && d[n].o.t.lock && d[n].o.t.turn;
            ld_miss[n] = 1'b0; ld_exc[n] = X_NONE;
            if (d[n].o.k == K_LOAD) begin
                if (d[n].o.t.bad) begin r[n].loaded = 1'b1; ld_exc[n] = r_v[n] ? X_DPAGE : X_NONE; end
                else begin
                    if (!f.ok) r[n].w = W_TLB;
                    else if (f.wait_) r[n].w = W_WRITE;
                    else if (f.data) r[n].w = W_DATA;
                    // The dirty bit first: the bytes are read only once
                    else if (f.past && !d[n].mine) r[n].w = d[n].o.t.st && f.clean ? W_TLB : W_UNC;
                    else if (f.miss) begin r[n].w = f.got ? W_MAB : W_ANY; r[n].on = 5'(f.id); end
                    else if (d[n].o.t.lock && f.clean) r[n].w = W_TLB;
                    else if (d[n].o.t.lock && !d[n].o.t.turn) ;             // not yet
                    else if (d[n].o.t.lock && f.wb && !f.calm) lk_soon[n] = r_v[n];
                    else begin r[n].loaded = 1'b1; lk_got[n] = lk_try[n] && f.wb; end
                    ld_miss[n] = r_v[n] && !r[n].loaded;
                end
            end else begin
                if (!f.ok) r[n].w = W_TLB;
                else if (d[n].o.t.pref && (f.wait_ || f.data)) r[n].w = W_WRITE;
                else if (d[n].o.t.pref && f.miss && !f.got) r[n].w = W_ANY;
                else r[n].probed = d[n].o.t.pref;
            end
            // A store may write as soon as the dirty bit is set
            if (d[n].o.t.st && r[n].w == W_NONE && !d[n].o.t.bad) begin
                r[n].sync = d[n].sync;
                if (f.clean) r[n].w = W_TLB;
                else r[n].probed = 1'b1;
            end
            if (d[n].o.k == K_WRITE) begin      // not written
                r_v[n] = d[n].v && !d[n].done;
                r[n] = '{i: d[n].o.i, w: W_NONE, on: 5'(rq_id[n]), default: '0};
                if (wb[n]) r[n].w = d[n].order ? W_BUF : d[n].able ? W_NONE : rq_got[n] ? W_MAB : W_ANY;
                else r[n].w = !d[n].order ? W_UNC : !wb_room ? W_BUF : W_NONE;
            end
        end
    // ---- The lock ----
    logic [1:0] lk_got, lk_soon, lk_try;        // a locked load: done; the lines were moving; it was here
    logic       lock_q, soon_q, lk_sleep, lk_left, lk_end;
    always_comb begin
        keep = lock_q || soon_q; lk_end = 1'b0;
        for (int n = 0; n < 2; n++) begin
            if (a[n].v && a[n].k == K_LOAD && a[n].t.lock && a[n].t.turn) keep = 1'b1;
            if (c[n].v && c[n].k == K_LOAD && c[n].t.lock && c[n].t.turn) keep = 1'b1;
            if (d[n].v && d[n].o.k == K_LOAD && d[n].o.t.lock && d[n].o.t.turn) keep = 1'b1;
            if (w_v[n] && !w_part[n] && c[n].t.lock) lk_end = 1'b1;
        end
    end
    always_ff @(posedge clk) begin
        if (lk_try != '0) begin lock_q <= lk_got != '0; soon_q <= lk_soon != '0; end
        // CMPXCHG8B has two loads: one may be done while the other waits for its line, and that one has to come
        if (lk_end || lk_sleep || (kill.v && kill.all && !lk_left)) begin lock_q <= 1'b0; soon_q <= 1'b0; end
        if (!rst_n) begin lock_q <= 1'b0; soon_q <= 1'b0; end
    end
    always_ff @(posedge clk) begin h_q <= h; for (int n = 0; n < 2; n++) writes_q[n] <= writes(c[n]); end
    always_comb begin
        logic n;
        n = d[1].v && d[1].o.k == K_WALK;
        m_rv = (d[0].v && d[0].o.k == K_WALK) || n;
        m_rok = d[n].done; m_rd = d[n].o.t.sd; m_rgot = rq_got[n]; m_rid = rq_id[n];
    end

    // ---- Translation of what missed ----
    typedef struct packed {logic v; logic [31:0] lin; logic wr, sup, dirty, pref; tag_t tag;} tm_t;
    tm_t        tq, tn;
    logic       td, tf, pf_v;
    logic [3:0] t_code;
    tag_t       pf_tag;
    always_ff @(posedge clk) begin
        if (!tq.v) begin tq <= tn; tq.v <= tn.v && !killed(tn.tag, kill); end
        else if (td || tf || (!tq.dirty && killed(tq.tag, kill))) tq.v <= 1'b0;
        if (pf_v && killed(pf_tag, kill)) pf_v <= 1'b0;
        if (tf && !tq.pref && !killed(tq.tag, kill) && (!pf_v || killed(pf_tag, kill) || age(tq.tag, kill.head) < age(pf_tag, kill.head)))
            begin pf_v <= 1'b1; pf_tag <= tq.tag; pf <= '{cr2: tq.lin, code: t_code}; end
        if (!rst_n) begin tq.v <= 1'b0; pf_v <= 1'b0; end
    end
    k7_tlb #(.P(2), .SMALL(24), .SETS(2)) u_tlb (.clk, .rst_n, .mode, .flush(tlb_flush), .flush_all(tlb_flush_all), .inv(tlb_inv),
        .inv_lin(tlb_lin), .v(t_v), .lin(t_lin), .wr(t_wr), .sup(t_sup), .ok(t_ok), .clean(t_clean), .page(t_page), .mem(t_mem),
        .mq_v(tq.v), .mq_lin(tq.lin[31:12]), .mq_wr(tq.wr), .mq_sup(tq.sup), .mq_dirty(tq.dirty), .done(td), .fault(tf), .code(t_code),
        .wk_v(tw_v), .wk_lin(tw_lin), .wk_wr(tw_wr), .wk_sup(tw_sup), .wk_dirty(tw_dirty), .wk_done(tw_done), .wk_fault(tw_fault), .wk_code(tw_code),
        .wk_t(tw_t), .found2(pm.tlb2), .began(pm.walk));
    always_comb for (int n = 0; n < 2; n++) begin
        pm.use_[n]  = cv[n] && c[n].k inside {K_LOAD, K_WRITE} && !c[n].part;
        pm.split[n] = cv[n] && c[n].k inside {K_LOAD, K_WRITE} && c[n].part;
    end

    // ---- Queues and cache ----
    logic [1:0] st_fault;
    logic       empty2;
    assign empty = empty2 && ls_free == 4'd12;
    always_comb for (int n = 0; n < 2; n++) st_exc[n] = st_fault[n] ? X_DPAGE : X_NONE;
    k7_ls1 u_ls1 (.clk, .rst_n, .free(ls_free), .in(lsd), .lsa, .lss, .lsf, .kill, .v(q_v), .out(q), .go(q_go));
    k7_ls2 u_ls2 (.clk, .rst_n, .kill, .line(kill.head), .safe, .old_v, .old, .room, .next, .in_v, .in, .lss, .lsf,
                  .try_v, .try_i, .try_(tries), .try_go, .wr_v, .wr_i, .wr(wrs), .wr_go, .urgent,
                  .tr_v, .tr_part({a[1].part, a[0].part}), .tr_i(a_i), .tr_page(a_page), .tr_mem(a_mem), .tr_ok,
                  .un_v, .un_strict, .un_i, .un, .uh_v, .uh_st, .uh_i, .un_keep, .wb_strict, .wb_room, .wb_none, .lk_wait, .lk_sleep, .lk_left,
                  .s_i(c_i), .s_take, .s_wait, .s_data, .s_on, .s_d, .s_line(cl_line),
                  .w_v, .w_part, .w_i(c_i), .w_here, .w_fail, .r_v, .r, .ready(mab_ready), .free(mab_free), .gave_up,
                  .tm_v(tn.v), .tm_lin(tn.lin), .tm_wr(tn.wr), .tm_sup(tn.sup), .tm_dirty(tn.dirty), .tm_pref(tn.pref), .tm_tag(tn.tag),
                  .td_done(td), .td_fault(tf), .td_lin(tq.lin), .td_wr(tq.wr), .td_sup(tq.sup), .td_tag(tq.tag),
                  .st_v, .st_fault, .st_sync, .st_tag, .cs_line, .cb_line, .cs_busy, .cb_busy, .cs_wait, .sn_v, .sn_line, .re_v, .re_tag, .empty(empty2),
                  .first_v, .first_i, .first_hold, .first_line);
    k7_dcache u_dc (.clk, .rst_n, .in(dp), .stop(w_here & {wb_strict, c_mem[0].t == T_WB ? wb_strict : !wb_v}), .hit, .wrote, .st, .q(q64), .line(dl), .line_hit(ln_hit), .line_m(ln_m), .line_st(ln_st), .line_a(ln_a),
                    .line_d(ln_d), .snoop(look), .found, .found_set);
endmodule
