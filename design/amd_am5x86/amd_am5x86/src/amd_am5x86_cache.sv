// 16-Kbyte unified cache array: 256 sets, four ways, 16-byte lines, with a
// two-bit MESI state per line (AMD 19751C sections 4.4 to 4.6).
//
// One lookup port. The controller multiplexes processor, snoop, scan and test
// accesses onto it and issues at most one command per clock.
module amd_am5x86_cache (
    input  logic          clk,
    input  logic          rst_n,
    input  logic [31:4]   addr,
    input  logic          select_way,    // look at way_i instead of the hit way
    input  logic [1:0]    way_i,

    output logic          hit,
    output logic [1:0]    way_o,
    output logic [1:0]    state_o,       // state of way_o
    output logic [31:12]  tag_o,
    output logic [127:0]  line_o,
    output logic [7:0] set_states,

    input  logic          flush,         // invalidate every line
    input  logic          set_state,     // write new_state to way_o
    input  logic [1:0]    new_state,
    input  logic          fill,          // write tag, line and state to way_o
    input  logic          store,         // write bytes and state to way_o
    input  logic [1:0]    store_word,
    input  logic [3:0]    store_be,
    input  logic [31:0]   store_data,
    input  logic [127:0]  fill_data
);
    localparam int SETS = 256;
    localparam int WAYS = 4;

    logic [7:0] set_index;
    logic [WAYS-1:0] way_hit;
    logic [20*WAYS-1:0] way_tag;
    logic [128*WAYS-1:0] way_line;
    logic [1:0] hit_way;
    logic [127:0] merged;

    assign set_index = addr[11:4];
    assign hit = |way_hit;
    assign way_o = select_way || !hit ? way_i : hit_way;
    assign state_o = set_states[2 * way_o +: 2];
    assign tag_o = way_tag[20 * way_o +: 20];
    assign line_o = way_line[128 * way_o +: 128];

    always_comb begin
        hit_way = '0;
        for (int way = 0; way < WAYS; way++)
            if (way_hit[way])
                hit_way = 2'(way);
        merged = line_o;
        for (int lane = 0; lane < 4; lane++)
            if (store_be[lane])
                merged[{store_word, 2'(lane), 3'b000} +: 8] = store_data[8 * lane +: 8];
    end

    for (genvar way = 0; way < WAYS; way++) begin : gen_way
        logic [1:0] states [SETS];
        logic [31:12] tags [SETS];
        logic [127:0] lines [SETS];
        logic selected;

        assign set_states[2 * way +: 2] = states[set_index];
        assign way_tag[20 * way +: 20] = tags[set_index];
        assign way_line[128 * way +: 128] = lines[set_index];
        assign way_hit[way] = set_states[2 * way +: 2] != amd_am5x86_pkg::INVALID &&
                              way_tag[20 * way +: 20] == addr[31:12];
        assign selected = way_o == 2'(way);

        always_ff @(posedge clk) begin
            if (!rst_n || flush) begin
                for (int index = 0; index < SETS; index++)
                    states[index] <= amd_am5x86_pkg::INVALID;
            end else if (selected && (set_state || fill || store)) begin
                states[set_index] <= new_state;
            end
        end

        always_ff @(posedge clk) begin
            if (selected && fill)
                tags[set_index] <= addr[31:12];
            if (selected && (fill || store))
                lines[set_index] <= fill ? fill_data : merged;
        end
    end
endmodule
