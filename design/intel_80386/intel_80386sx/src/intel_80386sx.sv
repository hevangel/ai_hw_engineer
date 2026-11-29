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
