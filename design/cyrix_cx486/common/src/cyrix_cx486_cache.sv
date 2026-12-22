// Cx486SLC/DLC 1 KByte write-through unified cache: 4-byte lines with a
// valid bit per byte, direct mapped (256 lines) or two-way (128 sets, LRU).
// Cx486DLC data sheet §1.3 and §2.3.2.6.
module cyrix_cx486_cache #(
    parameter int SET_BITS = 7            // 128 sets; formal checks use fewer
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush,
    input  logic        direct_mapped,
    input  logic [31:2] addr,
    output logic        tag_hit,
    output logic [3:0]  line_valid,
    output logic [31:0] line_data,
    input  logic        touch,            // a read hit used the line
    input  logic        write,            // merge bytes into a matching line
    input  logic        allocate,         // may claim a line when no tag matches
    input  logic [3:0]  mask,
    input  logic [31:0] wdata,
    input  logic        invalidate_pair   // drop the lines holding addr and addr + 4
);
    localparam int SETS = 1 << SET_BITS;
    localparam int TAG_BITS = 30 - SET_BITS;
    logic [TAG_BITS-1:0] tag   [2][SETS];     // A31-A9 at full size
    logic [31:0]         data  [2][SETS];
    logic [3:0]          valid [2][SETS];
    logic                lru   [SETS];        // way to replace next

    logic [SET_BITS-1:0] set, next_set;
    logic [TAG_BITS-1:0] addr_tag, next_tag;
    logic [31:2] next_addr;
    assign set = addr[SET_BITS+1:2];
    assign addr_tag = addr[31:SET_BITS+2];
    assign next_addr = addr + 30'd1;
    assign next_set = next_addr[SET_BITS+1:2];
    assign next_tag = next_addr[31:SET_BITS+2];

    logic match0, match1, way, victim, use_way;
    logic [31:0] merged;
    always_comb begin
        // Direct mapped uses A9 as the ninth index bit, i.e. selects the way.
        match0 = valid[0][set] != 4'h0 && tag[0][set] == addr_tag && !(direct_mapped && addr[SET_BITS+2]);
        match1 = valid[1][set] != 4'h0 && tag[1][set] == addr_tag && !(direct_mapped && !addr[SET_BITS+2]);
        tag_hit = match0 || match1;
        way = match1;
        // ASSUMPTION K1: an empty way is filled before the LRU way.
        if (direct_mapped) victim = addr[SET_BITS+2];
        else if (valid[0][set] == 4'h0) victim = 1'b0;
        else if (valid[1][set] == 4'h0) victim = 1'b1;
        else victim = lru[set];
        line_valid = tag_hit ? valid[way][set] : 4'h0;
        line_data = data[way][set];
        use_way = tag_hit ? way : victim;
        merged = data[use_way][set];
        for (int k = 0; k < 4; k++)
            if (mask[k]) merged[8 * k +: 8] = wdata[8 * k +: 8];
    end

    always_ff @(posedge clk) begin
        if (!rst_n || flush) begin
            for (int s = 0; s < SETS; s++) begin
                valid[0][s] <= 4'h0;
                valid[1][s] <= 4'h0;
                lru[s] <= 1'b0;
            end
        end else begin
            if (write && (tag_hit || allocate)) begin
                data[use_way][set] <= merged;
                tag[use_way][set] <= addr_tag;
                valid[use_way][set] <= tag_hit ? valid[use_way][set] | mask : mask;
                lru[set] <= !use_way;
            end else if (touch && tag_hit) begin
                lru[set] <= !way;
            end
            if (invalidate_pair) begin
                if (tag[0][set] == addr_tag) valid[0][set] <= 4'h0;
                if (tag[1][set] == addr_tag) valid[1][set] <= 4'h0;
                if (tag[0][next_set] == next_tag) valid[0][next_set] <= 4'h0;
                if (tag[1][next_set] == next_tag) valid[1][next_set] <= 4'h0;
            end
        end
    end
endmodule
