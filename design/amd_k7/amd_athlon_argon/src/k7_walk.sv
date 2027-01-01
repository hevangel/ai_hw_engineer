// Page walker for both TLBs (specification 9.4). It reads and changes the tables through the D-cache.
//
// Accessed and dirty bits are set at the end of a walk that found a translation, each in one access that also gives the old
// entry: if that is not the one that was read, the walk starts again. Tables that are not write-back are read and changed
// past the caches. The memory type of the page is found at the end (specification 9.6).
module k7_walk
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    // 0: data, 1: code
    input  logic [1:0]         rq_v,
    input  logic [1:0][31:12]  rq_lin,
    input  logic [1:0]         rq_wr, rq_sup, rq_dirty,
    output logic [1:0]         rq_done,
    output logic               fault,
    output logic [3:0]         code,
    output trans_t             t,
    // The four entries of the first level, for a new CR3 (specification 8.10)
    input  logic               pd_v,
    input  logic [31:3]        pd_a,
    output pdpt_t              pd,
    // A quadword through a port of the D-cache
    output logic               m_v,
    output logic [35:3]        m_a,
    output logic [63:0]        m_or,            // bits to set
    input  logic               m_go,
    input  logic               r_v, r_ok,
    input  logic [63:0]        r_d,
    input  logic               r_got,           // the miss has buffer `r_id`
    input  logic [2:0]         r_id,
    input  logic [5:0]         mab_ready,
    input  logic               mab_free,
    // The same past the caches
    output logic               u_v, u_set,
    output mem_t               u_mem,
    output logic [7:0]         u_be,
    input  logic               u_go, u_done,
    input  logic [63:0]        u_d,
    output logic               setting,         // a bit was set in the last clock (OPT table 9)
    // Memory types: of a table, of the page
    output page_t              ty_page,
    output logic [2:0]         ty_pat,
    output logic               ty_four,
    input  mem_t               ty_mem,
    input  logic               ty_whole
);
    typedef enum logic [2:0] {IDLE, PDE, PTE, SET_PDE, SET_PTE, DONE, PDP} st_t;
    typedef enum logic [1:0] {ASK, FLY, MISS} op_t;
    st_t          st, st_q;
    mem_t         mem;
    logic         whole, known;                 // the type is that of `st`
    op_t          op;
    logic         sel, got;
    logic [2:0]   id;
    logic [63:0]  pde, pte;                     // 32-bit entries in the lower half
    logic [35:0]  pde_a, pte_a;
    logic [31:12] lin;
    logic         alive, dead, wr, dirty, big;   // dead: the request went away while an access was under way
    assign lin   = rq_lin[sel];
    assign wr    = rq_wr[sel];
    assign dirty = rq_dirty[sel];
    logic         user;
    logic [1:0]   pd_n;
    assign alive = (rq_v[sel] && !dead) || st == PDP;
    assign user  = mode.user && !rq_sup[sel];

    // Entries: address, contents, checks
    always_comb begin
        if (mode.pae) begin
            pde_a = {mode.pdpte[lin[31:30]], lin[29:21], 3'd0};
            pte_a = {pde[35:12], lin[20:12], 3'd0};
        end else begin
            pde_a = {4'd0, mode.cr3[31:12], lin[31:22], 2'd0};
            pte_a = {4'd0, pde[31:12], lin[21:12], 2'd0};
        end
    end
    function automatic logic is_big(logic [63:0] e);
        return e[7] && (mode.pae || mode.pse);
    endfunction
    // ASSUMPTION A34
    function automatic logic reserved(logic [63:0] e, logic b);
        return (mode.pae && e[63:36] != '0) || (b && (e[20:13] != '0 || (!mode.pae && e[21])));
    endfunction
    function automatic logic refused(logic u, logic w);
        return (user && !u) || (wr && !w && (user || mode.wp));
    endfunction

    logic [63:0] in, last, bits, rd;
    logic        rv, rok, table_;
    assign rv     = r_v || u_done;
    assign rok    = r_ok || u_done;
    assign rd     = u_done ? u_d : r_d;
    assign known  = st_q == st;
    assign table_ = st inside {PDE, PTE, SET_PDE, SET_PTE, PDP};
    assign u_mem  = mem;
    logic        hi;
    logic        u, w;
    always_comb begin
        big   = is_big(pde);
        m_a   = st inside {PDE, SET_PDE} ? pde_a[35:3] : pte_a[35:3];
        if (st == PDP) m_a = {4'd0, pd_a[31:5], pd_n};
        if (mode.a20) m_a[20] = 1'b0;
        hi    = !mode.pae && (st inside {PDE, SET_PDE} ? pde_a[2] : pte_a[2]);
        in    = mode.pae ? rd : {32'd0, hi ? rd[63:32] : rd[31:0]};
        last  = st == SET_PDE ? pde : pte;
        bits  = 64'h20 | (dirty && (st == SET_PTE || big) ? 64'h40 : 64'h0);
        m_or  = st inside {SET_PDE, SET_PTE} ? (hi ? bits << 32 : bits) : '0;
        u_be  = mode.pae || st == PDP ? 8'hff : hi ? 8'hf0 : 8'h0f;
        u_set = st inside {SET_PDE, SET_PTE};
        m_v   = table_ && known && op == ASK && alive && !(st == PDE && mode.pae && !mode.pdpte_v[lin[31:30]]);
        u_v   = m_v && mem.t != T_WB;
        m_v   = m_v && mem.t == T_WB;
        u = pde[2] && (big || pte[2]);
        w = pde[1] && (big || pte[1]);
        t = '{page: big ? {pde[35:22], mode.pae ? pde[21] : lin[21], lin[20:12]} : pte[35:12], u: u, w: w,
              d: (big ? pde[6] : pte[6]) || dirty, g: mode.pge && (big ? pde[8] : pte[8]), big: big && whole,
              piece: big && !whole, mem: mem};
        if (!mode.pae) t.page[35:32] = '0;
        if (!mode.pg) t = '{page: {4'd0, lin}, u: 1'b1, w: 1'b1, d: 1'b1, g: 1'b0, big: whole, piece: !whole, mem: mem};
        if (mode.a20) t.page[20] = 1'b0;
        // Which type is needed
        ty_four = !mode.pae;
        unique case (st)
            PDE, SET_PDE: begin ty_page = pde_a[35:12]; ty_pat = {1'b0, mode.pae ? mode.pdpte_t[lin[31:30]] : mode.cr3_t}; end
            PDP:          begin ty_page = {4'd0, pd_a[31:12]}; ty_pat = {1'b0, pd_a[4:3]}; end
            PTE, SET_PTE: begin ty_page = pte_a[35:12]; ty_pat = {1'b0, pde[4:3]}; end
            default:      begin ty_page = t.page; ty_pat = {!mode.pae && (big ? pde[12] : pte[7]), big ? pde[4:3] : pte[4:3]}; end
        endcase
        if (mode.a20) ty_page[20] = 1'b0;
        rq_done = '0;
        rq_done[sel] = st == DONE && alive && (known || fault);
    end
    always_ff @(posedge clk) begin
        setting <= u_set && ((m_v && m_go) || (u_v && u_go));
        st_q <= st; mem <= ty_mem; whole <= ty_whole;
        if (op == MISS && (got ? mab_ready[id] : mab_free)) op <= ASK;
        if ((m_v && m_go) || (u_v && u_go)) op <= FLY;
        if (rv) begin op <= rok ? ASK : MISS; got <= r_got; id <= r_id; end
        case (st)
            IDLE: if (pd.busy) st <= PDP;
                else if (rq_v != '0) begin sel <= !rq_v[0]; st <= mode.pg ? PDE : DONE; fault <= 1'b0; end
            PDE: begin
                if (rv && rok) begin
                    pde <= in;
                    code <= {1'b0, user, wr, in[0]};
                    if (!in[0]) begin fault <= 1'b1; st <= DONE; end
                    else if (reserved(in, is_big(in))) begin fault <= 1'b1; code[3] <= 1'b1; st <= DONE; end
                    else if (!is_big(in)) st <= PTE;
                    else if (refused(in[2], in[1])) begin fault <= 1'b1; st <= DONE; end
                    else st <= in[5] && (in[6] || !dirty) ? DONE : SET_PDE;
                end
                if (mode.pae && !mode.pdpte_v[lin[31:30]] && op == ASK) begin
                    fault <= 1'b1; code <= {1'b0, user, wr, 1'b0}; st <= DONE;
                end
            end
            PTE: if (rv && rok) begin
                pte <= in;
                code[0] <= in[0];
                if (!in[0]) begin fault <= 1'b1; st <= DONE; end
                else if (reserved(in, 1'b0)) begin fault <= 1'b1; code[3] <= 1'b1; st <= DONE; end
                else if (refused(pde[2] && in[2], pde[1] && in[1])) begin fault <= 1'b1; st <= DONE; end
                else st <= !pde[5] ? SET_PDE : in[5] && (in[6] || !dirty) ? DONE : SET_PTE;
            end
            SET_PDE: if (rv && rok) st <= in != last ? PDE : big || (pte[5] && (pte[6] || !dirty)) ? DONE : SET_PTE;
            SET_PTE: if (rv && rok) st <= in != last ? PDE : DONE;
            PDP: if (rv && rok) begin
                pd.page[pd_n] <= rd[35:12]; pd.v[pd_n] <= rd[0]; pd.t[pd_n] <= rd[4:3];
                if (rd[0] && (rd[63:36] != '0 || rd[8:5] != '0 || rd[2:1] != '0)) pd.bad <= 1'b1;        // ASSUMPTION A95
                pd_n <= pd_n + 2'd1;
                if (pd_n == 2'd3) begin st <= IDLE; pd.busy <= 1'b0; end
            end
            default: if (known || fault) st <= IDLE;
        endcase
        if (pd_v) begin pd.busy <= 1'b1; pd.bad <= 1'b0; pd_n <= '0; end
        // Nobody needs it any more
        if (!alive && st != IDLE) begin
            dead <= 1'b1;
            if (op != FLY || rv) begin st <= IDLE; op <= ASK; end
        end
        if (st == IDLE) dead <= 1'b0;
        if (!rst_n) begin st <= IDLE; op <= ASK; dead <= 1'b0; pd.busy <= 1'b0; end
    end
endmodule
