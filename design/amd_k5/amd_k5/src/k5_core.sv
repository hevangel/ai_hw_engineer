// AMD K5 core: four-issue out-of-order machine built from the fetch unit
// with its predecoded instruction cache, the decoder, the reservation
// stations and execution units on five result buses, the reorder buffer,
// and the memory unit with the physical cache tags.
module k5_core
    import k5_pkg::*;
#(parameter int MODEL = 1, parameter int STEPPING = 4) (
    input  logic        clk, rst_n,
    // Bus unit
    output logic        bv,
    output bus_req_t    bq,
    output logic [255:0] bline,
    input  bus_rsp_t    bs,
    input  snq_t        sn,
    output snr_t        sr,
    input  logic        ewbe_ok,
    input  logic        mchk, mchk_buschk,
    input  logic [31:0] mc_addr,
    input  logic [4:0]  mc_type,
    // Interrupt pins, latched and synchronized
    input  logic        i_init, i_nmi, i_smi, i_flush, i_intr, i_stop, i_rs, ignne, a20m,
    output logic        t_init, t_nmi, t_smi, t_flush,
    output logic        ferr, smm, halted, shut, stopped, prdy,
    input  logic        bist,
    input  logic        bistkeep,       // RUNBIST: stay in reset after the test
    output logic        bistfin,
    output logic [8:0]  bistres,
    // Trace
    output logic [2:0]  t_n,
    output logic [3:0][5:0] t_f,
    output logic        t_ev,
    output logic [31:0] t_eip
);
    // The self-test holds the pipeline in reset and owns the arrays.
    logic brun, prst_n, mdone, fdone;
    logic [31:0] mdata, fdata;
    areq_t tq, atq, btq;
    logic [11:0] bra, bpa;
    logic [3:0][107:0] brw;
    logic [15:0] bpk;
    assign prst_n = rst_n && !brun;
    assign tq = brun ? btq : atq;
    k5_bist #(.MODEL(MODEL)) selftest (.clk, .rst_n, .start(bist), .keep(bistkeep), .run(brun), .fin(bistfin), .res(bistres), .tq(btq),
                                       .tdone(mdone || fdone), .tdata(mdata | fdata), .ra(bra), .rw(brw), .pk(bpk), .pa(bpa));

    // Special registers
    logic we, eipv, eipwn, done, evload, evrf, cr2v, dr6bs, dr6bd, iov, ioin, fpv, fdv, fxv, fstv, haltclr, smi_halt, smion, smioff;
    logic [7:0] wa, evvec, ovec, ra;
    logic [31:0] wd, eipn, cr2n, fpip, fda, r_esi, r_ecx, r_edi, rarg, rneip, rd, msrlo, msrhi, msrhiw;
    logic [15:0] everr, iop, fdsn, fcw;
    logic [3:0] evist, dr6set, oist;
    logic [10:0] fpop;
    logic [13:0] fx;
    logic [1:0] rsel, inhib, inht, cpl;
    fpst_t fstn, afst;
    logic [7:0][1:0] ftagc;
    logic [63:0] tsc;
    logic [31:0] cr0, cr3, cr4, efl, dr7, aeip;
    seg_t [12:0] seg;
    logic [3:0][31:0] dr;
    logic fes, dlv, eipw, nmim, tlbf, tlbg, linv;
    logic [5:0] fexc;
    k5_sreg #(.MODEL(MODEL), .STEPPING(STEPPING)) sreg (
        .clk, .rst_n(prst_n), .we, .wa, .wd, .ra, .rarg, .rsel, .rneip, .rd, .eipwn, .eipv, .eipn, .done, .evload, .evvec, .everr, .evist, .evrf,
        .cr2v, .cr2n, .dr6set, .dr6bs, .dr6bd, .iov, .ioin, .iop, .ioesi(r_esi), .ioecx(r_ecx), .ioedi(r_edi), .fpv, .fpop, .fpip, .fdv, .fda, .fdsn,
        .fxv, .fx, .fstv, .fstn, .ftagc, .haltset(1'b0), .haltclr, .smi_halt, .smion, .smioff, .msrlo, .msrhi, .tsc,
        .cr0, .cr3, .cr4, .efl, .cpl, .seg, .dr, .dr7, .aeip, .fcw, .fexc, .fes, .afst, .dlv, .ovec, .oist, .eipw, .nmim, .smm, .inhib, .inht,
        .tlbf, .tlbg, .linv, .msrhiw);
    logic pe, vm, user, amask;
    assign pe = cr0[0]; assign vm = efl[17]; assign user = cpl == 3; assign amask = a20m && !smm;

    // ------------------------------------------------------------------
    // Fetch and decode
    logic flush, flushx, flush_arch, ev, ubr_ok, ubr_bad, rob_empty, srbusy, uc_busy, dec_empty;
    logic [15:0] kill;
    logic [31:0] flush_eip, ev_neip;
    logic [7:0] ev_mrm;
    fpst_t flush_fst;
    logic [11:0] ev_addr, ubr_addr;
    logic [4:0] f_n, f_take;
    logic [15:0][7:0] f_b;
    logic [15:0][4:0] f_p;
    logic f_pt, f_fault;
    logic [31:0] f_ptgt, f_addr;
    logic [15:0] f_err;
    logic [7:0] hwcr;
    bpu_t bp;
    ireq_t iq;
    irsp_t is;
    logic iack, ia_v, ia_ok, inv, inva;
    logic [6:0] ia_set, inv_set;
    logic [1:0] ia_way, inv_way, pc_v, pc_inv;
    logic [31:5] ia_pa;
    logic [1:0][31:5] pc_pa;
    logic xdone, ilpg, wa_ok;
    k5_fetch #(.MODEL(MODEL)) fetch (.clk, .rst_n, .flush(flush || brun), .flush_la(seg[S_CS].base + flush_eip), .d(seg[S_CS].attr[10]), .user, .a20m(amask), .dbp(hwcr[5]), .dic(hwcr[6]),
                    .bp, .f_n, .f_b, .f_p, .f_pt, .f_ptgt, .f_take, .f_fault, .f_err, .f_addr, .iq, .iack, .is, .ia_v, .ia_set, .ia_way, .ia_pa,
                    .ia_ok, .inv, .inva, .inv_set, .inv_way, .linv((linv && !brun) || inva || ilpg), .pc_v, .pc_pa, .pc_inv, .tq, .tdone(fdone), .tdata(fdata));
    rop_t [3:0] q;
    logic [3:0] q_n, ibp_en;
    logic [2:0] q_pop;
    always_comb for (int i = 0; i < 4; i++) ibp_en[i] = |dr7[2*i +: 2] && dr7[16 + 4*i +: 4] == 0;
    k5_decode dec (.clk, .rst_n(prst_n), .f_n, .f_b, .f_p, .f_pt, .f_ptgt, .f_take, .f_fault, .f_err, .f_addr,
                   .flush, .flush_eip, .flush_fst, .afst, .flush_arch, .ev, .ev_addr, .ev_mrm, .ev_neip, .ubr_ok, .ubr_bad, .ubr_addr,
                   .hold(halted || shut), .d(seg[S_CS].attr[10]), .ssb(seg[S_SS].attr[10]), .tmpb(seg[12].attr[10]), .tss32(seg[S_TR].attr[3]), .df(efl[10]), .pg(cr0[31]),
                   .nt(efl[14]), .vme(cr4[0]), .pvi(cr4[1] && pe && !vm && cpl == 3), .smm, .pe, .vm, .nofp(cr0[2] || cr0[3]), .mpts(cr0[1] && cr0[3]), .rf(efl[16] || inht[1]), .cpl, .iopl(efl[13:12]),
                   .csbase(seg[S_CS].base), .cslimit(seg[S_CS].limit), .ibp_en, .dr, .rob_empty, .srbusy, .q, .q_n, .q_pop, .uc_busy, .empty(dec_empty), .bist(brun), .bra, .brw, .bpk, .bpa);

    // ------------------------------------------------------------------
    // Reorder buffer
    rs_t d_alu0, d_alu1, d_bru;
    rs_t [1:0] d_ls, d_fpu;
    logic [2:0] c_alu0, c_alu1, c_bru, c_ls, c_fpu;
    logic fpu_pop, nkset, stret, bad, i_smc, t_smc, cdone, btrace, rsmc, sbempty;
    res_t [4:0] res;
    logic [1:0][31:0] lsea;
    logic [15:0] sdok, old, ccs;
    logic [3:0] nktag, btag;
    logic [31:0] beip, csrc, ctgt;
    fpst_t bfst;
    creqop_t cop;
    logic i_mc, t_mc;
    k5_rob reorder (.clk, .rst_n(prst_n), .q, .q_n, .q_pop, .empty(rob_empty), .srbusy, .d_alu0, .d_alu1, .d_bru, .d_ls, .d_fpu,
                .c_alu0, .c_alu1, .c_bru, .c_ls, .c_fpu, .fpu_pop, .fcw, .res, .lsea, .sdok, .nkset, .nktag, .old, .stret,
                .bad, .ubr_bad, .btag, .beip, .bfst, .kill, .flush, .flushx, .flush_eip, .flush_fst, .flush_arch, .ev, .ev_addr, .ev_mrm, .ev_neip,
                .we, .wa, .wd, .eipwn, .eipv, .eipn, .done, .evload, .evvec, .everr, .evist, .evrf, .cr2v, .cr2n, .dr6set, .dr6bs, .dr6bd,
                .iov, .ioin, .iop, .fpv, .fpop, .fpip, .fdv, .fda, .fdsn, .fxv, .fx, .fstv, .fstn, .ftagc, .r_esi, .r_ecx, .r_edi,
                .cr0, .cr4, .efl, .aeip, .seg, .fes, .dlv, .eipw, .nmim, .smm, .ovec, .ovx(oist[2:1] == 0), .inhib, .inht, .afst, .haltclr, .smi_halt,
                .i_init, .i_nmi, .i_smi, .i_flush, .i_mc, .i_intr, .i_stop, .i_rs, .i_smc, .ignne, .rsmc, .sbempty,
                .t_init, .t_nmi, .t_smi, .t_flush, .t_mc, .t_smc, .ferr, .cop, .cdone, .csrc, .ctgt, .ccs, .btrace, .halted, .shut, .t_n, .t_f, .t_ev);
    assign t_eip = aeip;
    assign btrace = hwcr[5] && hwcr[3:1] == 3'b001;

    // ------------------------------------------------------------------
    // Execution units
    function automatic iss_t issue(input rs_t h, input logic [15:0] k);
        issue = '{h.v && h.ar && h.br && h.fr && !k[h.tag], h.tag, h.r, h.a, h.b, h.f};
        if (h.r.ahi) issue.a = {33'b0, h.a[15:8]};
        if (h.r.bhi) issue.b = {33'b0, h.b[15:8]};
    endfunction
    rs_t h_alu0, h_alu1, h_bru;
    rs_t [1:0] h_fpu;
    logic busy0, busy1, p_bru;
    iss_t is0, is1;
    res_t rbru, rl, rh, r1;
    assign is0 = issue(h_alu0, kill);
    assign is1 = issue(h_alu1, kill);
    k5_rs #(.N(2)) s_alu0 (.clk, .rst_n(prst_n), .in(d_alu0), .res, .kill, .pop({1'b0, res[0].v}), .head(h_alu0), .cnt(c_alu0));
    k5_rs #(.N(2)) s_alu1 (.clk, .rst_n(prst_n), .in(d_alu1), .res, .kill, .pop({1'b0, res[1].v}), .head(h_alu1), .cnt(c_alu1));
    k5_rs #(.N(2)) s_bru (.clk, .rst_n(prst_n), .in(d_bru), .res, .kill, .pop({1'b0, p_bru}), .head(h_bru), .cnt(c_bru));
    // ASSUMPTION A13: two pairs of ROPs, which fits SDG table 2-3.
    k5_rs #(.N(4), .NP(2)) s_fpu (.clk, .rst_n(prst_n), .in(d_fpu), .res, .kill, .pop({fpu_pop, 1'b0}), .head(h_fpu), .cnt(c_fpu));
    logic divkill;
    assign divkill = flushx && kill[h_alu0.tag];
    k5_alu #(.SH(0)) alu0 (.clk, .rst_n(prst_n), .i(is0), .sysfl(efl), .flush(divkill), .busy(busy0), .o(res[0]));
    k5_alu #(.SH(1)) alu1 (.clk, .rst_n(prst_n), .i(is1), .sysfl(efl), .flush(1'b0), .busy(busy1), .o(res[1]));
    k5_fpu fpu (.clk, .rst_n(prst_n), .lo(h_fpu[0]), .hi(h_fpu[1]), .flush(flushx), .kill, .fcw, .pop(fpu_pop), .rl, .rh);
    logic av, adone, agp;
    logic [4:0] aop;
    logic [31:0] aa, ab, ad;
    k5_bru bru (.clk, .rst_n(prst_n), .h(h_bru), .kill, .busy(rh.v), .pop(p_bru), .o(rbru), .bad, .btag, .beip, .bfst, .ubr_ok, .ubr_bad, .ubr_addr, .bp,
                .ra, .rarg, .rsel, .rneip, .rd, .av, .aop, .aa, .ab, .adone, .agp, .ad, .cr0, .cr4, .efl, .dr7, .cpl, .seg, .dlvx({dlv, oist[1]}));
    assign res[3] = rl.v ? rl : r1;
    assign res[4] = rh.v ? rh : rbru;

    // ------------------------------------------------------------------
    // Load/store unit, data cache, memory unit
    logic [1:0][31:0] cla;
    logic [1:0] chit;
    ltag_t [1:0] cht;
    logic [1:0][1:0] cway;
    logic [1:0][63:0] chq;
    logic [1:0][20:0] cptag;
    dreq_t dq;
    drsp_t ds;
    creq_t cq;
    logic cack, midle, smc;
    logic [1:0][31:5] rtl;
    logic [3:0] sbr;
    logic [3:0][1:0][31:5] sbl;
    k5_lsu lsu (.clk, .rst_n(prst_n), .in(d_ls), .cnt(c_ls), .res, .kill, .old, .fpbus(rl.v), .seg, .pmode(pe && !vm), .vm, .user, .wp(cr0[16]),
                .ac(cr0[18] && efl[18]), .a20m(amask), .ddc(hwcr[7]), .dr, .dr7, .de(cr4[3]), .r0(res[2]), .r1, .rea(lsea), .sdok, .nkset, .nktag, .stret, .sbempty, .smcwait(i_smc), .rtl, .sbr, .sbl,
                .cla, .chit, .cht, .cway, .chq, .cptag, .dq, .ds, .cq, .cack);
    logic [5:0] mset;
    logic [1:0] mway;
    logic [255:0] mline, dwd;
    ltag_t mtag, twd;
    logic dwe, twe;
    logic [31:0] dbe;
    k5_dcache dcache (.clk, .rst_n, .la(cla), .hit(chit), .ht(cht), .hway(cway), .hq(chq), .mset, .mway, .mline, .mtag, .dwe, .dbe, .dwd, .twe, .twd,
                      .linv((linv && !brun) || inva || ilpg));
    xreq_t xq;
    logic [7:0] xdata;
    logic [31:0] ilpg_la, wa_pa;
    k5_mem #(.MODEL(MODEL)) mem (.clk, .rst_n, .pg(cr0[31]), .wp(cr0[16]), .cd(cr0[30]), .nw(cr0[29]), .pse(cr4[4]), .pge(cr4[7]), .cr3(cr3[31:12]), .cr3_pcd(cr3[4]), .cr3_pwt(cr3[3]),
                .ddc(hwcr[7]), .dic(hwcr[6]), .a20m(amask), .tlbf(tlbf && !brun), .tlbg(tlbg && !brun), .ilpg, .ilpg_la, .wa_pa, .wa_ok, .dq, .ds, .cq, .cack, .cla, .cway, .cptag,
                .mset, .mway, .mline, .mtag, .dwe, .dbe, .dwd, .twe, .twd, .iq, .iwalk(rob_empty && dec_empty), .iack, .is, .ia_v, .ia_set, .ia_way, .ia_pa, .ia_ok,
                .inv, .inva, .inv_set, .inv_way, .pc_v, .pc_pa, .pc_inv, .smc, .rtl, .t_n, .restart(flush_arch), .rsmc, .sbr, .sbl, .xq, .xdone, .xdata, .bv, .bq, .bline, .bs, .ewbe_ok, .sn, .sr, .idle(midle), .tq, .tdone(mdone), .tdata(mdata));
    always_ff @(posedge clk) i_smc <= prst_n && (smc || (stret && rsmc) || (i_smc && !t_smc));

    k5_act #(.MODEL(MODEL)) act (.clk, .rst_n(prst_n), .av, .aop, .aa, .ab, .adone, .agp, .ad, .cancel(flushx && !(cop != C_NONE)), .cop, .cdone, .csrc, .ctgt, .ccs, .ctcs(seg[S_CS].sel),
                .cmode({vm, pe, seg[S_CS].attr[10]}), .wake(haltclr), .halted, .shut, .stopped, .prdy, .stpclk(i_stop), .rs(i_rs), .smion, .smioff,
                .sbempty, .midle, .ewbe_ok, .xq, .xdone, .xdata, .ilpg, .ilpg_la, .tq(atq), .tdone(mdone || fdone), .tdata(mdata | fdata), .msrhiw, .msrlo, .msrhi, .tsc, .hwcr, .wa_pa, .wa_ok,
                .mchk, .mchk_pen(mchk_buschk && cr4[6]), .mc_addr, .mc_type, .mcreq(i_mc), .mctaken(t_mc), .bistres);
    logic unused;
    assign unused = &{1'b0, fexc, busy0, busy1, uc_busy};
endmodule
