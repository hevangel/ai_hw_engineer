// Intel 240440-002 §§5.1–5.6 and 7.2.3. One unified L1 lookup per clock.
// A locked read always goes to the bus and is not cached (§6.3.2).
// ASSUMPTION: with CR0.NW set, memory can be older than the cache, so a locked
// access that hits stays in the cache, as every other access does.
module intel_80486dx_l1 (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         cache_disable,
    input  logic         no_write_through,
    input  logic         flush_l1,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,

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

    output logic         mem_valid,
    output logic         mem_locked,       // this transfer belongs to a locked sequence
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
    typedef enum logic [2:0] {IDLE, READ_FIRST, READ_REST, INSTALL, WRITE_BUS, RESPOND} state_t;
    state_t state;

    logic [31:2] address;
    logic [31:0] write_data, critical_data;
    logic [3:0] byte_enable;
    logic owner, fill_enabled, discard_fill, locked;
    logic [1:0] beat, fill_word;
    logic [127:0] line_data;

    logic snoop, conflicting_snoop, lookup, immediate_hit;
    logic [31:2] array_addr;
    logic array_hit, array_store, array_fill;
    logic [31:0] array_data;
    logic [1:0] hit_way, victim, used_way;
    logic [3:0] valid_ways;
    logic [6:0] set_index;
    logic [2:0] plru [128];

    assign snoop = snoop_valid && !no_write_through;
    assign conflicting_snoop = snoop && snoop_addr == address[31:4];
    assign lookup = rst_n && state == IDLE && req_valid && !snoop && !flush_l1;
    assign immediate_hit = lookup && array_hit && ((!req_write && !req_lock) || no_write_through);
    assign rsp_ready = immediate_hit || (rst_n && state == RESPOND);
    assign rsp_data_port = state == RESPOND ? owner : req_data;
    assign rsp_rdata = state == RESPOND ? critical_data : array_data;

    assign array_addr = snoop ? {snoop_addr, 2'b00} : state == IDLE ? req_addr : address;
    assign set_index = array_addr[10:4];
    assign array_store = lookup && req_write && array_hit;
    assign array_fill = rst_n && state == INSTALL && !snoop && !flush_l1 && !discard_fill && !cache_disable;
    assign used_way = array_fill ? victim : hit_way;

    assign mem_valid = rst_n && (state == READ_FIRST || state == READ_REST || state == WRITE_BUS);
    assign mem_locked = mem_valid && locked;
    assign mem_fill_first = state == READ_FIRST && fill_enabled;
    assign mem_fill_follow = state == READ_REST;
    assign mem_fill_last = mem_fill_follow && beat == 2'd3;
    assign mem_write = state == WRITE_BUS;
    assign fill_word = address[3:2] ^ beat;
    assign mem_addr = mem_fill_follow ? {address[31:4], fill_word} : address;
    assign mem_be = mem_fill_follow ? 4'b1111 : byte_enable;
    assign mem_wdata = write_data;

    always_comb begin
        if (!valid_ways[0]) victim = 2'd0;
        else if (!valid_ways[1]) victim = 2'd1;
        else if (!valid_ways[2]) victim = 2'd2;
        else if (!valid_ways[3]) victim = 2'd3;
        else if (plru[set_index][0]) victim = {1'b1, plru[set_index][2]};
        else victim = {1'b0, plru[set_index][1]};
    end

    // Share the independently checked SRAM/tag leaf, with a new pipeline
    // controller and hit path. No transaction-level CPU is instantiated.
    i486_reference_cache array (
        .clk, .rst_n, .addr(array_addr), .hit(array_hit), .hit_way, .valid_ways,
        .read_data(array_data), .flush(flush_l1), .invalidate(snoop),
        .fill(array_fill), .fill_way(victim), .fill_data(line_data),
        .store(array_store), .store_be(req_be), .store_data(req_wdata)
    );

    always_ff @(posedge clk) begin
        if (!rst_n || flush_l1) begin
            for (int i = 0; i < 128; i++) plru[i] <= 0;
        end else if (array_fill || (lookup && array_hit)) begin
            plru[set_index][0] <= !used_way[1];
            if (used_way[1]) plru[set_index][2] <= !used_way[0];
            else plru[set_index][1] <= !used_way[0];
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            address <= '0;
            write_data <= '0;
            critical_data <= '0;
            byte_enable <= '0;
            owner <= 1'b0;
            fill_enabled <= 1'b0;
            locked <= 1'b0;
            discard_fill <= 1'b0;
            beat <= '0;
            line_data <= '0;
        end else begin
            case (state)
                IDLE: if (lookup && !immediate_hit) begin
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
                READ_FIRST: begin
                    if (flush_l1 || conflicting_snoop) discard_fill <= 1'b1;
                    if (mem_ready) begin
                        critical_data <= mem_rdata;
                        if (fill_enabled && mem_cacheable) begin
                            line_data[32*address[3:2] +: 32] <= mem_rdata;
                            beat <= 2'd1;
                            state <= READ_REST;
                        end else state <= RESPOND;
                    end
                end
                READ_REST: begin
                    if (flush_l1 || conflicting_snoop) discard_fill <= 1'b1;
                    if (mem_ready) begin
                        line_data[32*fill_word +: 32] <= mem_rdata;
                        if (beat == 2'd3)
                            state <= !mem_cacheable || discard_fill || flush_l1 || conflicting_snoop
                                     ? RESPOND : INSTALL;
                        else beat <= beat + 1'b1;
                    end
                end
                INSTALL: if (!snoop || conflicting_snoop || flush_l1 || cache_disable) state <= RESPOND;
                WRITE_BUS: if (mem_ready) state <= RESPOND;
                RESPOND: state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
