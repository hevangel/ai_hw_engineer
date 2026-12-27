// Simulation wrapper: the K5 on its board nets, which the bench sees as split
// pins, and a view of the retired state for comparison with the reference
// emulator. With K5_CHECKER a second processor watches the first one as a
// functional redundancy checker.
module tb_k5 (
    input  logic        clk, cclk,
    input  logic        reset, init, flush_n, smi_n, nmi, intr, stpclk_n, rs_n, ignne_n, a20m_n,
    output logic        ads_n, a_oe, c_oe, ap_o,
    output logic [31:0] a_o,
    output logic [7:0]  be_n,
    output logic        cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0] d_o,
    output logic [7:0]  dp_o,
    output logic        d_oe, breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, ferr_n, smiact_n, prdy,
    input  logic [63:0] d_i,
    input  logic [7:0]  dp_i,
    input  logic [31:0] a_i,
    input  logic        ap_i,
    input  logic        brdy_n, ken_n, na_n, wbwt, boff_n, ahold, hold, eads_n, inv, ewbe_n, pen_n, buschk_n,
    input  logic        frcmc_n, tck, tms, tdi, trst_n,
    input  logic [1:0]  bf,
    input  logic [3:0]  stuck,             // K5_FAULTS: array with a stuck bit
    input  logic [7:0]  frc_flip,          // data bits of every byte inverted at the checker only
    output logic        d_en, w_en, adsc_n, bist_done, bist_fin, ierr_n, tdo, tdo_en, drvs,
    output logic [1:0]  pll_mul,
    output logic [8:0]  bistres,
    output logic        halted, stopped,
    // Retired state
    output logic [2:0]  t_n,
    output logic [11:0] t_fl [4],          // arithmetic flags after each instruction
    output logic        t_ev,
    output logic        t_ucode,           // events wait for the end of their microcode
    output logic [31:0] eip, efl, cr0, cr2, cr3, cr4,
    output logic [31:0] gpr [8],
    output logic [15:0] sel [6],
    output logic [31:0] base [6],
    output logic [15:0] fcw, fsw, ftw,
    output logic [63:0] fpm [8],           // x87 registers by stack position: significand
    output logic [17:0] fpe [8],           // ... sign and exponent
    output logic [31:0] scr,
    output logic [7:0]  vec
);
`ifndef K5_MODEL
`define K5_MODEL 1
`endif
    logic [31:0] te;

    logic [3:0][5:0] t_f;
    always_comb for (int i = 0; i < 4; i++) t_fl[i] = {t_f[i][5], 3'b0, t_f[i][4], t_f[i][3], 1'b0, t_f[i][2], 1'b0, t_f[i][1], 1'b0, t_f[i][0]};
    wire [31:3] A;
    wire [63:0] D;
    wire [7:0] DP, BE_n;
    wire AP, ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT, PCHK_n, APCHK_n, BREQ, HLDA, HIT_n, HITM_n, SMIACT_n, FERR_n, PRDY, IERR_n, TDO;
    assign A = pads.oa ? 'z : a_i[31:3];
    assign AP = pads.oa ? 1'bz : ap_i;
    assign D = pads.od ? 'z : d_i;
    assign DP = pads.od ? 'z : dp_i;
    amd_k5 #(.MODEL(`K5_MODEL)) pads (
        .CLK(clk), .pll_clk(cclk), .pll_mul, .drv_strong(drvs), .BF(bf), .A, .AP, .ADS_n, .ADSC_n, .CACHE_n, .DC, .MIO, .WR, .LOCK_n, .SCYC, .PCD, .PWT, .BE_n, .D, .DP,
        .BRDY_n(brdy_n), .BRDYC_n(1'b1), .NA_n(na_n), .KEN_n(ken_n), .WBWT(wbwt), .EWBE_n(ewbe_n), .A20M_n(a20m_n), .PEN_n(pen_n), .BUSCHK_n(buschk_n),
        .PCHK_n, .APCHK_n, .AHOLD(ahold), .BOFF_n(boff_n), .HOLD(hold), .EADS_n(eads_n), .INV(inv), .BREQ, .HLDA, .HIT_n, .HITM_n,
        .RESET(reset), .INIT(init), .INTR(intr), .NMI(nmi), .SMI_n(smi_n), .STPCLK_n(stpclk_n), .FLUSH_n(flush_n), .IGNNE_n(ignne_n), .FRCMC_n(frcmc_n), .RS_n(rs_n),
        .SMIACT_n, .FERR_n, .PRDY, .IERR_n, .TCK(tck), .TMS(tms), .TDI(tdi), .TRST_n(trst_n), .TDO);
    assign a_o = {A, 3'b0}; assign ap_o = AP; assign d_o = D; assign dp_o = DP; assign be_n = BE_n;
    assign a_oe = pads.oa; assign c_oe = pads.oc; assign d_oe = pads.od; assign w_en = pads.ow; assign d_en = pads.od;
    assign {ads_n, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc} = {ADS_n, CACHE_n, DC, MIO, WR, LOCK_n, PCD, PWT, SCYC};
    assign {breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, ferr_n, smiact_n, prdy} = {BREQ, HLDA, HIT_n, HITM_n, APCHK_n, PCHK_n, FERR_n, SMIACT_n, PRDY};
    assign tdo = TDO; assign tdo_en = pads.tdo_oe;
    assign halted = pads.halted; assign stopped = pads.stopped; assign t_n = pads.t_n; assign t_ev = pads.t_ev; assign te = pads.t_eip; assign t_f = pads.t_f;
    assign bistres = pads.bistres; assign adsc_n = ADSC_n; assign bist_done = !pads.chip.core.brun; assign bist_fin = pads.chip.bfin;
`ifdef K5_FAULTS
    // Stuck bits for the self-test bench, one for each result bit
    always @(posedge cclk) begin
        if (stuck == 1) pads.chip.core.mem.dpt[77][3] <= 1;
        if (stuck == 2) pads.chip.core.mem.ipt[300][11] <= 0;
        if (stuck == 3) pads.chip.core.dcache.data[129][200] <= 1;
        if (stuck == 6) pads.chip.core.dcache.tags[64][5] <= 0;
        if (stuck == 7) pads.chip.core.fetch.tags[501][9] <= 1;
        if (stuck == 8) pads.chip.core.fetch.data[31][100] <= 0;
        if (stuck == 9) pads.chip.core.mem.tk[90][7] <= 1;
    end
    always_comb begin
        if (stuck == 4) force pads.chip.core.dec.useq.rom.w[2][17] = 1'b1; else release pads.chip.core.dec.useq.rom.w[2][17];
        if (stuck == 5) force pads.chip.core.dec.entry.addr[4] = 1'b0; else release pads.chip.core.dec.entry.addr[4];
    end
`else
    logic unused_stuck;
    assign unused_stuck = |stuck;
`endif
`ifdef K5_CHECKER
    wire [63:0] D2;
    wire [1:0] nc;
    wire nc1, nc2, IERR2_n;
    assign D2 = D ^ {8{frc_flip}};
    amd_k5 #(.MODEL(`K5_MODEL)) chk (
        .CLK(clk), .pll_clk(cclk), .pll_mul(nc), .drv_strong(nc1), .BF(bf), .A, .AP, .ADS_n, .ADSC_n, .CACHE_n, .DC, .MIO, .WR, .LOCK_n, .SCYC, .PCD, .PWT, .BE_n, .D(D2), .DP,
        .BRDY_n(brdy_n), .BRDYC_n(1'b1), .NA_n(na_n), .KEN_n(ken_n), .WBWT(wbwt), .EWBE_n(ewbe_n), .A20M_n(a20m_n), .PEN_n(pen_n), .BUSCHK_n(buschk_n),
        .PCHK_n, .APCHK_n, .AHOLD(ahold), .BOFF_n(boff_n), .HOLD(hold), .EADS_n(eads_n), .INV(inv), .BREQ, .HLDA, .HIT_n, .HITM_n,
        .RESET(reset), .INIT(init), .INTR(intr), .NMI(nmi), .SMI_n(smi_n), .STPCLK_n(stpclk_n), .FLUSH_n(flush_n), .IGNNE_n(ignne_n), .FRCMC_n(1'b0), .RS_n(rs_n),
        .SMIACT_n, .FERR_n, .PRDY, .IERR_n(IERR2_n), .TCK(1'b0), .TMS(1'b1), .TDI(1'b1), .TRST_n(trst_n), .TDO(nc2));
    assign ierr_n = IERR2_n;
`else
    assign ierr_n = IERR_n;
`endif
    assign eip = te;
    assign t_ucode = !pads.chip.core.reorder.bnd;
    assign cr0 = pads.chip.core.cr0; assign cr2 = pads.chip.core.sreg.cr2; assign cr3 = pads.chip.core.cr3; assign cr4 = pads.chip.core.cr4;
    assign vec = pads.chip.core.ovec;
    logic [5:0] af;
    assign af = pads.chip.core.reorder.af;
    assign efl = pads.chip.core.efl | {20'b0, af[5], 3'b0, af[4], af[3], 1'b0, af[2], 1'b0, af[1], 1'b0, af[0]};
    always_comb for (int i = 0; i < 8; i++) gpr[i] = pads.chip.core.reorder.rf[i][31:0];
    always_comb for (int i = 0; i < 6; i++) begin sel[i] = pads.chip.core.seg[i].sel; base[i] = pads.chip.core.seg[i].base; end
    assign fcw = pads.chip.core.fcw; assign fsw = pads.chip.core.sreg.fsw; assign ftw = pads.chip.core.sreg.ftw;
    always_comb for (int i = 0; i < 8; i++) begin
        logic [2:0] k;
        k = pads.chip.core.afst.map[pads.chip.core.afst.top + 3'(i)];
        {fpe[i], fpm[i]} = {pads.chip.core.reorder.rf[{2'b10, k, 1'b1}], pads.chip.core.reorder.rf[{2'b10, k, 1'b0}]};
    end
    assign scr = pads.chip.core.reorder.rf[8][31:0];
    // Instruction cache: a line with a linear tag has a physical tag, no
    // physical line is in two ways, and a prefetch line marked as cached is
    // in the way it names (a line read back from the cache has no physical
    // address here: compared without paging only). The first condition is checked for one line per clock.
    logic [8:0] ckn = 0, ckl = 0;
    logic ckv = 0;
    logic [31:5] ckp = 0;
    int ckways;
    always_comb begin
        ckways = 0;
        for (int w = 0; w < 4; w++) if (pads.chip.core.mem.iv[{ckl[8:2], 2'(w)}] && pads.chip.core.mem.ipt[{ckl[8:2], 2'(w)}] == ckp[31:12]) ckways++;
    end
    always_ff @(posedge cclk) begin
        ckn <= ckn + 9'd1;
        ckv <= !reset && pads.chip.core.ia_v && pads.chip.core.ia_ok;
        ckl <= {pads.chip.core.ia_set, pads.chip.core.ia_way};
        ckp <= pads.chip.core.ia_pa;
        if (!reset && !pads.chip.core.brun && !pads.chip.core.tq.v) begin
            if (pads.chip.core.fetch.tv[ckn] && !pads.chip.core.mem.iv[ckn]) begin
                $display("K5 CHECK: instruction cache line %x has no physical tag", ckn);
                $fatal(1);
            end
            if (ckv && (ckways != 1 || !pads.chip.core.mem.iv[ckl] || pads.chip.core.mem.ipt[ckl] != ckp[31:12])) begin
                $display("K5 CHECK: instruction cache line %x stored without its own physical tag", ckp);
                $fatal(1);
            end
            for (int i = 0; i < 2; i++) if (pads.chip.core.fetch.pc[i].v && pads.chip.core.fetch.pc[i].inc && (pads.chip.core.fetch.pc[i].pa != 0 || !pads.chip.core.mem.pg) &&
                pads.chip.core.mem.iv[{pads.chip.core.fetch.pc[i].la[11:5], pads.chip.core.fetch.pc[i].way}] &&
                pads.chip.core.mem.ipt[{pads.chip.core.fetch.pc[i].la[11:5], pads.chip.core.fetch.pc[i].way}] !=
                (pads.chip.core.fetch.pc[i].pa != 0 ? pads.chip.core.fetch.pc[i].pa[31:12] : pads.chip.core.fetch.pc[i].la[31:12])) begin
                $display("K5 CHECK: prefetch line %0d names a way with another line", i);
                $fatal(1);
            end
        end
    end

`ifdef K5_DEBUG
    // One line per processor clock
    int cyc = 0, dfrom = 34, dto = 1 << 30;
    initial begin void'($value$plusargs("from=%d", dfrom)); void'($value$plusargs("to=%d", dto)); end
    always_ff @(posedge cclk) begin
        cyc <= cyc + 1;
        // Dispatch and result clock of every ROP, for tb/test_timing.py
        if ($test$plusargs("tim") && cyc >= dfrom) begin
            for (int k = 0; k < 4; k++) if (3'(k) < pads.chip.core.q_pop) $display("D %0d %0d %0d %0d %x %0d", cyc, pads.chip.core.reorder.hd + 4'(k) + pads.chip.core.reorder.rc[3:0], pads.chip.core.q[k].unit, pads.chip.core.q[k].op, pads.chip.core.q[k].eip, pads.chip.core.q[k].um);
            for (int k = 0; k < 5; k++) if (pads.chip.core.res[k].v) $display("R %0d %0d", cyc, pads.chip.core.res[k].tag);
            for (int k = 0; k < 4; k++) if (3'(k) < 3'(pads.chip.core.reorder.ret)) $display("T %0d %0d", cyc, pads.chip.core.reorder.hd + 4'(k));
            if (pads.chip.core.kill != 0) $display("K %0d %x", cyc, pads.chip.core.kill);
        end
        if (cyc >= dfrom && cyc < dto && $test$plusargs("dbg")) begin
            $display("%6d eip %08x rc %2d hd %2d ret %0d q %0d pop %0d uc %0d.%0d pc %0d bq %2d f_n %2d st %0d dq %b ds %b%b%b cq %b%b iq %b %s%s%s%s kill %04x",
                cyc, te, pads.chip.core.reorder.rc, pads.chip.core.reorder.hd, pads.chip.core.reorder.ret, pads.chip.core.q_n, pads.chip.core.q_pop, pads.chip.core.dec.useq.act, pads.chip.core.dec.useq.pend, pads.chip.core.dec.useq.pc,
                pads.chip.core.dec.cnt, pads.chip.core.f_n, pads.chip.core.mem.st, pads.chip.core.dq.v, pads.chip.core.ds.v, pads.chip.core.ds.nack, pads.chip.core.ds.fault, pads.chip.core.cq.v, pads.chip.core.cack, pads.chip.core.iq.v,
                pads.chip.core.flush ? "F" : ".", pads.chip.core.ev ? "E" : ".", pads.chip.core.bad ? "B" : ".", pads.chip.core.ubr_bad ? "U" : ".", pads.chip.core.kill);
            if ($test$plusargs("seg")) $display("         ss %x base %x lim %x attr %x nul %b cs %x efl %x cpl %0d ev %b%b we %b wa %x wd %x", pads.chip.core.seg[2].sel, pads.chip.core.seg[2].base, pads.chip.core.seg[2].limit, pads.chip.core.seg[2].attr, pads.chip.core.seg[2].nul,
                pads.chip.core.seg[1].sel, pads.chip.core.efl, pads.chip.core.cpl, pads.chip.core.ev, pads.chip.core.sreg.evload, pads.chip.core.sreg.we, pads.chip.core.sreg.wa, pads.chip.core.sreg.wd);
            if ($test$plusargs("mem")) $display("         mem st %0d sn %b %x inv %b hit %b hitm %b cq %b pa %x n %0d d %x ch %b%b st %b cack %b dwe %b set %x way %0d dbe %x wbv %b wba %x dq %b la %x dv %b dd %x f %b n %b pa %x",
                pads.chip.core.mem.st, pads.chip.core.mem.sn.v, {pads.chip.core.mem.sn.pa, 5'b0}, pads.chip.core.mem.sn.inv, pads.chip.core.mem.sr.hit, pads.chip.core.mem.sr.hitm, pads.chip.core.mem.cq.v, pads.chip.core.mem.cq.pa, pads.chip.core.mem.cq.n, pads.chip.core.mem.cq.data[31:0],
                pads.chip.core.mem.ch.hit, pads.chip.core.mem.ch.way, pads.chip.core.mem.ch.st, pads.chip.core.mem.cack, pads.chip.core.mem.dwe, pads.chip.core.mem.mset, pads.chip.core.mem.mway, pads.chip.core.mem.dbe, pads.chip.core.mem.wbv, {pads.chip.core.mem.wba, 5'b0},
                pads.chip.core.mem.dq.v, pads.chip.core.mem.dq.la, pads.chip.core.mem.ds.v, pads.chip.core.mem.ds.data, pads.chip.core.mem.ds.fault, pads.chip.core.mem.ds.nack, pads.chip.core.mem.pa);
            if ($test$plusargs("fet")) begin
                $display("         fet la %x lis %x run %b pp %x bnd %b pc0 %b:%x q%b pc1 %b:%x q%b take %0d want %b %x busy %b", pads.chip.core.fetch.la, pads.chip.core.fetch.lis, pads.chip.core.fetch.run, pads.chip.core.fetch.pp, pads.chip.core.fetch.bound,
                    pads.chip.core.fetch.pc[0].v, {pads.chip.core.fetch.pc[0].la, 5'b0}, pads.chip.core.fetch.pc[0].qv, pads.chip.core.fetch.pc[1].v, {pads.chip.core.fetch.pc[1].la, 5'b0}, pads.chip.core.fetch.pc[1].qv, pads.chip.core.fetch.f_take, pads.chip.core.fetch.want, {pads.chip.core.fetch.want_la, 3'b0}, pads.chip.core.fetch.busy);
                $display("         f_n %0d b %x p %x pw %x plen %0d map %0d acc %b av %0d", pads.chip.core.f_n, pads.chip.core.fetch.f_b, pads.chip.core.fetch.f_p, pads.chip.core.fetch.pw, pads.chip.core.fetch.plen, pads.chip.core.fetch.pmap, pads.chip.core.fetch.accept, pads.chip.core.fetch.av);
            end
            if ($test$plusargs("rob")) for (int k = 0; k < 16; k++) begin
                logic [3:0] g;
                g = pads.chip.core.reorder.hd + 4'(k);
                if (5'(k) < pads.chip.core.reorder.rc) $display("         rob %0d unit %0d op %0d dst %b:%0d done %b fault %b nk %b first %b last %b atom %b ser %b eip %x", g, pads.chip.core.reorder.rob[g].r.unit, pads.chip.core.reorder.rob[g].r.op,
                    pads.chip.core.reorder.rob[g].r.dv, pads.chip.core.reorder.rob[g].r.dst, pads.chip.core.reorder.rob[g].done, pads.chip.core.reorder.rob[g].fault, pads.chip.core.reorder.rob[g].nk, pads.chip.core.reorder.rob[g].r.first,
                    pads.chip.core.reorder.rob[g].r.last, pads.chip.core.reorder.rob[g].r.atom, pads.chip.core.reorder.rob[g].r.ser, pads.chip.core.reorder.rob[g].r.eip);
            end
            if ($test$plusargs("rs")) begin
                if (pads.chip.core.h_alu0.v) $display("         alu0 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.h_alu0.tag, pads.chip.core.h_alu0.r.op, pads.chip.core.h_alu0.ar, pads.chip.core.h_alu0.at, pads.chip.core.h_alu0.a, pads.chip.core.h_alu0.br, pads.chip.core.h_alu0.bt, pads.chip.core.h_alu0.b, pads.chip.core.h_alu0.fr, pads.chip.core.h_alu0.ft);
                if (pads.chip.core.h_alu1.v) $display("         alu1 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.h_alu1.tag, pads.chip.core.h_alu1.r.op, pads.chip.core.h_alu1.ar, pads.chip.core.h_alu1.at, pads.chip.core.h_alu1.a, pads.chip.core.h_alu1.br, pads.chip.core.h_alu1.bt, pads.chip.core.h_alu1.b, pads.chip.core.h_alu1.fr, pads.chip.core.h_alu1.ft);
                if (pads.chip.core.h_bru.v) $display("         bru tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.h_bru.tag, pads.chip.core.h_bru.r.op, pads.chip.core.h_bru.ar, pads.chip.core.h_bru.at, pads.chip.core.h_bru.a, pads.chip.core.h_bru.br, pads.chip.core.h_bru.bt, pads.chip.core.h_bru.b, pads.chip.core.h_bru.fr, pads.chip.core.h_bru.ft);
                if (pads.chip.core.h_fpu[0].v) $display("         fpu.lo tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.h_fpu[0].tag, pads.chip.core.h_fpu[0].r.op, pads.chip.core.h_fpu[0].ar, pads.chip.core.h_fpu[0].at, pads.chip.core.h_fpu[0].a, pads.chip.core.h_fpu[0].br, pads.chip.core.h_fpu[0].bt, pads.chip.core.h_fpu[0].b, pads.chip.core.h_fpu[0].fr, pads.chip.core.h_fpu[0].ft);
                if (pads.chip.core.h_fpu[1].v) $display("         fpu.hi tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.h_fpu[1].tag, pads.chip.core.h_fpu[1].r.op, pads.chip.core.h_fpu[1].ar, pads.chip.core.h_fpu[1].at, pads.chip.core.h_fpu[1].a, pads.chip.core.h_fpu[1].br, pads.chip.core.h_fpu[1].bt, pads.chip.core.h_fpu[1].b, pads.chip.core.h_fpu[1].fr, pads.chip.core.h_fpu[1].ft);
                if (pads.chip.core.lsu.h[0].v) $display("         ls0 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.lsu.h[0].tag, pads.chip.core.lsu.h[0].r.op, pads.chip.core.lsu.h[0].ar, pads.chip.core.lsu.h[0].at, pads.chip.core.lsu.h[0].a, pads.chip.core.lsu.h[0].br, pads.chip.core.lsu.h[0].bt, pads.chip.core.lsu.h[0].b, pads.chip.core.lsu.h[0].fr, pads.chip.core.lsu.h[0].ft);
                if (pads.chip.core.lsu.h[1].v) $display("         ls1 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", pads.chip.core.lsu.h[1].tag, pads.chip.core.lsu.h[1].r.op, pads.chip.core.lsu.h[1].ar, pads.chip.core.lsu.h[1].at, pads.chip.core.lsu.h[1].a, pads.chip.core.lsu.h[1].br, pads.chip.core.lsu.h[1].bt, pads.chip.core.lsu.h[1].b, pads.chip.core.lsu.h[1].fr, pads.chip.core.lsu.h[1].ft);
            end
            if ($test$plusargs("biu")) $display("         act %0d op %0d xq %b.%0d xd %b sbe %b ew %b sbv %b biu %0d ads %b brdy %b rt %b rs %b btb %0d btc %0d dtb %b dtc %b act %b boffq %b hlda %b rst %b", pads.chip.core.act.st, pads.chip.core.act.op, pads.chip.core.act.xq.v, pads.chip.core.act.xq.op, pads.chip.core.act.xdone, pads.chip.core.act.sbempty, pads.chip.core.act.ewbe_ok, {pads.chip.core.lsu.sb[0].v, pads.chip.core.lsu.sb[1].v}, pads.chip.biu.st, ads_n, brdy_n, pads.chip.biu.rt, pads.chip.biu.rs, pads.chip.biu.btb, pads.chip.biu.btc, pads.chip.biu.dtb, pads.chip.biu.dtc, pads.chip.biu.act, pads.chip.biu.boffq, hlda, pads.chip.biu.rst);
            for (int k = 0; k < 5; k++) if (pads.chip.core.res[k].v)
                $display("         res%0d tag %0d d %011x f %02x fault %b vec %0d", k, pads.chip.core.res[k].tag, pads.chip.core.res[k].d, pads.chip.core.res[k].f, pads.chip.core.res[k].fault, pads.chip.core.res[k].vec);
            for (int k = 0; k < 4; k++) if (k < pads.chip.core.q_pop)
                $display("         disp unit %0d op %0d sz %0d dst %b:%0d a %b:%0d b %b:%0d imm %b %x eip %x %s%s", pads.chip.core.q[k].unit, pads.chip.core.q[k].op, pads.chip.core.q[k].sz, pads.chip.core.q[k].dv, pads.chip.core.q[k].dst,
                    pads.chip.core.q[k].av, pads.chip.core.q[k].a, pads.chip.core.q[k].bv, pads.chip.core.q[k].b, pads.chip.core.q[k].bimm, pads.chip.core.q[k].imm, pads.chip.core.q[k].eip, pads.chip.core.q[k].last ? "L" : "", pads.chip.core.q[k].flush ? "F" : "");
        end
    end
`endif
endmodule
