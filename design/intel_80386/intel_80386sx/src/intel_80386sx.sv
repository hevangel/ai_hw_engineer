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
    // Coprocessor port (native 386-387 protocol, spec 2.5: I/O at
    // 8000F8h/8000FCh with A23, PEREQ, BUSY#, ERROR#)
    input  logic        cp_present_i,   // 387 fitted (ERROR# sampled at reset)
    input  logic        pereq_i,        // PEREQ
    input  logic        busy_n,         // BUSY#
    input  logic        error_n,        // ERROR#
    // Interrupts
    input  logic        intr_i,
    input  logic        nmi_i,
    // Bench-only controls and observation (not 386 pins)
    input  logic        rep_stop_i,
    input  logic        dbg_load_i,
    input  logic [5:0]  dbg_idx_i,
    input  logic [31:0] dbg_data_i,
    input  logic        pf_flush_i,   // model port: external memory update, flush the prefetch queue
    output logic [1791:0] dbg_state_o,
    output logic        boundary_o,
    output logic        halted_o,
    output logic        shutdown_o
);
  logic req, we, io, fetch, inta, special, lock_req, ack;
  logic [31:0] addr, wdata, rdata;
  logic [2:0] size;
  // Prefetch queue to bus unit
  logic b_req, b_we, b_io, b_fetch, b_inta, b_special, b_lock, b_ack, nx_valid, nx_take;
  logic [31:0] b_addr, b_wdata, b_rdata;
  logic [2:0] b_size;
  logic [31:2] nx_addr;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [639:0] state_unused;
  logic retire_unused;
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_off UNUSEDSIGNAL */
  intel_80386_pkg::enhanced_out_t unused_enhanced;
  /* verilator lint_on UNUSEDSIGNAL */
  intel_80386_core u_core (
      .clk(clk), .rst_n(rst_n),
      .req_o(req), .we_o(we), .io_o(io), .fetch_o(fetch), .addr_o(addr), .size_o(size),
      .wdata_o(wdata), .ack_i(ack), .rdata_i(rdata), .inta_o(inta), .special_o(special),
      .lock_o(lock_req),
      .intr_i(intr_i), .nmi_i(nmi_i), .rep_stop_i(rep_stop_i),
      .cp_present_i(cp_present_i), .cp_pereq_i(pereq_i), .cp_busy_n_i(busy_n),
      .cp_error_n_i(error_n),
      .load_i(1'b0), .load_idx_i(5'd0), .load_data_i(32'b0), .state_o(state_unused),
      .dbg_load_i(dbg_load_i), .dbg_idx_i(dbg_idx_i), .dbg_data_i(dbg_data_i),
      .dbg_state_o(dbg_state_o), .retire_o(retire_unused), .boundary_o(boundary_o),
      .halted_o(halted_o), .shutdown_o(shutdown_o),
      .enhanced_i('0), .enhanced_o(unused_enhanced));
  intel_80386_pfq u_pfq (
      .clk(clk), .rst_n(rst_n), .flush_i(pf_flush_i),
      .c_req_i(req), .c_we_i(we), .c_io_i(io), .c_fetch_i(fetch), .c_inta_i(inta),
      .c_special_i(special), .c_lock_i(lock_req), .c_addr_i(addr), .c_size_i(size),
      .c_wdata_i(wdata), .c_ack_o(ack), .c_rdata_o(rdata),
      .b_req_o(b_req), .b_we_o(b_we), .b_io_o(b_io), .b_fetch_o(b_fetch), .b_inta_o(b_inta),
      .b_special_o(b_special), .b_lock_o(b_lock), .b_addr_o(b_addr), .b_size_o(b_size),
      .b_wdata_o(b_wdata), .b_ack_i(b_ack), .b_rdata_i(b_rdata),
      .nx_valid_o(nx_valid), .nx_addr_o(nx_addr), .nx_take_i(nx_take));
  intel_80386sx_bus u_bus (
      .clk(clk), .rst_n(rst_n), .req_i(b_req), .we_i(b_we), .io_i(b_io), .fetch_i(b_fetch),
      .inta_i(b_inta), .special_i(b_special), .lock_i(b_lock), .addr_i(b_addr),
      .size_i(b_size), .wdata_i(b_wdata),
      .nx_valid_i(nx_valid), .nx_addr_i(nx_addr), .nx_take_o(nx_take),
      .ack_o(b_ack), .rdata_o(b_rdata), .ads_n(ads_n), .a_o(a_o), .bhe_n(bhe_n), .ble_n(ble_n),
      .mio_o(mio_o), .dc_o(dc_o), .wr_o(wr_o), .lock_n(lock_n), .d_o(d_o), .d_oe(d_oe),
      .d_i(d_i), .ready_n(ready_n), .na_n(na_n), .hold(hold), .hlda(hlda));
endmodule
