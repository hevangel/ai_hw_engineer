// Cyrix 5x86 unified cache: 16 KB, four ways, 256 sets of 16-byte lines, one
// valid bit per line and one dirty bit per doubleword (Cyrix 94220-00). It
// writes through, or writes back when `write_back` is set.
//
// Locked accesses always use the bus and are not cached. ASSUMPTION L1: a dirty line
// is copied out before a locked read of it. The 5x86 data sheet (94220-00) only names
// the LOCK# pin; the 6x86 data book says that locked cycles are not cacheable.
//
// A snoop is also answered while a transfer waits for mem_ready, because the snooping
// master can own the bus. If the snooped line is dirty, its copy-back replaces the
// waiting transfer, which then starts again.
module cyrix_cx5x86_l1 #(
    parameter int SET_BITS = 8               // 256 sets; formal checks use fewer
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         cache_disable,      // CR0.CD: no new lines
    input  logic         write_back,         // CCR2.USE_WBAK with CR0.NW
    input  logic         write_through_1,    // CCR2.WT1: 640K-1M writes through
    input  logic         flush,              // one pulse
    input  logic         flush_writeback,    // with flush: copy dirty data first
    output logic         flush_busy,

    input  logic         snoop_valid,        // held until snoop_done
    input  logic [31:4]  snoop_addr,
    input  logic         snoop_invalidate,
    output logic         snoop_done,
    output logic         snoop_hitm,         // the snooped line was dirty

    input  logic         req_valid,
    input  logic         req_data,
    input  logic [31:2]  req_addr,
    input  logic         req_write,
    input  logic [3:0]   req_be,
    input  logic [31:0]  req_wdata,
    input  logic         req_lock,
    output logic         rsp_ready,
    output logic         rsp_data_port,
    output logic [31:0]  rsp_rdata,
    output logic         line_valid,         // an instruction hit, whole line
    output logic [127:0] line,

    output logic         mem_valid,
    output logic         mem_locked,         // this transfer belongs to a locked sequence
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic         mem_copy_back,      // this write is dirty data leaving
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable
);
    typedef enum logic [2:0] {
        IDLE, READ_FIRST, READ_REST, EVICT, INSTALL, WRITE_BUS, RESPOND, COPY_BACK
    } state_t;
    state_t state, resume;

    localparam int SETS = 1 << SET_BITS;
    localparam int LINES = 4 * SETS;
    localparam int LINE_BITS = SET_BITS + 2;
    localparam int TAG_BITS = 28 - SET_BITS;

    logic [LINES-1:0] valid;
    logic [3:0] dirty [LINES];
    logic [TAG_BITS-1:0] tags [LINES];
    logic [127:0] data [LINES];
    logic [2:0] plru [SETS];

    logic [31:2] address;
    logic [31:0] write_data, critical_data;
    logic [3:0] byte_enable;
    logic owner, fill_enabled, discard_fill, locked;
    logic [1:0] beat, fill_word, victim_way;
    logic [127:0] line_data;

    // Copy-back bookkeeping for snoops and whole-cache write-back.
    logic flushing, copy_for_snoop, pending_flush, pending_writeback;
    logic [LINE_BITS:0] scan;
    logic [LINE_BITS-1:0] copy_line;
    logic [3:0] copy_mask;

    logic lookup, immediate_hit, hit, snoop_hit, store_back, snoop_now, device_window, waiting, clean_first;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:2] array_addr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [SET_BITS-1:0] set_index;
    logic [1:0] hit_way, victim;
    logic [LINE_BITS-1:0] hit_line, victim_line;
    logic [1:0] word;

    // Three or more dirty doublewords go out as the whole line.
    function automatic logic [3:0] burst(input logic [3:0] mask);
        burst = 3'(mask[0]) + 3'(mask[1]) + 3'(mask[2]) + 3'(mask[3]) >= 3'd3 ? 4'b1111 : mask;
    endfunction
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [1:0] first_of(input logic [3:0] mask);
        first_of = mask[0] ? 2'd0 : mask[1] ? 2'd1 : mask[2] ? 2'd2 : 2'd3;
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    assign waiting = (state == READ_FIRST || state == READ_REST || state == WRITE_BUS || state == EVICT ||
                      (state == COPY_BACK && !copy_for_snoop)) && !mem_ready;
    assign snoop_now = snoop_valid && (state == IDLE || waiting);
    assign array_addr = snoop_now ? {snoop_addr, 2'b00} : state == IDLE ? req_addr : address;
    assign set_index = array_addr[4+SET_BITS-1:4];

    always_comb begin
        hit = 1'b0;
        hit_way = '0;
        for (int way = 0; way < 4; way++)
            if (valid[{set_index, 2'(way)}] && tags[{set_index, 2'(way)}] == array_addr[31:32-TAG_BITS]) begin
                hit = 1'b1;
                hit_way = 2'(way);
            end
        if (!valid[{set_index, 2'd0}]) victim = 2'd0;
        else if (!valid[{set_index, 2'd1}]) victim = 2'd1;
        else if (!valid[{set_index, 2'd2}]) victim = 2'd2;
        else if (!valid[{set_index, 2'd3}]) victim = 2'd3;
        else if (plru[set_index][0]) victim = {1'b1, plru[set_index][2]};
        else victim = {1'b0, plru[set_index][1]};
    end
    assign hit_line = {set_index, hit_way};
    assign victim_line = {set_index, victim_way};
    assign snoop_hit = snoop_now && hit;

    assign device_window = array_addr[31:20] == 12'h000 && array_addr[19:16] >= 4'ha;
    assign lookup = rst_n && state == IDLE && req_valid && !snoop_valid && !flush && !pending_flush;
    // A write-back hit finishes in the cache.
    assign store_back = write_back && !(write_through_1 && device_window) && !req_lock;
    assign immediate_hit = lookup && hit && (req_write ? store_back : !req_lock);
    assign clean_first = lookup && hit && req_lock && !req_write && |dirty[hit_line];
    assign rsp_ready = immediate_hit || (rst_n && state == RESPOND);
    assign rsp_data_port = state == RESPOND ? owner : req_data;
    assign rsp_rdata = state == RESPOND ? critical_data : data[hit_line][{req_addr[3:2], 5'b0} +: 32];
    assign line_valid = immediate_hit && !req_data && !req_write;
    assign line = data[hit_line];

    assign snoop_hitm = (snoop_hit && |dirty[hit_line]) || (state == COPY_BACK && copy_for_snoop);
    assign snoop_done = (snoop_hit && !(|dirty[hit_line])) || (snoop_now && !hit) ||
                        (state == COPY_BACK && copy_for_snoop && mem_ready && (copy_mask & (copy_mask - 4'd1)) == 0);

    assign word = first_of(copy_mask);
    assign fill_word = address[3:2] ^ beat;
    assign mem_valid = rst_n && (state == READ_FIRST || state == READ_REST || state == WRITE_BUS ||
                                 state == EVICT || state == COPY_BACK);
    assign mem_locked = locked && (state == READ_FIRST || state == WRITE_BUS);
    assign mem_fill_first = state == READ_FIRST && fill_enabled;
    assign mem_fill_follow = state == READ_REST;
    assign mem_fill_last = mem_fill_follow && beat == 2'd3;
    assign mem_copy_back = state == EVICT || state == COPY_BACK;
    assign mem_write = state == WRITE_BUS || mem_copy_back;
    assign mem_addr = mem_copy_back ? {tags[copy_line], copy_line[LINE_BITS-1:2], word} :
                      mem_fill_follow ? {address[31:4], fill_word} : address;
    assign mem_be = mem_fill_follow || mem_copy_back ? 4'b1111 : byte_enable;
    assign mem_wdata = mem_copy_back ? data[copy_line][{word, 5'b0} +: 32] : write_data;
    assign flush_busy = pending_flush || flushing;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            resume <= IDLE;
            locked <= 1'b0;
            valid <= '0;
            address <= '0;
            write_data <= '0;
            critical_data <= '0;
            byte_enable <= '0;
            owner <= 1'b0;
            fill_enabled <= 1'b0;
            discard_fill <= 1'b0;
            beat <= '0;
            victim_way <= '0;
            line_data <= '0;
            flushing <= 1'b0;
            copy_for_snoop <= 1'b0;
            pending_flush <= 1'b0;
            pending_writeback <= 1'b0;
            scan <= '0;
            copy_line <= '0;
            copy_mask <= '0;
            for (int i = 0; i < SETS; i++) plru[i] <= '0;
            for (int i = 0; i < LINES; i++) dirty[i] <= '0;
        end else begin
            if (flush) begin
                pending_flush <= 1'b1;
                pending_writeback <= pending_writeback || flush_writeback;
                discard_fill <= 1'b1;
            end
            // A snoop of the line being filled must not leave a stale copy.
            if (snoop_valid && (state == READ_FIRST || state == READ_REST || state == INSTALL ||
                                state == EVICT) && snoop_addr == address[31:4])
                discard_fill <= 1'b1;

            if (snoop_hit && !(|dirty[hit_line]) && snoop_invalidate) valid[hit_line] <= 1'b0;

            if ((immediate_hit || (lookup && hit))) begin
                plru[set_index][0] <= !hit_way[1];
                if (hit_way[1]) plru[set_index][2] <= !hit_way[0];
                else plru[set_index][1] <= !hit_way[0];
            end
            // A write-back hit makes the line dirty. A write that uses the bus changes
            // the line only when memory changes, so no snoop can see it too early.
            if (immediate_hit && req_write) begin
                for (int lane = 0; lane < 4; lane++)
                    if (req_be[lane])
                        data[hit_line][{req_addr[3:2], 2'(lane), 3'b0} +: 8] <= req_wdata[8*lane +: 8];
                dirty[hit_line][req_addr[3:2]] <= 1'b1;
            end
            if (state == WRITE_BUS && mem_ready && hit)
                for (int lane = 0; lane < 4; lane++)
                    if (byte_enable[lane])
                        data[hit_line][{address[3:2], 2'(lane), 3'b0} +: 8] <= write_data[8*lane +: 8];

            case (state)
                IDLE: begin
                    if (clean_first) begin
                        copy_line <= hit_line;
                        copy_mask <= burst(dirty[hit_line]);
                        copy_for_snoop <= 1'b0;
                        resume <= IDLE;
                        state <= COPY_BACK;
                    end else if ((pending_flush || flushing) && !snoop_valid) begin
                        if (!flushing) begin
                            flushing <= 1'b1;
                            pending_flush <= 1'b0;
                            scan <= '0;
                        end else if (scan[LINE_BITS] || !pending_writeback) begin
                            valid <= '0;
                            for (int i = 0; i < LINES; i++) dirty[i] <= '0;
                            flushing <= 1'b0;
                            pending_writeback <= 1'b0;
                        end else if (valid[scan[LINE_BITS-1:0]] && |dirty[scan[LINE_BITS-1:0]]) begin
                            copy_line <= scan[LINE_BITS-1:0];
                            copy_mask <= burst(dirty[scan[LINE_BITS-1:0]]);
                            copy_for_snoop <= 1'b0;
                            resume <= IDLE;
                            state <= COPY_BACK;
                        end else scan <= scan + 1'b1;
                    end else if (lookup && !immediate_hit) begin
                        address <= req_addr;
                        write_data <= req_wdata;
                        byte_enable <= req_be;
                        owner <= req_data;
                        fill_enabled <= !cache_disable && !req_lock;
                        locked <= req_lock;
                        discard_fill <= 1'b0;
                        beat <= '0;
                        state <= req_write ? WRITE_BUS : READ_FIRST;
                    end
                end
                READ_FIRST: if (mem_ready) begin
                    critical_data <= mem_rdata;
                    if (fill_enabled && mem_cacheable) begin
                        line_data[32*address[3:2] +: 32] <= mem_rdata;
                        beat <= 2'd1;
                        state <= READ_REST;
                    end else state <= RESPOND;
                end
                READ_REST: if (mem_ready) begin
                    line_data[32*fill_word +: 32] <= mem_rdata;
                    if (beat == 2'd3) begin
                        if (!mem_cacheable || discard_fill || flush) state <= RESPOND;
                        else begin
                            // Choose the line to replace; copy its dirty data out first.
                            victim_way <= victim;
                            copy_line <= {set_index, victim};
                            copy_mask <= burst(dirty[{set_index, victim}]);
                            state <= valid[{set_index, victim}] && |dirty[{set_index, victim}]
                                     ? EVICT : INSTALL;
                        end
                    end else beat <= beat + 1'b1;
                end
                EVICT: if (mem_ready) begin
                    copy_mask[word] <= 1'b0;
                    if ((copy_mask & (copy_mask - 4'd1)) == 0) begin
                        dirty[copy_line] <= '0;
                        state <= INSTALL;
                    end
                end
                INSTALL: begin
                    if (!discard_fill && !flush && !cache_disable) begin
                        valid[victim_line] <= 1'b1;
                        dirty[victim_line] <= '0;
                        tags[victim_line] <= address[31:32-TAG_BITS];
                        data[victim_line] <= line_data;
                        plru[set_index][0] <= !victim_way[1];
                        if (victim_way[1]) plru[set_index][2] <= !victim_way[0];
                        else plru[set_index][1] <= !victim_way[0];
                    end
                    state <= RESPOND;
                end
                WRITE_BUS: if (mem_ready) state <= RESPOND;
                RESPOND: state <= IDLE;
                COPY_BACK: if (mem_ready) begin
                    copy_mask[word] <= 1'b0;
                    if ((copy_mask & (copy_mask - 4'd1)) == 0) begin
                        dirty[copy_line] <= '0;
                        if (copy_for_snoop && snoop_invalidate) valid[copy_line] <= 1'b0;
                        copy_for_snoop <= 1'b0;
                        state <= resume;
                        // An eviction that was interrupted starts again. Its line may be clean now.
                        if (resume == EVICT) begin
                            copy_line <= victim_line;
                            copy_mask <= burst(dirty[victim_line]);
                            if (copy_line == victim_line || !(|dirty[victim_line])) state <= INSTALL;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
            if (snoop_hit && |dirty[hit_line]) begin
                copy_line <= hit_line;
                copy_mask <= burst(dirty[hit_line]);
                copy_for_snoop <= 1'b1;
                // A flush finds its line again in the scan.
                resume <= state == COPY_BACK ? IDLE : state;
                state <= COPY_BACK;
            end
        end
    end
endmodule
