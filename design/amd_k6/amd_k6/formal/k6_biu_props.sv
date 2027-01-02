// Bus unit with any core, any caches and any board: DS figure 44 as a second state
// machine that is moved only by pins, and a queue of the requests that were given.
// - ADS# comes only where the figure allows it, with the oldest request on the pins, or
//   with the write-back that an inquiry needs. After BOFF# the cycle starts again.
// - Each request ends after the right number of transfers, in order, once.
// - Data, address and control are driven only when they may be.
// - Inquiries count when they should; HIT# and HITM# follow one edge later.
// k6_biu contains this module when FORMAL is defined.
module k6_biu_props
    import k6_pkg::*;
(
    input logic         clk, rst_n, ce,
    input logic         p_v, p_ready,
    input preq_t        p,
    input prsp_t        r,
    input snoop_t       sn,
    input sreply_t      sr,
    input logic         ordered, empty,
    input logic         ew_off,                  // K6-2: EWBE# does not count
    input logic         ads_n, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    input logic [31:3]  a_o,
    input logic [7:0]   be_n,
    input logic [63:0]  d_o,
    input logic         a_oe, be_oe, c_oe, d_oe, breq, hlda, hit_n, hitm_n, cd,
    input logic [31:5]  a_i,
    input logic [63:0]  d_i,
    input logic         brdy_n, brdyc_n, na_n, ken_n, wbwt, ewbe_n, boff_n, ahold, hold, eads_n, inv,
    input logic [2:0]   st,
    // Registers of k6_biu, only for the invariants at the end, which make the proof inductive
    input logic [2:0]          v, on,
    input logic                old, na_q, na_skip, inlock, hold_q, a_oe_q, eads_q, hitm_q, ew_ok, d_seen, hit_r, hitm_r, d_hm,
    input logic [1:0]          hm_at, cur, nxt, d_beat,
    input logic [2:0]          d_k, d_nk,        // KEN# known, KEN#, WB/WT#
    input logic [255:0]        wbuf, sbuf,
    input logic [2:0][46:0]    d_c,              // places, without data
    input logic [2:0][63:0]    d_cd,
    output logic        cov
);
    localparam logic [2:0] IDLE = 0, ADDR = 1, DATA = 2, DATA_NA = 3, PIPE_A = 4, PIPE_D = 5, TRANS = 6;
    logic init = 1'b1;
    always_ff @(posedge clk) init <= 1'b0;
    always_comb if (init) assume (!rst_n); else assume (rst_n);

    // ---- The core and the clock ----
    logic ce1 = 1'b0, lockseq = 1'b0;            // CE before; the core is within a locked sequence
    always_ff @(posedge clk) begin
        ce1 <= ce;
        if (p_v && p_ready) lockseq <= p.lock && p.more;
        if (!rst_n) lockseq <= 1'b0;
    end
    always_comb begin
        assume (!(ce && ce1));
        if (p_v) begin
            assume (!lockseq || p.lock);
            assume (!p.more || p.lock);
            assume (!p.scyc || p.lock);
            assume (!p.burst || (p.mio && !p.lock));
            assume (p.be != 8'd0);
            assume (!(p.burst && p.wr) || (p.be == 8'hff && p.addr[1:0] == 2'b00));
        end
    end

    // ---- Requests in their order, and the line that an inquiry took (2) ----
    preq_t [2:0]  q;
    logic [2:0]   s;                             // started
    logic [1:0]   n;                             // 0 to 2 requests
    logic         sv, hm;                        // place 2 is used; a write-back is due
    logic [1:0]   hw;                            // which
    logic [1:0]   ci, ni, e;                     // running, behind it, the one that ADS# belongs to
    logic         bw;                            // a request waited: BREQ
    logic         eh;                            // which is a write-back for an inquiry
    logic [2:0] have;
    assign have = {sv, n == 2'd2, n != 2'd0};
    logic wl0, wl1;
    assign wl0 = have[0] && q[0].wr && q[0].burst && q[0].addr[28:2] == sn.a;
    assign wl1 = have[1] && q[1].wr && q[1].burst && q[1].addr[28:2] == sn.a;
    // A line is in one place
    always_comb if (sn.v) assume (!(sr.hitm && (wl0 || wl1 || !sr.hit)));

    // ---- Figure 44 ----
    logic [2:0] base, m;                         // state if no ADS# comes; state
    logic [1:0] can;                             // ADS# may come: 1 Address, 2 Pipeline Address
    logic       ads, data, brdy, one, last, know, k, naq, na;
    logic       kv, kk, nkv, nkk;
    logic [1:0] beat;
    preq_t      cy, nx;
    logic       turn;
    assign ads  = !ads_n && c_oe;
    assign m    = !ads ? base : can == 2'd2 ? PIPE_A : ADDR;
    assign data = m == DATA || m == DATA_NA || m == PIPE_A || m == PIPE_D;
    assign brdy = data && boff_n && (!brdy_n || !brdyc_n);
    assign cy   = q[ci];
    assign nx   = q[m == PIPE_A ? e : ni];
    assign k    = kv ? kk : !ken_n;
    assign one  = !cy.burst || (!cy.wr && !k);
    assign last = brdy && (one || beat == 2'd3);
    assign turn = cy.wr != nx.wr;
    // Not in the first clock after the second ADS#
    logic pa1;
    assign na   = !na_n && ((m == DATA && !pa1) || (m == PIPE_D && !pa1) || (m == TRANS && !pa1));

    logic aoe1, sne, hold1, boff1, ahold1, ew, inl, seen, h, hm_v, sn1, hlda_ok;
    logic rv, rl, rk, rb;
    logic [1:0] rq;
    logic [63:0] rd;
    logic wb;
    logic kb, nkb;
    assign wb = kv ? kb : wbwt;
    logic take;
    logic [2:0] gone;
    assign take = p_v && p_ready;
    always_comb begin
        gone = 3'd0;
        if (ce && last) gone[ci] = 1'b1;
    end
    // Started requests, the one of this clock too, and places after this edge
    logic [2:0] s_n;
    always_comb begin
        s_n = s;
        if (ads) s_n[e] = 1'b1;
        if (gone[0]) s_n[1:0] = {1'b0, s_n[1]};
        if (gone[1]) s_n[1] = 1'b0;
        if (gone[2]) s_n[2] = 1'b0;
    end

    always_ff @(posedge clk) begin
        // Queue
        if (gone[0]) begin
            q[0] <= q[1];
            ni   <= 2'd0;
        end
        if (gone[2]) sv <= 1'b0;
        n <= n - 2'(gone[0]) - 2'(gone[1]) + 2'(take);
        if (take) q[n[0] && !gone[0] && !gone[1] ? 1 : 0] <= p;
        // Inquiry
        rv <= 1'b0;
        if (sn.v) begin
            seen <= 1'b1;
            h    <= sr.hit || wl0 || wl1;
            hm_v <= sr.hitm || wl0 || wl1;
            hm   <= sr.hitm || wl0 || wl1;
            hw   <= sr.hitm ? 2'd2 : {1'b0, wl1};
            if (sr.hitm) begin
                sv   <= 1'b1;
                s[2] <= 1'b0;
                q[2] <= '{wr: 1'b1, mio: 1'b1, dc: 1'b1, burst: 1'b1, pcd: cd, be: 8'hff, addr: {sn.a, 2'b00}, data: sr.line, default: '0};
            end
        end
        if (ce && gone[0] && hm && hw == 2'd1) hw <= 2'd0;
        if (ce) begin
            s   <= s_n;
            e   <= hm ? (hw == 2'd1 && gone[0] ? 2'd0 : hw) : {1'b0, s_n[0]};
            eh  <= hm;
            bw  <= (have & ~(s | (ads ? 3'b001 << e : 3'b000))) != 3'd0;
            can <= 2'd0;
            naq <= 1'b0;
            pa1 <= m == PIPE_A;
            case (m)
                IDLE:    begin base <= IDLE; can <= 2'd1; end
                ADDR:    base <= DATA;
                DATA:    base <= last ? IDLE : na ? DATA_NA : DATA;
                DATA_NA: begin base <= last ? IDLE : DATA_NA; can <= last ? 2'd1 : 2'd2; end
                PIPE_A:  base <= !last ? PIPE_D : turn ? TRANS : DATA;
                PIPE_D: begin
                    base <= !last ? PIPE_D : turn ? TRANS : na || naq ? DATA_NA : DATA;
                    naq  <= na || naq;
                end
                TRANS: begin
                    base <= na || naq ? DATA_NA : DATA;
                    can  <= naq ? 2'd2 : 2'd0;
                end
                default: ;
            endcase
            if (ads) begin
                if (m == ADDR) ci <= e; else ni <= gone[0] ? 2'd0 : e;
            end
            if (last && (m == PIPE_A || m == PIPE_D)) ci <= 2'd0;
            // KEN# and WB/WT#
            if (!kv && (brdy || (na && m == DATA) || (na && m == TRANS))) {kv, kk, kb} <= {1'b1, !ken_n, wbwt};
            if (m == PIPE_D && na && !nkv) {nkv, nkk, nkb} <= {1'b1, !ken_n, wbwt};
            if (last) begin
                {kv, kk, kb} <= m == PIPE_D && na && !nkv ? {1'b1, !ken_n, wbwt} : {nkv, nkk, nkb};
                nkv <= 1'b0;
            end
            if (m == ADDR) {kv, nkv} <= 2'b00;
            if (brdy) beat <= last ? 2'd0 : beat + 2'd1;
            // Answers
            rv <= brdy && (!cy.wr || (cy.ack && last));
            {rl, rk, rb, rd} <= {last, k, wb, d_i};
            rq <= cy.addr[1:0] ^ beat;
            if (last && hm && ci == hw) hm <= 1'b0;
            if (last && cy.lock) inl <= cy.more;
            if (ads && m == ADDR && q[e].lock) inl <= 1'b1;
            if (brdy && cy.wr && !cy.burst) ew <= !ewbe_n; else if (!ewbe_n) ew <= 1'b1;
            // Hand-over
            if (!boff_n) begin
                {base, can} <= {IDLE, 2'd0};
                s <= 3'd0;
                {kv, nkv, naq} <= 3'd0;
                beat <= 2'd0;
            end
            {hold1, boff1, ahold1, aoe1} <= {hold, !boff_n, ahold, a_oe};
            hlda_ok <= hold1 && m == IDLE && !inl;
            sne  <= !eads_n && !a_oe && !aoe1 && !sn1 && hitm_n;
            sn1  <= !eads_n && !a_oe && !aoe1 && !sn1 && hitm_n;
            seen <= 1'b0;
        end
        if (!rst_n) begin
            {n, s, sv, hm, base, can, kv, nkv, naq, pa1, beat, rv, inl, seen, sne, sn1, hold1, boff1, hlda_ok} <= '0;
            {ci, ni, hw, ahold1, aoe1} <= '0;
            ew <= 1'b1;
        end
    end

    // ---- What must hold ----
    logic up = 1'b0;                             // a CLK since reset
    logic hit1, hitm1, hitm2, seen1, h1, hm1;
    always_ff @(posedge clk) begin
        if (ce) begin
            up <= 1'b1;
            hitm2 <= hitm1;
            {hit1, hitm1, seen1, h1, hm1} <= {hit_n, hitm_n, seen, h, hm_v};
        end
        if (!rst_n) up <= 1'b0;
    end
    logic could = 1'b0;                          // a request waited, the bus was idle and ours
    always_ff @(posedge clk) if (!rst_n) could <= 1'b0; else if (ce) could <= up && m == IDLE && have[0] && !hm && !sn.v && !ahold && boff_n && (inl || (!hold && !hold1));
    preq_t want;
    assign want = q[e];
    always_comb if (!init && rst_n) begin
        assert (st == m);
        // Requests
        assert (!(p_v && p_ready) || n != 2'd2);
        assert (empty == (have == 3'd0));
        assert (ordered == ((ew || ew_off) && !(have[0] && q[0].wr && !q[0].burst) && !(have[1] && q[1].wr && !q[1].burst)));
        if (ads) begin
            assert (can != 2'd0);
            assert (have[e] && !s[e]);
            assert ({mio, dc, wr, cache_n, be_n, pcd, pwt} == {want.mio, want.dc, want.wr, !want.burst, ~want.be, want.pcd, want.pwt});
            assert (a_o == want.addr);
            // Two cycles overlap only if both are for memory and unlocked
            if (can == 2'd2) assert (!eh && want.mio && !want.lock && cy.mio && !cy.lock);
            if (!eh) assert (!ahold1);
            else assert (!hitm1 && !hitm2);      // two clocks after HITM#
            assert (!hold1 || inl);
            assert (!boff1);
        end
        // LOCK# and SCYC
        if (up) assert (lock_n == !(inl || (ads && want.lock)));
        if (ads && want.lock) assert (scyc == want.scyc);
        if (lock_n) assert (!scyc);
        // A cycle starts as soon as it may
        if (could) assert (ads);
        // Drivers
        if (up) begin
            assert (c_oe == (!boff1 && !hlda) && be_oe == c_oe);
            assert (a_oe == (c_oe && !ahold1));
            assert (hlda == hlda_ok);
            assert (breq == bw);
            assert (d_oe == (data && cy.wr));
            if (d_oe) assert (d_o == (cy.burst ? cy.data[64 * beat +: 64] : cy.data[63:0]));
        end
        // Answers
        assert (r.v == rv);
        if (r.v) assert ({r.last, r.qw, r.ken, r.wb, r.data} == {rl, rq, rk, rb, rd});
        if (r.early) assert (kv && kk && !cy.wr);
        // Inquiries
        assert (sn.v == (ce1 && sne));
        if (up && ce1) begin
            if (seen1) assert (hit_n == !h1);
            if (!seen1) assert (hit_n == hit1);
            if (seen1 && hm1) assert (!hitm_n);
            if (hitm1 && !hitm_n) assert (seen1 && hm1);
        end
        if (hm && !seen && up) assert (!hitm_n);
    end

    // ---- Invariants: the model and the registers of the unit agree ----
    logic [1:0] f;                               // place of the oldest request
    logic [2:0] sa;                              // started, with this clock
    function automatic logic [1:0] at(logic [1:0] i);
        return i[1] ? i : {1'b0, f[0] ^ i[0]};
    endfunction
    function automatic logic line(preq_t x);
        return x.wr && x.burst;
    endfunction
    assign f = {1'b0, v[{1'b0, old}] ? old : !old};
    always_comb begin
        sa = s;
        if (ads) sa[e] = 1'b1;
    end
    logic run, two;
    assign run = m != IDLE && m != ADDR;
    assign two = m == PIPE_A || m == PIPE_D;
    logic [1:0] ne;
    assign ne  = m == PIPE_A ? e : ni;
    always_comb if (!init && rst_n) begin
        // Requests
        assert (n == {1'b0, v[0]} + {1'b0, v[1]} && sv == v[2]);
        for (int i = 0; i < 3; i++) if (have[i]) begin
            assert (d_c[at(2'(i))] == {q[i].wr, q[i].mio, q[i].dc, q[i].burst, q[i].lock, q[i].more, q[i].scyc, q[i].ack, q[i].pcd, q[i].pwt, q[i].addr, q[i].be});
            assert ((i == 2 ? sbuf : line(q[i]) ? wbuf : {192'd0, d_cd[at(2'(i))]}) == (line(q[i]) ? q[i].data : {192'd0, q[i].data[63:0]}));
            assert (on[at(2'(i))] == sa[i]);
            assert (!q[i].burst || (q[i].mio && !q[i].lock));
            assert (!q[i].more || q[i].lock);
            assert (!q[i].scyc || q[i].lock);
        end else assert (!sa[i]);
        assert ((on & ~v) == 3'd0);
        assert (!(have[0] && have[1] && line(q[0]) && line(q[1])));
        if (sv) assert (line(q[2]) && !q[2].lock);
        // Running cycles
        if (m == IDLE) assert (sa == 3'd0);
        if (m == ADDR) assert (sa == 3'b001 << e && cur == at(e));
        if (run) assert (have[ci] && s[ci] && cur == at(ci));
        if (run && !two) assert (sa == 3'b001 << ci);
        if (two) assert (sa == 3'b011 && ci == 2'd0 && ne == 2'd1 && nxt == at(2'd1) && q[0].mio && !q[0].lock && q[1].mio && !q[1].lock);
        if (sa[1] && !sa[0]) assert (hm && hw == 2'd1);
        if (sa[2]) assert (hm);
        if (ads && eh) assert (hm && e == hw);
        if (ads && !eh) assert (e == {1'b0, s[0]});
        assert (sv == (hm && hw == 2'd2));
        if (hm) assert (have[hw] && line(q[hw]) && hw != 2'd3);
        // State
        assert (can != 2'd3 && st != 3'd7 && base != ADDR && base != PIPE_A);
        if (can == 2'd1) assert (base == IDLE);
        if (can == 2'd2) assert (base == DATA_NA);
        assert (ads_n == !(st == ADDR || st == PIPE_A));
        assert (ads_n || c_oe);
        assert (pa1 == na_skip);
        if (m == PIPE_D || m == TRANS) assert (naq == na_q);
        else if (m == PIPE_A) assert (!naq && !na_q);
        if (naq && m == PIPE_D) assert (nkv);
        if (naq && m == TRANS) assert (kv);
        if (m == TRANS) assert (ci == 2'd0);
        assert (!pa1 || m == IDLE || m == DATA || m == PIPE_D || m == TRANS);
        // Within a cycle
        if (run) assert (beat == d_beat && kv == d_k[2] && (!kv || {kk, kb} == d_k[1:0]));
        else assert (beat == 2'd0);
        if (m == ADDR) assert (!d_k[2] && d_beat == 2'd0);
        if (m == PIPE_D) assert (nkv == d_nk[2] && (!nkv || {nkk, nkb} == d_nk[1:0]));
        else assert (!nkv);
        if (run && m != PIPE_D) assert (!d_nk[2]);
        if (m == ADDR) assert (!d_nk[2]);
        if (two || m == DATA_NA) assert (kv);
        if (run && beat != 2'd0) assert (kv && q[ci].burst && (q[ci].wr || kk) && m != TRANS);
        // Locked sequences
        assert (inlock == (inl || (ads && q[e].lock)));
        if (have[0] && inl) assert (q[0].lock);
        if (have[1] && q[0].lock && q[0].more) assert (q[1].lock);
        if (s[0] && q[0].lock) assert (inl);
        if (n == 2'd0) assert (lockseq == inl);
        else assert (lockseq == (n == 2'd2 ? q[1].lock && q[1].more : q[0].lock && q[0].more));
        // Hand-over and inquiries
        assert ({hold1, ew, sn1} == {hold_q, ew_ok, eads_q});
        assert (aoe1 == a_oe_q);
        if (up) assert (hitm_q == !hitm1);
        assert (d_hm == hm && (!hm || hm_at == at(hw)));
        assert (d_seen == seen && (!seen || {h, hm_v} == {hit_r, hitm_r}));
        if (seen) assert (sn1 && !sn.v && hm == hm_v);
        if (sn.v) assert (sn1 && !hm && ce1);
        if (seen || sn.v || hitm1) assert (hitm_n || !up || !(seen || sn.v));
        if (hlda_ok) assert (!inl);
        if (hlda) assert (!ads && m == IDLE);
        if (boff1) assert (m == IDLE);
        if (!up) assert (n <= 2'd2 && m == IDLE && !hm && !seen && !sn.v && !ads && hitm_n && hit_n && !hlda && !hold1 && !boff1);
        if (!up) assert (can == 2'd0 && !inl && lock_n && !scyc && !d_oe && !a_oe);
        if (up) assert (hlda == hlda_ok);
    end
    assign cov = m == TRANS && !cy.wr;           // a read overlapped a write
endmodule
