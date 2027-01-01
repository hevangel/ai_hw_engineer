// Both levels of the TLB for code or data (specification 9.4), and the search after a miss in the first level.
//
// The ports look up during their clock. What a port does not find or may not do is asked again through `mq`: then L1 once
// more, L2, and the page walker. Without paging there are entries, too: they hold the memory types. No refusal comes from here: only the walker finds page faults (ASSUMPTION A35).
module k7_tlb
    import k7_pkg::*;
#(
    parameter int P     = 2,                    // ports
    parameter int SMALL = 24,                   // entries for 4 KB
    parameter int SETS  = 2                     // of the 8 entries for 2 and 4 MB; 1: fully associative
) (
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    input  logic               flush,           // all but global entries
    input  logic               flush_all,
    input  logic               inv,             // the entries of one linear address
    input  logic [31:12]       inv_lin,
    // Look up
    input  logic [P-1:0]       v,
    input  logic [P-1:0][31:12] lin,
    input  logic [P-1:0]       wr, sup,         // sup: with the rights of the supervisor
    output logic [P-1:0]       ok, clean,       // clean: it may write, but the dirty bit is not set yet
    output page_t [P-1:0]      page,
    output mem_t [P-1:0]       mem,
    // A miss: `mq_v` stays until `done` or `fault`, or falls if nobody needs it any more
    input  logic               mq_v,
    input  logic [31:12]       mq_lin,
    input  logic               mq_wr, mq_sup, mq_dirty, // for a write; with setting the dirty bit
    output logic               done, fault,
    output logic [3:0]         code,
    // Page walker
    output logic               wk_v,
    output logic [31:12]       wk_lin,
    output logic               wk_wr, wk_sup, wk_dirty,
    input  logic               wk_done, wk_fault,
    input  logic [3:0]         wk_code,
    input  trans_t             wk_t,
    output logic               found2, began   // for the counters: in the second level; the walker begins
);
    typedef struct packed {logic [31:12] vpn; trans_t t;} small_t;
    typedef struct packed {logic [31:21] vpn; logic four; trans_t t;} big_t;    // `t.page` of the beginning; four: 4 MB
    localparam int WAYS = 8 / SETS;

    small_t [SMALL-1:0]       s;
    logic   [SMALL-1:0]       s_v;
    big_t   [7:0]             b;                // set * WAYS + way
    logic   [7:0]             b_v;

    function automatic logic small_hit(small_t e, logic [31:12] a);
        return e.vpn == a;
    endfunction
    function automatic logic big_hit(big_t e, logic [31:12] a);
        return e.vpn[31:22] == a[31:22] && (e.four || e.vpn[21] == a[21]);
    endfunction
    function automatic page_t big_page(big_t e, logic [31:12] a);
        return {e.t.page[35:22], e.four ? a[21] : e.t.page[21], a[20:12]};
    endfunction
    function automatic logic allowed(trans_t t, logic w, logic u);      // u: with the rights of a user
        return (t.u || !u) && (!w || t.w || (!u && !mode.wp));
    endfunction
    function automatic logic [2:0] big_set(logic [31:12] a);
        return SETS == 1 ? 3'd0 : 3'(mode.pae ? a[21] : a[22]);
    endfunction

    // Ports, and one more for the search. Entries for 4 KB go first
    localparam int Q = P + 1;
    logic [Q-1:0][31:12]      a;
    logic [Q-1:0][SMALL-1:0]  sh;
    logic [Q-1:0][7:0]        bh;
    logic [Q-1:0]             any;
    trans_t [Q-1:0]           t;
    always_comb begin
        a = {mq_lin, lin};
        for (int p = 0; p < Q; p++) begin
            t[p] = '0;
            for (int i = 0; i < SMALL; i++) begin
                sh[p][i] = s_v[i] && small_hit(s[i], a[p]);
                if (sh[p][i]) t[p] = t[p] | s[i].t;
            end
            for (int i = 0; i < 8; i++) begin
                big_t e;
                e = b[i];
                bh[p][i] = b_v[i] && 3'(i / WAYS) == big_set(a[p]) && big_hit(e, a[p]) && sh[p] == '0;
                if (bh[p][i]) t[p] = t[p] | trans_t'{page: big_page(e, a[p]), u: e.t.u, w: e.t.w, d: e.t.d, g: e.t.g, big: 1'b1, piece: 1'b0, mem: e.t.mem};
            end
            any[p] = sh[p] != '0 || bh[p] != '0;
        end
        for (int p = 0; p < P; p++) begin
            ok[p]    = any[p] && allowed(t[p], wr[p], mode.user && !sup[p]);
            clean[p] = !t[p].d;
            page[p]  = t[p].page;
            mem[p]   = t[p].mem;
        end
    end

    // ---- L2 ----
    typedef struct packed {logic [31:18] vpn; trans_t t;} far_t;
    localparam int FW = $bits(far_t);
