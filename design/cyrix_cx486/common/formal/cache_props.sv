// Data integrity of cyrix_cx486_cache for one arbitrary byte address: a byte
// reported valid always holds the last value written for that address.
module cache_props (
    input logic        clk,
    input logic        rst_n,
    input logic        flush,
    input logic [31:2] addr,
    input logic        touch,
    input logic        write,
    input logic        allocate,
    input logic [3:0]  mask,
    input logic [31:0] wdata,
    input logic        invalidate_pair
);
    (* anyconst *) logic [31:2] target;
    (* anyconst *) logic [1:0]  lane;
    // The mode only changes through CCR0.CO, which flushes (ASSUMPTION K2).
    (* anyconst *) logic        direct_mapped;
    logic       tag_hit;
    logic [3:0] line_valid;
    logic [31:0] line_data;

    // Two sets keep the bit-level model small; the indexing is generic in
    // SET_BITS.
    cyrix_cx486_cache #(.SET_BITS(1)) dut (.*);

    logic       started = 0, known = 0, dropped = 0;
    logic [7:0] value;
    wire touches_target = addr == target || addr + 30'd1 == target;

    always_ff @(posedge clk) begin
        started <= 1'b1;
        if (!started) assume (!rst_n);
        if (!rst_n || flush) begin
            known <= 1'b0;
            dropped <= 1'b1;
        end else begin
            if (write && (tag_hit || allocate) && addr == target) begin
                dropped <= 1'b0;
                if (mask[lane]) begin
                    known <= 1'b1;
                    value <= wdata[8 * lane +: 8];
                end
            end
            if (invalidate_pair && touches_target) begin
                known <= 1'b0;
                dropped <= 1'b1;
            end
        end
    end

    always_comb if (started && rst_n) begin
        if (addr == target && line_valid[lane]) begin
            assert (known);
            assert (line_data[8 * lane +: 8] == value);
        end
        // After a flush or pair invalidation the line is gone until rewritten.
        if (dropped && addr == target) assert (!tag_hit);
        if (!tag_hit) assert (line_valid == 4'h0);
    end
    // The front end never writes and invalidates in the same cycle.
    always_comb assume (!(write && invalidate_pair));
endmodule
