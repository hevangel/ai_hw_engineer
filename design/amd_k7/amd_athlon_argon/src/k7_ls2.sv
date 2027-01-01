// LS2: 32 accesses that have been to the cache, in program order (specification 9.1 and 9.2).
//
// It remembers what each one still needs, finds the store that a load depends on, and chooses what goes to the cache again.
// ASSUMPTION A29: a ring; its places are free again in order.
module k7_ls2
    import k7_pkg::*;
#(
    parameter int N = 32
) (
    input  logic               clk, rst_n,
    input  kill_t              kill,
    input  logic [4:0]         line,            // the oldest line of the ICU
    input  logic [2:0]         safe,
    input  logic               old_v,
    input  tag_t               old,
    // From LS1
    output logic [1:0]         room,            // how many may come
    output logic [1:0][4:0]    next,            // the places that they get
    input  logic [1:0]         in_v,
    input  lsq_t [1:0]         in,
    input  lss_t [2:0]         lss,
    input  lsf_t               lsf,
    // Second tries of loads and tags; stores that write the cache
    output logic [1:0]         try_v, wr_v,
    output logic [1:0][4:0]    try_i, wr_i,
    output try_t [1:0]         try_, wr,
    input  logic [1:0]         try_go, wr_go,
    output logic               urgent,          // stores first
    // Translation, at the end of A
    input  logic [1:0]         tr_v, tr_part,
    input  logic [1:0][4:0]    tr_i,
    input  page_t [1:0]        tr_page,
    input  mem_t [1:0]         tr_mem,
    input  logic [1:0]         tr_ok,           // now all parts are translated
    // Search for loads and prefetches, in $
    input  logic [1:0][4:0]    s_i,
    output logic [1:0]         s_take, s_wait, s_data,     // take `s_d`; or wait for the data, or for the store itself
    output logic [1:0][4:0]    s_on,
    output logic [1:0][63:0]   s_d,
    output logic [1:0][1:0][35:6] s_line,       // the lines that the access touches
    // A store that has written: the first part, or all
    input  logic [1:0]         w_v, w_part,     // w_part: only the first part
    input  logic [1:0][4:0]    w_i,
    input  logic [1:0]         w_here,          // a store is in $
    input  logic               w_fail,          // one of them could not write: those behind it have to try again
    // Results, in RESP
    input  logic [1:0]         r_v,
    input  result_t [1:0]      r,
    input  logic [5:0]         ready,           // miss buffers
    input  logic               free,
    input  logic               gave_up,
    // Unit for uncached accesses: what it should do, what it has done
    output logic               un_v, un_strict,
    output logic [4:0]         un_i,
    output try_t               un,
    input  logic               uh_v, uh_st,
    input  logic [4:0]         uh_i,            // also while it is under way
    output logic               un_keep,
    input  logic               wb_strict, wb_room, wb_none,     // write buffers
    // Locked instructions (specification 9.11)
    output logic               lk_wait,         // a load would like to begin
    output logic               lk_sleep,        // a load waits for something that the lock would keep away
    output logic               lk_left,         // a store that ends a lock is permitted, but not written
    // Translation again
    output logic               tm_v,
    output logic [31:0]        tm_lin,
    output logic               tm_wr, tm_sup, tm_dirty, tm_pref,
    output tag_t               tm_tag,
    input  logic               td_done, td_fault,           // the answer, perhaps to an earlier request
    input  logic [31:0]        td_lin,
    input  logic               td_wr, td_sup,
    input  tag_t               td_tag,
    // To the ICU: stores and prefetches that are complete
    output logic [1:0]         st_v, st_fault, st_sync,
    output tag_t [1:0]         st_tag,
    // From the fetch: a store to this line, any access to that line
    input  pline_t             cs_line, cb_line,
    output logic               cs_busy, cb_busy,
    input  logic               cs_wait,         // the fetch waits for a store
    // A line has left the caches: a load that is done too early is done again (specification 9.10)
    input  logic               sn_v,
    input  pline_t             sn_line,
    output logic               re_v,
    output tag_t               re_tag,
    output logic               empty,
    // The access that nothing may hold up: the oldest store that is permitted, else the oldest MacroOp
    output logic               first_v,
    output logic [4:0]         first_i,
    output logic               first_hold,      // it needs these lines now
    output logic [1:0][35:6]   first_line
);
    typedef struct packed {
        logic        v;                         // not complete
        lsq_t        a;
        page_t [1:0] page;
        mem_t [1:0]  mem;
        logic        pv;                        // translated
        logic        busy;                      // on its way through a port
        wait_t       w;
        logic [4:0]  on;                        // miss buffer or store
        logic        part;                      // which part could not be translated
        logic        loaded, told, sync, bad;
        logic        probed;                    // a store: may be written; a prefetch: done
        logic        senior;                    // the ICU has permitted it
        logic        half;                      // the first part has written the cache
        logic        kept;                      // a load that is done, until it retires
    } ent_t2;
    ent_t2 [N-1:0] q;
    logic  [4:0]   head;
    logic  [5:0]   count;
    logic          dispute;
    logic          failed;                      // w_fail in the clock before

    function automatic ent_t2 fresh(lsq_t a);
        fresh = ent_t2'(0);
        fresh.v = 1'b1; fresh.a = a; fresh.busy = 1'b1; fresh.w = W_NONE;
    endfunction
    function automatic logic [15:0] bytes(lsq_t a);
        return bytes_of(a.lin[2:0], a.msz);
    endfunction
    function automatic logic split(lsq_t a);
        return bytes(a) >> 8 != '0;
    endfunction
    function automatic logic [3:0] dwords(lsq_t a);         // of both quadwords
        logic [15:0] b;
        b = bytes(a);
        return {b[15:12] != '0, b[11:8] != '0, b[7:4] != '0, b[3:0] != '0};
    endfunction
    function automatic logic [11:3] second(lsq_t a);        // offset of the second quadword
        return a.lin[11:3] + 9'd1;
    endfunction
    function automatic logic [31:0] lacks(lsq_t a, logic part);
        return part ? {a.lin[31:3] + 29'd1, 3'd0} : a.lin;
    endfunction
    function automatic logic aligned(lsq_t a);
        return a.msz == 3'd0 || (a.msz == 3'd1 && !a.lin[0]) || (a.msz == 3'd2 && a.lin[1:0] == '0) || (a.msz == 3'd3 && a.lin[2:0] == '0);
    endfunction
    function automatic try_t what(ent_t2 e);
        return '{tag: e.a.tag, own: e.a.own, d: e.a.d, msz: e.a.msz, lin: e.a.lin, load: e.a.ld && !e.loaded, st: e.a.st, pref: e.a.pref,
                 pw: e.a.pw, wr: e.a.wr, sup: e.a.sup, senior: e.senior, pv: e.pv, page: e.page, mem: e.mem, nt: e.a.nt, io: e.a.io, bad: e.bad, half: e.half, lock: e.a.lock, turn: 1'b1, sd: e.a.sd};
    endfunction

    // Uncached as a whole if one part is
    function automatic logic past_(ent_t2 e);
        return !cached(e.mem[0]) || (split(e.a) && !cached(e.mem[1]));
    endfunction
    function automatic logic strict(ent_t2 e);              // only in program order: not WC alone
        return e.mem[0].t != T_WC || (split(e.a) && e.mem[1].t != T_WC);
    endfunction
    function automatic logic plain(ent_t2 e);               // a store that only the cache gets
        return e.mem[0].t == T_WB && (!split(e.a) || e.mem[1].t == T_WB);
    endfunction

    // The ring, oldest first
    logic [N-1:0][4:0] at;
    always_comb for (int i = 0; i < N; i++) at[i] = head + 5'(i);
    assign next  = {5'(head + count[4:0] + 5'd1), 5'(head + count[4:0])};
    assign room  = count >= 6'd32 ? 2'd0 : count == 6'd31 ? 2'd1 : 2'd2;
    assign empty = count == '0;

    // ---- What may try again ----
    logic [N-1:0] can, need, awake, store, turn;
    always_comb begin
        logic stores;
        turn = '1; stores = 1'b0; lk_wait = 1'b0; lk_left = 1'b0;
        for (int i = 0; i < N; i++) if (6'(i) < count && q[at[i]].v) begin
            if (q[at[i]].a.lock && q[at[i]].a.ld && !q[at[i]].loaded && !q[at[i]].bad) begin
                turn[at[i]] = old_v && old == q[at[i]].a.tag && !stores;
                if (turn[at[i]] && !wb_none) begin lk_wait = 1'b1; turn[at[i]] = 1'b0; end
            end
            if (q[at[i]].a.lock && q[at[i]].a.st && (q[at[i]].senior || permitted(32'(at[i])))) lk_left = 1'b1;
            stores = stores || q[at[i]].a.st;
        end
    end
    // Of this instruction: in front of the locked load of the next one is a store
    always_comb begin
        logic stores;
        stores = 1'b0; lk_sleep = 1'b0;
        for (int i = 0; i < N; i++) if (6'(i) < count && q[at[i]].v) begin
            if (q[at[i]].a.lock && q[at[i]].a.ld && !q[at[i]].loaded && !q[at[i]].bad && !awake[at[i]] && !stores) lk_sleep = 1'b1;
            stores = stores || q[at[i]].a.st;
        end
    end
    always_comb
        for (int i = 0; i < N; i++) begin
            logic older;                        // the store that it waits for is still there
            older = q[q[i].on].v && q[q[i].on].a.st && 5'(q[i].on - head) < 5'(5'(i) - head);
            unique case (q[i].w)
                W_NONE:  awake[i] = 1'b1;
                W_MAB:   awake[i] = ready[q[i].on[2:0]];
                W_ANY:   awake[i] = free || (first_v && first_i == 5'(i));
                W_DATA:  awake[i] = !older || q[q[i].on].a.sdv;
                W_WRITE: awake[i] = !older;
                W_UNC:   awake[i] = uh_v && uh_i == 5'(i) && uh_st == q[i].senior;
                W_BUF:   awake[i] = q[i].mem[q[i].half].t == T_WB ? !wb_strict : wb_room;
                default: awake[i] = 1'b0;
            endcase
            store[i] = q[i].v && q[i].a.st && !q[i].bad;
            need[i]  = q[i].v && !q[i].busy && !(q[i].bad && (!q[i].a.ld || q[i].loaded)) && ((q[i].a.ld && !q[i].loaded) || !q[i].probed);
            can[i]   = need[i] && awake[i] && turn[i] && !killed_(i);
        end
    // It is complete, and so is everything before it: it stays, also if the next place traps in this clock
    function automatic logic permitted(int i);
        return q[i].a.tag.line == line && safe[q[i].a.tag.place];
    endfunction
    function automatic logic killed_(int i);
        return !q[i].senior && !permitted(i) && killed(q[i].a.tag, kill);
    endfunction
    always_comb begin
        logic [1:0] n;
        logic       stop;
        try_v = '0; try_i = '0; n = '0;
        for (int i = 0; i < N; i++) if (can[at[i]] && 6'(i) < count && !n[1]) begin
            try_v[n[0]] = 1'b1; try_i[n[0]] = at[i]; n = n + 2'd1;
        end
        // Stores in order: the two oldest ones that are not under way. After a failure nothing until it is known which one waits
        wr_v = '0; wr_i = '0; n = '0; stop = w_fail || failed;
        for (int i = 0; i < N; i++) if (store[at[i]] && 6'(i) < count && !(q[at[i]].senior && q[at[i]].busy) && !n[1] && !stop) begin
            if (q[at[i]].senior && q[at[i]].told && awake[at[i]]) begin
                wr_v[n[0]] = 1'b1; wr_i[n[0]] = at[i]; n = n + 2'd1;
                if (!plain(q[at[i]])) stop = 1'b1;              // alone
            end else stop = 1'b1;
        end
        for (int p = 0; p < 2; p++) begin try_[p] = what(q[try_i[p]]); wr[p] = what(q[wr_i[p]]); end
        // ASSUMPTION A31. A line that is kept out for a store may be what all younger loads want
        urgent = count >= 6'd24 || cs_wait || dispute || (uh_v && uh_st);
        for (int i = 0; i < N; i++) if (q[i].v && q[i].w == W_WRITE) urgent = 1'b1;
    end

    // ---- The youngest older store in the same doublewords. ASSUMPTION A32 ----
    always_comb
        for (int p = 0; p < 2; p++) begin
            ent_t2        l, s;
            logic [N-1:0] m;
            logic [4:0]   on;
            logic [63:0]  d;
            logic         dv, near_;
            l = q[s_i[p]];
            for (int i = 0; i < N; i++) begin
                s = q[i];
                m[i] = 1'b0;
                for (int x = 0; x < 2; x++) for (int y = 0; y < 2; y++) begin
                    logic [11:3] a, b;
                    logic [1:0]  da, db;
                    a  = x == 0 ? l.a.lin[11:3] : second(l.a);
                    b  = y == 0 ? s.a.lin[11:3] : second(s.a);
                    da = dwords(l.a)[2 * x +: 2]; db = dwords(s.a)[2 * y +: 2];
                    near_ = l.a.pref ? a[11:6] == b[11:6] && da != '0 && db != '0 : a == b && (da & db) != '0;
                    if (near_ && (!s.pv || l.page[x] == s.page[y])) m[i] = 1'b1;
                end
                m[i] = m[i] && s.v && s.a.st && 5'(5'(i) - head) < 5'(s_i[p] - head);
            end
            on = '0;
            for (int i = 0; i < N; i++) if (m[at[i]]) on = at[i];
            s = q[on];
            dv = s.a.sdv; d = s.a.sd;
            for (int k = 0; k < 3; k++) if (lss[k].v && lss[k].tag == s.a.tag && !s.senior) begin dv = 1'b1; d = {32'd0, lss[k].data}; end
            if (lsf.v && lsf.tag == s.a.tag && !s.senior) begin dv = 1'b1; d = lsf.data; end
            near_ = s.pv && s.a.lin[11:0] == l.a.lin[11:0] && l.a.msz <= s.a.msz && aligned(l.a) && aligned(s.a) && !s.a.hb && !l.a.pref &&
                    s.mem[0].t inside {T_WB, T_WT} && l.mem[0].t inside {T_WB, T_WT};           // ASSUMPTION A49
            s_on[p]   = on;
            s_take[p] = m != '0 && near_ && dv;
            s_data[p] = m != '0 && near_ && !dv;
            s_wait[p] = m != '0 && !near_;
            s_d[p]    = d;
            s_line[p] = {{l.page[1], second(l.a)[11:6]}, {l.page[0], l.a.lin[11:6]}};
        end

    // ---- Uncached: the oldest access that needs it. UC and CD wait until they are the oldest MacroOp and no store is left ----
    always_comb begin
        logic stores;
        un_v = 1'b0; un_i = '0; un_strict = 1'b0; stores = 1'b0;
        for (int i = 0; i < N; i++) if (6'(i) < count && q[at[i]].v) begin
            if (q[at[i]].w == W_UNC && !q[at[i]].busy && !un_v && !killed_(32'(at[i])) &&
                    (q[at[i]].senior || !strict(q[at[i]]) || (old_v && old == q[at[i]].a.tag && !stores))) begin
                un_v = 1'b1; un_i = at[i]; un_strict = !q[at[i]].senior && strict(q[at[i]]);
            end
            stores = stores || q[at[i]].a.st;
        end
        un = what(q[un_i]);
        un_keep = q[uh_i].v && !killed_(32'(uh_i)) && (q[uh_i].senior || !q[uh_i].loaded);
    end

    // ---- Order of loads. ASSUMPTION A57: only if an older load is not done ----
    always_comb begin
        logic  older;
        ent_t2 e;
        re_v = 1'b0; re_tag = q[head].a.tag; older = 1'b0;
        for (int i = 0; i < N; i++) begin
            e = q[at[i]];
            if (6'(i) < count && sn_v && e.kept && older && !re_v && !permitted(32'(at[i])) && !killed_(32'(at[i])) &&
                ({e.page[0], e.a.lin[11:6]} == sn_line || (split(e.a) && {e.page[1], second(e.a)[11:6]} == sn_line))) begin
                re_v = 1'b1; re_tag = e.a.tag;
            end
            older = older || (6'(i) < count && e.v && e.a.ld && !e.loaded);
        end
    end

    // ---- Translation: the oldest one that lacks it. The dirty bit waits until nothing can stop the store ----
    logic [4:0] ti;
    always_comb begin
        tm_v = 1'b0; ti = '0;
        for (int i = N - 1; i >= 0; i--)
            if (q[at[i]].v && q[at[i]].w == W_TLB && 6'(i) < count && !(q[at[i]].pv && !(old_v && old == q[at[i]].a.tag))) begin
                tm_v = 1'b1; ti = at[i];
            end
        tm_lin   = lacks(q[ti].a, q[ti].part);
        tm_wr    = q[ti].a.wr;
        tm_sup   = q[ti].a.sup;
        tm_pref  = q[ti].a.pref;
        tm_dirty = (q[ti].a.st || q[ti].a.lock) && old_v && old == q[ti].a.tag && (q[ti].pv || !split(q[ti].a));   // the other page may fault
        tm_tag   = q[ti].a.tag;
    end

    // ---- The ICU ----
    logic [1:0][4:0] ci;
    logic [N-1:0]    ripe;
    always_comb begin
        logic [1:0] n;
        for (int i = 0; i < N; i++)
            // A store that loads first may still fault afterwards, when its page needs the dirty bit
            ripe[i] = (q[i].v && !q[i].told && q[i].a.ld && q[i].a.st && q[i].loaded && q[i].bad) ||
                      (q[i].v && !q[i].told && !q[i].a.ld && (q[i].bad || (q[i].probed && (q[i].a.pref || q[i].a.sdv)))) ||
                      (q[i].v && !q[i].told && q[i].a.ld && q[i].a.st && q[i].loaded && !q[i].bad && q[i].probed && q[i].a.sdv);
        st_v = '0; ci = '0; n = '0;
        for (int i = 0; i < N; i++) if (ripe[at[i]] && 6'(i) < count && !n[1]) begin
            st_v[n[0]] = !killed_(32'(at[i])); ci[n[0]] = at[i]; n = n + 2'd1;
        end
        for (int k = 0; k < 2; k++) begin
            st_tag[k] = q[ci[k]].a.tag; st_fault[k] = q[ci[k]].bad && !q[ci[k]].a.pref; st_sync[k] = q[ci[k]].sync && !q[ci[k]].bad;
        end
    end

    // ---- Which one is first (ASSUMPTION A38) ----
    always_comb begin
        first_v = 1'b0; first_i = '0;
        for (int i = N - 1; i >= 0; i--) if (q[at[i]].v && 6'(i) < count && !q[at[i]].senior && old_v && old == q[at[i]].a.tag) begin
            first_v = 1'b1; first_i = at[i];
        end
        for (int i = N - 1; i >= 0; i--) if (q[at[i]].v && 6'(i) < count && q[at[i]].senior && q[at[i]].a.st) begin
            first_v = 1'b1; first_i = at[i];
        end
        first_line[0] = {q[first_i].page[0], q[first_i].a.lin[11:6]};
        first_line[1] = split(q[first_i].a) ? {q[first_i].page[1], second(q[first_i].a)[11:6]} : first_line[0];
    end
    assign first_hold = first_v && q[first_i].pv && q[first_i].w != W_TLB;

    // ---- The fetch ----
    always_comb begin
        cs_busy = 1'b0; cb_busy = 1'b0;
        for (int i = 0; i < N; i++) begin
            logic [35:6] a, b;
            a = {q[i].page[0], q[i].a.lin[11:6]};
            b = split(q[i].a) ? {q[i].page[1], second(q[i].a)[11:6]} : a;
            if (q[i].v && q[i].pv && q[i].a.st && (a == cs_line || b == cs_line)) cs_busy = 1'b1;
            if (q[i].v && q[i].pv && (a == cb_line || b == cb_line)) cb_busy = 1'b1;
        end
    end

    // ---- State ----
    logic [N-1:0] die;
    logic [5:0]   last;                         // places up to the last one that stays
    logic [2:0]   pop;
    always_comb begin
        last = '0;
        for (int i = 0; i < N; i++) begin
            die[i] = killed_(i);
            if ((q[at[i]].v || q[at[i]].kept) && !killed_(32'(at[i])) && 6'(i) < count) last = 6'(i) + 6'd1;
        end
        pop = 3'd4;
        for (int i = 3; i >= 0; i--) if (6'(i) >= count || q[at[i]].v || q[at[i]].kept) pop = 3'(i);
    end
    always_ff @(posedge clk) begin
        for (int i = 0; i < N; i++) begin
            for (int k = 0; k < 3; k++)
                if (lss[k].v && lss[k].tag == q[i].a.tag && !q[i].senior) begin q[i].a.sdv <= 1'b1; q[i].a.sd <= {32'd0, lss[k].data}; end
            if (lsf.v && lsf.tag == q[i].a.tag && !q[i].senior) begin q[i].a.sdv <= 1'b1; q[i].a.sd <= lsf.data; end
            if (permitted(i)) begin q[i].senior <= 1'b1; q[i].kept <= 1'b0; end
            if (q[i].w != W_TLB && awake[i]) q[i].w <= W_NONE;
            if (q[i].w == W_TLB && lacks(q[i].a, q[i].part) >> 12 == td_lin >> 12) begin
                if (td_done) q[i].w <= W_NONE;
                if (td_fault && q[i].a.tag == td_tag && q[i].a.wr == td_wr && q[i].a.sup == td_sup && !q[i].senior) begin q[i].w <= W_NONE; q[i].bad <= 1'b1; end
            end
        end
        for (int p = 0; p < 2; p++) begin
            if (try_go[p]) q[try_i[p]].busy <= 1'b1;
            if (wr_go[p]) q[wr_i[p]].busy <= 1'b1;
            if (tr_v[p]) begin q[tr_i[p]].page[tr_part[p]] <= tr_page[p]; q[tr_i[p]].mem[tr_part[p]] <= tr_mem[p]; end
            if (tr_v[p] && tr_ok[p]) q[tr_i[p]].pv <= 1'b1;
            if (st_v[p]) begin
                q[ci[p]].told <= 1'b1;
                if (q[ci[p]].a.pref) q[ci[p]].v <= 1'b0;
            end
        end
        if (w_fail) for (int i = 0; i < N; i++)
            if (q[i].senior && q[i].a.st && !(w_here[0] && w_i[0] == 5'(i)) && !(w_here[1] && w_i[1] == 5'(i))) q[i].busy <= 1'b0;
        for (int p = 0; p < 2; p++) begin
            if (w_v[p]) begin
                if (w_part[p]) q[w_i[p]].half <= 1'b1;
                else q[w_i[p]].v <= 1'b0;
            end
            if (r_v[p]) begin
                q[r[p].i].busy <= 1'b0;
                q[r[p].i].w    <= r[p].w;
                q[r[p].i].on   <= r[p].on;
                q[r[p].i].part <= r[p].part;
                if (r[p].sync) q[r[p].i].sync <= 1'b1;
                if (r[p].loaded) begin
                    q[r[p].i].loaded <= 1'b1;
                    if (!q[r[p].i].a.st || q[r[p].i].bad) q[r[p].i].v <= 1'b0;
                    q[r[p].i].kept <= !q[r[p].i].bad;
                end
                if (r[p].probed) q[r[p].i].probed <= 1'b1;
            end
        end
        for (int i = 0; i < N; i++) if (die[i]) begin q[i].v <= 1'b0; q[i].kept <= 1'b0; end
        for (int p = 0; p < 2; p++) if (in_v[p]) begin
            q[next[p]] <= fresh(in[p]);
        end
        failed <= w_fail;
        // Accesses that give up try again at once. They must not keep the oldest store from the ports
        dispute <= gave_up || (dispute && first_v && q[first_i].senior);
        head  <= head + 5'(pop);
        count <= (kill.v && in_v == '0 ? (last < 6'(pop) ? 6'(pop) : last) : count) - 6'(pop) + 6'(in_v[0]) + 6'(in_v[1]);
        if (!rst_n) begin
            head <= '0; count <= '0; dispute <= 1'b0;
            for (int i = 0; i < N; i++) begin q[i].v <= 1'b0; q[i].kept <= 1'b0; end
        end
    end

`ifdef FORMAL
`ifdef F_ORDER
    // A line leaves: some load of it is done, and an older one is not. The core starts again no later than there (A57)
    logic [4:0] f_y, f_o;                       // any two entries
    ent_t2      f_ye, f_oe;
    always_ff @(posedge clk) {f_y, f_o} <= {in[0].lin[4:0], in[0].tag.line};
    always_comb begin
        f_ye = q[f_y]; f_oe = q[f_o];
        if (sn_v && 6'(5'(f_y - head)) < count && 5'(f_o - head) < 5'(f_y - head) && f_ye.kept && f_oe.v && f_oe.a.ld && !f_oe.loaded &&
            !permitted(32'(f_y)) && !killed_(32'(f_y)) &&
            ({f_ye.page[0], f_ye.a.lin[11:6]} == sn_line || (split(f_ye.a) && {f_ye.page[1], second(f_ye.a)[11:6]} == sn_line)))
            assert (re_v);
        // It is such a load itself, or an older one: none in front of it that would do
        if (re_v && f_ye.kept && 5'(f_y - head) < 5'(f_o - head) && f_oe.a.tag == re_tag && f_oe.kept && 6'(5'(f_o - head)) < count) assert (sn_v);
        if (re_v) assert (sn_v);
    end
    (* keep *) logic cov;
    assign cov = re_v;
`else
    // One step from any state: a load gets each byte from the youngest older store that writes it, or waits
    localparam int F = `F_PART;                 // port
    logic [35:0]  f_a;                          // address of a byte
    logic [2:0]   f_k;                          // its place in the load
    logic [4:0]   f_i;                          // any other entry
    ent_t2        f_l, f_s, f_o;
    function automatic logic [35:0] where(ent_t2 e, logic [2:0] k);
        logic [12:0] x;
        x = {1'b0, e.a.lin[11:0]} + 13'(k);
        return {e.page[({1'b0, e.a.lin[2:0]} + 4'(k)) >= 4'd8], x[11:0]};
    endfunction
    function automatic logic writes(ent_t2 e, logic [35:0] a);
        writes = 1'b0;
        for (int k = 0; k < 8; k++) if (k < (32'd1 << e.a.msz) && where(e, 3'(k)) == a) writes = 1'b1;
    endfunction
    function automatic logic touches(ent_t2 e, logic [35:0] a);     // only the offset is known
        touches = 1'b0;
        for (int k = 0; k < 8; k++) if (k < (32'd1 << e.a.msz) && 12'(where(e, 3'(k))) == a[11:0]) touches = 1'b1;
    endfunction
    function automatic logic ahead(logic [4:0] x, logic [4:0] y);
        return 5'(x - head) < 5'(y - head);
    endfunction
    logic f_older;                              // f_i is a store in front of the load that writes the byte, or may write it
    logic f_waits;
    always_ff @(posedge clk) {f_k, f_i} <= {in[0].lin[2:0], in[0].tag.line};     // arbitrary
    always_comb begin
        f_l = q[s_i[F]]; f_s = q[f_i]; f_o = q[s_on[F]];
        assume (f_l.a.msz <= 3'd3 && f_s.a.msz <= 3'd3 && f_o.a.msz <= 3'd3);
        assume (4'(f_k) < (4'd1 << f_l.a.msz) && !f_l.a.pref);
        f_a = where(f_l, f_k);
        f_older = f_s.v && f_s.a.st && ahead(f_i, s_i[F]) && (f_s.pv ? writes(f_s, f_a) : touches(f_s, f_a));
        f_waits = s_data[F] || s_wait[F];
    end
    always_comb begin
        assert (3'(s_take[F]) + 3'(s_data[F]) + 3'(s_wait[F]) <= 3'd1);
        if (f_older) assert (s_take[F] || f_waits);
        if (s_take[F]) begin
            assert (f_o.v && f_o.pv && f_o.a.st && ahead(s_on[F], s_i[F]) && writes(f_o, f_a));
            assert (where(f_o, f_k) == f_a && 4'(f_k) < (4'd1 << f_o.a.msz));                    // the same place in both
            if (f_older) assert (!ahead(s_on[F], f_i));                                          // nothing younger
            if (f_o.senior) assert (f_o.a.sdv && s_d[F] == f_o.a.sd);
        end
        if (f_waits) assert (f_o.v && f_o.a.st && ahead(s_on[F], s_i[F]));                       // no waiting for itself
        // Stores leave in order, and only with permission
        for (int p = 0; p < 2; p++) if (wr_v[p]) begin
            assert (q[wr_i[p]].senior && q[wr_i[p]].told && !w_fail && !failed);
            if (store[f_i] && ahead(f_i, wr_i[p]) && 6'(5'(f_i - head)) < count)
                assert ((f_s.senior && f_s.busy) || (p == 1 && wr_v[0] && wr_i[0] == f_i));
        end
    end
    (* keep *) logic cov;
    assign cov = s_take[F] && f_older && f_i == s_on[F] && f_k == 3'd3 && f_l.a.msz == 3'd2;
`endif
`endif
endmodule
