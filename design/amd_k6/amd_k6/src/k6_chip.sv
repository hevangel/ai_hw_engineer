// The K6 without its pads: core, bus unit and other pins. The ports at the end are
// for tests of the core; k6.sv ties them off.
module k6_chip
    import k6_pkg::*;
(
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
    // For tests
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
    logic    p_v, p_ready, ordered, a20m, smm;
    logic    nmi_q, init_q, flush_q, smi_q, intr_q, stpclk_q, nmi_ack, init_ack, flush_ack, smi_ack;

    k6_core core (.bus_empty(empty), .*);
    k6_biu biu (.p(preq), .r(prsp), .cd(core.cd), .*);
    k6_pins pins (.ignne_q(), .a20m_q(a20m), .*);
    // Everything has ended before `smm` changes, and nothing starts before it has
    always_ff @(posedge clk)
        if (!rst_n) smiact_n <= 1'b1;
        else if (ce) smiact_n <= !smm;
    assign ferr_n = 1'b1;                       // there is no x87 unit yet
endmodule
