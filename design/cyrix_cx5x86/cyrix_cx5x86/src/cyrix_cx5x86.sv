// Cyrix 5x86 (M1sc): the six-stage pipeline with branch prediction, one unified
// write-back cache and the Cyrix configuration registers, on a word-transaction
// memory port.
//
// ASSUMPTION D1: the port abstracts the 486 bus. Burst order, bus sizing and the
// clock multiplier are not modelled; `clkmul` sets the ID only.
//
// mem_lock is the LOCK# pin, active high. It rises with mem_valid of the first locked
// read and falls after the last locked write. No other master may be given the bus
// while it is high. A master that has the bus already finishes first, and the system
// withholds mem_ready until then, except for the copy-back that `hitm` announces.
// `hitm` depends on mem_ready, so the system must sample it with the clock.
module cyrix_cx5x86 #(
    parameter logic [7:0] STEPPING = 8'h10,
    parameter logic [7:0] PCR0_RESET = 8'h00,
    parameter logic [7:0] CCR2_RESET = 8'h00,
    parameter logic [7:0] CCR4_RESET = 8'h05
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         clkmul,             // 0 = 2x, 1 = 3x
    input  logic         flush_n,            // falling edge: write back and invalidate
    input  logic         snoop_valid,        // hold until snoop_done
    input  logic [31:4]  snoop_addr,
    input  logic         snoop_invalidate,
    output logic         snoop_done,
    output logic         hitm,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic         mem_copy_back,
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    output logic         mem_lock,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable,

    output logic         io_valid,
    output logic         io_write,
    output logic [15:0]  io_port,
    output logic [2:0]   io_size,
    output logic [31:0]  io_wdata,
    input  logic         io_ready,
    input  logic [31:0]  io_rdata,

    input  logic         intr,
    output logic         irq_request,
    input  logic         irq_ready,
    input  logic [7:0]   irq_vector,

    output logic         ferr_n,
    input  logic         ignne_n,

    output logic         retire,
    output logic [31:0]  retire_ip,
    output logic         halted,
    output logic         unsupported,
    output logic         agi_stall,
    output logic [3:0]   branch_events,      // predicted, mispredicted, missed, loop reuse
    output logic [31:0]  eip,
    output logic [15:0]  cs,
    output logic [31:0]  eflags,
    output logic [31:0]  cr0,
    output logic [255:0] registers
);
    logic fetch_valid, fetch_ready, data_valid, data_write, data_ready, user_mode;
    logic fetch_fault, fetch_fault_present, data_fault, data_probe, data_user, rsp_fault;
    logic invalidate_translation, flush_cache, cx_flush_writeback;
    logic rsp_fault_present, data_fault_present, data_walk_fault;
    logic [31:0] fault_address;
    logic [31:0] unused_cr2;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] cr3;
    logic [31:0] unused_idtr_base;
    logic [15:0] unused_idtr_limit;
    logic [15:0] unused_ldtr, unused_tr;
    logic [31:0] unused_ldtr_base, unused_ldtr_limit, unused_tr_base, unused_tr_limit;
    /* verilator lint_on UNUSEDSIGNAL */
    logic flush_busy;
    logic data_lock, physical_lock, walk_lock, mem_locked, lock_open;
    logic physical_valid, physical_data, physical_write, physical_ready, physical_owner;
    logic [31:2] physical_addr;
    logic [3:0] physical_be;
    logic [31:0] physical_wdata, physical_rdata;
    logic [31:0] fetch_rdata, data_addr, data_wdata, data_rdata;
    logic [31:2] fetch_word_addr;
    logic [1:0] unused_fetch_low;
    logic [2:0] data_size;
    logic rsp_ready, rsp_data_port, data_word_ready;
    logic [31:0] rsp_rdata, first_word;
    logic [31:2] data_word_addr;
    logic [7:0] lanes;
    logic [63:0] store_words;
    logic crosses_word, second_word, probe_split_store, split_store_checked;
    logic l1_line_valid, cx_line_valid;
    logic [127:0] l1_line;

    // Configuration registers claim ports 22h and 23h.
    logic cpu_io_valid, cpu_io_ready, config_internal, config_access;
    logic [31:0] cpu_io_rdata;
    logic [7:0] config_rdata, dir0;
    logic return_stack_en, btb_en, loop_en, serialize, cpuid_en, use_wbak, lock_nw, wt1;
    logic flush_n_seen;

    assign config_access = cpu_io_valid && io_size == 3'd1 && config_internal;
    assign io_valid = cpu_io_valid && !config_access;
    assign cpu_io_ready = config_access || io_ready;
    assign cpu_io_rdata = config_access ? {24'b0, config_rdata} : io_rdata;

    cyrix_cx5x86_config #(
        .STEPPING(STEPPING), .PCR0_RESET(PCR0_RESET), .CCR2_RESET(CCR2_RESET), .CCR4_RESET(CCR4_RESET)
    ) registers_22h (
        .clk, .rst_n, .clkmul, .access(config_access), .we(io_write), .port(io_port),
        .wdata(io_wdata[7:0]), .internal(config_internal), .rdata(config_rdata), .dir0,
        .return_stack_en, .btb_en, .loop_en, .serialize, .cpuid_en, .use_wbak, .lock_nw, .wt1
    );

    intel_80486dx #(.CX5X86(1'b1)) pipeline (
        .fetch_addr({fetch_word_addr, unused_fetch_low}),
        .cr2(unused_cr2), .idtr_base(unused_idtr_base), .idtr_limit(unused_idtr_limit),
        .ldtr(unused_ldtr), .ldtr_base(unused_ldtr_base), .ldtr_limit(unused_ldtr_limit),
        .tr(unused_tr), .tr_base(unused_tr_base), .tr_limit(unused_tr_limit),
        .io_valid(cpu_io_valid), .io_ready(cpu_io_ready), .io_rdata(cpu_io_rdata),
        .cx_ctl({flush_cache || flush_busy, lock_nw, cpuid_en, serialize, loop_en, btb_en, return_stack_en}),
        // ASSUMPTION D2: EDX after reset carries family 4 and DIR0, as CPUID does.
        .cx_signature({16'h0000, 8'h04, dir0}),
        .cx_line_valid, .cx_line(l1_line), .cx_flush_writeback, .cx_events(branch_events), .*
    );

    // A fault on either page must arrive before any part of the store.
    assign probe_split_store = cr0[31] && data_write && !data_probe && !split_store_checked &&
                               data_addr[11:2] == 10'h3ff && crosses_word;
    assign data_word_addr = data_addr[31:2] + 30'(second_word);
    assign lanes = ((8'd1 << data_size) - 8'd1) << data_addr[1:0];
    assign crosses_word = |lanes[7:4];
    assign store_words = {32'b0, data_wdata} << {data_addr[1:0], 3'b000};
    assign data_word_ready = rsp_ready && rsp_data_port;
    assign data_ready = data_word_ready && (rsp_fault || (!probe_split_store && (!crosses_word || second_word)));
    assign data_walk_fault = data_word_ready && rsp_fault;
    assign data_fault = data_walk_fault;
    assign data_fault_present = rsp_fault_present;
    assign fault_address = second_word ? {data_word_addr, 2'b0} : data_addr;
    assign fetch_fault = fetch_ready && rsp_fault;
    assign fetch_fault_present = rsp_fault_present;
    assign data_rdata = 32'((second_word ? {rsp_rdata, first_word} : {32'b0, rsp_rdata})
                      >> {data_addr[1:0], 3'b000});
    assign fetch_ready = rsp_ready && !rsp_data_port;
    assign fetch_rdata = rsp_rdata;
    // The line goes with a fetch only when the cache is answering that fetch.
    assign cx_line_valid = l1_line_valid && fetch_ready && !rsp_fault &&
                           physical_addr[11:2] == fetch_word_addr[11:2];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            second_word <= 1'b0;
            split_store_checked <= 1'b0;
            first_word <= '0;
            flush_n_seen <= 1'b1;
        end else begin
            flush_n_seen <= flush_n;
            if (data_word_ready) begin
                second_word <= !rsp_fault && crosses_word && !second_word;
                if (second_word || rsp_fault) split_store_checked <= probe_split_store && !rsp_fault;
                first_word <= rsp_rdata;
            end
        end
    end

    // The lock stays closed between the locked transfers, and opens after the
    // write or when a fault ends the instruction.
    assign mem_lock = mem_locked || lock_open;
    always_ff @(posedge clk) begin
        if (!rst_n || !(data_lock || walk_lock) || (data_lock && data_write && data_ready)) lock_open <= 1'b0;
        else if (mem_locked) lock_open <= 1'b1;
    end

    intel_80486dx_page_walk page_walk (
        .paging(cr0[31]), .write_protect(cr0[16]), .invalidate(invalidate_translation),
        .directory(cr3[31:12]),
        // No code fetch may come between a locked read and its write.
        .req_valid(data_valid || (fetch_valid && !data_lock)), .req_data(data_valid),
        .req_addr(data_valid ? data_word_addr : fetch_word_addr),
        .req_user(data_valid ? data_user : user_mode),
        .req_write(data_valid && data_write), .req_probe(data_valid && (data_probe || probe_split_store)),
        .req_be(data_valid ? (second_word ? lanes[7:4] : lanes[3:0]) : 4'b1111),
        .req_wdata(second_word ? store_words[63:32] : store_words[31:0]),
        .req_lock(data_valid && data_lock),
        .rsp_data(rsp_data_port), .*
    );

    // CR0.NW with CD clear selects write-back once CCR2.USE_WBAK is set.
    cyrix_cx5x86_l1 l1 (
        .clk, .rst_n,
        .cache_disable(cr0[30]), .write_back(use_wbak && cr0[29] && !cr0[30]), .write_through_1(wt1),
        .flush(flush_cache || (flush_n_seen && !flush_n)),
        .flush_writeback(cx_flush_writeback || (flush_n_seen && !flush_n)), .flush_busy,
        .snoop_valid, .snoop_addr, .snoop_invalidate, .snoop_done, .snoop_hitm(hitm),
        .req_valid(physical_valid), .req_data(physical_data), .req_addr(physical_addr),
        .req_write(physical_write), .req_be(physical_be), .req_wdata(physical_wdata), .req_lock(physical_lock),
        .rsp_ready(physical_ready), .rsp_data_port(physical_owner), .rsp_rdata(physical_rdata),
        .line_valid(l1_line_valid), .line(l1_line),
        .mem_valid, .mem_locked, .mem_fill_first, .mem_fill_follow, .mem_fill_last, .mem_copy_back,
        .mem_addr, .mem_write, .mem_be, .mem_wdata, .mem_ready, .mem_rdata, .mem_cacheable
    );
endmodule
