// Translation lookaside buffer: SETS sets of WAYS entries, PORTS lookups in
// the same clock. With LARGE it holds 4 MB pages, or 2 MB pages with PAE.
// An entry is {global, user, writable, dirty, frame}; the caller checks the
// permissions. ASSUMPTION P18: round-robin replacement.
module p6_tlb #(parameter int SETS = 16, parameter int WAYS = 4, parameter int PORTS = 1, parameter bit LARGE = 0) (
    input  logic                    clk, rst_n,
    input  logic                    pae,
    input  logic [PORTS-1:0][31:12] la,
    output logic [PORTS-1:0]        hit, us, rw, d,
    output logic [PORTS-1:0][35:12] pa,
    output logic [PORTS-1:0][4:3]   attr,
    input  logic [4:3]              fill_attr,
    input  logic                    fill,
    input  logic [31:12]            fill_la,
    input  logic [35:12]            fill_pa,
    input  logic                    fill_g, fill_us, fill_rw, fill_d,
    input  logic                    flush,       // all but global entries
    input  logic                    flush_all,
    input  logic                    inv,         // one page, global or not
    input  logic [31:12]            inv_la
);
    localparam int SW = SETS > 1 ? $clog2(SETS) : 1, WW = $clog2(WAYS);
    typedef struct packed {
        logic         g, us, rw, d;
        logic [4:3]   attr;
        logic [31:12] tag;
        logic [35:12] pa;
    } ent_t;
    ent_t            e [SETS][WAYS];
    logic [WAYS-1:0] v [SETS];
    logic [WW-1:0]   rr [SETS];

    function automatic logic [SW-1:0] set_of(input logic [31:12] a);
        if (SETS == 1) return '0;
        if (LARGE) return SW'(pae ? a >> 9 : a >> 10);
        return SW'(a);
    endfunction
    function automatic logic same(input logic [31:12] a, input logic [31:12] b);
        if (!LARGE) return a == b;
        return a[31:22] == b[31:22] && (!pae || a[21] == b[21]);
    endfunction

    always_comb for (int p = 0; p < PORTS; p++) begin
        logic [SW-1:0] s;
        s = set_of(la[p]);
        hit[p] = 0; us[p] = 0; rw[p] = 0; d[p] = 0; pa[p] = '0; attr[p] = 0;
        for (int w = 0; w < WAYS; w++) if (v[s][w] && same(e[s][w].tag, la[p])) begin
            hit[p] = 1; us[p] = e[s][w].us; rw[p] = e[s][w].rw; d[p] = e[s][w].d; pa[p] = e[s][w].pa; attr[p] = e[s][w].attr;
            // The part of the address inside a large page passes unchanged
            if (LARGE) begin
                pa[p][20:12] = la[p][20:12];
                if (!pae) pa[p][21] = la[p][21];
            end
        end
    end

    // The entry to fill: the one for this page, else a free one, else in turn
    logic [SW-1:0] fs;
    logic [WW-1:0] fw;
    always_comb begin
        logic found;
        fs = set_of(fill_la); fw = rr[fs]; found = 0;
        for (int w = WAYS - 1; w >= 0; w--) if (!v[fs][w]) fw = WW'(w);
        for (int w = 0; w < WAYS; w++) if (v[fs][w] && same(e[fs][w].tag, fill_la) && !found) begin fw = WW'(w); found = 1; end
    end

    always_ff @(posedge clk) begin
        if (fill) begin
            e[fs][fw] <= '{attr: fill_attr, g: fill_g, us: fill_us, rw: fill_rw, d: fill_d, tag: fill_la, pa: fill_pa};
            v[fs][fw] <= 1;
            if (fw == rr[fs] && &v[fs]) rr[fs] <= rr[fs] + 1'b1;
        end
        for (int s = 0; s < SETS; s++) for (int w = 0; w < WAYS; w++) begin
            if (flush && !e[s][w].g) v[s][w] <= 0;
            if (inv && set_of(inv_la) == SW'(s) && same(e[s][w].tag, inv_la)) v[s][w] <= 0;
        end
        if (flush_all || !rst_n) for (int s = 0; s < SETS; s++) begin v[s] <= '0; rr[s] <= '0; end
    end
endmodule
