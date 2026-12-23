// Bus interface unit: the Pentium-compatible 64-bit bus of the K5 (TRM
// 18524C ch. 5) in the CLK domain, and the handshake with the core clock.
// The two clocks come from one PLL, so their edges are related; toggles
// carry events across. NA# only validates KEN# and WB/WT# (TRM table 5-1).
module k5_biu
    import k5_pkg::*;
(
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
    // Core clock side: one request at a time
    logic act, rt;                      // request toggle
    bus_req_t rq;
    logic [255:0] rl;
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
    assign sn = '{stc != stb, spa, sinv};
    assign mchk = mtc != mtb;
    assign mchk_pen = mpen; assign mc_addr = maddr; assign mc_type = mtype;
    always_ff @(posedge cclk) begin
        if (bv && !act) begin act <= 1; rt <= !rt; rq <= bq; rl <= bline; end
        if (bs.done) act <= 0;
        btc <= btb; dtc <= dtb; stc <= stb; mtc <= mtb;
        if (sn.v) begin shit <= sr.hit; shitm <= sr.hitm; sline <= sr.line; end
        if (!crst_n) begin act <= 0; rt <= 0; btc <= 0; dtc <= 0; stc <= 0; mtc <= 0; shit <= 0; shitm <= 0; end
    end

    // ------------------------------------------------------------------
    // Bus clock side
    typedef enum logic [2:0] {T_I, T_1, T_2, T_DEAD} bst_t;
    bst_t st;
    logic rs;                           // requests completed (toggle)
    logic pend;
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
    assign pend = rt != rs;
    assign special = rq.op == BR_SPEC || rq.op == BR_INTA;
    assign iswr = snoop || rq.op == BR_WRITE || rq.op == BR_WB || rq.op == BR_IOW || rq.op == BR_SPEC;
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
    logic [63:0] dout;
    assign dout = snoop ? wline[{n, 6'b0} +: 64] : rq.op == BR_WB ? rl[{n, 6'b0} +: 64] : rq.data;
    logic eads;
    // TRM table 5-1: from two clocks after AHOLD or BOFF#, one after HLDA;
    // not in the clock after HOLD is negated (TRM sec. 5.2.20).
    assign eads = !eads_n && !hitm && sdly == 0 && ((ahold && aholdq && aholdqq) || (!boffq && !boffqq) || (hlda && holdq));
    logic mc;
    logic perr;
    assign mc = st == T_2 && !brdy_n && boff_n && (!buschk_n || (isrd && perr && !pen_n));
    always_comb begin
        perr = 0;
        // A burst has all bytes, whatever BE# says (TRM p. 5-56).
        for (int i = 0; i < 8; i++) if ((!be_n[i] || (burst && !(n == 0 && kn))) && dp_i[i] != ^d_i[8*i +: 8]) perr = 1;
    end

    // Interrupt acknowledge: a locked pair, BE4# then BE0# (TRM table 5-13)
    task automatic drive(input logic sw);
        a_o <= sw ? {wpa, 2'b0} : rq.op == BR_INTA ? 29'b0 : rq.addr[31:3];
        be_n <= sw || rq.op == BR_CODEFILL || rq.op == BR_CODE || rq.op == BR_WB ? 8'h00 : rq.op == BR_INTA ? (inta2 ? 8'hfe : 8'hef) : ~rq.be;
        cache_n <= !(sw || rq.op == BR_WB || rq.op == BR_FILL || rq.op == BR_CODEFILL);
        mio <= sw || !(rq.op == BR_IOR || rq.op == BR_IOW || rq.op == BR_INTA || rq.op == BR_SPEC);
        dc <= sw || !(rq.op == BR_CODE || rq.op == BR_CODEFILL || rq.op == BR_INTA || rq.op == BR_SPEC);
        wr <= sw || rq.op == BR_WRITE || rq.op == BR_WB || rq.op == BR_IOW || rq.op == BR_SPEC;
        lock_n <= sw ? !lkact : !(rq.lock || rq.op == BR_INTA);      // LOCK# stays on between locked cycles
        scyc <= !sw && rq.lock && rq.split;
        pcd <= !sw && rq.pcd; pwt <= !sw && rq.pwt;
    endtask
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
                // The writeback of a snooped line goes first, also under
                // AHOLD and between two locked cycles (TRM sec. 5.2.35).
                if (can && wblk && hitmq) begin st <= T_1; snoop <= 1; ads_n <= 0; drive(1); end
                else if (can && pend && !wblk && !ahold && sdly == 0 && !eads && !(rq.lock && !lkact && ldead)) begin
                    st <= T_1; snoop <= 0; ads_n <= 0; drive(0);
                    if (rq.lock || rq.op == BR_INTA) lkact <= 1;
                end
            end
            T_1: begin
                st <= T_2; d_oe <= iswr; d_o <= dout;
            end
            T_2: begin
                if (!na_n && !kval && boff_n) begin kval <= 1; kenl <= ken_n; wbl <= !wbwt; end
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
                        st <= T_DEAD; d_oe <= 0;
                        if (iswr && !special && ewbe_n && mio) ewait <= 1;
                        if (snoop) begin
                            wblk <= 0; hitm <= 0;
                            // The same line waited in the writeback buffer: it is in memory now.
                            if (pend && rq.op == BR_WB && rq.addr[31:5] == wpa) begin rs <= !rs; dtb <= !dtb; end
                        end
                        else if (rq.op == BR_INTA && !inta2) inta2 <= 1;
                        else begin
                            rs <= !rs; dtb <= !dtb; inta2 <= 0;
                            if (!rq.lock || rq.last || rq.op == BR_INTA) begin lkact <= 0; lock_n <= 1; end
                        end
                    end
                end
            end
            default: st <= T_I;
        endcase
        if (mc) begin
            mtb <= !mtb; maddr <= {a_o, 3'b0}; mtype <= {!lock_n, mio, dc, wr, 1'b1};
            mpen <= 1;
        end
        // The dead clock may already carry the next address strobe.
        if (st == T_DEAD) begin
            st <= T_I; n <= 0; kval <= 0;
            if (can && wblk && hitmq) begin st <= T_1; snoop <= 1; ads_n <= 0; drive(1); end
            else if (can && pend && !wblk && !ahold && sdly == 0 && !eads && !(rq.lock && !lkact && ldead)) begin
                st <= T_1; snoop <= 0; ads_n <= 0; drive(0);
                if (rq.lock || rq.op == BR_INTA) lkact <= 1;
            end
        end
        // BOFF# aborts the cycle; it runs again from the start.
        if (!boff_n) begin
            if (st == T_1 || st == T_2) begin st <= T_I; inta2 <= inta2; end
            n <= 0; kval <= 0; d_oe <= 0; ads_n <= 1;
        end
        // HOLD: released after the current cycle, never inside a locked sequence
        hlda <= holdq && !lkact && (hlda || ((st == T_I || st == T_DEAD) && ads_n));
        breq <= (pend || wblk) && (st == T_I || st == T_DEAD);
        if (rst) begin
            st <= T_I; rs <= 0; n <= 0; d_oe <= 0; snoop <= 0; inta2 <= 0; kval <= 0; lkact <= 0; wblk <= 0; hitm <= 0; hit_n <= 1; sdly <= 0;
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
