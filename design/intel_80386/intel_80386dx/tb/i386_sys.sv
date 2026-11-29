// Trace-bench system: an 80386 model with an 80387 attached through the
// core's coprocessor port. The model is the execution core (default), the
// 386 DX chip top (+define+BUS_DX) or the 386 SX chip top (+define+BUS_SX).
// The 80387 is the shared x87 controller of design/intel_8087 built with
// VARIANT = 2 (design/intel_80387). cp_present_i = 0 leaves the socket
// empty (ESC completes as a no-op). The 80387's error output is a board
// signal (ferr_o); on PC-compatible boards it drives IRQ 13.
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
`else
    output logic        req_o, we_o, io_o, fetch_o, inta_o, special_o,
    output logic [31:0] addr_o,
    output logic [2:0]  size_o,
    output logic [31:0] wdata_o,
    input  logic        ack_i,
    input  logic [31:0] rdata_i,
`endif
    input  logic        cp_present_i,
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
  logic cmd_valid, cmd_ready, prot, o32, mem_valid, mem_write, mem_ready, done, ax_write;
  logic [7:0] opcode, modrm, mem_wdata, mem_rdata;
  logic [31:0] cp_addr, cp_ip, mem_addr;
  logic [15:0] cs_sel, ds_sel, ax;
  /* verilator lint_off UNUSEDSIGNAL */
  logic busy_unused, unsupported_unused;
  /* verilator lint_on UNUSEDSIGNAL */

`define CP_PORTS \
      .cp_present_i(cp_present_i), .cp_cmd_valid_o(cmd_valid), .cp_cmd_ready_i(cmd_ready), \
      .cp_opcode_o(opcode), .cp_modrm_o(modrm), .cp_addr_o(cp_addr), .cp_ip_o(cp_ip), \
      .cp_cs_o(cs_sel), .cp_ds_o(ds_sel), .cp_prot_o(prot), .cp_o32_o(o32), \
      .cp_mem_valid_i(mem_valid), .cp_mem_write_i(mem_write), .cp_mem_addr_i(mem_addr), \
      .cp_mem_wdata_i(mem_wdata), .cp_mem_ready_o(mem_ready), .cp_mem_rdata_o(mem_rdata), \
      .cp_done_i(done), .cp_ax_write_i(ax_write), .cp_ax_i(ax)
`define DBG_PORTS \
      .intr_i(intr_i), .nmi_i(nmi_i), .rep_stop_i(rep_stop_i), .dbg_load_i(dbg_load_i), \
      .dbg_idx_i(dbg_idx_i), .dbg_data_i(dbg_data_i), .dbg_state_o(dbg_state_o), \
      .boundary_o(boundary_o), .halted_o(halted_o), .shutdown_o(shutdown_o)

`ifdef BUS_DX
  intel_80386dx u_top (
      .clk(clk), .rst_n(rst_n), .ads_n(ads_n), .a_o(a_o), .be_n(be_n), .mio_o(mio_o),
      .dc_o(dc_o), .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe), .d_i(d_i),
      .ready_n(ready_n), .na_n(na_n), .bs16_n(bs16_n), .hold(hold), .hlda(hlda),
      `CP_PORTS, `DBG_PORTS);
`elsif BUS_SX
  intel_80386sx u_top (
      .clk(clk), .rst_n(rst_n), .ads_n(ads_n), .a_o(a_o), .bhe_n(bhe_n), .ble_n(ble_n),
      .mio_o(mio_o), .dc_o(dc_o), .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe),
      .d_i(d_i), .ready_n(ready_n), .na_n(na_n), .hold(hold), .hlda(hlda),
      `CP_PORTS, `DBG_PORTS);
`else
  /* verilator lint_off UNUSEDSIGNAL */
  logic [639:0] state_unused;
  logic retire_unused;
  /* verilator lint_on UNUSEDSIGNAL */
  intel_80386_core u_top (
      .clk(clk), .rst_n(rst_n), .req_o(req_o), .we_o(we_o), .io_o(io_o), .fetch_o(fetch_o),
      .inta_o(inta_o), .special_o(special_o), .addr_o(addr_o), .size_o(size_o),
      .wdata_o(wdata_o), .ack_i(ack_i), .rdata_i(rdata_i),
      .load_i(1'b0), .load_idx_i(5'd0), .load_data_i(32'b0), .state_o(state_unused),
      .retire_o(retire_unused), `CP_PORTS, `DBG_PORTS);
`endif

  intel_8087 #(.VARIANT(2), .AW(32)) u_fpu (
      .clk(clk), .rst_n(rst_n), .cmd_valid_i(cmd_valid), .cmd_ready_o(cmd_ready),
      .opcode_i(opcode), .modrm_i(modrm), .address_i(cp_addr), .instruction_i(cp_ip),
      .cpu_wait_i(1'b0), .cs_sel_i(cs_sel), .ds_sel_i(ds_sel), .protected_i(prot),
      .opsize32_i(o32), .ax_write_o(ax_write), .ax_o(ax), .mem_valid_o(mem_valid),
      .mem_write_o(mem_write), .mem_address_o(mem_addr), .mem_wdata_o(mem_wdata),
      .mem_ready_i(mem_ready), .mem_rdata_i(mem_rdata), .busy_o(busy_unused), .int_o(ferr_o),
      .done_o(done), .unsupported_o(unsupported_unused), .control_o(fpu_cw_o),
      .status_o(fpu_sw_o), .tags_o(fpu_tw_o), .registers_o(fpu_regs_o));
endmodule
