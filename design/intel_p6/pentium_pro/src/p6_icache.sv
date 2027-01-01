// Instruction cache: 8 or 16 KiB, four ways, 32-byte lines (V2 table 2-1). It
// delivers 16 aligned bytes per clock. A missing line is read with the
// wanted part first, and that part is used before the rest has arrived.
module p6_icache #(parameter int SETS = 64) (
    input  logic          clk, rst_n,
    input  logic          v, cache_req,
    output logic          code_empty,
    input  logic [35:4]   pa,
    output logic          hit,
    output logic [127:0]  d,
    // Second-level cache
    output logic          rq_v,
    output logic [35:3]   rq_pa,
    input  logic          rq_ready,
    input  logic          rs_v,
    input  logic [1:0]    rs_chunk,
    input  logic [63:0]   rs_d,
    // Line written by a processor
    input  logic          inv,
    input  logic [35:5]   inv_pa
);
    localparam int TAG = 5 + $clog2(SETS);
    logic [35:TAG] tg [SETS][4];
    logic [3:0]   vl [SETS];
    logic [255:0] da [SETS][4];
    logic [2:0]   lru [SETS];                      // tree
    logic         bv, sent, drop;                // the line that is being read
    logic [35:4]  ba;
    logic [3:0]   got;
    logic [255:0] bd;
    logic [1:0]   w, rw, bw;                     // way of a hit, to replace now, of the line that is being read
    logic         ch;
    always_comb begin
        ch = 0; w = 0;
        for (int i = 0; i < 4; i++) if (vl[pa[TAG-1:5]][i] && tg[pa[TAG-1:5]][i] == pa[35:TAG]) begin ch = 1; w = 2'(i); end
        d = pa[4] ? da[pa[TAG-1:5]][w][255:128] : da[pa[TAG-1:5]][w][127:0];
        hit = ch && !(inv && inv_pa == pa[35:5]);
        if (bv && !drop && !(inv && inv_pa == pa[35:5]) && ba[35:5] == pa[35:5] && got[{pa[4], 1'b0}] && got[{pa[4], 1'b1}]) begin
            hit = 1; d = pa[4] ? bd[255:128] : bd[127:0];
        end
        rw = lru[pa[TAG-1:5]][0] ? {1'b1, lru[pa[TAG-1:5]][2]} : {1'b0, lru[pa[TAG-1:5]][1]};
        for (int i = 0; i < 4; i++) if (!vl[pa[TAG-1:5]][i]) rw = 2'(i);
    end
    assign code_empty = !bv;
    assign rq_v = bv && !sent;
    assign rq_pa = {ba, 1'b0};
    always_ff @(posedge clk) begin
        // The way is chosen at the miss, before other lines are used. The access that waits for the line marks it
        if (v && !hit && !bv && !cache_req) begin
            bv <= 1; sent <= 0; drop <= 0; got <= 0; ba <= pa; bw <= rw;
        end
        if (rq_v && rq_ready) sent <= 1;
        if (rs_v) begin got[rs_chunk] <= 1; bd[64*rs_chunk +: 64] <= rs_d; end
        if (v && ch) begin
            lru[pa[TAG-1:5]][0] <= !w[1];
            if (w[1]) lru[pa[TAG-1:5]][2] <= !w[0]; else lru[pa[TAG-1:5]][1] <= !w[0];
        end
        if (bv && (&got)) begin
            bv <= 0;
            if (!drop && !(inv && inv_pa == ba[35:5])) begin
                tg[ba[TAG-1:5]][bw] <= ba[35:TAG]; da[ba[TAG-1:5]][bw] <= bd; vl[ba[TAG-1:5]][bw] <= 1;
            end
        end
        if (inv) begin
            for (int i = 0; i < 4; i++) if (tg[inv_pa[TAG-1:5]][i] == inv_pa[35:TAG]) vl[inv_pa[TAG-1:5]][i] <= 0;
            if (bv && ba[35:5] == inv_pa) drop <= 1;
        end
        // Drain outstanding responses without installing their data.
        if (cache_req) begin
            if (bv) drop <= 1;
            for (int i = 0; i < SETS; i++) vl[i] <= 0;
        end
        if (!rst_n) begin bv <= 0; for (int i = 0; i < SETS; i++) begin vl[i] <= 0; lru[i] <= 0; end end
    end
endmodule
