// Fetch stage (TRM 18524C sec. 2.1, 2.2.1, 2.3.1): 16-Kbyte instruction
// cache with linear tags and five predecode bits per byte, two-line prefetch
// cache in which predecoding takes place, and branch prediction with one
// entry for every 16 bytes that names the next fetch block.
//
// Predecode bits {start, end, opcode, map}. A byte that is no opcode has
// map = 01 once it is predecoded, so 0 marks bytes not yet looked at.
module k5_fetch
    import k5_pkg::*;
#(parameter int MODEL = 1) (
    input  logic        clk, rst_n,
    input  logic        flush,
    input  logic [31:0] flush_la,
    input  logic        d,              // CS.D
    input  logic        user, a20m,
    input  logic        dbp, dic,       // HWCR: no prediction, no cache
    input  bpu_t        bp,
    // To the byte queue
    output logic [4:0]  f_n,
    output logic [15:0][7:0] f_b,
    output logic [15:0][4:0] f_p,
    output logic        f_pt,
    output logic [31:0] f_ptgt,
    input  logic [4:0]  f_take,
    output logic        f_fault,
    output logic [15:0] f_err,
    output logic [31:0] f_addr,
    // Memory unit
    output ireq_t       iq,
    input  logic        iack,           // request accepted
    input  irsp_t       is,
    output logic        ia_v,           // allocate physical tag
    output logic [6:0]  ia_set,
    output logic [1:0]  ia_way,
    output logic [31:5] ia_pa,
    input  logic        ia_ok,
    input  logic        inv, inva,      // invalidate one line or all
    input  logic [6:0]  inv_set,
    input  logic [1:0]  inv_way,
    input  logic        linv,           // drop the linear tags
    output logic [1:0]  pc_v,           // lines of the prefetch cache, for snoops
    output logic [1:0][31:5] pc_pa,
    input  logic [1:0]  pc_inv,
    // Array access (MSR 82h, self-test)
    input  areq_t       tq,
    output logic        tdone,
    output logic [31:0] tdata
);
    // A stored line: byte valid bits, predecode bits and data
    typedef struct packed {logic [31:0] v; logic [31:0][4:0] p; logic [31:0][7:0] b;} line_t;
    typedef struct packed {logic [19:0] tag; logic us, d;} itag_t;
    typedef struct packed {logic taken; logic [3:0] last; logic [6:0] set; logic half; logic [1:0] way; logic [3:0] off;} pred_t;
    line_t  data [512];
    itag_t  tags [512];
    logic [511:0] tv;
    pred_t  pred [1024];
    logic [1023:0] pv;
    logic [1:0] rr;                     // replacement pointer

    typedef struct packed {
        logic v; logic [31:5] la, pa; logic [3:0] qv; logic nc, us, d, dirty; logic inc; logic [1:0] way; line_t l;
    } pc_t;
    pc_t [1:0] pc;

    // ------------------------------------------------------------------
    // Linear tag lookup
    function automatic logic [2:0] ilook(input logic [31:5] la);
        ilook = 0;
        for (int w = 0; w < 4; w++)
            if (tv[{la[11:5], 2'(w)}] && tags[{la[11:5], 2'(w)}].tag == la[31:12] && (!user || tags[{la[11:5], 2'(w)}].us)) ilook = {1'b1, 2'(w)};
    endfunction
    function automatic logic known(input logic [4:0] p);
        return p[2] || p[0];
    endfunction

    // ------------------------------------------------------------------
    // Delivery: up to 16 bytes at `la`, from one line or 8 + 8 from two
    logic [31:0] la;                    // next byte
    logic [31:0] lis;                   // start of the instruction it belongs to
    logic bound;                        // la starts an instruction
    logic [31:5] l0, l1;
    logic [2:0] h0, h1;
    line_t d0, d1;
    logic v0, v1, ic0;
    logic [63:0][7:0] wb;
    logic [63:0][4:0] wp;
    logic [63:0] wv;
    logic [4:0] win, n;
    logic [31:0] tla;
    pred_t pr;
    logic prv;
    logic [5:0] pos;
    logic at, ok;
    assign l0 = la[31:5];
    assign l1 = la[31:5] + 27'd1;
    always_comb begin
        h0 = dic ? 3'd0 : ilook(l0); h1 = dic ? 3'd0 : ilook(l1);
        v0 = 0; v1 = 0; ic0 = 0; d0 = '0; d1 = '0;
        if (h0[2] && tags[{l0[11:5], h0[1:0]}].d == d) begin v0 = 1; ic0 = 1; d0 = data[{l0[11:5], h0[1:0]}]; end
        if (h1[2] && tags[{l1[11:5], h1[1:0]}].d == d) begin v1 = 1; d1 = data[{l1[11:5], h1[1:0]}]; end
        for (int i = 0; i < 2; i++) if (pc[i].v && pc[i].d == d && (!user || pc[i].us)) begin
            if (pc[i].la == l0) begin v0 = 1; ic0 = 0; d0 = pc[i].l; end
            if (pc[i].la == l1) begin v1 = 1; d1 = pc[i].l; end
        end
        wb = {d1.b, d0.b}; wp = {d1.p, d0.p}; wv = {d1.v, d0.v};
        win = !v0 ? 5'd0 : la[4:0] <= 16 ? 5'd16 : la[4:0] < 24 ? 5'(6'd32 - {1'b0, la[4:0]}) : v1 ? 5'(6'd40 - {1'b0, la[4:0]}) : 5'(6'd32 - {1'b0, la[4:0]});
        for (int i = 0; i < 16; i++) begin f_b[i] = wb[{1'b0, la[4:0]} + 6'(i)]; f_p[i] = wp[{1'b0, la[4:0]} + 6'(i)]; end
        // Predecoded and consistent bytes
        at = bound; ok = 1; n = 0;
        for (int i = 0; i < 16; i++) if (ok) begin
            if (5'(i) >= win || !wv[{1'b0, la[4:0]} + 6'(i)] || !known(f_p[i]) || f_p[i][4] != at) ok = 0;
            else begin n = n + 1; at = f_p[i][3]; end
        end
        // Prediction for the 16-byte block that holds the first byte, else the next one
        f_pt = 0; f_ptgt = '0; pos = '0; tla = '0; pr = '0; prv = 0;
        if (ic0 && !dbp) for (int k = 1; k >= 0; k--) begin
            pr = pred[{l0[11:5], h0[1:0], la[4] | k[0]}];
            prv = pv[{l0[11:5], h0[1:0], la[4] | k[0]}] && pr.taken && tv[{pr.set, pr.way}];
            pos = {1'b0, la[4] | k[0], pr.last} - {1'b0, la[4:0]};
            if (prv && !pos[5] && pos[4:0] < n && f_p[pos[3:0]][3] && pos < 16) begin
                f_pt = 1; f_ptgt = {tags[{pr.set, pr.way}].tag, pr.set, pr.half, pr.off}; tla[4:0] = pos[4:0] + 5'd1;
            end
        end
        f_n = flush ? 5'd0 : f_pt ? tla[4:0] : n;
    end

    // ------------------------------------------------------------------
    // Prefetch and predecode engine
    logic run;
    logic [31:0] pp;                    // instruction to predecode next
    logic flt;                          // the line at flt_la cannot be fetched
    logic [31:5] flt_la;
    logic [2:0] flt_err;
    logic busy, bent;                   // request outstanding, prefetch cache line it fills
    logic drop;
    logic tofault;                      // the engine cannot go on without the faulting line
    logic i0v, i1v, i0, i1;
    logic [4:0] av;                     // bytes available at pp, at most 16
    logic [127:0] pw;
    logic [3:0] plen, popos;
    logic [1:0] pmap;
    logic pbad;
    k5_predecode pre (.w(pw), .d(d), .len(plen), .opos(popos), .map(pmap), .bad(pbad));
    logic accept, want;
    logic [31:3] want_la;
    logic [2:0] wh;
    logic vict;
    logic [31:0] pnext;
    logic [3:0] wqv;                    // quadwords of the cached line with all bytes valid
    logic wrv, wri;                     // write a prefetch line to the cache
    always_comb begin
        logic [63:0][7:0] b;
        logic [63:0] bv;
        logic [511:0] sb;
        logic oka;
        i0v = 0; i1v = 0; i0 = 0; i1 = 0;
        // A supervisor line is asked for again at CPL 3: the memory unit reports the page fault.
        for (int i = 0; i < 2; i++) if (pc[i].v && (!user || pc[i].us)) begin
            if (pc[i].la == pp[31:5]) begin i0v = 1; i0 = i[0]; end
            if (pc[i].la == pp[31:5] + 27'd1) begin i1v = 1; i1 = i[0]; end
        end
        b = {pc[i1].l.b, pc[i0].l.b};
        for (int i = 0; i < 32; i++) begin bv[i] = i0v && pc[i0].qv[i / 8]; bv[32 + i] = i1v && pc[i1].qv[i / 8]; end
        av = 0; oka = 1;
        for (int i = 0; i < 16; i++) begin
            if (!bv[{1'b0, pp[4:0]} + 6'(i)]) oka = 0;
            if (oka) av = av + 1;
        end
        sb = b;                         // flat copy: a cast of a shifted array is not portable
        sb = sb >> {pp[4:0], 3'b0};
        pw = sb[127:0];
    end
    always_comb begin
        accept = run && i0v && {1'b0, plen} <= av && !flush;
        pnext = pp + 32'(plen);
        // Line or quadword wanted
        want = 0; want_la = pp[31:3];
        if (run && !busy && !accept) begin
            if (!i0v || av == 0) want = 1;
            else begin
                want = 1;
                want_la = 29'((pp + 32'(av)) >> 3);
            end
        end
        // Stay within one line of the delivery, so that no undelivered line is lost.
        if (want_la[31:5] != l0 && want_la[31:5] != l1 && want_la[31:5] != lis[31:5]) want = 0;
        wh = dic ? 3'd0 : ilook(want_la[31:5]);
        for (int i = 0; i < 4; i++) wqv[i] = &data[{want_la[11:5], wh[1:0]}].v[8*i +: 8];
        // The prefetch line to replace is the one the engine does not use.
        vict = i0v && want_la[31:5] != pp[31:5] ? !i0 : i1v && !i0v ? !i1 : pc[0].v && !pc[1].v ? 1'b1 : pc[0].v && pc[0].la == want_la[31:5] ? 1'b0 :
               pc[1].v && pc[1].la == want_la[31:5] ? 1'b1 : !pc[0].v ? 1'b0 : rr[0];
        if (i0v && want_la[31:5] == pp[31:5]) vict = i0;
        if (i1v && want_la[31:5] == pp[31:5] + 27'd1) vict = i1;
        // Completed or abandoned lines move to the instruction cache.
        wrv = 0; wri = 0;
        for (int i = 0; i < 2; i++) if (pc[i].v && pc[i].dirty && pc[i].qv == 4'hf && !pc[i].nc && !(run && pc[i].la == pp[31:5]) && !(busy && bent == i[0]) && !dic)
            begin wrv = 1; wri = i[0]; end
        if (busy || flush) wrv = 0;
        ia_v = wrv && !pc[wri].inc;
        ia_set = pc[wri].la[11:5]; ia_way = rr; ia_pa = pc[wri].pa;
        for (int i = 0; i < 2; i++) begin pc_v[i] = pc[i].v; pc_pa[i] = pc[i].pa; end
    end
    logic blocked;                      // the wanted line waits for the victim to be saved
    assign blocked = pc[vict].v && pc[vict].la != want_la[31:5] && pc[vict].dirty && pc[vict].qv == 4'hf && !pc[vict].nc && !dic;

    logic evict;                        // the way `rr` gets a new line
    assign evict = ia_v && ia_ok;
    logic lose;                         // the way that holds the wanted line changes in this clock
    assign lose = (evict && ia_set == want_la[11:5] && ia_way == wh[1:0]) || (inv && inv_set == want_la[11:5] && inv_way == wh[1:0]);

    logic [8:0] ta;
    logic [4:0] tn, tm;                 // the two bytes of an instruction word
    always_ff @(posedge clk) begin
        logic [4:0] k;
        // Delivery pointer
        if (f_take != 0) begin
            logic [31:0] q;
            logic e;
            q = lis; e = bound;
            for (int i = 0; i < 16; i++) if (5'(i) < f_take) begin if (f_p[i][4]) q = la + 32'(i); e = f_p[i][3]; end
            bound <= e; lis <= e ? la + 32'(f_take) : q;
            la <= la + 32'(f_take);
            if (f_pt && f_take == f_n) begin la <= f_ptgt; lis <= f_ptgt; bound <= 1; end
        end
        // Delivery fell behind the engine because its line was invalidated: start again there.
        if (run && f_n == 0 && !accept && !busy && l0 != pp[31:5] && lis[31:5] != pp[31:5]) run <= 0;
        // Start the engine where delivery stops
        if (!run && f_n == 0 && !flush && !(flt && flt_la == l0)) begin run <= 1; pp <= bound ? la : lis; end
        if (accept) begin
            pp <= pnext;
            if (pc[i0].d != d) begin pc[i0].d <= d; pc[i0].l.p <= '0; end
            if (i1v && pc[i1].d != d) begin pc[i1].d <= d; pc[i1].l.p <= '0; end
            for (int i = 0; i < 15; i++) if (4'(i) < plen) begin
                logic [5:0] a;
                logic [4:0] x;
                a = {1'b0, pp[4:0]} + 6'(i);
                x = {i == 0, 4'(i) == plen - 4'd1, 4'(i) == popos && !pbad, 4'(i) == popos && !pbad ? pmap : 2'b01};
                if (a[5]) begin pc[i1].l.p[a[4:0]] <= x; pc[i1].dirty <= 1; end
                else begin pc[i0].l.p[a[4:0]] <= x; pc[i0].dirty <= 1; end
            end
            // Stop when the next line is already predecoded at that point.
            if (pnext[31:5] != pp[31:5]) begin
                logic [2:0] w;
                w = ilook(pnext[31:5]);
                if (!i1v && w[2] && !dic && tags[{pnext[11:5], w[1:0]}].d == d && data[{pnext[11:5], w[1:0]}].p[pnext[4:0]][4]) run <= 0;
                if (!i1v && pnext[4:0] == 0) run <= 0;        // let the delivery ask for the line
            end
        end
        // Load lines
        if (want && !blocked && !flush && !(wh[2] && lose) && !(flt && flt_la == want_la[31:5])) begin
            if (wh[2] && !(pc[vict].v && pc[vict].la == want_la[31:5])) begin
                pc[vict] <= '{1'b1, want_la[31:5], 27'd0, wqv, 1'b0, tags[{want_la[11:5], wh[1:0]}].us, d, 1'b0, 1'b1, wh[1:0],
                              data[{want_la[11:5], wh[1:0]}]};
                if (tags[{want_la[11:5], wh[1:0]}].d != d) pc[vict].l.p <= '0;
            end else if (!iq.v) begin
                iq <= '{1'b1, want_la, user}; busy <= 1; bent <= vict; drop <= 0;
                if (!(pc[vict].v && pc[vict].la == want_la[31:5])) begin
                    pc[vict] <= '0; pc[vict].la <= want_la[31:5]; pc[vict].d <= d;
                end
            end
        end
        if (iack) iq.v <= 0;
        if (is.beat) begin
            if (!drop) begin
                pc[bent].v <= 1; pc[bent].pa <= is.pa; pc[bent].us <= is.us; pc[bent].nc <= is.nc; pc[bent].qv[is.q] <= 1; pc[bent].l.v[{is.q, 3'b0} +: 8] <= '1;
                for (int i = 0; i < 8; i++) pc[bent].l.b[{is.q, 3'(i)}] <= is.data[8*i +: 8];
                if (!is.nc) pc[bent].dirty <= 1;
            end
        end
        if (is.done) begin
            busy <= 0;
            if (is.fault) begin flt <= !drop; flt_la <= pc[bent].la; flt_err <= is.err; run <= 0; end
            if (is.ihit && !drop) begin
                tags[{pc[bent].la[11:5], is.way}].tag <= pc[bent].la[31:12]; tags[{pc[bent].la[11:5], is.way}].us <= is.us;
                tv[{pc[bent].la[11:5], is.way}] <= 1;
            end
        end
        // Save a predecoded line
        if (wrv && (pc[wri].inc || ia_ok)) begin
            k[1:0] = pc[wri].inc ? pc[wri].way : rr;
            data[{pc[wri].la[11:5], k[1:0]}] <= pc[wri].l;
            tags[{pc[wri].la[11:5], k[1:0]}] <= '{pc[wri].la[31:12], pc[wri].us, pc[wri].d};
            tv[{pc[wri].la[11:5], k[1:0]}] <= 1;
            pc[wri].dirty <= 0; pc[wri].inc <= 1; pc[wri].way <= k[1:0];
            // The way no longer holds the line that the other prefetch line came from.
            if (evict && pc[!wri].inc && pc[!wri].la[11:5] == ia_set && pc[!wri].way == rr) begin pc[!wri].v <= 0; pc[!wri].dirty <= 0; end
            if (!pc[wri].inc) begin rr <= rr + 2'd1; pv[{pc[wri].la[11:5], k[1:0], 1'b0} +: 2] <= 0; end
        end
        // Branch prediction
        if (bp.v) begin
            logic [2:0] w, t;
            w = ilook(bp.la[31:5]); t = ilook(bp.tgt[31:5]);
            if (w[2]) begin
                if (bp.taken && t[2]) begin
                    pred[{bp.la[11:5], w[1:0], bp.la[4]}] <= '{1'b1, bp.la[3:0], bp.tgt[11:5], bp.tgt[4], t[1:0], bp.tgt[3:0]};
                    pv[{bp.la[11:5], w[1:0], bp.la[4]}] <= 1;
                end else if (!bp.taken) pv[{bp.la[11:5], w[1:0], bp.la[4]}] <= 0;
            end
        end
        // Array access writes
        if (tdone && tq.w) case (tq.ptr[7:0])
            8'he4: begin
                data[ta].b[tn] <= tq.data[7:0]; data[ta].p[tn] <= tq.data[12:8];
                data[ta].b[tm] <= tq.data[20:13]; data[ta].p[tm] <= tq.data[25:21];
            end
            8'he5: begin
                tags[ta].tag <= tq.data[19:0];
                if (MODEL != 0) begin tags[ta].us <= tq.data[20]; tv[ta] <= tq.data[21]; tags[ta].d <= tq.data[22]; end
            end
            8'he6: if (MODEL != 0) data[ta].v <= tq.data;
            else begin
                data[ta].v[{tq.ptr[12], 4'b0} +: 16] <= tq.data[15:0]; tags[ta].us <= tq.data[16]; tv[ta] <= tq.data[17]; tags[ta].d <= tq.data[18];
            end
            default: begin
                pred[{ta, tq.ptr[12]}] <= '{tq.data[18], tq.data[17:14], tq.data[11:5], tq.data[4], tq.data[13:12], tq.data[3:0]};
                pv[{ta, tq.ptr[12]}] <= 1;
            end
        endcase
        // Invalidation
        for (int i = 0; i < 2; i++) if (pc_inv[i] || inva) begin pc[i].v <= 0; pc[i].dirty <= 0; if (busy && bent == i[0]) drop <= 1; end
        if (inv) begin
            tv[{inv_set, inv_way}] <= 0;
            for (int i = 0; i < 2; i++) if (pc[i].inc && pc[i].la[11:5] == inv_set && pc[i].way == inv_way) begin pc[i].v <= 0; pc[i].dirty <= 0; end
        end
        if (linv || inva) begin
            tv <= '0;
            for (int i = 0; i < 2; i++) begin pc[i].v <= 0; pc[i].dirty <= 0; end
            if (busy || iq.v) drop <= 1;
        end
        if (flush) begin
            la <= flush_la; lis <= flush_la; bound <= 1; run <= 0; flt <= 0;
            if (a20m) begin la[20] <= 0; lis[20] <= 0; end
        end
        if (!rst_n) begin
            tv <= '0; pv <= '0; rr <= 0; run <= 0; flt <= 0; busy <= 0; iq.v <= 0; drop <= 0; pc <= '0; bound <= 1; la <= 0; lis <= 0;
        end
    end
    // ------------------------------------------------------------------
    // Array access, SDG 20007E tables A-7 to A-10 and A-19 to A-22
    always_comb begin
        pred_t p;
        ta = {tq.ptr[19:13], tq.ptr[29:28]};
        tn = MODEL == 0 ? {tq.ptr[12:9], 1'b0} : {tq.ptr[12], 1'b0, tq.ptr[11:9]};
        tm = MODEL == 0 ? {tq.ptr[12:9], 1'b1} : {tq.ptr[12], 1'b1, tq.ptr[11:9]};
        tdone = tq.v && !wrv && !busy && !iq.v && tq.ptr[7:0] >= 8'he4 && tq.ptr[7:0] <= 8'he7;
        p = pred[{ta, tq.ptr[12]}];
        case (tq.ptr[7:0])
            8'he4: tdata = {6'b0, data[ta].p[tm], data[ta].b[tm], data[ta].p[tn], data[ta].b[tn]};
            8'he5: tdata = MODEL == 0 ? {12'b0, tags[ta].tag} : {9'b0, tags[ta].d, tv[ta], tags[ta].us, tags[ta].tag};
            8'he6: tdata = MODEL == 0 ? {13'b0, tags[ta].d, tv[ta], tags[ta].us, data[ta].v[{tq.ptr[12], 4'b0} +: 16]} : data[ta].v;
            default: tdata = {13'b0, p.taken && pv[{ta, tq.ptr[12]}], p.last, p.way, p.set, p.half, p.off};
        endcase
        if (!tdone) tdata = 0;
    end
    assign tofault = run && want && flt_la == want_la[31:5];
    assign f_fault = flt && f_n == 0 && (flt_la == l0 || tofault);
    assign f_err = {13'b0, flt_err};
    assign f_addr = flt_la == l0 ? la : {flt_la, 5'b0};
endmodule
