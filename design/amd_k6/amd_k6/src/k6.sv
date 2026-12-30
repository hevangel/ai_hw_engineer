// AMD-K6 processor (Model 6), 321-pin CPGA (Socket 7). Pin names follow AMD 20695H; `_n`
// marks active-low signals. This level holds the pads and the boundary scan.
//
// The clock multiplier is an analog macro outside of this RTL: `pll_ratio` tells it how many
// processor clocks two clocks of CLK have, `pll_clk` is its output, and `pll_ce` is high in
// each clock of it that ends with a rising edge of CLK.
module k6
#(
    parameter int MODEL = 6,                // 6, or 7: EFER, STAR, SYSCALL, SYSRET and VCC2H/L#
    parameter int GEN = 0,                  // 1 and 2: K6-2, see ../../amd_k6_2/src/k6_2.sv
    parameter logic [3:0] STEP = 4'h0       // stepping of the K6-2
) (
    input  wire         pll_clk, pll_ce,
    output wire  [3:0]  pll_ratio,
    output wire         drv_strong,     // pads of A20-A3, ADS#, HITM# and W/R#
    input  wire         CLK,            // the bus clock; the PLL is outside, only the boundary scan looks here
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
    output wire         VCC2HL_n,       // VCC2H/L#, Model 7 only: low, 2.2 V
    // Test access port
    input  wire         TCK, TMS, TDI, TRST_n,
    output wire         TDO
);
    logic [31:3] a_o;
    logic [7:0]  be_n, dp_o;
    logic [63:0] d_o;
    logic        a_oe, be_oe, c_oe, d_oe, ap_o, ads_n, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc;
    logic        breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, smiact_n, ferr_n, float_all, on, rst_n;

    k6_chip #(.GEN(GEN), .STEP(STEP)) chip (.clk(pll_clk), .ce(pll_ce), .ads_n, .a_o, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc,
        .d_o, .dp_o, .a_oe, .be_oe, .c_oe, .d_oe, .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n,
        .a_i(A_31_5), .ap_i(AP), .d_i(D), .dp_i(DP), .brdy_n(BRDY_n), .brdyc_n(BRDYC_n), .na_n(NA_n), .ken_n(KEN_n), .wbwt(WBWT),
        .ewbe_n(EWBE_n), .boff_n(BOFF_n), .ahold(AHOLD), .hold(HOLD), .eads_n(EADS_n), .inv(INV),
        .reset(RESET), .bf(BF), .flush_n(FLUSH_n), .smi_n(SMI_n), .nmi(NMI), .init(INIT), .intr(INTR), .stpclk_n(STPCLK_n),
        .ignne_n(IGNNE_n), .a20m_n(A20M_n), .smiact_n, .ferr_n, .ratio(pll_ratio), .drive_hi(drv_strong), .float_all,
        .model7(MODEL == 7), .bist_off(1'b0), .core_stopped(),
        .single(1'b0), .stop(1'b0), .start(1'b0), .start_pc(32'd0), .taken(1'b0),
        .rst_n, .empty(), .commit(), .exc_v(), .restart(), .kill(), .commit_n(), .commit_ipc(), .exc_pc(), .exc_info(),
        .exc_code(), .ipc(), .flags(), .idle());

    // ---- Boundary scan (DS 11.3) ----
    logic [280:0] capture, update;
    logic [127:0] level, enable, value, drive, o, oe, x_v, x_oe;
    logic         extest, highz, tdo, tdo_oe;
    logic [23:0]  in;
    assign in = {INV, EWBE_n, WBWT, NA_n, KEN_n, A20M_n, BRDYC_n, BRDY_n, CLK, EADS_n, SMI_n, NMI, INTR, FLUSH_n, BF[0], RESET,
             BF[2], BF[1], IGNNE_n, INIT, STPCLK_n, AHOLD, BOFF_n, HOLD};
    // DS2 table 48: the order of Model 8/[F:8] is another one
    if (GEN == 2) begin : order
        k6_2_bsr bsr (.level, .enable, .capture, .update, .value, .drive, .in);
    end else begin : order
        k6_bsr bsr (.level, .enable, .capture, .update, .value, .drive, .in);
    end
    // DS table 39. ASSUMPTION A116: the version is the stepping
    k6_tap #(.IDCODE(GEN != 0 ? {STEP, 28'h0580003} : MODEL == 7 ? 32'h0057_0003 : 32'h2056_0003)) tap (.tck(TCK), .tms(TMS), .tdi(TDI),
        .arst_n(TRST_n && rst_n), .tdo, .tdo_oe, .capture, .update, .extest, .highz);
    // ASSUMPTION A117
    assign TDO = tdo_oe ? tdo : 1'bz;

    // ---- Pads ----
    assign on = !float_all;                     // DS 11.2: all outputs but VCC2DET, VCC2H/L# and TDO
    assign o  = {ferr_n, smiact_n, hitm_n, hit_n, hlda, breq, apchk_n, pchk_n, pwt, pcd, scyc, lock_n, wr, mio, dc, cache_n,
                 ads_n, ads_n, be_n, ap_o, a_o, dp_o, d_o};
    assign oe = {{8{on}}, {10{c_oe && on}}, {8{be_oe && on}}, a_oe && on, {27{a_oe && on}}, {2{a_oe && on}},
                 {72{d_oe && on}}};
    assign x_v    = extest ? value : o;
    assign x_oe   = highz ? '0 : extest ? drive : oe;
    assign enable = x_oe;
    assign level  = {FERR_n, SMIACT_n, HITM_n, HIT_n, HLDA, BREQ, APCHK_n, PCHK_n, PWT, PCD, SCYC, LOCK_n, WR, MIO, DC,
                     CACHE_n, ADSC_n, ADS_n, BE_n, AP, A_31_5, A_4_3, DP, D};

    for (genvar i = 0; i < 64; i++) begin : p_d
        assign D[i] = x_oe[i] ? x_v[i] : 1'bz;
    end
    for (genvar i = 0; i < 8; i++) begin : p_byte
        assign DP[i]   = x_oe[64 + i] ? x_v[64 + i] : 1'bz;
        assign BE_n[i] = x_oe[102 + i] ? x_v[102 + i] : 1'bz;
    end
    for (genvar i = 3; i < 5; i++) begin : p_a_low
        assign A_4_3[i] = x_oe[69 + i] ? x_v[69 + i] : 1'bz;
    end
    for (genvar i = 5; i < 32; i++) begin : p_a
        assign A_31_5[i] = x_oe[69 + i] ? x_v[69 + i] : 1'bz;
    end
    assign AP       = x_oe[101] ? x_v[101] : 1'bz;
    assign ADS_n    = x_oe[110] ? x_v[110] : 1'bz;
    assign ADSC_n   = x_oe[111] ? x_v[111] : 1'bz;
    assign CACHE_n  = x_oe[112] ? x_v[112] : 1'bz;
    assign DC       = x_oe[113] ? x_v[113] : 1'bz;
    assign MIO      = x_oe[114] ? x_v[114] : 1'bz;
    assign WR       = x_oe[115] ? x_v[115] : 1'bz;
    assign LOCK_n   = x_oe[116] ? x_v[116] : 1'bz;
    assign SCYC     = x_oe[117] ? x_v[117] : 1'bz;
    assign PCD      = x_oe[118] ? x_v[118] : 1'bz;
    assign PWT      = x_oe[119] ? x_v[119] : 1'bz;
    assign PCHK_n   = x_oe[120] ? x_v[120] : 1'bz;
    assign APCHK_n  = x_oe[121] ? x_v[121] : 1'bz;
    assign BREQ     = x_oe[122] ? x_v[122] : 1'bz;
    assign HLDA     = x_oe[123] ? x_v[123] : 1'bz;
    assign HIT_n    = x_oe[124] ? x_v[124] : 1'bz;
    assign HITM_n   = x_oe[125] ? x_v[125] : 1'bz;
    assign SMIACT_n = x_oe[126] ? x_v[126] : 1'bz;
    assign FERR_n   = x_oe[127] ? x_v[127] : 1'bz;
    assign VCC2DET  = 1'b0;
    assign VCC2HL_n = MODEL == 7 || GEN != 0 ? 1'b0 : 1'bz;
endmodule
