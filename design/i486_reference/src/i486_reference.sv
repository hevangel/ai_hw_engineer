// Transaction-level i486 DX with the shared execution and x87 engines.
module i486_reference #(
    parameter logic [7:0] STEPPING = 8'h00,
    parameter logic [7:0] RESET_ID = STEPPING,
    parameter bit HAS_FPU = 1'b1,
    parameter bit FIXED_ET = 1'b0,
    parameter bit A_STEP = 1'b0
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         intr,
    input  logic         nmi,
    input  logic         ignne_n,
    input  logic         a20m_n,
    output logic         ferr_n,
    input  logic         flush,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    output logic         mem_io,
    output logic         mem_fetch,
    output logic         mem_locked,
    output logic         mem_inta,
    output logic         mem_special,
    output logic         mem_pcd,
    output logic         mem_pwt,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable,

    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic [1791:0] debug_state
);
    typedef enum logic [1:0] {SEND_FIRST, WAIT_FIRST, SEND_SECOND, WAIT_SECOND} split_state_t;
    split_state_t state;
    logic core_req, core_write, core_ack;
    logic [31:0] core_addr, core_wdata, core_rdata;
    logic [2:0] core_size;
    logic [31:0] first_word, cache_core_rdata, fpu_data;
    logic [15:0] fpu_status;
    logic internal_fpu, fpu_cmd, fpu_request, fpu_busy_n, fpu_error_n;
    logic [1:0] page_control;
    logic [30:29] cache_control;
    logic cache_req, cache_ready, cache_rsp, cache_rsp_ready;
    logic second_word, crossing, control_flush;
    logic [7:0] lanes;
    logic [63:0] store_bus_data;
    logic [31:2] cache_addr, word_address;
    logic mask_a20, memory_cycle;
    logic [31:0] cache_data;
    logic [639:0] unused_state;
    logic unused_boundary;

    /* verilator lint_off UNUSEDSIGNAL */
    intel_80386_pkg::enhanced_out_t unused_enhanced;
    /* verilator lint_on UNUSEDSIGNAL */

    intel_80386_core #(
        .I486_PROFILE(1'b1), .I486_STEPPING(RESET_ID), .I486_FIXED_ET(FIXED_ET),
        .I486_LEGACY_CMPXCHG(A_STEP)
    ) core (
        .clk(clk), .rst_n(rst_n), .req_o(core_req), .we_o(core_write), .io_o(mem_io),
        .fetch_o(mem_fetch), .addr_o(core_addr), .size_o(core_size), .wdata_o(core_wdata),
        .ack_i(core_ack), .rdata_i(core_rdata), .inta_o(mem_inta), .special_o(mem_special),
        .lock_o(mem_locked), .intr_i(intr), .nmi_i(nmi), .rep_stop_i(1'b0),
        .cp_present_i(HAS_FPU), .cp_pereq_i(fpu_request), .cp_busy_n_i(fpu_busy_n),
        .cp_error_n_i(fpu_error_n),
        .load_i(1'b0), .load_idx_i('0), .load_data_i('0), .state_o(unused_state),
        .dbg_load_i(1'b0), .dbg_idx_i('0), .dbg_data_i('0), .dbg_state_o(debug_state),
        .retire_o(retire), .boundary_o(unused_boundary), .halted_o(halted), .shutdown_o(shutdown),
        .enhanced_i('0), .enhanced_o(unused_enhanced)
    );

    if (HAS_FPU) begin : with_fpu
        logic [15:0] unused_fpu_cw, unused_fpu_sw, unused_fpu_tw;
        logic [639:0] unused_fpu_registers;

        // ASSUMPTION: Reuse the 387 internal operand handoff and x87 arithmetic
        // engine. These two pseudo-port transactions never reach the external bus.
        assign internal_fpu = core_req && mem_io && !mem_special && !mem_inta &&
                              (core_addr == 32'h800000f8 || core_addr == 32'h800000fc);
        assign fpu_cmd = !core_addr[2];
        assign fpu_error_n = ferr_n || (!debug_state[34*32 + 5] && !ignne_n);

        intel_80387_cpi fpu (
            .clk(clk), .rst_n(rst_n), .wr_i(internal_fpu && core_write),
            .rd_i(internal_fpu && !core_write), .cmd_i(fpu_cmd),
            .wdata_i(core_wdata), .rdata_o(fpu_data), .status_o(fpu_status),
            .pereq_o(fpu_request), .busy_n_o(fpu_busy_n), .error_n_o(ferr_n),
            .cw_o(unused_fpu_cw), .sw_o(unused_fpu_sw), .tw_o(unused_fpu_tw),
            .regs_o(unused_fpu_registers)
        );
    end else begin : without_fpu
        logic unused_ignne_n;
        assign unused_ignne_n = ignne_n;
        assign internal_fpu = 1'b0;
        assign fpu_cmd = 1'b0;
        assign fpu_data = '0;
        assign fpu_status = '0;
        assign fpu_request = 1'b0;
        assign fpu_busy_n = 1'b1;
        assign fpu_error_n = 1'b1;
        assign ferr_n = 1'b1;
    end

    assign cache_control = debug_state[34*32 + 29 +: 2];
    assign page_control = debug_state[54*32 +: 2];
    assign mem_pcd = cache_control[30] || page_control[1];
    assign mem_pwt = page_control[0];

    // The core holds its request until ack. Requests that span an aligned word
    // are issued in two parts, with the second response completing the request.
    assign second_word = state == SEND_SECOND || state == WAIT_SECOND;
    assign memory_cycle = !mem_io && !mem_inta && !mem_special;
    assign word_address = core_addr[31:2] + 30'(second_word);
    // Intel 240440-002 §6.2.15. Use the same physical address for the
    // cache and for external accesses. Snoop addresses are already physical.
    assign cache_addr = {word_address[31:21],
                         word_address[20] && !(mask_a20 && memory_cycle),
                         word_address[19:2]};
    assign cache_req = core_req && !internal_fpu && (state == SEND_FIRST || state == SEND_SECOND);
    assign cache_rsp_ready = state == WAIT_FIRST || state == WAIT_SECOND;
    assign crossing = |lanes[7:4];
    assign lanes = 8'((8'd1 << core_size) - 8'd1) << core_addr[1:0];
    assign store_bus_data = {32'b0, core_wdata} << {core_addr[1:0], 3'b000};
    assign cache_core_rdata = 32'((second_word ? {cache_data, first_word} : {32'b0, cache_data})
                            >> {core_addr[1:0], 3'b000});
    assign core_rdata = internal_fpu ? (fpu_cmd ? {16'b0, fpu_status} : fpu_data) : cache_core_rdata;
    assign core_ack = internal_fpu ||
                      (cache_rsp && (state == WAIT_SECOND || (state == WAIT_FIRST && !crossing)));

    // INVD and the second WBINVD indication use the acknowledged Flush
    // special cycle. The write-back indication is forwarded to external caches.
    assign control_flush = core_ack && mem_special && core_addr == 32'd1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= SEND_FIRST;
            first_word <= '0;
            mask_a20 <= 1'b0;
        end else begin
            mask_a20 <= !a20m_n && !debug_state[34*32];
            case (state)
                SEND_FIRST: if (cache_req && cache_ready)
                    state <= WAIT_FIRST;
                WAIT_FIRST: if (cache_rsp) begin
                    first_word <= cache_data;
                    state <= crossing ? SEND_SECOND : SEND_FIRST;
                end
                SEND_SECOND: if (cache_req && cache_ready)
                    state <= WAIT_SECOND;
                WAIT_SECOND: if (cache_rsp)
                    state <= SEND_FIRST;
                default: state <= SEND_FIRST;
            endcase
        end
    end

    i486_reference_cache_controller cache_controller (
        .clk(clk), .rst_n(rst_n), .cache_disable(cache_control[30]),
        .no_write_through(cache_control[29]), .flush(flush || control_flush),
        .snoop_valid(snoop_valid), .snoop_addr(snoop_addr), .req_valid(cache_req),
        .req_ready(cache_ready), .req_addr(cache_addr), .req_memory(memory_cycle),
        .req_locked(mem_locked), .req_pcd(mem_pcd), .req_write(core_write),
        .req_be(second_word ? lanes[7:4] : lanes[3:0]),
        .req_wdata(second_word ? store_bus_data[63:32] : store_bus_data[31:0]),
        .rsp_valid(cache_rsp), .rsp_ready(cache_rsp_ready), .rsp_data(cache_data),
        .mem_valid(mem_valid), .mem_fill_first(mem_fill_first),
        .mem_fill_follow(mem_fill_follow), .mem_fill_last(mem_fill_last), .mem_addr(mem_addr), .mem_write(mem_write),
        .mem_be(mem_be), .mem_wdata(mem_wdata), .mem_ready(mem_ready),
        .mem_rdata(mem_rdata), .mem_cacheable(mem_cacheable)
    );
endmodule
