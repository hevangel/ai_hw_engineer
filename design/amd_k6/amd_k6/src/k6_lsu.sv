// Data side of the load and the store unit: translation, store queue, access to
// the data cache, and stores on their way from commitment to the cache.
//
// Stage 1 computes an address and looks it up in the TLB, stage 2 accesses cache
// and store queue. What misses goes to the memory control, but only when
// nothing older can fault, branch or write any more.
//
// Limits, rights and alignment are checked in stage 1. A locked load goes twice over
// its operand: first both parts are translated and leave the caches, then they are
// read on the bus. Segment MS is not memory: see the specification, "Microcode".
module k6_lsu
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
) (
    input  logic               clk, rst_n, kill,
    input  bist_t              t_port,         // self-test of the data TLB
    output logic               t_bad,
    // A wrong branch discards the younger operations
    input  logic               kl2, klm, ks2,  // the load, the parked load, the store in stage 2
    input  logic               sq_drop, sq_open,
    input  logic [2:0]         sq_n,           // so many of the youngest stores of the queue
    // Mode
    input  logic               pg, wp, user, cd, nw, ac,
    input  logic               a20m,           // clear bit 20 of addresses
    input  seg_t [15:0]        seg,
    // Stage 1
    input  logic               lu1_go, su1_go,
    input  logic [37:0]        lu1_op, su1_op,
    input  logic [31:0]        lu1_ea, su1_ea,
    output acc_t [1:0]         acc,            // for breakpoints
    // Stage 2 of the load unit
    input  logic               lu2_v, lu2_wait, lu2_safe,
    input  logic [2:0]         lu2_skip,
    output logic               lu2_done, lu2_fault, lu2_park,
    output logic [63:0]        lu2_data,       // or the address of a page fault
    output logic [5:0]         lu2_code,
    // The load that missed
    input  logic               lm_safe,
    output logic               lm_done,
    output logic [63:0]        lm_data,
    // Stage 2 of the store unit
    input  logic               su2_v, su2_ready, su2_older, su2_safe,
    input  logic [63:0]        su2_data,
    input  logic               su2_none,       // an x87 store that an unmasked exception prevents
    output logic               su2_done, su2_fault,
    output logic [31:0]        su2_info,
    output logic [5:0]         su2_code,
    // Commitment
    input  logic               st_go,
    output logic               st_adv,
    output logic [28:0]        st_a,
    output logic               idle,           // no store in the queue or on its way
    output logic               c2_v,
    output logic [28:0]        c2_a,
    // Data cache
    output logic [28:0]        d_la,
    input  logic               d_hit,
    input  logic [63:0]        d_data,
    input  mesi_t              s_state,
    output logic               s_we,
    output logic [7:0]         s_be,
    output logic [63:0]        s_data,
    output mesi_t              s_new,
    // Memory control
    input  logic               d_lock, d_rd,
    input  logic               ordered,        // no write is on its way
    output logic               s_req, s_pcd, s_pwt, s_nofill, s_ms, s_last,
    input  logic               s_done, s_wb, s_denied,
    output logic               l_req,
    output logic [28:0]        l_a,
    output logic [7:0]         l_be,
    output logic               l_pcd, l_pwt, l_ms,
    output logic               l_lock, l_flush, // with LOCK#; the line only leaves the caches
    output logic               l_split, l_half, // operand in two parts; this is not the last
    output logic               l_alone,         // a locked read is here: no prefetch may bring its line back
    input  logic               l_v,
    input  logic [63:0]        l_data,
    input  logic               fill_v,
    input  logic [26:0]        fill_a,
    output logic               w_req, w_wr, w_user,
    output logic [19:0]        w_la,
    input  logic               w_done, w_fault,
    input  logic [2:0]         w_code,
    input  tlbe_t              w_ent,
    input  logic               w_glob, tlb_keep,  // K6-2: a global page; the global pages stay
    // K6-2: a line that PREFETCH asks for; a write to an exclusive or modified line may go on
    output logic               pf_req,
    output logic [28:0]        pf_a,
    output logic               pf_pcd, pf_pwt,
    input  logic               pf_ready,
    input  logic               ordered_c,
    // TLB
    output logic               tia_v,
    output logic [19:0]        tia_la,
    input  logic               tlb_flush, tlb_inv,
    input  logic [19:0]        tlb_la
);
    // Bytes of an operand within two quadwords
    function automatic logic [15:0] bytes(logic [1:0] sz, logic [2:0] off);
        logic [15:0] m;
        unique case (sz)
            2'd0: m = 16'h0001;
            2'd1: m = 16'h0003;
            2'd2: m = 16'h000f;
            2'd3: m = 16'h00ff;
        endcase
        return m << off;
    endfunction
    function automatic logic allowed(tlbe_t t, logic store, logic u);
        return (!u || t.u) && (!store || (t.d && (t.w || (!u && !wp))));
    endfunction
    // Kind of a fault of an access at `a`, before translation
    function automatic logic writes(logic [3:0] t);
        return t inside {M_LDST, M_LDSTL, M_CDAF};
    endfunction
    typedef struct packed {
        logic       bad;
        logic [2:0] kind;
    } chk_t;
    function automatic logic [3:0] number(logic [3:0] s, logic hi);   // TS holds two tables
        return s == TS && hi ? 4'd9 : s;
    endfunction
    // ASSUMPTION: with a limit of 4 Gbytes an operand may wrap around
    function automatic chk_t check(seg_t s, logic [3:0] n, logic [31:0] a, logic [1:0] sz, logic rd, store, code, raw);
        logic [32:0] e;
        logic        in;
        e  = {1'b0, a} + (code ? 33'd0 : (33'd1 << sz) - 33'd1);
        in = s.down ? a > s.limit && e <= (s.big ? 33'h0_ffff_ffff : 33'h0_0000_ffff) :
            s.limit == 32'hffff_ffff || e <= {1'b0, s.limit};
        check.bad  = !in || (!code && (!s.v || (rd && !s.r) || (store && !s.w)));
        case (n)
            SS:       check.kind = F_STK;
            HS:       check.kind = code ? F_SEG : F_STK;    // the stack of an inner level, or new code
            TSS:      check.kind = F_TSS;
            TS, 4'd9: check.kind = F_TAB;
            default:  check.kind = F_SEG;
        endcase
        if (!check.bad && !code && !raw && ac && n < HS && (32'(a[2:0]) & ((32'd1 << sz) - 32'd1)) != 32'd0) check = {1'b1, F_ALIGN};
    endfunction

    // ---- Translation ----
    logic [31:0] lla, sla;                     // linear addresses in stage 2
    logic [15:0] lbm, sbm;
    logic        lwr, sst, sput_v;             // checks for writing; translates; writes
    logic        lms, sms, lusr, susr, lread;  // segment MS; checked as user; second pass of a locked load
    logic        lpre, lxlt;                   // PRE, XLT
    logic        llk, lcf, tia;                // LDSTL or CDAF; CDAF; TIA
    chk_t        lbad, sbad, lchk, schk;
    logic [31:0] lofs, sofs;
    logic        lpart, l_ok, s_ok0, s_ok1;
    tlbe_t       lt, st0, st1;
    logic [31:0] ll, sl, lcur, scur;           // addresses that are translated now
    logic [1:0]  thit;
    tlbe_t [1:0] tent;
    logic        l_new, s_new_a, l_next;     // l_next: the second quadword of the load
    logic        lcross, scross, spage;        // crosses a quadword, a page
    logic [3:0]  lseg, sseg;
    assign lseg   = number(lu1_op[29:26], lu1_ea[31]);
    assign sseg   = number(su1_op[29:26], su1_ea[31]);
    assign lofs   = {lu1_ea[31] && lseg != 4'd9, lu1_ea[30:0]};
    assign sofs   = {su1_ea[31] && sseg != 4'd9, su1_ea[30:0]};
    assign ll     = seg[lseg].base + lofs;
    assign sl     = seg[sseg].base + sofs;
    assign lchk   = check(seg[lseg], lseg, lofs, lu1_op[23:22], 1'b1, writes(lu1_op[35:32]), 1'b0, is_raw(lu1_op));
    assign schk   = su1_op[35:32] == M_TIA ? '0 : check(seg[sseg], sseg, sofs, su1_op[23:22], 1'b0, 1'b1, su1_op[35:32] == M_CIA, is_raw(su1_op));
    assign lcross = lbm[15:8] != 8'd0;
    assign scross = sbm[15:8] != 8'd0;
    assign spage  = scross && sla[11:3] == 9'h1ff;
    assign lcur   = lpart ? {lla[31:3] + 29'd1, 3'd0} : lla;
    assign scur   = s_ok0 ? {sla[31:3] + 29'd1, 3'd0} : sla;
    assign l_new  = lu2_v && !l_ok && !lbad.bad;
    assign s_new_a = su2_v && sst && !sbad.bad && (!s_ok0 || (spage && !s_ok1));

    // ASSUMPTION: breakpoints watch the segments of the program, the stack of an inner level, and I/O
    function automatic acc_t watched(logic on, logic [3:0] n, logic [31:0] a, ofs, logic [1:0] sz);
        return n == MS ? '{on && ofs[31:28] == 4'd1, 1'b1, {16'd0, ofs[15:0]}, sz} : '{on && n <= HS, 1'b0, a, sz};
    endfunction
    assign acc[0] = watched(lu1_go && !(lu1_op[35:32] inside {M_CDAF, M_PRE, M_XLT}), lseg, ll, lofs, lu1_op[23:22]);
    assign acc[1] = watched(su1_go && !(su1_op[35:32] inside {M_LEA, M_CDA, M_CIA, M_TIA}), sseg, sl, sofs, su1_op[23:22]);

    logic [1:0][19:0] tla;
    tlbe_t [1:0]      now;
    logic [1:0]       good;
    assign tla = {su1_go ? sl[31:12] : scur[31:12], lu1_go ? ll[31:12] : lcur[31:12]};
    k6_tlb #(.SETS(64), .WAYS(2), .PORTS(2), .SEL(6), .GLOBAL(GEN == 2)) dtlb (.t(t_port), .t_bad, .clk, .rst_n, .use_v({su1_go || s_new_a, lu1_go || l_new} & good),
        .la(tla), .hit(thit), .ent(tent), .fill_v(w_done && !w_fault), .fill_la(w_la), .fill_ent(w_ent), .fill_g(w_glob), .keep(tlb_keep),
        .flush(tlb_flush), .inv_v(tlb_inv), .inv_la(tlb_la));
    always_comb begin
        logic [1:0] plain;                       // not translated
        plain[0] = !pg || (lu1_go ? lseg == MS : lms);
        plain[1] = !pg || (su1_go ? sseg == MS : sms);
        now[0]  = !plain[0] ? tent[0] : {1'b0, tla[0], 5'b11100};
        now[1]  = !plain[1] ? tent[1] : {1'b0, tla[1], 5'b11100};
        if (a20m) begin
            if (!(lu1_go ? lseg == MS : lms)) now[0].pfn[8] = 1'b0;
            if (!(su1_go ? sseg == MS : sms)) now[1].pfn[8] = 1'b0;
        end
        good[0] = plain[0] || (thit[0] && allowed(tent[0], lu1_go ? writes(lu1_op[35:32]) : lwr, lu1_go ? user && lseg < HS : lusr));
        good[1] = plain[1] || (thit[1] && allowed(tent[1], 1'b1, su1_go ? user && sseg < HS : susr));
    end
    logic         l_again;                      // a locked read: the lines are out of the caches, now from the bus
    always_ff @(posedge clk) begin
        if (lu1_go) begin
            lla <= ll;
            lbm <= bytes(lu1_op[23:22], ll[2:0]);
            lwr <= writes(lu1_op[35:32]);
            lms <= lseg == MS;
            lusr <= user && lseg < HS;
            llk <= lu1_op[35:32] inside {M_LDSTL, M_CDAF};
            lcf <= lu1_op[35:32] == M_CDAF;
            lpre <= GEN != 0 && lu1_op[35:32] == M_PRE;
            lxlt <= GEN != 0 && lu1_op[35:32] == M_XLT;
            lbad <= lchk;
        end
        if (su1_go) begin
            sla <= sl;
            sbm <= bytes(su1_op[23:22], sl[2:0]);
            sst <= !(su1_op[35:32] inside {M_LEA, M_CIA, M_TIA});
            tia <= su1_op[35:32] == M_TIA;
            sput_v <= su1_op[35:32] != M_CDA;
            sms <= sseg == MS;
            susr <= user && sseg < HS;
            sbad <= schk;
        end
        if (lu1_go || l_new) begin
            lt   <= now[0];
            l_ok <= good[0] && !(lu1_go && lchk.bad);
        end
        if (l_next) l_ok <= l_ok && lla[11:3] != 9'h1ff;
        if (l_again) l_ok <= l_ok && !(lpart && lla[11:3] == 9'h1ff);
        if (su1_go) begin
            st0   <= now[1];
            s_ok0 <= good[1] && !schk.bad;
            s_ok1 <= 1'b0;
        end else if (s_new_a) begin
            if (!s_ok0) begin
                st0   <= now[1];
                s_ok0 <= good[1];
            end else begin
                st1   <= now[1];
                s_ok1 <= good[1];
            end
        end
    end

    // One of the two is the oldest that has not finished, so only one can ask
    logic lwalk, swalk, lflt, sflt, sgone;
    assign lwalk = l_new && !lu2_wait && lu2_safe && !good[0];
    assign swalk = s_new_a && su2_safe && !good[1];
    assign w_req = lwalk || swalk;
    assign w_wr  = lwalk ? lwr : 1'b1;
    assign w_la  = lwalk ? lcur[31:12] : scur[31:12];
    assign lflt  = l_new && !lu2_wait && lu2_safe && w_done && w_fault;
    assign sflt  = s_new_a && su2_safe && w_done && w_fault;
    assign w_user   = lwalk ? lusr : susr;
    assign lu2_code = lbad.bad ? {lbad.kind, 3'd0} : {F_PAGE, w_code};
    assign su2_code = sbad.bad ? {sbad.kind, 3'd0} : {F_PAGE, w_code};

    // ---- Store unit, stage 2: entries for the queue ----
    logic         spart, full, empty, sput;
    logic [127:0] sshift;
    tlbe_t        sthis;
    assign sshift = {64'd0, su2_data} << {sla[2:0], 3'b000};
    assign sthis  = spart && spage ? st1 : st0;
    assign sput   = su2_v && sst && sput_v && !su2_none && !sbad.bad && su2_ready && s_ok0 && (!spage || s_ok1) && !full && !kill;
    // CDA and CIA only check
    assign sgone     = su2_v && (!sput_v || (su2_none && su2_ready)) && s_ok0 && (!spage || s_ok1);
    assign su2_done  = (sput && (spart || !scross)) || sflt || (su2_v && (sbad.bad || sgone || tia_v || (!sst && !tia)));
    assign tia_v     = su2_v && tia && su2_safe;
    assign tia_la    = sla[31:12];
    assign su2_fault = sflt || (su2_v && sbad.bad);
    assign su2_info  = scur;
    always_ff @(posedge clk)
        if (su1_go || kill || !rst_n) spart <= 1'b0;
        else if (sput) spart <= !spart && scross;

    logic         any, all, c2_done, c2_pcd, c2_pwt;
    logic [63:0]  qdata;
    logic [7:0]   lbe;
    // (the handshake of a discarded operation may run its course; only what it leaves behind matters)
    k6_storeq sq (.clk, .rst_n, .kill, .drop(sq_drop), .drop_open(sq_open), .drop_n(sq_n), .put(sput && !ks2), .put_last(spart || !scross),
        .put_a({sthis.pfn, sla[11:3] + 9'(spart)}), .put_be(spart ? sbm[15:8] : sbm[7:0]),
        .put_data(spart ? sshift[127:64] : sshift[63:0]), .put_pcd(pg && sthis.pcd), .put_pwt(pg && sthis.pwt), .put_ms(sms),
        .full, .empty, .st_go, .st_adv, .front_a(st_a), .c2_v, .c2_a, .c2_be(s_be), .c2_data(s_data), .c2_pcd, .c2_pwt, .c2_ms(s_ms), .c2_last(s_last),
        .c2_done, .l_a(d_la), .l_be(lbe), .l_skip(lu2_skip), .l_open(spart && !su2_older), .l_any(any), .l_all(all),
        .l_data(qdata));
    assign idle = empty && !c2_v;

    // ---- Load unit, stage 2 ----
    logic         lhold, lgot, lmiss, lbus;    // lbus: does not look into the cache
    logic         mv, mpark, moff_v;           // a load that missed; it has left stage 2
    logic [28:0]  ma;
    logic [2:0]   moff;
    logic         mpcd, mpwt;
    logic [63:0]  lq, low;
    logic [8:0]   sq0, sq1;
    assign d_la  = {lt.pfn, lcur[11:3]};
    assign lbe   = lpart ? lbm[15:8] : lbm[7:0];
    assign sq0   = sla[11:3];
    assign sq1   = sla[11:3] + 9'd1;
    always_comb begin
        // Older stores: without an address, or in stage 2 and perhaps for the same
        // quadword, or in the queue with only some of the bytes
        lhold = !l_ok || lu2_wait || (su2_v && su2_older && (lcur[11:3] == sq0 || (scross && lcur[11:3] == sq1))) ||
            (any && !all && !lbus) || (lbus && (!lu2_safe || c2_v || !ordered));
        if (mv && !mpark) begin                  // waits here: an operand in two quadwords
            lq   = l_data;
            lgot = l_v;
        end else begin
            lq   = any ? qdata : d_data;
            lgot = lu2_v && !lhold && !lbus && !lpre && !lxlt && (any || (d_hit && !d_rd));
        end
        lmiss = lu2_v && !lhold && (lbus || (!any && !d_hit && !(fill_v && fill_a == d_la[28:2]))) && !mv && !lpre && !lxlt;
        l_next    = lgot && lcross && !lpart;
        l_again   = lgot && llk && !lread && !lcf && (lpart || !lcross);
        lu2_done  = (lgot && (lpart || !lcross) && !l_again) || lflt || (lu2_v && lbad.bad);
        lu2_fault = lflt || (lu2_v && lbad.bad);
        // K6-2: PREFETCH and the translation for PFIR. They never fault.
        // ASSUMPTION A217 of the K6-2: a line that is not here is asked for when nothing older can call the instruction back
        pf_req = lu2_v && lpre && l_ok && !d_hit && !d_rd && lu2_safe;
        if (lpre || lxlt) begin
            lu2_fault = 1'b0;
            if (lu2_v && l_ok && (lxlt || (d_hit && !d_rd) || (pf_req && pf_ready))) lu2_done = 1'b1;
        end
        lu2_park  = lmiss && !lcross && !lbus;
        lu2_data  = lpart ? low | (lq << {4'd8 - {1'b0, lla[2:0]}, 3'b000}) : lq >> {lla[2:0], 3'b000};
        if (lflt) lu2_data = {32'd0, lcur};
        if (lxlt) lu2_data = {32'd0, lt.pfn, 11'd0, l_ok};
    end
    assign {pf_a, pf_pcd, pf_pwt} = {d_la, pg && lt.pcd, pg && lt.pwt};
    assign lm_done = mv && mpark && l_v;
    assign lm_data = l_data >> {moff, 3'b000};
    // ASSUMPTION: a read goes to the bus only when nothing older can call it back or
    // still has to write: the memory control takes a waiting store first. Only KEN#
    // tells whether the address is a device.
    assign l_req = mv && (mpark ? lm_safe : lu2_safe);
    assign {l_a, l_pcd, l_pwt} = {ma, mpcd, mpwt};
    assign lbus    = llk || lms;
    assign l_ms    = lms && !mpark;
    assign l_lock  = llk && !mpark;
    assign l_flush = l_lock && !lread;
    assign l_alone = llk && lu2_v;
    assign l_split = lcross;
    assign l_half  = lcross && !lpart;
    always_ff @(posedge clk) begin
        if (lu1_go || l_again || !rst_n) lpart <= 1'b0;
        else if (l_next) lpart <= 1'b1;
        if (lu1_go || !rst_n) lread <= 1'b0;
        else if (l_again) lread <= 1'b1;
        if (l_next) low <= lq >> {lla[2:0], 3'b000};
        if (lmiss) begin
            ma    <= d_la;
            l_be  <= lbe;
            moff  <= lla[2:0];
            mpark <= !lcross && !lbus;
            mpcd  <= pg && lt.pcd;
            mpwt  <= pg && lt.pwt;
        end
        mv <= rst_n && !kill && ((lmiss && !kl2) || (mv && !l_v && !(mpark ? klm : kl2)));
    end

    // ---- Second stage of store commitment ----
    logic nofill;
    always_comb begin
        s_we    = 1'b0;
        s_new   = MOD;
        c2_done = 1'b0;
        s_req   = 1'b0;
        if (c2_v) begin
            if (s_ms) begin
                s_req   = 1'b1;
                c2_done = s_done;
            end else if (s_state == EXC || s_state == MOD || (s_state == SHR && cd && nw)) begin
                s_we    = !d_lock && ordered_c;
                c2_done = s_we;
                if (s_state == SHR) s_new = SHR;
            end else begin
                s_req   = 1'b1;
                c2_done = s_done;
                s_we    = s_done && s_state == SHR;
                s_new   = s_wb ? EXC : SHR;
            end
        end
    end
    assign {s_pcd, s_pwt, s_nofill} = {c2_pcd, c2_pwt, nofill};
    always_ff @(posedge clk) nofill <= rst_n && !c2_done && c2_v && (nofill || s_denied);
endmodule
