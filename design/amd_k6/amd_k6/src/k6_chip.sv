// The K6 without its pads: core, bus unit and other pins. The ports at the end are
// for tests of the core; k6.sv ties them off.
module k6_chip
    import k6_pkg::*;
#(
    parameter int GEN = 0,          // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
    parameter logic [3:0] STEP = GEN == 2 ? 4'hc : 4'h0         // stepping of the K6-2
) (
    input  logic          clk, ce,               // as in k6_biu
    // Bus
    output logic          ads_n,
    output logic [31:3]   a_o,
    output logic          ap_o,
    output logic [7:0]    be_n,
    output logic          cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0]   d_o,
    output logic [7:0]    dp_o,
    output logic          a_oe, be_oe, c_oe, d_oe,
    output logic          breq, hlda, hit_n, hitm_n, apchk_n, pchk_n,
    input  logic [31:5]   a_i,
    input  logic          ap_i,
    input  logic [63:0]   d_i,
    input  logic [7:0]    dp_i,
    input  logic          brdy_n, brdyc_n, na_n, ken_n, wbwt, ewbe_n,
    input  logic          boff_n, ahold, hold, eads_n, inv,
    // Other pins
    input  logic          reset,
    input  logic [2:0]    bf,
    input  logic          flush_n, smi_n, nmi, init, intr, stpclk_n, ignne_n, a20m_n,
    output logic          smiact_n, ferr_n,
    output logic [3:0]    ratio,
    output logic          drive_hi, float_all,
    input  logic          model7,
    // For tests
    input  logic          bist_off,
    output logic          core_stopped,          // the clock of the core does not run
    input  logic          single, stop,
    input  logic          start,
    input  logic [31:0]   start_pc,
    input  logic          taken,
    output logic          rst_n, empty,
    output logic          commit, exc_v, restart, kill,
    output logic [1:0]    commit_n,
    output logic [31:0]   commit_ipc, exc_pc, exc_info,
    output logic [5:0]    exc_code,
    output logic [31:0]   ipc,
    output stat_t         flags,
    output logic          idle
);
    preq_t   preq;
    prsp_t   prsp;
    snoop_t  sn;
    sreply_t sr;
    logic    p_v, p_ready, ordered, ordered_s, ew_off, a20m, ignne, ferr, smm;
    logic    nmi_q, init_q, flush_q, smi_q, intr_q, stpclk_q, nmi_ack, init_ack, flush_ack, smi_ack;

    // ---- Self-test (DS 11.1): the core starts when it has ended ----
    bist_t      bist;
    logic [6:0] bist_bad, bist_result;
    logic       bist_done, core_rst_n;
    k6_bist selftest (.clk, .rst_n, .off(bist_off), .t(bist), .bad(bist_bad), .done(bist_done), .result(bist_result));
    assign core_rst_n = rst_n && bist_done;

    // ---- Clock control (DS ch. 12) ----
    // ASSUMPTION A118: the clock of the core stops when its microcode has only polled for 16 clocks
    // with nothing under way. An inquiry, RESET or what it waits for starts it in the same clock
    logic       resting, wake, gclk;
    logic [4:0] still_n;
    always_ff @(posedge clk)
        if (!resting || wake || sn.v || !rst_n) still_n <= '0;
        else if (!still_n[4]) still_n <= still_n + 5'd1;
    assign core_stopped = still_n[4] && resting && !wake && !sn.v && rst_n;
    k6_clkgate gate (.clk, .en(!core_stopped), .gclk);

    logic [2:0] bf_q;
    k6_core #(.GEN(GEN), .STEP(STEP)) core (.bf(bf_q), .clk(gclk), .rst_n(core_rst_n), .tsc_clk(clk), .tsc_rst_n(rst_n), .bus_empty(empty), .*);
    k6_biu biu (.p(preq), .r(prsp), .cd(core.cd), .*);
    k6_pins #(.SIX(GEN == 2)) pins (.bf, .bf_q, .ignne_q(ignne), .a20m_q(a20m), .*);
    // Everything has ended before `smm` changes, and nothing starts before it has
    always_ff @(posedge clk)
        if (!rst_n) {smiact_n, ferr_n} <= 2'b11;
        else if (ce) {smiact_n, ferr_n} <= {!smm, !ferr};
endmodule
