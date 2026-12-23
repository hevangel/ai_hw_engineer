// Processor core, x87 unit and cache of the Am5x86 at transaction level.
//
// The execution core and the x87 engine are the shared implementations that
// the 386 and 486 designs use. This file adds the Am5x86 configuration, the
// split of misaligned accesses and the internal x87 link.
module amd_am5x86_unit (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         write_back,
    input  logic [31:0]  cpu_id,
    input  logic         intr,
    input  logic         nmi,
    input  logic         smi,
    input  logic         sreset,
    input  logic         stpclk,
    input  logic         flush,
    input  logic         ignne_n,
    input  logic         a20m_n,
    output logic         ferr_n,
    output logic         smiact,
    output logic         stop_grant,

    input  logic         snoop_pending,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,
    input  logic         snoop_invalidate,
    output logic         hitm,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic         mem_copy_back,
    output logic         mem_snooped,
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
    input  logic         mem_exclusive,
    input  logic         mem_awaiting,

    output logic         wb_valid,
    output logic         wb_last,
    output logic [31:2]  wb_addr,
    output logic [31:0]  wb_data,
    input  logic         wb_ready,

    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic [1791:0] debug_state
);
    typedef enum logic [1:0] {SEND_FIRST, WAIT_FIRST, SEND_SECOND, WAIT_SECOND} split_state_t;
    split_state_t state;

    intel_80386_pkg::enhanced_in_t enhanced_in;
    intel_80386_pkg::enhanced_out_t enhanced_out;
    logic core_req, core_write, core_ack;
    logic [31:0] core_addr, core_wdata, core_rdata;
    logic [2:0] core_size;
    logic internal_fpu, fpu_request, fpu_busy_n, fpu_error_n;
    logic [31:0] fpu_data;
    logic [15:0] fpu_status;
    logic cr0_pe, cr0_ne, cr0_nw, cr0_cd, paging;
    logic [1:0] page_control;
    logic req_valid, req_ready, rsp_valid, rsp_ready, memory_cycle;
    logic second_word, crossing, mask_a20;
    logic [7:0] lanes;
    logic [63:0] store_lanes;
    logic [31:2] req_addr, word_address;
    logic [31:0] rsp_data, first_word;
    logic tr_ack;
    logic [31:0] tr_rdata;
    logic [639:0] unused_state, unused_fpu_registers;
    logic unused_boundary;
    logic [15:0] unused_fpu_cw, unused_fpu_sw, unused_fpu_tw;

    assign enhanced_in.id = cpu_id;
    assign enhanced_in.smi = smi;
    assign enhanced_in.sreset = sreset;
    assign enhanced_in.stpclk = stpclk;
    // Write-through mode invalidates at once and without a bus cycle.
    assign enhanced_in.flush = flush && write_back;
    assign enhanced_in.tr_ack = tr_ack;
    assign enhanced_in.tr_rdata = tr_rdata;
    assign smiact = enhanced_out.smiact;
    assign stop_grant = enhanced_out.stop_grant;

    intel_80386_core #(
        .I486_PROFILE(1'b1), .I486_FIXED_ET(1'b1), .I486_ENHANCED(1'b1)
    ) core (
        .clk(clk), .rst_n(rst_n), .req_o(core_req), .we_o(core_write), .io_o(mem_io),
        .fetch_o(mem_fetch), .addr_o(core_addr), .size_o(core_size), .wdata_o(core_wdata),
        .ack_i(core_ack), .rdata_i(core_rdata), .inta_o(mem_inta), .special_o(mem_special),
        .lock_o(mem_locked), .intr_i(intr), .nmi_i(nmi), .rep_stop_i(1'b0),
        .cp_present_i(1'b1), .cp_pereq_i(fpu_request), .cp_busy_n_i(fpu_busy_n),
        .cp_error_n_i(fpu_error_n),
        .load_i(1'b0), .load_idx_i('0), .load_data_i('0), .state_o(unused_state),
        .dbg_load_i(1'b0), .dbg_idx_i('0), .dbg_data_i('0), .dbg_state_o(debug_state),
        .retire_o(retire), .boundary_o(unused_boundary), .halted_o(halted),
        .shutdown_o(shutdown), .enhanced_i(enhanced_in), .enhanced_o(enhanced_out)
    );

    assign cr0_pe = debug_state[34*32];
    assign cr0_ne = debug_state[34*32 + 5];
    assign cr0_nw = debug_state[34*32 + 29];
    assign cr0_cd = debug_state[34*32 + 30];
    assign paging = debug_state[34*32 + 31] && cr0_pe;
    assign page_control = debug_state[54*32 +: 2];

    // ASSUMPTION: A2. The x87 operand hand-off of the shared core uses two
    // pseudo-ports that never reach the external bus.
    assign internal_fpu = core_req && mem_io && !mem_special && !mem_inta && core_addr[31];
    assign fpu_error_n = ferr_n || (!cr0_ne && !ignne_n);

    intel_80387_cpi fpu (
        .clk(clk), .rst_n(rst_n), .wr_i(internal_fpu && core_write),
        .rd_i(internal_fpu && !core_write), .cmd_i(!core_addr[2]),
        .wdata_i(core_wdata), .rdata_o(fpu_data), .status_o(fpu_status),
        .pereq_o(fpu_request), .busy_n_o(fpu_busy_n), .error_n_o(ferr_n),
        .cw_o(unused_fpu_cw), .sw_o(unused_fpu_sw), .tw_o(unused_fpu_tw),
        .regs_o(unused_fpu_registers)
    );

    // Section 3, PCD and PWT: both read low while paging is disabled, and
    // CR0.CD masks PCD.
    assign mem_pcd = paging && page_control[1] && !cr0_cd;
    assign mem_pwt = paging && page_control[0];

    // An access that spans an aligned doubleword is issued in two parts.
    assign second_word = state == SEND_SECOND || state == WAIT_SECOND;
    assign memory_cycle = !mem_io && !mem_inta && !mem_special;
    assign word_address = core_addr[31:2] + 30'(second_word);
    // Section 7.8.3: A20M# also masks internal cache accesses.
    assign req_addr = {word_address[31:21], word_address[20] && !(mask_a20 && memory_cycle),
                       word_address[19:2]};
    assign req_valid = core_req && !internal_fpu && (state == SEND_FIRST || state == SEND_SECOND);
    assign rsp_ready = state == WAIT_FIRST || state == WAIT_SECOND;
    assign lanes = 8'((8'd1 << core_size) - 8'd1) << core_addr[1:0];
    assign crossing = |lanes[7:4];
    assign store_lanes = {32'b0, core_wdata} << {core_addr[1:0], 3'b000};
    assign core_rdata = internal_fpu ? (core_addr[2] ? fpu_data : {16'b0, fpu_status}) :
                        32'((second_word ? {rsp_data, first_word} : {32'b0, rsp_data})
                            >> {core_addr[1:0], 3'b000});
    assign core_ack = internal_fpu ||
                      (rsp_valid && (state == WAIT_SECOND || (state == WAIT_FIRST && !crossing)));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= SEND_FIRST;
            first_word <= '0;
            mask_a20 <= 1'b0;
        end else begin
            mask_a20 <= !a20m_n && !cr0_pe;
            case (state)
                SEND_FIRST: if (req_valid && req_ready)
                    state <= WAIT_FIRST;
                WAIT_FIRST: if (rsp_valid) begin
                    first_word <= rsp_data;
                    state <= crossing ? SEND_SECOND : SEND_FIRST;
                end
                SEND_SECOND: if (req_valid && req_ready)
                    state <= WAIT_SECOND;
                WAIT_SECOND: if (rsp_valid)
                    state <= SEND_FIRST;
                default: state <= SEND_FIRST;
            endcase
        end
    end

    amd_am5x86_cache_controller cache (
        .clk(clk), .rst_n(rst_n), .write_back(write_back), .cache_disable(cr0_cd),
        .no_write_through(cr0_nw), .flush(flush && !write_back),
        .snoop_pending(snoop_pending), .snoop_valid(snoop_valid), .snoop_addr(snoop_addr),
        .snoop_invalidate(snoop_invalidate), .hitm(hitm),
        .req_valid(req_valid), .req_ready(req_ready), .req_addr(req_addr),
        .req_memory(memory_cycle), .req_special(mem_special), .req_locked(mem_locked),
        .req_walk(enhanced_out.walk), .req_pcd(mem_pcd), .req_pwt(mem_pwt),
        .req_write(core_write), .req_be(second_word ? lanes[7:4] : lanes[3:0]),
        .req_wdata(second_word ? store_lanes[63:32] : store_lanes[31:0]),
        .rsp_valid(rsp_valid), .rsp_ready(rsp_ready), .rsp_data(rsp_data),
        .tr_valid(enhanced_out.tr_valid), .tr_write(enhanced_out.tr_write),
        .tr_index(enhanced_out.tr_index), .tr_wdata(enhanced_out.tr_wdata),
        .tr_ack(tr_ack), .tr_rdata(tr_rdata),
        .mem_valid(mem_valid), .mem_fill_first(mem_fill_first),
        .mem_fill_follow(mem_fill_follow), .mem_fill_last(mem_fill_last),
        .mem_copy_back(mem_copy_back), .mem_snooped(mem_snooped), .mem_addr(mem_addr),
        .mem_write(mem_write), .mem_be(mem_be), .mem_wdata(mem_wdata),
        .mem_ready(mem_ready), .mem_rdata(mem_rdata), .mem_cacheable(mem_cacheable),
        .mem_exclusive(mem_exclusive), .mem_awaiting(mem_awaiting),
        .wb_valid(wb_valid), .wb_last(wb_last), .wb_addr(wb_addr), .wb_data(wb_data),
        .wb_ready(wb_ready)
    );
endmodule
