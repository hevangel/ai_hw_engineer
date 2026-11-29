// Intel 386 SX: the shared 80386 execution core with the 16-bit bus unit
// and 24-bit physical address (Intel386 SX datasheet 240187). One clk is
// one bus state. The dbg_* and rep_stop_i ports are bench observation and
// control, not device pins.
module intel_80386sx (
    input  logic        clk,
    input  logic        rst_n,
    output logic        ads_n,
    output logic [23:1] a_o,
    output logic        bhe_n,
    output logic        ble_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        lock_n,
    output logic [15:0] d_o,
    output logic        d_oe,
    input  logic [15:0] d_i,
    input  logic        ready_n,
    input  logic        na_n,
    input  logic        hold,
    output logic        hlda,
    // Coprocessor port (transaction level, spec 2.5; the native 80387
    // protocol through I/O 800000F8h with PEREQ/BUSY#/ERROR# is not built)
    input  logic        cp_present_i,
    output logic        cp_cmd_valid_o,
    input  logic        cp_cmd_ready_i,
    output logic [7:0]  cp_opcode_o,
    output logic [7:0]  cp_modrm_o,
    output logic [31:0] cp_addr_o,
    output logic [31:0] cp_ip_o,
    output logic [15:0] cp_cs_o,
    output logic [15:0] cp_ds_o,
    output logic        cp_prot_o,
    output logic        cp_o32_o,
    input  logic        cp_mem_valid_i,
    input  logic        cp_mem_write_i,
    input  logic [31:0] cp_mem_addr_i,
    input  logic [7:0]  cp_mem_wdata_i,
    output logic        cp_mem_ready_o,
    output logic [7:0]  cp_mem_rdata_o,
    input  logic        cp_done_i,
    input  logic        cp_ax_write_i,
    input  logic [15:0] cp_ax_i,
    // Interrupts
    input  logic        intr_i,
    input  logic        nmi_i,
    // Bench-only controls and observation (not 386 pins)
    input  logic        rep_stop_i,
    input  logic        dbg_load_i,
    input  logic [5:0]  dbg_idx_i,
    input  logic [31:0] dbg_data_i,
    output logic [1791:0] dbg_state_o,
    output logic        boundary_o,
    output logic        halted_o,
    output logic        shutdown_o
);
  logic req, we, io, fetch, inta, special, ack;
  logic [31:0] addr, wdata, rdata;
  logic [2:0] size;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [639:0] state_unused;
  logic retire_unused;
  /* verilator lint_on UNUSEDSIGNAL */
  intel_80386_core u_core (
      .clk(clk), .rst_n(rst_n),
      .req_o(req), .we_o(we), .io_o(io), .fetch_o(fetch), .addr_o(addr), .size_o(size),
      .wdata_o(wdata), .ack_i(ack), .rdata_i(rdata), .inta_o(inta), .special_o(special),
      .intr_i(intr_i), .nmi_i(nmi_i), .rep_stop_i(rep_stop_i),
      .cp_present_i(cp_present_i), .cp_cmd_valid_o(cp_cmd_valid_o), .cp_cmd_ready_i(cp_cmd_ready_i),
      .cp_opcode_o(cp_opcode_o), .cp_modrm_o(cp_modrm_o), .cp_addr_o(cp_addr_o), .cp_ip_o(cp_ip_o),
      .cp_cs_o(cp_cs_o), .cp_ds_o(cp_ds_o), .cp_prot_o(cp_prot_o), .cp_o32_o(cp_o32_o),
      .cp_mem_valid_i(cp_mem_valid_i), .cp_mem_write_i(cp_mem_write_i), .cp_mem_addr_i(cp_mem_addr_i),
      .cp_mem_wdata_i(cp_mem_wdata_i), .cp_mem_ready_o(cp_mem_ready_o), .cp_mem_rdata_o(cp_mem_rdata_o),
      .cp_done_i(cp_done_i), .cp_ax_write_i(cp_ax_write_i), .cp_ax_i(cp_ax_i),
      .load_i(1'b0), .load_idx_i(5'd0), .load_data_i(32'b0), .state_o(state_unused),
      .dbg_load_i(dbg_load_i), .dbg_idx_i(dbg_idx_i), .dbg_data_i(dbg_data_i),
      .dbg_state_o(dbg_state_o), .retire_o(retire_unused), .boundary_o(boundary_o),
      .halted_o(halted_o), .shutdown_o(shutdown_o));
  intel_80386sx_bus u_bus (
      .clk(clk), .rst_n(rst_n), .req_i(req), .we_i(we), .io_i(io), .fetch_i(fetch),
      .inta_i(inta), .special_i(special), .addr_i(addr), .size_i(size), .wdata_i(wdata),
      .ack_o(ack), .rdata_o(rdata), .ads_n(ads_n), .a_o(a_o), .bhe_n(bhe_n), .ble_n(ble_n),
      .mio_o(mio_o), .dc_o(dc_o), .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe),
      .d_i(d_i), .ready_n(ready_n), .na_n(na_n), .hold(hold), .hlda(hlda));
endmodule
