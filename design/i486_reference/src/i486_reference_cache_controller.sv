module i486_reference_cache_controller (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         cache_disable,
    input  logic         no_write_through,
    input  logic         flush,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,

    input  logic         req_valid,
    output logic         req_ready,
    input  logic [31:2]  req_addr,
    input  logic         req_memory,
    input  logic         req_locked,
    input  logic         req_pcd,
    input  logic         req_write,
    input  logic [3:0]   req_be,
    input  logic [31:0]  req_wdata,
    output logic         rsp_valid,
    input  logic         rsp_ready,
    output logic [31:0]  rsp_data,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable
);
    typedef enum logic [2:0] {
        IDLE, READ_FIRST, READ_REST, INSTALL, WRITE_BUS, STORE_HIT, RESPOND
    } state_t;

    state_t state;
    logic [31:2] address;
    logic [3:0] byte_enable;
    logic [31:0] write_data;
    logic cache_store_pending, allow_fill, discard_fill;
    logic [1:0] beat, fill_word;
    logic [127:0] line_data;

    logic snoop, snoop_same_line;
    logic [31:2] array_addr;
    logic array_hit, array_fill, array_store;
    logic [31:0] array_data;
    logic [1:0] hit_way, victim_way, used_way;
    logic [3:0] valid_ways;
    logic [6:0] set_index;
    logic [2:0] replacement [128];

    assign snoop = snoop_valid && !no_write_through;
    assign snoop_same_line = snoop && snoop_addr == address[31:4];
    assign req_ready = rst_n && state == IDLE && !snoop && !flush;
    assign rsp_valid = rst_n && state == RESPOND;
    assign array_addr = snoop ? {snoop_addr, 2'b00} : state == IDLE ? req_addr : address;
    assign set_index = array_addr[10:4];

    assign mem_valid = rst_n && (state == READ_FIRST || state == READ_REST || state == WRITE_BUS);
    assign mem_fill_first = state == READ_FIRST && allow_fill;
    assign mem_fill_follow = state == READ_REST;
    assign mem_fill_last = mem_fill_follow && beat == 2'd3;
    assign fill_word = address[3:2] ^ beat;
    assign mem_addr = state == READ_REST ? {address[31:4], fill_word} : address;
    assign mem_write = state == WRITE_BUS;
    assign mem_be = state == READ_REST ? 4'b1111 : byte_enable;
    assign mem_wdata = write_data;

    assign array_fill = rst_n && state == INSTALL && !snoop && !flush && !discard_fill;
    assign array_store = rst_n && state == STORE_HIT && !snoop && !flush;
    assign used_way = array_fill ? victim_way : hit_way;

    // Intel 240440-002 Figure 5.2. Each tree bit points to the less recent branch.
    always_comb begin
        if (!valid_ways[0])
            victim_way = 2'd0;
        else if (!valid_ways[1])
            victim_way = 2'd1;
        else if (!valid_ways[2])
            victim_way = 2'd2;
        else if (!valid_ways[3])
            victim_way = 2'd3;
        else if (replacement[set_index][0])
            victim_way = {1'b1, replacement[set_index][2]};
        else
            victim_way = {1'b0, replacement[set_index][1]};
    end

    always_ff @(posedge clk) begin
        if (!rst_n || flush) begin
            for (int set = 0; set < 128; set++)
                replacement[set] <= '0;
        end else if (array_fill || (array_store && array_hit)
                     || (req_valid && req_ready && req_memory && array_hit &&
                         !req_write && !req_locked)) begin
            replacement[set_index][0] <= !used_way[1];
            if (used_way[1])
                replacement[set_index][2] <= !used_way[0];
            else
                replacement[set_index][1] <= !used_way[0];
        end
    end

    i486_reference_cache cache (
        .clk(clk), .rst_n(rst_n), .addr(array_addr), .hit(array_hit),
        .hit_way(hit_way), .valid_ways(valid_ways), .read_data(array_data),
        .flush(flush), .invalidate(snoop), .fill(array_fill), .fill_way(victim_way),
        .fill_data(line_data), .store(array_store), .store_be(byte_enable),
        .store_data(write_data)
    );

    // ASSUMPTION: The bus side returns one completed word and the sampled KEN.
    // The requester observes writes in order and takes the response after the fill drains.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            address <= '0;
            byte_enable <= '0;
            write_data <= '0;
            cache_store_pending <= 1'b0;
            allow_fill <= 1'b0;
            discard_fill <= 1'b0;
            beat <= '0;
            line_data <= '0;
            rsp_data <= '0;
        end else begin
            case (state)
                IDLE: if (req_valid && req_ready) begin
                    address <= req_addr;
                    byte_enable <= req_be;
                    write_data <= req_wdata;
                    cache_store_pending <= req_memory && array_hit;
                    allow_fill <= req_memory && !req_locked && !req_pcd && !cache_disable;
                    discard_fill <= 1'b0;
                    rsp_data <= '0;

                    if (req_write) begin
                        if (req_memory && array_hit && no_write_through)
                            state <= STORE_HIT;
                        else
                            state <= WRITE_BUS;
                    end else if (req_memory && !req_locked && array_hit) begin
                        rsp_data <= array_data;
                        state <= RESPOND;
                    end else begin
                        state <= READ_FIRST;
                    end
                end

                READ_FIRST: begin
                    // The first word can take several bus cycles (BS8#, BS16#).
                    if (flush || snoop_same_line)
                        discard_fill <= 1'b1;
                    if (mem_ready) begin
                        rsp_data <= mem_rdata;
                        if (allow_fill && mem_cacheable) begin
                            line_data[{address[3:2], 5'b0} +: 32] <= mem_rdata;
                            beat <= 2'd1;
                            discard_fill <= discard_fill || flush || snoop_same_line;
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
                        if (beat == 2'd3) begin
                            if (mem_cacheable && !discard_fill && !flush && !snoop_same_line)
                                state <= INSTALL;
                            else
                                state <= RESPOND;
                        end else begin
                            beat <= beat + 2'd1;
                        end
                    end
                end

                INSTALL: begin
                    if (flush || snoop_same_line || !snoop)
                        state <= RESPOND;
                end

                WRITE_BUS: if (mem_ready) begin
                    if (cache_store_pending)
                        state <= STORE_HIT;
                    else
                        state <= RESPOND;
                end

                STORE_HIT: if (flush || !snoop)
                    state <= RESPOND;

                RESPOND: if (rsp_ready)
                    state <= IDLE;

                default: state <= IDLE;
            endcase
        end
    end
`ifdef FORMAL_CONTROLLER
    logic past_valid = 1'b0;
    logic previous_reset, previous_mem_stall, previous_rsp_stall;
    logic previous_write;
    logic [31:2] previous_addr;
    logic [3:0] previous_be;
    logic [31:0] previous_wdata, previous_rsp_data;
    logic snooped_in_fill; // the line was invalidated since its first transfer began
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        snooped_in_fill <= state != IDLE && (snooped_in_fill || snoop_same_line);
        previous_reset <= !rst_n;
        previous_mem_stall <= mem_valid && !mem_ready;
        previous_rsp_stall <= rsp_valid && !rsp_ready;
        previous_write <= mem_write;
        previous_addr <= mem_addr;
        previous_be <= mem_be;
        previous_wdata <= mem_wdata;
        previous_rsp_data <= rsp_data;
    end

    always_comb begin
        if (!past_valid)
            assume (!rst_n);
        assert (!(req_ready && (mem_valid || rsp_valid)));
        assert (!(mem_valid && rsp_valid));
        if (past_valid && rst_n && previous_reset)
            assert (!mem_valid && !rsp_valid);
        if (past_valid && rst_n && previous_mem_stall)
            assert (mem_valid && mem_addr == previous_addr && mem_be == previous_be
                    && mem_write == previous_write && mem_wdata == previous_wdata);
        if (past_valid && rst_n && previous_rsp_stall)
            assert (rsp_valid && rsp_data == previous_rsp_data);
        if (array_fill)
            assert (allow_fill && !discard_fill && !snooped_in_fill && beat == 2'd3);
    end
`endif
endmodule
