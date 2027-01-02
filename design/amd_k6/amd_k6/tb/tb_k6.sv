// The K6 with its pads, twice with the same inputs: the pins of `up` have pull-ups and those of
// `down` pull-downs, so a pin that floats differs between the two.
// K6_2 is defined for the K6-2, with GEN 1 or 2
`ifdef K6_2
`define CHIP k6_2 #(.GEN(GEN))
`define PADS chip.chip
`else
`define CHIP k6 #(.MODEL(MODEL))
`define PADS chip
`endif
module tb_k6
#(
    parameter int MODEL = 6,
    parameter int GEN = 0
) (
    input  logic        clk, ce,
    input  logic        tck, tms, tdi, trst_n, bus_clk,
    output logic        tdo, tdo_driven, vcc2hl_low, vcc2hl_float,
    output logic [3:0]  ratio,
    output logic        drv_strong,
    input  logic [2:0]  bf,
    input  logic        reset, flush_n, smi_n, nmi, init, intr, stpclk_n, ignne_n, a20m_n,
    input  logic [26:0] a_i,
    input  logic        ap_i,
    input  logic [63:0] d_i,
    input  logic [7:0]  dp_i,
    input  logic        board,                  // the board drives the data bus, when the K6 does not
    input  logic        brdy_n, brdyc_n, na_n, ken_n, wbwt, ewbe_n, boff_n, ahold, hold, eads_n, inv,
    output logic        ads_n, ap_o, cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [28:0] a_o,
    output logic [7:0]  be_n, dp_o,
    output logic [63:0] d_o,
    output logic        a_oe, be_oe, c_oe, d_oe, breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, smiact_n, adsc_n, ferr_n, vcc2det,
    // All pins of the two
    output logic [19:0] same,                   // outputs with one value: the order is that of `one`
    output logic [19:0] value,
    output logic        a_float, d_float, tdo_float, // a_float: with BE#
    output logic [28:0] a_f,                    // the two chips differ in this bit
    output logic [63:0] d_f,
    output logic [7:0]  dp_f, be_f,
    output logic        ap_f
);
    logic [1:0][19:0] one;
    logic [1:0][31:3] a;
    logic [1:0][63:0] d;
    logic [1:0][7:0]  dp, be;
    logic [1:0]       ap, t, hl;
    for (genvar i = 0; i < 2; i++) begin : k
        wire [31:5] A_31_5;
        wire [4:3]  A_4_3;
        wire        AP, ADS_n, ADSC_n, CACHE_n, DC, MIO, WR, LOCK_n, SCYC, PCD, PWT, PCHK_n, APCHK_n, BREQ, HLDA, HIT_n, HITM_n, SMIACT_n, FERR_n,
            VCC2DET, VCC2HL_n, TDO;
        wire [7:0]  BE_n, DP;
        wire [63:0] D;
        wire [3:0]  pll_ratio;
        wire        stronger;
        if (i == 0) begin : g
            pulldown (ADS_n); pulldown (ADSC_n); pulldown (CACHE_n); pulldown (DC); pulldown (MIO); pulldown (WR); pulldown (LOCK_n); pulldown (SCYC);
            pulldown (PCD); pulldown (PWT); pulldown (PCHK_n); pulldown (APCHK_n); pulldown (BREQ); pulldown (HLDA); pulldown (HIT_n); pulldown (HITM_n);
            pulldown (SMIACT_n); pulldown (FERR_n); pulldown (VCC2DET); pulldown (VCC2HL_n); pulldown (TDO); pulldown (A_4_3[3]); pulldown (A_4_3[4]);
            for (genvar b = 0; b < 8; b++) pulldown (BE_n[b]);
        end else begin : g
            pullup (ADS_n); pullup (ADSC_n); pullup (CACHE_n); pullup (DC); pullup (MIO); pullup (WR); pullup (LOCK_n); pullup (SCYC);
            pullup (PCD); pullup (PWT); pullup (PCHK_n); pullup (APCHK_n); pullup (BREQ); pullup (HLDA); pullup (HIT_n); pullup (HITM_n);
            pullup (SMIACT_n); pullup (FERR_n); pullup (VCC2DET); pullup (VCC2HL_n); pullup (TDO); pullup (A_4_3[3]); pullup (A_4_3[4]);
            for (genvar b = 0; b < 8; b++) pullup (BE_n[b]);
        end
        // The buses have a driver on both sides; without the board, 0 or 1 comes from here
        for (genvar b = 0; b < 64; b++) begin : side_d
            assign D[b] = !`PADS.x_oe[b] ? board ? d_i[b] : 1'(i) : 1'bz;
        end
        for (genvar b = 0; b < 8; b++) begin : side_dp
            assign DP[b] = !`PADS.x_oe[64 + b] ? board ? dp_i[b] : 1'(i) : 1'bz;
        end
        for (genvar b = 5; b < 32; b++) begin : side_a
            assign A_31_5[b] = !`PADS.x_oe[69 + b] ? board ? a_i[b - 5] : 1'(i) : 1'bz;
        end
        assign AP = !`PADS.x_oe[101] ? board ? ap_i : 1'(i) : 1'bz;
        `CHIP chip (.CLK(bus_clk), .VCC2HL_n,.pll_clk(clk), .pll_ce(ce), .pll_ratio, .drv_strong(stronger), .BF(bf), .BRDY_n(brdy_n), .BRDYC_n(brdyc_n), .NA_n(na_n), .KEN_n(ken_n),
            .WBWT(wbwt), .EWBE_n(ewbe_n), .A20M_n(a20m_n), .AHOLD(ahold), .BOFF_n(boff_n), .HOLD(hold), .EADS_n(eads_n), .INV(inv), .RESET(reset),
            .INIT(init), .INTR(intr), .NMI(nmi), .SMI_n(smi_n), .STPCLK_n(stpclk_n), .FLUSH_n(flush_n), .IGNNE_n(ignne_n),
            .TCK(tck), .TMS(tms), .TDI(tdi), .TRST_n(trst_n), .*);
        assign one[i] = {ADS_n, ADSC_n, APCHK_n, CACHE_n, FERR_n, HIT_n, HITM_n, LOCK_n, PCHK_n, SMIACT_n,
                         BREQ, DC, HLDA, MIO, PCD, PWT, SCYC, VCC2DET, WR, 1'b0};
        assign a[i]   = {A_31_5, A_4_3};
        assign d[i]   = D;
        assign dp[i]  = DP;
        assign be[i]  = BE_n;
        assign ap[i]  = AP;
        assign t[i]   = TDO;
        assign hl[i]  = VCC2HL_n;
    end
    assign ratio = k[0].pll_ratio;
    assign drv_strong = k[0].stronger;
    assign same  = ~(one[0] ^ one[1]);
    assign value = one[0];
    assign {ads_n, adsc_n, apchk_n, cache_n, ferr_n, hit_n, hitm_n, lock_n, pchk_n, smiact_n, breq, dc, hlda, mio, pcd, pwt, scyc, vcc2det, wr} = one[1][19:1];
    assign {a_o, d_o, dp_o, be_n, ap_o} = {a[1], d[1], dp[1], be[1], ap[1]};
    // Before the first cycle the two may differ in what they drive, so these come from inside; the *_float are seen on the pins alone
    assign a_oe    = k[0].`PADS.a_oe && k[0].`PADS.on;
    assign be_oe   = k[0].`PADS.be_oe && k[0].`PADS.on;
    assign c_oe    = k[0].`PADS.c_oe && k[0].`PADS.on;
    assign d_oe    = k[0].`PADS.d_oe && k[0].`PADS.on;
    assign a_float = a[0] == '0 && a[1] == '1 && ap == 2'b10 && be[0] == '0 && be[1] == '1;
    assign d_float = d[0] == '0 && d[1] == '1 && dp[0] == '0 && dp[1] == '1;
    assign tdo_float = t == 2'b10;
    assign tdo          = t[0];
    assign a_f          = a[0] ^ a[1];
    assign d_f          = d[0] ^ d[1];
    assign dp_f         = dp[0] ^ dp[1];
    assign be_f         = be[0] ^ be[1];
    assign ap_f         = ap[0] ^ ap[1];
    assign tdo_driven   = k[0].`PADS.tdo_oe;       // the two may shift out different bits of floating pins
    assign vcc2hl_low   = hl == 2'b00;
    assign vcc2hl_float = hl == 2'b10;
endmodule
