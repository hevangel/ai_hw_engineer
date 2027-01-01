// D-cache in stage $: two accesses to different banks or rows, or one whole line (specification 9.1 and 9.3).
//
// Everything is read in this clock and written at its end. A line that comes in goes to the place of the oldest one, which
// is read in the same clock.
module k7_dcache
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  dport_t [1:0]       in,
    input  logic [1:0]         stop,            // no write after all
    output logic [1:0]         hit, wrote,
    output moesi_t [1:0]       st,
    output logic [1:0][63:0]   q,
    input  dline_t             line,            // only when both ports are idle
    output logic               line_hit,        // not for L_FILL
    output logic               line_m,          // `line_d` is newer than memory
    output moesi_t             line_st,         // before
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
    logic              old_way, lw, lv, oldest;
    page_t             old_page;
    moesi_t            old_st;
    logic [1:0]        put;
    moesi_t [1:0]      put_st;
    assign lv = line.v;
    always_comb begin                           // apart from the rest: `stop` depends on `hit`
        set  = {in[1].set, lv ? line.set : in[0].set};
        page = {in[1].page, lv ? line.page : in[0].page};
        for (int p = 0; p < 2; p++) look[p] = in[p].v;
    end
    always_comb begin
        for (int p = 0; p < 2; p++) wrote[p] = in[p].v && in[p].wr && !stop[p] && hit[p] && (in[p].thru || st[p] inside {L_M, L_E});
        if (in[1].after && !wrote[0]) wrote[1] = 1'b0;
        put    = wrote;
        for (int p = 0; p < 2; p++) put_st[p] = in[p].thru ? st[p] : L_M;
        if (lv) begin
            put[0] = !(line.op inside {L_FILL, L_OUT});
            unique case (line.op)
                L_CAST:  put_st[0] = L_I;
                L_SHARE:                        // `st`: S; O, or S if it is clean. I stands for E, E for O in any case, M for no change
                    unique case (line.st)
                        L_M:     put_st[0] = st[0];
                        L_E:     put_st[0] = L_O;
                        L_I:     put_st[0] = L_E;
                        L_O:     put_st[0] = st[0] inside {L_M, L_O} ? L_O : L_S;
                        default: put_st[0] = L_S;
                    endcase
                default: put_st[0] = L_M;
            endcase
        end
        oldest   = line.op inside {L_FILL, L_OUT};
        lw       = oldest ? old_way : way[0];
        line_hit = lv && !oldest && hit[0];
        line_m   = lv && (oldest ? old_st inside {L_M, L_O} : hit[0] && st[0] inside {L_M, L_O});
        line_st  = oldest ? old_st : hit[0] ? st[0] : L_I;
        line_a   = {oldest ? old_page : line.page, line.set[5:0]};
    end
    k7_tags u_tags (.clk, .rst_n, .set, .page, .use_(look), .hit, .way, .st, .out(line.op == L_OUT), .old_way, .old_page, .old_st, .snoop, .found, .found_set,
                    .fill(lv && oldest), .fill_set(line.set), .fill_way(old_way), .fill_page(line.page), .fill_st(line.op == L_OUT ? L_I : line.st),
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
`ifndef F_SMALL                                 // the proof is about tags and states
        always_ff @(posedge clk) if (we) ram[ww][a] <= d;
`endif
    end
    always_comb begin
        for (int p = 0; p < 2; p++) q[p] = row[in[p].bank][way[p]];
        for (int b = 0; b < 8; b++) line_d[64 * b +: 64] = row[b][lw];
    end

`ifdef FORMAL
    // One arbitrary line at its place: changed data never disappear, and only a line in state E or M is written
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    logic [8:0]   f_set;
    page_t        f_page;
    logic         f_new, f_mine, f_on;          // f_new: the only copy of changed data
    logic [1:0]   f_in;
    always_comb begin
        for (int w = 0; w < 2; w++) f_in[w] = u_tags.state[u_tags.row(f_set)][w] != L_I && u_tags.tag[w][u_tags.row(f_set)] == f_page;
        f_on   = f_in != '0;
        f_mine = line.set == f_set && line.page == f_page;
        assume (rst_n == past);                 // tb_l1.sv checks the rest
        assume (set[0][5:1] == '0 && set[1][5:1] == '0);                // see k7_tags.sv
        assume (!lv || (!in[0].v && !in[1].v));
        assume (!(in[1].v && in[1].wr && in[1].thru));                  // write-through: port 0 only
        assume (line.op <= L_OUT);                                      // three bits, five values
        assume (!(lv && line.op == L_SHARE) || line.st <= L_M);
        assume (!(lv && line.op == L_FILL) || (line.st != L_I && line.st <= L_M && !hit[0]));
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin f_set <= in[0].set & 9'h1c1; f_page <= in[0].page; f_new <= 1'b0; end
        else begin
            for (int p = 0; p < 2; p++) if (wrote[p] && !in[p].thru && in[p].set == f_set && in[p].page == f_page) f_new <= 1'b1;
            if (lv && line.op == L_FILL && f_mine) f_new <= line.st inside {L_M, L_O};
            if (lv && line.op == L_CAST && f_mine) f_new <= 1'b0;
            if (lv && line.op == L_SHARE && line.st inside {L_S, L_I} && f_mine) f_new <= 1'b0;
            if (lv && line.op == L_SHARE && line.st == L_E && f_mine && f_on) f_new <= 1'b1;    // must be written back
            if (lv && line.op == L_UP && f_mine && f_on) f_new <= 1'b1;     // the right to write
            if (lv && oldest && line.set == f_set && f_in[old_way]) f_new <= 1'b0;
        end
    end
    logic f_stay;
    assign f_stay = !(lv && (line.op == L_CAST || (line.op == L_SHARE && line.st inside {L_S, L_I})) && f_mine) && !(lv && oldest && line.set == f_set && f_in[old_way]);
    always_comb if (past && rst_n) begin
        assert (f_in != 2'b11);
        for (int w = 0; w < 2; w++) begin
            assert (u_tags.state[u_tags.row(f_set)][w] <= L_M);
            if (f_in[w]) assert (f_new == (u_tags.state[u_tags.row(f_set)][w] inside {L_M, L_O}));
        end
        if (!f_on) assert (!f_new);
        if (f_new && !f_stay) assert (line_m && line_a == {f_page, f_set[5:0]});            // it goes to memory
        for (int p = 0; p < 2; p++) begin
            assert (hit[p] == (u_tags.state[u_tags.row(set[p])][0] != L_I && u_tags.tag[0][u_tags.row(set[p])] == page[p] ||
                               u_tags.state[u_tags.row(set[p])][1] != L_I && u_tags.tag[1][u_tags.row(set[p])] == page[p]));
            if (wrote[p] && !in[p].thru && in[p].set == f_set && in[p].page == f_page)
                assert (f_on && u_tags.state[u_tags.row(f_set)][f_in[1]] inside {L_M, L_E});
        end
        if (wrote[1] && in[1].after) assert (wrote[0]);
    end
    (* keep *) logic cov;
    assign cov = past && f_new && !f_stay && line.op == L_FILL;
`endif
endmodule