`ifdef F_SMALL                                  // for the proof: two sets; bits 17:13 of all addresses are zero
    localparam int LOW = 1;
`else
    localparam int LOW = 6;
`endif
    localparam int L2_SETS = 1 << LOW;
    logic [FW-1:0]        far [4][L2_SETS];
    logic [L2_SETS-1:0][3:0]  far_v, far_g, far_p;
    logic [L2_SETS-1:0][5:0]  far_lru;                 // 1: used later. Pairs 01 02 03 12 13 23
    logic [3:0]        fh, fi, victim2;
    far_t              ft;
    trans_t            t2;
    logic [LOW-1:0]    at;
    function automatic logic [5:0] touch(logic [5:0] l, logic [3:0] w);
        if (w[0]) l = (l & 6'b111000) | 6'b000111;
        if (w[1]) l = (l & 6'b100110) | 6'b011000;
        if (w[2]) l = (l & 6'b010101) | 6'b100000;
        if (w[3]) l = l & 6'b001011;
        return l;
    endfunction
    always_comb begin
        at = inv ? inv_lin[12 +: LOW] : mq_lin[12 +: LOW];
        fh = '0; fi = '0; t2 = '0;
        for (int w = 0; w < 4; w++) begin
            ft = far[w][at];
            fh[w] = far_v[at][w] && ft.vpn == mq_lin[31:18];
            fi[w] = ft.vpn == inv_lin[31:18];
            if (fh[w]) t2 = t2 | ft.t;
        end
        begin
            logic [5:0] l;
            l = far_lru[at];
            victim2 = {l[2] && l[4] && l[5], l[1] && l[3] && !l[5], l[0] && !l[3] && !l[4], !l[0] && !l[1] && !l[2]};
            for (int w = 3; w >= 0; w--) if (!far_v[at][w]) victim2 = 4'd1 << w;
            if (fh != '0) victim2 = fh;
        end
    end

    // ---- After a miss ----
    typedef enum logic [1:0] {IDLE, FAR, WALK} st_t;
    st_t    st;
    logic   fill, fill2;                        // into L1, into L2
    trans_t n;
    function automatic logic enough(trans_t x);
        return allowed(x, mq_wr, mode.user && !mq_sup) && (!mq_dirty || x.d);
    endfunction
    always_comb begin
        fill = 1'b0; fill2 = 1'b0; n = wk_t; done = 1'b0; fault = 1'b0; code = wk_code;
        if (mq_v && !flush && !flush_all && !inv)
            unique case (st)
                IDLE: done = any[P] && enough(t[P]);
                FAR:  if (fh != '0 && enough(t2)) begin fill = 1'b1; n = t2; done = 1'b1; end
                default: if (wk_done) begin
                    done = !wk_fault; fault = wk_fault;
                    fill = !wk_fault; fill2 = !wk_fault && !wk_t.big;
                end
            endcase
    end
    assign found2 = st == FAR && done;
    assign began  = st == FAR && mq_v && !done && !flush && !flush_all && !inv;
    assign wk_v = st == WALK && mq_v && !flush && !flush_all && !inv;
    assign {wk_lin, wk_wr, wk_sup, wk_dirty} = {mq_lin, mq_wr, mq_sup, mq_dirty};
    always_ff @(posedge clk) begin
        if (!rst_n || !mq_v || done || fault || flush || flush_all || inv) st <= IDLE;
        else if (st == IDLE) st <= any[P] ? WALK : FAR;
        else st <= WALK;
    end

    // ---- Entries ----
    logic [SMALL-1:0] s_vic, s_at;
    logic [7:0]       b_vic, b_at;
    logic [7:0] bh_all;                         // also behind an entry for 4 KB
    always_comb for (int i = 0; i < 8; i++) begin
        big_t e;
        e = b[i];
        bh_all[i] = b_v[i] && 3'(i / WAYS) == big_set(mq_lin) && big_hit(e, mq_lin);
    end
    always_comb begin
        // An old entry of the same page makes room for the new one
        s_at = '0; b_at = '0;
        if (fill && !n.big) s_at = sh[P] != '0 ? sh[P] : s_vic;
        if (fill && n.big) for (int i = 0; i < 8; i++)
            b_at[i] = bh_all != '0 ? bh_all[i] : b_vic[i] && 3'(i / WAYS) == big_set(mq_lin);
    end
    logic [P:0][SMALL-1:0] s_use;
    logic [P:0][7:0]       b_use;
    always_comb begin
        s_use[P] = s_at; b_use[P] = b_at;
        for (int p = 0; p < P; p++) begin s_use[p] = v[p] ? sh[p] : '0; b_use[p] = v[p] ? bh[p] : '0; end
    end
    k7_lru #(.N(SMALL), .P(P + 1)) u_small (.clk, .rst_n, .used(s_use), .valid(s_v), .victim(s_vic));
    for (genvar i = 0; i < SETS; i++) begin : sets
        logic [P:0][WAYS-1:0] u;
        always_comb for (int p = 0; p <= P; p++) u[p] = b_use[p][i * WAYS +: WAYS];
        k7_lru #(.N(WAYS), .P(P + 1)) u_big (.clk, .rst_n, .used(u), .valid(b_v[i * WAYS +: WAYS]), .victim(b_vic[i * WAYS +: WAYS]));
    end
    always_ff @(posedge clk) begin
        for (int i = 0; i < SMALL; i++) begin
            if (s_at[i]) begin s[i] <= '{vpn: mq_lin, t: n}; s_v[i] <= 1'b1; end
            if ((flush && !s[i].t.g) || flush_all || (inv && (small_hit(s[i], inv_lin) || s[i].t.piece))) s_v[i] <= 1'b0;
        end
        for (int i = 0; i < 8; i++) begin
            if (b_at[i]) begin b[i] <= '{vpn: mq_lin[31:21], four: !mode.pae, t: n}; b_v[i] <= 1'b1; end
            if ((flush && !b[i].t.g) || flush_all || (inv && big_hit(b[i], inv_lin))) b_v[i] <= 1'b0;
        end
        if (fill2) begin
            for (int w = 0; w < 4; w++) if (victim2[w]) begin
                far[w][at] <= {mq_lin[31:18], n};
                far_g[at][w] <= n.g; far_p[at][w] <= n.piece; far_v[at][w] <= 1'b1;
            end
        end
        if (fill && !n.big) far_lru[at] <= touch(far_lru[at], victim2);
        if (flush) far_v <= far_v & far_g;
        if (inv) begin                          // it could be any piece of the same large page
            far_v <= far_v & ~far_p & (flush ? far_g : '1);
            far_v[at] <= far_v[at] & ~far_p[at] & ~fi & (flush ? far_g[at] : 4'hf);
        end
        if (flush_all) far_v <= '0;
        if (!rst_n) begin s_v <= '0; b_v <= '0; far_v <= '0; far_lru <= '0; end
    end

`ifdef FORMAL
    // One arbitrary address: at most one entry of each kind translates it, and none that a flush should have removed
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    logic [31:12] f_a;
    logic         f_flush, f_none, f_pae;
    logic [SMALL-1:0] f_s;
    logic [7:0]       f_b;
    logic [3:0]       f_f;
    logic [SMALL-1:0] f_ps;
    logic [7:0]       f_pb;
    trans_t           f_t;
    far_t             f_e;
    always_comb begin
        for (int i = 0; i < SMALL; i++) f_s[i] = s_v[i] && small_hit(s[i], f_a);
        for (int i = 0; i < 8; i++) f_b[i] = b_v[i] && 3'(i / WAYS) == big_set(f_a) && big_hit(b[i], f_a);
        f_t = '0;
        for (int w = 0; w < 4; w++) begin
            f_e = far[w][f_a[12 +: LOW]];
            f_f[w] = far_v[f_a[12 +: LOW]][w] && f_e.vpn == f_a[31:18];
            if (f_f[w]) f_t = f_e.t;
        end
        assume (rst_n == past);
        assume (mq_lin[17:13] == '0 && inv_lin[17:13] == '0);        // see `LOW`
        assume (!past || f_pae == mode.pae || flush_all);   // the core has to do that (specification 9.4)
    end
    always_ff @(posedge clk) begin
        if (!rst_n) f_a <= mq_lin;       // so its bits 17:13 are zero, too
        f_pae   <= mode.pae;
        f_flush <= rst_n && flush;
        f_none  <= !rst_n || flush_all || (inv && inv_lin == f_a);
    end
    // Four parts. The last one uses what the others show
    always_comb if (past) begin
        f_ps = '0; f_pb = '0;
        if (`F_PART == 0) begin
            assert ((f_s & (f_s - SMALL'(1))) == '0);
            if (f_none) assert (f_s == '0);
            for (int i = 0; i < SMALL; i++) if (f_flush && f_s[i]) assert (s[i].t.g);
        end
        if (`F_PART == 1) begin
            assert ((f_b & (f_b - 8'd1)) == '0);
            for (int i = 0; i < 8; i++) if (b_v[i])
                assert (b[i].four == !f_pae && 3'(i / WAYS) == (SETS == 1 ? 3'd0 : 3'(f_pae ? b[i].vpn[21] : b[i].vpn[22])));
            if (f_none) assert (f_b == '0);
            for (int i = 0; i < 8; i++) if (f_flush && f_b[i]) assert (b[i].t.g);
        end
        if (`F_PART == 2) begin
            assert ((f_f & (f_f - 4'd1)) == '0);
            for (int w = 0; w < 4; w++) if (f_f[w]) assert (far_g[f_a[12 +: LOW]][w] == f_t.g);
            if (f_none) assert (f_f == '0);
            if (f_flush && f_f != '0) assert (f_t.g);
        end
        if (`F_PART == 3) begin                 // what the ports see
            // For the address of the port, as they hold for any: no entry, no translation
            for (int p = 0; p < P; p++) begin
                for (int i = 0; i < SMALL; i++) f_ps[i] = s_v[i] && small_hit(s[i], lin[p]);
                for (int i = 0; i < 8; i++) f_pb[i] = b_v[i] && 3'(i / WAYS) == big_set(lin[p]) && big_hit(b[i], lin[p]);
                if (ok[p]) assert ((f_ps != '0 || f_pb != '0) && (!mode.user || sup[p] || t[p].u));
                // A write of a user needs the right; one of the supervisor needs it if CR0.WP is set
                if (ok[p] && wr[p]) assert (t[p].w || ((!mode.user || sup[p]) && !mode.wp));
            end
        end
    end
    (* keep *) logic cov;
    assign cov = past && f_flush && f_s != '0 && f_f != '0;
`endif
endmodule
