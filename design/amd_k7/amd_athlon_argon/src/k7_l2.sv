// L2: tags and control for 512 Kbytes in RAMs outside, between the miss unit and the system (specification 9.8).
//
// One job at a time uses the tags and the RAMs. Misses wait for the system in `t` meanwhile; their data go to L1 as they come.
module k7_l2
    import k7_pkg::*;
(
    input  logic              clk, rst_n,
    input  logic              on,               // else everything passes by
    input  logic [1:0]        ratio,
    // L1: requests, answers, written lines, probes
    input  logic              mr_v,
    input  cmd_t              mr_cmd,
    input  logic [3:0]        mr_id,            // 0 to 5: data, 6 and 7: code, 8: C_FLUSH
    input  pline_t            mr_line,
    input  logic              mr_io,
    output logic              mr_ready,
    output logic              ma_v,
    output logic [3:0]        ma_id,
    output logic [2:0]        ma_n,
    output logic [63:0]       ma_d,
    output moesi_t            ma_st,
    input  logic              mw_v, mw_probe, mw_sh,        // mw_sh: it was in state O
    input  pline_t            mw_line,
    input  logic [2:0]        mw_n,
    input  logic [63:0]       mw_d,
    output logic              mw_ready,
    output logic              pb_v, pb_inv, pb_rd,
    output moesi_t            pb_to,
    output pline_t            pb_line,
    input  logic              pb_done, pb_hit, pb_data,
    input  moesi_t            pb_st,
    // A WT store
    input  logic              mg_v,
    input  logic [35:3]       mg_a,
    input  logic [7:0]        mg_be,
    input  logic [63:0]       mg_d,
    output logic              mg_done,
    // System: the same four. sa_all: a whole line answers C_UP
    output logic              sr_v,
    output cmd_t              sr_cmd,
    output logic [2:0]        sr_id,
    output pline_t            sr_line,
    output logic              sr_io,
    input  logic              sr_ready,
    input  logic              sa_v,
    input  logic [2:0]        sa_id, sa_n,
    input  logic [63:0]       sa_d,
    input  moesi_t            sa_st,
    input  logic              sa_all,
    output logic              sw_v, sw_probe, sw_sh,
    output pline_t            sw_line,
    output logic [2:0]        sw_n,
    output logic [63:0]       sw_d,
    input  logic              sw_ready,
    input  logic              sp_v,
    input  logic [1:0]        sp_want,          // data: none, if hit, if dirty, as 1 (specification 5.2)
    input  logic [2:0]        sp_next,          // state
    input  pline_t            sp_line,
    output logic              sp_done, sp_hit, sp_data,
    output moesi_t            sp_st,            // before
    // WBINVD and INVD: every line leaves, from L1 first (specification 8.18). Done at once if the L2 is off
    input  logic              all_v, all_drop, // until `all_done`; nothing is written back
    output logic              all_done,
    output pm_l2_t            pm,
    // RAMs
    output logic              ram_tick, ram_ce, ram_we,
    output logic [15:0]       ram_a,
    output logic [71:0]       ram_d,
    input  logic [71:0]       ram_q,
    output logic              err_one, err_two
);
`ifdef L2_SMALL                                 // for synthesis and for a test: 16 sets
    localparam int LOW = 4;
`else
    localparam int LOW = 12;
