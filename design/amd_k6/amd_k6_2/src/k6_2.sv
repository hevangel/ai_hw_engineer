// AMD-K6-2 processor (Model 8), 321-pin CPGA (Super7). Pin names follow AMD 21850J.
//
// The K6-2 is the core of the K6 with `GEN` other than 0: two multimedia pipelines, 3DNow!, and what the register
// descriptions of 21850J add. The files of ../../amd_k6/src hold what both processors share.
module k6_2
#(
    parameter int GEN = 2,                              // 1: Model 8/[7:0], 2: Model 8/[F:8]
    parameter logic [3:0] STEP = GEN == 2 ? 4'hc : 4'h0 // stepping: 0 to 7, or 8 to F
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
    k6 #(.GEN(GEN), .STEP(STEP)) chip (.*);
endmodule
