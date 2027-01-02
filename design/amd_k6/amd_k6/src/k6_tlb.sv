// A translation lookaside buffer. The K6 has one for code (64 entries, direct
// mapped) and one for data (128 entries, two ways): ID table 19. Pages of 4 Mbytes
// have entries of their own.
module k6_tlb
    import k6_pkg::*;
#(
    parameter int SETS = 64, WAYS = 2, BIG = 4, PORTS = 1,
    parameter int SEL = 5,                     // its number for the self-test
    parameter bit GLOBAL = 1'b0                // K6-2: pages that a write of CR3 does not remove
) (
    input  logic                   clk, rst_n,
    input  logic [PORTS-1:0]       use_v,      // the look-up counts for replacement
    input  logic [PORTS-1:0][19:0] la,
    output logic [PORTS-1:0]       hit,
    output tlbe_t [PORTS-1:0]      ent,
    input  logic                   fill_v,
    input  logic [19:0]            fill_la,
    input  tlbe_t                  fill_ent,
    input  logic                   fill_g,     // a global page
    input  logic                   flush,      // CR3 was written
    input  logic                   keep,       // but not the global pages
    input  logic                   inv_v,      // INVLPG
    input  logic [19:0]            inv_la,
    // Self-test: tags and entries of the 4-Kbyte pages
    input  bist_t                  t,
    output logic                   t_bad
);
    localparam int S = $clog2(SETS), B = $clog2(BIG);
    logic  [WAYS-1:0][SETS-1:0]         v;
    logic  [WAYS-1:0][SETS-1:0][19-S:0] tag;
    tlbe_t [WAYS-1:0][SETS-1:0]         e;
    logic  [SETS-1:0]                   old;   // way 1 is the least recently used
    logic  [BIG-1:0]                    bv;
    logic  [BIG-1:0][9:0]               btag;
    tlbe_t [BIG-1:0]                    be;
    logic  [B-1:0]                      next;
    logic  [WAYS-1:0][SETS-1:0]         g;     // global
    logic  [BIG-1:0]                    bg;

    localparam int W = $clog2(WAYS), E = $bits(tlbe_t);
    logic              t_w;
    logic [S-1:0]      t_s;
    logic [19-S:0]     t_tbg;
    logic [E-1:0]      t_ebg;
    assign t_w   = WAYS > 1 && t.a[S];
    assign t_s   = t.a[S-1:0];
    assign t_tbg = (20-S)'({16{t.bg, 1'b0}});
    assign t_ebg = E'({32{t.bg, 1'b0}});
    assign t_bad = t.sel[SEL] && (tag[t_w][t_s] != (t_tbg ^ {(20-S){t.old}}) || E'(e[t_w][t_s]) != (t_ebg ^ {E{t.old}}));

    logic [PORTS-1:0] way;
    always_comb
        for (int p = 0; p < PORTS; p++) begin
            hit[p] = 1'b0;
            ent[p] = '0;
            way[p] = 1'b0;
            for (int w = 0; w < WAYS; w++)
                if (v[w][la[p][S-1:0]] && tag[w][la[p][S-1:0]] == la[p][19:S]) begin
                    hit[p] = 1'b1;
                    ent[p] = e[w][la[p][S-1:0]];
                    way[p] = w != 0;
                end
            for (int i = 0; i < BIG; i++)
                if (bv[i] && btag[i] == la[p][19:10]) begin
                    hit[p] = 1'b1;
                    ent[p] = be[i];
                    ent[p].pfn[9:0] = la[p][9:0];
                end
        end

    // A new translation replaces an older one of the same page first
    logic          fw;
    logic [B-1:0]  fb;
    logic [S-1:0]  fs;
    assign fs = fill_la[S-1:0];
    always_comb begin
        // ASSUMPTION: then an empty entry, then the least recently used
        fw = WAYS > 1 && old[fs];
        for (int w = WAYS - 1; w >= 0; w--) if (!v[w][fs]) fw = w != 0;
        for (int w = 0; w < WAYS; w++) if (v[w][fs] && tag[w][fs] == fill_la[19:S]) fw = w != 0;
        fb = next;
        for (int i = 0; i < BIG; i++) if (bv[i] && btag[i] == fill_la[19:10]) fb = B'(i);
    end

    always_ff @(posedge clk) begin
        if (t.we && t.sel[SEL]) begin
            tag[t_w][t_s] <= t_tbg ^ {(20-S){t.nw}};
            e[t_w][t_s]   <= tlbe_t'(t_ebg ^ {E{t.nw}});
        end
        for (int p = 0; p < PORTS; p++) if (use_v[p] && hit[p] && !ent[p].big) old[la[p][S-1:0]] <= !way[p];
        if (fill_v && !fill_ent.big) begin
            for (int w = 0; w < WAYS; w++) if (fw == (w != 0)) begin
                v[w][fs]   <= 1'b1;
                tag[w][fs] <= fill_la[19:S];
                e[w][fs]   <= fill_ent;
                g[w][fs]   <= GLOBAL && fill_g;
            end
            old[fs] <= !fw;
        end
        if (fill_v && fill_ent.big) begin
            bv[fb]   <= 1'b1;
            btag[fb] <= fill_la[19:10];
            be[fb]   <= fill_ent;
            bg[fb]   <= GLOBAL && fill_g;
            if (fb == next) next <= next + 1'b1;
        end
        if (flush || !rst_n) begin
            v  <= GLOBAL && keep && rst_n ? v & g : '0;
            bv <= GLOBAL && keep && rst_n ? bv & bg : '0;
        end
        if (inv_v) begin                         // after the flush, which may keep global pages
            for (int w = 0; w < WAYS; w++) if (tag[w][inv_la[S-1:0]] == inv_la[19:S]) v[w][inv_la[S-1:0]] <= 1'b0;
            for (int i = 0; i < BIG; i++) if (btag[i] == inv_la[19:10]) bv[i] <= 1'b0;
        end
        if (!rst_n) begin
            old  <= '0;
            next <= '0;
        end
    end
`ifdef FORMAL
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    always_comb assume (t.sel == '0);
    // Any one page: a hit gives what was filled last, and nothing after a flush or INVLPG
    // Any constant: what an input happens to be during reset
    logic [19:0] f_la;
    always_ff @(posedge clk) if (!rst_n) f_la <= la[0];
    logic  f_ok, f_big, f_two, f_g;
    tlbe_t f_e;
    logic  f_new;
    logic  f_stay;                             // a global page was there when CR3 was written
    always_ff @(posedge clk) f_stay <= rst_n && hit[0] && f_g && flush && keep && !inv_v;
    logic  f_page;
    always_ff @(posedge clk) if (!rst_n) f_page <= fill_v;
    assign f_new = fill_v && (fill_ent.big ? fill_la[19:10] == f_la[19:10] : fill_la == f_la);
    always_ff @(posedge clk) begin
        if (f_new) begin
            f_ok <= 1'b1;
            f_e  <= fill_ent;
            f_g  <= GLOBAL && fill_g;
            if (fill_ent.big) f_e.pfn[9:0] <= f_la[9:0];
        end
        if (!rst_n || (flush && !(GLOBAL && keep && f_g)) || (inv_v && (f_ok && f_e.big ? inv_la[19:10] == f_la[19:10] : inv_la == f_la))) f_ok <= 1'b0;
        if (!rst_n || (flush && !(GLOBAL && keep))) f_big <= f_big ^ f_page;
    end
    // A region changes between small pages and one large page only with a flush
    always_comb begin
        assume (!(fill_v && fill_la[19:10] == f_la[19:10]) || fill_ent.big == f_big);
        if (rst_n) assume (la[0] == f_la);
        assume (!(fill_v && (flush || inv_v)));
    end
    always_comb begin
        logic [2:0] c;
        c = 3'd0;
        for (int w = 0; w < WAYS; w++) c += 3'(v[w][f_la[S-1:0]] && tag[w][f_la[S-1:0]] == f_la[19:S]);
        for (int i = 0; i < BIG; i++) c += 3'(bv[i] && btag[i] == f_la[19:10]);
        f_two = c > 3'd1;
    end
    always_comb if (past) begin
        assert (!f_two);
        for (int w = 0; w < WAYS; w++) if (v[w][f_la[S-1:0]]) assert (!e[w][f_la[S-1:0]].big);
        for (int i = 0; i < BIG; i++) if (bv[i]) assert (be[i].big);
        if (hit[0]) assert (f_ok && ent[0] == f_e && ent[0].big == f_big);
        assert (!f_stay || hit[0]);
        // What the bit G of an entry says is that of the page
        for (int w = 0; w < WAYS; w++) if (v[w][f_la[S-1:0]] && tag[w][f_la[S-1:0]] == f_la[19:S]) assert (g[w][f_la[S-1:0]] == f_g);
        for (int i = 0; i < BIG; i++) if (bv[i] && btag[i] == f_la[19:10]) assert (bg[i] == f_g);
    end
    (* keep *) logic cov;
    assign cov = past && hit[0] && ent[0].big;
`endif
endmodule
