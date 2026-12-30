// Memory control of the K6: one state machine that does one job at a time for the
// caches and TLBs, after US 5,960,463. Order: data writes, data reads, code
// reads, page walks for data, page walks for code. Inquiries of other bus masters
// do not wait for a job: they take one clock, in which the state machine stands still.
//
// It keeps each line out of one cache when the other takes it (DS 8.10), and
// writes a cached page table entry back before it reads it from memory (DS, LOCK#).
module k6_mem
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
) (
    input  logic          clk, rst_n,
    // Mode
    input  logic          cd, wp, pse,         // CR0, CR4
    input  logic          ci,                  // TR12: no fills
    input  logic [19:0]   cr3,                 // bits 31:12
    input  logic          cr3_pcd, cr3_pwt,
    input  logic [10:0]   whcr,                // write allocate limit in 4 Mbytes, and 15 to 16 Mbytes
    // K6-2: ranges that are not cached; fetch the other line of a data sector, too
    input  logic [63:0]   uwccr,
    input  logic          dpe,
    // A store in the second stage of commitment that needs memory
    input  logic          s_req,
    input  logic [28:0]   s_a,
    input  logic [7:0]    s_be,
    input  logic [63:0]   s_data,
    input  logic          s_pcd, s_pwt, s_nofill,
    input  logic          s_ms, s_last,        // not memory; the last part of an operand
    input  mesi_t         s_state,
    input  logic          s_sect,
    output logic          s_done, s_wb,        // written; the line may become exclusive
    output logic          s_denied,            // KEN# was high: write without a fill
    // K6-2: of the write merge buffer; a write that others need not wait for
    input  logic          s_whole, s_weak,
    output logic          held,                // LOCK# until the stores of the operands
    // K6-2: a line that PREFETCH asks for
    input  logic          pf_req,
    input  logic [28:0]   pf_a,
    input  logic          pf_pcd, pf_pwt,
    output logic          pf_ready,
    // A load that missed
    input  logic          l_req,
    input  logic [28:0]   l_a,
    input  logic [7:0]    l_be,
    input  logic          l_pcd, l_pwt,
    input  logic          l_ms, l_lock, l_flush, l_split, l_half, l_alone,
    output logic          l_v,                 // its quadword
    output logic [63:0]   l_data,
    output logic          fill_v,              // a data line is being filled
    output logic [26:0]   fill_a,
    // Code
    input  logic          c_req,
    input  logic [28:0]   c_a,
    input  logic          c_pcd, c_pwt,
    output logic          c_v,                 // a quadword from the bus
    output logic [28:0]   c_va,
    output logic          c_busy,
    output logic          rest,                // nothing is under way
    // Page walks: 0 data, 1 code
    input  logic [1:0]        w_req,
    input  logic [1:0][19:0]  w_la,
    input  logic              w_wr,            // only for data
    input  logic [1:0]        w_user,
    input  logic              w_drop,          // TLBs are flushed: forget the walk that runs
    output logic [1:0]        w_done,
    output logic              w_fault,
    output logic [2:0]        w_code,          // U/S, W/R, P
    output logic [19:0]       w_page,
    output tlbe_t             w_ent,
    output logic              w_glob,          // G bit
    // Data cache
    output logic          d_lock, d_rd,        // no store may write; its read port is taken
    output logic [26:0]   d_a,
    output logic          d_vic, d_idx, d_vl,
    output logic [9:0]    d_ix,
    input  mesi_t         d_state,
    input  logic          d_sect,
    input  logic [26:0]   d_adr,
    input  logic [255:0]  d_line,
    output logic          d_set, d_put, d_clear,
    output mesi_t         d_new,
    output logic [255:0]  fill,
    // Code cache
    output logic [26:0]   i_a,
    input  logic          i_hit, i_sect,
    output logic          i_inv, i_put, i_clear,
    output pre_t [31:0]   i_pre,
    // Inquiries, and FLUSH#, WBINVD, INVD
    input  snoop_t        sn,
    output sreply_t       sr,
    input  logic          f_req, f_wb,
    output logic          f_done,
    input  logic          f_page,              // K6-2: only the page f_pa
    input  logic [19:0]   f_pa,
    // Bus unit
    output logic          p_v,
    output preq_t         p,
    input  logic          p_ready,
    input  prsp_t         r
);
    mc_st_t          st;
    mc_job_t         job;
    logic [28:0]  a;                           // quadword
    logic [7:0]   be;
    logic         cache, pcd, pwt;
    logic         ms, lk, fl, split;           // of a load; a store takes `split` from the load before it
    logic         half;
    logic         acks;                        // between the two interrupt acknowledge cycles
    logic [1:0]   owed;                        // so many of them
    logic         drop;
    logic         two, hi;                     // bytes in both halves of the quadword: two cycles; the second
    logic [31:0]  low;
    logic         ken, wb, first;
    logic         second;                      // the other line of the code sector follows
    logic         looked, asked, look;         // it is not in the data cache; it was requested
    logic [1:0]   coming, gone, shared;        // lines of the sector that are being filled; inquiries hit them
    logic [255:0] fb, wbuf;
    logic [26:0]  wbuf_a;
    logic [9:0]   ix;
    // Page walk
    logic         who, wr, user, leaf, upd;
    logic [19:0]  la;
    logic [31:0]  ent;
    logic         dir_u, dir_w;                // rights from the directory
    logic         a_hi;                        // which half of the quadword has the entry
    assign a_hi = leaf ? la[0] : la[10];
    // Replacement, and writing back everything
    logic         vl_q;                        // the line of the sector to be replaced
    logic         scan_end;
    // Page of the last fill
    logic         ccr_v;
    // Lines that are fetched ahead when nothing else is to do: for PREFETCH, and beside a line that was just read
    logic [1:0]       av;
    logic [1:0][28:0] aa;
    logic [1:0]       apcd, apwt;
    logic         beside;                      // the one that runs is of the second kind
    logic [19:0]  ccr;

    // An operand of 2 or 4 bytes that crosses 4 bytes takes two cycles on the bus (DS 5.41)
    function automatic logic crosses(logic [7:0] b);
        return b inside {8'h18, 8'h1e, 8'h3c, 8'h78};
    endfunction
    assign two = job == J_LOAD ? crosses(be) && !cache : job == J_STORE && crosses(s_be) && !s_whole;

    // Neither a write-combining nor an uncacheable range
    function automatic logic normal(logic [28:0] x);
        return GEN != 2 || mem_kind(uwccr, x[28:14]) == 2'b00;
    endfunction

    // ---- Write allocate (DS 8.7) ----
    logic alloc;
    always_comb begin
        logic limit;
        limit = s_a[28:19] < whcr[10:1];
        // Not between 640 Kbytes and 1 Mbyte, and from 15 to 16 Mbytes on demand
        if (s_a[28:17] == 12'd0 && s_a[16] && (s_a[15] || s_a[14])) limit = 1'b0;
        if (s_a[28:17] == 12'h00f && !whcr[0]) limit = 1'b0;
        alloc = !cd && !ci && !s_pcd && !s_nofill && s_state == INV && !s_ms && !held && normal(s_a) &&
            ((ccr_v && ccr == s_a[28:9]) || s_sect || limit);
    end

    // ---- Page walk ----
    logic        ent_big, ok_u, ok_w, bad, need_a, need_d;
    logic [31:0] ent_new;
    always_comb begin
        ent_big = !leaf && pse && ent[7];
        ok_u    = ent[2] && (!leaf || dir_u);
        ok_w    = ent[1] && (!leaf || dir_w);
        bad     = !ent[0] || ((leaf || ent_big) && ((user && !ok_u) || (wr && !ok_w && (user || wp))));
        need_a  = !ent[5];
        need_d  = (leaf || ent_big) && wr && !ent[6];
        ent_new = ent | 32'h20 | (need_d ? 32'h40 : 32'h0);
    end

    // ---- Requests to the bus ----
    always_comb begin
        p       = '0;
        p_v     = 1'b0;
        p.addr  = a;
        p.mio   = 1'b1;
        p.dc    = job != J_CODE;
        p.pcd   = pcd;
        p.pwt   = pwt;
        p.be    = 8'hff;
        p.data  = wbuf;
        case (st)
            MC_WBACK: begin
                p_v     = 1'b1;
                p.wr    = 1'b1;
                p.burst = 1'b1;
                p.addr  = {wbuf_a, 2'b00};
                p.dc    = 1'b1;
                p.pcd   = 1'b0;
                p.pwt   = 1'b0;
            end
            MC_READ: begin
                p_v     = 1'b1;
                p.burst = cache;
                p.lock  = (job == J_WALK && upd) || (job == J_LOAD && lk);
                p.more  = p.lock;
                p.scyc  = job == J_LOAD && lk && (split || two);
                if (job == J_LOAD && ms) begin
                    {p.mio, p.dc} = {1'b0, a[27:25] == 3'd1};
                    p.addr[28:25] = 4'd0;
                    p.lock        = a[27:25] == 3'd3;                  // interrupt acknowledge
                    p.more        = p.lock && a[24];
                    p.addr[24]    = 1'b0;
                end
                p.be    = job == J_WALK ? (a_hi ? 8'hf0 : 8'h0f) : two ? be & {{4{hi}}, {4{!hi}}} : be;
            end
            MC_DATA: begin                        // the second code line, while the first one comes
                p_v     = looked && !asked;
                p.burst = 1'b1;
                p.addr  = {a[28:3], 3'b100};
            end
            MC_WRITE: begin
                p_v    = 1'b1;
                p.wr   = 1'b1;
                p.be   = two ? s_be & {{4{hi}}, {4{!hi}}} : s_be;
                p.data = {192'd0, s_data};
                p.ack  = s_state == SHR && (hi || !two);
                p.lock = held;
                p.more = held && !(s_last && owed == 2'd1 && (hi || !two));
                p.scyc = held && (split || two);
                p.loose = GEN == 2 && s_weak;
                if (s_ms) begin
                    {p.mio, p.dc} = {1'b0, s_a[27:25] == 3'd1};
                    p.addr[28:25] = 4'd0;
                end
            end
            MC_UPDATE: begin
                p_v    = 1'b1;
                p.wr   = 1'b1;
                p.lock = 1'b1;
                p.be   = a_hi ? 8'hf0 : 8'h0f;
                p.data = {192'd0, {2{bad ? ent : ent_new}}};
            end
            default: ;
        endcase
        if (cd) p.pcd = 1'b1;
    end

    // ---- Inquiries ----
    logic w_hit;                               // the line waits for the bus unit
    assign w_hit  = st == MC_WBACK && wbuf_a == sn.a;
    always_comb begin
        coming = 2'b00;
        if (st != MC_IDLE && cache && (job inside {J_LOAD, J_ALLOC, J_PREF, J_CODE})) begin
            coming[a[2]] = 1'b1;
            if (job == J_CODE && second) coming[1] = 1'b1;
        end
        if (sn.a[26:1] != a[28:3]) coming = 2'b00;
    end
    // ASSUMPTION: a line that is being filled counts as a hit
    assign sr = '{d_state != INV || i_hit || w_hit || (coming[sn.a[0]] && !gone[sn.a[0]]),
                  d_state == MOD || w_hit, w_hit ? wbuf : d_line};

    // ---- Caches ----
    // The second code line can be asked for once KEN# of the first is known
    assign look    = st == MC_DATA && job == J_CODE && second && !looked && !sn.v && (r.early || (!first && ken));
    assign d_a     = sn.v ? sn.a : {a[28:3], a[2] || look};
    assign i_a     = sn.v ? sn.a : a[28:2];
    assign d_ix    = ix;
    assign d_idx   = st == MC_SCAN && !sn.v;
    assign d_vic   = st == MC_EVICT && job != J_CODE && !d_sect && !sn.v && !gone[a[2]];
    assign d_vl    = vl_q;
    assign fill_v  = job inside {J_LOAD, J_ALLOC, J_PREF} && st != MC_IDLE;
    assign pf_ready = !av[0];
    assign fill_a  = a[28:2];
    assign c_busy  = job == J_CODE && st != MC_IDLE;
    assign rest    = st == MC_IDLE && !(|av);       // a line that is still to be prefetched counts, too (SMIACT#)
    assign fill    = fb;
    always_comb begin
        {d_lock, d_rd, d_set, d_put, d_clear} = '0;
        {i_inv, i_put, i_clear} = '0;
        d_new = INV;
        if (sn.v) begin
            d_lock = 1'b1;
            d_rd   = d_state == MOD;
            d_set  = d_state != INV;
            d_new  = sn.inv ? INV : SHR;
            i_inv  = sn.inv;
        end else case (st)
            // A line leaves the data cache
            MC_FLUSH: begin
                d_lock = 1'b1;
                d_rd   = d_state == MOD;
                d_set  = d_state != INV;
            end
            MC_DATA: if (look) begin
                d_lock = 1'b1;
                d_set  = d_state != INV && d_state != MOD;
            end
            MC_SNOOP: begin
                i_inv = !(job == J_PREF && beside);
                d_rd  = job == J_LOAD;
            end
            // PFIR: the lines of a page, one after another
            MC_PAGE: begin
                d_lock = 1'b1;
                d_rd   = d_state == MOD;
                d_set  = d_state != INV;
                i_inv  = 1'b1;
            end
            MC_EVICT: if (job == J_CODE) i_put = !gone[a[2]];
            else if (!gone[a[2]]) begin
                d_lock = 1'b1;
                // A sector is replaced: its modified lines go first
                d_rd   = d_vic;
                d_set  = d_vic && d_state == MOD;
                d_put  = !d_vic || (vl_q && !d_set);
                if (d_put) d_new = pwt || !wb || shared[a[2]] ? SHR : EXC;
            end
            MC_SCAN: begin
                d_lock  = 1'b1;
                d_rd    = d_state == MOD;
                d_set   = d_state == MOD;
                d_clear = scan_end;
                i_clear = scan_end;
            end
            default: ;
        endcase
    end
    assign scan_end = !f_wb || (ix == 10'h3ff && d_state != MOD);

    // ---- Predecoding of a full code line ----
    for (genvar q = 0; q < 4; q++) begin : pd
        logic [1:0][7:0] next;
        assign next = q == 3 ? 16'd0 : fb[(64 * q + 64) % 256 +: 16];
        k6_predecode #(.M8(GEN != 0)) u (.b(fb[64 * q +: 64]), .next, .last(q == 3), .pre(i_pre[8 * q +: 8]));
    end

    // ---- Answers ----
    assign l_v      = job == J_LOAD && ((st == MC_SNOOP && d_state != INV && !sn.v) || (st == MC_DATA && r.v && first && (hi || !two)) ||
        (fl && ((st == MC_FLUSH && d_state != MOD && !sn.v) || (st == MC_WBACK && (p_ready || (sn.v && w_hit))))));
    assign l_data   = st == MC_SNOOP ? d_line[64 * a[1:0] +: 64] : {r.data[63:32], hi ? low : r.data[31:0]};
    assign c_v      = job == J_CODE && st == MC_DATA && r.v;
    assign c_va     = {a[28:2], r.qw};
    assign s_done   = job == J_STORE && ((st == MC_WRITE && p_ready && s_state != SHR && (hi || !two)) || (st == MC_ACK && r.v));
    assign s_wb     = r.wb && !s_pwt;
    assign s_denied = job == J_ALLOC && ((st == MC_DATA && r.v && r.last && !(first ? r.ken : ken)) ||
        (st == MC_EVICT && gone[a[2]]));
    assign w_page   = la;
    assign w_code   = {user, wr, ent[0]};
    assign w_fault  = bad;
    assign w_done   = st == MC_CHECK && !drop && !w_drop && (bad || ((leaf || ent_big) && !need_a && !need_d)) ? 2'b01 << who : 2'b00;
    assign w_ent    = '{ent_big, ent_big ? {ent[31:22], la[9:0]} : ent[31:12], ok_u, ok_w, ent[6], ent[4], ent[3]};
    assign w_glob   = ent[8];
    assign f_done   = (st == MC_SCAN && scan_end && !sn.v) || (GEN == 2 && st == MC_PAGE && a[8:2] == 7'h7f && !(d_state == MOD && f_wb) && !sn.v);

    logic still;                               // these states use the ports of the caches
    assign still = sn.v && (st inside {MC_SNOOP, MC_FLUSH, MC_EVICT, MC_SCAN, MC_PAGE});

    always_ff @(posedge clk) begin
        if (st == MC_IDLE) begin
            gone   <= 2'b00;
            shared <= 2'b00;
        end else if (sn.v)
            for (int i = 0; i < 2; i++) if (coming[i] && sn.a[0] == (i != 0)) begin
                if (sn.inv) gone[i] <= 1'b1;
                shared[i] <= 1'b1;
            end
        if (GEN != 0) begin
            if (pf_req && pf_ready) begin
                av[0]   <= 1'b1;
                aa[0]   <= pf_a;
                apcd[0] <= pf_pcd;
                apwt[0] <= pf_pwt;
            end
        end else av <= 2'b00;
        drop <= st != MC_IDLE && (drop || w_drop);
        if (!still) case (st)
            MC_IDLE: begin
                first  <= 1'b1;
                leaf   <= 1'b0;
                upd    <= 1'b0;
                second <= 1'b0;
                looked <= 1'b0;
                asked  <= 1'b0;
                be     <= 8'hff;
                vl_q   <= 1'b0;
                ix     <= '0;
                fl     <= 1'b0;
                hi     <= 1'b0;
                if (held) begin                // only the operand itself
                    if (s_req) begin
                        job   <= J_STORE;
                        a     <= s_a;
                        cache <= 1'b0;
                        pcd   <= s_pcd;
                        pwt   <= s_pwt;
                        st    <= MC_SNOOP;
                    end else if (l_req) begin  // its second part, or another operand that left the caches before
                        job   <= J_LOAD;
                        a     <= l_a;
                        be    <= l_be;
                        fl    <= l_flush;
                        split <= l_split;
                        half  <= l_half;
                        st    <= l_flush ? MC_FLUSH : MC_READ;
                    end
                end else if (f_req) begin
                    job <= J_FLUSH;
                    st  <= GEN == 2 && f_page ? MC_PAGE : MC_SCAN;
                    if (GEN == 2 && f_page) a <= {f_pa, 9'd0};
                end else if (s_req) begin
                    job   <= alloc ? J_ALLOC : J_STORE;
                    a     <= s_a;
                    be    <= s_be;
                    cache <= alloc;
                    pcd   <= s_pcd;
                    pwt   <= s_pwt;
                    st    <= s_ms ? MC_WRITE : MC_SNOOP;
                end else if (l_req) begin
                    job   <= J_LOAD;
                    a     <= l_a;
                    be    <= l_be;
                    cache <= !cd && !ci && !l_pcd && !l_ms && !l_lock && normal(l_a);
                    pcd   <= l_pcd;
                    pwt   <= l_pwt;
                    {ms, lk, fl, split, half} <= {l_ms, l_lock, l_flush, l_split, l_half};
                    st    <= l_flush ? MC_FLUSH : l_ms || l_lock ? MC_READ : MC_SNOOP;
                end else if (c_req && !acks) begin
                    job   <= J_CODE;
                    a     <= c_a;
                    cache <= !cd && !ci && !c_pcd && normal(c_a);
                    pcd   <= c_pcd;
                    pwt   <= c_pwt;
                    st    <= MC_FLUSH;
                end else if (w_req != 2'b00 && !acks) begin
                    job   <= J_WALK;
                    who   <= !w_req[0];
                    la    <= w_la[!w_req[0]];
                    wr    <= w_req[0] && w_wr;
                    user  <= w_user[!w_req[0]];
                    a     <= {cr3, w_la[!w_req[0]][19:11]};
                    cache <= 1'b0;
                    pcd   <= cr3_pcd;
                    pwt   <= cr3_pwt;
                    st    <= MC_FLUSH;
                end else if (GEN != 0 && av != 2'b00 && !acks && !l_alone) begin
                    job    <= J_PREF;
                    beside <= !av[0];
                    av[!av[0]] <= 1'b0;
                    a      <= aa[!av[0]];
                    cache  <= 1'b1;
                    pcd    <= 1'b0;
                    pwt    <= apwt[!av[0]];
                    {ms, lk, fl, split, half} <= '0;
                    if (!cd && !ci && !apcd[!av[0]] && normal(aa[!av[0]])) st <= MC_SNOOP;
                end
            end
            // The code cache gives up the line of a data access
            MC_SNOOP: st <= (job == J_LOAD && d_state != INV) || (job == J_PREF && (d_state != INV || (beside && i_hit))) ? MC_IDLE : job == J_STORE ? MC_WRITE : MC_READ;
            MC_FLUSH: begin
                if (job == J_CODE && first) second <= cache && !i_sect && !a[2];
                wbuf   <= d_line;
                wbuf_a <= d_adr;
                st     <= d_state == MOD ? MC_WBACK : fl ? MC_IDLE : MC_READ;
            end
            MC_WBACK: if (p_ready || (sn.v && w_hit))
                case (job)
                    J_CODE, J_WALK: st <= MC_READ;
                    J_FLUSH: st <= GEN == 2 && f_page ? MC_PAGE : MC_SCAN;
                    J_LOAD: if (fl) st <= MC_IDLE;
                    else begin
                        st   <= MC_EVICT;
                        vl_q <= 1'b0;
                    end
                    default: begin             // a store may have hit line 0 meanwhile
                        st   <= MC_EVICT;
                        vl_q <= 1'b0;
                    end
                endcase
            MC_READ: if (p_ready) begin
                acks <= job == J_LOAD && ms && p.lock && p.more;
                if (job == J_LOAD && lk) begin
                    held <= 1'b1;
                    if (!half && !hi) owed <= owed + 2'd1;
                end
                st    <= MC_DATA;
                first <= 1'b1;
            end
            MC_DATA: begin
                if (look && d_state != MOD) looked <= 1'b1;
                if (p_v && p_ready) asked <= 1'b1;
                if (r.v) begin
                    fb[64 * r.qw +: 64] <= r.data;
                    first <= 1'b0;
                    if (first) {ken, wb} <= {r.ken, r.wb};
                    if (!hi) low <= r.data[31:0];
                    hi <= two;
                    if (job == J_WALK) begin
                        ent <= a_hi ? r.data[63:32] : r.data[31:0];
                        st  <= upd ? MC_UPDATE : MC_CHECK;
                    end else if (two && !hi) st <= MC_READ;
                    else if (r.last) st <= cache && (first ? r.ken : ken) ? MC_EVICT : MC_IDLE;
                end
            end
            MC_EVICT: if (job == J_CODE) begin
                a[2]   <= 1'b1;
                a[1:0] <= 2'b00;
                second <= 1'b0;
                looked <= 1'b0;
                asked  <= 1'b0;
                first  <= asked;               // in FLUSH, 0 keeps `second` as it is
                st     <= !second ? MC_IDLE : asked ? MC_DATA : looked ? MC_READ : MC_FLUSH;
            end else if (gone[a[2]]) st <= MC_IDLE;
            else if (d_set) begin
                wbuf   <= d_line;
                wbuf_a <= d_adr;
                st     <= MC_WBACK;
            end else if (d_vic && !vl_q) vl_q <= 1'b1;
            else begin
                ccr   <= a[28:9];
                ccr_v <= 1'b1;
                // ASSUMPTION A210 of the K6-2: after a read that replaced a sector
                if (GEN != 0 && job == J_LOAD && d_vic && dpe) begin
                    av[1]   <= 1'b1;
                    aa[1]   <= {a[28:3], !a[2], 2'b00};
                    apcd[1] <= pcd;
                    apwt[1] <= pwt;
                end
                st    <= MC_IDLE;
            end
            MC_WRITE: if (p_ready && two && !hi) hi <= 1'b1;
            else if (p_ready) begin
                st <= s_state == SHR ? MC_ACK : MC_IDLE;
                if (held && s_last) begin
                    owed <= owed - 2'd1;
                    held <= owed != 2'd1;
                end
            end
            MC_ACK: if (r.v) st <= MC_IDLE;
            MC_CHECK: begin
                if (bad || drop) st <= MC_IDLE;
                else if (need_a || need_d) begin
                    upd <= 1'b1;
                    st  <= MC_FLUSH;
                end else if (leaf || ent_big) st <= MC_IDLE;
                else begin
                    leaf  <= 1'b1;
                    dir_u <= ent[2];
                    dir_w <= ent[1];
                    a     <= {ent[31:12], la[9:1]};
                    pcd   <= ent[4];
                    pwt   <= ent[3];
                    st    <= MC_FLUSH;
                end
            end
            // Write the entry that was just read again under LOCK#.
            // ASSUMPTION: as it is, if another bus master took it away meanwhile
            MC_UPDATE: if (p_ready) begin
                if (!bad) ent <= ent_new;
                upd <= 1'b0;
                st  <= MC_CHECK;
            end
            MC_SCAN: if (scan_end) st <= MC_IDLE;
            else if (d_state == MOD) begin
                wbuf   <= d_line;
                wbuf_a <= d_adr;
                st     <= MC_WBACK;
            end else ix <= ix + 10'd1;
            MC_PAGE: if (d_state == MOD && f_wb) begin
                wbuf   <= d_line;
                wbuf_a <= a[28:2];
                st     <= MC_WBACK;
            end else begin
                a[8:2] <= a[8:2] + 7'd1;
                if (f_done) st <= MC_IDLE;
            end
            default: st <= MC_IDLE;
        endcase
        if (f_done) ccr_v <= 1'b0;
        if (!rst_n) begin
            st    <= MC_IDLE;
            ccr_v <= 1'b0;
            held  <= 1'b0;
            acks  <= 1'b0;
            owed  <= 2'd0;
            av    <= 2'b00;
        end
    end
endmodule
