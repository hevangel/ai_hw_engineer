// Unified tag and data array for the original Intel i486 DX.
module i486_reference_cache (
    input  logic         clk,
    input  logic         rst_n,
    input  logic [31:2]  addr,
    output logic         hit,
    output logic [1:0]   hit_way,
    output logic [3:0]   valid_ways,
    output logic [31:0]  read_data,
    input  logic         flush,
    input  logic         invalidate,
    input  logic         fill,
    input  logic [1:0]   fill_way,
    input  logic [127:0] fill_data,
    input  logic         store,
    input  logic [3:0]   store_be,
    input  logic [31:0]  store_data
);
    localparam int SETS = 128;
    localparam int WAYS = 4;

    logic [WAYS-1:0] way_hit;
    logic [32*WAYS-1:0] way_data;
    logic [6:0] set_index;
    logic [6:0] word_offset;
`ifdef FORMAL
    logic [WAYS-1:0] first_set_valid;
    logic [20:0] first_set_tag [WAYS];
`endif

    assign set_index = addr[10:4];
    assign word_offset = {addr[3:2], 5'b0};
    assign hit = |way_hit;

    always_comb begin
        hit_way = '0;
        read_data = '0;
        for (int way = 0; way < WAYS; way++) begin
            if (way_hit[way]) begin
                hit_way = 2'(way);
                read_data = way_data[32 * way +: 32];
            end
        end
    end

    // ASSUMPTION: A controller supplies a complete line and a victim way,
    // and serializes external transactions into this array's clocked commands.
    for (genvar way = 0; way < WAYS; way++) begin : gen_way
        logic [SETS-1:0] valid;
        logic [20:0] tags [SETS];
        logic [127:0] lines [SETS];
        logic write_line;
        logic write_word;
        logic [127:0] updated_line;

        assign valid_ways[way] = valid[set_index];
        assign way_hit[way] = valid_ways[way] && tags[set_index] == addr[31:11];
        assign way_data[32 * way +: 32] = lines[set_index][word_offset +: 32];
        assign write_line = rst_n && !flush && !invalidate && fill
                            && (hit ? way_hit[way] : fill_way == 2'(way));
        assign write_word = rst_n && !flush && !invalidate && !fill
                            && store && way_hit[way];

        always_comb begin
            updated_line = lines[set_index];
            for (int lane = 0; lane < 4; lane++) begin
                if (store_be[lane])
                    updated_line[{addr[3:2], 2'(lane), 3'b000} +: 8] = store_data[8 * lane +: 8];
            end
        end

`ifdef FORMAL
        assign first_set_valid[way] = valid[0];
        assign first_set_tag[way] = tags[0];
`endif

        always_ff @(posedge clk) begin
            if (!rst_n || flush)
                valid <= '0;
            else if (invalidate && way_hit[way])
                valid[set_index] <= 1'b0;
            else if (write_line)
                valid[set_index] <= 1'b1;

            if (write_line) begin
                tags[set_index] <= addr[31:11];
                lines[set_index] <= fill_data;
            end else if (write_word) begin
                lines[set_index] <= updated_line;
            end
        end
    end

`ifdef FORMAL
    logic past_valid = 1'b0;
    logic cleared;
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        cleared <= !rst_n || flush;
    end

    always_comb begin
        // Every set uses the same logic. Prove the invariant at set zero.
        assume (set_index == 7'b0);
        if (!past_valid)
            assume (!rst_n);
        else begin
            for (int left = 0; left < WAYS; left++)
                for (int right = left + 1; right < WAYS; right++)
                    assert (!first_set_valid[left] || !first_set_valid[right]
                            || first_set_tag[left] != first_set_tag[right]);
            assert ($onehot0(way_hit));
            if (cleared)
                assert (!hit);
            if (!hit)
                assert (read_data == 32'b0);
        end
    end
`endif
endmodule
