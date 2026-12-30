// Instruction fetch of the K6: the code TLB and the 16-byte instruction buffer.
// Up to 16 bytes that follow each other within a 32-byte line come from the code
// cache per clock; the buffer is refilled by words and emptied at a jump (DS 2.4).
module k6_fetch
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
) (
    input  logic             clk, rst_n,
    input  bist_t            t_port,            // self-test of the code TLB
    output logic             t_bad,
    input  logic             pg, user,
    input  logic             a20m,              // clear bit 20 of addresses
    input  logic [31:0]      base,              // of the code segment
    // Where to go on
    input  logic             restart,
    input  logic [31:0]      restart_pc,
    input  logic             jump,              // a branch that was decoded and predicted as taken
    input  logic [31:0]      jump_pc,
    input  logic             cached,            // of a branch that the target cache serves
    input  logic [31:0]      br_pc,             // the address behind it
    input  logic             btc_clear,
    input  logic             st_v,              // a store commits
    // Decoder
    output logic [15:0][7:0] ib,                // byte i holds an address of i modulo 16
    output pre_t [15:0]      ibp,
    output logic [4:0]       avail,
    output logic [31:0]      pc,
    output logic [3:0]       lpc,
    output logic             fault,             // the byte after the valid ones faults
    output logic [31:0]      fault_a,
    output logic [2:0]       fault_code,
    input  logic [3:0]       used,
    input  logic             taken,             // a group left the decoder: no prefix is pending
    // Physical address bits 19:5 of the group's code, for self-modifying code
    output logic [14:0]      sa1, sa2,
    input  logic [14:0]      st_addr,           // of the store that commits
    output logic             smc,               // it writes to code that waits here
    input  logic             c2_v,              // a store on its way to memory
    input  logic [28:0]      c2_a,
    input  logic             quiet,             // no store on its way
    // Code cache
    output logic [26:0]      i_a,
    output logic             i_use,
    input  logic             i_hit,
    input  logic [31:0][7:0] i_data,
    input  pre_t [31:0]      i_pre,
    // Memory control
    input  logic             still,             // ask for nothing
    output logic             c_req, c_pcd, c_pwt,
    output logic [28:0]      c_a,
    input  logic             c_busy, c_v,
    input  logic [28:0]      c_va,
    input  logic [63:0]      c_data,
    output logic             w_req,
    output logic [19:0]      w_la,
    input  logic             w_done, w_fault,
    input  logic [2:0]       w_code,
    input  logic [19:0]      w_page,
    input  tlbe_t            w_ent,
    input  logic             w_glob, tlb_keep,  // K6-2: a global page; the global pages stay
    // TLB
    input  logic             tlb_flush, tlb_inv,
    input  logic [19:0]      tlb_la
);
    logic [4:0]       n;                        // valid bytes from pc on
    logic [31:0]      lin, fa, fa_next;         // linear: next byte to decode, to fetch
    tlbe_t            t, t_look;
    logic             t_ok, t_hit;
    logic [28:0]      pa;                       // physical, of fa
    logic [7:0][14:0] tag;                      // where each word of the buffer came from
    logic             hv;                       // a quadword that came from the bus
    logic [28:0]      ha;
    logic [7:0][7:0]  hb;
    pre_t [7:0]       hp;
    logic             pfx;                      // prefixes were taken from the buffer
    logic [14:0]      pfx_tag;

    assign lin   = base + pc;
    assign lpc   = lin[3:0];
    assign avail = n;
    assign fa    = lin + 32'(n);
    assign pa    = {t.pfn & ~{11'd0, a20m, 8'd0}, fa[11:3]};
    assign i_a   = pa[28:2];

    // ---- Bytes of this clock ----
    // A line is not read while a store to it is on its way (US 5,826,073, claim 25)
    logic       stale, hh;
    logic [4:0] room, most, want, load, n_left;
    logic       lin0;                           // the next byte to decode is at an odd address
    assign stale  = c2_v && c2_a[28:2] == pa[28:2];
    assign hh     = hv && ha == pa;
    assign n_left = n - 5'(used);
    assign lin0   = lin[0] ^ used[0];
    assign room   = 5'd16 - 5'(lin0) - n_left;
    always_comb begin
        most = 5'd0;
        if (t_ok && !stale) most = i_hit ? 5'(6'd32 - 6'(fa[4:0]) > 6'd16 ? 6'd16 : 6'd32 - 6'(fa[4:0])) :
            hh ? 5'd8 - 5'(fa[2:0]) : 5'd0;
        want = most < room ? most : room;
    end
    assign load  = jump || restart ? 5'd0 : want;
    assign i_use = load != 5'd0;

    // ---- Branch target cache ----
    // ASSUMPTION A106: an entry gets the bytes of the first fetch at its target
    // Its contents hold for one kind of translation
    logic             hit, fill_now, armed;
    logic [31:0]      arm_br, arm_target;
    logic [4:0]       b_len;
    logic [15:0][7:0] b_data, f_data;
    pre_t [15:0]      b_pre, f_pre;
    logic [14:0]      b_sa;
    logic [1:0]       mode, was;
    logic             take;                     // the buffer is filled from it
    assign mode = {a20m, user};
    assign take = jump && cached && hit && !restart;
    assign fill_now = armed && i_hit && load != 5'd0;
    always_comb begin
        f_data = '0;
        f_pre  = '0;
        for (int i = 0; i < 16; i++) if (5'(i) < load) begin
            f_data[4'(fa[3:0] + 4'(i))] = i_data[5'(fa[4:0] + 5'(i))];
            f_pre[4'(fa[3:0] + 4'(i))]  = i_pre[5'(fa[4:0] + 5'(i))];
        end
    end
    k6_btc btc (.clk, .rst_n, .clear(btc_clear || mode != was), .br_a(base + br_pc), .target_a(base + jump_pc), .st_v, .st_addr,
        .hit, .len(b_len), .data(b_data), .pre(b_pre), .sa(b_sa), .fill(fill_now), .fill_br(arm_br), .fill_target(arm_target),
        .fill_len(load), .fill_data(f_data), .fill_pre(f_pre), .fill_sa(pa[16:2]), .drop_v(c2_v), .drop_sa(c2_a[16:2]));
    always_ff @(posedge clk) begin
        was <= mode;
        if (jump && cached && !hit) {armed, arm_br, arm_target} <= {1'b1, base + br_pc, base + jump_pc};
        else if (jump || load != 5'd0) armed <= 1'b0;
        if (restart || btc_clear || !rst_n) armed <= 1'b0;
    end

    // ---- Code TLB: the next address is looked up ahead ----
    assign fa_next = restart ? base + restart_pc : jump ? base + jump_pc + (take ? 32'(b_len) : 32'd0) : fa + 32'(load);
    k6_tlb #(.SETS(64), .WAYS(1), .SEL(5), .GLOBAL(GEN == 2)) itlb (.t(t_port), .t_bad, .clk, .rst_n, .use_v(1'b1), .la(fa_next[31:12]), .hit(t_hit), .ent(t_look),
        .fill_v(w_done && !w_fault), .fill_la(w_page), .fill_ent(w_ent), .fill_g(w_glob), .keep(tlb_keep), .flush(tlb_flush), .inv_v(tlb_inv),
        .inv_la(tlb_la));
    logic walked;                               // a walk has just ended; the look-up comes a clock later
    assign w_req = pg && !t_ok && !fault && !walked && quiet && !still;
    assign w_la  = fa[31:12];

    // ---- Requests ----
    assign c_req = t_ok && !i_hit && !hh && !stale && !c_busy && room != 5'd0 && !still;
    assign {c_a, c_pcd, c_pwt} = {pa, pg && t.pcd, pg && t.pwt};
    pre_t [7:0] c_pre;
    k6_predecode #(.M8(GEN != 0)) pd (.b(c_data), .next(16'd0), .last(1'b1), .pre(c_pre));

    // ---- Self-modifying code ----
    logic [2:0] w0;
    logic [3:0] words;                          // words with valid bytes
    logic [3:0] lend;
    assign w0    = lin[3:1];
    assign words = 4'((5'(lin[0]) + n + 5'd1) >> 1);
    assign lend  = lin[3:0] + used - 4'd1;
    assign sa1   = pfx ? pfx_tag : tag[w0];
    assign sa2   = tag[lend[3:1]];
    always_comb begin
        smc = pfx && pfx_tag == st_addr;
        for (int i = 0; i < 8; i++) if (4'(i) < words && tag[w0 + 3'(i)] == st_addr) smc = 1'b1;
        if (t_ok && ((i_hit && !stale) || hv) && pa[16:2] == st_addr) smc = 1'b1;
    end

    always_ff @(posedge clk) begin
        for (int i = 0; i < 16; i++) if (5'(i) < load) begin
            logic [3:0] to;
            logic [4:0] from;
            to   = fa[3:0] + 4'(i);
            from = fa[4:0] + 5'(i);
            ib[to]  <= i_hit ? i_data[from] : hb[from[2:0]];
            ibp[to] <= i_hit ? i_pre[from] : hp[from[2:0]];
            tag[to[3:1]] <= pa[16:2];
        end
        if (take) begin
            ib  <= b_data;
            ibp <= b_pre;
            for (int i = 0; i < 8; i++) tag[i] <= b_sa;
        end
        n    <= take ? b_len : jump || restart ? 5'd0 : n_left + load;
        pc   <= restart ? restart_pc : jump ? jump_pc : pc + 32'(used);
        t    <= pg ? t_look : {1'b0, fa_next[31:12], 5'b11100};
        t_ok <= !pg || (t_hit && (!user || t_look.u));
        if (restart || taken) pfx <= 1'b0;
        else if (used != 4'd0) begin
            pfx <= 1'b1;
            if (!pfx) pfx_tag <= tag[w0];
        end
        // The quadword that is waited for
        if (c_v && c_va == pa && t_ok && !stale) begin
            hv <= 1'b1;
            ha <= c_va;
            hb <= c_data;
            hp <= c_pre;
        end else if (hh && load != 5'd0 && 5'(fa[2:0]) + load >= 5'd8) hv <= 1'b0;
        if (restart || jump || stale) hv <= 1'b0;
        if (w_done && w_fault && w_page == fa[31:12] && !t_ok) begin
            fault      <= 1'b1;
            fault_code <= w_code;
        end
        walked <= w_done;
        if (restart || jump || !rst_n) fault <= 1'b0;
        if (!rst_n) begin
            n    <= 5'd0;
            t_ok <= 1'b0;
            hv   <= 1'b0;
            pfx  <= 1'b0;
        end
    end
    assign fault_a = fa;
endmodule
