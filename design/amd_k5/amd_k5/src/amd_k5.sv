// AMD-K5 processor, 296-pin SPGA (Socket 5/7). Pin names follow AMD 18522F;
// `_n` marks active-low signals. This level holds the pads, the inputs
// sampled at the end of RESET, the functional redundancy checker and the
// boundary scan register.
//
// The clock multiplier is an analog macro outside this RTL: `pll_mul` tells
// it the ratio (0: 3/2, 1: 7/4, 2: 2) and `pll_clk` is its output, with
// every CLK edge on a pll_clk edge.
//
// Outputs are bidirectional nets because a functional redundancy checker
// observes them (SDG 20007E, "Functional-Redundancy Checking").
module amd_k5 #(parameter int MODEL = 1, parameter int STEPPING = 4) (
    input  wire         CLK,
    input  wire         pll_clk,
    output logic [1:0]  pll_mul,
    output logic        drv_strong,     // pads of A21-A3, ADS#, HITM# and W/R#: strong drivers
    input  wire [1:0]   BF,             // Model 0 has BF[0] only
    // Address and bus cycle definition
    inout  wire [31:3]  A,
    inout  wire         AP, ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT,
    inout  wire [7:0]   BE_n,
    inout  wire [63:0]  D,
    inout  wire [7:0]   DP,
    input  wire         BRDY_n, BRDYC_n, NA_n, KEN_n, WBWT, EWBE_n,
    input  wire         A20M_n, PEN_n, BUSCHK_n,
    inout  wire         PCHK_n, APCHK_n,
    // Arbitration and inquire cycles
    input  wire         AHOLD, BOFF_n, HOLD, EADS_n, INV,
    inout  wire         BREQ, HLDA, HIT_n, HITM_n,
    // Interrupts and control
    input  wire         RESET, INIT, INTR, NMI, SMI_n, STPCLK_n, FLUSH_n, IGNNE_n, FRCMC_n, RS_n,
    inout  wire         SMIACT_n, FERR_n, PRDY,
    output wire         IERR_n,
    // Test access port
    input  wire         TCK, TMS, TDI, TRST_n,
    output wire         TDO
);
    localparam int K = MODEL == 0 ? 0 : 1;      // Models 1 to 3 have a second BF pin
    localparam int N = 261 + K;

    // ------------------------------------------------------------------
    // Boundary scan
    logic [N-1:0] cap, upd;
    logic extest, highz, all1, all0, usehdt, runbist, tdo, tdo_oe;
    logic [8:0] bistres;
    k5_tap #(.MODEL(MODEL), .STEPPING(STEPPING), .N(N)) tap (
        .tck(TCK), .tms(TMS), .tdi(TDI), .trst_n(TRST_n), .tdo, .tdo_oe, .cap, .upd, .extest, .highz, .all1, .all0, .usehdt, .runbist, .bistres);
    assign TDO = tdo_oe ? tdo : 1'bz;

    // The core's inputs keep their values while the pins are under test.
    typedef struct packed {
        logic [31:5] a;
        logic [63:0] d;
        logic [7:0] dp;
        logic ap, brdy_n, na_n, ken_n, wbwt, ewbe_n, a20m_n, pen_n, buschk_n, ahold, boff_n, hold, eads_n, inv;
        logic reset, init, intr, nmi, smi_n, stpclk_n, flush_n, ignne_n, frcmc_n, rs_n;
        logic [1:0] bf;
    } in_t;
    in_t pin, held, ci;
    assign pin = '{A[31:5], D, DP, AP, BRDY_n && BRDYC_n, NA_n, KEN_n, WBWT, EWBE_n, A20M_n, PEN_n, BUSCHK_n, AHOLD, BOFF_n, HOLD, EADS_n, INV,
                   RESET, INIT, INTR, NMI, SMI_n, STPCLK_n, FLUSH_n, IGNNE_n, FRCMC_n, RS_n, BF};
    logic frozen;
    assign frozen = extest || all1 || all0;
    always_ff @(posedge TCK) if (!frozen) held <= pin;
    always_comb begin
        ci = frozen ? held : pin;
        if (runbist) ci.reset = pin.reset;      // RESET still works during RUNBIST
    end

    // ------------------------------------------------------------------
    // End of RESET; reset faked for RUNBIST (15 clocks)
    logic rq, flt, checker_;
    logic [1:0] tb1, bfq;
    logic tbrun;
    logic [3:0] tcnt;
    logic crst, treset;
    always_ff @(posedge CLK) begin
        rq <= ci.reset;
        if (ci.reset) begin flt <= 0; checker_ <= 0; bfq <= ci.bf; end
        if (rq && !ci.reset) drv_strong <= !BRDYC_n && !BUSCHK_n;       // TRM sec. 5.2.2
        if (rq && !ci.reset) begin flt <= !ci.flush_n; checker_ <= !ci.frcmc_n; end
        tb1 <= {tb1[0], runbist};
        if (tb1[1] != tbrun) begin tbrun <= tb1[1]; tcnt <= 4'd15; end      // on entry and on exit
        else if (tcnt != 0) tcnt <= tcnt - 4'd1;
        if (ci.reset) begin tcnt <= 0; tbrun <= 0; end
    end
    assign treset = tcnt != 0;
    assign crst = ci.reset || treset;
    logic [1:0] bfs;
    assign bfs = ci.reset ? ci.bf : bfq;
    // Data sheet 18522F: BF = 0 selects 2x on Model 0. Models 1 to 3: 10 or 11 is 1.5x; 00 is 1.75x on Model 2 and 2x on Model 3.
    // ASSUMPTION A2: the reserved combinations select 1.5x.
    always_comb
        if (MODEL == 0) pll_mul = bfs[0] ? 2'd0 : 2'd2;
        else if (MODEL == 2) pll_mul = bfs == 2'b00 ? 2'd1 : 2'd0;
        else if (MODEL == 3) pll_mul = bfs == 2'b00 ? 2'd2 : 2'd0;
        else pll_mul = 2'd0;

    // ------------------------------------------------------------------
    logic [31:3] a_o;
    logic [7:0] be_n, dp_o;
    logic [63:0] d_o;
    logic a_oe, c_oe, d_oe, ap_o, ads_n, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc, breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, ferr_n, smiact_n, prdy;
    logic halted, stopped, t_ev;
    logic [2:0] t_n;
    logic [3:0][5:0] t_f;
    logic [31:0] t_eip;
    k5_chip #(.MODEL(MODEL), .STEPPING(STEPPING)) chip (
        .clk(CLK), .cclk(pll_clk), .reset(crst), .init(ci.init || tbrun), .bistkeep(tbrun),
        .flush_n(ci.flush_n), .smi_n(ci.smi_n), .nmi(ci.nmi), .intr(ci.intr), .stpclk_n(ci.stpclk_n), .rs_n(ci.rs_n && !usehdt), .ignne_n(ci.ignne_n),
        .a20m_n(ci.a20m_n), .ads_n, .a_o, .a_oe, .c_oe, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc, .d_o, .dp_o, .d_oe,
        .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n, .ferr_n, .smiact_n, .prdy, .d_i(ci.d), .dp_i(ci.dp), .a_i(ci.a), .ap_i(ci.ap),
        .brdy_n(ci.brdy_n), .ken_n(ci.ken_n), .na_n(ci.na_n), .wbwt(ci.wbwt), .boff_n(ci.boff_n), .ahold(ci.ahold), .hold(ci.hold),
        .eads_n(ci.eads_n), .inv(ci.inv), .ewbe_n(ci.ewbe_n), .pen_n(ci.pen_n), .buschk_n(ci.buschk_n), .bistres, .halted, .stopped,
        .t_n, .t_f, .t_ev, .t_eip);

    // ------------------------------------------------------------------
    // Pads
    typedef struct packed {logic ads_n, adsc_n, cache_n, dc, mio, wr, lock_n, scyc, pcd, pwt; logic [7:0] be_n;} ctl_t;
    typedef struct packed {logic pchk_n, apchk_n, breq, hlda, hit_n, hitm_n, smiact_n, ferr_n, prdy;} alw_t;   // never floated by the bus
    typedef struct packed {logic [31:3] a; logic ap; logic [63:0] d; logic [7:0] dp; ctl_t c; alw_t w;} out_t;
    out_t core, scan, po, pi;
    logic oa, od, oc, ow, ierr_n, dead;
    assign core = '{a_o, ap_o, d_o, dp_o, '{ads_n, ads_n, cache_n, dc, mio, wr, lock_n, scyc, pcd, pwt, be_n},
                    '{pchk_n, apchk_n, breq, hlda, hit_n, hitm_n, smiact_n, ferr_n, prdy}};
    always_comb begin
        scan.a = '0;
        for (int i = 21; i <= 31; i++) scan.a[i] = upd[155 + K + 2 * (i - 21)];
        for (int i = 3; i <= 20; i++) scan.a[i] = upd[177 + K + 2 * (i - 3)];
        for (int i = 0; i < 64; i++) scan.d[i] = upd[18 * (7 - i / 8) + 2 + 2 * (7 - i % 8)];
        for (int i = 0; i < 8; i++) scan.dp[i] = upd[18 * (7 - i)];
        scan.ap = upd[249 + K];
        scan.c = '{upd[228 + K], upd[227 + K], upd[229 + K], upd[251 + K], upd[245 + K], upd[224 + K], upd[234 + K], upd[214 + K], upd[235 + K], upd[233 + K],
                   {upd[216 + K], upd[217 + K], upd[218 + K], upd[219 + K], upd[220 + K], upd[221 + K], upd[222 + K], upd[223 + K]}};
        scan.w = '{upd[254 + K], upd[255 + K], upd[252 + K], upd[241 + K], upd[225 + K], upd[237 + K], upd[253 + K], upd[259 + K], upd[256 + K]};
        po = all1 ? '1 : all0 ? '0 : extest ? scan : core;
        dead = highz || flt || (checker_ && !frozen);
        oa = !dead && (extest ? !upd[213 + K] : all1 || all0 || a_oe);
        od = !dead && (extest ? !upd[144] : all1 || all0 || d_oe);
        oc = !dead && (extest ? !upd[257 + K] : all1 || all0 || c_oe);
        ow = !dead;
    end
    assign A = oa ? po.a : 'z;
    assign AP = oa ? po.ap : 1'bz;
    assign D = od ? po.d : 'z;
    assign DP = od ? po.dp : 'z;
    assign {ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT, BE_n} = oc ? po.c : 'z;
    assign {PCHK_n, APCHK_n, BREQ, HLDA, HIT_n, HITM_n, SMIACT_n, FERR_n, PRDY} = ow ? po.w : 'z;
    assign IERR_n = highz || flt ? 1'bz : all1 ? 1'b1 : all0 ? 1'b0 : extest ? upd[260 + K] : ierr_n;

    // ------------------------------------------------------------------
    // Functional redundancy checking: IERR# for one clock, two clocks after a mismatch
    logic mism, m1;
    assign pi = '{A, AP, D, DP, '{ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT, BE_n},
                  '{PCHK_n, APCHK_n, BREQ, HLDA, HIT_n, HITM_n, SMIACT_n, FERR_n, PRDY}};
    always_comb begin
        mism = pi.w != core.w;
        if (a_oe && {pi.a, pi.ap} != {core.a, core.ap}) mism = 1;
        if (d_oe && {pi.d, pi.dp} != {core.d, core.dp}) mism = 1;
        if (c_oe && pi.c != core.c) mism = 1;
    end
    always_ff @(posedge CLK) begin
        m1 <= checker_ && !crst && !prdy && mism;
        ierr_n <= !m1;
    end

    // ------------------------------------------------------------------
    // Boundary scan cells, SDG tables 4-8 (Model 0) and 4-9 (Models 1 to 3).
    // ASSUMPTION A4: table 4-7 gives the numbers of the control cells for Model 0;
    // they move by one with the BF1 cell, as table 4-9 shows.
    always_comb begin
        cap = '0;
        for (int i = 0; i < 64; i++) begin
            cap[18 * (7 - i / 8) + 2 + 2 * (7 - i % 8)] = d_o[i];
            cap[18 * (7 - i / 8) + 3 + 2 * (7 - i % 8)] = D[i];
        end
        for (int i = 0; i < 8; i++) begin cap[18 * (7 - i)] = dp_o[i]; cap[18 * (7 - i) + 1] = DP[i]; end
        cap[144] = !d_oe;
        cap[145] = STPCLK_n;
        if (K == 1) cap[146] = BF[1];
        cap[146 + K] = FRCMC_n; cap[147 + K] = PEN_n; cap[148 + K] = IGNNE_n; cap[149 + K] = BF[0]; cap[150 + K] = INIT;
        cap[151 + K] = SMI_n; cap[152 + K] = RS_n; cap[153 + K] = NMI; cap[154 + K] = INTR;
        for (int i = 21; i <= 31; i++) begin cap[155 + K + 2 * (i - 21)] = a_o[i]; cap[156 + K + 2 * (i - 21)] = A[i]; end
        for (int i = 3; i <= 20; i++) begin cap[177 + K + 2 * (i - 3)] = a_o[i]; cap[178 + K + 2 * (i - 3)] = A[i]; end
        cap[213 + K] = !a_oe;
        cap[214 + K] = scyc; cap[215 + K] = RESET;
        for (int i = 0; i < 8; i++) cap[223 + K - i] = be_n[i];
        cap[224 + K] = wr; cap[225 + K] = hit_n; cap[226 + K] = CLK; cap[227 + K] = ads_n; cap[228 + K] = ads_n; cap[229 + K] = cache_n;
        cap[230 + K] = BRDYC_n; cap[231 + K] = BRDY_n; cap[232 + K] = EADS_n; cap[233 + K] = pwt; cap[234 + K] = lock_n; cap[235 + K] = pcd;
        cap[236 + K] = WBWT; cap[237 + K] = hitm_n; cap[238 + K] = KEN_n; cap[239 + K] = AHOLD; cap[240 + K] = BOFF_n; cap[241 + K] = hlda;
        cap[242 + K] = HOLD; cap[243 + K] = NA_n; cap[244 + K] = EWBE_n; cap[245 + K] = mio; cap[246 + K] = FLUSH_n; cap[247 + K] = A20M_n;
        cap[248 + K] = BUSCHK_n; cap[249 + K] = ap_o; cap[250 + K] = AP; cap[251 + K] = dc; cap[252 + K] = breq; cap[253 + K] = smiact_n;
        cap[254 + K] = pchk_n; cap[255 + K] = apchk_n; cap[256 + K] = prdy; cap[257 + K] = !c_oe; cap[258 + K] = INV; cap[259 + K] = ferr_n;
        cap[260 + K] = ierr_n;
    end
endmodule
