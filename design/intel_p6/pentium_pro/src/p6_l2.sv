// Second-level cache: 256 Kbytes (SETS 2048), four ways, 32-byte lines (V2
// table 2-1), unified, not blocking. Above it are the first-level caches, below
// it the bus unit, both with line requests and eight-byte chunks.
//
// Lines are written by a unit of their own, beside the reads.
//
// One operation at a time goes through the tags. A miss leaves a record and the
// next operation follows; the line is passed up and written as it arrives.
//
// Coherence:
//  - It does not include the data cache: every snoop of the bus is passed on.
//  - It includes the instruction cache for invalidation: a line that has gone to
//    it is marked. An instruction fetch snoops the data cache first; a request
//    to own a marked line, and the eviction of one, invalidate it there. An
//    invalidating snoop passed up reaches the instruction cache too.
// A snoop waits for a fill of its line.
// ASSUMPTION P27: replacement is a tree of three bits per set (V1 says
// "pseudo-LRU" for the first level only).
module p6_l2 #(parameter int SETS = 2048) (
    input  logic          clk, rst_n, advance, l2_flush, cache_wb, wb_idle,
    output logic          cache_done,
    output logic          ready,                 // the tags are cleared after reset
    // Data cache
    input  logic          rq_v,
    input  logic [1:0]    rq_id,
    input  logic [35:3]   rq_pa,
    input  logic          rq_own,
    output logic          rq_ready,
    output logic          rs_v,
    output logic [1:0]    rs_id, rs_chunk,
    output logic [63:0]   rs_d,
    output logic          rs_shared,
    input  logic          ev_v,
    input  logic [35:5]   ev_pa,
    input  logic [255:0]  ev_d,
    output logic          ev_ready,
    output logic          sn_v, sn_inv,          // answered in the same clock
    output logic [35:5]   sn_pa,
    input  logic          sn_hit, sn_hitm,
    input  logic [255:0]  sn_d,
    // Instruction cache
    input  logic          irq_v,
    input  logic [35:3]   irq_pa,
    output logic          irq_ready,
    output logic          irs_v,
    output logic [1:0]    irs_chunk,
    output logic [63:0]   irs_d,
    output logic          iinv_v,
    output logic [35:5]   iinv_pa,
    // Bus unit: line reads (4 for data, 1 for instructions), write backs, snoops
    output logic          brq_v,
    output logic [2:0]    brq_id,
    output logic [35:3]   brq_pa,
    output logic          brq_own,
    input  logic          brq_ready,
    input  logic          brs_v,
    input  logic [2:0]    brs_id,
    input  logic [1:0]    brs_chunk,
    input  logic [63:0]   brs_d,
    input  logic          brs_shared,
    output logic          bwb_v,
    output logic [35:5]   bwb_pa,
    output logic [255:0]  bwb_d,
    input  logic          bwb_ready,
    input  logic          bsn_v, bsn_inv,
    input  logic [35:5]   bsn_pa,
    output logic          bsn_ready,
    output logic          bsr_v, bsr_hit, bsr_hitm,
    output logic [255:0]  bsr_d
);
    localparam int SW = $clog2(SETS), TW = 31 - SW;
    localparam logic [1:0] I = 0, S = 1, E = 2, M = 3;

    logic [TW-1:0] tg [SETS][4];
    logic [7:0]    stw [SETS];                   // four states
    logic [3:0]    code [SETS];
    logic [2:0]    lru [SETS];
    logic [63:0]   da [SETS*4*4];

    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [SW-1:0] set_of(input logic [35:5] x);
        return SW'(x);
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // Misses on the way: 0 to 3 for the data cache's requests, 4 for instructions
    typedef struct packed {
        logic        v, sent, own, shared;
        logic [35:3] pa;
        logic [1:0]  way;
        logic [3:0]  got;
    } mshr_t;
    mshr_t mh [5];

    typedef enum logic [3:0] {INIT, IDLE, L1SN, LOOK, VICT, RDV, WRITE, SEND, SNL1, SNLOOK, SNRD, SNWR, SNDONE, SCAN} st_t;
    typedef enum logic [1:0] {OP_DATA, OP_CODE, OP_EVICT, OP_SNOOP} op_t;
    st_t st;
    op_t op;
    logic [35:3]  a;                             // address of the operation
    logic [1:0]   id;
    logic         l1_hit;                        // clean L1 lines need not be in L2
    logic         own, inv, merge;               // the data cache had it modified: write, then look again
    logic [255:0] line;                          // eviction, snoop, merge
    logic [1:0]   way, k;                        // chunk counter
    logic wbv;                                   // write back buffer
    logic [35:5] wbpa; logic [255:0] wbd;
    logic [SW-1:0] init;
    logic [35:5]  vpa;                           // victim

    // ------------------------------------------------------------------
    // Tags of the operation
    logic [SW-1:0] set;
    logic          hit;
    logic [1:0]    hw, hs, vw;
    logic          vfree;                        // there is a way that no fill goes to
    assign set = set_of(a[35:5]);
    always_comb begin
        logic [3:0] busy;
        hit = 0; hw = 0;
        for (int w = 0; w < 4; w++) if (stw[set][2*w +: 2] != I && tg[set][w] == a[35:5+SW]) begin hit = 1; hw = 2'(w); end
        hs = stw[set][2*hw +: 2];
        busy = 0;
        for (int m = 0; m < 5; m++) if (mh[m].v) begin
            if (set_of(mh[m].pa[35:5]) == set) busy[mh[m].way] = 1;
        end
        vw = lru[set][0] ? {1'b1, lru[set][2]} : {1'b0, lru[set][1]};
        for (int w = 3; w >= 0; w--) if (busy[vw] && !busy[w]) vw = 2'(w);
        for (int w = 3; w >= 0; w--) if (stw[set][2*w +: 2] == I && !busy[w]) vw = 2'(w);
        vfree = !busy[vw];
    end
    function automatic logic [2:0] used(input logic [2:0] t, input logic [1:0] w);
        logic [2:0] n;
        n = t; n[0] = !w[1];
        if (w[1]) n[2] = !w[0]; else n[1] = !w[0];
        return n;
    endfunction

    // ------------------------------------------------------------------
    // A fill from the bus goes straight up
    logic fdata, fcode, fill_last;
    assign fdata = brs_v && !brs_id[2];
    assign fcode = brs_v && brs_id[2];
    assign fill_last = brs_v && (mh[brs_id].got | (4'd1 << brs_chunk)) == 4'hf;

    // Data array: one write port (fills first), one read port
    logic          dwe;
    logic [SW+3:0] dwa, dra;
    logic [63:0]   dwd, drd;
    // The line writer: an eviction, merge or snoop hands it the line and goes on.
    // Nothing reads or gives away that place until it is done
    logic          wv;
    logic [SW-1:0] wset;
    logic [1:0]    wway, wk;
    logic [255:0]  wline;
    logic          clash_hw, clash_way, clash_vw;
    assign clash_hw = wv && wset == set && wway == hw;
    assign clash_way = wv && wset == set && wway == way;
    assign clash_vw = wv && wset == set && wway == vw;
    always_comb begin
        dwe = brs_v || wv;
        dwa = brs_v ? {set_of(mh[brs_id].pa[35:5]), mh[brs_id].way, brs_chunk} : {wset, wway, wk};
        dwd = brs_v ? brs_d : wline[{wk, 6'b0} +: 64];
    end

    // Chunks that go up after a hit, the wanted one first
    logic       sv, sv_code, sv_shared;          // drd holds a chunk to send
    logic [1:0] sv_id, sv_chunk;
    logic       stall;                           // a fill takes the path up
    assign stall = sv && (sv_code ? fcode : fdata);
    logic       first;                    // the first chunk is read with the tags
    assign first = st == LOOK && !merge && op != OP_EVICT && hit && !(own && hs == S) && !clash_hw;
    logic       take;                            // the next operation can be taken: hits follow each other
    assign take = advance && (st == IDLE || (st == SEND && !stall && k == 3));
    always_comb begin
        dra = {set, first ? hw : way, a[4:3] ^ k};
        if (st == RDV || st == SNRD) dra = {set, way, k};
    end
    always_ff @(posedge clk) begin
        if (advance && dwe) da[dwa] <= dwd;
        if (advance && !stall) drd <= da[dra];
    end

    assign rs_v = advance && (fdata || (sv && !sv_code));
    assign rs_id = fdata ? brs_id[1:0] : sv_id;
    assign rs_chunk = fdata ? brs_chunk : sv_chunk;
    assign rs_d = fdata ? brs_d : drd;
    assign rs_shared = fdata ? brs_shared && !mh[brs_id].own : sv_shared;
    assign irs_v = advance && (fcode || (sv && sv_code));
    assign irs_chunk = fcode ? brs_chunk : sv_chunk;
    assign irs_d = fcode ? brs_d : drd;

    // ------------------------------------------------------------------
    // Snoops always go first. An eligible fetch can lose one lookup
    // to data or eviction, then gets the next non-snoop turn. L1SN
    // checks the data cache and its eviction buffer for a newer copy.
    logic fetch_due, miss_due, fetch_miss;
    logic pick_sn, pick_ev, pick_d, pick_i, free_sn, free_ev, free_d, free_i;
    function automatic logic filling(input logic [35:5] x);
        logic f;
        f = 0;
        for (int m = 0; m < 5; m++) if (mh[m].v && mh[m].pa[35:5] == x) f = 1;
        return f;
    endfunction
    assign free_sn = bsn_v && !filling(bsn_pa);
    assign free_ev = ev_v && !filling(ev_pa);
    assign free_d = rq_v && !filling(rq_pa[35:5]);
    assign free_i = irq_v && !filling(irq_pa[35:5]) && !mh[4].v;
    assign pick_sn = take && free_sn;
    assign pick_i = take && !free_sn && free_i && (fetch_due || (!free_d && !free_ev));
    assign pick_d = take && !free_sn && !pick_i && free_d;
    assign pick_ev = take && !free_sn && !pick_i && !free_d && free_ev;
    assign bsn_ready = pick_sn;
    assign ev_ready = pick_ev;
    assign rq_ready = pick_d;
    assign irq_ready = pick_i;
    assign ready = st != INIT;

    assign sn_v = advance && (st == L1SN || st == SNL1);
    assign sn_inv = st == SNL1 && inv;
    assign sn_pa = a[35:5];

    always_comb begin
        brq_v = 0; brq_id = 0; brq_pa = 0; brq_own = 0;
        // Count accepted misses, not clocks stalled at the bus.
        // Promotion never bypasses a writeback of the same line.
        fetch_miss = mh[4].v && !mh[4].sent && !(wbv && wbpa == mh[4].pa[35:5]);
        for (int m = 3; m >= 0; m--) if (mh[m].v && !mh[m].sent && !(wbv && wbpa == mh[m].pa[35:5])) begin
            brq_v = 1; brq_id = 3'(m); brq_pa = mh[m].pa; brq_own = mh[m].own;
        end
        if (fetch_miss && (miss_due || !brq_v)) begin
            brq_v = 1; brq_id = 4; brq_pa = mh[4].pa; brq_own = mh[4].own;
        end
        brq_v = brq_v && advance;
    end

    // The buffer is also seen by snoops
    assign bwb_v = advance && wbv; assign bwb_pa = wbpa; assign bwb_d = wbd;

    // Reuse the reset counter and the victim read path. The L1s
    // have drained. Give snoops a chance between sets and writebacks.
    logic flushing_line, dirty, fills;
    logic [1:0] dirty_way;
    always_comb begin
        fills = 0;
        for (int i = 0; i < 5; i++) fills |= mh[i].v;
        dirty = 0; dirty_way = 0;
        for (int i = 0; i < 4; i++) if (stw[set][2*i +: 2] == M) begin
            dirty = 1; dirty_way = 2'(i);
        end
    end
    logic [1:0] vs;                              // state of the victim
    assign vs = stw[set][2*vw +: 2];

    always_ff @(posedge clk) begin
        iinv_v <= 0; bsr_v <= 0; cache_done <= 0;
        if (advance) begin
            if (wv && !brs_v) begin wk <= wk + 1'b1; if (wk == 3) wv <= 0; end
            if (wbv && bwb_ready) wbv <= 0;
            // Chunk on the way up
            if (!stall) sv <= 0;
            // Bus
            if (!irq_v || pick_i) fetch_due <= 0;
            else if (free_i && (pick_d || pick_ev)) fetch_due <= 1;
            if (brq_v && brq_ready) begin
                mh[brq_id].sent <= 1;
                miss_due <= fetch_miss && brq_id != 4;
            end
            if (brs_v) begin
                mh[brs_id].got[brs_chunk] <= 1;
                if (brs_shared) mh[brs_id].shared <= 1;
                if (fill_last) begin
                    /* verilator lint_off UNUSEDSIGNAL */
                    mshr_t m;
                    /* verilator lint_on UNUSEDSIGNAL */
                    m = mh[brs_id];
                    mh[brs_id].v <= 0;
                    stw[set_of(m.pa[35:5])][2*m.way +: 2] <= (m.shared || brs_shared) && !m.own ? S : E;
                    code[set_of(m.pa[35:5])][m.way] <= brs_id[2];
                end
            end
            case (st)
                INIT: begin
                    stw[init] <= '0; code[init] <= '0; lru[init] <= '0;
                    init <= init + 1'b1;
                    if (32'(init) == SETS - 1) st <= IDLE;
                end
                IDLE: if (l2_flush && !cache_done && !fills && !wv && !wbv && !sv &&
                          !bsn_v && !ev_v && !rq_v && !irq_v) begin
                    a[5 +: SW] <= init;
                    st <= SCAN;
                end
                SCAN: if (cache_wb && dirty) begin
                    way <= dirty_way; vpa <= {tg[set][dirty_way], set};
                    stw[set][2*dirty_way +: 2] <= I;
                    k <= 0; flushing_line <= 1; st <= RDV;
                end else if (!(&init) || wb_idle) begin
                    // Wait for the package bus to transfer the final beat.
                    stw[set] <= 0; code[set] <= 0; lru[set] <= 0;
                    init <= init + 1'b1; cache_done <= &init; st <= IDLE;
                end
                L1SN: begin                          // newer data for an instruction fetch
                    if (sn_hitm) begin merge <= 1; line <= sn_d; end
                    st <= LOOK;
                end
                LOOK: begin
                    if (merge || op == OP_EVICT) begin
                        if (hit) begin way <= hw; st <= WRITE; end
                        else st <= VICT;
                    end else if (hit && !(own && hs == S)) begin
                        if (!stall && !clash_hw) begin           // the first chunk is read now
                        way <= hw; lru[set] <= used(lru[set], hw); st <= SEND; k <= 1;
                        sv <= 1; sv_code <= op == OP_CODE; sv_id <= id; sv_chunk <= a[4:3]; sv_shared <= !own && (hs == S || code[set][hw]);
                        if (op == OP_CODE) code[set][hw] <= 1;
                        else if (own && code[set][hw]) begin iinv_v <= 1; iinv_pa <= a[35:5]; code[set][hw] <= 0; end
                        end
                    end else if (hit) begin if (!clash_hw) begin
                        // Shared and wanted for writing: fetched again with ownership
                        mh[op == OP_CODE ? 3'd4 : {1'b0, id}] <= '{v: 1'b1, sent: 1'b0, own: 1'b1, shared: 1'b0, pa: a, way: hw, got: 4'b0};
                        stw[set][2*hw +: 2] <= I;
                        if (code[set][hw]) begin iinv_v <= 1; iinv_pa <= a[35:5]; end
                        st <= IDLE;
                    end end else st <= VICT;
                end
                // A way for a new line; a modified one is written back first
                VICT: if (vfree && !clash_vw && !(vs == M && wbv) && !iinv_v) begin
                    way <= vw; lru[set] <= used(lru[set], vw);
                    vpa <= {tg[set][vw], set};
                    if (vs != I && code[set][vw]) begin iinv_v <= 1; iinv_pa <= {tg[set][vw], set}; code[set][vw] <= 0; end
                    stw[set][2*vw +: 2] <= I;
                    tg[set][vw] <= a[35:5+SW];
                    k <= 0;
                    if (vs == M) st <= RDV;
                    else if (merge || op == OP_EVICT) st <= WRITE;
                    else begin
                        mh[op == OP_CODE ? 3'd4 : {1'b0, id}] <= '{v: 1'b1, sent: 1'b0, own: own, shared: 1'b0, pa: a, way: vw, got: 4'b0};
                        st <= IDLE;
                    end
                end                                  // no free way: fills arrive meanwhile
                // Read the victim: the data of chunk k-1 is in drd
                RDV: if (!stall && !clash_way) begin              // the read port may still hold a chunk to send
                    k <= k + 1'b1;
                    if (k != 0) wbd[{k - 2'd1, 6'b0} +: 64] <= drd;
                    if (k == 3) st <= SNDONE;
                end
                SNDONE: if (flushing_line) begin
                    wbd[192 +: 64] <= drd; wbpa <= vpa; wbv <= 1;
                    flushing_line <= 0; st <= IDLE;
                end else if (op != OP_SNOOP) begin    // the last chunk of the victim
                    wbd[192 +: 64] <= drd; wbpa <= vpa; wbv <= 1; k <= 0;
                    if (merge || op == OP_EVICT) st <= WRITE;
                    else begin
                        mh[op == OP_CODE ? 3'd4 : {1'b0, id}] <= '{v: 1'b1, sent: 1'b0, own: own, shared: 1'b0, pa: a, way: way, got: 4'b0};
                        st <= IDLE;
                    end
                end else begin                       // ... of a snooped line
                    line[192 +: 64] <= drd;
                    bsr_v <= 1; bsr_d <= {drd, line[191:0]}; st <= IDLE;
                end
                WRITE: if (!wv) begin
                    wv <= 1; wset <= set; wway <= way; wk <= 0; wline <= line;
                    stw[set][2*way +: 2] <= M;
                    if (merge) begin merge <= 0; k <= 0; st <= LOOK; end
                    else begin
                        st <= IDLE;
                        // modified data in the data cache means the line is no longer code there
                        if (code[set][way]) begin iinv_v <= 1; iinv_pa <= a[35:5]; code[set][way] <= 0; end
                    end
                end
                SEND: if (!stall) begin
                    sv <= 1; sv_code <= op == OP_CODE; sv_id <= id; sv_chunk <= a[4:3] ^ k;
                    sv_shared <= !own && (hs == S || code[set][way]);
                    k <= k + 1'b1;
                    if (k == 3) st <= IDLE;
                end
                // --------------------------------------------------------------
                // Bus snoop: the data cache first, then the tags
                SNL1: begin
                    l1_hit <= sn_hit;
                    merge <= sn_hitm; if (sn_hitm) line <= sn_d;
                    st <= SNLOOK;
                end
                SNLOOK: begin
                    bsr_hit <= hit || l1_hit || merge || (wbv && wbpa == a[35:5]);
                    bsr_hitm <= merge || (hit && hs == M) || (wbv && wbpa == a[35:5]);
                    bsr_d <= merge ? line : wbd;
                    way <= hw; k <= 0;
                    if (hit) begin
                        stw[set][2*hw +: 2] <= inv ? I : S;
                    end
                    if (wbv && wbpa == a[35:5]) wbv <= 0;                    // the snooper writes the newest copy
                    if (merge && hit && !inv) st <= SNWR;                    // keep the copy current
                    else if (!merge && hit && hs == M) st <= SNRD;
                    else begin bsr_v <= 1; st <= IDLE; end
                end
                SNRD: if (!stall && !clash_way) begin
                    k <= k + 1'b1;
                    if (k != 0) line[{k - 2'd1, 6'b0} +: 64] <= drd;
                    if (k == 3) st <= SNDONE;
                end
                SNWR: if (!wv) begin
                    wv <= 1; wset <= set; wway <= way; wk <= 0; wline <= line;
                    bsr_v <= 1; st <= IDLE;
                end
                default: st <= IDLE;
            endcase
            if (take) begin                          // also in the last clock of a hit
                merge <= 0; k <= 0;
                if (pick_sn) begin op <= OP_SNOOP; a <= {bsn_pa, 2'b0}; inv <= bsn_inv; st <= SNL1; end
                else if (pick_ev) begin op <= OP_EVICT; a <= {ev_pa, 2'b0}; line <= ev_d; st <= LOOK; end
                else if (pick_d) begin op <= OP_DATA; a <= rq_pa; id <= rq_id; own <= rq_own; st <= LOOK; end
                else if (pick_i) begin op <= OP_CODE; a <= irq_pa; own <= 0; st <= L1SN; end
            end
        end
        if (!rst_n) begin
            fetch_due <= 0; miss_due <= 0;
            flushing_line <= 0; cache_done <= 0;
            st <= INIT; init <= 0; wbv <= 0; wv <= 0; sv <= 0; iinv_v <= 0; bsr_v <= 0;
            for (int m = 0; m < 5; m++) mh[m].v <= 0;
        end
    end
`ifdef FORMAL_L2_ADMIT
    `include "p6_l2_admit.svh"
`endif
endmodule
