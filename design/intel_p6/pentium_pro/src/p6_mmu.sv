// Paging (V3 chapter 3): instruction and data TLBs and the page walker, with
// 4 KB pages, 4 MB pages (CR4.PSE), PAE with 2 MB pages and 36-bit physical
// addresses, and global pages.
//
// A lookup answers in the same clock. A miss is remembered and walked, and
// `wake` tells the requester to ask again. The walker reads and marks the
// tables through the data cache.
//
// Nothing speculative faults or dirties a page: the walker reports a fault or
// sets a dirty bit only for a requester that says it is the oldest (`old`),
// with no retired store still on its way. Such a request walks the tables
// anew, so a store to the tables before it has been seen. A TLB hit without
// the permission counts as a miss.
module p6_mmu
    import p6_pkg::*;
(
    input  logic          clk, rst_n,
    /* verilator lint_off UNUSEDSIGNAL */
    input  sys_t          sys,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic          flush,                 // CR3 written
    input  logic          flush_all,             // CR0 or CR4 written
    input  logic          inv,                   // INVLPG
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0]   inv_la,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic          drop,                  // forget reported faults
    input  logic          forget,                // forget waiting requests too
    input  logic          sup,                   // the data access is the processor's own
    // Instruction fetch
    input  logic          i_v,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0]   i_la,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic          i_old,
    output logic          i_hit, i_fault,
    output logic [35:12]  i_pa,
    // Data: 0 load, 1 store address
    input  logic          d_rmw,                 // port 0 requests write permission
    input  logic [1:0]    d_v,
    input  logic [1:0][31:0] d_la,
    input  logic [1:0]    d_old,
    output logic [1:0]    d_hit, d_fault,
    output logic [1:0][35:12] d_pa,
    output logic          wake,
    // CR2 and error code {RSVD, U, W, P} of the last fault reported
    output logic [31:0]   i_cr2, d_cr2,
    output logic [3:0]    i_err, d_err,
    // Page table entries in the data cache: the quadword at w_pa. With `w_set`
    // bits are set in its low or high (`w_hi`) half, if that half still is
    // `w_exp` apart from the accessed and dirty bits
    output logic [4:3]    i_attr, w_attr,
    output logic [1:0][4:3] d_attr,
    output logic          w_v,
    output logic [35:3]   w_pa,
    output logic          w_hi,
    output logic [6:5]    w_set,
    output logic [31:0]   w_exp,
    input  logic          w_ack,
    input  logic [63:0]   w_d
);
    logic pg, pae, user;
    assign pg = sys.pg; assign pae = sys.pae; assign user = sys.user && !sup;

    // ------------------------------------------------------------------
    // TLBs (V3 table 11-1): 64 entries each for 4 KB pages, 4 and 8 for large
    // pages, all four-way
    logic fill, fill_i, fill_large, fill_g, fill_us, fill_rw, fill_d;
    logic [31:12] fill_la; logic [35:12] fill_pa;
    logic [4:3] fill_attr, is_attr, il_attr;
    logic [1:0][4:3] ds_attr, dl_attr;
    logic is_h, is_us, is_rw, il_h, il_us, il_rw;
    logic [35:12] is_pa, il_pa;
    logic [1:0] ds_h, ds_us, ds_rw, ds_d, dl_h, dl_us, dl_rw, dl_d;
    logic [1:0][35:12] ds_pa, dl_pa;
    logic [1:0][31:12] dvp;
    assign dvp = {d_la[1][31:12], d_la[0][31:12]};
    /* verilator lint_off PINCONNECTEMPTY */
    p6_tlb #(.SETS(16), .WAYS(4)) u_is (.clk, .rst_n, .pae, .la(i_la[31:12]), .hit(is_h), .us(is_us), .rw(is_rw), .d(), .pa(is_pa), .attr(is_attr), .fill_attr,
        .fill(fill && fill_i && !fill_large), .fill_la, .fill_pa, .fill_g, .fill_us, .fill_rw, .fill_d, .flush, .flush_all, .inv, .inv_la(inv_la[31:12]));
    p6_tlb #(.SETS(1), .WAYS(4), .LARGE(1)) u_il (.clk, .rst_n, .pae, .la(i_la[31:12]), .hit(il_h), .us(il_us), .rw(il_rw), .d(), .pa(il_pa), .attr(il_attr), .fill_attr,
        .fill(fill && fill_i && fill_large), .fill_la, .fill_pa, .fill_g, .fill_us, .fill_rw, .fill_d, .flush, .flush_all, .inv, .inv_la(inv_la[31:12]));
    p6_tlb #(.SETS(16), .WAYS(4), .PORTS(2)) u_ds (.clk, .rst_n, .pae, .la(dvp), .hit(ds_h), .us(ds_us), .rw(ds_rw), .d(ds_d), .pa(ds_pa), .attr(ds_attr), .fill_attr,
        .fill(fill && !fill_i && !fill_large), .fill_la, .fill_pa, .fill_g, .fill_us, .fill_rw, .fill_d, .flush, .flush_all, .inv, .inv_la(inv_la[31:12]));
    p6_tlb #(.SETS(2), .WAYS(4), .PORTS(2), .LARGE(1)) u_dl (.clk, .rst_n, .pae, .la(dvp), .hit(dl_h), .us(dl_us), .rw(dl_rw), .d(dl_d), .pa(dl_pa), .attr(dl_attr), .fill_attr,
        .fill(fill && !fill_i && fill_large), .fill_la, .fill_pa, .fill_g, .fill_us, .fill_rw, .fill_d, .flush, .flush_all, .inv, .inv_la(inv_la[31:12]));
    /* verilator lint_on PINCONNECTEMPTY */

    function automatic logic allowed(input logic us, input logic rw, input logic wr);
        return (!user || us) && (!wr || rw || (!user && !sys.wp));
    endfunction

    // Reported faults, until the requester has taken them
    logic ifv, dfv, dfk;
    logic [31:12] ifp, dfp;

    logic iok;
    always_comb begin
        i_attr = !pg ? 0 : is_h ? is_attr : il_attr;
        iok = (is_h && allowed(is_us, is_rw, 0)) || (il_h && allowed(il_us, il_rw, 0));
        i_hit = !pg || iok; i_fault = 0; i_pa = !pg ? {4'b0, i_la[31:12]} : is_h ? is_pa : il_pa;
        if (pg && ifv && i_old && ifp == i_la[31:12]) begin i_hit = 1; i_fault = 1; end
        for (int k = 0; k < 2; k++) begin
            logic wr;
            wr = k != 0 || d_rmw;
            d_hit[k] = !pg || (ds_h[k] && allowed(ds_us[k], ds_rw[k], wr) && (!wr || ds_d[k])) ||
                              (dl_h[k] && allowed(dl_us[k], dl_rw[k], wr) && (!wr || dl_d[k]));
            d_attr[k] = !pg ? 0 : ds_h[k] ? ds_attr[k] : dl_attr[k];
            d_pa[k] = !pg ? {4'b0, d_la[k][31:12]} : ds_h[k] ? ds_pa[k] : dl_pa[k];
            d_fault[k] = 0;
            if (pg && dfv && dfk == wr && d_old[k] && dfp == d_la[k][31:12]) begin d_hit[k] = 1; d_fault[k] = 1; end
        end
    end

    // ------------------------------------------------------------------
    // Requests that missed: 0 load, 1 store, 2 fetch. Served in turn
    typedef struct packed {
        logic         v, old, write_access;
        logic [31:0]  la;
    } req_t;
    req_t p [3];
    logic [2:0] miss;
    req_t in [3];
    always_comb begin
        miss[0] = d_v[0] && !d_hit[0]; miss[1] = d_v[1] && !d_hit[1]; miss[2] = i_v && !i_hit;
        in[0] = '{write_access: d_rmw, v: 1'b1, old: d_old[0], la: d_la[0]};
        in[1] = '{write_access: 1'b1, v: 1'b1, old: d_old[1], la: d_la[1]};
        in[2] = '{write_access: 1'b0, v: 1'b1, old: i_old, la: i_la};
    end

    typedef enum logic [2:0] {W_IDLE, W_PDPT, W_PDE, W_PTE, W_MARKD, W_MARK, W_END} st_t;
    st_t st;
    logic [1:0]  cur, last;                      // request being walked, the one walked before
    logic        curold, wr;
    logic [31:0] la;
    logic [63:0] pde, pte;
    logic [3:0]  pdv;                            // PDPTE registers that are loaded
    logic [63:0] pdpte [4];
    logic        big, stale;                   // the walk ends at the PDE; CR3 or CR4 changed during it

    logic [1:0] pick; logic any;
    always_comb begin
        any = 0; pick = 0;
        for (int k = 3; k >= 1; k--) begin
            logic [1:0] c;
            c = 2'((32'(last) + k) % 3);
            if (p[c].v) begin any = 1; pick = c; end
        end
    end

    // A readable but write-protected RMW operand still counts as
    // accessed. Neither its dirty bit nor its device may be touched.
    function automatic logic mark_leaf(input logic [6:5] ad, input logic u, r);
        return (!wr || curold) &&
               ((allowed(u, r, wr) && (!ad[5] || (wr && !ad[6]))) ||
                (cur == 0 && allowed(u, r, 0) && !ad[5]));
    endfunction

    // The entries as they are read
    logic [31:0] wpde, wpte;
    logic [63:0] pd_new, pt_new;
    logic        big_new, rsvd_pde;

    // Where the entries are
    logic [35:2] pde_a, pte_a;
    always_comb begin
        if (pae) begin
            pde_a = {pdpte[la[31:30]][35:12], la[29:21], 1'b0};
            pte_a = {pde[35:12], la[20:12], 1'b0};
        end else begin
            pde_a = {4'b0, sys.cr3[31:12], la[31:22]};
            pte_a = {4'b0, pde[31:12], la[21:12]};
        end
    end

    // What the entries say. Reserved bits: 63 to 36 with PAE, address bits
    // inside a large page (V3 3.8)
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic rsvd64(input logic [63:0] e);
    /* verilator lint_on UNUSEDSIGNAL */
        return pae && e[63:36] != 0;
    endfunction
    logic us, rw, rs, present, fails;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [63:0] leaf;                           // dirty and global bits
    /* verilator lint_on UNUSEDSIGNAL */
    always_comb begin
        leaf = big ? pde : pte;
        us = big ? pde[2] : pde[2] && pte[2];
        rw = big ? pde[1] : pde[1] && pte[1];
        rs = (pde[0] && (rsvd64(pde) || (big && (pae ? pde[20:13] != 0 : pde[21:12] != 0)))) || (!big && pde[0] && pte[0] && rsvd64(pte));
        present = rs || (pde[0] && (big || pte[0]));      // a reserved bit is only seen in a present entry
        fails = !present || rs || !allowed(us, rw, wr);
    end

    always_comb begin
        w_v = 0; w_pa = 0; w_hi = 0; w_set = 0; w_exp = 0;
        case (st)
            W_PDPT: begin w_v = 1; w_pa = {4'b0, sys.cr3[31:5], la[31:30]}; end
            W_PDE:  begin w_v = 1; w_pa = pde_a[35:3]; end
            W_PTE:  begin w_v = 1; w_pa = pte_a[35:3]; end
            W_MARKD: begin w_v = 1; w_pa = pde_a[35:3]; w_hi = pde_a[2]; w_exp = pde[31:0]; w_set = {big && wr && !fails, 1'b1}; end
            W_MARK: begin w_v = 1; w_pa = pte_a[35:3]; w_hi = pte_a[2]; w_exp = pte[31:0]; w_set = {wr && !fails, 1'b1}; end
            default: ;
        endcase
    end

    logic [31:0] got;                            // the 4-byte half that was addressed
    logic        same;
    assign wpde = pde_a[2] ? w_d[63:32] : w_d[31:0];
    assign wpte = pte_a[2] ? w_d[63:32] : w_d[31:0];
    assign got = w_hi ? w_d[63:32] : w_d[31:0];
    assign pd_new = pae ? w_d : {32'b0, wpde};
    assign pt_new = pae ? w_d : {32'b0, wpte};
    assign big_new = (pae || sys.pse) && wpde[7] && wpde[0];
    assign rsvd_pde = rsvd64(pd_new) || (big_new && (pae ? w_d[20:13] != 0 : wpde[21:12] != 0));
    assign same = (got & ~32'h60) == (w_exp & ~32'h60);

    // The result
    logic done;
    assign done = st == W_END;
    assign wake = done;
    assign fill = done && !inv && !flush && !flush_all && !forget && !fails && !stale && (!wr || curold);
    assign fill_i = cur == 2;
    assign fill_large = big;
    assign fill_la = la[31:12];
    always_comb begin
        if (!big) fill_pa = pae ? pte[35:12] : {4'b0, pte[31:12]};
        else if (pae) fill_pa = {pde[35:21], 9'b0};
        else fill_pa = {4'b0, pde[31:22], 10'b0};
    end
    assign fill_us = us; assign fill_rw = rw;
    assign fill_attr = leaf[4:3];
    assign w_attr = st == W_PTE || st == W_MARK ? pde[4:3] :
                    pae && (st == W_PDE || st == W_MARKD) ? pdpte[la[31:30]][4:3] : sys.cr3[4:3];
    assign fill_d = leaf[6] || wr;
    assign fill_g = sys.pge && leaf[8];

    always_ff @(posedge clk) begin
        if (drop) begin ifv <= 0; dfv <= 0; end
        if (d_v[0] && d_fault[0] || d_v[1] && d_fault[1]) dfv <= 0;
        case (st)
            W_IDLE: if (any) begin
                wr <= p[pick].write_access; cur <= pick; last <= pick; curold <= p[pick].old; la <= p[pick].la; p[pick].v <= 0; stale <= 0; big <= 0; pte <= '0;
                st <= pae && !pdv[p[pick].la[31:30]] ? W_PDPT : W_PDE;
            end
            // ASSUMPTION P19: a PDPTE register is loaded at its first use
            // after CR3 was written; the P6 loads all four with CR3
            W_PDPT: if (w_ack) begin
                pdpte[la[31:30]] <= w_d;
                if (w_d[0]) begin pdv[la[31:30]] <= 1; st <= W_PDE; end
                else begin pde <= '0; st <= W_END; end
            end
            W_PDE: if (w_ack) begin
                pde <= pd_new;
                big <= big_new;
                if (!wpde[0] || rsvd_pde) st <= W_END;
                // The entry of a table is used, whatever the table says
                else if (!big_new) st <= wpde[5] ? W_PTE : W_MARKD;
                // A large page is marked if the access may use it
                else if (mark_leaf(wpde[6:5], wpde[2], wpde[1])) st <= W_MARKD;
                else st <= W_END;
            end
            W_PTE: if (w_ack) begin
                pte <= pt_new;
                st <= W_END;
                if (wpte[0] && !rsvd64(pt_new) && mark_leaf(wpte[6:5], pde[2] && wpte[2], pde[1] && wpte[1])) st <= W_MARK;
            end
            // Set the accessed and dirty bits. An entry that has changed is read
            // again. A walk for a speculative store dirties nothing
            W_MARKD: if (w_ack) begin
                if (!same) st <= W_PDE;
                else begin
                    pde[5] <= 1; if (w_set[6]) pde[6] <= 1;
                    st <= big ? W_END : W_PTE;
                end
            end
            W_MARK: if (w_ack) begin
                if (!same) st <= W_PDE;
                else begin pte[5] <= 1; if (w_set[6]) pte[6] <= 1; st <= W_END; end
            end
            default: st <= W_IDLE;
        endcase
        // A fault is reported only to the oldest requester
        if (done && fails && curold && !stale) begin
            if (cur == 2) begin ifv <= 1; ifp <= la[31:12]; i_cr2 <= la; i_err <= {rs, user, 1'b0, present}; end
            else begin dfv <= 1; dfk <= wr; dfp <= la[31:12]; d_cr2 <= la; d_err <= {rs, user, wr, present}; end
        end
        // New misses. A request of the oldest is not replaced by a younger one
        for (int k = 0; k < 3; k++) if (miss[k] && !(p[k].v && p[k].old && !in[k].old)) p[k] <= in[k];
        if (flush || flush_all) begin pdv <= 0; if (st != W_IDLE) stale <= 1; ifv <= 0; dfv <= 0; end
        if (inv) begin ifv <= 0; dfv <= 0; if (st != W_IDLE) stale <= 1; end
        if (forget) begin
            for (int k = 0; k < 3; k++) p[k].v <= 0;
            ifv <= 0; dfv <= 0; if (st != W_IDLE) stale <= 1;
        end
        if (!rst_n) begin
            st <= W_IDLE; last <= 0; pdv <= 0; ifv <= 0; dfv <= 0; stale <= 0; cur <= 0;
            i_cr2 <= 0; d_cr2 <= 0; i_err <= 0; d_err <= 0;
            for (int k = 0; k < 3; k++) p[k].v <= 0;
        end
    end
endmodule
