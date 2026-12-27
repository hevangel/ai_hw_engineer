// Decode stage: 16-byte byte queue, four fastpath converters and the
// microcode sequencer, which feed one ROP queue (TRM 18524C sec. 2.2.2).
// Fastpath and microcode ROPs never share a clock.
module k5_decode
    import k5_pkg::*;
    import k5_uaddr_pkg::*;
(
    input  logic          clk, rst_n,
    // From the fetch unit: up to 16 predecoded bytes from the fetch point
    input  logic [4:0]    f_n,
    input  logic [15:0][7:0] f_b,
    input  logic [15:0][4:0] f_p,        // {start, end, opcode, map}
    input  logic          f_pt,          // the last byte ends a branch predicted taken
    input  logic [31:0]   f_ptgt,        // its linear target
    output logic [4:0]    f_take,        // bytes accepted
    input  logic          f_fault,       // the next byte cannot be fetched: #PF
    input  logic [15:0]   f_err,
    input  logic [31:0]   f_addr,
    // Restart
    input  logic          flush,         // discard everything, continue at flush_eip
    input  logic [31:0]   flush_eip,
    input  fpst_t         flush_fst,
    input  fpst_t         afst,          // retired x87 stack state
    input  logic          flush_arch,    // from retirement: RF applies to the next instruction
    input  logic          ev,            // with flush: enter microcode at ev_addr
    input  logic [11:0]   ev_addr,
    input  logic [7:0]    ev_mrm,        // ModR/M byte and next EIP for the assist
    input  logic [31:0]   ev_neip,
    input  logic          ubr_ok, ubr_bad,
    input  logic [11:0]   ubr_addr,
    input  logic          hold,          // halted or stopped: no decoding
    // Machine state
    input  logic          d, ssb, tmpb, tss32, df, pg, nt, vme, pvi, smm, pe, vm, nofp, mpts, rf,
    input  logic [1:0]    cpl, iopl,
    input  logic [31:0]   csbase, cslimit,
    input  logic [3:0]    ibp_en,        // instruction breakpoints
    input  logic [3:0][31:0] dr,
    input  logic          rob_empty, srbusy,
    // ROP queue head
    output rop_t [3:0]    q,
    output logic [3:0]    q_n,
    input  logic [2:0]    q_pop,
    output logic          uc_busy, empty,
    // Self-test of the ROM and the entry-point PLA
    input  logic          bist,
    input  logic [11:0]   bra,
    output logic [3:0][107:0] brw,
    input  logic [15:0]   bpk,
    output logic [11:0]   bpa
);
    // ------------------------------------------------------------------
    // Byte queue
    logic [15:0][7:0] b;
    logic [15:0][4:0] p;
    logic [15:0] pt;                     // byte ends a predicted-taken branch
    logic [4:0] cnt;
    logic [31:0] eip;                    // EIP of the queue head
    logic [3:0][31:0] tq;                // targets of the predicted branches in the queue
    logic [2:0] tn;
    fpst_t fst;
    logic first_rf;

    rop_t [7:0] rq;
    logic [3:0] rn;
    logic [3:0] room;
    assign room = rn - 4'(q_pop);

    // Instruction boundaries
    logic [3:0][4:0] pos, len;
    logic [3:0] iv;
    logic [3:0][31:0] ieip, ineip, itgt;
    logic [3:0] ipt;
    logic [3:0][3:0] iop;
    logic [3:0][1:0] imap;
    logic [3:0] ibad;
    logic [3:0][127:0] iw;
    always_comb begin
        logic [4:0] s, e;
        logic [31:0] a;
        logic [1:0] t;
        logic found;
        s = 0; a = eip; t = 0;
        iv = 0; pos = '0; len = '0; ieip = '0; ineip = '0; ipt = 0; iop = '0; imap = '0; ibad = 0; iw = '0; itgt = '0;
        for (int k = 0; k < 4; k++) begin
            found = 0; e = 0;
            for (int i = 15; i >= 0; i--) if (5'(i) >= s && 5'(i) < cnt && p[i][3]) begin found = 1; e = 5'(i); end
            pos[k] = s;
            iw[k] = b >> {s[3:0], 3'b0};
            if (found && !hold) begin
                iv[k] = 1;
                len[k] = e - s + 5'd1;
                ieip[k] = a;
                ineip[k] = a + 32'(len[k]);
                ibad[k] = 1;
                for (int i = 15; i >= 0; i--) if (5'(i) >= s && 5'(i) <= e && p[i][2]) begin
                    iop[k] = 4'(5'(i) - s); imap[k] = p[i][1:0]; ibad[k] = 0;
                end
                ipt[k] = pt[e[3:0]];
                itgt[k] = tq[t];
                a = ineip[k];
                if (ipt[k]) begin a = tq[t] - csbase; t = t + 1; end
                s = e + 5'd1;
            end else s = 5'd16;
        end
    end

    // ------------------------------------------------------------------
    // Converters
    rop_t [3:0][2:0] cr;
    logic [3:0][1:0] cn;
    uctx_t [3:0] cc;
    fpst_t [3:0] cfi, cfo;
    for (genvar k = 0; k < 4; k++) begin : conv
        assign cfi[k] = k == 0 ? fst : cfo[(k + 3) % 4];
        k5_fastpath u (.w(iw[k]), .opos(iop[k]), .map(imap[k]), .d(d), .ssb(ssb), .nofp(nofp), .mpts(mpts), .eip(ieip[k]), .neip(ineip[k]),
                       .pt(ipt[k]), .ptgt(itgt[k]), .fst(cfi[k]), .r(cr[k]), .n(cn[k]), .c(cc[k]), .fsto(cfo[k]));
    end

    logic [11:0] ue;
    assign bpa = ue;
    k5_uentry entry (.key(bist ? bpk : {cc[0].tb, cc[0].op, cc[0].mem, cc[0].mrm[5:3], cc[0].mrm[2:0]}), .addr(ue));

    // ------------------------------------------------------------------
    // Selection of up to four ROPs from whole instructions
    rop_t [3:0] nr;
    logic [2:0] nn;
    logic [4:0] eat;
    logic [2:0] tpop;
    logic [31:0] neip_q;
    fpst_t nfst;
    logic ustart, one;
    logic [3:0] hit;
    logic rf_wait, one_step;
    always_comb begin
        logic done;
        rop_t x;
        nr = '0; nn = 0; eat = 0; tpop = 0; neip_q = eip; nfst = fst; ustart = 0; one = 0; done = uc_busy || hold || flush;
        hit = 0;
        for (int k = 0; k < 4; k++) begin
            hit[k] = 0;
            for (int j = 0; j < 4; j++) if (ibp_en[j] && dr[j] == csbase + ieip[k] && !(k == 0 && first_rf)) hit[k] = 1;
        end
        x = '0; x.unit = U_NONE; x.fault = 1; x.first = 1; x.last = 1; x.atom = 1; x.sz = 2; x.fst = fst;
        for (int k = 0; k < 4; k++) if (!done) begin
            if (!iv[k]) begin
                done = 1;
                if (k == 0 && f_fault && !rf_wait) begin        // the instruction needs a byte that faults
                    x.vec = 14; x.err = f_err; x.imm = f_addr; x.eip = eip; x.neip = eip;
                    if (ieip_lim(eip + 32'(cnt))) begin x.vec = 13; x.err = 0; end
                    nr[0] = x; nn = 1; one = 1;
                end
            end else if (hit[k] || ibad[k] || ieip_lim(ineip[k] - 1)) begin
                done = 1;
                if (k == 0) begin
                    x.vec = hit[k] ? 5'd1 : 5'd13; x.eip = ieip[k]; x.neip = ineip[k]; x.imm = {28'b0, bpm(csbase + ieip[k])};
                    nr[0] = x; nn = 1; one = 1;
                end
            end else if (cn[k] == 0) begin
                done = 1;
                if (k == 0) begin
                    if (!cc[0].tb && cc[0].op[7:3] == 5'h1b && nofp) begin
                        x.vec = 7; x.eip = ieip[0]; x.neip = ineip[0];
                        nr[0] = x; nn = 1; one = 1;
                    end else if (cc[0].lock && !(cc[0].mem && (cc[0].tb ? cc[0].op inside {8'hab, 8'hb3, 8'hbb, 8'hb0, 8'hb1, 8'hc0, 8'hc1, 8'hc7} :
                                                               cc[0].op[7:1] == 7'h43))) begin
                        x.vec = 6; x.eip = ieip[0]; x.neip = ineip[0];
                        nr[0] = x; nn = 1; one = 1;
                    end else if (rn == 0) begin
                        ustart = 1;
                        eat = pos[0] + len[0]; neip_q = ipt[0] ? itgt[0] - csbase : ineip[0]; tpop = tpop + 3'(ipt[0]);
                    end
                end
            end else if (3'(cn[k]) + nn > 4 || (one_step && k != 0)) done = 1;
            else begin
                for (int i = 0; i < 3; i++) if (2'(i) < cn[k]) begin nr[nn[1:0]] = cr[k][i]; nn = nn + 3'd1; end
                eat = pos[k] + len[k];
                neip_q = ipt[k] ? itgt[k] - csbase : ineip[k];
                tpop = tpop + 3'(ipt[k]);
                nfst = cfo[k];
            end
        end
        if (room > 4 && !ustart) begin nn = 0; eat = 0; tpop = 0; neip_q = eip; nfst = fst; one = 0; end
    end
    logic halted_fault;                  // a decode fault was issued: wait for the flush
    assign rf_wait = halted_fault;
    assign one_step = 0;
    function automatic logic ieip_lim(input logic [31:0] a);
        return a > cslimit;
    endfunction
    function automatic logic [3:0] bpm(input logic [31:0] a);
        for (int j = 0; j < 4; j++) bpm[j] = ibp_en[j] && dr[j] == a;
    endfunction

    // ------------------------------------------------------------------
    rop_t [3:0] ur;
    logic [2:0] un;
    uctx_t sc;
    always_comb begin
        sc = cc[0];
        if (ev) begin sc = '0; sc.eip = flush_eip; sc.neip = ev_neip; sc.op = 8'hd9; sc.mrm = ev_mrm; sc.fst = flush_fst; sc.osz = 1; sc.asz = 1; sc.exc = 1; end
    end
    logic srb;
    k5_useq useq (.clk, .rst_n, .kill(flush && !ev), .start((ustart && !halted_fault) || (flush && ev)), .sctx(sc), .sentry(ev ? ev_addr : ue),
                  .ready(room <= 4 && !flush && !ubr_bad), .ubr_ok, .ubr_bad, .ubr_addr, .idle(rob_empty && rn == 0), .srbusy(srb),
                  .pe, .vm, .ssb, .tmpb, .tss32, .df, .pg, .nt, .vme, .pvi, .smm, .cpl, .iopl, .afst(afst),
                  .busy(uc_busy), .r(ur), .n(un), .bist, .bra, .raw(brw));

    // ------------------------------------------------------------------
    // Special register writes that have not taken effect
    always_comb begin
        srb = srbusy;
        for (int i = 0; i < 8; i++) if (4'(i) < rn && rq[i].unit == U_BRU && rq[i].op == B_WRSR) srb = 1;
    end

    // Byte queue update
    logic [4:0] eaten, left, free;
    assign eaten = halted_fault ? 5'd0 : eat;
    assign left = cnt - eaten;
    assign free = 5'd16 - left;
    logic [4:0] offer;
    assign offer = f_pt && tn - tpop >= 4 ? f_n - 5'd1 : f_n;
    assign f_take = flush ? 5'd0 : offer > free ? free : offer;
    logic tk;                            // the predicted branch entered the queue
    assign tk = f_pt && f_take == f_n && f_n != 0;
    logic [2:0] tl;
    assign tl = tn - tpop;
    always_ff @(posedge clk) begin
        logic [15:0][7:0] nb;
        logic [15:0][4:0] np;
        logic [15:0] npt;
        logic [3:0][31:0] ntq;
        nb = b >> {eaten, 3'b0};
        for (int i = 0; i < 16; i++) begin
            np[i] = 5'(i) + eaten < 16 ? p[4'(i) + eaten[3:0]] : 5'd0;
            npt[i] = 5'(i) + eaten < 16 && pt[4'(i) + eaten[3:0]];
            if (5'(i) >= left && 5'(i) - left < f_take) begin
                nb[i] = f_b[4'(i) - left[3:0]];
                np[i] = f_p[4'(i) - left[3:0]];
                npt[i] = tk && 5'(i) - left == f_n - 1;
            end
        end
        for (int i = 0; i < 4; i++) ntq[i] = 3'(i) + tpop < 4 ? tq[2'(i) + tpop[1:0]] : 32'd0;
        if (tk) ntq[tl[1:0]] = f_ptgt;
        b <= nb; p <= np; pt <= npt; tq <= ntq;
        cnt <= left + f_take;
        tn <= tl + 3'(tk);
        if (!halted_fault) begin
            eip <= neip_q; fst <= nfst;
            if (eat != 0) first_rf <= 0;
            if (one) halted_fault <= 1;
        end
        // The microcode sequencer changes the x87 stack state with its last ROP
        if (uc_busy) for (int i = 0; i < 4; i++) if (3'(i) < un && ur[i].last) fst <= ur[i].fst;
        if (flush) begin
            cnt <= 0; tn <= 0; pt <= 0; eip <= flush_eip; fst <= flush_fst; halted_fault <= 0; first_rf <= flush_arch && rf;
        end
        if (!rst_n) begin
            cnt <= 0; tn <= 0; pt <= 0; halted_fault <= 0; first_rf <= 0;
            fst.top <= 0; fst.v <= 8'hff; for (int i = 0; i < 8; i++) fst.map[i] <= 3'(i);
        end
    end

    // ROP queue
    always_ff @(posedge clk) begin
        rop_t [7:0] x;
        logic [3:0] m;
        for (int i = 0; i < 8; i++) x[i] = 4'(i) + 4'(q_pop) < 8 ? rq[3'(i) + q_pop] : '0;
        m = room;
        if (uc_busy) begin
            for (int i = 0; i < 4; i++) if (3'(i) < un) begin x[m[2:0]] = ur[i]; m = m + 1; end
        end else if (!halted_fault && !ustart)
            for (int i = 0; i < 4; i++) if (3'(i) < nn) begin x[m[2:0]] = nr[i]; m = m + 1; end
        rq <= x; rn <= m;
        if (flush || ubr_bad || !rst_n) rn <= 0;
    end
    assign q = rq[3:0];
    assign q_n = rn;
    assign empty = rn == 0 && !uc_busy;
endmodule
