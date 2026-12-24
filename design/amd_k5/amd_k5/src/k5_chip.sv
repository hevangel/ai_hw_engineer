// K5 core, bus unit and pin conditioning. `clk` is the bus clock CLK and
// `cclk` the processor clock the PLL derives from it (TRM table 5-4).
module k5_chip
    import k5_pkg::*;
#(parameter int MODEL = 1, parameter int STEPPING = 4) (
    input  logic        clk, cclk,
    input  logic        reset, init, flush_n, smi_n, nmi, intr, stpclk_n, rs_n, ignne_n, a20m_n,
    output logic        ads_n,
    output logic [31:3] a_o,
    output logic        a_oe, c_oe,
    output logic        ap_o,
    output logic [7:0]  be_n,
    output logic        cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0] d_o,
    output logic [7:0]  dp_o,
    output logic        d_oe,
    output logic        breq, hlda, hit_n, hitm_n, apchk_n, pchk_n,
    output logic        ferr_n, smiact_n, prdy,
    input  logic [63:0] d_i,
    input  logic [7:0]  dp_i,
    input  logic [31:5] a_i,
    input  logic        ap_i,
    input  logic        brdy_n, ken_n, na_n, wbwt, boff_n, ahold, hold, eads_n, inv, ewbe_n, pen_n, buschk_n,
    input  logic        bistkeep,       // self-test of the TAP: stop when it is done
    output logic [8:0]  bistres,
    output logic        halted, stopped,
    // Trace
    output logic [2:0]  t_n,
    output logic [3:0][5:0] t_f,
    output logic        t_ev,
    output logic [31:0] t_eip
);
    // Reset and pins sampled by CLK
    logic rst1, rst, bist;
    typedef struct packed {logic init, flush, smi, nmi, intr, stp, rs, ignne, a20m;} pin_t;
    pin_t p1, p2, c1, c2;
    always_ff @(posedge clk) begin
        rst1 <= reset; rst <= rst1;
        p1 <= '{init, !flush_n, !smi_n, nmi, intr, !stpclk_n, !rs_n, !ignne_n, !a20m_n};
        p2 <= p1;
        if (rst && !rst1) bist <= p1.init;     // self-test request at the end of RESET
    end
    // Edge-triggered interrupts are held until the core takes them.
    logic crst, crst_n, l_init, l_flush, l_smi, l_nmi, t_init, t_nmi, t_smi, t_flush;
    assign crst_n = !crst;
    always_ff @(posedge cclk) begin
        crst <= rst; c1 <= p2; c2 <= c1;
        l_init <= (l_init && !t_init) || (c1.init && !c2.init);
        l_flush <= (l_flush && !t_flush) || (c1.flush && !c2.flush);
        l_smi <= (l_smi && !t_smi) || (c1.smi && !c2.smi);
        l_nmi <= (l_nmi && !t_nmi) || (c1.nmi && !c2.nmi);
        if (crst) begin l_init <= 0; l_flush <= 0; l_smi <= 0; l_nmi <= 0; end
    end

    logic bv, ewbe_ok, mchk, mchk_pen, ferr, smm, shut;
    bus_req_t bq;
    logic [255:0] bline;
    bus_rsp_t bs;
    snq_t sn;
    snr_t sr;
    logic [31:0] mc_addr;
    logic [4:0] mc_type;
    logic unused, bfin;
    k5_core #(.MODEL(MODEL), .STEPPING(STEPPING)) core (
        .clk(cclk), .rst_n(crst_n), .bv, .bq, .bline, .bs, .sn, .sr, .ewbe_ok, .mchk, .mchk_buschk(mchk_pen), .mc_addr, .mc_type,
        .i_init(l_init), .i_nmi(l_nmi), .i_smi(l_smi), .i_flush(l_flush), .i_intr(c1.intr), .i_stop(c1.stp), .i_rs(c1.rs), .ignne(c1.ignne), .a20m(c1.a20m),
        .t_init, .t_nmi, .t_smi, .t_flush, .ferr, .smm, .halted, .shut, .stopped, .prdy, .bist, .bistkeep, .bistfin(bfin), .bistres, .t_n, .t_f, .t_ev, .t_eip);
    k5_biu #(.MODEL(MODEL)) biu (
        .cclk, .crst_n, .bv, .bq, .bline, .bs, .sn, .sr, .ewbe_ok, .mchk, .mchk_pen, .mc_addr, .mc_type, .clk, .rst,
        .ads_n, .a_o, .a_oe, .c_oe, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc, .d_o, .dp_o, .d_oe,
        .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n, .d_i, .dp_i, .a_i, .ap_i, .brdy_n, .ken_n, .na_n, .wbwt, .boff_n, .ahold, .hold,
        .eads_n, .inv, .ewbe_n, .pen_n, .buschk_n);
    always_ff @(posedge clk) begin ferr_n <= !ferr; smiact_n <= !smm; end
    assign unused = shut ^ bfin;
endmodule
