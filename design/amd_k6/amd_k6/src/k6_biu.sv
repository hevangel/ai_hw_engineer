// Bus unit of the K6: the state machine of DS figure 44, two waiting or running
// cycles, inquiries, and the hand-over of the bus by HOLD, AHOLD and BOFF#.
//
// One clock domain: `ce` marks the processor clocks that end with a rising edge
// of CLK. It comes at every second clock at most. Pins change and are sampled there.
module k6_biu
    import k6_pkg::*;
(
    input  logic          clk, rst_n, ce,
    // Processor side
    input  logic          p_v,
    input  preq_t         p,
    output logic          p_ready,
    output prsp_t         r,
    output snoop_t        sn,
    input  sreply_t       sr,
    input  logic          cd,                    // CR0.CD
    output logic          ordered,               // no single write waits or runs, and EWBE# is low
    output logic          empty,                 // no cycle waits or runs
    // K6-2, EWBEC (DS2 8.1): EWBE# does not count; order without the writes that are marked as loose
    input  logic          ew_off,
    output logic          ordered_s,
    // Pins; outputs with the enables of their groups
    output logic          ads_n,
    output logic [31:3]   a_o,
    output logic          ap_o,
    output logic [7:0]    be_n,
    output logic          cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0]   d_o,
    output logic [7:0]    dp_o,
    output logic          a_oe, be_oe, c_oe, d_oe,
    output logic          breq, hlda, hit_n, hitm_n, apchk_n, pchk_n,
    input  logic [31:5]   a_i,
    input  logic          ap_i,
    input  logic [63:0]   d_i,
    input  logic [7:0]    dp_i,
    input  logic          brdy_n, brdyc_n, na_n, ken_n, wbwt, ewbe_n,
    input  logic          boff_n, ahold, hold, eads_n, inv
);
    typedef enum logic [2:0] {IDLE, ADDR, DATA, DATA_NA, PIPE_A, PIPE_D, TRANS} st_t;
    st_t st, ns;

    // ---- Cycles that wait or run ----
    // Places 0 and 1 take requests; place 2 is the line that an inquiry took from the caches.
    typedef struct packed {
        logic        wr, mio, dc, burst, lock, more, scyc, ack, pcd, pwt;
        logic [28:0] addr;
        logic [7:0]  be;
        logic [63:0] data;
    } cyc_t;
    cyc_t [2:0]   c;
    logic [2:0]   v, on;                         // valid; started
    logic         old;                           // the older one of 0 and 1
    logic         hm;                            // an inquiry hit a modified line that is not written yet
    logic [1:0]   hm_at;                         // its place
    logic [255:0] wbuf, sbuf;                    // lines of places 0 or 1, and 2

    logic [1:0]   cur, nxt;                      // running: with its data, and behind it
    logic [1:0]   beat;
    logic         kv, kk, kb;                    // KEN# and WB/WT# are known, for cur and nxt
    logic         nkv, nkk, nkb;
    logic         na_q, na_skip;                 // NA# came for a third cycle; it does not count in this clock
    logic         inlock;                        // within a locked sequence
    logic         hold_q, a_oe_q, eads_q, hitm_q, ew_ok;
    logic         ew_s;                          // EWBE# as it was behind the last write that is not loose
    logic [1:0]   loose;

    // ---- What is sampled ----
    logic brdy, one, lastb, k, b, na, write;
    logic dphase;                                // BRDY# counts
    assign dphase = st inside {DATA, DATA_NA, PIPE_A, PIPE_D};
    assign brdy   = dphase && (!brdy_n || !brdyc_n) && boff_n;
    assign write  = c[cur].wr;
    assign k      = kv ? kk : !ken_n;
    assign b      = kv ? kb : wbwt;
    assign one    = !c[cur].burst || (!write && !k);
    assign lastb  = brdy && (one || beat == 2'd3);
    assign na     = !na_n && !na_skip && (st inside {DATA, PIPE_D, TRANS});

    // ---- What starts next ----
    logic       pick_v, regular, bus_ok, start, hlda_d, alone;
    logic [1:0] pick;
    assign hlda_d = hold_q && st == IDLE && !inlock;
    always_comb begin
        pick = {1'b0, old};
        if (!v[pick] || on[pick]) pick[0] = !old;
        if (hm) pick = hm_at;
        pick_v  = v[pick] && !on[pick];
        regular = pick_v && !hm;
        // A write-back for an inquiry needs no address bus. It follows HITM# by two clocks
        bus_ok  = boff_n && !hlda_d && (!hold || inlock);
        start   = bus_ok && (regular ? !ahold : pick_v && !hitm_n && hitm_q);
    end
    // Only unlocked memory cycles follow another one without an idle clock
    // ASSUMPTION: the data sheet does not say which cycles overlap
    function automatic logic simple(cyc_t x);
        return x.mio && !x.lock;
    endfunction
    assign alone = !(start && regular && simple(c[pick]) && simple(c[cur]));
    logic turn;
    assign turn = write != c[nxt].wr;

    always_comb begin
        ns = st;
        case (st)
            IDLE:    if (start) ns = ADDR;
            ADDR:    ns = DATA;
            DATA:    ns = lastb ? IDLE : na ? DATA_NA : DATA;
            DATA_NA: ns = lastb ? (alone ? IDLE : ADDR) : alone ? DATA_NA : PIPE_A;
            PIPE_A:  ns = !lastb ? PIPE_D : turn ? TRANS : DATA;
            PIPE_D:  ns = !lastb ? PIPE_D : turn ? TRANS : na || na_q ? DATA_NA : DATA;
            // ADS# comes one clock after NA# at the earliest
            TRANS:   ns = !(na || na_q) ? DATA : alone || !na_q ? DATA_NA : PIPE_A;
            default: ns = IDLE;
        endcase
        if (!boff_n) ns = IDLE;
    end
    logic go;
    assign go = ns == ADDR || ns == PIPE_A;

    // ---- Requests ----
    logic       room;
    logic [1:0] at;
    logic [1:0] wsingle, wline;                  // writes that wait or run
    always_comb for (int i = 0; i < 2; i++) begin
        wsingle[i] = v[i] && c[i].wr && !c[i].burst;
        wline[i]   = v[i] && c[i].wr && c[i].burst;
    end
    assign at      = {1'b0, v[0]};
    assign room    = v[1:0] != 2'b11;
    assign p_ready = room && !sn.v && !(p.wr && p.burst && wline != 2'b00);
    assign empty   = v == 3'd0;
    // ASSUMPTION: a store waits for older writes in here, too, before it changes a line that is not shared
    assign ordered   = (ew_ok || ew_off) && wsingle == 2'b00;
    assign ordered_s = (ew_s || ew_off) && (wsingle & ~loose) == 2'b00;
    assign r.early = kv && kk && !write && dphase;

    // ---- Inquiries ----
    logic       eads, ap_bad, seen, hit_r, hitm_r;
    logic [1:0] mine;                            // the line is in place 0 or 1
    // The address bus was not driven for two clocks
    assign eads = !eads_n && !a_oe && !a_oe_q && !eads_q && hitm_n;
    always_comb for (int i = 0; i < 2; i++)
        mine[i] = wline[i] && c[i].addr[28:2] == sn.a;

    // ---- Data that is driven ----
    logic [1:0]   dcur, dbeat;
    logic [255:0] dline;
    logic [63:0]  dq;
    assign dcur  = lastb && (st == PIPE_A || st == PIPE_D) ? nxt : cur;
    assign dbeat = lastb ? 2'd0 : beat + 2'(brdy);
    assign dline = dcur == 2'd2 ? sbuf : wbuf;
    assign dq    = c[dcur].burst ? dline[64 * dbeat +: 64] : c[dcur].data;

    // ---- Parity of read data ----
    logic par, par_q;
    always_comb begin
        par = 1'b0;
        for (int i = 0; i < 8; i++)
            if ((c[cur].be[i] || !one) && (^d_i[8 * i +: 8]) != dp_i[i]) par = 1'b1;
        if (!c[cur].mio && !c[cur].dc && c[cur].be[4]) par = 1'b0;    // the first interrupt acknowledge cycle
    end

    always_ff @(posedge clk) begin
        r.v  <= 1'b0;
        sn.v <= 1'b0;
        if (p_v && p_ready) begin
            v[at] <= 1'b1;
            c[at] <= '{p.wr, p.mio, p.dc, p.burst, p.lock, p.more, p.scyc, p.ack, p.pcd, p.pwt, p.addr, p.be, p.data[63:0]};
            loose[at[0]] <= p.loose;
            old   <= v[1:0] == 2'b00 ? at[0] : !at[0];
            if (p.wr && p.burst) wbuf <= p.data;
        end
        if (sn.v) begin
            seen   <= 1'b1;
            hit_r  <= sr.hit || mine != 2'b00;
            hitm_r <= sr.hitm || mine != 2'b00;
            hm     <= sr.hitm || mine != 2'b00;
            hm_at  <= sr.hitm ? 2'd2 : {1'b0, mine[1]};
            if (sr.hitm) begin
                v[2] <= 1'b1;
                c[2] <= '{wr: 1'b1, mio: 1'b1, dc: 1'b1, burst: 1'b1, pcd: cd, addr: {sn.a, 2'b00}, be: 8'hff, default: '0};
                sbuf <= sr.line;
            end
        end
        if (ce) begin
            st     <= ns;
            hold_q <= hold;
            hlda   <= hlda_d;
            // ---- Answers ----
            if (brdy) begin
                r.v    <= !write || (c[cur].ack && lastb);
                r.last <= lastb;
                r.qw   <= c[cur].addr[1:0] ^ beat;
                r.ken  <= k;
                r.wb   <= b;
                r.data <= d_i;
                beat   <= beat + 2'd1;
            end
            if (!kv && (brdy || (na && st != PIPE_D))) {kv, kk, kb} <= {1'b1, !ken_n, wbwt};
            if (st == PIPE_D && na && !nkv) {nkv, nkk, nkb} <= {1'b1, !ken_n, wbwt};
            na_q    <= (st == PIPE_D || st == TRANS) && (na_q || na) && ns != PIPE_A;
            na_skip <= st == PIPE_A;
            if (lastb) begin
                v[cur]  <= 1'b0;
                on[cur] <= 1'b0;
                beat    <= 2'd0;
                cur     <= nxt;
                {kv, kk, kb} <= st == PIPE_D && na && !nkv ? {1'b1, !ken_n, wbwt} : {nkv, nkk, nkb};
                nkv     <= 1'b0;
            end
            // ---- Address phase ----
            ads_n <= !go;
            breq  <= go || (v & ~on) != 3'd0;
            if (go) begin
                on[pick] <= 1'b1;
                a_o      <= c[pick].addr;
                ap_o     <= ^c[pick].addr[28:2];
                be_n     <= ~c[pick].be;
                cache_n  <= !c[pick].burst;
                {dc, mio, wr, pcd, pwt} <= {c[pick].dc, c[pick].mio, c[pick].wr, c[pick].pcd, c[pick].pwt};
                if (c[pick].lock) begin
                    lock_n <= 1'b0;
                    inlock <= 1'b1;
                    scyc   <= c[pick].scyc;
                end
                if (ns == ADDR) begin
                    cur  <= pick;
                    beat <= 2'd0;
                    kv   <= 1'b0;
                    nkv  <= 1'b0;
                end else begin
                    nxt <= pick;
                    nkv <= 1'b0;
                end
            end
            if (lastb && c[cur].lock && !c[cur].more) begin
                lock_n <= 1'b1;
                inlock <= 1'b0;
                scyc   <= 1'b0;
            end
            // ---- Data phase ----
            d_oe <= c[dcur].wr && (ns inside {DATA, DATA_NA, PIPE_A, PIPE_D});
            d_o  <= dq;
            for (int i = 0; i < 8; i++) dp_o[i] <= ^dq[8 * i +: 8];
            pchk_n <= !par_q;
            par_q  <= brdy && !write && par;
            if (brdy && write && !c[cur].burst) ew_ok <= !ewbe_n;
            else if (!ew_ok) ew_ok <= !ewbe_n;
            if (brdy && write && !c[cur].burst && !(loose[cur[0]] && !cur[1])) ew_s <= !ewbe_n;
            else if (!ew_s) ew_s <= !ewbe_n;
            // ---- Hand-over ----
            c_oe   <= boff_n && !hlda_d;
            be_oe  <= boff_n && !hlda_d;
            a_oe   <= boff_n && !hlda_d && !ahold;
            a_oe_q <= a_oe;
            if (!boff_n) on <= 3'd0;             // all cycles start again
            // ---- Inquiries ----
            eads_q <= eads;
            hitm_q <= !hitm_n;
            sn     <= '{eads, inv, a_i};
            ap_bad <= ^{a_i, ap_i};
            seen    <= 1'b0;
            apchk_n <= !(seen && ap_bad);
            if (seen) begin
                hit_n  <= !hit_r;
                hitm_n <= !hitm_r;
            end else if (!hm) hitm_n <= 1'b1;
            if (lastb && hm && cur == hm_at) hm <= 1'b0;
        end
        if (!rst_n) begin
            st     <= IDLE;
            v      <= 3'd0;
            on     <= 3'd0;
            hm     <= 1'b0;
            inlock <= 1'b0;
            ew_ok  <= 1'b1;
            ew_s   <= 1'b1;
            r.v    <= 1'b0;
            sn.v   <= 1'b0;
            seen   <= 1'b0;
            {kv, nkv, na_q, na_skip, eads_q, hitm_q, par_q} <= '0;
            // Levels of DS table 25
            {ads_n, cache_n, lock_n, hit_n, hitm_n, apchk_n, pchk_n} <= '1;
            {breq, dc, mio, wr, pcd, pwt, scyc, hlda, hold_q} <= '0;
            {a_oe, a_oe_q, be_oe, d_oe} <= '0;
            c_oe   <= 1'b1;
        end
    end
`ifdef FORMAL
    (* keep *) logic cov;
    logic [2:0][46:0] d_c;
    logic [2:0][63:0] d_cd;
    always_comb for (int i = 0; i < 3; i++) {d_c[i], d_cd[i]} = c[i];
    // What does not count for `ordered_s` is what is marked as loose: it is never the stricter one
    always_comb if (rst_n) begin
        assert (!ew_ok || ew_s);
        assert (!ordered || ordered_s);
    end
    k6_biu_props props (.st(3'(st)), .d_seen(seen), .d_hm(hm), .d_beat(beat), .d_k({kv, kk, kb}), .d_nk({nkv, nkk, nkb}), .*);
`endif
endmodule
