// Data side of the load and the store unit: translation, store queue, access to
// the data cache, and stores on their way from commitment to the cache.
//
// Stage 1 computes an address and looks it up in the TLB, stage 2 accesses cache
// and store queue. What misses goes to the memory control, but only when
// nothing older can fault, branch or write any more.
module k6_lsu
    import k6_pkg::*;
(
    input  logic               clk, rst_n, kill,
    // Mode
    input  logic               pg, wp, user, cd, nw,
    input  logic               a20m,           // clear bit 20 of addresses
    input  logic [15:0][31:0]  base,           // segment bases
    // Stage 1
    input  logic               lu1_go, su1_go,
    input  logic [37:0]        lu1_op, su1_op,
    input  logic [31:0]        lu1_ea, su1_ea,
    // Stage 2 of the load unit
    input  logic               lu2_v, lu2_wait, lu2_safe,
    input  logic [2:0]         lu2_skip,
    output logic               lu2_done, lu2_fault, lu2_park,
    output logic [63:0]        lu2_data,       // or the address of a page fault
    output logic [2:0]         lu2_code,
    // The load that missed
    input  logic               lm_safe,
    output logic               lm_done,
    output logic [63:0]        lm_data,
    // Stage 2 of the store unit
    input  logic               su2_v, su2_ready, su2_older, su2_safe,
    input  logic [63:0]        su2_data,
    output logic               su2_done, su2_fault,
    output logic [31:0]        su2_info,
    output logic [2:0]         su2_code,
    // Commitment
    input  logic               st_go,
    output logic               st_adv,
    output logic [28:0]        st_a,
    output logic               idle,           // no store in the queue or on its way
    output logic               c2_v,
    output logic [28:0]        c2_a,
    // Data cache
    output logic [28:0]        d_la,
    input  logic               d_hit,
    input  logic [63:0]        d_data,
    input  mesi_t              s_state,
    output logic               s_we,
    output logic [7:0]         s_be,
    output logic [63:0]        s_data,
    output mesi_t              s_new,
    // Memory control
    input  logic               d_lock, d_rd,
    input  logic               ordered,        // no write is on its way
    output logic               s_req, s_pcd, s_pwt, s_nofill,
    input  logic               s_done, s_wb, s_denied,
    output logic               l_req,
    output logic [28:0]        l_a,
    output logic [7:0]         l_be,
    output logic               l_pcd, l_pwt,
    input  logic               l_v,
    input  logic [63:0]        l_data,
    input  logic               fill_v,
    input  logic [26:0]        fill_a,
    output logic               w_req, w_wr,
    output logic [19:0]        w_la,
    input  logic               w_done, w_fault,
    input  logic [2:0]         w_code,
    input  tlbe_t              w_ent,
    // TLB
    input  logic               tlb_flush, tlb_inv,
    input  logic [19:0]        tlb_la
);
    // Bytes of an operand within two quadwords
    function automatic logic [15:0] bytes(logic [1:0] sz, logic [2:0] off);
        logic [15:0] m;
        unique case (sz)
            2'd0: m = 16'h0001;
            2'd1: m = 16'h0003;
            2'd2: m = 16'h000f;
            2'd3: m = 16'h00ff;
        endcase
        return m << off;
    endfunction
    function automatic logic allowed(tlbe_t t, logic wr);
        return (!user || t.u) && (!wr || (t.d && (t.w || (!user && !wp))));
    endfunction

    // ---- Translation ----
    logic [31:0] lla, sla;                     // linear addresses in stage 2
    logic [15:0] lbm, sbm;
    logic        lwr, sst;                     // checks for writing; accesses memory
    logic        lpart, l_ok, s_ok0, s_ok1;
    tlbe_t       lt, st0, st1;
    logic [31:0] ll, sl, lcur, scur;           // addresses that are translated now
    logic [1:0]  thit;
    tlbe_t [1:0] tent;
    logic        l_new, s_new_a, l_next;     // l_next: the second quadword of the load
    logic        lcross, scross, spage;        // crosses a quadword, a page
    assign ll     = base[lu1_op[29:26]] + lu1_ea;
    assign sl     = base[su1_op[29:26]] + su1_ea;
    assign lcross = lbm[15:8] != 8'd0;
    assign scross = sbm[15:8] != 8'd0;
    assign spage  = scross && sla[11:3] == 9'h1ff;
    assign lcur   = lpart ? {lla[31:3] + 29'd1, 3'd0} : lla;
    assign scur   = s_ok0 ? {sla[31:3] + 29'd1, 3'd0} : sla;
    assign l_new  = lu2_v && !l_ok;
    assign s_new_a = su2_v && sst && (!s_ok0 || (spage && !s_ok1));

    logic [1:0][19:0] tla;
    tlbe_t [1:0]      now;
    logic [1:0]       good;
    assign tla = {su1_go ? sl[31:12] : scur[31:12], lu1_go ? ll[31:12] : lcur[31:12]};
    k6_tlb #(.SETS(64), .WAYS(2), .PORTS(2)) dtlb (.clk, .rst_n, .use_v({su1_go || s_new_a, lu1_go || l_new} & good),
        .la(tla), .hit(thit), .ent(tent), .fill_v(w_done && !w_fault), .fill_la(w_la), .fill_ent(w_ent),
        .flush(tlb_flush), .inv_v(tlb_inv), .inv_la(tlb_la));
    always_comb begin
        now[0]  = pg ? tent[0] : {1'b0, tla[0], 5'b11100};
        now[1]  = pg ? tent[1] : {1'b0, tla[1], 5'b11100};
        if (a20m) {now[1].pfn[8], now[0].pfn[8]} = 2'b00;
        good[0] = !pg || (thit[0] && allowed(tent[0], lu1_go ? lu1_op[35:32] == M_LDST : lwr));
        good[1] = !pg || (thit[1] && allowed(tent[1], 1'b1));
    end
    always_ff @(posedge clk) begin
        if (lu1_go) begin
            lla <= ll;
            lbm <= bytes(lu1_op[23:22], ll[2:0]);
            lwr <= lu1_op[35:32] == M_LDST;
        end
        if (su1_go) begin
            sla <= sl;
            sbm <= bytes(su1_op[23:22], sl[2:0]);
            sst <= su1_op[35:32] != M_LEA;
        end
        if (lu1_go || l_new) begin
            lt   <= now[0];
            l_ok <= good[0];
        end
        if (l_next) l_ok <= l_ok && lla[11:3] != 9'h1ff;
        if (su1_go) begin
            st0   <= now[1];
            s_ok0 <= good[1];
            s_ok1 <= 1'b0;
        end else if (s_new_a) begin
            if (!s_ok0) begin
                st0   <= now[1];
                s_ok0 <= good[1];
            end else begin
                st1   <= now[1];
                s_ok1 <= good[1];
            end
        end
    end

    // One of the two is the oldest that has not finished, so only one can ask
    logic lwalk, swalk, lflt, sflt;
    assign lwalk = l_new && !lu2_wait && lu2_safe && !good[0];
    assign swalk = s_new_a && su2_safe && !good[1];
    assign w_req = lwalk || swalk;
    assign w_wr  = lwalk ? lwr : 1'b1;
    assign w_la  = lwalk ? lcur[31:12] : scur[31:12];
    assign lflt  = l_new && !lu2_wait && lu2_safe && w_done && w_fault;
    assign sflt  = s_new_a && su2_safe && w_done && w_fault;
    assign lu2_code = w_code;
    assign su2_code = w_code;

    // ---- Store unit, stage 2: entries for the queue ----
    logic         spart, full, empty, sput;
    logic [127:0] sshift;
    tlbe_t        sthis;
    assign sshift = {64'd0, su2_data} << {sla[2:0], 3'b000};
    assign sthis  = spart && spage ? st1 : st0;
    assign sput   = su2_v && sst && su2_ready && s_ok0 && (!spage || s_ok1) && !full && !kill;
    assign su2_done  = (sput && (spart || !scross)) || sflt;
    assign su2_fault = sflt;
    assign su2_info  = scur;
    always_ff @(posedge clk)
        if (su1_go || kill || !rst_n) spart <= 1'b0;
        else if (sput) spart <= !spart && scross;

    logic         any, all, c2_done, c2_pcd, c2_pwt;
    logic [63:0]  qdata;
    logic [7:0]   lbe;
    k6_storeq sq (.clk, .rst_n, .kill, .put(sput), .put_last(spart || !scross),
        .put_a({sthis.pfn, sla[11:3] + 9'(spart)}), .put_be(spart ? sbm[15:8] : sbm[7:0]),
        .put_data(spart ? sshift[127:64] : sshift[63:0]), .put_pcd(pg && sthis.pcd), .put_pwt(pg && sthis.pwt),
        .full, .empty, .st_go, .st_adv, .front_a(st_a), .c2_v, .c2_a, .c2_be(s_be), .c2_data(s_data), .c2_pcd, .c2_pwt,
        .c2_done, .l_a(d_la), .l_be(lbe), .l_skip(lu2_skip), .l_open(spart && !su2_older), .l_any(any), .l_all(all),
        .l_data(qdata));
    assign idle = empty && !c2_v;

    // ---- Load unit, stage 2 ----
    logic         lhold, lgot, lmiss;
    logic         mv, mpark, moff_v;           // a load that missed; it has left stage 2
    logic [28:0]  ma;
    logic [2:0]   moff;
    logic         mpcd, mpwt;
    logic [63:0]  lq, low;
    logic [8:0]   sq0, sq1;
    assign d_la  = {lt.pfn, lcur[11:3]};
    assign lbe   = lpart ? lbm[15:8] : lbm[7:0];
    assign sq0   = sla[11:3];
    assign sq1   = sla[11:3] + 9'd1;
    always_comb begin
        // Older stores: without an address, or in stage 2 and perhaps for the same
        // quadword, or in the queue with only some of the bytes
        lhold = !l_ok || lu2_wait || (su2_v && su2_older && (lcur[11:3] == sq0 || (scross && lcur[11:3] == sq1))) ||
            (any && !all);
        if (mv && !mpark) begin                  // waits here: an operand in two quadwords
            lq   = l_data;
            lgot = l_v;
        end else begin
            lq   = any ? qdata : d_data;
            lgot = lu2_v && !lhold && (any || (d_hit && !d_rd));
        end
        lmiss = lu2_v && !lhold && !any && !d_hit && !mv && !(fill_v && fill_a == d_la[28:2]);
        l_next    = lgot && lcross && !lpart;
        lu2_done  = (lgot && (lpart || !lcross)) || lflt;
        lu2_fault = lflt;
        lu2_park  = lmiss && !lcross;
        lu2_data  = lpart ? low | (lq << {4'd8 - {1'b0, lla[2:0]}, 3'b000}) : lq >> {lla[2:0], 3'b000};
        if (lflt) lu2_data = {32'd0, lcur};
    end
    assign lm_done = mv && mpark && l_v;
    assign lm_data = l_data >> {moff, 3'b000};
    // ASSUMPTION: a read goes to the bus only when nothing older can call it back or
    // still has to write: the memory control takes a waiting store first. Only KEN#
    // tells whether the address is a device.
    assign l_req = mv && (mpark ? lm_safe : lu2_safe);
    assign {l_a, l_pcd, l_pwt} = {ma, mpcd, mpwt};
    always_ff @(posedge clk) begin
        if (lu1_go || !rst_n) lpart <= 1'b0;
        else if (l_next) lpart <= 1'b1;
        if (l_next) low <= lq >> {lla[2:0], 3'b000};
        if (lmiss) begin
            ma    <= d_la;
            l_be  <= lbe;
            moff  <= lla[2:0];
            mpark <= !lcross;
            mpcd  <= pg && lt.pcd;
            mpwt  <= pg && lt.pwt;
        end
        mv <= rst_n && !kill && (lmiss || (mv && !l_v));
    end

    // ---- Second stage of store commitment ----
    logic nofill;
    always_comb begin
        s_we    = 1'b0;
        s_new   = MOD;
        c2_done = 1'b0;
        s_req   = 1'b0;
        if (c2_v) begin
            if (s_state == EXC || s_state == MOD || (s_state == SHR && cd && nw)) begin
                s_we    = !d_lock && ordered;
                c2_done = s_we;
                if (s_state == SHR) s_new = SHR;
            end else begin
                s_req   = 1'b1;
                c2_done = s_done;
                s_we    = s_done && s_state == SHR;
                s_new   = s_wb ? EXC : SHR;
            end
        end
    end
    assign {s_pcd, s_pwt, s_nofill} = {c2_pcd, c2_pwt, nofill};
    always_ff @(posedge clk) nofill <= rst_n && !c2_done && c2_v && (nofill || s_denied);
endmodule
