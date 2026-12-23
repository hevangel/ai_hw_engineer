// Cyrix/TI Cx486DLC: 486SX-instruction-set processor on a 386DX-style bus.
// Shares the repository's 386 execution core in its 486 profile. One clk is
// one bus state. Numerics need an external 387.
module cyrix_cx486dlc (
    input  logic        clk,
    input  logic        rst_n,
    output logic        ads_n,
    output logic [31:2] a_o,
    output logic [3:0]  be_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        lock_n,
    output logic [31:0] d_o,
    output logic        d_oe,
    input  logic [31:0] d_i,
    input  logic        ready_n,
    input  logic        bs16_n,
    input  logic        hold,
    output logic        hlda,
    // Cyrix additions, each ignored until enabled in CCR0
    input  logic        ken_n,
    input  logic        flush_n,
    input  logic        a20m_n,
    // External coprocessor and interrupts
    input  logic        cp_present_i,
    input  logic        pereq_i,
    input  logic        busy_n,
    input  logic        error_n,
    input  logic        intr_i,
    input  logic        nmi_i,
    // Observation only (not device pins)
    output logic [1791:0] dbg_state_o,
    output logic        halted_o,
    output logic        shutdown_o
);
    logic req, we, io, fetch, inta, special, lock_req, ack;
    logic [31:0] addr, wdata, rdata;
    logic [2:0] size;
    logic p_req, p_we, p_io, p_fetch, p_inta, p_special, p_lock, p_ack;
    logic [31:0] p_addr, p_wdata, p_rdata;
    logic [2:0] p_size;
    logic b_req, b_we, b_io, b_fetch, b_inta, b_special, b_lock, b_ack;
    logic [31:0] b_addr, b_wdata, b_rdata;
    logic [2:0] b_size;
    logic data_phase, cap_valid;
    logic [3:0] cap_mask;
    logic [31:0] cap_data;
    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_nx_valid, unused_nx_take, unused_retire, unused_boundary;
    logic [31:2] unused_nx_addr;
    logic [639:0] unused_state;
    intel_80386_pkg::enhanced_out_t unused_enhanced;
    /* verilator lint_on UNUSEDSIGNAL */

    intel_80386_core #(
        .I486_PROFILE(1'b1), .I486_STEPPING(8'h20), .I486_FIXED_ET(1'b1),
        .I486_CR0_RESET(32'h0000_0000)
    ) core (
        .clk(clk), .rst_n(rst_n), .req_o(req), .we_o(we), .io_o(io), .fetch_o(fetch),
        .addr_o(addr), .size_o(size), .wdata_o(wdata), .ack_i(ack), .rdata_i(rdata),
        .inta_o(inta), .special_o(special), .lock_o(lock_req), .intr_i(intr_i), .nmi_i(nmi_i),
        .rep_stop_i(1'b0), .cp_present_i(cp_present_i), .cp_pereq_i(pereq_i),
        .cp_busy_n_i(busy_n), .cp_error_n_i(error_n), .load_i(1'b0), .load_idx_i(5'd0),
        .load_data_i(32'b0), .state_o(unused_state), .dbg_load_i(1'b0), .dbg_idx_i(6'd0),
        .dbg_data_i(32'b0), .dbg_state_o(dbg_state_o), .retire_o(unused_retire),
        .boundary_o(unused_boundary), .halted_o(halted_o), .shutdown_o(shutdown_o),
        .enhanced_i('0), .enhanced_o(unused_enhanced));

    intel_80386_pfq queue (
        .clk(clk), .rst_n(rst_n), .flush_i(1'b0),
        .c_req_i(req), .c_we_i(we), .c_io_i(io), .c_fetch_i(fetch), .c_inta_i(inta),
        .c_special_i(special), .c_lock_i(lock_req), .c_addr_i(addr), .c_size_i(size),
        .c_wdata_i(wdata), .c_ack_o(ack), .c_rdata_o(rdata),
        .b_req_o(p_req), .b_we_o(p_we), .b_io_o(p_io), .b_fetch_o(p_fetch), .b_inta_o(p_inta),
        .b_special_o(p_special), .b_lock_o(p_lock), .b_addr_o(p_addr), .b_size_o(p_size),
        .b_wdata_o(p_wdata), .b_ack_i(p_ack), .b_rdata_i(p_rdata),
        .nx_valid_o(unused_nx_valid), .nx_addr_o(unused_nx_addr), .nx_take_i(1'b0));

    // A 32-bit cycle offers all four bytes to the cache; a BS16# cycle offers
    // the two bytes of the half it transferred on D15-D0.
    assign cap_mask = bs16_n ? 4'b1111 : be_n[1:0] != 2'b11 ? 4'b0011 : 4'b1100;
    assign cap_data = bs16_n ? d_i : {d_i[15:0], d_i[15:0]};
    // READY# ends a cycle in T2, the clock after ADS#.
    assign cap_valid = data_phase && !ready_n && !wr_o;
    always_ff @(posedge clk) begin
        if (!rst_n) data_phase <= 1'b0;
        else if (!ads_n) data_phase <= 1'b1;
        else if (!ready_n) data_phase <= 1'b0;
    end

    cyrix_cx486_m05 #(.VARIANT(0)) front (
        .clk(clk), .rst_n(rst_n),
        .req_i(p_req), .we_i(p_we), .io_i(p_io), .fetch_i(p_fetch), .inta_i(p_inta),
        .special_i(p_special), .lock_i(p_lock), .addr_i(p_addr), .size_i(p_size),
        .wdata_i(p_wdata), .ack_o(p_ack), .rdata_o(p_rdata),
        .b_req_o(b_req), .b_we_o(b_we), .b_io_o(b_io), .b_fetch_o(b_fetch), .b_inta_o(b_inta),
        .b_special_o(b_special), .b_lock_o(b_lock), .b_addr_o(b_addr), .b_size_o(b_size),
        .b_wdata_o(b_wdata), .b_ack_i(b_ack), .b_rdata_i(b_rdata),
        .cap_valid_i(cap_valid), .cap_mask_i(cap_mask), .cap_data_i(cap_data), .ken_n_i(ken_n),
        .a20m_n_i(a20m_n), .flush_n_i(flush_n), .hlda_i(hlda),
        .paging_i(dbg_state_o[34*32 + 31]), .cache_disable_i(dbg_state_o[34*32 + 30]),
        .real_mode_i(!dbg_state_o[34*32] || dbg_state_o[9*32 + 17]));

    intel_80386dx_bus bus (
        .clk(clk), .rst_n(rst_n), .req_i(b_req), .we_i(b_we), .io_i(b_io), .fetch_i(b_fetch),
        .inta_i(b_inta), .special_i(b_special), .lock_i(b_lock), .addr_i(b_addr),
        .size_i(b_size), .wdata_i(b_wdata), .nx_valid_i(1'b0), .nx_addr_i(30'd0),
        .nx_take_o(unused_nx_take), .ack_o(b_ack), .rdata_o(b_rdata), .na_n(1'b1), .*);
endmodule
