// Tags, states and LRU bits of a 64-Kbyte cache with two ways and 64-byte lines, indexed by linear address.
//
// Specification 9.3. Each port has its own copy of the tags. One more is ordered by the physical address: it finds a line
// in any of the eight places where it can lie. ASSUMPTION A33: at most one of them holds it.
module k7_tags
    import k7_pkg::*;
#(
    parameter int P = 2
) (
    input  logic                clk, rst_n,
    // Look up
    input  logic [P-1:0][8:0]   set,
    input  page_t [P-1:0]       page,
    input  logic [P-1:0]        use_,           // the line becomes the last one used
    output logic [P-1:0]        hit, way,
    output moesi_t [P-1:0]      st,
    // Which line has to go from the set of port 0; `out`: one that is there
    input  logic                out,
    output logic                old_way,
    output page_t               old_page,
    output moesi_t              old_st,
    // Find a line
    input  pline_t              snoop,
    output logic                found,
    output logic [8:0]          found_set,
    // New line, new states
    input  logic                fill,
    input  logic [8:0]          fill_set,
    input  logic                fill_way,
    input  page_t               fill_page,
    input  moesi_t              fill_st,
    input  logic [P-1:0]        put,            // state of the line that the port has hit
    input  moesi_t [P-1:0]      put_st,
    input  logic                drop,           // the line that `snoop` finds goes
    input  logic                clear
);
    typedef logic [8:0] set_t;
`ifdef F_SMALL                                  // for the proof: 16 sets, two of each color; bits 5:1 of the set are zero
    localparam int LOW = 1;
`else
    localparam int LOW = 6;
`endif
    localparam int SETS = 8 << LOW;
    function automatic logic [LOW+2:0] row(set_t s);
        return {s[8:6], s[LOW-1:0]};
    endfunction
    page_t              tag  [2][SETS];         // all ports read the same; synthesis makes copies
    page_t              stag [2][8][1 << LOW];
    moesi_t [1:0]       state [SETS];
    logic [SETS-1:0]    lru;                    // the way that was not used last

    // Two ways of all ports
    always_comb begin
        for (int p = 0; p < P; p++) begin
            hit[p] = 1'b0; way[p] = 1'b0; st[p] = L_I;
            for (int w = 0; w < 2; w++)
                if (state[row(set[p])][w] != L_I && tag[w][row(set[p])] == page[p]) begin
                    hit[p] = 1'b1; way[p] = 1'(w); st[p] = state[row(set[p])][w];
                end
        end
        old_way  = state[row(set[0])][0] == L_I ? out : state[row(set[0])][1] == L_I ? !out : lru[row(set[0])];
        old_page = tag[old_way][row(set[0])];
        old_st   = state[row(set[0])][old_way];
    end

    logic found_way;
    always_comb begin
        found = 1'b0; found_set = '0; found_way = 1'b0;
        for (int w = 0; w < 2; w++)
            for (int c = 0; c < 8; c++) begin
                set_t s;
                s = {3'(c), snoop[11:6]};
                if (state[row(s)][w] != L_I && stag[w][c][snoop[6 +: LOW]] == snoop[35:12]) begin
                    found = 1'b1; found_set = s; found_way = 1'(w);
                end
            end
    end

    always_ff @(posedge clk) begin
        for (int p = 0; p < P; p++) begin
            if (use_[p] && hit[p]) lru[row(set[p])] <= !way[p];
            if (put[p] && hit[p]) state[row(set[p])][way[p]] <= put_st[p];
        end
        if (drop && found) state[row(found_set)][found_way] <= L_I;
        if (fill) begin
            tag[fill_way][row(fill_set)] <= fill_page;
            stag[fill_way][fill_set[8:6]][fill_set[LOW-1:0]] <= fill_page;
            state[row(fill_set)][fill_way] <= fill_st;
            lru[row(fill_set)] <= !fill_way;
        end
        if (!rst_n || clear) for (int i = 0; i < SETS; i++) state[i] <= {L_I, L_I};
    end
endmodule
