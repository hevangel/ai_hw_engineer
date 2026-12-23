// Load/store units (TRM 18524C sec. 2.2.3): one shared reservation station,
// two address units, segment checks and a four-entry store buffer.
// Accesses that hit in the linear tags finish in one clock. Accesses that
// cross a quadword take a second pass. Everything else (tag recovery, misses,
// locked, uncached and I/O accesses) goes to the memory unit one at a time.
module k5_lsu
    import k5_pkg::*;
(
    input  logic        clk, rst_n,
    input  rs_t [1:0]   in,
    output logic [2:0]  cnt,
    input  res_t [4:0]  res,
    input  logic [15:0] kill,
    input  logic [15:0] old,            // every older ROP is complete without a fault
    input  logic        fpbus,          // the FPU uses result bus 3 in this clock
    // Machine state
    input  seg_t [12:0] seg,
    input  logic        pmode, vm, user, wp, ac, a20m, ddc,
    input  logic [3:0][31:0] dr,
    input  logic [31:0] dr7,
    input  logic        de,
    // Results
    output res_t        r0, r1,
    output logic [1:0][31:0] rea,       // effective addresses of the results
    output logic [15:0] sdok,           // store data present, by tag
    output logic        nkset,          // a request that must not be repeated started
    output logic [3:0]  nktag,
    // Retirement of stores
    input  logic        stret,
    output logic        sbempty,
    input  logic        smcwait,        // retirement stands still until the retired stores are done
    output logic [1:0][31:5] rtl,       // lines of the store that retires next
    output logic [3:0]  sbr,            // retired stores and their lines
    output logic [3:0][1:0][31:5] sbl,
    // Data cache ports
    output logic [1:0][31:0] cla,
    input  logic [1:0]  chit,
    input  ltag_t [1:0] cht,
    input  logic [1:0][1:0] cway,
    input  logic [1:0][63:0] chq,
    input  logic [1:0][20:0] cptag,     // physical tag of the way hit
    // Memory unit
    output dreq_t       dq,
    input  drsp_t       ds,
    output creq_t       cq,
    input  logic        cack
);
    rs_t [1:0] h;
    logic [1:0] pop;
    k5_rs #(.N(4), .NP(2)) rs (.clk, .rst_n, .in, .res, .kill, .pop, .head(h), .cnt);

    // ------------------------------------------------------------------
    // Address and segment check
    typedef struct packed {
        logic v;                        // operands ready
        logic [31:0] ea, la;
        logic [2:0] n;
        logic fault; logic [4:0] vec; logic [15:0] err;
        logic ld, st, std, lea, probe, io, rmw, phys, lock, wide;
        logic [28:0] q2;                // quadword of the operand's last byte
        logic [3:0] dbg;
    } ag_t;
    function automatic ag_t agen(input rs_t x);
        logic [31:0] a, b, last;
        logic [2:0] ext;
        logic [3:0] sg;
        seg_t s;
        logic wrt, lim, bad, user_seg;
        agen = '0;
        a = x.r.ahi ? {24'b0, x.a[15:8]} : x.a[31:0];
        b = x.b[31:0];
        if (x.r.a16) begin a[31:16] = 0; b[31:16] = 0; end
        sg = x.r.seg;
        agen.ld = x.r.unit == U_LD && (x.r.op == L_LOAD || x.r.op == L_LOADM || x.r.op == L_IN);
        agen.st = x.r.unit == U_ST && (x.r.op == L_STORE || x.r.op == L_STD);
        agen.std = x.r.unit == U_ST && x.r.op == L_STD;
        agen.lea = x.r.op == L_LEA; agen.probe = x.r.op == L_PROBE;
        agen.io = x.r.op == L_IN || x.r.op == L_OUT;
        agen.rmw = x.r.op == L_LOADM; agen.lock = x.r.lock; agen.phys = sg == S_PHYS;
        agen.n = x.r.sz == 0 ? 3'd1 : x.r.sz == 1 ? 3'd2 : 3'd4;
        if (sg == S_DT) begin sg = a[2] ? S_LDT : S_GDT; a = {16'b0, a[15:3], 3'b0}; end
        agen.ea = a + (x.r.unit == U_LD && x.r.bv ? b << x.r.scale : 32'd0) + x.r.imm;
        if (x.r.a16) agen.ea[31:16] = 0;
        s = sg < 13 ? seg[sg] : '0;
        agen.la = sg == S_PHYS || agen.io ? agen.ea : (sg == S_FLAT ? 32'd0 : s.base) + agen.ea;
        if (a20m) agen.la[20] = 0;
        if (agen.io) agen.la[31:16] = 0;
        agen.v = x.v && x.ar && (x.r.unit == U_ST && x.r.op != L_OUT || x.br);
        // Protection
        wrt = x.r.unit == U_ST || agen.rmw || agen.probe;
        // The first locked read of CMPXCHG8B checks all eight bytes.
        ext = agen.rmw && agen.lock && x.r.cc == 9 ? 3'd7 : agen.n - 3'd1;
        last = agen.ea + 32'(ext);
        agen.q2 = 29'((agen.la + 32'(ext)) >> 3);
        agen.wide = agen.rmw && agen.lock && 6'(agen.la[4:0]) + 6'(ext) > 6'd31;
        user_seg = sg <= S_GS;
        lim = agen.ea > s.limit || last > s.limit || last < agen.ea;
        if (s.attr[3:2] == 2'b01 && s.attr[4])       // expand-down data
            lim = agen.ea <= s.limit || last < agen.ea || (!s.attr[10] && last > 32'hffff);
        bad = user_seg && (s.nul || (pmode && (wrt ? s.attr[3] || !s.attr[1] : s.attr[3] && !s.attr[1])));
        if (user_seg && sg == S_CS && wrt && !pmode) bad = 0;
        if (sg == S_LDT && s.nul) lim = 1;
        if (!agen.lea && !agen.io && !agen.std && sg != S_PHYS && sg != S_FLAT && (lim || bad)) begin
            agen.fault = 1;
            if (user_seg) agen.vec = sg == S_SS ? 5'd12 : 5'd13;
            else begin
                agen.vec = x.r.unit == U_ST || x.r.cc == 0 ? 5'd12 : {1'b0, x.r.cc};
                agen.err = x.r.seg == S_DT ? {x.a[15:2], 2'b0} : sg == S_TMP || (sg == S_TR && x.r.cc != 13) ? {s.sel[15:2], 2'b0} : 16'd0;
            end
        end else if (ac && user && !agen.lea && !agen.io && !agen.std && !agen.phys && !x.r.sys &&
                     (|(agen.la[1:0] & (2'(agen.n) - 2'd1)) || (x.r.unit == U_LD && x.r.cc == 9 && user_seg && agen.la[2]))) begin
            agen.fault = 1; agen.vec = 17;
        end
        // Data and I/O breakpoints
        if (!agen.lea && !agen.std && !x.r.sys) for (int i = 0; i < 4; i++) begin
            logic [1:0] rw, ln;
            logic [31:0] m;
            rw = dr7[16 + 4*i +: 2]; ln = dr7[18 + 4*i +: 2];
            m = ln == 0 ? 32'd0 : ln == 1 ? 32'd1 : 32'd3;
            if (rw != 0 && (agen.io ? rw == 2 && de : rw == 3 || (rw == 1 && wrt)) &&
                (dr[i] & ~m) <= agen.la + 32'(agen.n) - 32'd1 && (dr[i] | m) >= agen.la) agen.dbg[i] = 1;
        end
        // DR6 also shows matches that are not enabled, once an enabled one traps.
        if ((agen.dbg & {|dr7[7:6], |dr7[5:4], |dr7[3:2], |dr7[1:0]}) == 0) agen.dbg = 0;
    endfunction
    ag_t [1:0] g;
    assign g[0] = agen(h[0]);
    assign g[1] = agen(h[1]);
    assign rea = {g[1].ea, g[0].ea};

    // ------------------------------------------------------------------
    // Store buffer: entry 0 is the oldest
    typedef struct packed {
        logic v, ret; logic [3:0] tag;
        logic [31:0] la; logic [2:0] n;
        logic [31:0] pa, pa1;           // second part of a split store
        logic split, pcd, pwt, pcd1, pwt1;
        logic dv; logic [3:0] bt; logic bhi; logic [31:0] d;
        logic lock, hold, fp;
    } sb_t;
    sb_t [3:0] sb;
    logic [2:0] sbn;
    logic sbpart;

    // Overlap of a load with the buffered stores, newest first
    typedef struct packed {logic wait_; logic fwd; logic [31:0] d;} fw_t;
    function automatic fw_t look(input logic [31:0] la, input logic [2:0] n);
        logic found;
        logic [11:0] d;
        look = '0; found = 0;
        for (int i = 3; i >= 0; i--) if (sb[i].v && !found) begin
            d = la[11:0] - sb[i].la[11:0];
            if (d < 12'(sb[i].n) || 12'(-d) < 12'(n)) begin
                found = 1;
                if (d + 12'(n) <= 12'(sb[i].n) && d < 12'(sb[i].n) && sb[i].dv && la[31:12] == sb[i].la[31:12] && !sb[i].lock) begin
                    look.fwd = 1; look.d = sb[i].d >> {d[1:0], 3'b0};
                end else look.wait_ = 1;
            end
        end
    endfunction

    // ------------------------------------------------------------------
    // Head of the station
    // ASSUMPTION A7: a misaligned access is split at quadwords.
    // ASSUMPTION A8: every data read waits for the bus until it is the oldest work.
    logic part;                         // second pass of a split access
    logic [31:0] pdata, ppa;
    logic ppcd, ppwt;
    drsp_t sv;                          // answer of the memory unit for the head
    logic rqv, rqdead, wold;
    logic split0, split1;
    logic [2:0] n0, nl;                 // bytes of this pass, of the first pass
    logic [31:0] la0;
    logic oldh, permw, hit0, usehit;
    fw_t f0, f1;
    logic [31:0] raw0, raw1, d0;
    logic go0, go1, fin0, nxtpart, need, alloc0, alloc1;
    logic ok0, ok1;
    typedef struct packed {logic [31:0] la; logic [2:0] n; logic [31:0] pa, pa1; logic split, pcd, pwt, pcd1, pwt1;} rmw_t;
    rmw_t rmw, rmwn;
    sb_t ns0, ns1;
    logic sbroom;
    assign sbroom = sbn < 4;

    function automatic logic wok(input ltag_t t);
        return t.d && (t.rw || (!user && !wp)) && (!user || t.us);
    endfunction
    function automatic sb_t mksb(input rs_t x, input rmw_t w);
        mksb = '0;
        mksb.v = 1; mksb.tag = x.tag; mksb.la = w.la; mksb.n = w.n; mksb.pa = w.pa; mksb.pa1 = w.pa1;
        mksb.split = w.split; mksb.pcd = w.pcd; mksb.pwt = w.pwt; mksb.pcd1 = w.pcd1; mksb.pwt1 = w.pwt1;
        mksb.dv = x.br; mksb.bt = x.bt; mksb.bhi = x.r.bhi; mksb.d = x.r.bhi ? {24'b0, x.b[15:8]} : x.b[31:0];
        mksb.lock = x.r.lock; mksb.hold = x.r.cc[0]; mksb.fp = x.r.fpi;
    endfunction
    function automatic logic [31:0] trim(input logic [31:0] v, input logic [1:0] sz, input logic hi);
        case (sz)
            0: return hi ? {16'b0, v[7:0], 8'b0} : {24'b0, v[7:0]};
            1: return {16'b0, v[15:0]};
            default: return v;
        endcase
    endfunction

    // First head: one pass
    assign nl = 3'(4'd8 - {1'b0, g[0].la[2:0]});
    assign split0 = {1'b0, g[0].la[2:0]} + 4'(g[0].n) > 4'd8 && !g[0].lea && !g[0].std;
    assign n0 = !split0 ? g[0].n : part ? g[0].n - nl : nl;
    // A locked operand in two lines: both are translated, checked and thrown out
    // of the cache before the first locked read (TRM p. 5-73 and 5-93).
    logic [1:0] prep;                   // lines done
    logic prepg, nxtprep;
    assign prepg = g[0].wide && !prep[1];
    assign la0 = prepg ? (prep[0] ? {g[0].q2, 3'b0} : g[0].la) : part ? {g[0].la[31:3] + 29'd1, 3'b0} : g[0].la;
    assign cla[0] = la0;
    assign cla[1] = g[1].la;
    always_comb begin
        oldh = old[h[0].tag];
        f0 = look(g[0].la, g[0].n);
        f1 = look(g[1].la, g[1].n);
        permw = !(g[0].st || g[0].rmw || g[0].probe) || wok(cht[0]);
        usehit = chit[0] && (!user || h[0].r.sys || cht[0].us) && permw && !g[0].phys && !g[0].io && !g[0].lock && !ddc;
        hit0 = sv.v || usehit;
        raw0 = sv.v ? sv.data : 32'(chq[0] >> {la0[2:0], 3'b0});
        // The parts of a split load are joined at the first part's length.
        d0 = !part ? raw0 : (pdata & ((32'd1 << {nl[1:0], 3'b0}) - 32'd1)) | (raw0 << {nl[1:0], 3'b0});
        go0 = 0; fin0 = 0; nxtpart = 0; nxtprep = 0; need = 0; alloc0 = 0;
        r0 = '0;
        r0.tag = h[0].tag; r0.dbg = g[0].dbg;
        rmwn = '{g[0].la, g[0].n, part ? ppa : sv.v ? sv.pa : {cptag[0], g[0].la[10:0]}, 32'd0, split0,
                 part ? ppcd : sv.v ? sv.pcd : cht[0].pcd, part ? ppwt : sv.v ? sv.pwt : cht[0].pwt, 1'b0, 1'b0};
        if (part) begin rmwn.pa1 = sv.v ? sv.pa : {cptag[0], la0[10:0]}; rmwn.pcd1 = sv.v ? sv.pcd : cht[0].pcd; rmwn.pwt1 = sv.v ? sv.pwt : cht[0].pwt; end
        ns0 = mksb(h[0], g[0].std ? rmw : rmwn);
        ok0 = h[0].v && !kill[h[0].tag] && !rqv;
        if (ok0 && g[0].v) begin
            if (g[0].fault && !part) begin
                fin0 = 1; r0.v = 1; r0.fault = 1; r0.vec = g[0].vec; r0.err = g[0].err; r0.dbg = 0;
            end else if (g[0].lea) begin
                fin0 = 1; r0.v = 1; r0.d = {9'b0, trim(g[0].ea, h[0].r.sz, 0)};
            end else if (g[0].std) begin
                if (sbroom) begin fin0 = 1; r0.v = 1; alloc0 = 1; end
            end else if (g[0].ld && !g[0].io && !g[0].lock && !g[0].phys && f0.fwd && !g[0].rmw && !part) begin
                fin0 = 1; r0.v = 1; r0.d = {9'b0, trim(f0.d, h[0].r.sz, h[0].r.dhi)};
            end else if (g[0].ld && f0.wait_ && !g[0].io) begin
                // wait until the store has left the buffer
            end else if (g[0].rmw && f0.fwd && !g[0].lock) begin
                // the address must come from the tags, the data from the store buffer
                if (hit0 && !split0) begin
                    if (sv.v && sv.fault) begin fin0 = 1; r0.v = 1; r0.fault = 1; r0.vec = 14; r0.err = {13'b0, sv.err}; r0.d = {9'b0, la0}; r0.dbg = 0; end
                    else begin fin0 = 1; r0.v = 1; r0.d = {9'b0, trim(f0.d, h[0].r.sz, 0)}; end
                end else if (!split0) need = 1;
            end else if (hit0) begin
                if (sv.v && sv.fault) begin fin0 = 1; r0.v = 1; r0.fault = 1; r0.vec = 14; r0.err = {13'b0, sv.err}; r0.d = {9'b0, la0}; r0.dbg = 0; end
                else if (prepg) nxtprep = 1;
                else if (split0 && !part) nxtpart = 1;
                else if (g[0].st) begin
                    if (sbroom) begin fin0 = 1; r0.v = 1; alloc0 = 1; end
                end else begin fin0 = 1; r0.v = 1; r0.d = {9'b0, g[0].probe ? g[0].ea : trim(d0, h[0].r.sz, h[0].r.dhi)}; end
            end else need = 1;
        end
        go0 = fin0;

        // Second head: a load, LEA or store that completes at once
        r1 = '0; r1.tag = h[1].tag; r1.dbg = g[1].dbg; go1 = 0; alloc1 = 0;
        split1 = {1'b0, g[1].la[2:0]} + 4'(g[1].n) > 4'd8 && !g[1].lea && !g[1].std;
        raw1 = 32'(chq[1] >> {g[1].la[2:0], 3'b0});
        ns1 = mksb(h[1], g[1].std ? (g[0].rmw ? rmwn : rmw)
                                  : '{g[1].la, g[1].n, {cptag[1], g[1].la[10:0]}, 32'd0, 1'b0, cht[1].pcd, cht[1].pwt, 1'b0, 1'b0});
        ok1 = go0 && !r0.fault && !split0 && !(|g[0].dbg) && h[1].v && !kill[h[1].tag] && g[1].v && !g[1].fault && !split1 && !fpbus &&
              !(g[0].ld && h[0].r.um && h[0].r.cc == 9);       // the halves of a 64-bit operand take two clocks (20007E table 2-3)
        if (ok1) begin
            if (g[1].lea) begin go1 = 1; r1.d = {9'b0, trim(g[1].ea, h[1].r.sz, 0)}; end
            else if (g[1].std) begin
                if (!alloc0 && sbroom && !g[1].lock) begin go1 = 1; alloc1 = 1; end
            end else if (!g[1].io && !g[1].lock && !g[1].phys && !g[1].rmw && !g[1].probe && chit[1] && !ddc && (!user || h[1].r.sys || cht[1].us)) begin
                if (g[1].st) begin
                    if (!alloc0 && sbroom && wok(cht[1]) && !(g[0].ld && !f0.fwd && g[0].la[10:5] == g[1].la[10:5] && g[0].la[3:2] == g[1].la[3:2])) begin
                        go1 = 1; alloc1 = 1;
                    end
                end else if (!alloc0 && !f1.wait_ && (f1.fwd || g[0].lea || f0.fwd || g[0].la[3:2] != g[1].la[3:2] || g[0].la[31:5] == g[1].la[31:5])) begin
                    go1 = 1; r1.d = {9'b0, trim(f1.fwd ? f1.d : raw1, h[1].r.sz, h[1].r.dhi)};
                end
            end
        end
        r1.v = go1;
        pop = {1'b0, go0} + {1'b0, go1};
    end

    // Requests to the memory unit
    logic nospec, start;
    always_comb begin
        nospec = g[0].io || g[0].lock || g[0].phys;
        start = need && (oldh ? (!nospec || sbempty) : !nospec && !wold) && !(g[0].ld && !g[0].rmw && oldh && !sbempty);
        nkset = start && oldh;
        nktag = h[0].tag;
    end
    assign sbempty = !(sb[0].v && sb[0].ret);         // younger stores may wait behind the action that asks
    logic [3:0] nktag_q;
    always_ff @(posedge clk) begin
        if (start) begin
            rqv <= 1; rqdead <= 0;
            dq <= '{1'b1, g[0].ld && !prepg, g[0].st || g[0].rmw || g[0].probe, g[0].io, g[0].lock, g[0].phys, split0, h[0].r.op == L_OUT, !oldh, user && !h[0].r.sys,
                    la0, {1'b0, n0}, h[0].b[31:0]};
        end
        if (rqv && kill[nktag_q]) rqdead <= 1;
        if (rqv && ds.v) begin
            rqv <= 0; dq.v <= 0;
            if (!rqdead && !kill[nktag_q]) begin
                if (ds.nack) wold <= 1; else begin sv <= ds; end
            end
        end
        if (start) nktag_q <= h[0].tag;
        if (nxtpart) begin
            part <= 1; pdata <= raw0; sv.v <= 0; wold <= 0;
            ppa <= rmwn.pa; ppcd <= rmwn.pcd; ppwt <= rmwn.pwt;
        end
        if (nxtprep) begin prep <= {prep[0], 1'b1}; sv.v <= 0; wold <= 0; end
        if (go0 || (h[0].v && kill[h[0].tag])) begin prep <= 0; part <= 0; sv.v <= 0; wold <= 0; end
        if (go0 && g[0].rmw) rmw <= rmwn;
        if (!rst_n) begin prep <= 0; rqv <= 0; dq.v <= 0; part <= 0; sv.v <= 0; wold <= 0; rqdead <= 0; end
    end

    // ------------------------------------------------------------------
    // Store buffer update and commitment
    logic pair;                         // both halves of a quadword stored by the FPU
    logic cbusy, cpair;                 // the size of a store is fixed once it was offered
    assign pair = cbusy ? cpair : sb[0].fp && sb[1].v && sb[1].ret && sb[1].fp && sb[1].dv && sb[0].n == 4 && sb[1].n == 4 && !sb[0].split &&
                  sb[0].pa[2:0] == 0 && sb[1].pa == {sb[0].pa[31:3], 3'd4} && !sb[0].lock && !sb[1].lock;
    logic waitpair;                     // hold a lone first half for its partner
    assign waitpair = !cbusy && !smcwait && sb[0].fp && sb[0].n == 4 && sb[0].pa[2:0] == 0 && !sb[0].split && sb[1].v && sb[1].fp && !pair &&
                      sb[1].la == sb[0].la + 32'd4 && !sb[1].ret;
    always_comb begin
        rtl = '0;
        for (int i = 3; i >= 0; i--) begin
            sbr[i] = sb[i].v && sb[i].ret;
            sbl[i] = {sb[i].split ? sb[i].pa1[31:5] : sb[i].pa[31:5], sb[i].pa[31:5]};
            if (sb[i].v && !sb[i].ret) rtl = sbl[i];
        end
    end
    logic cdone;
    always_comb begin
        logic [2:0] k;
        k = 3'(4'd8 - {1'b0, sb[0].la[2:0]});
        cq = '0;
        cq.v = sb[0].v && sb[0].ret && !waitpair;
        cq.lock = sb[0].lock; cq.split = sb[0].split; cq.last = !sb[0].hold && (!sb[0].split || sbpart);
        if (!sbpart) begin
            cq.pa = sb[0].pa; cq.la = sb[0].la; cq.pcd = sb[0].pcd; cq.pwt = sb[0].pwt;
            cq.n = pair ? 4'd8 : sb[0].split ? {1'b0, k} : {1'b0, sb[0].n};
            cq.data = {sb[1].d, sb[0].d};
        end else begin
            cq.pa = sb[0].pa1; cq.la = {sb[0].la[31:3] + 29'd1, 3'b0}; cq.pcd = sb[0].pcd1; cq.pwt = sb[0].pwt1;
            cq.n = {1'b0, sb[0].n - k};
            cq.data = {32'b0, sb[0].d >> {k[1:0], 3'b0}};
        end
        cdone = cack && (!sb[0].split || sbpart);
        sdok = '0;
        for (int i = 0; i < 4; i++) if (sb[i].v && !sb[i].ret && !sb[i].dv) sdok[sb[i].tag] = 1;
        sdok = ~sdok;
    end
    always_ff @(posedge clk) begin
        sb_t [3:0] x;
        logic [2:0] n;
        logic rdone;
        x = '0; n = 0; rdone = 0;
        for (int i = 0; i < 4; i++) if (sb[i].v && (sb[i].ret || !kill[sb[i].tag]) && !(cdone && (i == 0 || (i == 1 && pair)))) begin
            x[n[1:0]] = sb[i];
            for (int k = 0; k < 5; k++) if (res[k].v && !sb[i].dv && res[k].tag == sb[i].bt) begin
                x[n[1:0]].dv = 1; x[n[1:0]].d = sb[i].bhi ? {24'b0, res[k].d[15:8]} : res[k].d[31:0];
            end
            if (stret && !sb[i].ret && !rdone) begin x[n[1:0]].ret = 1; rdone = 1; end
            n = n + 1;
        end
        if (alloc0 || alloc1) begin
            sb_t s;
            s = alloc0 ? ns0 : ns1;
            for (int k = 0; k < 5; k++) if (res[k].v && !s.dv && res[k].tag == s.bt) begin
                s.dv = 1; s.d = s.bhi ? {24'b0, res[k].d[15:8]} : res[k].d[31:0];
            end
            x[n[1:0]] = s; n = n + 1;
        end
        sb <= x; sbn <= n;
        sbpart <= cack ? !cdone : sbpart;
        cbusy <= cq.v && !cack; cpair <= pair;
        if (!rst_n) begin sb <= '0; sbn <= 0; sbpart <= 0; cbusy <= 0; end
    end
endmodule
