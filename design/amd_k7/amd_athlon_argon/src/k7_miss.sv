// Miss buffers for six lines of the D-cache and two of the I-cache, victims, probes: everything that moves whole lines
// (specification 9.3, 9.5 and 9.6).
//
// Before a line is read, it is looked for in the other places of the D-cache, and in the other L1 cache, and removed there.
module k7_miss
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    // From the ports of the D-cache in RESP
    input  logic [1:0]         rq_v, rq_mod,    // the line will be written
    input  logic [1:0]         rq_up,           // the line is there, but must not be written
    input  logic [1:0]         rq_move,         // the line may be taken from another place in the D-cache
    input  logic               rq_alone,        // new lines only for who may move them (ASSUMPTION A38)
    input  logic [1:0]         rq_sh, rq_io,    // only to share: WT and WP; from a device
    input  pline_t [1:0]       rq_line,
    input  logic [1:0][14:12]  rq_col,          // of the linear address
    output logic [1:0]         rq_got,          // buffer `rq_id` has it or will have it
    output logic [1:0][2:0]    rq_id,
    output logic [5:0]         ready,           // what waited for this buffer may try again
    output logic               free, free1,     // two or more are free; one is
    output logic               gave_up,         // somebody has not got its line because it may not move it
    // Whole lines in the D-cache
    output logic               ln_v,
    output dline_t             ln,              // valid from the grant until it is done
    input  logic               ln_go,           // granted, in S
    input  logic               ln_r,            // done, in $
    input  logic               ln_hit, ln_m,
    input  moesi_t             ln_st,
    input  pline_t             ln_a,
    input  logic [511:0]       ln_d,
    output pline_t             look,
    input  logic               found,
    input  logic [8:0]         found_set,
    // I-cache: its two misses
    input  logic [1:0]         im_v,            // until the line is in the cache
    input  pline_t [1:0]       im_line,
    input  logic [1:0]         im_nc, im_io,    // past the caches; from a device
    output pline_t             im_ask,          // do accesses to this line wait in LS2?
    input  logic               im_busy,
    output logic               im_dv,           // eight bytes of the line
    output logic               im_did,
    output logic [2:0]         im_dn,
    output logic [63:0]        im_d,
    output logic               ic_inv,          // remove this line
    output pline_t             ic_line,
    // Uncached accesses: remove a line everywhere and keep it out until `fl_v` falls
    input  logic               fl_v,
    input  pline_t             fl_line,
    output logic               fl_done,
    // A WT store enters the write buffers if `wt_ok`, and its line leaves the I-cache. `look` is for it then
    input  logic               wt_v,
    input  pline_t             wt_line,
    output logic               wt_ok,
    // Lines in the write buffers; the open one that somebody waits for
    input  logic [7:0]         wb_v,
    input  pline_t [7:0]       wb_line,
    input  logic               wb_open,
    input  pline_t             wb_last,
    output logic               wb_close,
    // Memory side: requests, answers, written lines, probes
    output logic               mr_v,
    output cmd_t               mr_cmd,
    output logic [3:0]         mr_id,           // 0 to 5: data, 6 and 7: code, 8: C_FLUSH
    output pline_t             mr_line,
    output logic               mr_io,
    input  logic               mr_ready,
    input  logic               ma_v,
    input  logic [3:0]         ma_id,
    input  logic [2:0]         ma_n,
    input  logic [63:0]        ma_d,
    input  moesi_t             ma_st,           // C_UP: M if the right was given
    output logic               mw_v, mw_probe,  // mw_probe: the answer to a probe, not for memory
    output logic               mw_sh,           // state O
    output pline_t             mw_line,
    output logic [2:0]         mw_n,
    output logic [63:0]        mw_d,
    input  logic               mw_ready,
    input  logic               pb_v, pb_inv,    // remove, else share
    input  logic               pb_rd,           // the data are wanted even if unchanged
    input  moesi_t             pb_to,           // for a line that stays: as `st` of L_SHARE in k7_dcache.sv
    input  pline_t             pb_line,
    output logic               pb_done, pb_hit, pb_data,    // pb_data: the line follows
    output moesi_t             pb_st,           // before
    // WBINVD and INVD without the L2: every line of the D-cache leaves (specification 8.18)
    input  logic               all_v, all_drop, // until `all_done`; nothing is written back. Not with the L2
    output logic               all_done,
    // A locked instruction (specification 9.11): nothing new begins; nothing is under way
    input  logic               keep,
    output logic               steady,
    output pm_ms_t             pm,
    // LS2: loads of this line have to be done again (specification 9.10)
    output logic               sn_v,
    output pline_t             sn_line
);
    typedef enum logic [1:0] {M_LOOK, M_ASK, M_WAIT, M_FILL} mst_t;
    typedef struct packed {
        logic        v;
        mst_t        s;
        logic        mod, up, move, sh, io;
        pline_t      line;
        logic [14:12] col;
        logic [7:0]  got;
        moesi_t      st;
    } mab_t;
    mab_t [5:0]         m;
    logic [5:0][511:0]  md;
    // The state of the misses of the I-cache
    typedef enum logic [1:0] {IM_LOOK, IM_ASK, IM_WAIT, IM_DATA} ist_t;
    ist_t [1:0]         is;

    // ---- New misses ----
    logic [1:0]      im_go;                     // a miss of the I-cache is under way: the D-cache waits for its end
    logic [1:0]      alloc;
    logic [1:0][5:0] same;
    logic [5:0]      empty;
    always_comb begin
        logic [5:0] left;
        for (int i = 0; i < 6; i++) empty[i] = !m[i].v;
        left = empty;
        free1 = empty != '0;
        free = (empty & (empty - 6'd1)) != '0;                          // the last one is kept for the oldest access
        for (int p = 0; p < 2; p++) begin
            logic code;
            same[p] = '0; alloc[p] = 1'b0; rq_id[p] = '0; rq_got[p] = 1'b0;
            for (int i = 0; i < 6; i++) begin
                same[p][i] = m[i].v && m[i].line == rq_line[p];
                if (same[p][i]) rq_id[p] = 3'(i);
            end
            code = fl_v && fl_line == rq_line[p];
            for (int i = 0; i < 2; i++) code = code || (im_go[i] && im_line[i] == rq_line[p]);
            if (rq_v[p]) begin
                if (same[p] != '0) rq_got[p] = 1'b1;
                else if (p == 1 && alloc[0] && rq_line[1] == rq_line[0]) begin rq_got[1] = 1'b1; rq_id[1] = rq_id[0]; end
                else if ((rq_move[p] ? left : rq_alone ? '0 : left & (left - 6'd1)) != '0 && !code) begin
                    rq_got[p] = 1'b1; alloc[p] = 1'b1;
                    for (int i = 5; i >= 0; i--) if (left[i]) rq_id[p] = 3'(i);
                    left[rq_id[p]] = 1'b0;
                end
            end
        end
    end

    // ---- Look for a line, one at a time ----
    typedef enum logic [2:0] {N_IDLE, N_LOOK, N_REMOVE, N_DONE, N_LAND, N_SNOOP} nst_t;
    typedef enum logic [1:0] {F_DATA, F_CODE, F_PROBE, F_FLUSH} for_t;
    nst_t        ns;
    for_t        nf;
    logic [2:0]  ni;
    logic        ic;                            // the I-cache miss that is considered in this clock
    logic [8:0]  nset;
    logic        n_hit, n_data, n_inv, n_rd;
    moesi_t      n_to;
    moesi_t      n_st;
    logic        n_gone;                        // the caches lose the line, so probes will not be asked for here
    assign n_gone  = (nf == F_PROBE && n_inv) || nf == F_FLUSH || (nf == F_CODE && im_nc[ni[0]]);
    assign sn_v    = ns == N_SNOOP;
    pline_t      nl;
    assign sn_line = nl;
    // ---- Victims ----
    typedef struct packed {logic probe, sh; pline_t line;} vic_t;
    vic_t [7:0]        vq;
    logic [511:0]      vd [8];
    logic [2:0]        vh, vn;
    logic [3:0]        vc;
    logic [2:0]        vt;
    assign vt = vh + vc[2:0];
    function automatic logic waits(pline_t l);  // a victim of this line is not written yet
        waits = 1'b0;
        for (int i = 0; i < 8; i++) if (4'(3'(3'(i) - vh)) < vc && vq[i].line == l) waits = 1'b1;
    endfunction
    function automatic logic held(pline_t l);   // the write buffers have a part of it
        held = 1'b0;
        for (int i = 0; i < 8; i++) if (wb_v[i] && wb_line[i] == l) held = 1'b1;
    endfunction
    // Removal for an uncached access: L1, victims, then the L2
    typedef enum logic [2:0] {R_IDLE, R_LOOK, R_WRITE, R_ASK, R_WAIT, R_DONE} rst_t;
    rst_t rs;
    logic fl_ok;                                // no miss of the line is under way
    assign im_ask  = im_line[ic];
    assign fl_done = rs == R_DONE;
    logic code_ok, probe_ok;
    logic [1:0] im_on;                          // this miss of the I-cache is under way
    always_comb begin
        code_ok = im_v[ic] && is[ic] == IM_LOOK && !keep && !im_busy && !(fl_v && fl_line == im_line[ic]);
        fl_ok   = fl_v && rs == R_IDLE && !keep;
        probe_ok = pb_v && !keep && !waits(pb_line);
        for (int i = 0; i < 6; i++) begin
            if (m[i].v && m[i].line == im_line[ic]) code_ok = 1'b0;
            if (m[i].v && m[i].line == fl_line) fl_ok = 1'b0;
            if (m[i].v && m[i].line == pb_line && (m[i].s == M_FILL || m[i].got != '0)) probe_ok = 1'b0;
        end
        for (int i = 0; i < 2; i++) if (im_v[i] && im_line[i] == pb_line && is[i] == IM_DATA) probe_ok = 1'b0;
        for (int i = 0; i < 2; i++) if (im_on[i] && im_line[i] == fl_line) fl_ok = 1'b0;
    end

    // The buffers take turns: accesses that give up and come again must not keep the others from being looked for
    logic [2:0] last, turn;
    logic       turn_v;
    always_comb begin
        turn_v = 1'b0; turn = '0;
        for (int k = 6; k >= 1; k--) begin
            logic [3:0] i;
            i = 4'(last) + 4'(k);
            if (i >= 4'd6) i = i - 4'd6;
            if (m[i[2:0]].v && m[i[2:0]].s == M_LOOK && !keep) begin turn_v = 1'b1; turn = i[2:0]; end
        end
    end

    logic       l_fly, l_fill, l_act;           // l_act: chosen, the grant may come
    assign steady = ns == N_IDLE && !l_act;
    logic       l_out;                          // l_fill is set, too
    logic [10:0] out;                           // set and way that come next
    assign all_done = (!all_v || out[10]) && vc == '0;
    always_comb begin
        gave_up = ns == N_LOOK && !(l_act && l_fill) && found && nf == F_DATA && !m[ni].move;
        for (int p = 0; p < 2; p++) if (rq_v[p] && rq_move[p] && same[p][ni]) gave_up = 1'b0;       // it has just joined
    end

    // Before that, the I-cache waits for the D-cache
    always_comb for (int i = 0; i < 2; i++) im_on[i] = im_v[i] && (is[i] != IM_LOOK || (ns != N_IDLE && nf == F_CODE && ni[0] == 1'(i)));
    always_comb for (int i = 0; i < 2; i++)
        im_go[i] = im_on[i] || (im_v[i] && (ns == N_IDLE && code_ok && !fl_ok && ic == 1'(i)));

    // A WT store: nobody reads the line, and the victims do not have it
    always_comb begin
        wt_ok = !waits(wt_line) && ns != N_LOOK;
        for (int i = 0; i < 6; i++) if (m[i].v && m[i].line == wt_line) wt_ok = 1'b0;
        for (int i = 0; i < 2; i++) if (im_on[i] && im_line[i] == wt_line) wt_ok = 1'b0;
    end

    // ---- Whole lines: a fill, or the removal ----
    logic [2:0] l_id;
    logic [5:0] full;
    always_comb for (int i = 0; i < 6; i++) full[i] = m[i].v && m[i].s == M_FILL;
    assign ln_v = l_act && !l_fly;
    logic give;                                 // the line goes out
    assign give = (ln_m && !(l_out && all_drop)) || (!l_fill && nf == F_PROBE && n_rd && ln_hit);
    logic leave;
    assign leave = l_fly && ln_r && give && !(l_fill && !l_out && m[l_id].up);
    always_comb begin
        ln = '{v: 1'b1, op: L_FILL, set: {m[l_id].col, m[l_id].line[11:6]}, page: m[l_id].line[35:12], st: m[l_id].st, d: md[l_id]};
        if (m[l_id].up && !l_out) ln.op = L_UP;
        if (l_out) begin ln.op = L_OUT; ln.set = out[9:1]; end
        if (!l_fill) ln = '{v: 1'b1, op: nf == F_PROBE && !n_inv ? L_SHARE : L_CAST, set: nset, page: nl[35:12], st: n_to, d: '0};
        for (int i = 0; i < 6; i++) ready[i] = !m[i].v || (l_fly && l_fill && !l_out && l_id == 3'(i));
    end
    assign look    = ns == N_LOOK ? nl : wt_line;
    logic ln_inv;
    assign ln_inv  = ns == N_LOOK && (nf inside {F_DATA, F_FLUSH} || (nf == F_PROBE && n_inv));
    assign ic_line = ln_inv ? nl : wt_line;
    assign ic_inv  = ln_inv || wt_v;

    // ---- Requests ----
    logic       c_v, c_hold;
    logic [3:0] c_id, c_q;
    logic [2:0] c_last;                         // the last one that was taken
    always_comb begin
        c_v = 1'b0; c_id = '0; wb_close = 1'b0;
        // They take turns: a buffer that is free again and again must not keep the others waiting
        for (int k = 8; k >= 1; k--) begin
            logic [2:0] i;
            pline_t     l;
            i = c_last + 3'(k);
            l = i[2:1] == 2'b11 ? im_line[i[0]] : m[i].line;
            if (i[2:1] == 2'b11 ? im_v[i[0]] && is[i[0]] == IM_ASK : m[i].v && m[i].s == M_ASK) begin
                if (wb_open && wb_last == l) wb_close = 1'b1;
                if (!waits(l) && !held(l)) begin c_v = 1'b1; c_id = {1'b0, i}; end
            end
        end
        if (rs == R_ASK) begin c_v = 1'b1; c_id = 4'd8; end
        if (c_hold) begin c_v = 1'b1; c_id = c_q; end      // a request does not change until it is taken
        mr_v = c_v; mr_id = c_id;
        mr_line = m[c_id[2:0]].line; mr_io = m[c_id[2:0]].io;
        mr_cmd  = m[c_id[2:0]].up ? C_UP : m[c_id[2:0]].mod ? C_RDM : m[c_id[2:0]].sh ? C_RDS : C_RD;
        if (c_id[2:1] == 2'b11) begin mr_line = im_line[c_id[0]]; mr_io = im_io[c_id[0]]; mr_cmd = im_nc[c_id[0]] ? C_RDN : C_RDI; end
        if (c_id[3]) begin mr_line = fl_line; mr_io = 1'b0; mr_cmd = C_FLUSH; end
    end
    assign mw_v = vc != 4'd0;
    assign {mw_probe, mw_sh, mw_line} = vq[vh];
    assign mw_n = vn;
    assign mw_d = vd[vh][64 * vn +: 64];

    assign im_dv  = ma_v && ma_id[3:1] == 3'b011;
    assign im_did = ma_id[0];
    assign im_dn  = ma_n;
    assign im_d   = ma_d;

    assign pm = '{miss: alloc & ~rq_up, out: leave && (l_fill || nf != F_PROBE), snoop: pb_done && pb_hit, st: ln_st};

    always_ff @(posedge clk) begin
        // Misses
        for (int p = 0; p < 2; p++) if (rq_v[p]) begin
            if (alloc[p]) m[rq_id[p]] <= '{v: 1'b1, s: rq_up[p] ? M_ASK : M_LOOK, mod: rq_mod[p], up: rq_up[p], move: rq_move[p], sh: rq_sh[p], io: rq_io[p], line: rq_line[p],
                                           col: rq_col[p], got: '0, st: L_I};
            else if (rq_got[p] && rq_mod[p]) begin
                // Not yet asked for: ask for more. Not if this is the request in this clock
                if (m[rq_id[p]].v && m[rq_id[p]].s inside {M_LOOK, M_ASK} && !(mr_v && mr_id == 4'(rq_id[p]))) m[rq_id[p]].mod <= 1'b1;
                if (!m[rq_id[p]].v) m[rq_id[p]].mod <= 1'b1;            // port 0 takes the buffer in this clock
            end
        end
        // Who may move the line also says where it goes, if it is not on its way already
        for (int p = 0; p < 2; p++) if (rq_v[p] && rq_got[p] && rq_move[p]) begin
            m[rq_id[p]].move <= 1'b1;
            if (!(m[rq_id[p]].v && m[rq_id[p]].s == M_FILL)) m[rq_id[p]].col <= rq_col[p];
        end
        c_hold <= mr_v && !mr_ready; c_q <= mr_id;
        if (mr_v && mr_ready) begin
            if (!mr_id[3]) c_last <= mr_id[2:0];
            if (mr_id[3]) rs <= R_WAIT;
            else if (mr_id[2:1] == 2'b11) is[mr_id[0]] <= IM_WAIT;
            else m[mr_id[2:0]].s <= M_WAIT;
        end
        if (ma_v) begin
            if (ma_id[3]) rs <= R_DONE;
            else if (ma_id[2:1] == 2'b11) is[ma_id[0]] <= IM_DATA;
            else begin
                md[ma_id[2:0]][64 * ma_n +: 64] <= ma_d;
                m[ma_id[2:0]].got[ma_n] <= 1'b1;
                m[ma_id[2:0]].st <= ma_st;
                if (m[ma_id[2:0]].up) begin
                    if (ma_st == L_M) m[ma_id[2:0]].s <= M_FILL;
                    else m[ma_id[2:0]].v <= 1'b0;                            // not given: what waits asks for the line
                end else if ((m[ma_id[2:0]].got | 8'd1 << ma_n) == 8'hff) m[ma_id[2:0]].s <= M_FILL;
            end
        end
        for (int i = 0; i < 2; i++) if (!im_v[i]) is[i] <= IM_LOOK;

        // Whole lines
        if (!all_v) out <= '0;
        if (!l_act) begin
            if (all_v && !out[10] && !vc[3]) begin l_act <= 1'b1; l_fill <= 1'b1; l_out <= 1'b1; end
            if (ns == N_REMOVE && !vc[3]) begin l_act <= 1'b1; l_fill <= 1'b0; l_out <= 1'b0; end
            if (full != '0 && !vc[3] && !keep) begin                             // a victim needs a buffer
                l_act <= 1'b1; l_fill <= 1'b1; l_out <= 1'b0;
                for (int i = 5; i >= 0; i--) if (full[i]) l_id <= 3'(i);
            end
        end
        if (ln_v && ln_go) l_fly <= 1'b1;
        if (l_fly && ln_r) begin
            l_fly <= 1'b0; l_act <= 1'b0;
            if (l_out) out <= out + 11'd1;
            else if (l_fill) m[l_id].v <= 1'b0;
            else ns <= n_gone ? N_LAND : N_DONE;
        end
        n_data <= n_data || (l_fly && ln_r && !l_fill && give);
        if (l_fly && ln_r && !l_fill) n_st <= ln_st;
        n_hit  <= n_hit || (l_fly && ln_r && !l_fill && ln_hit);

        // Victims
        if (leave) begin
            vq[vt] <= '{probe: !l_fill && nf == F_PROBE, sh: ln_st == L_O, line: ln_a};
            vd[vt] <= ln_d;
        end
        if (mw_v && mw_ready) begin
            vn <= vn + 3'd1;
            if (vn == 3'd7) vh <= vh + 3'd1;
        end
        vc <= vc + 4'(leave) - 4'(mw_v && mw_ready && vn == 3'd7);

        // A line that is removed: until memory has it
        if (rs == R_WRITE && !waits(fl_line)) rs <= R_ASK;
        if (rs == R_DONE && !fl_v) rs <= R_IDLE;

        // Look for lines
        ic <= !ic;
        pb_done <= 1'b0;
        unique case (ns)
            N_IDLE: begin
                n_hit <= 1'b0; n_data <= 1'b0; n_st <= L_I;
                if (turn_v) begin ns <= N_LOOK; nf <= F_DATA; ni <= turn; nl <= m[turn].line; last <= turn; end
                if (fl_ok) begin ns <= N_LOOK; nf <= F_FLUSH; nl <= fl_line; rs <= R_LOOK; end
                if (code_ok && !fl_ok) begin ns <= N_LOOK; nf <= F_CODE; ni <= 3'(ic); nl <= im_line[ic]; end
                if (probe_ok && !pb_done) begin ns <= N_LOOK; nf <= F_PROBE; nl <= pb_line; n_inv <= pb_inv; n_to <= pb_to; n_rd <= pb_rd; if (fl_ok) rs <= R_IDLE; end
            end
            N_LOOK: if (!(l_act && l_fill)) begin                       // no line comes in just now
                nset <= found_set;
                ns <= found ? N_REMOVE : n_gone ? N_LAND : N_DONE;
                // ASSUMPTION A38: only the oldest access moves a line inside the D-cache. The others give up and try again
                if (gave_up) begin ns <= N_IDLE; m[ni].v <= 1'b0; end
            end
            N_REMOVE: ;
            N_LAND: ns <= N_SNOOP;                                      // loads that have read the line arrive in LS2
            N_SNOOP: ns <= N_DONE;
            N_DONE: begin
                ns <= N_IDLE;
                if (nf == F_DATA) m[ni].s <= M_ASK;
                if (nf == F_CODE) is[ni[0]] <= IM_ASK;
                if (nf == F_FLUSH) rs <= R_WRITE;
                // If the line has just left, the probe is answered when memory has it
                if (nf == F_PROBE && (n_hit || !waits(nl))) begin pb_done <= 1'b1; pb_hit <= n_hit; pb_data <= n_data; pb_st <= n_st; end
            end
        endcase
        if (!rst_n) begin
            for (int i = 0; i < 6; i++) m[i].v <= 1'b0;
            is <= {IM_LOOK, IM_LOOK}; ns <= N_IDLE; vh <= '0; vc <= '0; vn <= '0; l_act <= 1'b0; l_fly <= 1'b0; l_out <= 1'b0; out <= '0; c_hold <= 1'b0; ic <= 1'b0;
            pb_done <= 1'b0; last <= '0; rs <= R_IDLE; c_last <= '1;
        end
    end
`ifdef FORMAL
    logic f_on, past;
    initial f_on = 1'b0;
    initial past = 1'b0;
    always_ff @(posedge clk) begin f_on <= 1'b1; past <= rst_n; end
    // A locked instruction: no line comes or leaves while `keep` is there, from the clock on in which nothing was under way
    logic f_still;
    initial f_still = 1'b0;
    always_ff @(posedge clk) f_still <= rst_n && keep && steady;
    always_comb begin
        assume (rst_n == f_on);
        assume (!(keep && all_v));                      // WBINVD and INVD wait for everything before them
        if (f_on) assert (!l_fly || l_act);
        if (past && f_still) assert (steady);
    end
    (* keep *) logic cov;
    assign cov = past && f_still && !keep && turn_v;
`endif
endmodule
