// Bus interface unit: the Pentium-compatible 64-bit bus of the K5 (TRM
// 18524C ch. 5) in the CLK domain, and the handshake with the core clock.
// The two clocks come from one PLL, so their edges are related; toggles
// carry events across. The core may have two requests under way. After NA#
// the second one starts while the first still transfers data, if the two are
// among the pairs that data sheet 18522F (p. 47, 48) lists; KEN# and WB/WT#
// are taken with NA# or the first BRDY#. BOFF# aborts and repeats both.
module k5_biu
    import k5_pkg::*;
#(parameter int MODEL = 1) (
    // Core side
    input  logic        cclk, crst_n,
    input  logic        bv,
    input  bus_req_t    bq,
    input  logic [255:0] bline,
    output bus_rsp_t    bs,
    output snq_t        sn,
    input  snr_t        sr,
    output logic        ewbe_ok,
    output logic        mchk,           // bus error: latch the machine check registers
    output logic        mchk_pen,       // ... and raise the exception (BUSCHK# or PEN#)
    output logic [31:0] mc_addr,
    output logic [4:0]  mc_type,        // {LOCK, M/IO#, D/C#, W/R#, valid}
    // Bus side; pins are active as named, inputs sampled at the rising edge
    input  logic        clk, rst,       // rst: RESET, sampled
    output logic        ads_n,
    output logic [31:3] a_o,
    output logic        a_oe,           // address bus
    output logic        c_oe,           // control signals
    output logic        ap_o,
    output logic [7:0]  be_n,
    output logic        cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0] d_o,
    // ASSUMPTION A19: DP floats together with D in reset.
    output logic [7:0]  dp_o,
    output logic        d_oe,
    output logic        breq, hlda, hit_n, hitm_n, apchk_n, pchk_n,
    input  logic [63:0] d_i,
    input  logic [7:0]  dp_i,
    input  logic [31:5] a_i,
    input  logic        ap_i,
    input  logic        brdy_n, ken_n, na_n, wbwt, boff_n, ahold, hold, eads_n, inv, ewbe_n, pen_n, buschk_n
);
    // ------------------------------------------------------------------
    // Core clock side: two requests in order
    logic [1:0] act, rt;                // request toggles
    logic tp, cp;                       // next free entry, oldest entry
    bus_req_t que [2];
    bus_req_t rq, r2;                   // the oldest request and the one after it
    logic [255:0] rl;                   // a writeback is always alone
    logic [2:0] btc, btb;               // beats: count seen, count sent
    logic dtc, dtb, stc, stb, mtc, mtb;
    logic [63:0] bd;
    logic [1:0] bqw;
    logic bnc, bwt, mpen;
    logic [31:0] maddr;
    logic [4:0] mtype;
    logic [31:5] spa;
    logic sinv;
    logic shit, shitm;
    logic [255:0] sline;
    assign bs.beat = btc != btb;
    assign bs.q = bqw; assign bs.data = bd; assign bs.nc = bnc; assign bs.wt = bwt;
    assign bs.done = dtc != dtb;
    assign bs.kind = que[cp].kind;
    assign bs.ready = !act[tp];
    assign bs.empty = act == 0;
    assign sn = '{stc != stb, spa, sinv};
    assign mchk = mtc != mtb;
    assign mchk_pen = mpen; assign mc_addr = maddr; assign mc_type = mtype;
    always_ff @(posedge cclk) begin
        if (bs.done) begin act[cp] <= 0; cp <= !cp; end
        if (bv && bs.ready) begin
            act[tp] <= 1; rt[tp] <= !rt[tp]; tp <= !tp; que[tp] <= bq;
            if (bq.op == BR_WB) rl <= bline;
        end
        btc <= btb; dtc <= dtb; stc <= stb; mtc <= mtb;
        if (sn.v) begin shit <= sr.hit; shitm <= sr.hitm; sline <= sr.line; end
        if (!crst_n) begin act <= 0; rt <= 0; tp <= 0; cp <= 0; btc <= 0; dtc <= 0; stc <= 0; mtc <= 0; shit <= 0; shitm <= 0; end
    end

    // ------------------------------------------------------------------
    // Bus clock side
    typedef enum logic [2:0] {T_I, T_1, T_2, T_DEAD, T_TURN} bst_t;
    bst_t st;
    logic hp;                           // entry of the oldest request
    logic [1:0] rs;                     // requests completed (toggles)
    logic pend, pend2;
    logic two;                          // the second request is on the bus too
    logic na1, na2;                     // NA# was on, one and two clocks ago or more
    logic snoop;                        // the cycle writes back a line hit by an inquire
    logic [1:0] n;                      // beats done
    logic burst, isrd, iswr, special, inta2;
    logic kval, kenl, wbl;              // KEN# and WB/WT# taken with NA#
    logic boffq, aholdq, boffqq, aholdqq, holdq, hitmq;
    logic wblk;                         // snoop writeback waiting
    logic [31:5] wpa;
    logic [255:0] wline;
    logic [1:0] sdly;                   // clocks since EADS#
    logic hitm;
    logic ldead;                        // LOCK# was on in the last clock
    logic ewait;                        // write posted while EWBE# is high
    logic pchk1, apchk1;
    logic [31:5] eadr;
    assign rq = que[hp]; assign r2 = que[!hp];
    assign pend = rt[hp] != rs[hp]; assign pend2 = rt[!hp] != rs[!hp];
    function automatic logic wrop(input bus_op_t op);
        wrop = op == BR_WRITE || op == BR_WB || op == BR_IOW || op == BR_SPEC;
    endfunction
    // Data sheet p. 47 and 48. Model 0 does not pipeline.
    // ASSUMPTION A23: an I/O read is never the first of a pair (TRM p. 5-96).
    logic pair;
    always_comb begin
        pair = 0;
        case (rq.op)
            BR_CODEFILL: pair = r2.op == BR_READ || r2.op == BR_FILL || r2.op == BR_IOR || r2.op == BR_CODE || r2.op == BR_CODEFILL;
            BR_CODE: pair = r2.op == BR_READ || r2.op == BR_FILL || r2.op == BR_IOR;
            BR_READ, BR_FILL: pair = r2.op == BR_CODE || r2.op == BR_CODEFILL;
            BR_WRITE, BR_IOW: pair = r2.op != BR_WB && r2.op != BR_INTA && r2.op != BR_SPEC;
            default: ;
        endcase
        if (rq.op == BR_CODEFILL && kenl && (r2.op == BR_CODE || r2.op == BR_CODEFILL)) pair = 0;
        if (MODEL == 0 || rq.lock || r2.lock) pair = 0;
    end
    logic whold;                        // EWBE# holds the next write off (TRM p. 5-62)
    logic wnow;                         // a write ends in this clock with EWBE# high
    assign special = !snoop && (rq.op == BR_SPEC || rq.op == BR_INTA);
    assign iswr = snoop || wrop(rq.op);
    assign isrd = !iswr;
    assign burst = snoop || rq.op == BR_WB || rq.op == BR_FILL || rq.op == BR_CODEFILL;
    assign ewbe_ok = !ewait;

    logic kn, wt;
    assign kn = kval ? kenl : ken_n;
    assign wt = kval ? wbl : !wbwt;
    logic lastb;                        // this BRDY# ends the cycle
    assign lastb = !burst || (iswr ? n == 3 : (n == 0 && kn) || n == 3);
    logic [1:0] order;
    assign order = snoop || rq.op == BR_WB ? n : rq.addr[4:3] ^ n;
    logic can;                          // a new cycle may start
    logic lkact;                        // inside a locked sequence
    assign can = boff_n && !hlda && !((hold || holdq) && !lkact);
    assign wnow = st == T_2 && !brdy_n && lastb && iswr && !special && ewbe_n;
    assign whold = ewait && ewbe_n;
    logic go1, go2, gosn;               // start the oldest request, the second one, a snoop writeback
    logic eads;                         // an inquire address is sampled
    logic quiet;                        // no inquire cycle can still ask for a writeback
    assign quiet = !wblk && !ahold && sdly == 0 && !eads;
    assign gosn = can && wblk && hitmq;
    assign go1 = can && pend && quiet && !(rq.lock && !lkact && ldead) && !(whold && wrop(rq.op) && rq.op != BR_SPEC);
    assign go2 = na2 && can && pend2 && pair && quiet && !two && !snoop && !((whold || wnow) && wrop(r2.op));
    logic [63:0] dout;
    assign dout = snoop ? wline[{n, 6'b0} +: 64] : rq.op == BR_WB ? rl[{n, 6'b0} +: 64] : rq.data;
    // TRM table 5-1: from two clocks after AHOLD or BOFF#, one after HLDA;
    // not in the clock after HOLD is negated (TRM sec. 5.2.20).
    assign eads = !eads_n && !hitm && sdly == 0 && ((ahold && aholdq && aholdqq) || (!boffq && !boffqq) || (hlda && holdq));
    logic mc;
    logic perr;
    assign mc = st == T_2 && !brdy_n && boff_n && (!buschk_n || (isrd && perr && !pen_n));
    always_comb begin
        perr = 0;
        // A burst has all bytes, whatever BE# says (TRM p. 5-56).
        for (int i = 0; i < 8; i++) if ((rq.be[i] || (burst && !(n == 0 && kn))) && dp_i[i] != ^d_i[8*i +: 8]) perr = 1;
    end

    // Interrupt acknowledge: a locked pair, BE4# then BE0# (TRM table 5-13)
    task automatic drive(input logic sw, input bus_req_t q);
        a_o <= sw ? {wpa, 2'b0} : q.op == BR_INTA ? 29'b0 : q.addr[31:3];
        be_n <= sw || q.op == BR_CODEFILL || q.op == BR_CODE || q.op == BR_WB ? 8'h00 : q.op == BR_INTA ? (inta2 ? 8'hfe : 8'hef) : ~q.be;
        cache_n <= !(sw || q.op == BR_WB || q.op == BR_FILL || q.op == BR_CODEFILL);
        mio <= sw || !(q.op == BR_IOR || q.op == BR_IOW || q.op == BR_INTA || q.op == BR_SPEC);
        dc <= sw || !(q.op == BR_CODE || q.op == BR_CODEFILL || q.op == BR_INTA || q.op == BR_SPEC);
        wr <= sw || q.op == BR_WRITE || q.op == BR_WB || q.op == BR_IOW || q.op == BR_SPEC;
        lock_n <= sw ? !lkact : !(q.lock || q.op == BR_INTA);      // LOCK# stays on between locked cycles
        scyc <= !sw && q.lock && q.split;
        pcd <= !sw && q.pcd; pwt <= !sw && q.pwt;
    endtask
    // The writeback of a snooped line goes first, also under AHOLD and
    // between two locked cycles (TRM sec. 5.2.35).
    task automatic startcycle;
        if (gosn) begin st <= T_1; snoop <= 1; ads_n <= 0; drive(1, rq); end
        else if (go1) begin
            st <= T_1; snoop <= 0; ads_n <= 0; drive(0, rq);
            if (rq.lock || rq.op == BR_INTA) lkact <= 1;
        end
    endtask
    task automatic sampna;
        if (!na_n && !kval && !two && boff_n) begin kval <= 1; kenl <= ken_n; wbl <= !wbwt; na1 <= 1; end
        na2 <= na1;
    endtask
    // The pins of the oldest cycle, which the second one may have replaced
    struct packed {logic [31:3] a; logic mio, dc, wr;} cur, prev;
    always_ff @(posedge clk) if (!two) prev <= '{a_o, mio, dc, wr};
    assign cur = two ? prev : '{a_o, mio, dc, wr};
    always_ff @(posedge clk) begin
        boffq <= boff_n; aholdq <= ahold; holdq <= hold; hitmq <= hitm;
        boffqq <= boffq; aholdqq <= aholdq;
        ads_n <= 1;
        ldead <= !lock_n;
        pchk_n <= !pchk1; pchk1 <= 0;
        apchk_n <= !apchk1; apchk1 <= 0;
        if (ewait && !ewbe_n) ewait <= 0;
        // Inquire cycles: HIT# and HITM# change two clocks after EADS#.
        if (eads) begin
            spa <= a_i; sinv <= inv; stb <= !stb; eadr <= a_i;
            apchk1 <= ap_i != ^a_i;
            sdly <= 1;
        end else if (sdly == 1) begin
            sdly <= 0;
            // The core may register its answer with this very edge.
            hit_n <= !(sn.v ? sr.hit : shit); hitm <= sn.v ? sr.hitm : shitm;
            if (sn.v ? sr.hitm : shitm) begin wblk <= 1; wpa <= eadr; wline <= sn.v ? sr.line : sline; end
        end
        case (st)
            T_I: begin
                d_oe <= 0; n <= 0; kval <= 0;
                if (!lkact) lock_n <= 1;
                startcycle;
            end
            T_1: begin
                st <= T_2; d_oe <= iswr; d_o <= dout;
            end
            T_2: begin
                // The next ADS# follows two clocks after NA# (TRM p. 5-96).
                // ASSUMPTION A24: NA# is ignored while two cycles are under way.
                sampna;
                if (go2) begin
                    two <= 1; ads_n <= 0; drive(0, r2);
                end
                if (!brdy_n && boff_n) begin               // BOFF# overrides BRDY#
                    if (isrd) pchk1 <= perr;
                    n <= n + 2'd1;
                    d_o <= snoop ? wline[{n + 2'd1, 6'b0} +: 64] : rl[{n + 2'd1, 6'b0} +: 64];
                    if (!snoop && !(rq.op == BR_INTA && !inta2)) begin
                        bd <= d_i; bqw <= rq.op == BR_IOR || rq.op == BR_INTA ? 2'd0 : order; bnc <= !burst || kn; bwt <= wt;
                        if (isrd) btb <= btb + 3'd1;
                    end
                    if (!kval) begin kval <= 1; kenl <= ken_n; wbl <= !wbwt; end
                    if (lastb) begin
                        st <= T_DEAD; d_oe <= 0; na1 <= 0; na2 <= 0; two <= 0; n <= 0; kval <= 0;
                        // The second cycle goes on at once, after a dead clock if the data bus turns around.
                        if (two) begin
                            st <= iswr && !wrop(r2.op) ? T_TURN : T_2;
                            if (wrop(r2.op)) begin d_oe <= 1; d_o <= r2.data; end
                        end else if (go2) st <= T_1;
                        if (wnow) ewait <= 1;
                        if (snoop) begin
                            wblk <= 0; hitm <= 0;
                            // The same line waited in the writeback buffer: it is in memory now.
                            if (pend && rq.op == BR_WB && rq.addr[31:5] == wpa) begin rs[hp] <= !rs[hp]; hp <= !hp; dtb <= !dtb; end
                        end
                        else if (rq.op == BR_INTA && !inta2) inta2 <= 1;
                        else begin
                            rs[hp] <= !rs[hp]; hp <= !hp; dtb <= !dtb; inta2 <= 0;
                            if (!rq.lock || rq.last || rq.op == BR_INTA) begin lkact <= 0; lock_n <= 1; end
                        end
                    end
                end
            end
            T_TURN: begin st <= T_2; sampna; end
            default: st <= T_I;
        endcase
        if (mc) begin
            mtb <= !mtb; maddr <= {cur.a, 3'b0}; mtype <= {!lock_n, cur.mio, cur.dc, cur.wr, 1'b1};
            mpen <= 1;
        end
        // The dead clock may already carry the next address strobe.
        if (st == T_DEAD) begin
            st <= T_I; n <= 0; kval <= 0;
            startcycle;
        end
        // BOFF# aborts the cycle; it runs again from the start.
        if (!boff_n) begin
            if (st == T_1 || st == T_2 || st == T_TURN) begin st <= T_I; inta2 <= inta2; end
            n <= 0; kval <= 0; d_oe <= 0; ads_n <= 1; two <= 0; na1 <= 0; na2 <= 0;
        end
        // HOLD: released after the current cycle, never inside a locked sequence
        hlda <= holdq && !lkact && (hlda || ((st == T_I || st == T_DEAD) && ads_n));
        breq <= ((pend || wblk) && (st == T_I || st == T_DEAD)) || (st == T_2 && go2);
        if (rst) begin
            st <= T_I; rs <= 0; hp <= 0; two <= 0; na1 <= 0; na2 <= 0; n <= 0; d_oe <= 0; snoop <= 0; inta2 <= 0; kval <= 0; lkact <= 0; wblk <= 0; hitm <= 0; hit_n <= 1; sdly <= 0;
            ldead <= 0; ewait <= 0; hlda <= hold; btb <= 0; dtb <= 0; stb <= 0; mtb <= 0; ads_n <= 1; pchk1 <= 0; apchk1 <= 0;
            lock_n <= 1; cache_n <= 1; be_n <= 8'hff; dc <= 0; mio <= 0; wr <= 0; scyc <= 0; pcd <= 0; pwt <= 0; a_o <= '0; breq <= 1;    // TRM table 5-16
        end
    end
    assign hitm_n = !hitm;
    assign c_oe = boffq && !hlda;
    assign a_oe = c_oe && !aholdq && !rst;
    assign ap_o = ^a_o[31:5];
    always_comb for (int i = 0; i < 8; i++) dp_o[i] = ^d_o[8*i +: 8];
endmodule
