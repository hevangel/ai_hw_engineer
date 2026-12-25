// AMD-K6 processor (Model 6), 321-pin CPGA (Socket 7). Pin names follow AMD 20695H; `_n`
// marks active-low signals. This level holds the pads.
//
// The clock multiplier is an analog macro outside of this RTL: `pll_ratio` tells it how many
// processor clocks two clocks of CLK have, `pll_clk` is its output, and `pll_ce` is high in
// each clock of it that ends with a rising edge of CLK.
module k6 (
    input  wire         pll_clk, pll_ce,
    output wire  [3:0]  pll_ratio,
    output wire         drv_strong,     // pads of A20-A3, ADS#, HITM# and W/R#
    input  wire [2:0]   BF,
    // Address and bus cycle definition
    inout  wire [31:5]  A_31_5,
    output wire [4:3]   A_4_3,
    inout  wire         AP,
    output wire         ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT,
    output wire [7:0]   BE_n,
    inout  wire [63:0]  D,
    inout  wire [7:0]   DP,
    input  wire         BRDY_n, BRDYC_n, NA_n, KEN_n, WBWT, EWBE_n, A20M_n,
    output wire         PCHK_n, APCHK_n,
    // Arbitration and inquiries
    input  wire         AHOLD, BOFF_n, HOLD, EADS_n, INV,
    output wire         BREQ, HLDA, HIT_n, HITM_n,
    // Interrupts and control
    input  wire         RESET, INIT, INTR, NMI, SMI_n, STPCLK_n, FLUSH_n, IGNNE_n,
    output wire         SMIACT_n, FERR_n,
    output wire         VCC2DET,        // low: two supply voltages
    // Test access port: comes with milestone 9
    input  wire         TCK, TMS, TDI, TRST_n,
    output wire         TDO
);
    logic [31:3] a_o;
    logic [7:0]  be_n, dp_o;
    logic [63:0] d_o;
    logic        a_oe, be_oe, c_oe, d_oe, ap_o, ads_n, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc;
    logic        breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, smiact_n, ferr_n, float_all, on;

    k6_chip chip (.clk(pll_clk), .ce(pll_ce), .ads_n, .a_o, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc,
        .d_o, .dp_o, .a_oe, .be_oe, .c_oe, .d_oe, .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n,
        .a_i(A_31_5), .ap_i(AP), .d_i(D), .dp_i(DP), .brdy_n(BRDY_n), .brdyc_n(BRDYC_n), .na_n(NA_n), .ken_n(KEN_n), .wbwt(WBWT),
        .ewbe_n(EWBE_n), .boff_n(BOFF_n), .ahold(AHOLD), .hold(HOLD), .eads_n(EADS_n), .inv(INV),
        .reset(RESET), .bf(BF), .flush_n(FLUSH_n), .smi_n(SMI_n), .nmi(NMI), .init(INIT), .intr(INTR), .stpclk_n(STPCLK_n),
        .ignne_n(IGNNE_n), .a20m_n(A20M_n), .smiact_n, .ferr_n, .ratio(pll_ratio), .drive_hi(drv_strong), .float_all,
        .single(1'b0), .stop(1'b0), .start(1'b0), .start_pc(32'd0), .taken(1'b0),
        .rst_n(), .empty(), .commit(), .exc_v(), .restart(), .kill(), .commit_n(), .commit_ipc(), .exc_pc(), .exc_info(),
        .exc_code(), .ipc(), .flags(), .idle());

    assign on = !float_all;                     // DS 11.2: all outputs but VCC2DET and TDO
    assign {A_31_5, A_4_3, AP} = a_oe && on ? {a_o, ap_o} : 'z;
    assign {D, DP} = d_oe && on ? {d_o, dp_o} : 'z;
    assign BE_n = be_oe && on ? be_n : 'z;
    assign {ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT} = c_oe && on ?
        {ads_n, ads_n, cache_n, dc, mio, wr, lock_n, scyc, pcd, pwt} : 'z;
    assign {PCHK_n, APCHK_n, BREQ, HLDA, HIT_n, HITM_n, SMIACT_n, FERR_n} = on ?
        {pchk_n, apchk_n, breq, hlda, hit_n, hitm_n, smiact_n, ferr_n} : 'z;
    assign VCC2DET = 1'b0;
    assign TDO     = 1'bz;
endmodule
