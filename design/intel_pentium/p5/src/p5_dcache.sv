// Data cache: 8 KiB, two ways, 32-byte lines, write-back with the MESI
// protocol (Intel 241428-003 ch. 3 and 18). It is physically tagged and
// indexed by address bits 11:5.
//
//  * Two pipe ports (U and V) read and write hit lines in the EX clock.
//    p5_core keeps simultaneous accesses in different 4-byte banks.
//  * One sequencer port serves misses, uncacheable, split and locked
//    accesses, page walks and microcode, and moves data over the bus.
//  * Snoops from the bus change the state in the clock they are looked up;
//    a snoop hitting a modified line writes it back over a path of its own,
//    which works while another request waits for the bus (sec. 3.4, the
//    external snoop write-back buffer).
//
// Policy: no write allocate; a write hit in S goes to the bus and may gain
// E (WB/WT# high, PWT low); CR0.CD stops new fills; CD and NW together keep
// writes that hit out of the bus. Locked accesses first write back and
// invalidate the lines they hit, then use the bus.
// ASSUMPTION: replacement is LRU, preferring invalid ways; a modified victim
// is written back before the fill; a sequencer access that crosses a
// quadword is two accesses, low addresses first.
module p5_dcache (
    input  logic clk, rst_n,
    input  logic cd, nw,
    // pipe ports: address is physical, within one line
    input  logic [1:0][31:0] p_addr,
    input  logic [1:0] p_wt,                 // page write-through (PWT)
    output logic [1:0] p_hit, p_wr_ok,       // readable; writable without a bus cycle
    output logic [1:0][31:0] p_rdata,
    output logic [31:0] p_rhi,               // U: bytes 4 to 7 of an x87 operand
    input  logic [1:0] p_use, p_we,          // the access completes; it is a store
    input  logic [1:0][1:0] p_size,
    input  logic [1:0][31:0] p_wdata,
    input  logic [31:0] p_whi,
    // sequencer port
    input  logic lock_hold, req_clean,
    input  logic req, req_write, req_lock, req_pcd, req_pwt,
    input  logic [3:0] req_bytes,
    input  logic [31:0] req_addr,
    input  logic [63:0] req_wdata,
    output logic ready,
    output logic [63:0] rdata,
    // stores leaving this module: code cache coherence
    output logic [2:0] st_valid,
    output logic [2:0][31:5] st_line,
    // code fetch coherence: the line is modified here and must go out first
    input  logic c_req,
    input  logic [31:5] c_line_addr,
    output logic c_dirty,
    // WBINVD, INVD, FLUSH#
    input  logic flush_req, flush_wb,
    output logic flush_done,
    // external snoop, one clock
    input  logic snp_valid, snp_inv,
    input  logic [31:5] snp_addr,
    output logic snp_hit, snp_mod,
    output logic snp_pending,                // the write-back of a snooped line is due
    output logic s_req,                      // and its line is ready for the bus
    output logic [255:0] s_wline,
    output logic [31:5] s_addr,
    input  logic s_done,
    // bus client
    output logic b_req, b_write, b_line, b_cacheable, b_lock, b_pcd, b_pwt,
    output logic [31:3] b_addr,
    output logic [7:0] b_be,
    output logic [63:0] b_wdata,
    output logic [255:0] b_wline,
    input  logic b_active,                   // the request is on the bus
    input  logic b_done, b_filled, b_wb,     // KEN# accepted the fill; WB/WT# level
    input  logic [63:0] b_rdata,
    input  logic [255:0] b_rline
);
    typedef enum logic [1:0] {I, S, E, M} mesi_t;
    typedef enum logic [2:0] {IDLE, FILL, RD, WR, WB, FLUSH, DONE} state_t;
    state_t state;
    logic [255:0] data0 [128], data1 [128];
    logic [19:0] tag0 [128], tag1 [128];
    mesi_t st0 [128], st1 [128];
    logic [127:0] lru;                       // 1: way 1 is the victim

    function automatic logic [31:0] pick(input logic [255:0] l, input logic [4:0] o);
        pick = 32'(l >> {o, 3'b000});
    endfunction

    // ---------------- pipe ports ----------------
    logic [1:0] w1;                          // hit way
    logic [1:0][6:0] pidx;
    logic hold;                              // coherence work this clock
    assign hold = snp_valid || snp_pending || flush_req || state != IDLE;
    always_comb begin
        for (int i = 0; i < 2; i++) begin
            mesi_t s;
            logic h0, h1;
            pidx[i] = p_addr[i][11:5];
            h0 = st0[pidx[i]] != I && tag0[pidx[i]] == p_addr[i][31:12];
            h1 = st1[pidx[i]] != I && tag1[pidx[i]] == p_addr[i][31:12];
            s = h0 ? st0[pidx[i]] : h1 ? st1[pidx[i]] : I;
            w1[i] = !h0;
            p_hit[i] = (h0 || h1) && !hold;
            p_wr_ok[i] = (s == E || s == M) && !hold && !p_wt[i];
            p_rdata[i] = pick(h0 ? data0[pidx[i]] : data1[pidx[i]], p_addr[i][4:0]);
        end
        p_rhi = pick(w1[0] ? data1[pidx[0]] : data0[pidx[0]], p_addr[0][4:0] + 5'd4);
    end

    // ---------------- sequencer port ----------------
    logic [3:0] got;                         // bytes finished
    logic [31:0] a;                          // address of the current piece
    logic [3:0] n;                           // bytes in this piece
    logic [7:0] be;
    logic [63:0] wq;                         // write data on quadword lanes
    logic [6:0] ix;
    logic h0, h1, way;
    mesi_t hs;
    logic [255:0] hline;
    logic victim, cacheable;
    logic [63:0] acc;
    logic clean;                             // locked operand no longer cached
    always_comb begin
        a = req_addr + {28'b0, got};
        n = req_bytes - got;
        if (n > 4'd8 - {1'b0, a[2:0]}) n = 4'd8 - {1'b0, a[2:0]};
        be = 8'(((9'd1 << n) - 9'd1) << a[2:0]);
        wq = (req_wdata >> {got[2:0], 3'b000}) << {a[2:0], 3'b000};
        ix = a[11:5];
        h0 = st0[ix] != I && tag0[ix] == a[31:12];
        h1 = st1[ix] != I && tag1[ix] == a[31:12];
        way = !h0;
        hs = h0 ? st0[ix] : h1 ? st1[ix] : I;
        hline = h0 ? data0[ix] : data1[ix];
        victim = st0[ix] != I && (st1[ix] == I || lru[ix]);
        cacheable = !cd && !req_pcd && !req_lock;
    end

    // code fetch lookup
    logic [6:0] cx;
    logic cd0, cd1;
    assign cx = c_line_addr[11:5];
    assign cd0 = st0[cx] == M && tag0[cx] == c_line_addr[31:12];
    assign cd1 = st1[cx] == M && tag1[cx] == c_line_addr[31:12];
    assign c_dirty = c_req && (cd0 || cd1);

    // snoop lookup
    logic [6:0] sx;
    logic s0, s1, pinv;
    assign sx = snp_addr[11:5];
    assign s0 = st0[sx] != I && tag0[sx] == snp_addr[31:12];
    assign s1 = st1[sx] != I && tag1[sx] == snp_addr[31:12];
    // A line being filled answers as well (sec. 6.4.3).
    logic s_fill;
    assign s_fill = state == FILL && snp_addr == a[31:5];
    assign snp_hit = s0 || s1 || s_fill;
    assign snp_mod = (s0 && st0[sx] == M) || (s1 && st1[sx] == M);

    // line write-back
    typedef enum logic [1:0] {W_REPL, W_FLUSH, W_CODE} why_t;
    why_t why;
    logic wbway;
    logic [6:0] wbx, fx;
    logic fway, fill_kill, fill_share, fill_way;
    logic px0, px1, sway;
    assign px0 = st0[s_addr[11:5]] == M && tag0[s_addr[11:5]] == s_addr[31:12];
    assign px1 = st1[s_addr[11:5]] == M && tag1[s_addr[11:5]] == s_addr[31:12];

    function automatic logic [255:0] merge(input logic [255:0] l, input logic [1:0] q, input logic [7:0] m, input logic [63:0] v);
        merge = l;
        for (int i = 0; i < 8; i++) if (m[i]) merge[{q, 3'(i), 3'b000} +: 8] = v[8*i +: 8];
    endfunction
    task automatic set_state(input logic w, input logic [6:0] x, input mesi_t s);
        if (w) st1[x] <= s;
        else st0[x] <= s;
    endtask
    task automatic start_wb(input logic w, input logic [6:0] x, input why_t y);
        b_req <= 1; b_write <= 1; b_line <= 1; b_cacheable <= 1; b_lock <= 0; b_pcd <= 0; b_pwt <= 0;
        b_be <= 8'hff;
        b_addr <= {w ? tag1[x] : tag0[x], x, 2'b0};
        b_wline <= w ? data1[x] : data0[x];
        wbway <= w; wbx <= x; why <= y;
        state <= WB;
    endtask
    // One quadword or a line fill for the current piece.
    task automatic start_bus(input logic wr, input logic line);
        b_req <= 1; b_write <= wr; b_line <= line; b_cacheable <= line; b_lock <= req_lock;
        b_pcd <= req_pcd; b_pwt <= req_pwt;
        b_addr <= a[31:3]; b_be <= be; b_wdata <= wq;
    endtask
    task automatic piece_done(input logic [63:0] quad);
        acc <= acc | ((quad >> {a[2:0], 3'b000}) & ((64'd1 << {n, 3'b000}) - 64'd1)) << {got[2:0], 3'b000};
        got <= got + n;
        state <= got + n == req_bytes ? DONE : IDLE;
    endtask
    assign ready = state == DONE;
    assign rdata = acc;

    logic s_store;                           // sequencer store commits in this clock
    assign s_store = state == IDLE && !snp_pending && !snp_valid && !flush_req && !(c_dirty && !lock_hold) && req && req_write;
    always_comb begin
        st_valid = {s_store, p_we};
        st_line[0] = p_addr[0][31:5];
        st_line[1] = p_addr[1][31:5];
        st_line[2] = a[31:5];
        if (state == WR && b_done) st_valid[2] = 1;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < 128; i++) begin st0[i] <= I; st1[i] <= I; end
            lru <= '0;
            state <= IDLE;
            got <= 0; acc <= 0; clean <= 0;
            b_req <= 0; b_write <= 0; b_line <= 0; b_cacheable <= 0; b_lock <= 0; b_pcd <= 0; b_pwt <= 0;
            b_addr <= 0; b_be <= 0; b_wdata <= 0; b_wline <= 0;
            snp_pending <= 0; s_req <= 0; s_wline <= 0; s_addr <= 0; sway <= 0; pinv <= 0;
            why <= W_REPL; wbway <= 0; wbx <= 0;
            fx <= 0; fway <= 0; fill_kill <= 0; fill_share <= 0; fill_way <= 0;
            flush_done <= 0;
        end else begin
            flush_done <= 0;
            // Pipe hits
            for (int i = 0; i < 2; i++) if (p_hit[i]) begin
                if (p_use[i]) lru[pidx[i]] <= !w1[i];
                if (p_we[i]) begin
                    for (int b = 0; b < 4; b++) if (b == 0 || (b == 1 && p_size[i] != 0) || p_size[i][1]) begin
                        if (w1[i]) data1[pidx[i]][{p_addr[i][4:0] + 5'(b), 3'b000} +: 8] <= p_wdata[i][8*b +: 8];
                        else data0[pidx[i]][{p_addr[i][4:0] + 5'(b), 3'b000} +: 8] <= p_wdata[i][8*b +: 8];
                    end
                    if (i == 0 && p_size[0] == 3) for (int b = 0; b < 4; b++) begin
                        if (w1[0]) data1[pidx[0]][{p_addr[0][4:0] + 5'(b) + 5'd4, 3'b000} +: 8] <= p_whi[8*b +: 8];
                        else data0[pidx[0]][{p_addr[0][4:0] + 5'(b) + 5'd4, 3'b000} +: 8] <= p_whi[8*b +: 8];
                    end
                    set_state(w1[i], pidx[i], M);
                end
            end
            case (state)
                IDLE: if (snp_valid || snp_pending) ;        // the state changes below
                else if (c_dirty && !lock_hold) start_wb(cd1, cx, W_CODE);
                else if (flush_req && !flush_done) begin
                    fx <= 0; fway <= 0;
                    state <= FLUSH;
                end else if (req) begin
                    if (req_lock && !clean) begin
                        // First pass over the operand: its lines leave the cache
                        // before the first locked cycle.
                        if (hs == M) start_wb(way, ix, W_CODE);
                        else begin
                            if (hs != I) set_state(way, ix, I);
                            if (got + n == req_bytes) begin
                                got <= 0;
                                clean <= 1;
                                if (req_clean) state <= DONE;   // no bus cycle: both pages first
                            end else got <= got + n;
                        end
                    end else if (!req_write) begin
                        if (hs != I) begin
                            lru[ix] <= !way;
                            piece_done(64'(hline >> {a[4:3], 6'b0}));
                        end else if (cacheable && (victim ? st1[ix] : st0[ix]) == M) start_wb(victim, ix, W_REPL);
                        else begin
                            start_bus(1'b0, cacheable);
                            fill_kill <= 0; fill_share <= 0; fill_way <= victim;
                            state <= cacheable ? FILL : RD;
                        end
                    end else begin
                        if (hs != I) begin
                            lru[ix] <= !way;
                            if (way) data1[ix] <= merge(data1[ix], a[4:3], be, wq);
                            else data0[ix] <= merge(data0[ix], a[4:3], be, wq);
                        end
                        if ((hs == E || hs == M) && !req_pwt) begin
                            set_state(way, ix, M);
                            piece_done(64'd0);
                        end else if (hs != I && cd && nw) piece_done(64'd0);
                        else begin
                            start_bus(1'b1, 1'b0);
                            state <= WR;
                        end
                    end
                end
                FILL: if (b_done) begin
                    b_req <= 0;
                    if (b_filled && !fill_kill && !(snp_valid && s_fill && snp_inv)) begin
                        if (fill_way) begin data1[ix] <= b_rline; tag1[ix] <= a[31:12]; end
                        else begin data0[ix] <= b_rline; tag0[ix] <= a[31:12]; end
                        set_state(fill_way, ix, b_wb && !req_pwt && !fill_share && !(snp_valid && s_fill) ? E : S);
                        lru[ix] <= !fill_way;
                    end
                    piece_done(b_rdata);
                end
                RD: if (b_done) begin b_req <= 0; piece_done(b_rdata); end
                WR: if (b_done) begin
                    b_req <= 0;
                    if (hs == S && b_wb && !req_pwt) set_state(way, ix, E);
                    // A write-through page aliasing a modified line: memory is
                    // current only for these bytes, so the line stays modified.
                    piece_done(64'd0);
                end
                WB: if (b_done) begin
                    b_req <= 0;
                    set_state(wbway, wbx, I);
                    state <= why == W_FLUSH ? FLUSH : IDLE;
                end
                FLUSH: if (snp_valid || snp_pending) ;
                else if (flush_wb && (fway ? st1[fx] : st0[fx]) == M) start_wb(fway, fx, W_FLUSH);
                else begin
                    set_state(fway, fx, I);
                    fway <= !fway;
                    if (fway) fx <= fx + 7'd1;
                    if (fway && &fx) begin
                        flush_done <= 1;
                        state <= IDLE;
                    end
                end
                DONE: begin                          // the requester sees ready
                    got <= 0;
                    acc <= 0;
                    clean <= 0;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
            // External snoop. A modified line stays M until it is written back.
            if (snp_valid) begin
                if (snp_mod) begin
                    snp_pending <= 1;
                    s_addr <= snp_addr;
                    pinv <= snp_inv;
                end else if (s0 || s1) set_state(s1, sx, snp_inv ? I : S);
                if (s_fill) begin
                    if (snp_inv) fill_kill <= 1;
                    else fill_share <= 1;
                end
            end
            // Its write-back. The line may have left the cache meanwhile. If it is
            // on the bus already, that write-back serves the snoop (Fig. 6-28).
            if (snp_pending && !s_req) begin
                if (state == WB && (b_done || (b_active && wbway == !px0 && wbx == s_addr[11:5]))) ;
                else if (px0 || px1) begin
                    s_req <= 1;
                    s_wline <= px0 ? data0[s_addr[11:5]] : data1[s_addr[11:5]];
                    sway <= !px0;
                end else snp_pending <= 0;
            end else if (s_done) begin
                s_req <= 0;
                snp_pending <= 0;
                set_state(sway, s_addr[11:5], pinv ? I : S);
                // A replacement or flush of the same line, still waiting for
                // the bus, is not needed any more.
                if (state == WB && wbway == sway && wbx == s_addr[11:5]) begin
                    b_req <= 0;
                    state <= why == W_FLUSH ? FLUSH : IDLE;
                end
            end
        end
    end
endmodule
