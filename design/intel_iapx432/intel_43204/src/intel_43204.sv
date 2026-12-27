// iAPX 43204 Bus Interface Unit with the documented pads.
// Sources: 210963-001 Table 1, Figures 9 and 11, and the waveforms on pp.23 and 24;
// 172487-001 pp.5-5 to 5-9, D-2. J numbers refer to the ledger in ../spec/spec.md.
//
// Each pin uses its documented clock edge. The core runs on the rising edge of CLKA.
//   Sampled at CLKA rise: MACD, CTL, CHK, MBOUT, BCHK, BERL, MERL, MMAL, MMAH, INIT
//   Sampled at CLKA fall: RQ, CONT, NREQ, and for the comparison NREQOUT, RQOUT
//   Sampled at CLKB rise: ACD, PRQ, ICS
//   Change after CLKA rise: BERLOUT, MERLOUT, MMAL, MMAH, MBOUT
//   Change after CLKA fall: NREQOUT, RQOUT
//   Change after CLKB rise: MACD, CTL, CHK, BCHK
//   Change after CLKB fall: ACD, ICSOUT, CLRPUOUT
//
// The VCC, VSS and NC pads have no port. CLKB must lag CLKA by a quarter period.
module intel_43204 (
    input  logic        clka,
    input  logic        clkb,
    input  logic        init_n,

    // Processor bus
    inout  wire  [15:0] acd,
    input  logic        prq,
    input  logic        ics,
    output logic        icsout_n,
    output logic        clrpuout,

    // The other BIUs of the module
    inout  wire         mmal_n,
    inout  wire         mmah_n,
    input  logic        merl_n,
    output logic        merlout_n,

    // Memory bus
    inout  wire  [15:0] macd,
    inout  wire  [2:0]  ctl,
    inout  wire  [1:0]  chk,
    inout  wire         mbout,
    input  logic        berl1_n,
    input  logic        berl2_n,
    output logic        berlout_n,
    inout  wire         bchk,

    // Arbitration
    input  logic        rq_n,
    input  logic        cont_n,
    input  logic        nreq_n,
    inout  wire         nreqout,
    inout  wire         rqout
);

    logic        init, master;
    assign init = !init_n;

    // -------------------------------------------------------- processor bus
    // The processor changes these lines after CLKA and the BIU takes them at CLKB. The
    // answer leaves half a clock later, for the CLKA rise that ends the next clock.
    logic [15:0] acd_in, acd_core, acd_out;
    logic        prq_in, ics_in, ics_low_core, clr_core;
    logic [1:0]  acd_oe_core, acd_oe;
    always_ff @(posedge clkb) begin
        acd_in <= acd;
        prq_in <= prq;
        ics_in <= ics;
    end
    always_ff @(negedge clkb) begin
        acd_out  <= acd_core;
        acd_oe   <= acd_oe_core & {2{master}};
        icsout_n <= !(ics_low_core && master);
        clrpuout <= clr_core && master;
    end
    assign acd[7:0]  = acd_oe[0] ? acd_out[7:0] : 8'hzz;
    assign acd[15:8] = acd_oe[1] ? acd_out[15:8] : 8'hzz;

    // --------------------------------------------------- lines of the module
    // Several BIUs pull these low together, so they are never driven high.
    logic        mmal_core, mmah_core, merlout_core, berlout_core;
    assign mmal_n    = mmal_core && master ? 1'b0 : 1'bz;
    assign mmah_n    = mmah_core && master ? 1'b0 : 1'bz;
    assign merlout_n = !merlout_core;
    assign berlout_n = !berlout_core;

    // ----------------------------------------------------------- memory bus
    logic [15:0] macd_core, macd_out;
    logic [2:0]  ctl_core, ctl_out;
    logic [1:0]  chk_core, chk_out;
    logic        mbout_core, bus_oe, bchk_core, bchk_out;
    always_ff @(posedge clkb) begin
        macd_out <= macd_core;
        ctl_out  <= ctl_core;
        chk_out  <= chk_core;
        bus_oe   <= mbout_core && master;
        bchk_out <= bchk_core;
    end
    assign macd  = bus_oe ? macd_out : 16'hzzzz;
    assign ctl   = bus_oe ? ctl_out : 3'bzzz;
    assign chk   = bus_oe ? chk_out : 2'bzz;
    assign mbout = master ? mbout_core : 1'bz;
    assign bchk  = master ? bchk_out : 1'bz;

    // ---------------------------------------------------------- arbitration
    logic        nreqout_core, rqout_core;
    assign nreqout = master ? nreqout_core : 1'bz;
    assign rqout   = master ? rqout_core : 1'bz;

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43204_core u_core (
        .clk(clka), .init_i(init), .acd_i(acd_in), .prq_i(prq_in), .ics_i(ics_in),
        .ics_low_next_o(ics_low_core), .acd_next_o(acd_core), .acd_oe_next_o(acd_oe_core),
        .clr_next_o(clr_core), .mmal_i(!mmal_n), .mmah_i(!mmah_n), .mmal_o(mmal_core),
        .mmah_o(mmah_core), .merl_i(!merl_n), .merlout_o(merlout_core), .macd_i(macd),
        .ctl_i(ctl), .chk_i(chk), .macd_o(macd_core), .ctl_o(ctl_core), .chk_o(chk_core),
        .mbout_o(mbout_core), .mbout_i(mbout), .berl_i({!berl2_n, !berl1_n}),
        .berlout_o(berlout_core), .bchk_o(bchk_core), .bchk_i(bchk), .nreq_i(!nreq_n),
        .rq_i(!rq_n), .cont_i(!cont_n), .nreqout_o(nreqout_core), .rqout_o(rqout_core),
        .nreqout_i(nreqout), .rqout_i(rqout), .master_o(master), .init_o());
    /* verilator lint_on PINCONNECTEMPTY */

endmodule
