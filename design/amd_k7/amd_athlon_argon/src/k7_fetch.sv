// Fetch: windows of 16 bytes for the decoders from the I-cache, its misses and predecoding, and what must start again
// (specification 9.5). Without a predictor of its own: predictions come from outside until step 10.
module k7_fetch
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    input  logic               d32,
    input  logic [31:0]        cs_base, cs_limit,
    input  logic               tlb_flush, tlb_flush_all, tlb_inv,
    input  logic [31:12]       tlb_lin,
    // Start, after reset and after a trap
    input  logic               go,
    input  logic [31:0]        go_eip,
    // Decoders
    output logic               flush,
    output logic               out_v,
    output win_t               out,
    input  logic               out_ready,
    output logic [31:0]        bp_eip,          // the window that needs a prediction, from this byte on
    input  logic               bp_taken,
    input  logic [3:0]         bp_last,
    input  logic [31:0]        bp_target,
    input  logic               redo,
    input  logic [31:0]        redo_eip,
    input  cl_t                redo_cl,
    // Integer core
    input  logic               redirect,
    input  logic [31:0]        redirect_eip,
    input  cl_t                kill_cl,
    input  logic               trap,
    input  exc_t               trap_exc,
    input  logic               exact,           // a page fault is real at once (specification 8.11)
    input  logic [31:0]        trap_eip,
    input  logic               ret,             // a MacroOp retires (not only a trap)
    input  cl_t                ret_cl,
    // What is left of the traps: real exceptions
    output logic               exc_v,
    output exc_t               exc,
    output pf_t                exc_pf,
    input  pf_t                ls_pf,
    input  logic               ls_empty,
    // Stores and the lines in flight
    input  logic [1:0][1:0][35:6] cl_line,
    input  logic [1:0][1:0]    cl_v,            // stores whose address has just become known
    output logic [1:0][1:0]    cl_hit,
    output pline_t             cs_line,
    input  logic               cs_busy,
    output logic               cs_wait,
    // Page walker
    output logic               tw_v,
    output logic [31:12]       tw_lin,
    input  logic               tw_done, tw_fault,
    input  logic [3:0]         tw_code,
    input  trans_t             tw_t,
    // Miss unit
    output logic [1:0]         im_v,
    output pline_t [1:0]       im_line,
    output logic [1:0]         im_nc, im_io,    // past the caches; from a device
    input  logic               im_dv, im_did,
    input  logic [2:0]         im_dn,
    input  logic [63:0]        im_d,
    input  logic               ic_inv,
    input  pline_t             ic_line,
    input  logic               ic_clear,        // all lines leave
    output pm_ft_t             pm               // for the counters
);
    typedef enum logic [2:0] {STOP, DRAIN, RUN, FAULT, WAIT_} st_t;     // FAULT: a fault goes to the decoders
    st_t         st;
    logic [31:0] pc;
    logic        confirm;                       // the instruction runs alone, to see if the page fault is real

    // ---- Where to go on ----
    logic        again, real_;
    logic [31:0] pc_n;
    pf_t         pf;                            // of the fetch
    exc_t        why;                           // of FAULT
    logic        over;                          // `pc` is behind the limit
    assign over = pc > cs_limit;
    always_comb begin
        again = trap && (trap_exc == X_SYNC || (trap_exc inside {X_PAGE, X_DPAGE} && !(confirm && !ret) && !exact));
        real_ = trap && !again;
        exc_v = real_; exc = trap_exc; exc_pf = trap_exc == X_PAGE ? pf : ls_pf;
        flush = trap || redirect || redo || go;
        pc_n  = trap ? trap_eip : redirect ? redirect_eip : redo ? redo_eip : go_eip;
    end

    // ---- Look up: the window at `pc`, or a quadword that is predecoded again ----
    typedef struct packed {
        logic         v, demand, begun;
        logic         nc, io, stale;            // uncached; from a device; asked for before the last flush
        pline_t       line;
        logic [31:6]  lin;
        logic [5:0]   pos;                      // instructions are known from here on
        logic [7:0]   got;
    } miss_t;
    miss_t [1:0] m;
    typedef enum logic [1:0] {J_IDLE, J_FILL, J_REDO} job_t;
    job_t         job;
    logic         redo_q;                       // a line has to be predecoded again
    logic         jk;                           // the miss that is being filled
    logic [31:3]  ja;                           // the quadword
    logic [2:0]   jpos;
    logic         jtail;                        // it has gone on into the next line
    logic         jfirst, jway, jrun;           // jrun: the predecoder knows where instructions begin
    logic         pick_v, pick;                 // begin to fill
    logic [31:0]  lin;
    logic [1:0][14:4] at;
    page_t        page;
    mem_t         mem;
    logic         ok, way, old_way, idle;
    logic [1:0]   hit;
    logic [15:0][7:0] ib;
    logic [15:0]  is, ie, if_;
    logic [31:6]  line_n;
    always_comb begin
        idle = !(redo_q || job == J_REDO);      // the fetch has the port
        lin  = job == J_REDO ? {ja, 3'd0} : pick_v ? {m[pick].lin, 6'd0} : cs_base + pc;
        line_n = lin[31:6] + 26'd1;
        at   = {line_n[14:6], 2'd0, lin[14:4]};
    end

    logic         iq_v, t_done, t_fault, t_ok;
    logic [31:12] iq_lin;
    logic [3:0]   t_code;
    k7_tlb #(.P(1), .SMALL(16), .SETS(1)) u_tlb (.clk, .rst_n, .mode, .flush(tlb_flush), .flush_all(tlb_flush_all), .inv(tlb_inv),
        .inv_lin(tlb_lin),   .v(st == RUN && !pick_v && !over), .lin(lin[31:12]), .wr(1'b0), .sup(1'b0), .ok(t_ok), .clean(), .page, .mem,
        .mq_v(iq_v), .mq_lin(iq_lin), .mq_wr(1'b0), .mq_sup(1'b0), .mq_dirty(1'b0), .done(t_done), .fault(t_fault), .code(t_code),
        .wk_v(tw_v), .wk_lin(tw_lin), .wk_wr(), .wk_sup(), .wk_dirty(), .wk_done(tw_done), .wk_fault(tw_fault), .wk_code(tw_code), .wk_t(tw_t), .found2(pm.tlb2), .began(pm.walk));
    assign ok = t_ok && !pick_v && !over;

    // ---- Lines in flight. ASSUMPTION A37 ----
    pline_t [15:0] cl;
    cl_t           cl_head, cl_new;
    logic [4:0]    cl_n;
    logic          cur_v, same, give;
    pline_t        cur;                         // the line of the last window
    assign cs_line = {page, lin[11:6]};
    assign same    = cur_v && cur == cs_line;
    assign cl_new  = same || st == FAULT ? cl_head + cl_n[3:0] - 4'd1 : cl_head + cl_n[3:0];
    always_comb
        for (int p = 0; p < 2; p++) for (int x = 0; x < 2; x++) begin
            cl_hit[p][x] = 1'b0;
            for (int i = 0; i < 16; i++) if (5'(4'(4'(i) - cl_head)) < cl_n && cl[i] == cl_line[p][x]) cl_hit[p][x] = 1'b1;
        end

    // ---- The window ----
    logic there;                                // the line is in the cache and may be fetched
    // A line that is not cacheable stays only until the fetch leaves it (ASSUMPTION A48)
    logic   nc, once, drop, here;               // once: such a line is in the cache; drop: it has to go; here: `hit`, or this line
    pline_t once_l;
    always_comb begin
        nc     = !cached(mem);
        here   = hit[0] && (!nc || (once && once_l == cs_line));
        there  = st == RUN && idle && ok && here && !drop;
        give   = there && (same || (!cs_busy && !cl_n[4]));
        bp_eip = pc;
        out    = '{exc: X_NONE, cl: cl_new, eip: pc - 32'(lin[3:0]), first: lin[3:0], last: 4'd15, taken: 1'b0, target: bp_target,
                   b: ib, s: is, e: ie, f: if_};
        if (bp_taken && bp_last >= lin[3:0]) begin out.taken = 1'b1; out.last = bp_last; end
        // The limit lies in this window
        if (cs_limit - pc < 32'(out.last - lin[3:0])) begin
            out.exc = X_LIMIT; out.last = lin[3:0] + 4'(cs_limit - pc) + 4'd1; out.taken = 1'b0;
        end
        if (st == FAULT) begin out.exc = why; out.last = lin[3:0]; out.taken = 1'b0; end
        out_v  = (give || (st == FAULT && !pick_v)) && !flush;
    end

    // ---- Misses: the line at `pc` and the next one of the page ----
    logic       want, ahead;
    logic [1:0] have, have_n, other;            // other: the same line with another linear address
    pline_t     next;
    always_comb for (int i = 0; i < 2; i++) begin
        im_v[i] = m[i].v; im_line[i] = m[i].line; im_nc[i] = m[i].nc; im_io[i] = m[i].io;
    end
    always_comb begin
        next = {page, line_n[11:6]};
        for (int i = 0; i < 2; i++) begin
            have[i]   = m[i].v && m[i].line == cs_line && m[i].lin == lin[31:6];
            other[i]  = m[i].v && m[i].line == cs_line && m[i].lin != lin[31:6];
            have_n[i] = m[i].v && m[i].line == next;
        end
        // Nobody invalidates a line that is not cacheable: it is read when no store to it is left (A48)
        want  = st == RUN && idle && ok && !here && !drop && other == '0 && !flush && !(nc && cs_busy);
        ahead = want && have != '0 && !hit[1] && have_n == '0 && line_n[11:6] != '0 && !nc;
    end

    // ---- Predecoding ----
    logic         pre_v, pre_k;                 // the predecoder's state belongs in front of line `pre_n`
    logic [31:6]  pre_n;
    logic         p_en, p_start, p_mid, w_v, w_b, j_ok;
    logic [2:0]   p_pos;
    logic [63:0]  p_b;
    logic [1:0][511:0] md;
    logic [7:0]   ps, pe, pf_;
    logic         known, last_q;
    logic [1:0]   come;                         // a line that may go into the cache
    always_comb begin
        for (int i = 0; i < 2; i++) come[i] = m[i].v && m[i].got[0] && !(m[i].nc && m[i].stale);
        pick = !(come[0] && (m[0].demand || !(come[1] && m[1].demand)));
        pick_v = job == J_IDLE && come[pick] && !ic_inv;
        pre_k = pre_v && pre_n == m[jk].lin;
        p_en = 1'b0; p_start = 1'b0; p_pos = '0; w_v = 1'b0; w_b = 1'b0; j_ok = 1'b0; known = 1'b0;
        last_q = ja[5:3] == 3'd7;
        p_b = job == J_FILL ? md[jk][64 * ja[5:3] +: 64] : ja[3] ? ib[15:8] : ib[7:0];
        if (job == J_FILL && m[jk].got[ja[5:3]]) begin
            w_v = 1'b1; w_b = 1'b1; j_ok = 1'b1;
            known = jrun;
            if (!jrun) begin
                if (ja[5:3] == 3'd0 && pre_k && !(m[jk].demand && m[jk].pos != '0)) known = 1'b1;
                else if (m[jk].demand && ja[5:3] == m[jk].pos[5:3]) begin known = 1'b1; p_start = 1'b1; p_pos = m[jk].pos[2:0]; end
            end
            p_en = known;
        end
        if (job == J_REDO && ok && hit[0]) begin
            w_v = 1'b1; j_ok = 1'b1; p_en = 1'b1; known = 1'b1;
            p_start = jfirst; p_pos = jpos;
        end
    end
    k7_predecode u_pre (.clk, .rst_n, .en(p_en), .start(p_start), .pos(p_pos), .d32, .b(p_b), .s(ps), .e(pe), .f(pf_), .kind(),
                        .mid(p_mid));
    k7_icache u_ic (.clk, .rst_n, .at, .page({page, page}), .use_(there && out_ready), .hit, .way, .old_way, .b(ib), .s(is), .e(ie), .f(if_),
        .we(w_v), .we_b(w_b), .wa(ja[14:3]), .ww(job == J_REDO ? way : jway), .wd(p_b), .ws(p_en ? ps : 8'd0), .we_(p_en ? pe : 8'd0),
        .wf(p_en ? pf_ : 8'd0),
        .fill(pick_v || (job == J_FILL && j_ok && last_q)), .fill_v(!pick_v), .fill_at(pick_v ? m[pick].lin[14:6] : ja[14:6]),
        .fill_way(pick_v ? old_way : jway), .fill_page(m[jk].line[35:12]), .inv(ic_inv || pick_v || drop), .inv_line(pick_v ? m[pick].line : ic_inv ? ic_line : once_l), .clear(ic_clear));

    // A retired MacroOp frees the lines before its own. A wrong branch may reach into the line behind the one where it begins
    cl_t        ch;
    logic [4:0] cn;
    always_comb begin
        ch = cl_head; cn = cl_n;
        if (ret) begin ch = ret_cl; cn = cl_n - 5'(4'(ret_cl - cl_head)); end
        if (out_v && out_ready && st == RUN && !same) cn = cn + 5'd1;
        if (redirect && 5'(4'(kill_cl - ch)) + 5'd2 < cn) cn = 5'(4'(kill_cl - ch)) + 5'd2;
        else if (redo && !redirect && 5'(4'(redo_cl - ch)) + 5'd1 < cn) cn = 5'(4'(redo_cl - ch)) + 5'd1;
        if (trap || go) cn = '0;
        if (real_) ch = '0;                     // the lines that start a handler have the number 0
    end
    always_ff @(posedge clk) begin
        // Misses
        if (want && have == '0 && !(m[0].v && m[1].v)) begin
            m[m[0].v] <= '{v: 1'b1, demand: 1'b1, begun: 1'b0, nc: nc, io: !mem.rd, stale: 1'b0, line: cs_line, lin: lin[31:6], pos: lin[5:0], got: '0};
        end
        for (int i = 0; i < 2; i++) if (want && have[i] && !m[i].demand && !m[i].begun) begin
            m[i].demand <= 1'b1; m[i].pos <= lin[5:0];
        end
        if (ahead && !(m[0].v && m[1].v))
            m[m[0].v] <= '{v: 1'b1, demand: 1'b0, begun: 1'b0, nc: 1'b0, io: !mem.rd, stale: 1'b0, line: next, lin: line_n, pos: '0, got: '0};
        if (im_dv) begin md[im_did][64 * im_dn +: 64] <= im_d; m[im_did].got[im_dn] <= 1'b1; end

        // Predecoding
        if (pick_v) begin
            job <= J_FILL; jk <= pick; jway <= old_way; ja <= {m[pick].lin, 3'd0}; jrun <= 1'b0;
            m[pick].begun <= 1'b1;
        end else if (job == J_IDLE && redo_q && !flush) begin
            job <= J_REDO; redo_q <= 1'b0; jfirst <= 1'b1;
            ja <= 29'((cs_base + pc) >> 3); jpos <= 3'(cs_base[2:0] + pc[2:0]);
        end
        if (job == J_FILL && j_ok) begin
            ja <= ja + 29'd1; jrun <= known;
            if (last_q) begin
                job <= J_IDLE; m[jk].v <= 1'b0;
                pre_v <= known; pre_n <= m[jk].lin + 26'd1;
            end
        end
        if (job == J_REDO) begin
            if (!j_ok) begin                    // the fetch will miss there
                job <= J_IDLE;
                pre_v <= !jfirst && ja[5:3] == '0; pre_n <= ja[31:6];
            end else begin
                jfirst <= 1'b0; ja <= ja + 29'd1;
                // To the end of the line, and as far as the last instruction reaches into the next one
                if (last_q ? !p_mid : jtail && !p_mid) begin
                    job <= J_IDLE;
                    pre_v <= last_q; pre_n <= ja[31:6] + 26'd1;
                end
                if (last_q) jtail <= 1'b1;
            end
        end else jtail <= 1'b0;
        // An instruction goes on from a line that will not stay into one that may be in the cache with other marks: now or never
        if (job == J_FILL && j_ok && last_q && m[jk].nc && !m[jk].stale && known && p_mid && !flush) begin
            job <= J_REDO; jfirst <= 1'b0; jtail <= 1'b1;
        end

        // Translation
        if (!iq_v) begin iq_v <= st == RUN && idle && !t_ok && !pick_v && !flush && !over; iq_lin <= lin[31:12]; end
        else if (t_done || t_fault || flush || st != RUN) iq_v <= 1'b0;

        // Lines that are not cacheable
        if (drop && !ic_inv && !pick_v) begin drop <= 1'b0; once <= 1'b0; end
        if (once && (flush || (out_v && out_ready && st == RUN && cs_line != once_l))) drop <= 1'b1;
        if (job == J_FILL && j_ok && last_q && m[jk].nc) begin
            once <= 1'b1; once_l <= m[jk].line; drop <= m[jk].stale || flush;
            for (int p = 0; p < 2; p++) for (int x = 0; x < 2; x++) if (cl_v[p][x] && cl_line[p][x] == m[jk].line) drop <= 1'b1;
        end
        for (int i = 0; i < 2; i++) begin
            // Not into the cache: it would also take the predecoder's state away from the line that is needed
            if (m[i].v && m[i].nc && m[i].stale && !m[i].begun && m[i].got == '1) m[i].v <= 1'b0;
            if (flush) m[i].stale <= 1'b1;
            for (int p = 0; p < 2; p++) for (int x = 0; x < 2; x++) if (cl_v[p][x]) begin
                if (cl_line[p][x] == m[i].line) m[i].stale <= 1'b1;
                if (once && cl_line[p][x] == once_l) drop <= 1'b1;
            end
        end

        // The window leaves
        cs_wait <= cs_busy && ((there && !same) || (st == RUN && idle && ok && !here && nc));
        if (out_v && out_ready) begin
            if (out.exc != X_NONE) st <= WAIT_;
            else begin
                pc <= out.taken ? out.target : out.eip + 32'd16;
                cur_v <= 1'b1; cur <= cs_line;
                if (!same) cl[cl_new] <= cs_line;
            end
        end
        if (t_fault && iq_v && st == RUN) begin st <= FAULT; why <= X_PAGE; pf <= '{cr2: cs_base + pc, code: t_code}; end
        if (st == RUN && over) begin st <= FAULT; why <= X_LIMIT; end
        if (st == DRAIN && ls_empty) st <= RUN;
        if (ret) confirm <= 1'b0;
        if (flush) begin
            pc <= pc_n; cur_v <= 1'b0; st <= RUN; redo_q <= redo && !trap && !redirect;
            if (job == J_REDO) begin job <= J_IDLE; pre_v <= 1'b0; end
            if (real_) st <= STOP;
            else if (trap && trap_exc != X_SYNC) begin st <= DRAIN; confirm <= 1'b1; end
            else if (trap || go) confirm <= 1'b0;
        end
        cl_head <= ch; cl_n <= cn;
        if (!rst_n) begin
            st <= STOP; m[0].v <= 1'b0; m[1].v <= 1'b0; job <= J_IDLE; redo_q <= 1'b0; pre_v <= 1'b0; iq_v <= 1'b0; cur_v <= 1'b0;
            confirm <= 1'b0; cs_wait <= 1'b0; cl_n <= '0; cl_head <= '0; jtail <= 1'b0; once <= 1'b0; drop <= 1'b0;
        end
    end
    assign pm.use_ = there && out_v && out_ready && !same;
    assign pm.miss = want && have == '0 && !(m[0].v && m[1].v);
endmodule
