// Pipelined i486DX with one unified L1 and a word-transaction memory port.
//
// mem_lock is the LOCK# pin, active high (Intel 240440-002 §6.3.2 and §7.2.6). It
// rises with mem_valid of the first locked read and falls after the last locked
// write. No other master may be given the bus while it is high. A master that has
// the bus already finishes first, and the system withholds mem_ready until then.
module intel_80486dx_cached #(
    parameter logic [7:0] STEPPING = 8'h00
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         flush_l1,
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
    output logic [31:0]  eip,
    output logic [15:0]  cs,
    output logic [31:0]  eflags,
    output logic [31:0]  cr0,
    output logic [255:0] registers
);
    logic fetch_valid, fetch_ready, data_valid, data_write, data_ready, user_mode;
    logic fetch_fault, fetch_fault_present, data_fault, data_probe, data_user, rsp_fault, invalidate_translation, flush_cache;
    logic rsp_fault_present, data_fault_present, data_walk_fault;
    logic data_lock, physical_lock, walk_lock, mem_locked, lock_open;
    logic [31:0] fault_address;
    logic [31:0] unused_cr2;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] cr3;
    logic [31:0] unused_idtr_base;
    logic [15:0] unused_idtr_limit;
    logic [15:0] unused_ldtr, unused_tr;
    logic [31:0] unused_ldtr_base, unused_ldtr_limit, unused_tr_base, unused_tr_limit;
    /* verilator lint_on UNUSEDSIGNAL */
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

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx #(.STEPPING(STEPPING)) pipeline (
        .fetch_addr({fetch_word_addr, unused_fetch_low}),
        .cr2(unused_cr2), .idtr_base(unused_idtr_base), .idtr_limit(unused_idtr_limit),
        .ldtr(unused_ldtr), .ldtr_base(unused_ldtr_base), .ldtr_limit(unused_ldtr_limit),
        .tr(unused_tr), .tr_base(unused_tr_base), .tr_limit(unused_tr_limit),
        .cx_ctl('0), .cx_signature('0), .cx_line_valid(1'b0), .cx_line('0),
        .cx_flush_writeback(), .cx_events(), .*
    );
    /* verilator lint_on PINCONNECTEMPTY */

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

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            second_word <= 1'b0;
            split_store_checked <= 1'b0;
            first_word <= '0;
        end else if (data_word_ready) begin
            second_word <= !rsp_fault && crosses_word && !second_word;
            if (second_word || rsp_fault) split_store_checked <= probe_split_store && !rsp_fault;
            first_word <= rsp_rdata;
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
        .req_lock(data_valid && data_lock), .rsp_data(rsp_data_port), .*
    );

    intel_80486dx_l1 l1 (
        .flush_l1(flush_l1 || flush_cache),
        .cache_disable(cr0[30]), .no_write_through(cr0[29]),
        .req_valid(physical_valid), .req_data(physical_data), .req_addr(physical_addr),
        .req_write(physical_write), .req_be(physical_be), .req_wdata(physical_wdata), .req_lock(physical_lock),
        .rsp_ready(physical_ready), .rsp_data_port(physical_owner), .rsp_rdata(physical_rdata), .*
    );
endmodule
