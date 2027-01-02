// Memory order buffer and non-blocking L1 data cache.
//
// Loads run out of order. A load that cannot finish waits in the load buffer
// for its cause (older store, line fill, translation) and is dispatched
// again; others go on meanwhile. Stores wait in the store buffer until they
// have retired and then write the cache in program order. Up to four lines
// are fetched at the same time, and a load can take its data from a line
// buffer before the whole line has arrived.
//
// Pipeline of a load: M1 address, M2 translation, tags, store buffer,
// M3 alignment and result: latency 3.
module p6_mob
    import p6_pkg::*;
#(parameter int ROB_N = 40, parameter int LB_N = 16, parameter int SB_N = 12,
  parameter int MSHR = 4, parameter bit FORWARD = 1) (
    input  logic          clk, rst_n, cache_req, cache_wb,
    output logic          data_empty,
    input  logic [1:0][2:0] data_type,
    output logic          direct_load, direct_store,
    input  logic          direct_ack, direct_inv,
    input  logic [35:5]   direct_inv_pa,
    input  logic [255:0]  direct_data,
    output logic [35:5]   direct_pa,
    output logic [31:0]   direct_mask,
    output logic [255:0]  direct_wdata,
    output logic [2:0]    direct_type,
    input  logic          apic_en, apic_ready,
    input  logic [35:12]  apic_page,
    output logic          apic_req, apic_write, apic_dword,
    output logic [11:0]   apic_addr,
    output logic [31:0]   apic_wdata,
    input  logic [31:0]   apic_rdata,
    input  logic          fetch_v, fetch_reset,
    input  logic [35:5]   fetch_line,
    output logic          fetch_wait,
    output logic [ROB_N-1:0] code_store,
    // Allocation with the alias table, in program order
    input  uop_t [2:0]    al_u,
    input  logic [1:0]    al_n,
    input  tag_t          tail,
    output logic [4:0]    lb_room, sb_room,
    // Dispatched operations in M1
    output logic          ld_ready, sta_ready,   // the port takes a micro-op in this clock
    input  logic          ld_v,
    input  tag_t          ld_tag,
    input  logic [31:0]   ld_la,
    input  logic          sta_v,
    input  tag_t          sta_tag,
    input  logic [31:0]   sta_la,
    input  logic          std_v,
    input  tag_t          std_tag,
    input  logic [63:0]   std_d,
    // Translation in M2, same clock: 0 load, 1 store address
    output logic          t_rmw,
    output logic [1:0]    t_v,
    output logic [1:0][31:0] t_la,
    input  logic [1:0]    t_hit, t_fault,
    input  logic [1:0][35:12] t_pa,
    input  logic          t_wake,                // the translation buffer has changed
    input  logic [ROB_N-1:0] unaligned,          // #AC still requires translation of both pages
    input  logic [ROB_N-1:0] seg_bad,            // by tag: outside its segment, so a fault without translation
    output logic [1:0]    t_old,                 // the requester is the oldest, and no retired store is waiting
    // Page table entries for the walker, see p6_mmu
    input  logic          w_v,
    input  logic [35:3]   w_pa,
    input  logic          w_hi,
    input  logic [6:5]    w_set,
    input  logic [31:0]   w_exp,
    output logic          w_ack,
    output logic [63:0]   w_d,
    input  logic          w_wr,                  // write the bytes `w_be` of the quadword (p6_sys)
    input  logic [7:0]    w_be,
    input  logic [63:0]   w_wd,
    // Results
    output wb_t           ld_wb,
    output logic          sta_fin, std_fin, sta_fault,
    output tag_t          sta_ftag, std_ftag,
    // Retirement and recovery
    input  logic [2:0]    rt_v,
    input  tag_t [2:0]    rt_tag,
    input  tag_t          head,
    input  logic          restart, clear,
    input  tag_t          restart_tag,
    output logic          nuke,                  // a load has seen a value that is out of order
    output tag_t          nuke_tag,
    output logic          sb_empty,
    // Second-level cache: line requests, chunks of eight bytes in any order, evicted lines
    output logic          rq_v,
    output logic [1:0]    rq_id,
    output logic [35:3]   rq_pa,                 // wanted chunk first
    output logic          rq_own,                // for writing
    input  logic          rq_ready,
    input  logic          rs_v,
    input  logic [1:0]    rs_id, rs_chunk,
    input  logic [63:0]   rs_d,
    input  logic          rs_shared,
    output logic          ev_v,
    output logic [35:5]   ev_pa,
    output logic [255:0]  ev_d,
    input  logic          ev_ready,
    // Snoops, answered in the same clock. The L2 sends none for a line while
    // it is transferring that line.
    input  logic          sn_v, sn_inv,
    input  logic [35:5]   sn_pa,
    output logic          sn_hit, sn_hitm,
    output logic [255:0]  sn_d
);
    typedef logic [3:0] idx_t;
    function automatic logic [6:0] age(input tag_t t);
        return t >= head ? {1'b0, t} - {1'b0, head} : {1'b0, t} + 7'(ROB_N) - {1'b0, head};
    endfunction
    function automatic logic [3:0] bytes(input logic [1:0] s);
        return 4'd1 << s;
    endfunction
    function automatic idx_t inc(input idx_t i, input int n);
        return 32'(i) == n - 1 ? 4'd0 : i + 4'd1;
    endfunction

    // ------------------------------------------------------------------
    // Load buffer. `why` says what a waiting load needs.
    typedef enum logic [2:0] {W_NEW, W_PIPE, W_GO, W_STORE, W_FILL, W_ANY, W_TLB, W_DONE} why_t;
    typedef struct packed {
        logic            v;
        tag_t            tag;
        logic [1:0]      sz;
        logic            sx, rmw;
        logic [SB_N-1:0] older;                  // stores before this load that are still buffered
        why_t            why;
        idx_t            sb;                     // store waited for
        logic            sba, sbc;               // ... until its address is known, until it is in the cache
        logic [1:0]      fb;                     // line buffer waited for
        logic            part;                   // second line of an access across two
        logic            probe, checked;         // translate both pages before a device read
        logic            low_device;             // low bytes already consumed from UC, WC or APIC
        logic [63:0]     low;
        logic [31:0]     la;
        logic [35:5]     pa0;
        logic            stale;                  // read, then changed by another processor
    } lb_t;
    lb_t lb [LB_N];
    idx_t lh, lt;
    logic [4:0] ln;

    typedef struct packed {
        logic        v;
        tag_t        tag, dtag;
        logic        dtv;                        // the data micro-op has been allocated
        logic [1:0]  sz;
        logic        av, dv, senior;
        logic        split;                      // crosses a line
        logic        asked;                      // the address micro-op has been dispatched
        logic        tlb, go, part;              // address waits for translation, is to be dispatched again, second line
        logic [31:0] la;
        logic [35:5] pa0, pa1;
        logic [2:0] type0, type1;
        logic [63:0] d;
    } sb_t;
    sb_t sb [SB_N];
    idx_t sh, st;
    logic [4:0] sn;
    logic commit;                                // the oldest store leaves
    assign lb_room = 5'(LB_N) - ln;
    assign sb_room = 5'(SB_N) - sn;
    // One 32-byte write-combining buffer. Only retired stores enter.
    // Drain on a conflicting operation, a full line or four idle clocks.
    logic [31:0] wc_mask;
    logic [35:5] wc_pa;
    logic [255:0] wc_data;
    logic [1:0] wc_age;
    logic wc_valid, wc_push, wc_drain, store_pending, bypass_store;
    assign wc_valid = |wc_mask;
    assign sb_empty = sn == 0 && !wc_valid;

    // Conservative record of fetched physical lines. Require both a page
    // and a line match: same-page data and equal offsets on other pages
    // otherwise cause unnecessary replay. Aliases still match both maps.
    // A fetch racing an already retired store must wait for ownership
    // and the corresponding I-cache invalidation, even on a new page.
    logic [255:0] fetched, fetched_pages;
    function automatic logic seen_code(input logic [19:5] addr);
        return fetched_pages[addr[19:12]] && fetched[addr[12:5]];
    endfunction
    always_ff @(posedge clk) begin
        if (fetch_v) begin
            fetched[fetch_line[12:5]] <= 1;
            fetched_pages[fetch_line[19:12]] <= 1;
        end
        if (!rst_n || fetch_reset) begin fetched <= 0; fetched_pages <= 0; end
    end
    always_comb begin
        fetch_wait = wc_valid && wc_pa == fetch_line; code_store = 0;
        for (int e = 0; e < SB_N; e++) begin
            logic same_line;
            same_line = sb[e].pa0 == fetch_line || (sb[e].split && sb[e].pa1 == fetch_line);
            if (!(sb[e].v && sb[e].av && sb[e].dtv)) continue;
            if (sb[e].senior) fetch_wait |= same_line;
            else if ((fetch_v && same_line) || seen_code(sb[e].pa0[19:5]) ||
                     (sb[e].split && seen_code(sb[e].pa1[19:5])))
                code_store[sb[e].dtag] = 1;
        end
    end

    // ------------------------------------------------------------------
    // Cache: 128 sets, two or four ways, 32-byte lines, MESI
    localparam logic [1:0] I = 0, S = 1, X = 2, M = 3;
    logic [23:0]  tg [128][DC_WAYS];
    logic [1:0]   ms [128][DC_WAYS];
    logic [255:0] da [128][DC_WAYS];
    localparam int WAY_BITS = $clog2(DC_WAYS);
    typedef logic [WAY_BITS-1:0] way_t;
    typedef logic [DC_WAYS-2:0] tree_t;
    tree_t [127:0] lru;

    // ASSUMPTION: binary-tree pseudo-LRU for SL264. The two-way tree
    // degenerates to the Pro's single replacement bit.
    function automatic way_t victim(input tree_t tree);
        int node;
        node = 0;
        for (int i = WAY_BITS-1; i >= 0; i--) begin
            victim[i] = tree[node];
            node = 2*node + 1 + int'(victim[i]);
        end
    endfunction
    function automatic tree_t touch(input tree_t tree, input way_t way);
        int node;
        node = 0;
        touch = tree;
        for (int i = WAY_BITS-1; i >= 0; i--) begin
            touch[node] = !way[i];
            node = 2*node + 1 + int'(way[i]);
        end
    endfunction

    typedef struct packed {
        logic         v, own, sent, dead, shared;
        logic [35:3]  pa;
        logic [3:0]   got;
        logic [255:0] d;
    } fb_t;
    fb_t fb [4];
    logic ew;                                    // evicted line waits for the L2
    logic [35:5] ewa; logic [255:0] ewd;
    // The store buffer is empty at entry. Drain any speculative fills
    // before walking the sets. Dirty lines use the normal eviction buffer.
    logic [7+WAY_BITS:0] scan;
    logic [6:0] scan_set;
    way_t scan_way; logic filling_cache;
    assign scan_set = scan[WAY_BITS+:7];
    assign scan_way = scan[WAY_BITS-1:0];
    assign filling_cache = fb[0].v || fb[1].v || fb[2].v || fb[3].v;
    assign data_empty = scan[7+WAY_BITS] && !ew && !filling_cache;
    assign ev_v = ew; assign ev_pa = ewa; assign ev_d = ewd;

    // ------------------------------------------------------------------
    // M1: a new load, or one from the load buffer
    logic        rv; idx_t ri;                   // chosen for dispatch from the buffer
    logic        r1v; idx_t r1i;
    logic        m1v; idx_t m1i; logic [31:0] m1la;
    always_comb begin
        rv = 0; ri = 0;
        for (int k = LB_N - 1; k >= 0; k--) begin
            idx_t e;
            e = idx_t'((32'(lh) + k) % LB_N);
            if (lb[e].v && lb[e].why == W_GO && !(r1v && r1i == e)) begin rv = 1; ri = e; end
        end
        m1v = 0; m1i = r1i;
        if (!r1v) for (int e = 0; e < LB_N; e++) if (ld_v && lb[e].v && lb[e].tag == ld_tag && lb[e].why == W_NEW) begin m1v = 1; m1i = 4'(e); end
        m1la = r1v ? (lb[r1i].part ? {lb[r1i].la[31:5] + 27'd1, 5'b0} : lb[r1i].la) : ld_la;
        if (r1v) m1v = lb[r1i].v && lb[r1i].why == W_PIPE;
    end
    assign ld_ready = !rv;

    // Store address pipeline. An access across two lines passes twice.
    logic qv; idx_t qi;                          // chosen for dispatch from the buffer
    logic q1v; idx_t q1i;
    logic s1v, s2v, s2part, s2ok; idx_t s1i, s2i; logic [31:0] s1la, s2la;
    always_comb begin
        qv = 0; qi = 0;
        // The oldest first: a younger one must not keep it from a translation
        for (int k = SB_N - 1; k >= 0; k--) begin
            idx_t e;
            e = idx_t'((32'(sh) + k) % SB_N);
            if (sb[e].v && sb[e].go && !(q1v && q1i == e)) begin qv = 1; qi = e; end
        end
        s1v = 0; s1i = q1i; s1la = sta_la;
        if (q1v) begin
            s1v = sb[q1i].v; s1la = sb[q1i].part ? {sb[q1i].la[31:5] + 27'd1, 5'b0} : sb[q1i].la;
        end else for (int e = 0; e < SB_N; e++) if (sta_v && sb[e].v && !sb[e].asked && sb[e].tag == sta_tag) begin s1v = 1; s1i = 4'(e); end
    end
    assign sta_ready = !qv;
    assign s2ok = s2v && sb[s2i].v;
    assign s2part = sb[s2i].part;
    // ------------------------------------------------------------------
    // M2
    logic m2part;                                // the address is that of the second line
    logic m2v; idx_t m2i; logic [31:0] m2la;
    logic l2v;                                   // still wanted
    logic [35:3] pa;
    logic across;                                // needs two lines
    logic hit; way_t hw; logic [255:0] line;
    why_t why; idx_t wsb; logic wsbc, wsba; logic [1:0] wfb;
    logic fwd; logic [63:0] fwdd;
    logic newfb; logic [1:0] freefb; logic havefb;
    logic fromcache;
    assign l2v = m2v && lb[m2i].v && lb[m2i].why == W_PIPE;
    assign across = 6'(lb[m2i].la[4:0]) + 6'(bytes(lb[m2i].sz)) > 6'd32;
    assign t_rmw = lb[m2i].rmw;
    assign t_la = {s2la, m2la};
    // A segment violation stands for a translation that says no
    logic [1:0] sbad, xhit, xflt;
    assign sbad = {seg_bad[sb[s2i].tag], seg_bad[lb[m2i].tag]};
    assign t_v = {s2ok, l2v} & ~sbad;
    assign xhit = t_hit | sbad;
    assign xflt = t_fault | sbad;
    assign pa = {t_pa[0], m2la[11:3]};
    // APIC reads are side-effecting. Wait for the head and the drain
    // of all older stores. Only retired stores may write a register.
    logic apic_load, apic_store, apic_read;
    assign apic_load = apic_en && t_pa[0] == apic_page;
    // A high-page fault must not consume the low bytes of a device.
    // Check the high translation first after translating the low one.
    logic load_ac, check_high, translation_only;
    assign check_high = across && &lb[m2i].la[11:5] && !lb[m2i].part &&
                        !lb[m2i].checked && (apic_load || data_type[0] != MT_WB);
    assign translation_only = load_ac || check_high || lb[m2i].probe;
    assign load_ac = unaligned[lb[m2i].tag];
    // If the cached half was invalidated while the second address
    // was in flight, restart before issuing a side-effecting read.
    logic restart_split, device_read;
    assign restart_split = m2part && (!lb[m2i].part ||
        (sn_v && sn_inv && sn_pa == lb[m2i].pa0 && !lb[m2i].probe && !lb[m2i].low_device));
    assign device_read = apic_load || data_type[0] inside {MT_UC, MT_WC};
    assign apic_read = !restart_split && !translation_only && l2v && xhit[0] && !xflt[0] && apic_load && t_old[0] && !clear;
    assign apic_req = apic_read || apic_write;
    assign apic_addr = apic_write ? sb[sh].la[11:0] : m2la[11:0];
    assign apic_dword = apic_write ? sb[sh].sz == 2 : lb[m2i].sz == 2;
    assign apic_wdata = sb[sh].d[31:0];
    // WT and WP read misses request a full line. Allocate clean ways
    // only, and invalidate the cached copy on write-through traffic.
    logic cache_read; way_t clean_way;
    assign cache_read = data_type[0] inside {MT_WT, MT_WP};
    always_comb begin
        hit = 0; hw = 0; clean_way = victim(lru[pa[11:5]]);
        for (int w = 0; w < DC_WAYS; w++) begin
            if (ms[pa[11:5]][w] != I && tg[pa[11:5]][w] == pa[35:12]) begin hit = 1; hw = way_t'(w); end
            if (ms[pa[11:5]][w] == I) clean_way = way_t'(w);
        end
        if (ms[pa[11:5]][clean_way] == M)
            for (int w = 0; w < DC_WAYS; w++)
                if (ms[pa[11:5]][w] != M) clean_way = way_t'(w);
    end
    assign direct_load = !restart_split && !translation_only && !(cache_read && hit) && l2v && xhit[0] && !xflt[0] && !apic_load && data_type[0] != MT_WB &&
                         t_old[0] && !clear;
    // A store address that is in its own M2 is already visible
    function automatic logic known(input idx_t e);
        return sb[e].av || (s2ok && s2i == e && xhit[1] && !xflt[1]);
    endfunction
    function automatic logic [31:0] sla(input idx_t e);
        return sb[e].av || s2part ? sb[e].la : s2la;
    endfunction
    function automatic logic [35:5] spa(input idx_t e);
        return sb[e].av || s2part ? sb[e].pa0 : {t_pa[1], s2la[11:5]};
    endfunction
    always_comb begin
        idx_t e;
        logic [11:0] d0, d1;
        logic [3:0] want;
        logic seen;
        logic [2:0] x;                           // chunk of a byte, with the line
        x = 0;
        line = 0; why = W_DONE; wsb = 0; wsbc = 0; wsba = 0; wfb = 0; e = 0; d0 = 0; d1 = 0; fwd = 0; fwdd = 0; newfb = 0; seen = 0; fromcache = 0;
        havefb = 0; freefb = 0;
        for (int i = MSHR - 1; i >= 0; i--) if (!fb[i].v) begin havefb = 1; freefb = 2'(i); end
        line = da[pa[11:5]][hw];
        // Chunks this access reads
        want = 0;
        for (int b = 0; b < 8; b++) if (4'(b) < bytes(lb[m2i].sz)) begin
            x = 3'((6'(lb[m2i].la[4:0]) + 6'(b)) >> 3);
            if (x[2] == lb[m2i].part) want[x[1:0]] = 1;
        end
        // Stores before the load, youngest first
        // (each index from `st` itself: stepping it down makes a long chain of gates)
        for (int k = 0; k < SB_N; k++) begin
            e = idx_t'((32'(st) + SB_N - 1 - k) % SB_N);
            if (sb[e].v && lb[m2i].older[e] && !known(e) && !seen) begin
                seen = 1; why = W_STORE; wsb = e; wsba = 1;
            end
        end
        if (!seen) begin
            for (int k = 0; k < SB_N; k++) begin
                e = idx_t'((32'(st) + SB_N - 1 - k) % SB_N);
                d0 = lb[m2i].la[11:0] - sla(e)[11:0]; d1 = sla(e)[11:0] - lb[m2i].la[11:0];
                if (sb[e].v && lb[m2i].older[e] && !seen && (d0 < 12'(bytes(sb[e].sz)) || d1 < 12'(bytes(lb[m2i].sz)))) begin
                    seen = 1;
                    if (FORWARD && !across && d0 == 0 && lb[m2i].sz <= sb[e].sz && spa(e) == pa[35:5]) begin
                        if (sb[e].dv) begin fwd = 1; fwdd = sb[e].d; end
                        else begin why = W_STORE; wsb = e; end
                    end else begin why = W_STORE; wsb = e; wsbc = 1; end
                end
            end
        end
        if (l2v && !xhit[0]) why = W_TLB;
        // A page fault takes priority over #AC. Finish the translation
        // without consuming device data if the access cannot retire.
        else if (l2v && (xflt[0] || translation_only)) why = W_DONE;
        else if (l2v && apic_load) begin
            why = apic_read && apic_ready ? W_DONE : W_GO;
            fwd = 1; fwdd = {32'd0, apic_rdata};
        end
        else if (l2v && data_type[0] != MT_WB) begin
            fwd = 0;
            if (cache_read && hit && t_old[0]) begin why = W_DONE; fromcache = 1; end
            else begin
                why = direct_load && direct_ack ? W_DONE : W_GO;
                line = direct_data;
            end
        end
        else if (!seen) begin
            if (hit) fromcache = 1;
            else begin
                why = havefb && !(ew && ewa == pa[35:5]) ? W_FILL : W_ANY; wfb = freefb; newfb = l2v && why == W_FILL;
                for (int i = 0; i < 4; i++) if (fb[i].v && fb[i].pa[35:5] == pa[35:5]) begin
                    newfb = 0; why = W_FILL; wfb = 2'(i);
                    if ((want & ~fb[i].got) == 0 && !fb[i].dead) begin why = W_DONE; line = fb[i].d; end
                    // A chunk that arrives now is there when the load comes back
                    else if (fb[i].dead) why = W_ANY;
                    else if (rs_v && rs_id == 2'(i) && (want & ~(fb[i].got | (4'd1 << rs_chunk))) == 0) why = W_GO;
                end
            end
        end
        // Snoop of the same line in this clock
        if (l2v && sn_v && sn_inv && sn_pa == pa[35:5] && why == W_DONE && !fwd && !device_read && !translation_only) why = W_GO;
        // The first half has been changed meanwhile: start again
        if (l2v && restart_split) begin why = W_GO; newfb = 0; fromcache = 0; end
        if (!l2v) newfb = 0;
    end

    // M3
    logic m3v, m3f, m3sx; tag_t m3tag; logic [1:0] m3sz; logic [63:0] m3d;
    logic [63:0] raw;
    always_comb begin
        logic [511:0] w;
        // bytes of this line, at their place in the operand
        w = lb[m2i].part ? {line, 256'b0} : {256'b0, line};
        raw = 64'(w >> {lb[m2i].la[4:0], 3'b0});
        if (lb[m2i].part) begin
            raw = raw | lb[m2i].low;
        end
        if (fwd) raw = fwdd;
    end
    always_comb begin
        ld_wb = '0; ld_wb.v = m3v; ld_wb.tag = m3tag; ld_wb.fault = m3f;
        case (m3sz)
            0: ld_wb.d = {{(DW-32){1'b0}}, {24{m3sx && m3d[7]}}, m3d[7:0]};
            1: ld_wb.d = {{(DW-32){1'b0}}, {16{m3sx && m3d[15]}}, m3d[15:0]};
            2: ld_wb.d = {{(DW-32){1'b0}}, m3d[31:0]};
            default: ld_wb.d = {{(DW-64){1'b0}}, m3d};
        endcase
    end

    // ------------------------------------------------------------------
    // Commit of the oldest store
    logic cpart, cgo, cneed, chit, cbank; way_t cw; logic [35:5] cpa; logic [31:0] cm; logic [255:0] cd; logic clast;
    assign cpa = cpart ? sb[sh].pa1 : sb[sh].pa0;
    assign apic_store = apic_en && sb[sh].pa0[35:12] == apic_page;
    assign apic_write = apic_store && store_pending && !wc_valid;
    logic [2:0] store_type;
    logic [63:0] load_mask;
    assign store_type = cpart ? sb[sh].type1 : sb[sh].type0;
    assign store_pending = sb[sh].v && sb[sh].senior && sb[sh].av && sb[sh].dv;
    assign wc_push = store_pending && !apic_store && store_type == MT_WC &&
                     (!wc_valid || (wc_pa == cpa && !(&wc_mask)));
    assign wc_drain = wc_valid && !wc_push && (store_pending || &wc_age || &wc_mask || w_v);
    assign bypass_store = store_pending && !apic_store && !wc_valid &&
                          store_type != MT_WB && store_type != MT_WC;
    assign direct_store = wc_drain || bypass_store;
    assign load_mask = ((64'd1 << bytes(lb[m2i].sz)) - 1) << lb[m2i].la[4:0];
    assign direct_pa = wc_drain ? wc_pa : direct_store ? cpa : pa[35:5];
    assign direct_mask = wc_drain ? wc_mask : direct_store ? cm : cache_read ? 32'hffffffff : m2part ? load_mask[63:32] : load_mask[31:0];
    assign direct_type = wc_drain ? MT_WC : direct_store ? store_type : data_type[0];
    assign direct_wdata = wc_drain ? wc_data : cd;
    always_ff @(posedge clk) begin
        if (wc_push) begin
            wc_pa <= cpa; wc_mask <= wc_mask | cm; wc_age <= 0;
            for (int i = 0; i < 32; i++) if (cm[i]) wc_data[8*i +: 8] <= cd[8*i +: 8];
        end else if (wc_valid && !(&wc_age)) wc_age <= wc_age + 1;
        if (!rst_n || (wc_drain && direct_ack)) begin wc_mask <= 0; wc_age <= 0; end
    end
    logic cfb;                                   // the line is on its way
    logic cnew;
    logic fdone; logic [1:0] fi;                 // a complete line goes into the cache
    way_t fw; logic fdirty, fgo;
    always_comb begin
        logic [63:0] m;
        logic [511:0] dd;
        m = ((64'd1 << bytes(sb[sh].sz)) - 64'd1) << sb[sh].la[4:0];
        dd = 512'(sb[sh].d) << {sb[sh].la[4:0], 3'b0};
        cm = cpart ? m[63:32] : m[31:0]; cd = cpart ? dd[511:256] : dd[255:0];
        chit = 0; cw = 0; cneed = 0;
        for (int w = 0; w < DC_WAYS; w++) if (ms[cpa[11:5]][w] != I && tg[cpa[11:5]][w] == cpa[35:12]) begin
            cw = way_t'(w); chit = ms[cpa[11:5]][w] >= X;
        end
        cgo = store_type == MT_WB && !apic_store && !wc_valid && store_pending;
        // ASSUMPTION P8: banks are quadwords; a load in the same bank goes first
        cbank = 0;
        for (int b = 0; b < 32; b++) if (l2v && fromcache && cm[b] && b[4:3] == m2la[4:3]) cbank = 1;
        cfb = 0;
        for (int i = 0; i < 4; i++) if (fb[i].v && fb[i].pa[35:5] == cpa) cfb = 1;
        cnew = cgo && !chit && !cfb && !newfb && havefb && !(ew && ewa == cpa) && !(sn_v && sn_pa == cpa);
        clast = !sb[sh].split || cpart;
        // A complete line
        fdone = 0; fi = 0;
        for (int i = 0; i < 4; i++) if (fb[i].v && (&fb[i].got)) begin fdone = 1; fi = 2'(i); end
        fw = victim(lru[fb[fi].pa[11:5]]);
        for (int w = 0; w < DC_WAYS; w++) if (ms[fb[fi].pa[11:5]][w] == I) fw = way_t'(w);
        for (int w = 0; w < DC_WAYS; w++) if (ms[fb[fi].pa[11:5]][w] != I && tg[fb[fi].pa[11:5]][w] == fb[fi].pa[35:12]) fw = way_t'(w);
        fdirty = ms[fb[fi].pa[11:5]][fw] == M;
        fgo = fdone && !(fdirty && ew) && !sn_v;
        cneed = cgo && chit && !cbank && !fgo && !sn_v;
        commit = ((cneed || wc_push || (bypass_store && direct_ack)) && clast) || (apic_write && apic_ready);
    end

    // ------------------------------------------------------------------
    // Page walker: reads a quadword, and sets bits in an owned line. It goes
    // behind the pipelines, so that all cache writes of a clock are in order
    logic whit, wown, wfill, wwrite, wnew; way_t ww;
    logic [31:0] wold;
    logic senior_any;
    always_comb begin
        senior_any = wc_valid;
        for (int e = 0; e < SB_N; e++) if (sb[e].v && sb[e].senior) senior_any = 1;
        t_old[0] = lb[m2i].tag == head && !senior_any;
        t_old[1] = sb[s2i].tag == head && !senior_any;
    end
    always_comb begin
        whit = 0; wown = 0; ww = 0;
        for (int w = 0; w < DC_WAYS; w++) if (ms[w_pa[11:5]][w] != I && tg[w_pa[11:5]][w] == w_pa[35:12]) begin
            whit = 1; ww = way_t'(w); wown = ms[w_pa[11:5]][w] >= X;
        end
        wfill = 0;
        for (int i = 0; i < 4; i++) if (fb[i].v && fb[i].pa[35:5] == w_pa[35:5]) wfill = 1;
        w_d = da[w_pa[11:5]][ww][{w_pa[4:3], 6'b0} +: 64];
        wold = w_hi ? w_d[63:32] : w_d[31:0];
        // A store that may write in this clock goes first; whether it does is known late
        w_ack = w_v && whit && !wfill && !sn_v && !fgo && !(cgo && chit) && ((w_set == 0 && !w_wr) || wown);
        wwrite = w_ack && w_set != 0 && (wold & ~32'h60) == (w_exp & ~32'h60);
        wnew = w_v && !(whit && ((w_set == 0 && !w_wr) || wown)) && !wfill && !newfb && !cnew && havefb && !(ew && ewa == w_pa[35:5]) && !(sn_v && sn_pa == w_pa[35:5]);
    end

    // Requests to the L2, oldest buffer number first
    always_comb begin
        rq_v = 0; rq_id = 0; rq_pa = 0; rq_own = 0;
        for (int i = 3; i >= 0; i--) if (fb[i].v && !fb[i].sent) begin
            rq_v = 1; rq_id = 2'(i); rq_pa = fb[i].pa; rq_own = fb[i].own;
        end
    end

    // Snoops look at the cache and at the line that waits for eviction
    way_t sw; logic sc;
    always_comb begin
        sc = 0; sw = 0;
        for (int w = 0; w < DC_WAYS; w++) if (ms[sn_pa[11:5]][w] != I && tg[sn_pa[11:5]][w] == sn_pa[35:12]) begin sc = 1; sw = way_t'(w); end
        sn_hit = sn_v && (sc || (ew && ewa == sn_pa));
        sn_hitm = sn_v && ((sc && ms[sn_pa[11:5]][sw] == M) || (ew && ewa == sn_pa));
        sn_d = ew && ewa == sn_pa ? ewd : da[sn_pa[11:5]][sw];
    end

    // A load that has read a line another processor now changes must be
    // repeated if an older load is still open (V3 7.2)
    always_comb begin
        nuke = 0; nuke_tag = 0;
        for (int k = LB_N - 1; k >= 0; k--) begin
            idx_t e;
            e = idx_t'((32'(lh) + k) % LB_N);
            if (lb[e].v && lb[e].stale) begin nuke = 1; nuke_tag = lb[e].tag; end
        end
    end

    // Store address in M2: the first line of two
    logic s2first;
    assign s2first = 6'(s2la[4:0]) + 6'(bytes(sb[s2i].sz)) > 6'd32 && !s2part;

    always_ff @(posedge clk) begin
        logic [4:0] nl, ns;
        idx_t p, l;
        logic open;
        // Results of M2. After a restart, results of cancelled micro-ops do no harm:
        // nothing new is allocated before the clear.
        m3v <= 0;
        if (l2v) begin
            m3tag <= lb[m2i].tag; m3sz <= lb[m2i].sz; m3sx <= lb[m2i].sx; m3d <= raw; m3f <= xhit[0] && xflt[0];
            lb[m2i].why <= why; lb[m2i].sb <= wsb; lb[m2i].sbc <= wsbc; lb[m2i].sba <= wsba; lb[m2i].fb <= wfb;
            if (why == W_DONE) begin
                if (lb[m2i].probe && !xflt[0]) begin
                    lb[m2i].probe <= 0; lb[m2i].checked <= 1;
                    lb[m2i].part <= 0; lb[m2i].why <= W_GO;
                end else if (across && !lb[m2i].part && !xflt[0]) begin
                    lb[m2i].low_device <= device_read && !translation_only;
                    lb[m2i].probe <= check_high && !load_ac;
                    lb[m2i].part <= 1; lb[m2i].low <= raw; lb[m2i].why <= W_GO; lb[m2i].pa0 <= pa[35:5];
                end else begin
                    m3v <= !clear;
                    if (!lb[m2i].part) lb[m2i].pa0 <= pa[35:5];
                end
                if (fromcache) lru[pa[11:5]] <= touch(lru[pa[11:5]], hw);
            end
        end
        // Waiting loads wake up
        for (int e = 0; e < LB_N; e++) if (lb[e].v) begin
            case (lb[e].why)
                W_STORE: if (!lb[e].older[lb[e].sb] || (lb[e].sba ? known(lb[e].sb) : !lb[e].sbc && (sb[lb[e].sb].dv ||
                             (std_v && sb[lb[e].sb].dtv && sb[lb[e].sb].dtag == std_tag)))) lb[e].why <= W_GO;
                W_FILL: if (!fb[lb[e].fb].v || (rs_v && rs_id == lb[e].fb)) lb[e].why <= W_GO;
                W_ANY: if (havefb && !ew) lb[e].why <= W_GO;
                W_TLB: if (t_wake) lb[e].why <= W_GO;
                default: ;
            endcase
            if (commit) lb[e].older[sh] <= 0;
        end
        // Dispatch from the buffer and new dispatches
        r1v <= rv && !clear; r1i <= ri;
        if (rv) lb[ri].why <= W_PIPE;
        if (m1v && !r1v) lb[m1i].la <= ld_la;
        // Retrying through M1 every three clocks can miss every grant
        // from a periodic agent. Keep the head read in M2 and requeue
        // the displaced load, including an incoming address from the RS.
        if (direct_load && !direct_ack) begin
            lb[m2i].why <= W_PIPE;
            if (m1v) lb[m1i].why <= W_GO;
        end else begin
            m2v <= m1v; m2i <= m1i; m2la <= m1la; m2part <= r1v && lb[r1i].part;
            if (m1v && !r1v) lb[m1i].why <= W_PIPE;
        end

        // Store address and data
        q1v <= qv && !clear; q1i <= qi;
        if (qv) sb[qi].go <= 0;
        if (s1v && !q1v) sb[s1i].asked <= 1;
        s2v <= s1v; s2i <= s1i; s2la <= s1la;
        for (int e = 0; e < SB_N; e++) if (sb[e].tlb && t_wake) begin sb[e].tlb <= 0; sb[e].go <= 1; end
        sta_fin <= 0; sta_ftag <= sb[s2i].tag; sta_fault <= xflt[1];
        if (s2ok) begin
            if (!s2part) begin sb[s2i].la <= s2la; sb[s2i].split <= s2first; end
            if (!xhit[1]) sb[s2i].tlb <= 1;
            else begin
                if (s2part) sb[s2i].type1 <= data_type[1]; else sb[s2i].type0 <= data_type[1];
                if (s2part) sb[s2i].pa1 <= {t_pa[1], s2la[11:5]}; else sb[s2i].pa0 <= {t_pa[1], s2la[11:5]};
                if (s2first && !xflt[1]) begin sb[s2i].part <= 1; sb[s2i].go <= 1; end
                else begin
                    sta_fin <= !clear;
                    sb[s2i].av <= !xflt[1];
                end
            end
        end
        std_fin <= std_v && !clear; std_ftag <= std_tag;
        if (std_v) for (int e = 0; e < SB_N; e++) if (sb[e].v && !sb[e].senior && sb[e].dtv && sb[e].dtag == std_tag) begin
            sb[e].dv <= 1; sb[e].d <= std_d;
        end

        if (direct_load && direct_ack && cache_read && !fgo && !sn_v &&
            ms[pa[11:5]][clean_way] != M && !w_v) begin
            ms[pa[11:5]][clean_way] <= S;
            da[pa[11:5]][clean_way] <= direct_data;
            tg[pa[11:5]][clean_way] <= pa[35:12];
            lru[pa[11:5]] <= touch(lru[pa[11:5]], clean_way);
        end
        // Commit
        if (wc_push || (bypass_store && direct_ack)) cpart <= !clast;
        if (cneed) begin
            for (int b = 0; b < 32; b++) if (cm[b]) da[cpa[11:5]][cw][8*b +: 8] <= cd[8*b +: 8];
            ms[cpa[11:5]][cw] <= M; lru[cpa[11:5]] <= touch(lru[cpa[11:5]], cw);
            cpart <= !clast;
        end
        if (wwrite) begin
            da[w_pa[11:5]][ww][{w_pa[4:3], w_hi, 5'b0} +: 32] <= wold | {25'b0, w_set, 5'b0};
            ms[w_pa[11:5]][ww] <= M;
        end
        if (w_ack && w_wr) begin
            for (int b = 0; b < 8; b++) if (w_be[b]) da[w_pa[11:5]][ww][{w_pa[4:3], 3'(b), 3'b0} +: 8] <= w_wd[8*b +: 8];
            ms[w_pa[11:5]][ww] <= M;
        end
        // Line buffers
        if (wnew) fb[freefb] <= '{v: 1'b1, own: w_set != 0 || w_wr, sent: 1'b0, dead: 1'b0, shared: 1'b0, pa: w_pa, got: 4'b0, d: 256'b0};
        if (newfb) fb[freefb] <= '{v: 1'b1, own: 1'b0, sent: 1'b0, dead: 1'b0, shared: 1'b0, pa: pa[35:3], got: 4'b0, d: 256'b0};
        else if (cnew) fb[freefb] <= '{v: 1'b1, own: 1'b1, sent: 1'b0, dead: 1'b0, shared: 1'b0, pa: {cpa, cpart ? 2'b0 : sb[sh].la[4:3]}, got: 4'b0, d: 256'b0};
        if (rq_v && rq_ready) fb[rq_id].sent <= 1;
        if (rs_v) begin
            fb[rs_id].got[rs_chunk] <= 1; fb[rs_id].d[64*rs_chunk +: 64] <= rs_d;
            if (rs_shared) fb[rs_id].shared <= 1;
        end
        if (ew && ev_ready) ew <= 0;
        if (direct_inv) for (int w = 0; w < DC_WAYS; w++)
            if (tg[direct_inv_pa[11:5]][w] == direct_inv_pa[35:12])
                ms[direct_inv_pa[11:5]][w] <= I;
        if (!rst_n || !cache_req) scan <= 0;
        else if (!scan[7+WAY_BITS] && !ew && !sn_v && !filling_cache && !w_v) begin
            if (cache_wb && ms[scan_set][scan_way] == M) begin
                ew <= 1; ewa <= {tg[scan_set][scan_way], scan_set}; ewd <= da[scan_set][scan_way];
            end
            ms[scan_set][scan_way] <= I;
            scan <= scan + 1;
        end
        // The snooper has taken the data. Writing it back later would undo its change,
        // or mark the line as modified below although another processor holds it
        if (sn_v && ew && ewa == sn_pa) ew <= 0;
        if (fgo) begin
            fb[fi].v <= 0;
            if (!fb[fi].dead) begin
                if (fdirty) begin ew <= 1; ewa <= {tg[fb[fi].pa[11:5]][fw], fb[fi].pa[11:5]}; ewd <= da[fb[fi].pa[11:5]][fw]; end
                tg[fb[fi].pa[11:5]][fw] <= fb[fi].pa[35:12]; da[fb[fi].pa[11:5]][fw] <= fb[fi].d;
                ms[fb[fi].pa[11:5]][fw] <= fb[fi].shared ? S : X; lru[fb[fi].pa[11:5]] <= touch(lru[fb[fi].pa[11:5]], fw);
            end
        end
        // Snoops
        if (sn_v) begin
            if (sc) ms[sn_pa[11:5]][sw] <= sn_inv ? I : S;
            for (int i = 0; i < 4; i++) if (fb[i].v && fb[i].sent && fb[i].got != 0 && fb[i].pa[35:5] == sn_pa) begin
                if (sn_inv) fb[i].dead <= 1; else fb[i].shared <= 1;
            end
            if (sn_inv) begin
                open = 0;
                for (int k = 0; k < LB_N; k++) begin
                    p = idx_t'((32'(lh) + k) % LB_N);
                    if (lb[p].v) begin
                        if (lb[p].why == W_DONE && open && lb[p].pa0 == sn_pa) lb[p].stale <= 1;
                        // The second line of a split access is not recorded: treat it like a hit
                        if (lb[p].why == W_DONE && open && lb[p].part) lb[p].stale <= 1;
                        // Neither a translation probe nor a completed device
                        // transaction holds a cached copy to invalidate.
                        if (lb[p].why != W_DONE && lb[p].part && lb[p].pa0 == sn_pa &&
                            !lb[p].probe && !lb[p].low_device) lb[p].part <= 0;
                        if (lb[p].why != W_DONE) open = 1;
                    end
                end
            end
        end

        // Allocation, retirement and recovery
        p = lt; l = st; nl = ln; ns = sn;
        for (int i = 0; i < 3; i++) if (2'(i) < al_n) begin
            tag_t t;
            t = 7'(tail) + 7'(i) >= 7'(ROB_N) ? 6'(7'(tail) + 7'(i) - 7'(ROB_N)) : tail + 6'(i);
            if (al_u[i].port == P_LD) begin
                lb[p] <= '0; lb[p].v <= 1; lb[p].tag <= t; lb[p].why <= W_NEW;
                lb[p].sz <= al_u[i].op[1:0]; lb[p].sx <= al_u[i].op[2]; lb[p].rmw <= al_u[i].rmw;
                for (int e = 0; e < SB_N; e++) lb[p].older[e] <= sb[e].v && !(commit && 4'(e) == sh);
                // stores allocated in this clock, before the load
                begin
                    idx_t x;
                    x = st;
                    for (int j = 0; j < i; j++) if (al_u[j].port == P_STA) begin lb[p].older[x] <= 1; x = inc(x, SB_N); end
                end
                p = inc(p, LB_N); nl = nl + 1;
            end
            if (al_u[i].port == P_STA) begin
                sb[l] <= '0; sb[l].v <= 1; sb[l].tag <= t; sb[l].sz <= al_u[i].op[1:0];
                l = inc(l, SB_N); ns = ns + 1;
            end
            if (al_u[i].port == P_STD) begin
                sb[l == 0 ? idx_t'(SB_N - 1) : l - 4'd1].dtag <= t;
                sb[l == 0 ? idx_t'(SB_N - 1) : l - 4'd1].dtv <= 1;
            end
        end
        lt <= p; st <= l;
        for (int i = 0; i < 3; i++) if (rt_v[i]) begin
            for (int e = 0; e < LB_N; e++) if (lb[e].v && lb[e].tag == rt_tag[i]) lb[e].v <= 0;
            for (int e = 0; e < SB_N; e++) if (sb[e].v && !sb[e].senior && sb[e].dtv && sb[e].dtag == rt_tag[i] && sb[e].av && sb[e].dv) sb[e].senior <= 1;
        end
        begin
            logic [1:0] k;
            k = 0;
            for (int i = 0; i < 3; i++) for (int e = 0; e < LB_N; e++) if (rt_v[i] && lb[e].v && lb[e].tag == rt_tag[i]) k = k + 1;
            lh <= idx_t'((32'(lh) + 32'(k)) % LB_N); nl = nl - 5'(k);
        end
        if (commit) begin sb[sh].v <= 0; sh <= inc(sh, SB_N); ns = ns - 1; cpart <= 0; end
        if (restart || clear) begin
            // Cancelled entries are the newest ones
            nl = 0; ns = 0;
            for (int e = 0; e < LB_N; e++) if (lb[e].v) begin
                logic gone;
                gone = clear || age(lb[e].tag) > age(restart_tag);
                for (int i = 0; i < 3; i++) if (rt_v[i] && rt_tag[i] == lb[e].tag) gone = 1;
                if (gone) lb[e].v <= 0; else nl = nl + 1;
            end
            for (int e = 0; e < SB_N; e++) if (sb[e].v) begin
                logic gone, old;
                old = sb[e].senior;
                for (int i = 0; i < 3; i++) if (rt_v[i] && sb[e].dtv && rt_tag[i] == sb[e].dtag && sb[e].dv) old = 1;
                // the address may have retired already: the data micro-op tells the age
                gone = !old && (clear || age(sb[e].dtv ? sb[e].dtag : sb[e].tag) > age(restart_tag));
                if (commit && 4'(e) == sh) gone = 1;
                if (gone) sb[e].v <= 0; else ns = ns + 1;
            end
        end
        ln <= nl; sn <= ns;
        if (restart || clear) begin
            logic [1:0] k;
            k = 0;
            for (int i = 0; i < 3; i++) for (int e = 0; e < LB_N; e++) if (rt_v[i] && lb[e].v && lb[e].tag == rt_tag[i]) k = k + 1;
            lt <= idx_t'((32'(lh) + 32'(k) + 32'(nl)) % LB_N);
            st <= idx_t'((32'(sh) + 32'(commit) + 32'(ns)) % SB_N);
        end
        if (!rst_n) begin
            lh <= 0; lt <= 0; ln <= 0; sh <= 0; st <= 0; sn <= 0; ew <= 0; cpart <= 0; r1v <= 0; m2v <= 0; m3v <= 0; s2v <= 0; q1v <= 0;
            sta_fin <= 0; std_fin <= 0; lru <= '0;
            for (int e = 0; e < LB_N; e++) lb[e].v <= 0;
            for (int e = 0; e < SB_N; e++) sb[e].v <= 0;
            for (int i = 0; i < 4; i++) fb[i].v <= 0;
            for (int i = 0; i < 128; i++)
                for (int w = 0; w < DC_WAYS; w++) ms[i][w] <= I;
        end
    end
endmodule
