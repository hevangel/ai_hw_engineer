// Branch target cache of the K6 (DS 2.7, US 5,926,642): 16 entries with up to 16
// bytes of code at the target of a branch, with their predecode bits, so that a
// branch that is predicted as taken costs no clock. Direct mapped by the address
// of the branch. It is emptied at the slightest doubt about its contents.
module k6_btc
    import k6_pkg::*;
#(
    parameter int E = 16                      // entries
) (
    input  logic             clk, rst_n,
    input  logic             clear,
    // Look-up for the branch in the decoder
    input  logic [31:0]      br_a, target_a,  // linear: behind the branch, and its target
    input  logic             st_v,            // a store commits,
    input  logic [14:0]      st_addr,         // to bits 19:5 of this address
    output logic             hit,
    output logic [4:0]       len,
    output logic [15:0][7:0] data,            // byte i holds an address of i modulo 16
    output pre_t [15:0]      pre,
    output logic [14:0]      sa,              // physical address bits 19:5 of the bytes
    // Filling: the first bytes that are fetched at a target that was not here
    input  logic             fill,
    input  logic [31:0]      fill_br, fill_target,
    input  logic [4:0]       fill_len,
    input  logic [15:0][7:0] fill_data,
    input  pre_t [15:0]      fill_pre,
    input  logic [14:0]      fill_sa,
    input  logic             drop_v,          // a store is on its way to this line
    input  logic [14:0]      drop_sa
);
    localparam int I = $clog2(E);
    logic [E-1:0]      v;
    logic [31:0]       tag [E], tgt [E];
    logic [4:0]        n [E];
    logic [15:0][7:0]  d [E];
    pre_t [15:0]       p [E];
    logic [14:0]       s [E];

    logic [I-1:0] at, to;
    assign at = br_a[I:1];
    assign to = fill_br[I:1];
    // ASSUMPTION A107: nor is an entry used in the clock in which a store to its code commits
    assign hit  = v[at] && tag[at] == br_a && tgt[at] == target_a && !(st_v && s[at] == st_addr) && !(drop_v && s[at] == drop_sa) && !clear;
    assign len  = n[at];
    assign data = d[at];
    assign pre  = p[at];
    assign sa   = s[at];

    always_ff @(posedge clk) begin
        if (fill) begin
            v[to]   <= !(st_v && fill_sa == st_addr) && !(drop_v && fill_sa == drop_sa);
            tag[to] <= fill_br;
            tgt[to] <= fill_target;
            n[to]   <= fill_len;
            d[to]   <= fill_data;
            p[to]   <= fill_pre;
            s[to]   <= fill_sa;
        end
        for (int i = 0; i < E; i++) if ((st_v && s[i] == st_addr) || (drop_v && s[i] == drop_sa)) v[i] <= 1'b0;
        if (clear || !rst_n) v <= '0;
    end
`ifdef FORMAL
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    // Any one branch: a hit gives what was filled for it last, if neither a clear nor a
    // store to its code has come since
    // Any constant: what an input happens to be during reset
    logic [31:0] f_br;
    always_ff @(posedge clk) if (!rst_n) f_br <= br_a;
    logic             f_ok;
    logic [31:0]      f_target;
    logic [4:0]       f_len;
    logic [15:0][7:0] f_data;
    logic [14:0]      f_sa;
    always_ff @(posedge clk) begin
        if (f_ok && ((st_v && st_addr == f_sa) || (drop_v && drop_sa == f_sa))) f_ok <= 1'b0;
        if (fill && fill_br[I:1] == f_br[I:1]) begin
            f_ok <= fill_br == f_br && !(st_v && st_addr == fill_sa) && !(drop_v && drop_sa == fill_sa);
            {f_target, f_len, f_data, f_sa} <= {fill_target, fill_len, fill_data, fill_sa};
        end
        if (clear || !rst_n) f_ok <= 1'b0;
    end
    always_comb if (past && hit && br_a == f_br) begin
        assert (f_ok && !clear);
        assert (target_a == f_target && len == f_len && data == f_data && sa == f_sa);
        assert (!(st_v && st_addr == sa) && !(drop_v && drop_sa == sa));
    end
    // The entry of that branch is the record
    always_comb if (past && v[f_br[I:1]] && tag[f_br[I:1]] == f_br)
        assert (f_ok && tgt[f_br[I:1]] == f_target && n[f_br[I:1]] == f_len && d[f_br[I:1]] == f_data && s[f_br[I:1]] == f_sa);
    (* keep *) logic cov;
    assign cov = past && hit && br_a == f_br;
`endif
endmodule
