// Accesses past the caches, one at a time: loads, tables of the walker, and the right of a store to enter the write buffers
// (specification 9.6). A line that the caches may have is removed from them first (ASSUMPTION A42).
module k7_unc
    import k7_pkg::*;
(
    input  logic              clk, rst_n,
    // LS2: a load, or a store that needs its line removed
    input  logic              ls_v,
    input  logic [4:0]        ls_i,
    input  try_t              ls_a,
    input  logic              ls_strict,        // UC or CD
    input  logic              keep,             // entry `h_i` still needs it
    input  logic              took,             // the store has entered a write buffer
    output logic              h_v, h_st,        // the data are here; the store may enter
    output logic [4:0]        h_i,
    output logic [63:0]       h_d,
    // Walker
    input  logic              wk_v, wk_set,
    input  mem_t              wk_mem,
    input  logic [35:3]       wk_a,
    input  logic [63:0]       wk_or,
    input  logic [7:0]        wk_be,
    output logic              wk_go, wk_done,
    output logic [63:0]       wk_d,
    // Remove a line and keep it out until `fl_v` falls
    output logic              fl_v,
    output pline_t            fl_line,
    input  logic              fl_done,
    // Write buffers
    input  logic [3:0]        wb_v,
    input  pline_t [3:0]      wb_line,
    input  logic              wb_empty,
    output logic              close,
    output logic              x_hold, x_v,
    output part_t             x,
    output logic [2:0]        x_n,
    output logic [7:0]        x_be,
    output logic [63:0]       x_d,
    input  logic              x_idle, x_go,
    // System: one read at a time
    output logic              ur_v,
    output part_t             ur,
    input  logic              ur_ready,
    input  logic              ua_v,
    input  logic [63:0]       ua_d
);
    typedef enum logic [2:0] {IDLE, REMOVE, BUFS, ASK, DATA, WRITE, HOLD, FREE} st_t;
    st_t         st;
    logic        walk, set, strict, part, dead, was;    // was: a line is kept out
    logic        store;
    try_t        a;
    logic [7:0]  wbe;
    logic [63:0] low;
    logic [4:0]  i;
    logic [35:3] at;
    logic [15:0] be;
    logic [7:0]  b;
    mem_t        m;
    logic        held, two;
    always_comb begin
        be   = bytes_of(a.lin[2:0], a.msz);
        two  = be[15:8] != '0;
        at   = {a.page[part], part ? 9'(a.lin[11:3] + 9'd1) : a.lin[11:3]};
        b    = walk ? wbe : part ? be[15:8] : be[7:0];
        m    = a.mem[part];
        held = 1'b0;
        for (int k = 0; k < 4; k++) if (wb_v[k] && wb_line[k] == at[35:6]) held = 1'b1;
        wk_go = st == IDLE && wk_v;
        fl_v    = (st == REMOVE && m.t != T_UC) || was;     // it stays until `fl_done`
        fl_line = at[35:6];
        // ASSUMPTION A44: only the bytes of the load
        ur_v = st == ASK;
        ur   = part_of(at, b, !m.rd);
        close = st == BUFS && (strict || held);
        x_hold = set && (st inside {ASK, DATA, WRITE} || (st == BUFS && !held));
        x_v  = st == WRITE;
        x    = part_of(at, b, !m.wr);
        x_n  = at[5:3]; x_be = b; x_d = low | a.sd;
        h_v  = st == HOLD; h_st = store; h_i = i;
        wk_d = low;
    end
    always_ff @(posedge clk) begin
        wk_done <= 1'b0;
        if (!walk && st != IDLE && !keep) dead <= 1'b1;
        unique case (st)
            IDLE: begin
                part <= 1'b0; dead <= 1'b0; was <= 1'b0; set <= 1'b0; strict <= 1'b0;
                if (wk_v) begin
                    walk <= 1'b1; store <= 1'b0; set <= wk_set; wbe <= wk_be;
                    a <= '{lin: {20'd0, wk_a[11:3], 3'd0}, msz: 3'd3, page: {2{wk_a[35:12]}}, mem: {2{wk_mem}}, sd: wk_or, default: '0};
                    st <= wk_mem.t == T_UC ? BUFS : REMOVE;
                end else if (ls_v) begin
                    walk <= 1'b0; store <= !ls_a.load; strict <= ls_strict;
                    a <= ls_a; i <= ls_i;
                    if (!ls_a.load) part <= ls_a.half;
                    st <= REMOVE;
                end
            end
            // UC of an MTRR: nobody has the line. OPT table 15
            REMOVE: if (m.t == T_UC) st <= BUFS;
                    else begin was <= 1'b1; if (fl_done) st <= store ? HOLD : BUFS; end
            BUFS: if ((strict ? wb_empty : !held) && (!set || x_idle)) st <= ASK;
            ASK: if (ur_ready) st <= DATA;
            DATA: if (ua_v) begin
                low <= ua_d;
                if (walk) begin
                    st <= set ? WRITE : FREE;
                    wk_done <= !set;
                end else begin
                    // The two parts of an access
                    if (part) begin h_d <= 64'({ua_d, low} >> {a.lin[2:0], 3'd0}); st <= HOLD; end
                    else begin h_d <= ua_d >> {a.lin[2:0], 3'd0}; st <= two ? FREE : HOLD; end
                    was <= 1'b0;
                end
            end
            WRITE: if (x_go) begin wk_done <= 1'b1; st <= FREE; end
            HOLD: if (dead || !keep || (store && took)) st <= FREE;
            FREE: begin
                was <= 1'b0;
                if (!was && !fl_done) begin
                    st <= IDLE;
                    if (!walk && !store && two && !part && !dead) begin part <= 1'b1; st <= REMOVE; end
                end
            end
            default: st <= IDLE;
        endcase
        if (!rst_n) begin st <= IDLE; was <= 1'b0; wk_done <= 1'b0; set <= 1'b0; strict <= 1'b0; walk <= 1'b0; end
    end
endmodule
