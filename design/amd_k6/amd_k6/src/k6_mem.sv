// Memory control of the K6: one state machine that does one job at a time for the
// caches and TLBs, after US 5,960,463. Order: snoops, data writes, data reads,
// code reads, page walks for data, page walks for code.
//
// It keeps each line out of one cache when the other takes it (DS 8.10), and
// writes a cached page table entry back before it reads it from memory (DS, LOCK#).
module k6_mem
    import k6_pkg::*;
(
    input  logic          clk, rst_n,
    // Mode
    input  logic          cd, wp, pse,         // CR0, CR4
    input  logic          ci,                  // TR12: no fills
    input  logic [19:0]   cr3,                 // bits 31:12
    input  logic          cr3_pcd, cr3_pwt,
    input  logic [7:0]    whcr,                // write allocate limit and 15 to 16 Mbytes
    // A store in the second stage of commitment that needs memory
    input  logic          s_req,
    input  logic [28:0]   s_a,
    input  logic [7:0]    s_be,
    input  logic [63:0]   s_data,
    input  logic          s_pcd, s_pwt, s_nofill,
    input  mesi_t         s_state,
    input  logic          s_sect,
    output logic          s_done, s_wb,        // written; the line may become exclusive
    output logic          s_denied,            // KEN# was high: write without a fill
    // A load that missed
    input  logic          l_req,
    input  logic [28:0]   l_a,
    input  logic          l_pcd, l_pwt,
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
    // Page walks: 0 data, 1 code
    input  logic [1:0]        w_req,
    input  logic [1:0][19:0]  w_la,
    input  logic              w_wr,            // only for data
    input  logic [1:0]        w_user,
    output logic [1:0]        w_done,
    output logic              w_fault,
    output logic [2:0]        w_code,          // U/S, W/R, P
    output logic [19:0]       w_page,
    output tlbe_t             w_ent,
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
    // Snoops from the bus, and FLUSH#, WBINVD, INVD
    input  logic          q_req, q_inv,
    input  logic [26:0]   q_a,
    output logic          q_done, q_hit, q_hitm,
    input  logic          f_req, f_wb,
    output logic          f_done,
    // Bus unit
    output logic          p_v,
    output preq_t         p,
    input  logic          p_ready,
    input  prsp_t         r
);
    typedef enum logic [3:0] {IDLE, SNOOP, FLUSH, WBACK, READ, DATA, EVICT, WRITE, ACK, CHECK, UPDATE, SCAN} st_t;
    typedef enum logic [2:0] {J_STORE, J_ALLOC, J_LOAD, J_CODE, J_WALK, J_QUERY, J_FLUSH} job_t;
    st_t          st;
    job_t         job;
    logic [28:0]  a;                           // quadword
    logic         cache, pcd, pwt;
    logic         ken, wb, first;
    logic         second;                      // the other line of the code sector follows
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
    logic [19:0]  ccr;

    // ---- Write allocate (DS 8.7) ----
    logic alloc;
    always_comb begin
        logic limit;
        limit = s_a[28:19] < {3'd0, whcr[7:1]};
        // Not between 640 Kbytes and 1 Mbyte, and from 15 to 16 Mbytes on demand
        if (s_a[28:17] == 12'd0 && s_a[16] && (s_a[15] || s_a[14])) limit = 1'b0;
        if (s_a[28:17] == 12'h00f && !whcr[0]) limit = 1'b0;
        alloc = !cd && !ci && !s_pcd && !s_nofill && s_state == INV &&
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
        p.pcd   = pcd;
        p.pwt   = pwt;
        p.code  = job == J_CODE;
        p.be    = 8'hff;
        p.data  = wbuf;
        case (st)
            WBACK: begin
                p_v     = 1'b1;
                p.wr    = 1'b1;
                p.burst = 1'b1;
                p.cache = 1'b1;
                p.addr  = {wbuf_a, 2'b00};
                p.code  = 1'b0;
                p.pcd   = 1'b0;
                p.pwt   = 1'b0;
            end
            READ: begin
                p_v     = 1'b1;
                p.burst = cache;
                p.cache = cache;
                p.lock  = job == J_WALK && upd;
                if (!cache && job == J_WALK) p.be = a_hi ? 8'hf0 : 8'h0f;
            end
            WRITE: begin
                p_v    = 1'b1;
                p.wr   = 1'b1;
                p.be   = s_be;
                p.data = {192'd0, s_data};
                p.ack  = s_state == SHR;
            end
            UPDATE: begin
                p_v    = 1'b1;
                p.wr   = 1'b1;
                p.lock = 1'b1;
                p.be   = a_hi ? 8'hf0 : 8'h0f;
                p.data = {192'd0, {2{bad ? ent : ent_new}}};
            end
            default: ;
        endcase
    end
    // ---- Caches ----
    assign d_a     = a[28:2];
    assign i_a     = a[28:2];
    assign d_ix    = ix;
    assign d_idx   = st == SCAN;
    assign d_vic   = st == EVICT && job != J_CODE && !d_sect;
    assign d_vl    = vl_q;
    assign fill_v  = (job == J_LOAD || job == J_ALLOC) && st != IDLE;
    assign fill_a  = a[28:2];
    assign c_busy  = job == J_CODE && st != IDLE;
    assign fill    = fb;
    always_comb begin
        {d_lock, d_rd, d_set, d_put, d_clear} = '0;
        {i_inv, i_put, i_clear} = '0;
        d_new = INV;
        case (st)
            // A line leaves the data cache, or becomes shared
            FLUSH: begin
                d_lock = 1'b1;
                d_rd   = d_state == MOD;
                d_set  = d_state != INV;
                d_new  = job == J_QUERY && !q_inv ? SHR : INV;
                i_inv  = job == J_QUERY && q_inv;
            end
            SNOOP: begin
                i_inv = 1'b1;
                d_rd  = job == J_LOAD;
            end
            EVICT: if (job == J_CODE) i_put = 1'b1;
            else begin
                d_lock = 1'b1;
                // A sector is replaced: its modified lines go first
                d_rd   = d_vic;
                d_set  = d_vic && d_state == MOD;
                d_put  = !d_vic || (vl_q && !d_set);
                if (d_put) d_new = pwt || !wb ? SHR : EXC;
            end
            SCAN: begin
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
        k6_predecode u (.b(fb[64 * q +: 64]), .next, .last(q == 3), .pre(i_pre[8 * q +: 8]));
    end

    // ---- Answers ----
    assign l_v      = job == J_LOAD && ((st == SNOOP && d_state != INV) || (st == DATA && r.v && first));
    assign l_data   = st == SNOOP ? d_line[64 * a[1:0] +: 64] : r.data;
    assign c_v      = job == J_CODE && st == DATA && r.v;
    assign c_va     = {a[28:2], r.qw};
    assign s_done   = job == J_STORE && ((st == WRITE && p_ready && s_state != SHR) || (st == ACK && r.v));
    assign s_wb     = r.wb && !s_pwt;
    assign s_denied = job == J_ALLOC && st == DATA && r.v && r.last && !(first ? r.ken : ken);
    assign w_page   = la;
    assign w_code   = {user, wr, ent[0]};
    assign w_fault  = bad;
    assign w_done   = st == CHECK && (bad || ((leaf || ent_big) && !need_a && !need_d)) ? 2'b01 << who : 2'b00;
    assign w_ent    = '{ent_big, ent_big ? {ent[31:22], la[9:0]} : ent[31:12], ok_u, ok_w, ent[6], ent[4], ent[3]};
    assign q_done   = job == J_QUERY && st == FLUSH;
    assign q_hit    = d_state != INV || i_hit;
    assign q_hitm   = d_state == MOD;
    assign f_done   = st == SCAN && scan_end;

    always_ff @(posedge clk) begin
        case (st)
            IDLE: begin
                first  <= 1'b1;
                leaf   <= 1'b0;
                upd    <= 1'b0;
                second <= 1'b0;
                vl_q   <= 1'b0;
                ix     <= '0;
                if (f_req) begin
                    job <= J_FLUSH;
                    st  <= SCAN;
                end else if (q_req) begin
                    job <= J_QUERY;
                    a   <= {q_a, 2'b00};
                    st  <= FLUSH;
                end else if (s_req) begin
                    job   <= alloc ? J_ALLOC : J_STORE;
                    a     <= s_a;
                    cache <= alloc;
                    pcd   <= s_pcd;
                    pwt   <= s_pwt;
                    st    <= SNOOP;
                end else if (l_req) begin
                    job   <= J_LOAD;
                    a     <= l_a;
                    cache <= !cd && !ci && !l_pcd;
                    pcd   <= l_pcd;
                    pwt   <= l_pwt;
                    st    <= SNOOP;
                end else if (c_req) begin
                    job   <= J_CODE;
                    a     <= c_a;
                    cache <= !cd && !ci && !c_pcd;
                    pcd   <= c_pcd;
                    pwt   <= c_pwt;
                    st    <= FLUSH;
                end else if (w_req != 2'b00) begin
                    job   <= J_WALK;
                    who   <= !w_req[0];
                    la    <= w_la[!w_req[0]];
                    wr    <= w_req[0] && w_wr;
                    user  <= w_user[!w_req[0]];
                    a     <= {cr3, w_la[!w_req[0]][19:11]};
                    cache <= 1'b0;
                    pcd   <= cr3_pcd;
                    pwt   <= cr3_pwt;
                    st    <= FLUSH;
                end
            end
            // The code cache gives up the line of a data access
            SNOOP: st <= job == J_LOAD && d_state != INV ? IDLE : job == J_STORE ? WRITE : READ;
            FLUSH: begin
                if (job == J_CODE && first) second <= cache && !i_sect && !a[2];
                wbuf   <= d_line;
                wbuf_a <= d_adr;
                st     <= d_state == MOD ? WBACK : job == J_QUERY ? IDLE : READ;
            end
            WBACK: if (p_ready)
                case (job)
                    J_CODE, J_WALK: st <= READ;
                    J_FLUSH: st <= SCAN;
                    J_QUERY: st <= IDLE;
                    default: begin             // a store may have hit line 0 meanwhile
                        st   <= EVICT;
                        vl_q <= 1'b0;
                    end
                endcase
            READ: if (p_ready) begin
                st    <= DATA;
                first <= 1'b1;
            end
            DATA: if (r.v) begin
                fb[64 * r.qw +: 64] <= r.data;
                first <= 1'b0;
                if (first) {ken, wb} <= {r.ken, r.wb};
                if (job == J_WALK) begin
                    ent <= a_hi ? r.data[63:32] : r.data[31:0];
                    st  <= upd ? UPDATE : CHECK;
                end else if (r.last) st <= cache && (first ? r.ken : ken) ? EVICT : IDLE;
            end
            EVICT: if (job == J_CODE) begin
                a[2]   <= 1'b1;
                a[1:0] <= 2'b00;
                second <= 1'b0;
                first  <= 1'b0;                // keeps `second` as it is
                st     <= second ? FLUSH : IDLE;
            end else if (d_set) begin
                wbuf   <= d_line;
                wbuf_a <= d_adr;
                st     <= WBACK;
            end else if (d_vic && !vl_q) vl_q <= 1'b1;
            else begin
                ccr   <= a[28:9];
                ccr_v <= 1'b1;
                st    <= IDLE;
            end
            WRITE: if (p_ready) st <= s_state == SHR ? ACK : IDLE;
            ACK: if (r.v) st <= IDLE;
            CHECK: begin
                if (bad) st <= IDLE;
                else if (need_a || need_d) begin
                    upd <= 1'b1;
                    st  <= FLUSH;
                end else if (leaf || ent_big) st <= IDLE;
                else begin
                    leaf  <= 1'b1;
                    dir_u <= ent[2];
                    dir_w <= ent[1];
                    a     <= {ent[31:12], la[9:1]};
                    pcd   <= ent[4];
                    pwt   <= ent[3];
                    st    <= FLUSH;
                end
            end
            // Write the entry that was just read again under LOCK#.
            // ASSUMPTION: as it is, if another bus master took it away meanwhile
            UPDATE: if (p_ready) begin
                if (!bad) ent <= ent_new;
                upd <= 1'b0;
                st  <= CHECK;
            end
            SCAN: if (scan_end) st <= IDLE;
            else if (d_state == MOD) begin
                wbuf   <= d_line;
                wbuf_a <= d_adr;
                st     <= WBACK;
            end else ix <= ix + 10'd1;
            default: st <= IDLE;
        endcase
        if (f_done) ccr_v <= 1'b0;
        if (!rst_n) begin
            st    <= IDLE;
            ccr_v <= 1'b0;
        end
    end
endmodule
