// Trace-bench system: an 80386 model with an 80387. The model is the
// execution core (default), the 386 DX chip top (+define+BUS_DX) or the
// 386 SX chip top (+define+BUS_SX). The 80387 (design/intel_80387,
// intel_80387_cpi around the shared x87 controller) answers the 386's
// coprocessor I/O cycles, which the bench forwards as npx_wr_i/npx_rd_i
// strobes (it acts as the board's READY# logic), and drives PEREQ, BUSY#
// and ERROR#. cp_present_i = 0 leaves the socket empty (ESC is a no-op).
// cp_errpin_i selects the ERROR# wiring: 1 connects the 387's ERROR# to the
// 386 (WAIT/ESC then raise #MF, exception 16); 0 is the PC/AT wiring, where
// ERROR# drives IRQ 13 (ferr_o) and the 386's ERROR# input is inactive.
// With the 386 SX (BUS_SX), the coprocessor is the 80387SX profile
// (design/intel_80387/intel_80387sx) on the 16-bit bus itself: it decodes
// the SX's cycles, drives D15-D0 for its reads and READYO#, which is ANDed
// into READY# here as on a board; npx_* strobes are unused.
module i386_sys (
    input  logic        clk,
    input  logic        rst_n,
`ifdef BUS_DX
    output logic        ads_n,
    output logic [31:2] a_o,
    output logic [3:0]  be_n,
    output logic        mio_o, dc_o, wr_o, lock_n,
    output logic [31:0] d_o,
    output logic        d_oe,
    input  logic [31:0] d_i,
    input  logic        ready_n, na_n, bs16_n, hold,
    output logic        hlda,
`elsif BUS_SX
    output logic        ads_n,
    output logic [23:1] a_o,
    output logic        bhe_n, ble_n,
    output logic        mio_o, dc_o, wr_o, lock_n,
    output logic [15:0] d_o,
    output logic        d_oe,
    input  logic [15:0] d_i,
    input  logic        ready_n, na_n, hold,
    output logic        hlda,
    output logic        npx_readyo_n,
`else
    output logic        req_o, we_o, io_o, fetch_o, inta_o, special_o,
    output logic [31:0] addr_o,
    output logic [2:0]  size_o,
    output logic [31:0] wdata_o,
    input  logic        ack_i,
    input  logic [31:0] rdata_i,
`endif
    input  logic        cp_present_i,
    input  logic        cp_errpin_i,
    input  logic        npx_wr_i, npx_rd_i, npx_cmd_i,
    input  logic [31:0] npx_wdata_i,
    output logic [31:0] npx_rdata_o,
    output logic [15:0] npx_stat_o,
    output logic        fpu_busy_o,
    input  logic        pf_flush_i,
    output logic        ferr_o,
    input  logic        intr_i,
    input  logic        nmi_i,
    input  logic        rep_stop_i,
    input  logic        dbg_load_i,
    input  logic [5:0]  dbg_idx_i,
    input  logic [31:0] dbg_data_i,
    output logic [1791:0] dbg_state_o,
    output logic        boundary_o,
    output logic        halted_o,
    output logic        shutdown_o,
    // 80387 state for the bench
    output logic [15:0] fpu_cw_o, fpu_sw_o, fpu_tw_o,
    output logic [639:0] fpu_regs_o
);
  logic pereq, busy_n, npx_error_n, error_n;
  assign error_n = cp_errpin_i ? npx_error_n : 1'b1;
  assign ferr_o = !npx_error_n;
  assign fpu_busy_o = !busy_n;

`define CP_PORTS \
      .cp_present_i(cp_present_i), .pereq_i(pereq), .busy_n(busy_n), .error_n(error_n)
`define DBG_PORTS \
      .intr_i(intr_i), .nmi_i(nmi_i), .rep_stop_i(rep_stop_i), .dbg_load_i(dbg_load_i), \
      .dbg_idx_i(dbg_idx_i), .dbg_data_i(dbg_data_i), .dbg_state_o(dbg_state_o), \
      .boundary_o(boundary_o), .halted_o(halted_o), .shutdown_o(shutdown_o)

