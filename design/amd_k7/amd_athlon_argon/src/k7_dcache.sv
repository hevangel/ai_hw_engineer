// D-cache in stage $: two accesses to different banks or rows, or one whole line (specification 9.1 and 9.3).
//
// Everything is read in this clock and written at its end. A line that comes in goes to the place of the oldest one, which
// is read in the same clock.
module k7_dcache
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  dport_t [1:0]       in,
    output logic [1:0]         hit, wrote,
    output moesi_t [1:0]       st,
    output logic [1:0][63:0]   q,
    input  dline_t             line,            // only when both ports are idle
    output logic               line_hit,        // not for L_FILL
    output logic               line_m,          // `line_d` is newer than memory
    output pline_t             line_a,
    output logic [511:0]       line_d,
    input  pline_t             snoop,
    output logic               found,
    output logic [8:0]         found_set
);
    // The page at `set` that is looked up belongs to port 0 or to the line
    logic [1:0]        way, look;
    logic [1:0][8:0]   set;
    page_t [1:0]       page;
    logic              old_way, lw, lv;
    page_t             old_page;
    moesi_t            old_st;
    logic [1:0]        put;
    moesi_t [1:0]      put_st;
    assign lv = line.v;
    always_comb begin
        set  = {in[1].set, lv ? line.set : in[0].set};
        page = {in[1].page, lv ? line.page : in[0].page};
        for (int p = 0; p < 2; p++) look[p] = in[p].v;
        for (int p = 0; p < 2; p++) wrote[p] = in[p].v && in[p].wr && hit[p] && st[p] inside {L_M, L_E};
        if (in[1].after && !wrote[0]) wrote[1] = 1'b0;
        put    = wrote;
        put_st = {L_M, L_M};
        if (lv) begin
            put[0] = line.op != L_FILL;
            unique case (line.op)
                L_CAST:  put_st[0] = L_I;
                L_SHARE: put_st[0] = st[0] inside {L_M, L_O} ? L_O : L_S;
                default: put_st[0] = L_M;
            endcase
        end
        lw       = line.op == L_FILL ? old_way : way[0];
        line_hit = lv && line.op != L_FILL && hit[0];
        line_m   = lv && (line.op == L_FILL ? old_st inside {L_M, L_O} : hit[0] && st[0] inside {L_M, L_O});
        line_a   = {line.op == L_FILL ? old_page : line.page, line.set[5:0]};
    end
    k7_tags u_tags (.clk, .rst_n, .set, .page, .use_(look), .hit, .way, .st, .old_way, .old_page, .old_st, .snoop, .found, .found_set,
                    .fill(lv && line.op == L_FILL), .fill_set(line.set), .fill_way(old_way), .fill_page(line.page), .fill_st(line.st),
                    .put, .put_st, .drop(1'b0), .clear(1'b0));

    // Eight banks of 1024 rows: way, set
    logic [7:0][1:0][63:0] row;
    for (genvar b = 0; b < 8; b++) begin : bank
        logic [63:0] ram [2][512];
        logic        sel;                       // port 1 has the bank
        logic [8:0]  a;
        logic        we, ww;
        logic [63:0] d;
        assign sel = in[1].v && (in[1].rd || in[1].wr) && in[1].bank == 3'(b);
        assign a   = lv ? line.set : sel ? in[1].set : in[0].set;
        assign row[b] = {ram[1][a], ram[0][a]};
        always_comb begin
            logic [63:0] m, n;
            we = 1'b0; ww = 1'b0; m = '0; n = '0;
            for (int p = 0; p < 2; p++) if (wrote[p] && in[p].bank == 3'(b)) begin
                we = 1'b1; ww = way[p]; n = in[p].d;
                for (int i = 0; i < 8; i++) m[8 * i +: 8] = {8{in[p].be[i]}};
                if (in[p].or_) m = in[p].d;
            end
            d = (row[b][ww] & ~m) | (n & m);
            if (lv && line.op == L_FILL) begin we = 1'b1; ww = old_way; d = line.d[64 * b +: 64]; end
        end
        always_ff @(posedge clk) if (we) ram[ww][a] <= d;
    end
    always_comb begin
        for (int p = 0; p < 2; p++) q[p] = row[in[p].bank][way[p]];
        for (int b = 0; b < 8; b++) line_d[64 * b +: 64] = row[b][lw];
    end
endmodule
