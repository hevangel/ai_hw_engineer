// The bus unit and the other pins alone. The C++ side is the core with its caches,
// and the board.
module tb_biu
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 1 and 2: K6-2, Model 8/[7:0] and 8/[F:8]
) (
    input  logic          clk, ce,
    // Pins
    input  logic          reset,
    input  logic [2:0]    bf,
    input  logic          flush_n, smi_n, nmi, init, intr, stpclk_n, ignne_n, a20m_n,
    output logic          ads_n,
    output logic [28:0]   a_o,
    output logic          ap_o,
    output logic [7:0]    be_n,
    output logic          cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0]   d_o,
    output logic [7:0]    dp_o,
    output logic          a_oe, be_oe, c_oe, d_oe,
    output logic          breq, hlda, hit_n, hitm_n, apchk_n, pchk_n,
    input  logic [26:0]   a_i,
    input  logic          ap_i,
    input  logic [63:0]   d_i,
    input  logic [7:0]    dp_i,
    input  logic          brdy_n, brdyc_n, na_n, ken_n, wbwt, ewbe_n,
    input  logic          boff_n, ahold, hold, eads_n, inv,
    // Core
    input  logic          p_v, p_wr, p_mio, p_dc, p_burst, p_lock, p_more, p_scyc, p_ack, p_pcd, p_pwt, p_loose,
    input  logic [28:0]   p_addr,
    input  logic [7:0]    p_be,
    input  logic [255:0]  p_data,
    output logic          p_ready,
    output logic          r_v, r_last, r_ken, r_wb, r_early,
    output logic [1:0]    r_qw,
    output logic [63:0]   r_data,
    output logic          sn_v, sn_inv,
    output logic [26:0]   sn_a,
    input  logic          sr_hit, sr_hitm,
    input  logic [255:0]  sr_line,
    input  logic          cd,
    input  logic          ew_off,
    output logic          ordered, ordered_s, empty,
    // Other pins, as the core sees them
    output logic          rst_n,
    output logic [3:0]    ratio,
    output logic [2:0]    bf_q,
    output logic          drive_hi, float_all,
    output logic          nmi_q, init_q, flush_q, smi_q, intr_q, stpclk_q, ignne_q, a20m_q,
    input  logic          nmi_ack, init_ack, flush_ack, smi_ack,
    output logic [2:0]    st                     // for coverage
);
    preq_t   p;
    prsp_t   r;
    snoop_t  sn;
    sreply_t sr;
    assign p = '{wr: p_wr, mio: p_mio, dc: p_dc, burst: p_burst, lock: p_lock, more: p_more, scyc: p_scyc, ack: p_ack, loose: p_loose,
                 pcd: p_pcd, pwt: p_pwt, addr: p_addr, be: p_be, data: p_data};
    assign {r_v, r_last, r_ken, r_wb, r_early, r_qw, r_data} = {r.v, r.last, r.ken, r.wb, r.early, r.qw, r.data};
    assign {sn_v, sn_inv, sn_a} = {sn.v, sn.inv, sn.a};
    assign sr = '{sr_hit, sr_hitm, sr_line};
    assign st = dut.st;
    k6_biu dut (.*);
    k6_pins #(.SIX(GEN == 2)) pins (.*);
endmodule