`endif
    localparam int SETS = 1 << LOW;
    typedef logic [LOW-1:0]  set_t;
    typedef logic [35:6+LOW] tag2_t;
    function automatic set_t set_of(pline_t l);
        return l[6 +: LOW];
    endfunction

    // ---- Tags: read in one clock, compared in the next one ----
    typedef struct packed {tag2_t tag; moesi_t st;} way_t;
    way_t            tags [2][SETS];
    logic [SETS-1:0] val [2];
    logic [SETS-1:0] lru;                       // the way that was not used last
    way_t [1:0]      e;
    logic [1:0]      ev;
    logic            el;
    set_t            look;                      // read in this clock

    // ---- Misses at the system ----
    typedef struct packed {
        logic        v, sent, up, fill, io;     // up: the L2 has the line, only the right is missing. fill: the line comes here
        logic        all, nak;                  // a whole line instead of the right; L1 is told afterwards that it has no right
        cmd_t        cmd;
        pline_t      line;
        logic        way;
        logic [7:0]  got, told;                 // quadwords from the system, to L1
        moesi_t      st;
    } t_t;
    t_t   [7:0]        t;
    logic [511:0]      td [8];

    // ---- Lines that leave ----
    logic              vb_full, vb_probe, vb_sh;        // from L1
    logic [2:0]        vb_n;
    pline_t            vb_line;
    logic [511:0]      vb, eb;                  // eb: from the RAMs
    logic              s_v, s_vb, s_probe, s_sh;        // on its way to the system
    pline_t            s_line;
    logic [2:0]        s_n;

    // ---- Jobs ----
    typedef enum logic [2:0] {J_REQ, J_FILL, J_UP, J_PROBE, J_MERGE, J_VIN, J_ALL} job_t;
    typedef enum logic [4:0] {
        IDLE, LOOK,
        READ, ACK,                              // to L1
        OUT_PROBE, OUT_DATA, OUT_LOOK, OUT_TEST, OUT_READ, OUT_SEND,       // the old line leaves
        FL_READ, FL_SEND, FL_END,
        FILL, FILL_END,
        PB_ASK, PB_DATA, PB_KEEP, PB_GIVE, PB_LOOK, PB_TEST, PB_READ, PB_SEND,
        MG_READ, MG_WRITE,
        VIN_LOOK, VIN_TEST, VIN_WRITE, VIN_SEND
    } st_t;
    st_t         st, back;                      // back: after a line of L1 that came in between
    job_t        j;
    cmd_t        jc;
    logic [3:0]  ji;
    pline_t      jl;
    logic        jio, jw, jhit, jdata, inside_, vw;
    logic [1:0]  jwant;
    logic [2:0]  jnext;
    moesi_t      jst;                           // state in L1
    moesi_t      js;                            // state for L1
    pline_t      jo;                            // the old line
    logic [2:0]  ft;                            // the miss whose line is written
    logic        fv;

    // The RAMs
    logic        r_go, r_wr, r_one, r_idle, r_done, r_v;
    logic [12:0] r_row;
    logic [2:0]  r_n, r_wn, r_at;
    logic [63:0] r_d, r_wd, mw;
    typedef enum logic [1:0] {D_TD, D_VB, D_MG} src_t2;
    src_t2       r_src;
    k7_l2ram u_ram (.clk, .rst_n, .ratio, .go(r_go), .wr(r_wr), .single(r_one), .row(r_row), .n(r_at), .idle(r_idle), .done(r_done),
        .w_n(r_wn), .w_d(r_wd), .r_v, .r_n, .r_d, .one(err_one), .two(err_two), .tick(ram_tick), .ce(ram_ce), .we(ram_we), .a(ram_a),
        .d(ram_d), .q(ram_q));
    always_comb
        unique case (r_src)
            D_TD:    r_wd = td[ft][64 * r_wn +: 64];
            D_VB:    r_wd = vb[64 * r_wn +: 64];
            default: r_wd = mw;
        endcase

    // ---- What comes next ----
    logic        busy_set, up_v, v_ok, p_ok, m_ok, f_vb;
    logic [2:0]  up_i;
    logic [LOW+1:0] all_n;                      // set and way that come next
    logic        all_ok;
    assign all_done = (!on || all_n[LOW+1]) && !vb_full && !s_v;
    always_comb begin
        busy_set = 1'b0; all_ok = all_v && !all_n[LOW+1]; up_v = 1'b0; up_i = '0; fv = 1'b0; ft = '0; f_vb = 1'b0;
        v_ok = vb_full && !vb_probe && !(s_v && s_vb);
        p_ok = sp_v && !sp_done && !(s_v && s_line == sp_line);
        m_ok = mg_v && !mg_done && !(s_v && s_line == mg_a[35:6]);
        for (int i = 7; i >= 0; i--) if (t[i].v) begin
            if (set_of(t[i].line) == set_of(mr_line)) busy_set = 1'b1;
            if (set_of(t[i].line) == all_n[LOW-1:0]) all_ok = 1'b0;
            if (t[i].line == sp_line && (t[i].got != '0 || (sa_v && sa_id == 3'(i)))) p_ok = 1'b0;
            if (t[i].line == mg_a[35:6]) m_ok = 1'b0;
            if (t[i].up && (t[i].all ? t[i].got == '1 : t[i].got != '0)) begin up_v = 1'b1; up_i = 3'(i); end
            if (t[i].fill && !t[i].up && t[i].got == '1) begin fv = 1'b1; ft = 3'(i); end
        end
        if (!on) begin busy_set = 1'b0; all_ok = 1'b0; end
        // L1 can give back a line as soon as it has it. Here it must be written first
        for (int i = 0; i < 8; i++) if (t[i].v && t[i].fill && t[i].line == vb_line) begin f_vb = 1'b1; if (v_ok) ft = 3'(i); end
        if (st inside {FILL, FILL_END}) ft = ji[2:0];
    end

    // ---- Tags of the job ----
    logic [1:0] h;
    logic       hit, hw, old;                   // old: the way for a new line
    pline_t     tl;                             // the line that is compared
    always_comb begin
        tl  = st == VIN_TEST ? vb_line : st == OUT_TEST ? jo : jl;
        for (int w = 0; w < 2; w++) h[w] = on && ev[w] && e[w].tag == tl[35:6+LOW];
        hit = h != '0; hw = h[1];
        old = !ev[0] ? 1'b0 : !ev[1] ? 1'b1 : el;
        look = set_of(st == IDLE ? (fv ? t[ft].line : up_v ? t[up_i].line : p_ok ? sp_line : v_ok ? vb_line : m_ok ? mg_a[35:6] : all_ok ? pline_t'(all_n[LOW-1:0]) : mr_line) :
                      st == VIN_LOOK ? vb_line : jl);
        mr_ready = st == IDLE && !fv && !up_v && !p_ok && !v_ok && !m_ok && !all_ok && !busy_set && !(s_v && s_line == mr_line);
    end

    // ---- What a probe does (specification 5.2 and 9.8) ----
    logic   p_inv, p_cln, p_dirty;
    moesi_t p_old, p_new, p_to;                 // p_to: for L1. Without the L2 it is the only one that knows the state
    always_comb begin
        p_old   = !on ? jst : e[hw].st == L_E && jdata ? L_M : e[hw].st;
        p_dirty = p_old inside {L_M, L_O};
        // If dirty becomes invalid, L1 loses the line even if it is clean
        p_inv   = jnext == 3'd5 || (jnext == 3'd3 && (!on || e[hw].st inside {L_M, L_E}));
        p_cln   = jnext inside {3'd1, 3'd2, 3'd3};
        p_to    = !on && jnext == 3'd1 ? L_I : p_cln ? L_S : !on && jnext == 3'd4 ? L_E : !on && jnext != 3'd6 ? L_M : L_O;
        unique case (jnext)
            3'd1:    p_new = L_E;
            3'd2:    p_new = L_S;
            3'd3:    p_new = p_old == L_M ? L_I : L_S;
            3'd4:    p_new = L_O;
            3'd5:    p_new = L_I;
            3'd6:    p_new = p_dirty ? L_O : L_S;
            default: p_new = p_old;
        endcase
    end

    // ---- Commands for the RAMs ----
    function automatic logic [12:0] row(logic w, pline_t l);
        return {w, 12'(set_of(l))};
    endfunction
    logic l_read;                               // LOOK finds data for L1
    assign l_read = st == LOOK && j == J_REQ && hit && jc inside {C_RD, C_RDM, C_RDI, C_RDS} && !(jc == C_RDM && e[hw].st inside {L_S, L_O});
    always_comb begin
        r_go = 1'b0; r_wr = 1'b0; r_one = 1'b0; r_row = row(jw, jl); r_at = '0;
        if (r_idle)
            unique case (st)
                LOOK:                       begin r_go = l_read; r_row = row(hw, jl); end
                READ, FL_READ, PB_READ:     r_go = !inside_;
                OUT_READ:                   begin r_go = !inside_; r_row = row(jw, jo); end
                FILL:                       begin r_go = !inside_; r_wr = 1'b1; end
                PB_KEEP:                    begin r_go = !inside_; r_wr = 1'b1; end
                VIN_WRITE:                  begin r_go = !inside_; r_wr = 1'b1; r_row = row(vw, vb_line); end
                MG_READ, MG_WRITE:          begin r_go = !inside_; r_wr = st == MG_WRITE; r_one = 1'b1; r_at = mg_a[5:3]; end
                default: ;
            endcase
    end

    // ---- Answers to L1: from the RAMs, one word without data, from the system ----
    logic       tell_v;
    logic [2:0] tell_i, tell_n;
    always_comb begin
        tell_v = 1'b0; tell_i = '0; tell_n = '0;
        for (int i = 0; i < 8; i++) for (int k = 7; k >= 0; k--)
            if (t[i].v && !t[i].up && t[i].got[k] && !t[i].told[k]) begin tell_v = 1'b1; tell_i = 3'(i); tell_n = 3'(k); end
        ma_v = tell_v; ma_id = {1'b0, tell_i}; ma_n = tell_n; ma_d = td[tell_i][64 * tell_n +: 64]; ma_st = t[tell_i].st;
        if (t[tell_i].cmd == C_RDS) ma_st = ma_st inside {L_M, L_O} ? L_O : L_S;
        if (st == ACK) begin ma_v = 1'b1; ma_id = ji; ma_n = '0; ma_d = '0; ma_st = js; end
        if (r_v && st == READ) begin ma_v = 1'b1; ma_id = ji; ma_n = r_n; ma_d = r_d; ma_st = js; end
        tell_v = tell_v && st != ACK && !(r_v && st == READ);
    end

    // ---- Requests to the system ----
    logic       c_hold;
    logic [2:0] c_q;
    always_comb begin
        sr_v = 1'b0; sr_id = '0;
        for (int i = 7; i >= 0; i--) if (t[i].v && !t[i].sent && !(s_v && s_line == t[i].line)) begin sr_v = 1'b1; sr_id = 3'(i); end
        if (c_hold) begin sr_v = 1'b1; sr_id = c_q; end
        sr_line = t[sr_id].line; sr_io = t[sr_id].io;
        sr_cmd  = t[sr_id].up ? C_UP : t[sr_id].cmd;
    end

    // ---- Lines to the system, and from L1 ----
    assign sw_v     = s_v;
    assign sw_probe = s_probe;
    assign sw_sh    = s_sh;
    assign sw_line  = s_line;
    assign sw_n     = s_n;
    assign sw_d     = s_vb ? vb[64 * s_n +: 64] : eb[64 * s_n +: 64];
    assign mw_ready = !vb_full;

    logic asked, told_;                         // a probe of L1: until it is done; the answer has not been used yet
    assign pb_v = asked;
    task automatic ask(logic inv, moesi_t to, logic rd, pline_t l);
        asked <= 1'b1; pb_inv <= inv; pb_to <= to; pb_rd <= rd; pb_line <= l;
    endtask

    task automatic send(logic from_vb, logic probe, logic sh, pline_t l);
        s_v <= 1'b1; s_sh <= sh; s_vb <= from_vb; s_probe <= probe; s_line <= l; s_n <= '0;
    endtask
    logic turn;                                 // a line of L1 has to be taken before the probe can be answered
    assign turn = st inside {OUT_PROBE, OUT_DATA, OUT_LOOK, PB_ASK, PB_DATA, PB_LOOK} && v_ok;

    always_comb begin
        pm = '0;
        pm.st = ma_st;
        if (ma_v && ma_id[2:1] == 2'b11) begin pm.i_sys = tell_v && t[tell_i].told == '0; pm.i_l2 = r_v && st == READ && r_n == '0; end
        else begin pm.d_sys = tell_v && t[tell_i].told == '0; pm.d_l2 = r_v && st == READ && r_n == '0; end
        pm.tag_r    = st inside {LOOK, OUT_TEST, PB_TEST, VIN_TEST};
        pm.tag_w    = st == FILL_END || (st == PB_TEST && hit);
        pm.rd_code  = l_read && ji[2:1] == 2'b11;
        pm.rd_store = l_read && jc == C_RDM;
        pm.rd_load  = l_read && !pm.rd_code && !pm.rd_store;
        pm.wr_sys   = st == FILL && r_go;
        pm.wr_dc    = st inside {VIN_WRITE, PB_KEEP} && r_go;
        pm.wait_    = mr_v && !mr_ready;
        pm.snoop    = sp_done && sp_hit && !sp_data;
    end

    logic drop;
    assign drop = j == J_ALL && all_drop;

    always_ff @(posedge clk) begin
        if (!all_v) all_n <= '0;
        for (int w = 0; w < 2; w++) begin e[w] <= tags[w][look]; ev[w] <= val[w][look]; end
        el <= lru[look];

        // From L1
        if (mw_v && mw_ready) begin
            vb[64 * mw_n +: 64] <= mw_d; vb_line <= mw_line; vb_probe <= mw_probe; vb_sh <= mw_sh;
            vb_n <= vb_n + 3'd1;
            if (vb_n == 3'd7) vb_full <= 1'b1;
        end
        // To the system
        if (s_v && sw_ready) begin
            s_n <= s_n + 3'd1;
            if (s_n == 3'd7) begin s_v <= 1'b0; if (s_vb) vb_full <= 1'b0; end
        end
        c_hold <= sr_v && !sr_ready; c_q <= sr_id;
        if (sr_v && sr_ready) t[sr_id].sent <= 1'b1;
        if (sa_v) begin
            td[sa_id][64 * sa_n +: 64] <= sa_d;
            t[sa_id].got[sa_n] <= 1'b1; t[sa_id].st <= sa_st; t[sa_id].all <= sa_all;
        end
        if (tell_v) t[tell_i].told[tell_n] <= 1'b1;
        for (int i = 0; i < 8; i++) if (t[i].v && !t[i].fill && !t[i].up && t[i].told == '1) t[i].v <= 1'b0;

        mg_done <= 1'b0; sp_done <= 1'b0;
        if (pb_done) begin asked <= 1'b0; told_ <= 1'b1; jdata <= pb_data; jhit <= pb_hit; jst <= pb_st; end
        if (r_go) inside_ <= 1'b1;
        if (r_done) inside_ <= 1'b0;
        if (r_v && st inside {OUT_READ, FL_READ, PB_READ}) eb[64 * r_n +: 64] <= r_d;
        if (r_v && st == MG_READ) for (int i = 0; i < 8; i++) mw[8 * i +: 8] <= mg_be[i] ? mg_d[8 * i +: 8] : r_d[8 * i +: 8];

        unique case (st)
            IDLE: begin
                st <= LOOK; jhit <= 1'b0; jdata <= 1'b0;
                if (fv) begin j <= J_FILL; ji <= {1'b0, ft}; jl <= t[ft].line; jw <= t[ft].way; r_src <= D_TD; st <= FILL; back <= IDLE; end
                else if (up_v) begin j <= J_UP; ji <= {1'b0, up_i}; jl <= t[up_i].line; jc <= t[up_i].cmd; jio <= t[up_i].io; end
                else if (p_ok) begin j <= J_PROBE; jl <= sp_line; jwant <= sp_want; jnext <= sp_next; end
                else if (v_ok) begin j <= J_VIN; st <= VIN_TEST; back <= IDLE; end
                else if (m_ok) begin j <= J_MERGE; jl <= mg_a[35:6]; r_src <= D_MG; end
                else if (all_ok) begin j <= J_ALL; jl <= pline_t'(all_n[LOW-1:0]); jw <= all_n[LOW]; end
                else if (mr_v && mr_ready) begin j <= J_REQ; ji <= mr_id; jl <= mr_line; jc <= mr_cmd; jio <= mr_io; end
                else st <= IDLE;
            end

            LOOK: begin
                st <= IDLE; jw <= hw;
                unique case (j)
                    J_REQ: begin
                        if (hit) lru[set_of(jl)] <= !hw;
                        if (jc inside {C_FLUSH, C_RDN}) begin
                            js <= L_I;
                            if (hit && e[hw].st inside {L_M, L_O}) st <= FL_READ;
                            else st <= FL_END;
                            if (hit) val[hw][set_of(jl)] <= 1'b0;
                        end else if (jc == C_UP && !on) begin
                            // L1 could lose the line while the bus has the request. So it gives it back, and asks for all of it
                            js <= L_I; jo <= jl; st <= OUT_PROBE; ask(1'b1, L_S, 1'b0, jl);
                        end else if (jc == C_UP) begin
                            js <= L_M; st <= ACK;
                            if (hit && e[hw].st inside {L_M, L_E}) tags[hw][set_of(jl)].st <= L_M;
                            else if (hit) begin st <= IDLE; t[ji[2:0]] <= '{v: 1'b1, up: 1'b1, cmd: jc, line: jl, io: jio, st: L_I, default: '0}; end
                            else js <= L_I;                                 // it has gone since then
                        end else if (l_read) begin
                            js <= jc == C_RDM ? L_M : jc == C_RD && e[hw].st inside {L_M, L_E} ? L_E : L_S;
                            if (jc == C_RDM) tags[hw][set_of(jl)].st <= L_M;
                            st <= READ;
                        end else if (hit)
                            t[ji[2:0]] <= '{v: 1'b1, up: 1'b1, cmd: jc, line: jl, io: jio, st: L_I, default: '0};
                        else begin
                            t[ji[2:0]] <= '{v: 1'b1, fill: on, cmd: jc, line: jl, io: jio, way: old, st: L_I, default: '0};
                            jw <= old; jo <= {e[old].tag, set_of(jl)};
                            if (on && ev[old]) begin st <= OUT_PROBE; ask(1'b1, L_S, 1'b0, {e[old].tag, set_of(jl)}); end
                        end
                    end
                    J_UP: if (t[ji[2:0]].all && !hit) begin
                        // The line had gone, and the system gives a new one (ASSUMPTION A61). L1 asks for it again if it wanted the right only
                        js <= L_I;
                        t[ji[2:0]].up <= 1'b0; t[ji[2:0]].fill <= 1'b1; t[ji[2:0]].way <= old;
                        t[ji[2:0]].nak <= jc == C_UP; if (jc == C_UP) t[ji[2:0]].told <= '1;
                        jw <= old; jo <= {e[old].tag, set_of(jl)};
                        if (ev[old]) begin st <= OUT_PROBE; ask(1'b1, L_S, 1'b0, {e[old].tag, set_of(jl)}); end
                    end else begin                                          // the system has answered
                        t[ji[2:0]].v <= 1'b0;
                        js <= t[ji[2:0]].st == L_M ? L_M : L_I;
                        if (t[ji[2:0]].st == L_M && hit) begin
                            tags[hw][set_of(jl)].st <= L_M;
                            st <= jc == C_UP ? ACK : READ;
                        end else if (jc == C_UP) begin js <= L_I; st <= ACK; end
                        else begin st <= LOOK; j <= J_REQ; end              // refused: the line is needed, too
                    end
                    J_PROBE: if (hit || !on) begin st <= PB_ASK; ask(p_inv, p_to, !on && jwant[0], jl); end
                             else begin sp_done <= 1'b1; sp_hit <= 1'b0; sp_data <= 1'b0; sp_st <= L_I; end
                    J_ALL: begin
                        jw <= jw; jo <= {e[jw].tag, all_n[LOW-1:0]};
                        if (ev[jw]) begin st <= OUT_PROBE; ask(1'b1, L_S, 1'b0, {e[jw].tag, all_n[LOW-1:0]}); end
                        else all_n <= all_n + (LOW+2)'(1);
                    end
                    J_MERGE: if (hit) st <= MG_READ;
                             else mg_done <= 1'b1;
                    default: ;
                endcase
            end
            READ: if (r_done) st <= IDLE;
            ACK: st <= IDLE;

            // The old line: L1 gives it back first
            OUT_PROBE: if (told_) begin told_ <= 1'b0; st <= jdata ? OUT_DATA : on ? OUT_LOOK : ACK; end
            OUT_DATA:  if (vb_full && vb_probe && !s_v) begin
                if (drop) vb_full <= 1'b0;
                else send(1'b1, 1'b0, on ? e[jw].st == L_O : vb_sh, jo);
                if (on) val[jw][set_of(jo)] <= 1'b0;
                st <= on ? IDLE : ACK;
            end
            OUT_LOOK:  st <= OUT_TEST;                                      // L1 may have given it back in the meantime
            OUT_TEST:  if (e[jw].st inside {L_M, L_O} && !drop) st <= OUT_READ;
                       else begin val[jw][set_of(jo)] <= 1'b0; st <= IDLE; end
            OUT_READ:  if (r_done) st <= OUT_SEND;
            OUT_SEND:  if (!s_v) begin send(1'b0, 1'b0, e[jw].st == L_O, jo); val[jw][set_of(jo)] <= 1'b0; st <= IDLE; end

            FL_READ:   if (r_done) st <= FL_SEND;
            FL_SEND:   if (!s_v) begin send(1'b0, 1'b0, e[jw].st == L_O, jl); st <= FL_END; end
            FL_END:    if (jc == C_RDN) begin t[ji[2:0]] <= '{v: 1'b1, cmd: jc, line: jl, io: jio, st: L_I, default: '0}; st <= IDLE; end
                       else if (!s_v) st <= ACK;                            // memory has the line now

            FILL:      if (r_done) st <= FILL_END;
            FILL_END: begin
                tags[t[ft].way][set_of(t[ft].line)] <= '{tag: t[ft].line[35:6+LOW], st: t[ft].st};
                val[t[ft].way][set_of(t[ft].line)] <= 1'b1;
                lru[set_of(t[ft].line)] <= !t[ft].way;
                if (t[ft].told == '1) begin t[ft].v <= 1'b0; st <= t[ft].nak ? ACK : back; js <= L_I; end
            end

            PB_ASK:    if (told_) begin told_ <= 1'b0; st <= jdata ? PB_DATA : PB_LOOK; end
            PB_DATA:   if (vb_full && vb_probe && !s_v) begin st <= on && p_cln ? PB_KEEP : PB_GIVE; r_src <= D_VB; end
            PB_KEEP:   if (r_done) st <= PB_GIVE;                           // L1 and the RAMs have the same now
            PB_GIVE:   if (jwant == 2'd0) begin vb_full <= 1'b0; st <= PB_LOOK; end
                       else if (!s_v) begin send(1'b1, 1'b1, 1'b0, jl); st <= PB_LOOK; end
            PB_LOOK:   if (!(s_v && !s_probe && s_line == jl)) st <= PB_TEST;
            PB_TEST: begin
                jw <= hw;
                if (hit) begin
                    val[hw][set_of(jl)] <= p_new != L_I;
                    tags[hw][set_of(jl)].st <= p_new;
                    jhit <= 1'b1;
                end
                sp_st <= p_old;
                // The right to write is not asked for any more if the line has gone. A request that the bus has is its affair
                if (p_new == L_I) for (int i = 0; i < 8; i++)
                    if (t[i].v && t[i].up && !t[i].sent && t[i].line == jl && !(sr_v && sr_ready && sr_id == 3'(i))) begin
                        t[i].sent <= 1'b1; t[i].got <= '1; t[i].all <= 1'b0; t[i].st <= L_I;
                        if (sr_id == 3'(i)) c_hold <= 1'b0;
                    end
                st <= hit && !jdata && (jwant[0] || (jwant[1] && p_dirty)) ? PB_READ : PB_SEND;
            end
            PB_READ:   if (r_done) begin jdata <= 1'b1; st <= PB_SEND; js <= L_O; end
            PB_SEND:   if (js != L_O || !s_v) begin
                if (js == L_O) send(1'b0, 1'b1, 1'b0, jl);
                js <= L_I;
                sp_done <= 1'b1; sp_hit <= jhit; sp_data <= jdata && jwant != 2'd0; st <= IDLE;
            end

            MG_READ:   if (r_done) st <= MG_WRITE;
            MG_WRITE:  if (r_done) begin mg_done <= 1'b1; st <= IDLE; end

            VIN_LOOK:  st <= VIN_TEST;
            VIN_TEST: begin
                vw <= hw; r_src <= D_VB;
                st <= hit ? VIN_WRITE : VIN_SEND;
                if (hit && e[hw].st == L_E) tags[hw][set_of(vb_line)].st <= L_M;
            end
            VIN_WRITE: if (r_done) begin vb_full <= 1'b0; st <= back; end
            VIN_SEND:  if (!s_v) begin send(1'b1, 1'b0, vb_sh, vb_line); st <= back; end
            default:   st <= IDLE;
        endcase
        if (st == LOOK && j == J_PROBE) js <= L_I;
        if (turn) begin
            back <= st; st <= f_vb ? FILL : VIN_LOOK; told_ <= told_ || pb_done;
            if (f_vb) begin r_src <= D_TD; ji <= {1'b0, ft}; end
        end
        if (!rst_n) begin
            st <= IDLE; val[0] <= '0; val[1] <= '0; vb_full <= 1'b0; vb_n <= '0; s_v <= 1'b0; c_hold <= 1'b0; inside_ <= 1'b0;
            asked <= 1'b0; told_ <= 1'b0;
            for (int i = 0; i < 8; i++) t[i].v <= 1'b0;
        end
    end
endmodule