`ifdef BUS_DX
  intel_80386dx u_top (
      .clk(clk), .rst_n(rst_n), .ads_n(ads_n), .a_o(a_o), .be_n(be_n), .mio_o(mio_o),
      .dc_o(dc_o), .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe), .d_i(d_i),
      .ready_n(ready_n), .na_n(na_n), .bs16_n(bs16_n), .hold(hold), .hlda(hlda),
      `CP_PORTS, `DBG_PORTS, .pf_flush_i(pf_flush_i));
`elsif BUS_SX
  logic [15:0] npx_d;
  logic npx_d_oe, ready_sys;
  assign ready_sys = ready_n & npx_readyo_n;
  intel_80386sx u_top (
      .clk(clk), .rst_n(rst_n), .ads_n(ads_n), .a_o(a_o), .bhe_n(bhe_n), .ble_n(ble_n),
      .mio_o(mio_o), .dc_o(dc_o), .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe),
      .d_i(npx_d_oe ? npx_d : d_i), .ready_n(ready_sys), .na_n(na_n), .hold(hold), .hlda(hlda),
      `CP_PORTS, `DBG_PORTS, .pf_flush_i(pf_flush_i));
`else
  /* verilator lint_off UNUSEDSIGNAL */
  logic [639:0] state_unused;
  logic retire_unused, lock_unused;
  logic pf_unused = pf_flush_i;
  /* verilator lint_on UNUSEDSIGNAL */
  intel_80386_core u_top (
      .clk(clk), .rst_n(rst_n), .req_o(req_o), .we_o(we_o), .io_o(io_o), .fetch_o(fetch_o),
      .inta_o(inta_o), .special_o(special_o), .lock_o(lock_unused), .addr_o(addr_o),
      .size_o(size_o), .wdata_o(wdata_o), .ack_i(ack_i), .rdata_i(rdata_i),
      .load_i(1'b0), .load_idx_i(5'd0), .load_data_i(32'b0), .state_o(state_unused),
      .retire_o(retire_unused), .cp_present_i(cp_present_i), .cp_pereq_i(pereq),
      .cp_busy_n_i(busy_n), .cp_error_n_i(error_n), `DBG_PORTS);
`endif

`ifdef BUS_SX
  /* verilator lint_off UNUSEDSIGNAL */
  logic npx_strobes_unused = npx_wr_i | npx_rd_i | npx_cmd_i | (|npx_wdata_i);
  /* verilator lint_on UNUSEDSIGNAL */
  assign npx_rdata_o = 32'b0;
  assign npx_stat_o = 16'b0;
  intel_80387sx u_npx (
      .clk(clk), .rst_n(rst_n), .ads_n(ads_n), .w_r(wr_o), .nps1_n(mio_o), .nps2(a_o[23]),
      .cmd0_n(a_o[2]), .ready_n(ready_sys), .d_i(d_o), .d_o(npx_d), .d_oe(npx_d_oe),
      .readyo_n(npx_readyo_n), .pereq_o(pereq), .busy_n_o(busy_n), .error_n_o(npx_error_n),
      .cw_o(fpu_cw_o), .sw_o(fpu_sw_o), .tw_o(fpu_tw_o), .regs_o(fpu_regs_o));
`else
  intel_80387_cpi u_npx (
      .clk(clk), .rst_n(rst_n), .wr_i(npx_wr_i), .rd_i(npx_rd_i), .cmd_i(npx_cmd_i),
      .wdata_i(npx_wdata_i), .rdata_o(npx_rdata_o), .status_o(npx_stat_o), .pereq_o(pereq), .busy_n_o(busy_n),
      .error_n_o(npx_error_n), .cw_o(fpu_cw_o), .sw_o(fpu_sw_o), .tw_o(fpu_tw_o),
      .regs_o(fpu_regs_o));
`endif
endmodule
