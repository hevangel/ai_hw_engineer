// Branch prediction (OPT 2.2.3, FOG 3.3): a 512-entry branch target buffer of
// 32 sets and 16 ways, a 4-bit history for each branch, pattern tables of
// two-bit counters and a return stack. A lookup covers one 16-byte block and
// finds the first branch in it that is predicted taken.
//
// History comes in two copies. The speculative one moves at prediction, so
// that a short loop sees its own last iterations; a misprediction falls back
// to the copy made from executed branches (ASSUMPTION P3).
module p6_bpu
    import p6_pkg::*;
(
    input  logic         clk, rst_n,
    // Lookup, answered in the next clock
    input  logic         req,
    input  logic [31:0]  req_la,                 // first byte wanted
    output logic         hit,                    // a branch is predicted taken
    output logic [3:0]   hit_off,                // its last byte
    output logic [31:0]  hit_tgt,
    output logic [15:0]  known,                  // last bytes of branches with an entry, up to that one
    output logic [1:0]   rsp,                    // return stack position after the block
    input  logic         use_v,                  // the answer is used: move histories and return stack
    output logic [1:0]   rsp_b,                  // ... and before it
    input  logic         push_v,                 // call found by the decoder without an entry
    input  logic [1:0]   push_ix,
    input  logic [31:0]  push_la,
    // Executed branch
    input  logic         up_v,
    input  logic [31:0]  up_la,                  // last byte
    input  logic [31:0]  up_tgt,
    input  btype_t       up_type,
    input  logic         up_taken,
    // Misprediction
    input  logic         restart,
    input  logic [1:0]   restart_rsp
);
    typedef struct packed {
        logic        v;
        logic [22:0] tag;
        logic [3:0]  off;
        btype_t      ty;
        logic [31:0] tgt;
        logic [3:0]  hist, spec;
        logic        sv;                         // speculative history is in use
    } btb_t;
    btb_t        btb [32][16];
    logic [1:0]  pht [32][16];
    logic [3:0]  vict [32];                      // ASSUMPTION P5: round robin
    logic [31:0] rs [4];                         // ASSUMPTION P4: four entries
    logic [1:0]  sp;

    logic        rv;
    logic [31:0] la;
    logic [15:0] way_v, way_t;                   // entries of this block; those predicted taken
    logic [3:0]  way;
    btb_t [15:0] s;
    always_comb begin
        way_v = 0; way_t = 0; hit = 0; hit_off = 15; hit_tgt = 0; way = 0; known = 0;
        for (int w = 0; w < 16; w++) begin
            s[w] = btb[la[8:4]][w];
            way_v[w] = rv && s[w].v && s[w].tag == la[31:9] && s[w].off >= la[3:0];
            way_t[w] = way_v[w] && (s[w].ty != BT_COND || pht[la[8:4]][s[w].sv ? s[w].spec : s[w].hist][1]);
            if (way_t[w] && (!hit || s[w].off < hit_off)) begin
                hit = 1; hit_off = s[w].off; way = 4'(w);
            end
        end
        for (int w = 0; w < 16; w++) if (way_v[w] && s[w].off <= hit_off) known[s[w].off] = 1;
        rsp_b = sp;
        hit_tgt = s[way].ty == BT_RET ? rs[sp] : s[way].tgt;
        rsp = !hit ? sp : s[way].ty == BT_CALL ? sp + 2'd1 : s[way].ty == BT_RET ? sp - 2'd1 : sp;
    end

    // Update by executed branches
    logic [15:0] um;
    logic [3:0]  uw;
    logic        uh;
    always_comb begin
        uh = 0; uw = vict[up_la[8:4]];
        for (int w = 0; w < 16; w++) begin
            um[w] = btb[up_la[8:4]][w].v && btb[up_la[8:4]][w].tag == up_la[31:9] && btb[up_la[8:4]][w].off == up_la[3:0];
            if (um[w]) begin uh = 1; uw = 4'(w); end
        end
    end
    function automatic logic [1:0] step(input logic [1:0] c, input logic t);
        return t ? (c == 3 ? 2'd3 : c + 2'd1) : (c == 0 ? 2'd0 : c - 2'd1);
    endfunction

    always_ff @(posedge clk) begin
        rv <= req; la <= req_la;
        if (use_v && rv && !restart) begin
            for (int w = 0; w < 16; w++) if (way_v[w] && s[w].off <= hit_off && s[w].ty == BT_COND) begin
                btb[la[8:4]][w].spec <= {s[w].sv ? s[w].spec[2:0] : s[w].hist[2:0], way_t[w]};
                btb[la[8:4]][w].sv <= 1;
            end
            sp <= rsp;
            if (hit && s[way].ty == BT_CALL) rs[sp + 2'd1] <= {la[31:4], hit_off} + 32'd1;
        end
        if (up_v) begin
            if (uh) begin
                btb[up_la[8:4]][uw].ty <= up_type;
                if (up_taken) btb[up_la[8:4]][uw].tgt <= up_tgt;
                if (up_type == BT_COND) begin
                    btb[up_la[8:4]][uw].hist <= {btb[up_la[8:4]][uw].hist[2:0], up_taken};
                    pht[up_la[8:4]][btb[up_la[8:4]][uw].hist] <= step(pht[up_la[8:4]][btb[up_la[8:4]][uw].hist], up_taken);
                end
            end else begin
                // Every branch gets an entry the first time it runs (FOG 3.3)
                btb[up_la[8:4]][uw] <= '{v: 1'b1, tag: up_la[31:9], off: up_la[3:0], ty: up_type, tgt: up_tgt,
                                         hist: {4{up_taken}}, spec: 4'b0, sv: 1'b0};
                pht[up_la[8:4]][{4{up_taken}}] <= up_taken ? 2'd2 : 2'd1;
                vict[up_la[8:4]] <= vict[up_la[8:4]] + 4'd1;
            end
        end
        // After the prediction of this clock, which is younger and is dropped
        if (push_v) rs[push_ix] <= push_la;
        if (restart) begin
            for (int i = 0; i < 32; i++) for (int w = 0; w < 16; w++) btb[i][w].sv <= 0;
            sp <= restart_rsp;
        end
        if (!rst_n) begin
            rv <= 0; sp <= 0;
            for (int i = 0; i < 32; i++) begin
                vict[i] <= 0;
                for (int w = 0; w < 16; w++) begin btb[i][w] <= '0; pht[i][w] <= 2'd1; end
            end
        end
    end
endmodule
