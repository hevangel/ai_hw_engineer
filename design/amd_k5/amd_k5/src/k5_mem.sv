// Memory unit: TLBs, physical tags of both caches, MESI state, table walks,
// line fills and writebacks (TRM 18524C sec. 2.3.3 to 2.4.4). The caches are
// blocking, but up to two bus requests are under way: a missing instruction
// line is read next to a data access, and stores are posted. The bus unit
// keeps the order. An inquire cycle takes the physical tags for one clock, in
// which the state machine stands still.
module k5_mem
    import k5_pkg::*;
#(parameter int MODEL = 1) (
    input  logic        clk, rst_n,
    // Control registers
    input  logic        pg, wp, cd, nw, pse, pge,
    input  logic [31:12] cr3,
    input  logic        cr3_pcd, cr3_pwt,
    input  logic        ddc, dic,
    input  logic        a20m,
    input  logic        tlbf, tlbg,     // flush the TLBs; also global entries
    input  logic        ilpg,           // INVLPG
    input  logic [31:0] ilpg_la,
    output logic [31:0] wa_pa,          // write allocation check
    input  logic        wa_ok,
    // Load/store unit
    input  dreq_t       dq,
    output drsp_t       ds,
    input  creq_t       cq,
    output logic        cack,
    input  logic [1:0][31:0] cla,
    input  logic [1:0][1:0]  cway,
    output logic [1:0][20:0] cptag,
    // Data cache arrays
    output logic [5:0]  mset,
    output logic [1:0]  mway,
    input  logic [255:0] mline,
    input  ltag_t       mtag,
    output logic        dwe,
    output logic [31:0] dbe,
    output logic [255:0] dwd,
    output logic        twe,
    output ltag_t       twd,
    // Fetch unit
    input  ireq_t       iq,
    input  logic        iwalk,          // table walks for fetches are not speculative now
    output logic        iack,
    output irsp_t       is,
    input  logic        ia_v,
    input  logic [6:0]  ia_set,
    input  logic [1:0]  ia_way,
    input  logic [31:5] ia_pa,
    output logic        ia_ok,
    output logic        inv, inva,
    output logic [6:0]  inv_set,
    output logic [1:0]  inv_way,
    input  logic [1:0]  pc_v,
    input  logic [1:0][31:5] pc_pa,
    output logic [1:0]  pc_inv,
    output logic        smc,            // a store changed cached instructions
    input  logic [1:0][31:5] rtl,       // lines of the store that retires next
    input  logic [2:0]  t_n,            // instructions retired
    input  logic        restart,        // everything under way is discarded
    output logic        rsmc,           // ... one of them holds instructions
    input  logic [3:0]  sbr,            // retired stores
    input  logic [3:0][1:0][31:5] sbl,
    // Cache-wide operations
    input  xreq_t       xq,
    output logic        xdone,
    output logic [7:0]  xdata,
    // Bus unit
    output logic        bv,
    output bus_req_t    bq,
    output logic [255:0] bline,         // line of a writeback
    input  bus_rsp_t    bs,
    input  logic        ewbe_ok,        // no posted write is waiting for EWBE#
    input  snq_t        sn,
    output snr_t        sr,
    output logic        idle,
    // Array access (MSR 82h, self-test)
    input  areq_t       tq,
    output logic        tdone,
    output logic [31:0] tdata
);
    localparam logic [1:0] MI = 0, MS = 1, MM = 2, ME = 3;     // as in the test array format

    // ------------------------------------------------------------------
    // TLBs
    typedef struct packed {logic us, rw, d, g, pwt, pcd;} pat_t;
    typedef struct packed {logic [14:0] tag; logic [19:0] pa; pat_t a;} t4k_t;
    typedef struct packed {logic [9:0] tag; logic [9:0] pa; pat_t a;} t4m_t;
    t4k_t tk [128];
    logic [127:0] tkv;
    t4m_t tm [4];
    logic [3:0] tmv;
    typedef struct packed {logic hit; logic [31:0] pa; pat_t a;} xl_t;
    function automatic xl_t xlate(input logic [31:0] la, input logic phys);
        xlate = '0;
        if (!pg || phys) begin
            xlate.hit = 1; xlate.pa = la; xlate.a = '{1'b1, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0};
            if (a20m && !phys) xlate.pa[20] = 0;
        end else begin
            for (int w = 0; w < 4; w++) begin
                if (tkv[{la[16:12], 2'(w)}] && tk[{la[16:12], 2'(w)}].tag == la[31:17]) begin
                    xlate.hit = 1; xlate.pa = {tk[{la[16:12], 2'(w)}].pa, la[11:0]}; xlate.a = tk[{la[16:12], 2'(w)}].a;
                end
                if (tmv[w] && tm[w].tag == la[31:22]) begin xlate.hit = 1; xlate.pa = {tm[w].pa, la[21:0]}; xlate.a = tm[w].a; end
            end
            if (a20m) xlate.pa[20] = 0;
        end
    endfunction

    // ------------------------------------------------------------------
    // Physical tags
    typedef struct packed {logic [20:0] tag; logic [1:0] st;} dpt_t;
    dpt_t dpt [256];
    logic [255:0] dv;                    // line valid
    logic [19:0] ipt [512];
    logic [511:0] iv;
    logic [15:0] lfsr;
    typedef struct packed {logic hit; logic [1:0] way; logic [1:0] st;} ph_t;
    function automatic ph_t dlook(input logic [31:5] pa);
        dlook = '0;
        for (int w = 0; w < 4; w++) if (dv[{pa[10:5], 2'(w)}] && dpt[{pa[10:5], 2'(w)}].tag == pa[31:11]) dlook = '{1'b1, 2'(w), dpt[{pa[10:5], 2'(w)}].st};
    endfunction
    function automatic logic [2:0] ilook(input logic [31:5] pa);
        ilook = 0;
        for (int w = 0; w < 4; w++) if (iv[{pa[11:5], 2'(w)}] && ipt[{pa[11:5], 2'(w)}] == pa[31:12]) ilook = {1'b1, 2'(w)};
    endfunction
    assign cptag[0] = dpt[{cla[0][10:5], cway[0]}].tag;
    assign cptag[1] = dpt[{cla[1][10:5], cway[1]}].tag;

    // ------------------------------------------------------------------
    typedef enum logic [4:0] {
        S_IDLE, S_DP, S_DLKWB, S_DBUS, S_FILL, S_WB, S_CBUS, S_WALK1, S_WALK1U, S_WALK2, S_WALK2U, S_WFILL, S_SNWB,
        S_IP, S_IPASS, S_XWB, S_XWBW, S_XBUS, S_CFILL
    } st_t;
    st_t st, ret;
    logic [31:0] pa;
    pat_t at;
    logic isf;                          // the walk is for a fetch
    logic [31:0] wla;
    logic wwr, wus;
    logic [31:0] pde, pte, pteadr;
    logic big;
    // Fill buffer
    logic [255:0] fb;
    logic [3:0] fbv;
    logic fdone, fnc, fwt, finv, fsh, first;
    logic [31:5] fpa;
    logic factive;
    // Replacement writeback buffer
    logic wbv;
    logic [31:5] wba;
    logic [255:0] wbd;
    logic [1:0] vway;
    logic lk;                           // locked sequence in progress
    logic [8:0] xi;
    logic [1:0] ib;
    // Instruction line under way
    logic ie, iesent, iedone, iestale;
    logic [31:3] iepa;
    logic ieus, iecd, iepcd, iepwt;
    logic iego, iejoin;                 // start: from S_IP, or while a data access waits for the bus
    // Posted writes under way, oldest first
    logic [1:0] wn;
    logic [1:0][31:5] wpq;
    logic [1:0] wpwt;
    logic post, wdone;
    logic sent;                         // the bus unit has the request of the current state
    logic beat, done;                   // answer to it
    logic quiet;                        // nothing is under way
    logic wbend, locked;
    logic icq, ipa;                     // the instruction line is that of `cq`, of `pa`

    xl_t dx, ix;
    ph_t dh, ch, sh, vh;
    logic [2:0] ih, si, ci, dup;
    logic [1:0] pcs, pcc, pcd_;
    logic dperm, iperm, dneed;
    logic [31:0] rdw;                   // requested bytes
    logic [255:0] fbn;
    logic step;                         // the state machine may move
    assign step = !sn.v;
    assign wbend = fdone || (!wbv && !sent);    // done, or an inquire cycle took the line
    assign locked = lk || st == S_WALK1U || st == S_WALK2U || (st == S_DBUS && dq.lock);
    assign beat = bs.beat && bs.kind == BK_D;
    assign done = bs.done && bs.kind == BK_D;
    assign wdone = bs.done && bs.kind == BK_W;
    assign quiet = !ie && wn == 0;
    assign icq = ie && iepa[31:5] == cq.pa[31:5];
    assign ipa = ie && iepa[31:5] == pa[31:5];
    ph_t jd, wd;
    logic [2:0] ji;
    assign jd = dlook(ix.pa[31:5]);
    assign ji = ilook(ix.pa[31:5]);
    assign wd = dlook(wpq[0]);
    // Instructions younger than a store must not come from its line before the
    // store is done (TRM p. 2-23; data sheet 18522F p. 36). A store is checked
    // when it retires; a line is not fetched while a retired store wants it.
    logic sbhit;
    logic ghit;                         // the line is gone, but its instructions may be under way
    logic [1:0] pq_v;
    logic [1:0][31:5] pq_pa;
    logic [2:0] sv0, sv1;

    assign sv0 = ilook(pq_pa[0]); assign sv1 = ilook(pq_pa[1]);
    k5_gone gone (.clk, .rst_n, .ev(ia_v && ia_ok && iv[{ia_set, ia_way}]), .ev_pa({ipt[{ia_set, ia_way}], ia_set}),
                  .pc_v, .pc_pa, .saved({sv1[2], sv0[2]}), .pq_v, .pq_pa, .t_n, .clear(restart), .look(rtl), .hit(ghit));
    always_comb begin
        sbhit = 0; rsmc = ghit;
        for (int i = 0; i < 4; i++) for (int k = 0; k < 2; k++) if (sbr[i] && sbl[i][k] == ix.pa[31:5]) sbhit = 1;
        for (int k = 0; k < 2; k++) begin
            for (int w = 0; w < 4; w++) if (iv[{rtl[k][11:5], 2'(w)}] && ipt[{rtl[k][11:5], 2'(w)}] == rtl[k][31:12]) rsmc = 1;
            for (int i = 0; i < 2; i++) if (pc_v[i] && pc_pa[i] == rtl[k]) rsmc = 1;
            if (ie && iepa[31:5] == rtl[k]) rsmc = 1;
            if ((st == S_IP || st == S_SNWB || st == S_IPASS) && pa[31:5] == rtl[k]) rsmc = 1;
            if (iack && ix.pa[31:5] == rtl[k]) rsmc = 1;
        end
    end
    // Another line than the data access, in neither cache, not about to be written
    assign iejoin = (st == S_DBUS || st == S_FILL || st == S_CFILL) && sent && !fdone && !dq.lock && step && !ie && iq.v && !lk && ix.hit && !iperm &&
                    !ji[2] && !jd.hit && ix.pa[31:5] != pa[31:5] && !sbhit;
    assign iego = st == S_IP && step && !ih[2] && !(dh.hit && dh.st == MM);
    logic [31:5] snpa;
    assign snpa = sn.pa;

    always_comb begin
        dx = xlate(dq.la, dq.phys || dq.io);
        ix = xlate({iq.la, 3'b0}, 1'b0);
        dperm = (dq.user && !dx.a.us) || (dq.wr && !dx.a.rw && (dq.user || wp));
        iperm = iq.user && !ix.a.us;
        dneed = dq.wr && !dx.a.d;       // the dirty bit must be set first
        dh = dlook(pa[31:5]);
        ch = dlook(cq.pa[31:5]);
        sh = dlook(snpa);
        ih = ilook(pa[31:5]);
        ci = ilook(cq.pa[31:5]);
        si = ilook(snpa);
        dup = 0;
        for (int w = 0; w < 4; w++) if (iv[{ia_set, 2'(w)}] && ipt[{ia_set, 2'(w)}] == ia_pa[31:12] && 2'(w) != ia_way) dup = {1'b1, 2'(w)};
        for (int i = 0; i < 2; i++) begin
            pcs[i] = pc_v[i] && pc_pa[i] == snpa;
            pcc[i] = pc_v[i] && pc_pa[i] == cq.pa[31:5];
            pcd_[i] = pc_v[i] && pc_pa[i] == pa[31:5];
        end
        fbn = fb;
        if (beat) fbn[{bs.q, 6'b0} +: 64] = bs.data;
        rdw = 32'(fbn >> {pa[4:0], 3'b0});
        // Victim way of a data cache fill
        vway = lfsr[1:0];
        for (int w = 3; w >= 0; w--) if (!dv[{pa[10:5], 2'(w)}]) vway = 2'(w);
        vh = '{dv[{pa[10:5], vway}], vway, dpt[{pa[10:5], vway}].st};
    end

    // ------------------------------------------------------------------
    // Bus request, array access and answers
    logic upd;
    logic [1:0] vq;                     // registered victim
    logic vnew;
    logic dq_phys;
    logic [3:0] werr;                   // {fault, user, write, present}
    logic tqm;                          // the array is one of this unit
    ph_t wh;
    always_comb begin
        bv = 0; bq = '0; ds = '0; cack = 0; is = '0; iack = 0; xdone = 0; xdata = fb[7:0]; smc = 0;
        mset = pa[10:5]; mway = dh.way; dwe = 0; dbe = '0; dwd = '0; twe = 0; twd = '0;
        ia_ok = 0; inv = 0; inva = 0; inv_set = pa[11:5]; inv_way = ih[1:0]; pc_inv = 0;
        upd = 0;
        bq.lock = 0; bq.pcd = at.pcd; bq.pwt = at.pwt;
        case (st)
            S_IDLE: begin
                mset = cq.pa[10:5]; mway = ch.way;
                dbe = 32'((32'd1 << cq.n) - 32'd1) << cq.pa[4:0];
                dwd = 256'(cq.data) << {cq.pa[4:0], 3'b0};
                if (cq.v && step && !cq.lock && ch.hit && (ch.st[1] || (cd && nw)) && ewbe_ok && wn == 0) begin
                    dwe = 1; cack = 1; upd = 1;
                end else if (!cq.v && !xq.v && ia_v && step && !dq.v && !tqm) begin
                    ia_ok = 1;
                    // The same physical line under another linear address
                    inv = dup[2]; inv_set = ia_set; inv_way = dup[1:0];
                end
                // Fetch requests are taken when nothing else waits.
                if (step && !cq.v && !xq.v && !tqm && !(dq.v) && !ia_v && !lk && iq.v && !ie && ix.hit && !iperm && !sbhit) iack = 1;
                if (step && !cq.v && !xq.v && !tqm && !(dq.v) && !ia_v && !lk && iq.v && !ie && ix.hit && iperm) begin
                    iack = 1; is.done = 1; is.fault = 1; is.err = 3'b101;
                end
                if (dq.v && step && !cq.v && !tqm) begin
                    if (dq.io) ;
                    else if (dx.hit && dperm) begin ds.v = 1; ds.fault = 1; ds.err = {dq.user, dq.wr, 1'b1}; end
                    else if (dq.spec && (!dx.hit || dneed)) begin ds.v = 1; ds.nack = 1; end
                end
            end
            S_DP: if (step) begin
                ds.pa = pa; ds.pcd = at.pcd; ds.pwt = at.pwt;
                rdw_from_line(ds.data);
                if (dq.lock) begin
                    // Without a read: only make the line ready for the locked cycles.
                    twe = dh.hit; ds.v = !dq.rd && !(dh.hit && dh.st == MM);
                end
                else if (dh.hit || !dq.rd) begin
                    ds.v = 1;
                    if (dh.hit && !dq.phys && !ddc) begin       // tag recovery
                        twe = 1; twd = '{1'b1, dq.la[31:11], at.us, at.rw, at.d, at.pwt, at.pcd};
                    end
                end else if (dq.spec) begin ds.v = 1; ds.nack = 1; end
            end
            S_DLKWB, S_SNWB, S_WB, S_XWBW: begin
                bv = !sent && bs.empty && wbv; bq.op = BR_WB; bq.addr = {wba, 5'b0}; bq.be = 8'hff; bq.data = wbd[63:0]; bq.pcd = 0; bq.pwt = 0;
            end
            S_DBUS: begin                              // single or I/O access
                bv = !sent && (!dq.lock || bs.empty);
                bq.op = dq.io ? (dq.out ? BR_IOW : BR_IOR) : BR_READ;
                bq.addr = pa; bq.lock = dq.lock; bq.split = dq.split;
                bq.be = 8'((9'd1 << dq.n) - 9'd1) << pa[2:0];
                bq.data = 64'(dq.data) << {pa[2:0], 3'b0};
                ds.pa = pa; ds.pcd = at.pcd; ds.pwt = at.pwt; ds.data = dq.io ? 32'(fb[63:0] >> {pa[2:0], 3'b0}) : 32'(fb >> {pa[4:0], 3'b0});
                if (fdone && step) ds.v = 1;
            end
            S_FILL: begin
                bv = !sent && !vnew; bq.op = BR_FILL; bq.addr = pa;
                bq.be = 8'((9'd1 << dq.n) - 9'd1) << pa[2:0];    // the bytes wanted: KEN# may make it a single transfer
                ds.pa = pa; ds.pcd = at.pcd; ds.pwt = at.pwt; ds.data = 32'(fb >> {pa[4:0], 3'b0});
                if (first && fbv != 0) ds.v = 1;
                mway = vnew ? vway : vq; if (vnew && step) twe = 1;
                if (fdone && step && !fnc && !finv) begin
                    dwe = 1; dbe = '1; dwd = fb;
                    twe = 1; twd = '{!dq_phys && !ddc, wla[31:11], at.us, at.rw, at.d, at.pwt, at.pcd};
                end
            end
            S_CFILL: begin                             // write allocation
                bv = !sent && !vnew; bq.op = BR_FILL; bq.addr = pa;
                bq.be = 8'((9'd1 << cq.n) - 9'd1) << pa[2:0];
                mway = vnew ? vway : vq; if (vnew && step) twe = 1;
                if (fdone && step && !fnc && !finv) begin
                    dwe = 1; dbe = '1; dwd = fb;
                    twe = 1; twd = '0;                 // the linear tag is restored by the next access
                end
            end
            S_CBUS: begin
                // A locked write waits for its end, any other one is posted.
                bv = cq.lock ? !sent : step && !icq; bq.op = BR_WRITE; bq.kind = cq.lock ? BK_D : BK_W; bq.addr = cq.pa; bq.lock = cq.lock; bq.last = cq.last; bq.split = cq.split;
                bq.be = 8'((9'd1 << cq.n) - 9'd1) << cq.pa[2:0];
                bq.data = cq.data << {cq.pa[2:0], 3'b0};
                bq.pcd = cq.pcd; bq.pwt = cq.pwt;
                mset = cq.pa[10:5]; mway = ch.way;
                dbe = 32'((32'd1 << cq.n) - 32'd1) << cq.pa[4:0];
                dwd = 256'(cq.data) << {cq.pa[4:0], 3'b0};
                inv_set = cq.pa[11:5]; inv_way = ci[1:0];
                if (cq.lock ? fdone && step : post) begin
                    cack = 1;
                    dwe = ch.hit;
                    inv = ci[2]; pc_inv = pcc; smc = ci[2] || pcc != 0;
                end
            end
            S_WALK1, S_WALK2: begin
                bv = !sent && !(wh.hit && wh.st == MM); bq.op = BR_READ; bq.addr = pteadr;
                mset = pteadr[10:5]; mway = wh.way; bq.be = pteadr[2] ? 8'hf0 : 8'h0f;
                bq.pcd = st == S_WALK1 ? cr3_pcd : pde[4]; bq.pwt = st == S_WALK1 ? cr3_pwt : pde[3];
            end
            S_WALK1U, S_WALK2U: begin                  // locked read-modify-write of the table entry
                bv = !sent && (!first || bs.empty); bq.op = first ? BR_READ : BR_WRITE; bq.addr = pteadr; bq.be = pteadr[2] ? 8'hf0 : 8'h0f; bq.lock = 1; bq.last = !first;
                bq.data = {2{st == S_WALK1U ? pde : pte}};
                mset = pteadr[10:5]; mway = wh.way; twe = fdone && step && wh.hit;
            end
            S_WFILL: if (isf) begin
                if (step && werr[3]) begin iack = 1; is.done = 1; is.fault = 1; is.err = werr[2:0]; end
            end else if (step && werr[3]) begin ds.v = 1; ds.fault = 1; ds.err = werr[2:0]; end
            S_IP: if (step && !ih[2]) twe = dh.hit;
            else if (step) begin is.done = 1; is.ihit = 1; is.way = ih[1:0]; is.us = at.us; is.pa = pa[31:5]; end
            S_IPASS: begin
                is.beat = step; is.q = ib; is.data = wbd[{ib, 6'b0} +: 64]; is.pa = pa[31:5]; is.us = at.us;
                is.nc = cd || at.pcd || dic || iestale;
                is.done = ib == 3 && step;
            end
            S_XWB: begin mset = xi[7:2]; mway = xi[1:0]; if (xi[8]) begin inva = step; xdone = step; end end
            S_XBUS: begin
                bv = !sent && bs.empty; bq.op = xq.op == X_INTA ? BR_INTA : BR_SPEC; bq.addr = xq.addr; bq.be = xq.be; bq.data = {32'b0, xq.data};
                if (fdone && step) xdone = 1;
            end
            default: ;
        endcase
        if (iejoin) iack = 1;
        if (st == S_IDLE && step && xq.v && !cq.v && quiet && (xq.op == X_INVD || xq.op == X_SYNC)) begin xdone = 1; inva = xq.op == X_INVD; end
        if (tdone) begin
            mset = tq.ptr[18:13]; mway = tq.ptr[29:28];
            dbe = 32'hf << {tq.ptr[12:10], 2'b0}; dwd = {8{tq.data}};
            twd = '{tq.data[21], tq.data[20:0], tq.data[24], tq.data[23], tq.data[25], tq.data[26], tq.data[27]};
            dwe = tq.w && (tq.ptr[7:0] == 8'he0 || tq.ptr[7:0] == 8'h00); twe = tq.w && tq.ptr[7:0] == 8'he1;
        end
        // The instruction line
        if (!bv && ie && !iesent && !locked) begin
            bv = 1; bq = '0; bq.op = iecd ? BR_CODE : BR_CODEFILL; bq.kind = BK_I; bq.addr = {iepa, 3'b0}; bq.be = 8'hff; bq.pcd = iepcd; bq.pwt = iepwt;
        end
        if (ie) begin
            is.beat = bs.beat && bs.kind == BK_I; is.q = bs.q; is.data = bs.data; is.nc = bs.nc || iestale; is.pa = iepa[31:5]; is.us = ieus;
            is.done = iedone && step;
        end
        // Inquire cycles
        sr = '0;
        if (sn.v) begin
            mset = snpa[10:5]; mway = sh.way; dwe = 0; twe = sn.inv && sh.hit; twd = '0;
            sr.hit = sh.hit || si[2] || (wbv && wba == snpa) || pcs != 0;
            sr.hitm = (sh.hit && sh.st == MM) || (wbv && wba == snpa);
            sr.line = wbv && wba == snpa ? wbd : mline;
            inv = sn.inv && si[2]; inv_set = snpa[11:5]; inv_way = si[1:0];
            pc_inv = sn.inv ? pcs : 2'b00;
            smc = sn.inv && (si[2] || pcs != 0);      // flushes the pipeline (data sheet p. 36)
        end
    end
    task automatic rdw_from_line(output logic [31:0] v);
        v = 32'(mline >> {pa[4:0], 3'b0});
    endtask
    assign idle = st == S_IDLE && !cq.v && !dq.v && quiet;
    assign post = st == S_CBUS && !cq.lock && step && !icq && bs.ready;

    // ------------------------------------------------------------------
    task automatic startbus;
        sent <= 0; fdone <= 0; fbv <= 0; fnc <= 0; fwt <= 0; finv <= 0; fsh <= 0;
    endtask
    logic [31:0] ent;                   // table entry just read
    assign ent = pteadr[2] ? fb[{pteadr[4:3], 6'd32} +: 32] : fb[{pteadr[4:3], 6'd0} +: 32];
    // ------------------------------------------------------------------
    // Array access, SDG 20007E tables A-3 to A-6 and A-11 to A-18
    logic [7:0] tdt, ttl;               // data cache tag, TLB entry
    logic [8:0] tit;
    assign tdt = {tq.ptr[18:13], tq.ptr[29:28]};
    assign tit = {tq.ptr[19:13], tq.ptr[29:28]};
    assign ttl = {1'b0, tq.ptr[12:8], tq.ptr[29:28]};
    assign tqm = tq.v && !(tq.ptr[7:0] >= 8'he4 && tq.ptr[7:0] <= 8'he7);
    assign tdone = st == S_IDLE && step && tqm && quiet;
    always_comb begin
        t4k_t e;
        t4m_t m;
        e = tk[ttl[6:0]]; m = tm[tq.ptr[29:28]];
        case (tq.ptr[7:0])
            8'h00, 8'he0: tdata = mline[{tq.ptr[12:10], 5'b0} +: 32];
            // ASSUMPTION A10: the WB bit of Models 1 to 3 shows a line in write-back state.
            8'he1: tdata = {3'b0, MODEL != 0 && dv[tdt] && dpt[tdt].st[1], mtag.pcd, mtag.pwt, mtag.d, mtag.us, mtag.rw, 1'b0, mtag.v, mtag.tag};
            8'hec: tdata = {9'b0, dv[tdt] ? dpt[tdt].st : 2'b00, dpt[tdt].tag};
            8'hed: tdata = {11'b0, iv[tit], ipt[tit]};
            8'he8: tdata = {10'b0, e.a.pcd, e.a.pwt, e.pa};
            8'he9: tdata = {12'b0, e.a.g, e.a.d, e.a.us, e.a.rw, tkv[ttl[6:0]], e.tag};
            8'hea: tdata = {20'b0, m.a.pcd, m.a.pwt, m.pa};
            8'heb: tdata = {17'b0, m.a.g, m.a.d, m.a.us, m.a.rw, tmv[tq.ptr[29:28]], m.tag};
            default: tdata = 0;
        endcase
        if (!tdone) tdata = 0;
    end
    task automatic arraywr;
        case (tq.ptr[7:0])
            8'hec: begin dpt[tdt] <= '{tq.data[20:0], tq.data[22:21]}; dv[tdt] <= tq.data[22:21] != 0; end
            8'hed: begin iv[tit] <= tq.data[20]; ipt[tit] <= tq.data[19:0]; end
            8'he8: begin tk[ttl[6:0]].a.pcd <= tq.data[21]; tk[ttl[6:0]].a.pwt <= tq.data[20]; tk[ttl[6:0]].pa <= tq.data[19:0]; end
            8'he9: begin
                {tk[ttl[6:0]].a.g, tk[ttl[6:0]].a.d, tk[ttl[6:0]].a.us, tk[ttl[6:0]].a.rw} <= tq.data[19:16];
                tkv[ttl[6:0]] <= tq.data[15]; tk[ttl[6:0]].tag <= tq.data[14:0];
            end
            8'hea: begin tm[tq.ptr[29:28]].a.pcd <= tq.data[11]; tm[tq.ptr[29:28]].a.pwt <= tq.data[10]; tm[tq.ptr[29:28]].pa <= tq.data[9:0]; end
            8'heb: begin
                {tm[tq.ptr[29:28]].a.g, tm[tq.ptr[29:28]].a.d, tm[tq.ptr[29:28]].a.us, tm[tq.ptr[29:28]].a.rw} <= tq.data[14:11];
                tmv[tq.ptr[29:28]] <= tq.data[10]; tm[tq.ptr[29:28]].tag <= tq.data[9:0];
            end
            default: ;
        endcase
    endtask
    // Not the entry filled last: a locked operand in two pages needs both.
    logic [1:0] tml, tmw;
    assign tmw = lfsr[1:0] == tml ? lfsr[1:0] + 2'd1 : lfsr[1:0];
    logic wflt;
    assign wh = dlook(pteadr[31:5]);
    always_ff @(posedge clk) begin
        lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        // Beats arrive whatever the state machine does.
        if (beat) begin fb <= fbn; fbv[bs.q] <= 1; if (bs.nc) fnc <= 1; end
        if (done) begin fdone <= 1; if (bs.wt) fwt <= 1; end
        if (bv && bs.ready) begin
            if (bq.kind == BK_D) sent <= 1;
            if (bq.kind == BK_I) iesent <= 1;
        end
        if (bs.done && bs.kind == BK_I) iedone <= 1;
        if (is.done && ie) ie <= 0;
        // The end of a posted write: a shared line that WB/WT# allows to be written back is exclusive now.
        if (wdone) begin
            wpq[0] <= wpq[1]; wpwt[0] <= wpwt[1];
            if (wd.hit && wd.st == MS && !bs.wt && !wpwt[0]) dpt[{wpq[0][10:5], wd.way}].st <= ME;
        end
        if (post) begin wpq[wn[0] && !wdone] <= cq.pa[31:5]; wpwt[wn[0] && !wdone] <= cq.pwt; end
        wn <= wn + 2'(post) - 2'(wdone);
        if (st == S_IP) iestale <= 0;
        if (iejoin || iego) begin
            ie <= 1; iesent <= 0; iedone <= 0; iestale <= 0;
            iepa <= iejoin ? ix.pa[31:3] : pa[31:3];
            {ieus, iepcd, iepwt} <= iejoin ? {ix.a.us, ix.a.pcd, ix.a.pwt} : {at.us, at.pcd, at.pwt};
            iecd <= cd || dic || (iejoin ? ix.a.pcd : at.pcd);
        end
        if (st == S_FILL && ds.v) first <= 0;
        if (step) case (st)
            S_IDLE: begin
                startbus;
                first <= 1;
                if (tqm) begin                         // no store waits behind an array access
                    if (tdone && tq.w) arraywr;
                end else if (cq.v) begin
                    if (upd) dpt[{cq.pa[10:5], ch.way}].st <= MM;
                    else if (ewbe_ok && !(!cq.lock && ch.hit && (ch.st[1] || (cd && nw)))) begin
                        pa <= cq.pa; at <= '{1'b1, 1'b1, 1'b1, 1'b0, cq.pwt, cq.pcd};
                        if (!ch.hit && wa_ok && !cq.lock && !cq.pcd && !cd && !ddc && !ci[2] && pcc == 0 && !icq) begin st <= S_CFILL; vnew <= 1; end
                        else st <= S_CBUS;
                    end
                end else if (xq.v) begin
                    if (!quiet) ;
                    else if (xq.op == X_WBINVD) begin st <= S_XWB; xi <= 0; end
                    else if (xq.op == X_BUS || xq.op == X_INTA) st <= S_XBUS;
                    if (quiet && xq.op == X_INVD) begin dv <= '0; iv <= '0; end
                end else if (dq.v) begin
                    pa <= dx.pa; at <= dx.a; dq_phys <= dq.phys; wla <= dq.la; isf <= 0; wwr <= dq.wr; wus <= dq.user;
                    if (dq.io) begin st <= S_DBUS; pa <= dq.la; at <= '{1'b1, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0}; end
                    else if (!ds.v) begin
                        if (dx.hit && !dneed) st <= S_DP;
                        else begin st <= S_WALK1; pteadr <= {cr3, dq.la[31:22], 2'b0}; end
                    end
                end else if (ia_v) begin
                    if (dup[2]) iv[{ia_set, dup[1:0]}] <= 0;
                    iv[{ia_set, ia_way}] <= 1; ipt[{ia_set, ia_way}] <= ia_pa[31:12];
                end else if (iq.v && !ie && !lk) begin
                    pa <= ix.pa; at <= ix.a; wla <= {iq.la, 3'b0}; isf <= 1; wwr <= 0; wus <= iq.user;
                    if (ix.hit) begin if (!iperm && !sbhit) st <= S_IP; end
                    else if (iwalk) begin st <= S_WALK1; pteadr <= {cr3, iq.la[31:22], 2'b0}; end
                end
            end
            S_DP: if (dq.lock) begin
                if (dh.hit) begin
                    dv[{pa[10:5], dh.way}] <= 0;
                    if (dh.st == MM) begin wba <= pa[31:5]; wbd <= mline; wbv <= 1; end
                end
                startbus;
                st <= ds.v ? S_IDLE : dh.hit && dh.st == MM ? S_DLKWB : S_DBUS;
            end else if (ds.v) st <= S_IDLE;
            else begin
                startbus;
                // A line that also holds cached instructions is read without caching it.
                if (cd || at.pcd || ddc || ih[2] || pcd_ != 0 || ipa) st <= S_DBUS;
                else begin st <= S_FILL; vnew <= 1; end
            end
            S_DLKWB: if (wbend) begin wbv <= 0; startbus; st <= dq.rd ? S_DBUS : S_DP; end
            S_DBUS: if (fdone) begin st <= S_IDLE; if (dq.lock && !dq.io) lk <= 1; end
            S_FILL, S_CFILL: if (vnew) begin
                vnew <= 0; vq <= vway;
                if (vh.hit) begin
                    dv[{pa[10:5], vway}] <= 0;
                    if (vh.st == MM) begin wba <= {dpt[{pa[10:5], vway}].tag, pa[10:5]}; wbd <= mline; wbv <= 1; end
                end
            end else if (fdone && !(st == S_FILL && first && fbv == 0)) begin
                if (!fnc && !finv) begin
                    dv[{pa[10:5], vq}] <= 1; dpt[{pa[10:5], vq}] <= '{pa[31:11], fwt || at.pwt || fsh ? MS : ME};
                end
                startbus;
                // A write that could not allocate goes to the bus.
                if (st == S_CFILL) ret <= fnc || finv ? S_CBUS : S_IDLE; else ret <= S_IDLE;
                st <= wbv ? S_WB : st == S_CFILL && (fnc || finv) ? S_CBUS : S_IDLE;
            end
            S_WB: if (wbend) begin wbv <= 0; startbus; st <= ret; end
            S_CBUS: if (cq.lock ? fdone : post) begin
                st <= S_IDLE;
                if (ci[2]) iv[{cq.pa[11:5], ci[1:0]}] <= 0;
                if (cq.last) lk <= 0;
            end
            // Table walk. The entry is always read from memory; a modified
            // copy in the data cache is written back first.
            S_WALK1, S_WALK2: begin
                if (wh.hit && wh.st == MM) begin
                    wba <= pteadr[31:5]; wbd <= mline; wbv <= 1; dpt[{pteadr[10:5], wh.way}].st <= ME;
                    ret <= st; st <= S_WB;
                end else if (fdone) begin
                    startbus; first <= 1;
                    if (st == S_WALK1) begin
                        pde <= ent; big <= pse && ent[7];
                        if (!ent[0]) begin werr <= {1'b1, wus, wwr, 1'b0}; st <= S_WFILL; end
                        else if (pse && ent[7]) begin
                            pde <= ent | 32'h20 | (wwr ? 32'h40 : 32'h0);
                            werr <= {(wus && !ent[2]) || (wwr && !ent[1] && (wus || wp)), wus, wwr, 1'b1};
                            if (!((wus && !ent[2]) || (wwr && !ent[1] && (wus || wp))) && (!ent[5] || (wwr && !ent[6]))) st <= S_WALK1U;
                            else st <= S_WFILL;
                        end else begin
                            pde <= ent | 32'h20;
                            if (!ent[5]) st <= S_WALK1U;
                            else begin st <= S_WALK2; pteadr <= {ent[31:12], wla[21:12], 2'b0}; end
                        end
                    end else begin
                        pte <= ent | 32'h20 | (wwr ? 32'h40 : 32'h0);
                        werr <= {!ent[0] || wflt, wus, wwr, ent[0]};
                        if (ent[0] && !wflt && (!ent[5] || (wwr && !ent[6]))) st <= S_WALK2U; else st <= S_WFILL;
                    end
                end
            end
            S_WALK1U, S_WALK2U: if (fdone) begin
                startbus; first <= 0;
                if (wh.hit) dv[{pteadr[10:5], wh.way}] <= 0;
                if (!first) begin
                    if (st == S_WALK1U && !big) begin st <= S_WALK2; pteadr <= {pde[31:12], wla[21:12], 2'b0}; end
                    else st <= S_WFILL;
                end
            end
            S_WFILL: begin
                st <= S_IDLE;                          // the request finds its translation now
                if (!werr[3]) begin
                    if (big) begin
                        tml <= tmw;
                        tmv[tmw] <= 1;
                        tm[tmw] <= '{wla[31:22], pde[31:22], '{pde[2], pde[1], pde[6], pde[8] && pge, pde[3], pde[4]}};
                    end else begin
                        logic [1:0] w;
                        w = lfsr[1:0];
                        for (int k = 0; k < 4; k++) begin
                            if (!tkv[{wla[16:12], 2'(k)}]) w = 2'(k);
                        end
                        for (int k = 0; k < 4; k++)        // replace the entry whose dirty bit was clear
                            if (tkv[{wla[16:12], 2'(k)}] && tk[{wla[16:12], 2'(k)}].tag == wla[31:17]) w = 2'(k);
                        tkv[{wla[16:12], w}] <= 1;
                        tk[{wla[16:12], w}] <= '{wla[31:17], pte[31:12], '{pde[2] && pte[2], pde[1] && pte[1], pte[6], pte[8] && pge, pte[3], pte[4]}};
                    end
                    for (int k = 0; k < 4; k++) if (big && 2'(k) != tmw && tm[k].tag == wla[31:22]) tmv[k] <= 0;
                end
            end
            S_IP: if (ih[2]) st <= S_IDLE;
            else begin
                startbus;
                if (dh.hit) dv[{pa[10:5], dh.way}] <= 0;
                if (dh.hit && dh.st == MM) begin wba <= pa[31:5]; wbd <= mline; wbv <= 1; ib <= pa[4:3]; st <= S_SNWB; end
                else st <= S_IDLE;
            end
            S_SNWB: if (wbend) begin wbv <= 0; startbus; ib <= 0; st <= S_IPASS; end
            S_IPASS: begin ib <= ib + 2'd1; if (ib == 3) st <= S_IDLE; end
            S_XWB: begin
                startbus;
                if (xi[8]) begin dv <= '0; iv <= '0; st <= S_IDLE; end
                else begin
                    xi <= xi + 9'd1;
                    if (dv[xi[7:0]] && dpt[xi[7:0]].st == MM) begin
                        wba <= {dpt[xi[7:0]].tag, xi[7:2]}; wbd <= mline; wbv <= 1; dpt[xi[7:0]].st <= ME; st <= S_XWBW;
                    end
                end
            end
            S_XWBW: if (wbend) begin wbv <= 0; st <= S_XWB; end
            S_XBUS: if (fdone) st <= S_IDLE;
            default: st <= S_IDLE;
        endcase
        // Inquire cycle: new state of the line
        if (sn.v) begin
            if (sh.hit) begin
                if (sn.inv) dv[{snpa[10:5], sh.way}] <= 0; else dpt[{snpa[10:5], sh.way}].st <= MS;
            end
            if (sn.inv && (ie ? iepa[31:5] : pa[31:5]) == snpa) iestale <= 1;
            if (sn.inv && si[2]) iv[{snpa[11:5], si[1:0]}] <= 0;
            if ((st == S_FILL || st == S_CFILL) && pa[31:5] == snpa) begin if (sn.inv) finv <= 1; else fsh <= 1; end
            if (wbv && wba == snpa && !(sent || (bv && bs.ready))) begin wbv <= 0; end
        end
        // TLB invalidation
        if (tlbf) begin
            for (int i = 0; i < 128; i++) if (tlbg || !tk[i].a.g) tkv[i] <= 0;
            for (int i = 0; i < 4; i++) if (tlbg || !tm[i].a.g) tmv[i] <= 0;
        end
        if (ilpg) begin
            for (int w = 0; w < 4; w++) begin
                if (tk[{ilpg_la[16:12], 2'(w)}].tag == ilpg_la[31:17]) tkv[{ilpg_la[16:12], 2'(w)}] <= 0;
                if (tm[w].tag == ilpg_la[31:22]) tmv[w] <= 0;
            end
        end
        if (!rst_n) begin
            st <= S_IDLE; tml <= 0; dv <= '0; iv <= '0; tkv <= '0; tmv <= '0; wbv <= 0; lk <= 0; vnew <= 0; lfsr <= 16'h1; fdone <= 0; fbv <= 0; first <= 0; sent <= 0; ie <= 0; iesent <= 0; iedone <= 0; iestale <= 0; wn <= 0;
        end
    end
    assign wflt = (wus && !(ent[2] && pde[2])) || (wwr && !(ent[1] && pde[1]) && (wus || wp));
    assign bline = wbd;
    assign wa_pa = cq.pa;
endmodule
