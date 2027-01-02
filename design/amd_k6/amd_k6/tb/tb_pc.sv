// The K6 without its pads, with what tb/pc_board.cpp wants to see of it. The pads of k6.sv are
// three-state drivers and the boundary scan, which tb/tb_k6.sv tests.
module tb_pc
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 1 and 2: K6-2, Model 8/[7:0] and 8/[F:8]
) (
    input  logic          clk, ce,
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
    input  logic          reset,
    input  logic [2:0]    bf,
    input  logic          flush_n, smi_n, nmi, init, intr, stpclk_n, ignne_n, a20m_n,
    output logic          smiact_n, ferr_n,
    output logic [3:0]    ratio,
    // What the run reports
    output logic [1:0]    retired,           // x86 instructions completed in this processor clock
    output logic          exc_v,
    output logic [31:0]   ipc, cr0, cr3, efl
);
    logic       commit;
    logic [1:0] commit_n;
    k6_chip #(.GEN(GEN)) chip (.clk, .ce, .ads_n, .a_o, .ap_o, .be_n, .cache_n, .dc, .mio, .wr, .lock_n, .pcd, .pwt, .scyc, .d_o, .dp_o,
        .a_oe, .be_oe, .c_oe, .d_oe, .breq, .hlda, .hit_n, .hitm_n, .apchk_n, .pchk_n, .a_i, .ap_i, .d_i, .dp_i,
        .brdy_n, .brdyc_n, .na_n, .ken_n, .wbwt, .ewbe_n, .boff_n, .ahold, .hold, .eads_n, .inv, .reset, .bf, .flush_n,
        .smi_n, .nmi, .init, .intr, .stpclk_n, .ignne_n, .a20m_n, .smiact_n, .ferr_n, .ratio, .drive_hi(), .float_all(),
        .model7(1'b0), .bist_off(1'b0), .core_stopped(), .single(1'b0), .stop(1'b0), .start(1'b0), .start_pc(32'd0),
        .taken(1'b0), .rst_n(), .empty(), .commit, .exc_v, .restart(), .kill(), .commit_n, .commit_ipc(), .exc_pc(),
        .exc_info(), .exc_code(), .ipc, .flags(), .idle());
    assign retired = commit ? commit_n : 2'd0;
    assign cr0     = chip.core.sys.cr0;
    assign cr3     = chip.core.sys.cr3;
    assign efl     = chip.core.sys.efl;
endmodule
