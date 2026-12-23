// Am5x86 cache controller: MESI write-back or 486 write-through operation,
// snoops, copy-back and write-back buffers, flush scan and TR3-TR5.
//
// The processor side handles one request at a time. Every array update is
// made in a clock without a snoop, so a snoop always sees a settled line, a
// line in the copy-back buffer, or no line.
module amd_am5x86_cache_controller (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         write_back,        // WB/WT# sampled by RESET
    input  logic         cache_disable,     // CR0.CD
    input  logic         no_write_through,  // CR0.NW
    input  logic         flush,             // FLUSH# in write-through mode

    // Accepted snoop. snoop_pending is high for the whole bus clock after
    // EADS#; snoop_valid marks its last core clock, when the array is read.
    input  logic         snoop_pending,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,
    input  logic         snoop_invalidate,
    output logic         hitm,

    input  logic         req_valid,
    output logic         req_ready,
    input  logic [31:2]  req_addr,
    input  logic         req_memory,
    input  logic         req_special,
    input  logic         req_locked,
    input  logic         req_walk,
    input  logic         req_pcd,
    input  logic         req_pwt,
    input  logic         req_write,
    input  logic [3:0]   req_be,
    input  logic [31:0]  req_wdata,
    output logic         rsp_valid,
    input  logic         rsp_ready,
    output logic [31:0]  rsp_data,

    // TR3-TR5. tr_valid is held until tr_ack; no request is pending then.
    input  logic         tr_valid,
    input  logic         tr_write,
    input  logic [2:0]   tr_index,
    input  logic [31:0]  tr_wdata,
    output logic         tr_ack,
    output logic [31:0]  tr_rdata,

    // Processor cycles and copy-backs.
    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic         mem_copy_back,
    output logic         mem_snooped,       // copy-back that a snoop waits for
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable,
    input  logic         mem_exclusive,     // WB/WT# at the first data edge
    input  logic         mem_awaiting,      // ADS# issued, no data edge yet

    // Snoop write-back.
    output logic         wb_valid,
    output logic         wb_last,
    output logic [31:2]  wb_addr,
    output logic [31:0]  wb_data,
    input  logic         wb_ready
);
    typedef enum logic [3:0] {
        IDLE, READ_FIRST, READ_REST, INSTALL, WRITE_BUS, STORE_HIT, COPY_BACK,
        SCAN, INVALIDATE, RESPOND
    } state_t;

    state_t state, after_copy;
    logic [31:2] address;
    logic [3:0] byte_enable;
    logic [31:0] write_data;
    logic update_line, allow_fill, discard_fill, force_shared, exclusive;
    logic invalidate_after;
    logic [1:0] beat, fill_word;
    logic [127:0] line_data;

    logic [127:0] copy_line, snoop_line;
    logic [31:4] copy_addr, wb_line_addr;
    logic copy_valid, copy_done;
    logic [1:0] wb_beat;
    logic [7:0] scan_set;

    logic snoop, snoop_seen, snoop_same_line, snoop_other_line, lookup, accept;
    logic [31:4] array_addr;
    logic array_hit, select_way, set_state, fill, store, array_flush;
    logic [1:0] array_way, way_select, victim_way, scan_way;
    logic [1:0] array_state, new_state;
    logic [31:12] array_tag;
    logic [127:0] array_line, array_fill_data;
    logic [7:0] set_states;
    logic [3:0] valid_ways, modified_ways;
    logic [31:0] array_word;
    logic [1:0] store_word;
    logic [3:0] store_be;
    logic [31:0] store_data;
    logic [2:0] replacement [256];
    logic touch;

    logic [127:0] test_fill, test_read;
    logic [31:0] tr4, tr5;
    logic [1:0] look_state;
    logic [7:0] look_states;
    logic tr_lookup;

    // CR0.NW disables snooping (19751C section 4.7.1).
    assign snoop = snoop_valid && !no_write_through;
    assign snoop_seen = (snoop_pending || snoop_valid) && !no_write_through;
    assign snoop_same_line = snoop_seen && snoop_addr == address[31:4];
    // Section 4.8.10: a snoop of another line between ADS# and the first
    // data edge, or on the last one, also keeps the new line out.
    assign snoop_other_line = snoop_seen && write_back &&
                              ((state == READ_FIRST && mem_awaiting) || state == INSTALL);
    assign lookup = rst_n && !snoop && !flush;
    assign req_ready = lookup && state == IDLE && !tr_valid;
    assign accept = req_valid && req_ready;
    assign rsp_valid = rst_n && state == RESPOND;
    assign tr_ack = lookup && state == IDLE && tr_valid;
    assign tr_lookup = tr_valid && tr_write && tr_index == 3'd5;

    always_comb begin
        if (snoop)
            array_addr = snoop_addr;
        else if (state == SCAN)
            array_addr = {20'b0, scan_set};
        else if (state != IDLE)
            array_addr = address[31:4];
        else if (tr_lookup)
            array_addr = {tr4[31:12], tr_wdata[11:4]};
        else
            array_addr = req_addr[31:4];
    end

    for (genvar way = 0; way < 4; way++) begin : gen_ways
        assign valid_ways[way] = set_states[2 * way +: 2] != amd_am5x86_pkg::INVALID;
        assign modified_ways[way] = set_states[2 * way +: 2] == amd_am5x86_pkg::MODIFIED;
    end

    // Pseudo-LRU of the 486 family (section 4.6): a free way first, then the
    // way that the three tree bits point to.
    always_comb begin
        victim_way = replacement[array_addr[11:4]][0] ?
                     {1'b1, replacement[array_addr[11:4]][2]} :
                     {1'b0, replacement[array_addr[11:4]][1]};
        scan_way = 2'd0;
        for (int way = 3; way >= 0; way--) begin
            if (!valid_ways[way])
                victim_way = 2'(way);
            if (modified_ways[way])
                scan_way = 2'(way);
        end
    end

    assign select_way = !snoop && (state == SCAN || (state == IDLE && tr_lookup));
    assign way_select = state == SCAN ? scan_way :
                        state == IDLE && tr_lookup ? tr_wdata[3:2] : victim_way;
    assign array_word = array_line[{req_addr[3:2], 5'b0} +: 32];

    // Array command for this clock.
    always_comb begin
        set_state = 1'b0;
        fill = 1'b0;
        store = 1'b0;
        touch = 1'b0;
        new_state = amd_am5x86_pkg::INVALID;
        array_fill_data = line_data;
        store_word = address[3:2];
        store_be = byte_enable;
        store_data = write_data;
        array_flush = flush;
        if (snoop) begin
            // Section 4.8.2, Figure 2. In write-through mode INV is ignored.
            set_state = rst_n && array_hit;
            new_state = write_back && !snoop_invalidate ? amd_am5x86_pkg::SHARED : amd_am5x86_pkg::INVALID;
        end else if (lookup) case (state)
            IDLE: begin
                store_word = req_addr[3:2];
                store_be = req_be;
                store_data = req_wdata;
                if (tr_ack && tr_lookup) begin
                    if (tr_wdata[1:0] == 2'b01) begin
                        fill = 1'b1;
                        touch = 1'b1;
                        array_fill_data = test_fill;
                        new_state = write_back ? tr_wdata[18:17] :
                                    tr4[10] ? amd_am5x86_pkg::SHARED : amd_am5x86_pkg::INVALID;
                    end
                    array_flush = tr_wdata[1:0] == 2'b11;
                end else if (accept && req_memory && array_hit) begin
                    if (req_locked && write_back) begin
                        // Section 4.10.1: a locked access removes the line.
                        set_state = 1'b1;
                    end else if (!req_write) begin
                        touch = !req_locked;
                    end else if (array_state != amd_am5x86_pkg::SHARED) begin
                        store = 1'b1;
                        touch = 1'b1;
                        new_state = amd_am5x86_pkg::MODIFIED;
                    end
                end
            end
            INSTALL: if (!discard_fill && !snoop_same_line && !snoop_other_line) begin
                fill = 1'b1;
                touch = 1'b1;
                new_state = exclusive ? amd_am5x86_pkg::EXCLUSIVE : amd_am5x86_pkg::SHARED;
            end
            STORE_HIT: if (array_hit) begin
                store = 1'b1;
                touch = 1'b1;
                new_state = array_state;
            end
            SCAN: if (|modified_ways)
                set_state = 1'b1;
            INVALIDATE:
                array_flush = 1'b1;
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n || array_flush) begin
            for (int set = 0; set < 256; set++)
                replacement[set] <= '0;
        end else if (touch) begin
            replacement[array_addr[11:4]][0] <= !array_way[1];
            if (array_way[1])
                replacement[array_addr[11:4]][2] <= !array_way[0];
            else
                replacement[array_addr[11:4]][1] <= !array_way[0];
        end
    end

    amd_am5x86_cache cache (
        .clk(clk), .rst_n(rst_n), .addr(array_addr), .select_way(select_way),
        .way_i(way_select), .hit(array_hit), .way_o(array_way), .state_o(array_state),
        .tag_o(array_tag), .line_o(array_line), .set_states(set_states),
        .flush(array_flush), .set_state(set_state), .new_state(new_state), .fill(fill),
        .store(store), .store_word(store_word), .store_be(store_be),
        .store_data(store_data), .fill_data(array_fill_data)
    );

    // Bus requests. A copy-back is a four-doubleword write from offset 0.
    assign fill_word = address[3:2] ^ beat;
    assign mem_copy_back = state == COPY_BACK;
    assign mem_valid = rst_n && (state == READ_FIRST || state == READ_REST ||
                                 state == WRITE_BUS || state == COPY_BACK);
    assign mem_fill_first = state == READ_FIRST && allow_fill;
    assign mem_fill_follow = state == READ_REST || state == COPY_BACK;
    assign mem_fill_last = mem_fill_follow && beat == 2'd3;
    assign mem_addr = state == COPY_BACK ? {copy_addr, beat} :
                      state == READ_REST ? {address[31:4], fill_word} : address;
    assign mem_write = state == WRITE_BUS || state == COPY_BACK;
    assign mem_be = mem_fill_follow ? 4'b1111 : byte_enable;
    assign mem_wdata = state == COPY_BACK ? copy_line[{beat, 5'b0} +: 32] : write_data;
    assign copy_done = state == COPY_BACK && mem_ready && beat == 2'd3;

    // Snoop result. HITM# stays active until the last data edge of the
    // write-back, or of the copy-back that already holds the line.
    assign wb_last = wb_beat == 2'd3;
    assign wb_addr = {wb_line_addr, wb_beat};
    assign wb_data = snoop_line[{wb_beat, 5'b0} +: 32];
    assign hitm = wb_valid || mem_snooped;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wb_valid <= 1'b0;
            wb_beat <= '0;
            wb_line_addr <= '0;
            snoop_line <= '0;
            mem_snooped <= 1'b0;
        end else begin
            if (wb_valid && wb_ready) begin
                wb_beat <= wb_beat + 2'd1;
                if (wb_last)
                    wb_valid <= 1'b0;
            end
            if (copy_done)
                mem_snooped <= 1'b0;
            if (snoop && write_back) begin
                if (array_hit && array_state == amd_am5x86_pkg::MODIFIED) begin
                    wb_valid <= 1'b1;
                    wb_beat <= '0;
                    wb_line_addr <= snoop_addr;
                    snoop_line <= array_line;
                end else if (copy_valid && !copy_done && copy_addr == snoop_addr) begin
                    mem_snooped <= 1'b1;
                end
            end
        end
    end

    // Cache test registers (section 8). TR5 bit 19 only selects the view of
    // the latest look-up in TR4: tag, or the MESI states (section 8.3.1 step
    // 3). TR5 bits 19-17 exist in write-back mode only.
    always_comb begin
        case (tr_index)
            3'd3: tr_rdata = test_read[{tr5[3:2], 5'b0} +: 32];
            3'd4: tr_rdata = tr5[19] ? {1'b0, look_state, 1'b0, look_states, 9'b0, tr4[10:0]} : tr4;
            default: tr_rdata = tr5;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            test_fill <= '0;
            test_read <= '0;
            tr4 <= '0;
            tr5 <= '0;
            look_state <= amd_am5x86_pkg::INVALID;
            look_states <= '0;
        end else if (tr_ack && tr_write) begin
            case (tr_index)
                3'd3: test_fill[{tr5[3:2], 5'b0} +: 32] <= tr_wdata;
                3'd4: tr4 <= tr_wdata;
                default: begin
                    tr5 <= tr_wdata & (write_back ? 32'h000E_0FFF : 32'h0000_0FFF);
                    if (tr_wdata[1:0] == 2'b10) begin
                        test_read <= array_line;
                        // ASSUMPTION: A12. LRU bit order.
                        tr4 <= {array_tag, 1'b0, array_state != amd_am5x86_pkg::INVALID,
                                replacement[array_addr[11:4]], valid_ways, 3'b0};
                        look_state <= array_state;
                        look_states <= set_states;
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            after_copy <= IDLE;
            address <= '0;
            byte_enable <= '0;
            write_data <= '0;
            update_line <= 1'b0;
            allow_fill <= 1'b0;
            discard_fill <= 1'b0;
            force_shared <= 1'b0;
            exclusive <= 1'b0;
            invalidate_after <= 1'b0;
            beat <= '0;
            line_data <= '0;
            copy_line <= '0;
            copy_addr <= '0;
            copy_valid <= 1'b0;
            scan_set <= '0;
            rsp_data <= '0;
        end else begin
            case (state)
                IDLE: if (accept) begin
                    address <= req_addr;
                    byte_enable <= req_be;
                    write_data <= req_wdata;
                    allow_fill <= req_memory && !req_write && !req_locked && !req_pcd &&
                                  !cache_disable && !(write_back && req_walk);
                    force_shared <= req_pwt;
                    discard_fill <= 1'b0;
                    beat <= '0;
                    scan_set <= '0;
                    rsp_data <= '0;
                    // Special cycles: byte lane 3 announces a write-back,
                    // lane 1 a flush (section 4.9, Tables 7 and 8).
                    invalidate_after <= req_special && req_be[1];
                    update_line <= req_memory && array_hit && !(req_locked && write_back);

                    if (req_special && req_be[3] && write_back) begin
                        state <= SCAN;
                    end else if (req_memory && array_hit && req_locked && write_back &&
                                 array_state == amd_am5x86_pkg::MODIFIED) begin
                        copy_line <= array_line;
                        copy_addr <= req_addr[31:4];
                        copy_valid <= 1'b1;
                        after_copy <= req_write ? WRITE_BUS : READ_FIRST;
                        state <= COPY_BACK;
                    end else if (req_write) begin
                        if (store)
                            state <= RESPOND;
                        else if (req_memory && array_hit && no_write_through)
                            state <= STORE_HIT;
                        else
                            state <= WRITE_BUS;
                    end else if (req_memory && array_hit && !req_locked) begin
                        rsp_data <= array_word;
                        state <= RESPOND;
                    end else begin
                        state <= READ_FIRST;
                    end
                end

                READ_FIRST: begin
                    if (flush || snoop_same_line || snoop_other_line)
                        discard_fill <= 1'b1;
                    if (mem_ready) begin
                        rsp_data <= mem_rdata;
                        exclusive <= write_back && mem_exclusive && !force_shared;
                        if (allow_fill && mem_cacheable) begin
                            line_data[{address[3:2], 5'b0} +: 32] <= mem_rdata;
                            beat <= 2'd1;
                            state <= READ_REST;
                        end else begin
                            state <= RESPOND;
                        end
                    end
                end

                READ_REST: begin
                    if (flush || snoop_same_line)
                        discard_fill <= 1'b1;
                    if (mem_ready) begin
                        line_data[{fill_word, 5'b0} +: 32] <= mem_rdata;
                        beat <= beat + 2'd1;
                        if (beat == 2'd3)
                            state <= mem_cacheable ? INSTALL : RESPOND;
                    end
                end

                INSTALL: begin
                    if (flush || snoop_same_line || snoop_other_line)
                        discard_fill <= 1'b1;
                    if (lookup) begin
                        state <= RESPOND;
                        if (fill && array_state == amd_am5x86_pkg::MODIFIED) begin
                            // The displaced line follows the fill.
                            copy_line <= array_line;
                            copy_addr <= {array_tag, address[11:4]};
                            copy_valid <= 1'b1;
                            beat <= '0;
                            after_copy <= RESPOND;
                            state <= COPY_BACK;
                        end
                    end
                end

                WRITE_BUS: if (mem_ready)
                    state <= update_line ? STORE_HIT :
                             invalidate_after ? INVALIDATE : RESPOND;

                STORE_HIT: if (lookup || flush)
                    state <= RESPOND;

                COPY_BACK: if (mem_ready) begin
                    beat <= beat + 2'd1;
                    if (beat == 2'd3) begin
                        copy_valid <= 1'b0;
                        state <= after_copy;
                    end
                end

                // Copy back every modified line. Each set is examined until
                // no way in it is modified.
                SCAN: if (lookup) begin
                    if (|modified_ways) begin
                        copy_line <= array_line;
                        copy_addr <= {array_tag, scan_set};
                        copy_valid <= 1'b1;
                        beat <= '0;
                        after_copy <= SCAN;
                        state <= COPY_BACK;
                    end else begin
                        scan_set <= scan_set + 8'd1;
                        if (scan_set == 8'd255)
                            state <= WRITE_BUS;
                    end
                end

                // ASSUMPTION: A15. The array is discarded after the bus cycle.
                INVALIDATE: if (lookup)
                    state <= RESPOND;

                RESPOND: if (rsp_ready)
                    state <= IDLE;

                default: state <= IDLE;
            endcase
        end
    end
`ifdef FORMAL_CONTROLLER
    logic past_valid = 1'b0;
    logic previous_reset, previous_mem_stall, previous_wb_stall, previous_rsp_stall;
    logic previous_write, previous_dirty_snoop, previous_snoop;
    logic [31:2] previous_addr, previous_wb_addr;
    logic [3:0] previous_be;
    logic [31:0] previous_wdata, previous_wb_data, previous_rsp_data;
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        previous_reset <= !rst_n;
        previous_mem_stall <= rst_n && mem_valid && !mem_ready;
        previous_wb_stall <= rst_n && wb_valid && !wb_ready;
        previous_rsp_stall <= rst_n && rsp_valid && !rsp_ready;
        previous_dirty_snoop <= rst_n && snoop && write_back && array_hit &&
                                array_state == amd_am5x86_pkg::MODIFIED;
        previous_snoop <= rst_n && snoop;
        previous_write <= mem_write;
        previous_addr <= mem_addr;
        previous_be <= mem_be;
        previous_wdata <= mem_wdata;
        previous_wb_addr <= wb_addr;
        previous_wb_data <= wb_data;
        previous_rsp_data <= rsp_data;
    end

    always_comb begin
        if (!past_valid)
            assume (!rst_n);
        // The pin unit accepts no snoop while HITM# is active, and issues
        // ready only to a valid request.
        assume (!(snoop_valid && hitm));
        assume (!mem_ready || mem_valid);
        assume (!wb_ready || wb_valid);
        assume (!flush || !write_back);
        assume (!snoop_valid || snoop_pending);
        if (past_valid && rst_n) begin
        assert (!(req_ready && (mem_valid || rsp_valid)));
        assert (!(mem_valid && rsp_valid));
        // A snoop owns the array: no processor-side command in that clock.
        assert (!snoop || (!fill && !store && !req_ready && !tr_ack));
        assert (!(wb_valid && mem_snooped));
        assert (copy_valid == (state == COPY_BACK));
        end
        if (past_valid && rst_n && previous_reset)
            assert (!mem_valid && !rsp_valid && !hitm);
        if (past_valid && rst_n && previous_dirty_snoop)
            assert (hitm && wb_valid);
        if (past_valid && rst_n && hitm && !previous_snoop)
            assert (previous_wb_stall || previous_mem_stall || wb_valid || mem_snooped);
        if (past_valid && rst_n && previous_mem_stall)
            assert (mem_valid && mem_addr == previous_addr && mem_be == previous_be
                    && mem_write == previous_write && mem_wdata == previous_wdata);
        if (past_valid && rst_n && previous_wb_stall)
            assert (wb_valid && wb_addr == previous_wb_addr && wb_data == previous_wb_data);
        if (past_valid && rst_n && previous_rsp_stall)
            assert (rsp_valid && rsp_data == previous_rsp_data);
    end
`endif
endmodule
