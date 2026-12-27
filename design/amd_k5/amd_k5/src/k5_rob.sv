// Reorder buffer, register file, dispatch and retirement (TRM 18524C sec.
// 2.2.3 to 2.2.5). Up to four ROPs per clock enter the 16-entry buffer and
// the reservation stations; up to four leave it in program order. Operands
// are found by an associative search of the buffer, newest entry first,
// per byte lane of the integer registers and per flag group.
module k5_rob
    import k5_pkg::*;
    import k5_sys_pkg::*;
    import k5_uaddr_pkg::*;
(
    input  logic        clk, rst_n,
    // ROP queue
    input  rop_t [3:0]  q,
    input  logic [3:0]  q_n,
    output logic [2:0]  q_pop,
    output logic        empty, srbusy,
    // Reservation stations
    output rs_t         d_alu0, d_alu1, d_bru,
    output rs_t [1:0]   d_ls, d_fpu,
    input  logic [2:0]  c_alu0, c_alu1, c_bru, c_ls, c_fpu,
    input  logic        fpu_pop,
    input  logic [15:0] fcw,
    // Results
    input  res_t [4:0]  res,
    input  logic [1:0][31:0] lsea,      // effective addresses of the load/store results
    input  logic [15:0] sdok,
    input  logic        nkset,
    input  logic [3:0]  nktag,
    output logic [15:0] old,
    output logic        stret,
    // Branch unit
    input  logic        bad, ubr_bad,
    input  logic [3:0]  btag,
    input  logic [31:0] beip,
    input  fpst_t       bfst,
    // Restart
    output logic [15:0] kill,
    output logic        flush,          // front end
    output logic        flushx,         // some ROPs are cancelled
    output logic [31:0] flush_eip,
    output fpst_t       flush_fst,
    output logic        flush_arch,
    output logic        ev,
    output logic [11:0] ev_addr,
    output logic [7:0]  ev_mrm,
    output logic [31:0] ev_neip,
    // Special registers
    output logic        we,
    output logic [7:0]  wa,
    output logic [31:0] wd,
    output logic        eipwn,         // EIP written by the instruction still open after this clock
    output logic        eipv,
    output logic [31:0] eipn,
    output logic        done,
    output logic        evload,
    output logic [7:0]  evvec,
    output logic [15:0] everr,
    output logic [3:0]  evist,
    // ASSUMPTION A18: faults push RF = 1, as on the 386 and 486.
    output logic        evrf,
    output logic        cr2v,
    output logic [31:0] cr2n,
    output logic [3:0]  dr6set,
    output logic        dr6bs, dr6bd,
    output logic        iov, ioin,
    output logic [15:0] iop,
    output logic        fpv,
    output logic [10:0] fpop,
    output logic [31:0] fpip,
    output logic        fdv,
    output logic [31:0] fda,
    output logic [15:0] fdsn,
    output logic        fxv,
    output logic [13:0] fx,
    output logic        fstv,
    output fpst_t       fstn,
    output logic [7:0][1:0] ftagc,
    output logic [31:0] r_esi, r_ecx, r_edi,
    input  logic [31:0] cr0, cr4, efl, aeip,
    input  seg_t [12:0] seg,
    input  logic        fes, dlv, eipw, nmim, smm,
    input  logic [7:0]  ovec,
    input  logic        ovx,           // ... that is an exception, not an interrupt
    input  logic [1:0]  inhib, inht,
    input  fpst_t       afst,
    output logic        haltclr, smi_halt,
    // Interrupts, latched by the pin logic
    input  logic        i_init, i_nmi, i_smi, i_flush, i_mc, i_intr, i_stop, i_rs, i_smc, ignne,
    input  logic        rsmc,           // the store that retires next writes instructions
    input  logic        sbempty,
    output logic        t_init, t_nmi, t_smi, t_flush, t_mc, t_smc,
    output logic        ferr,
    // System unit
    output creqop_t     cop,
    input  logic        cdone,
    output logic [31:0] csrc, ctgt,
    output logic [15:0] ccs,
    input  logic        btrace,         // branch trace messages enabled
    input  logic        halted, shut,
    // Trace for the testbench: instructions completed in this clock
    output logic [2:0]  t_n,
    output logic [3:0][5:0] t_f,        // arithmetic flags after each of them
    output logic        t_ev
);
    // ------------------------------------------------------------------
    typedef struct packed {
        logic        done;
        rop_t        r;
        logic [40:0] d;
        logic [5:0]  f;
        logic        fault;
        logic [4:0]  vec;
        logic [15:0] err;
        logic [3:0]  dbg;
        logic        fp;
        logic [13:0] fx;
        logic [31:0] ea;
        logic        nk;
    } ent_t;
    ent_t rob [16];
    logic [3:0] hd;
    logic [4:0] rc;                     // entries in use
    logic [63:0][40:0] rf;
    logic [5:0] af, uf;                 // architectural and microcode flags
    logic [7:0] fz;                     // low half zero, by FP register

    // Result bus of each entry in this clock
    logic [15:0] rv;
    logic [15:0][2:0] rk;
    always_comb begin
        rv = 0; rk = '0;
        for (int k = 0; k < 5; k++) if (res[k].v) begin rv[res[k].tag] = 1; rk[res[k].tag] = 3'(k); end
    end

    // Byte lanes: [7:0], [15:8], [40:16]. Only the integer registers have
    // partial writes.
    function automatic logic [2:0] lanes(input logic [5:0] g, input logic [1:0] s, input logic h);
        if (g[5:3] != 0) return 3'b111;
        return s == 0 ? (h ? 3'b010 : 3'b001) : s == 1 ? 3'b011 : 3'b111;
    endfunction
    function automatic logic [2:0] need(input logic [5:0] g, input logic [1:0] s, input logic h);
        if (g[5:3] != 0) return 3'b111;     // temporaries carry extra bits (shift counts)
        return s == 0 ? (h ? 3'b010 : 3'b001) : s == 1 ? 3'b011 : 3'b111;
    endfunction

    // ------------------------------------------------------------------
    // Operand search
    typedef struct packed {logic ok, rdy, fp; logic [3:0] tag; logic [40:0] v;} opd_t;
    function automatic opd_t find(input logic en, input logic [5:0] g, input logic [2:0] nd, input logic [2:0] slot);
        logic [2:0] left, w;
        logic [3:0] t;
        logic [40:0] v;
        logic pend, src;
        find = '0; find.ok = 1; find.rdy = 1;
        left = nd; pend = 0; src = 0;
        if (en) begin
            // earlier ROPs of the same group, then the buffer from its tail
            for (int j = 3; j >= 0; j--) if (3'(j) < slot && left != 0 && q[j].dv && q[j].dst == g) begin
                w = lanes(q[j].dst, q[j].sz, q[j].dhi) & left;
                if (w != 0) begin
                    if (src || w != left) find.ok = 0;
                    pend = 1; src = 1; find.tag = hd + rc[3:0] + 4'(j); left = left & ~w;
                end
            end
            for (int j = 15; j >= 0; j--) begin
                t = hd + 4'(j);
                if (5'(j) < rc && left != 0 && rob[t].r.dv && rob[t].r.dst == g) begin
                    w = lanes(rob[t].r.dst, rob[t].r.sz, rob[t].r.dhi) & left;
                    if (w != 0) begin
                        if (rob[t].done || rv[t]) begin
                            v = rob[t].done ? rob[t].d : res[rk[t]].d;
                            if (!rob[t].done && res[rk[t]].fp) find.fp = 1;
                            if (w[0]) find.v[7:0] = v[7:0];
                            if (w[1]) find.v[15:8] = v[15:8];
                            if (w[2]) find.v[40:16] = v[40:16];
                            if (pend) find.ok = 0;
                        end else begin
                            if (src || w != left) find.ok = 0;
                            pend = 1; find.tag = t;
                        end
                        src = 1;
                        left = left & ~w;
                    end
                end
            end
            if (left != 0 && pend) find.ok = 0;
            if (left[0]) find.v[7:0] = rf[g][7:0];
            if (left[1]) find.v[15:8] = rf[g][15:8];
            if (left[2]) find.v[40:16] = rf[g][40:16];
        end
        find.rdy = !pend;
    endfunction
    // Flags, by group {U, SZAP, OF, CF}
    function automatic logic [5:0] fmask(input logic [3:0] g);
        return {g[1] | g[3], {4{g[2] | g[3]}}, g[0] | g[3]};
    endfunction
    function automatic opd_t findf(input logic [3:0] nd, input logic [2:0] slot);
        logic [3:0] left, w, t;
        logic pend, src;
        logic [5:0] v, m;
        findf = '0; findf.ok = 1;
        left = nd; pend = 0; src = 0;
        for (int j = 3; j >= 0; j--) if (3'(j) < slot && (q[j].fw & left) != 0) begin
            w = q[j].fw & left;
            if (src || w != left) findf.ok = 0;
            pend = 1; src = 1; findf.tag = hd + rc[3:0] + 4'(j); left = left & ~w;
        end
        for (int j = 15; j >= 0; j--) begin
            t = hd + 4'(j);
            if (5'(j) < rc && (rob[t].r.fw & left) != 0) begin
                w = rob[t].r.fw & left;
                if (rob[t].done || rv[t]) begin
                    v = rob[t].done ? rob[t].f : res[rk[t]].f; m = fmask(w);
                    findf.v[5:0] = (findf.v[5:0] & ~m) | (v & m);
                    if (pend) findf.ok = 0;
                end else begin
                    if (src || w != left) findf.ok = 0;
                    pend = 1; findf.tag = t;
                end
                src = 1;
                left = left & ~w;
            end
        end
        if (left != 0 && pend) findf.ok = 0;
        m = fmask(left);
        findf.v[5:0] = (findf.v[5:0] & ~m) | ((left[3] ? uf : af) & m);
        findf.rdy = !pend;
    endfunction

    // ------------------------------------------------------------------
    // Dispatch
    logic srb;                          // special register writes in the buffer
    logic stop_disp;
    always_comb begin
        srb = 0;
        for (int j = 0; j < 16; j++) if (5'(j) < rc && rob[hd + 4'(j)].r.unit == U_BRU && rob[hd + 4'(j)].r.op == B_WRSR) srb = 1;
    end
    assign srbusy = srb;
    assign empty = rc == 0;
    rs_t [3:0] n;
    always_comb begin
        logic stop, sr, okd;
        logic [1:0] a0, a1, br, fp;
        logic [2:0] ls;
        opd_t oa, ob, of;
        logic to1;
        logic [2:0] pos;
        q_pop = 0; stop = stop_disp; sr = srb;
        a0 = 0; a1 = 0; br = 0; fp = 0; ls = 0;
        d_alu0 = '0; d_alu1 = '0; d_bru = '0; d_ls = '0; d_fpu = '0; n = '0;
        for (int i = 0; i < 4; i++) begin
            // Both halves of an FPU operation read the registers as they were
            // before the first half: IMUL EDI,EDI must not wait for itself.
            pos = 3'(i) - 3'(q[i].unit == U_FPU && fp == 1);
            oa = find(q[i].av, q[i].a, need(q[i].a, q[i].asz, q[i].ahi), pos);
            ob = find(q[i].bv && !q[i].bimm, q[i].b, need(q[i].b, q[i].bsz, q[i].bhi), pos);
            of = findf(q[i].fr, pos);
            n[i].v = 1; n[i].tag = hd + rc[3:0] + 4'(i); n[i].r = q[i];
            n[i].ar = oa.rdy; n[i].at = oa.tag; n[i].a = oa.v; n[i].ac = oa.fp;
            n[i].br = ob.rdy; n[i].bt = ob.tag; n[i].b = q[i].bimm ? {9'b0, q[i].imm} : ob.v; n[i].bc = ob.fp;
            n[i].fr = of.rdy; n[i].ft = of.tag; n[i].f = of.v[5:0];
            to1 = q[i].unit == U_ALU1 || (q[i].unit == U_ALU && (c_alu0 + 3'(a0) >= 2 || a0 != 0 || (a1 == 0 && c_alu1 < c_alu0)));
            okd = 4'(i) < q_n && rc + 5'(i) < 16 && oa.ok && ob.ok && of.ok && !(q[i].ser && (rc != 0 || i != 0));
            case (q[i].unit)
                U_ALU, U_ALU0, U_ALU1: if (to1 ? a1 != 0 || c_alu1 >= 2 : a0 != 0 || c_alu0 >= 2) okd = 0;
                U_BRU: if (br != 0 || c_bru >= 2) okd = 0;
                U_LD, U_ST: if (ls >= 2 || c_ls + ls >= 4) okd = 0;
                U_FPU: if (fp == 0) begin
                    // both halves enter together, into an empty station
                    if (i == 3 || 4'(i) + 1 >= q_n || rc + 5'(i) + 1 >= 16 || !(c_fpu <= 2 || fpu_pop)) okd = 0;
                end else if (fp >= 2) okd = 0;
                default: ;
            endcase
            if (sr && !(q[i].unit == U_ALU || q[i].unit == U_ALU0 || q[i].unit == U_ALU1 || q[i].unit == U_NONE ||
                        (q[i].unit == U_BRU && q[i].op == B_WRSR))) okd = 0;
            if (!okd) stop = 1;
            if (!stop) begin
                q_pop = 3'(i) + 3'd1;
                case (q[i].unit)
                    U_ALU, U_ALU0, U_ALU1: if (to1) begin d_alu1 = n[i]; a1 = 1; end else begin d_alu0 = n[i]; a0 = 1; end
                    U_BRU: begin d_bru = n[i]; br = 1; if (q[i].op == B_WRSR) sr = 1; end
                    U_LD, U_ST: begin d_ls[ls[0]] = n[i]; ls = ls + 1; end
                    U_FPU: begin d_fpu[fp[0]] = n[i]; fp = fp + 1; end
                    default: ;
                endcase
            end
        end
        // A lone first half stays in the queue.
        if (fp == 1) begin d_fpu = '0; q_pop = q_pop - 3'd1; end
    end

    // ------------------------------------------------------------------
    // Age and speculation. While an event waits, no access that cannot be
    // cancelled starts beyond the next instruction boundary.
    logic bnd;                          // at an instruction boundary (or inside REP)
    logic evwait;
    assign evwait = (i_mc && !dlv && !shut) || i_rs || i_flush || (i_smi && !smm) || i_init || (i_nmi && !nmim) || (i_intr && efl[9] && !shut) || i_stop || i_smc;
    logic itf, itfq, fresh;             // TF at the start of the current instruction
    logic nkany;                        // an access that cannot be cancelled is under way
    logic pend;                         // a restart follows in the next clock
    always_comb begin
        nkany = 0;
        for (int j = 0; j < 16; j++) if (5'(j) < rc && rob[hd + 4'(j)].nk) nkany = 1;
    end
    always_comb begin
        logic ok;
        logic [3:0] t;
        ok = 1; old = 0;
        for (int j = 0; j < 16; j++) begin
            t = hd + 4'(j);
            if (5'(j) < rc) begin
                old[t] = ok && !(rob[t].r.fpi && fes);
                if (!rob[t].done || rob[t].fault || rob[t].r.flush || rob[t].fx[13] || (rob[t].r.unit == U_BRU && rob[t].r.op == B_WRSR) ||
                    rob[t].dbg != 0 || (itf && rob[t].r.last) || ((rob[t].r.fpi || rob[t].r.fpn) && fes) || (btrace && rob[t].r.unit == U_BRU) ||
                    (evwait && (rob[t].r.last || rob[t].r.ib))) ok = 0;
            end
        end
        // An access that cannot be cancelled goes on to its end, both halves of a split one.
        if (pend || (evwait && bnd && !inhib[1] && !nkany)) old = 0;
    end

    // ------------------------------------------------------------------
    // Retirement
    logic [3:0] dbgacc;
    logic tbit;                         // trap after a task switch (T bit of the TSS)
    logic pev, pwait;
    logic [11:0] paddr;
    logic [7:0] pmrm;
    logic [31:0] pneip;
    creqop_t copq;

    logic [3:0] w_rdy, w_v;
    ent_t [3:0] w;
    logic [3:0] join_;                  // retires together with the next entry
    logic [2:0] ret;                    // entries retired
    logic boundary, fpwait;
    logic do_flush, do_ev;
    assign itf = fresh ? efl[8] : itfq;
    logic x_v; logic [4:0] x_vec; logic [15:0] x_err; logic [31:0] x_d; logic [7:0] x_mrm; logic [31:0] x_neip;  // fault at the head
    logic abortx, trapx, traceq;
    logic fperr;                        // a waiting x87 instruction has met a pending exception
    logic fpgo, fpgon;                  // the current instruction has passed the check for pending x87 exceptions
    logic bn;
    logic [3:0] dbgn;
    logic [31:0] csrcn;
    logic [31:0] ceip;
    logic [5:0] afn, ufn;
    logic killq;                        // the mispredict flush cancels entries behind btag
    logic [3:0] bdist;
    logic intr_ok;
    assign bdist = btag - hd;
    assign killq = bad || ubr_bad;

    always_comb begin
        logic stop, grp, brt, fxchv;
        logic [2:0] k;
        logic [3:0] t;
        for (int i = 0; i < 4; i++) begin
            t = hd + 4'(i);
            w[i] = rob[t];
            w_v[i] = 5'(i) < rc && !(killq && 5'(i) > {1'b0, bdist});
            w_rdy[i] = w_v[i] && rob[t].done && !(rob[t].r.unit == U_ST && rob[t].r.op != L_OUT && !sdok[t]);
            join_[i] = (w[i].r.atom || (w[i].r.unit == U_FPU && w[i].r.op == F_FILL)) && !w[i].r.last;
        end
        // An atomic run ends at a ROP without the attribute.
        for (int i = 0; i < 3; i++) if (w[i].r.atom && w_v[i + 1] && !w[i + 1].r.atom && !(w[i].r.unit == U_FPU && w[i].r.op == F_FILL)) join_[i] = 0;
        ret = 0; stop = pend || pwait; x_v = 0; x_vec = 0; x_err = 0; x_d = 0; x_mrm = 0; x_neip = 0; abortx = 0; trapx = 0; traceq = 0;
        do_flush = 0; do_ev = 0; stret = 0; we = 0; wa = 0; wd = 0; done = 0; eipv = 0; eipn = aeip; ceip = aeip; eipwn = eipw;
        iov = 0; ioin = 0; iop = 0; fpv = 0; fpop = 0; fpip = 0; fdv = 0; fda = 0; fdsn = 0; fxv = 0; fx = 0; fstv = 0; fstn = afst;
        dr6bs = 0; dr6bd = 0; dr6set = 0; bn = bnd; dbgn = dbgacc; fpwait = 0; fperr = 0; fpgon = fpgo; t_n = 0; t_f = '0; csrcn = aeip; brt = 0; fxchv = 0;
        afn = af; ufn = uf; grp = 0; k = 0;
        boundary = (bnd || shut) && !stop && !nkany && !nkset;
        // Interrupts, in priority order (TRM table 5-3)
        intr_ok = efl[9] && !inhib[1];
        copq = C_NONE; evload = 0; evvec = 0; everr = 0; evist = 0; evrf = 0; cr2v = 0; cr2n = 0;
        t_init = 0; t_nmi = 0; t_smi = 0; t_flush = 0; t_mc = 0; t_smc = 0; haltclr = 0; smi_halt = 0;
        paddr = UE_EVENT; pmrm = 0; pneip = aeip;
        if (boundary && !inhib[1]) begin
            stop = 1;
            if (i_mc && !dlv && !shut) begin
                do_ev = 1; evload = 1; evvec = 18; evist = 4'b1000; t_mc = 1; haltclr = halted;
            end else if (i_rs) begin do_flush = 1; copq = C_PRDY;
            end else if (i_flush) begin do_flush = 1; copq = C_FLUSH; t_flush = 1;
            end else if (i_smi && !smm) begin do_ev = 1; paddr = UE_SMI; t_smi = 1; smi_halt = halted; haltclr = halted || shut;
            end else if (i_init) begin do_ev = 1; paddr = UE_INIT; t_init = 1; haltclr = 1;
            end else if (i_nmi && !nmim) begin
                do_ev = 1; evload = 1; evvec = 2; evist = 4'b1000; t_nmi = 1; haltclr = 1;
            end else if (i_intr && intr_ok && !shut) begin
                do_ev = 1; evload = 1; evist = 4'b1100; haltclr = 1; evrf = 0;
            end else if (i_stop) begin do_flush = 1; copq = C_STOP;
            // ASSUMPTION A22: a store into instructions ends, then everything younger is discarded.
            end else if (i_smc) begin do_flush = sbempty; t_smc = sbempty;
            end else stop = halted || shut;
        end else if ((halted && bnd) || shut) stop = 1;

        // The group at the head decides about faults; whole groups follow.
        for (int i = 0; i < 4; i++) if (!stop && 3'(i) == ret) begin
            // size of the group
            k = 3'(i); grp = w_v[i];
            for (int j = i; j < 4; j++) if (grp && 3'(j) == k) begin
                if (!w_rdy[j]) begin grp = 0; stop = 1; end
                // An exception that this clock raises is reported in the next one.
                else if ((w[j].r.fpi || w[j].r.fpn) && !fpgon && fxv && (fx[5:0] & ~fcw[5:0]) != 0) begin grp = 0; stop = 1; end
                else if ((w[j].r.fpi || w[j].r.fpn) && !fpgon && fes && !ignne) begin
                    grp = 0; stop = 1;
                    if (i == 0) begin if (cr0[5]) begin x_v = 1; x_vec = 16; end else fpwait = 1; end
                end else if (w[j].fault) begin
                    grp = 0; stop = 1;
                    // Faults are taken with the group at the head of the buffer.
                    if (i == 0) begin x_v = 1; x_vec = w[j].vec; x_err = w[j].err; x_d = w[j].d[31:0]; x_mrm = w[j].r.fop[7:0]; x_neip = w[j].r.neip; end
                end else if (join_[j]) begin
                    k = 3'(j) + 1;
                    if (j == 3) begin grp = 0; stop = 1; end
                end
            end
            if (!w_v[i]) stop = 1;
            // Limits per clock
            for (int j = i; j < 4; j++) if (grp && 3'(j) <= k) begin
                if (w[j].r.unit == U_ST && w[j].r.op != L_OUT && stret) begin grp = 0; stop = 1; end
                if (w[j].r.unit == U_BRU && w[j].r.op == B_WRSR && we) begin grp = 0; stop = 1; end
                if (w[j].fx[13:11] != 0 && fxv) begin grp = 0; stop = 1; end
            end
            if (grp) begin
                for (int j = i; j < 4; j++) if (3'(j) <= k && (w[j].r.fpi || w[j].r.fpn) && !fpgon && fes) fperr = 1;    // IGNNE# is low
                for (int j = i; j < 4; j++) if (3'(j) <= k && w[j].r.unit == U_FPU && w[j].r.fpi && w[j].fx[13]) abortx = 1;
                for (int j = i; j < 4; j++) if (3'(j) <= k && !stop) begin
                    ret = 3'(j) + 1;
                    if (w[j].r.unit == U_ST && w[j].r.op != L_OUT && !abortx) stret = 1;
                    if (w[j].r.unit == U_BRU && w[j].r.op == B_WRSR) begin we = 1; wa = w[j].r.imm[7:0]; wd = w[j].d[31:0]; if (wa == SR_EIP) eipwn = 1; end
                    if (w[j].r.fw[3]) ufn = w[j].f;
                    if (!abortx) afn = (afn & ~fmask({1'b0, w[j].r.fw[2:0]})) | (w[j].f & fmask({1'b0, w[j].r.fw[2:0]}));
                    dbgn = dbgn | w[j].dbg;
                    if (w[j].r.fpi) begin
                        fpgon = 1;
                        fpv = 1; fpop = w[j].r.fop; fpip = w[j].r.eip;
                        if (w[j].r.unit == U_LD) begin fdv = 1; fda = w[j].ea; fdsn = seg[w[j].r.seg < 13 ? w[j].r.seg : 4'd0].sel; end
                        if (w[j].r.unit == U_FPU && w[j].r.op != F_FILL) begin fxv = 1; fx = w[j].fx; end
                        if (w[j].r.unit == U_BRU && w[j].r.op == B_FXCH) begin fxchv = 1; fx[8] = 0; end     // clears C1
                    end
                    if (w[j].r.fpw && !abortx) begin fstv = 1; fstn = w[j].r.fst; end
                    if ((w[j].r.unit == U_LD && w[j].r.op == L_IN) || (w[j].r.unit == U_ST && w[j].r.op == L_OUT)) begin
                        iov = 1; ioin = w[j].r.op == L_IN; iop = w[j].ea[15:0];
                    end
                    bn = 0;
                    if (w[j].r.last || (abortx && 3'(j) == k)) begin
                        csrcn = w[j].r.eip; fpgon = 0;
                        if (abortx) ceip = w[j].r.neip;
                        else if (w[j].r.unit == U_BRU && w[j].r.op inside {B_JCC, B_JMP, B_JMPR, B_JCXZ, B_LOOP, B_LOOPCC}) begin
                            ceip = w[j].d[31:0];
                            brt = ceip != w[j].r.neip;
                        end else if (we && wa == SR_EIP) ceip = wd;
                        else if (!eipwn) ceip = w[j].r.neip;
                        eipv = !eipwn;
                        eipn = ceip; bn = 1; done = 1; t_f[t_n[1:0]] = afn; t_n = t_n + 3'd1;
                        if (btrace && (brt || (eipwn && !dlv))) begin traceq = 1; stop = 1; end
                        eipwn = 0;
                        if (stret && rsmc) stop = 1;
                        if (inht[0] || (we && wa == SR_INHIB && wd[0])) stop = 1;    // SS loaded: a data breakpoint waits one instruction
                        else if ((itf && !(we && wa == SR_DLV)) || dbgn != 0 || tbit || (we && wa == SR_DEBUG)) begin trapx = 1; stop = 1; end
                        if (inhib != 0) stop = 1;         // boundaries inside the protected window one at a time
                        if (w[j].r.flush || abortx) begin do_flush = 1; stop = 1; end
                        if (itf) stop = 1;
                    end else if (w[j].r.ib && !(w[j].r.unit != U_NONE && w[j].f[F_ZF])) begin     // the last iteration ends the instruction
                        bn = 1;
                        if (itf || dbgn != 0) begin trapx = 1; stop = 1; end
                        // Let an interrupt in between two iterations.
                        if (i_intr || i_nmi || i_smi || i_init || i_flush || i_rs || i_stop || i_mc) stop = 1;
                    end else if (w[j].r.flush) begin do_flush = 1; stop = 1; end
                end
                // One boundary per clock while an interrupt is pending
                if (bn && (i_intr || i_nmi || i_smi || i_init || i_flush || i_rs || i_stop || i_mc || i_smc)) stop = 1;
            end
        end

        if (fxchv && !fxv) begin fxv = 1; fx[12] = 1; end
        // Faults and debug traps
        if (x_v) begin
            do_ev = 1; bn = 0;
            if (x_vec == 31) begin paddr = UE_ASSIST; pmrm = x_mrm; pneip = x_neip; end
            else begin
                evload = 1; evvec = {3'b0, x_vec}; everr = x_err; evrf = x_vec != 1;
                evist = {3'b100, x_vec inside {5'd8, [5'd10:5'd14], 5'd17}};
                if (x_vec == 14) begin cr2v = 1; cr2n = x_d; end
                if (x_vec == 1) begin dr6set = x_d[3:0]; dr6bd = x_d[13]; end
                if (dlv) begin
                    // Double fault and shutdown
                    if (ovx && ovec == 8) begin do_ev = 0; evload = 0; do_flush = 1; copq = C_SHUT; end
                    else if (ovx && ((x_vec inside {5'd0, [5'd10:5'd13]} && ovec inside {8'd0, [8'd10:8'd14]}) || (x_vec == 14 && ovec == 14))) begin
                        evvec = 8; everr = 0; evist = 4'b1001;
                    end
                end
            end
        end else if (trapx) begin
            do_ev = 1; do_flush = 0; evload = 1; evvec = 1; evist = 4'b1000; bn = 0;
            dr6bs = itf; dr6set = dbgn;
        end
        if (trapx || evload || x_v) dbgn = 0;
        if (traceq && !do_ev) begin do_flush = 1; copq = C_TRACE; end
        if (do_ev) bn = 0;
        t_ev = do_ev && !pend;
    end
    assign stop_disp = pend || pwait || killq || flush;

    // ------------------------------------------------------------------
    // Restart: decided at retirement, carried out in the next clock with
    // the special registers already updated.
    assign flush = pend || (bad && !pend);
    assign flushx = pend || killq;
    assign flush_arch = pend;
    assign flush_eip = pend ? aeip : beip;
    assign flush_fst = pend ? afst : bfst;
    assign ev = pend && pev;
    always_comb begin
        kill = 0;
        for (int j = 0; j < 16; j++) if (pend || (killq && 4'(4'(j) - hd) > bdist)) kill[j] = 1;
    end

    always_ff @(posedge clk) begin
        logic [4:0] m;
        logic [3:0] t;
        // Results
        for (int j = 0; j < 16; j++) if (rv[j] && !kill[j]) begin
            rob[j].done <= 1; rob[j].d <= res[rk[j]].d; rob[j].f <= res[rk[j]].f; rob[j].fault <= res[rk[j]].fault;
            rob[j].vec <= res[rk[j]].vec; rob[j].err <= res[rk[j]].err; rob[j].dbg <= res[rk[j]].dbg; rob[j].fp <= res[rk[j]].fp;
            rob[j].fx <= res[rk[j]].fx;
            if (rk[j] == 2) rob[j].ea <= lsea[0]; else if (rk[j] == 3) rob[j].ea <= lsea[1];
        end
        if (nkset) rob[nktag].nk <= 1;
        // Dispatch
        for (int i = 0; i < 4; i++) if (3'(i) < q_pop) begin
            t = hd + rc[3:0] + 4'(i);
            rob[t] <= '0;
            rob[t].r <= q[i];
            if (q[i].unit == U_NONE) begin
                rob[t].done <= 1; rob[t].fault <= q[i].fault; rob[t].vec <= q[i].vec; rob[t].err <= q[i].err; rob[t].d <= {9'b0, q[i].imm};
            end
        end
        // Retirement
        hd <= hd + 4'(ret);
        fpgo <= fpgon && !do_ev;
        m = rc - 5'(ret) + 5'(q_pop);
        if (killq) m = {1'b0, bdist} + 5'd1 - 5'(ret);
        if (pend) m = 0;
        rc <= m;
        for (int i = 0; i < 4; i++) if (3'(i) < ret && w[i].r.dv && !abortx) begin
            logic [2:0] l;
            l = lanes(w[i].r.dst, w[i].r.sz, w[i].r.dhi);
            if (l[0]) rf[w[i].r.dst][7:0] <= w[i].d[7:0];
            if (l[1]) rf[w[i].r.dst][15:8] <= w[i].d[15:8];
            if (l[2]) rf[w[i].r.dst][40:16] <= w[i].d[40:16];
            if (w[i].r.dst[5:4] == 2'b10) begin
                if (!w[i].r.dst[0]) fz[w[i].r.dst[3:1]] <= w[i].d == 0;
                else ftagc[w[i].r.dst[3:1]] <= fclass(w[i].d, i > 0 && w[i - (i > 0 ? 1 : 0)].r.dv && w[i - (i > 0 ? 1 : 0)].r.dst == {w[i].r.dst[5:1], 1'b0} ?
                                                      w[i - (i > 0 ? 1 : 0)].d == 0 : fz[w[i].r.dst[3:1]]);
            end
        end
        af <= afn; uf <= ufn;
        bnd <= bn; dbgacc <= dbgn;
        tbit <= !done && !evload && (tbit || (we && wa == SR_DEBUG));
        itfq <= itf; fresh <= done;
        if (evload || (we && wa == SR_DLV)) begin itfq <= 0; if (evload) fresh <= 0; end
        // Restart
        pend <= (do_flush || do_ev) && !pend; pev <= do_ev;
        ev_addr <= paddr; ev_mrm <= pmrm; ev_neip <= pneip;
        if (copq != C_NONE && !pend) begin pwait <= 1; cop <= copq; end
        if (cdone) begin pwait <= 0; cop <= C_NONE; bnd <= 1; end
        if (traceq) begin ctgt <= ceip; ccs <= seg[S_CS].sel; end
        // FERR# reports an unmasked exception at the next waiting x87 instruction, whatever NE and IGNNE# are.
        // ASSUMPTION A27: the FN instructions, which do not look at the exception, leave FERR# high.
        if (fpwait || fperr || (x_v && x_vec == 16)) ferr <= 1; else if (!fes) ferr <= 0;
        if (!rst_n) begin
            hd <= 0; rc <= 0; fpgo <= 0; rf <= '0; af <= 0; uf <= 0; bnd <= 0; dbgacc <= 0; tbit <= 0; itfq <= 0; fresh <= 0;
            pend <= 1; pev <= 1; ev_addr <= UE_RESET; ev_mrm <= 0; ev_neip <= 32'hfff0; pwait <= 0; cop <= C_NONE; ferr <= 0;
            fz <= 8'hff; ftagc <= {8{2'b01}};
        end
        if (traceq) csrc <= csrcn;
    end
    // x87 tag of a register: 0 valid, 1 zero, 2 special
    function automatic logic [1:0] fclass(input logic [40:0] h, input logic lz);
        if (h[39:23] == 0 && h[22:0] == 0 && lz) return 2'b01;
        if (h[39:23] == 17'h1ffff || h[39:23] < 17'h0c001 || !h[22]) return 2'b10;
        return 2'b00;
    endfunction
    assign r_esi = rf[R_ESI][31:0]; assign r_ecx = rf[R_ECX][31:0]; assign r_edi = rf[R_EDI][31:0];
endmodule
