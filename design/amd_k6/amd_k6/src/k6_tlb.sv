// A translation lookaside buffer. The K6 has one for code (64 entries, direct
// mapped) and one for data (128 entries, two ways): ID table 19. Pages of 4 Mbytes
// have entries of their own.
module k6_tlb
    import k6_pkg::*;
#(
    parameter int SETS = 64, WAYS = 2, BIG = 4, PORTS = 1
) (
    input  logic                   clk, rst_n,
    input  logic [PORTS-1:0]       use_v,      // the look-up counts for replacement
    input  logic [PORTS-1:0][19:0] la,
    output logic [PORTS-1:0]       hit,
    output tlbe_t [PORTS-1:0]      ent,
    input  logic                   fill_v,
    input  logic [19:0]            fill_la,
    input  tlbe_t                  fill_ent,
    input  logic                   flush,      // CR3 was written
    input  logic                   inv_v,      // INVLPG
    input  logic [19:0]            inv_la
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
        for (int p = 0; p < PORTS; p++) if (use_v[p] && hit[p] && !ent[p].big) old[la[p][S-1:0]] <= !way[p];
        if (fill_v && !fill_ent.big) begin
            for (int w = 0; w < WAYS; w++) if (fw == (w != 0)) begin
                v[w][fs]   <= 1'b1;
                tag[w][fs] <= fill_la[19:S];
                e[w][fs]   <= fill_ent;
            end
            old[fs] <= !fw;
        end
        if (fill_v && fill_ent.big) begin
            bv[fb]   <= 1'b1;
            btag[fb] <= fill_la[19:10];
            be[fb]   <= fill_ent;
            if (fb == next) next <= next + 1'b1;
        end
        if (inv_v) begin
            for (int w = 0; w < WAYS; w++) if (tag[w][inv_la[S-1:0]] == inv_la[19:S]) v[w][inv_la[S-1:0]] <= 1'b0;
            for (int i = 0; i < BIG; i++) if (btag[i] == inv_la[19:10]) bv[i] <= 1'b0;
        end
        if (flush || !rst_n) begin
            v  <= '0;
            bv <= '0;
        end
        if (!rst_n) begin
            old  <= '0;
            next <= '0;
        end
    end
endmodule
