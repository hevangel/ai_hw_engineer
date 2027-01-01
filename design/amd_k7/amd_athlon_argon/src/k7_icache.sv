// I-cache: 64 Kbytes with three predecode bits per byte. Port 0 looks up and reads 16 bytes, port 1 only looks up.
module k7_icache
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  logic [1:0][14:4]   at,
    input  page_t [1:0]        page,
    input  logic               use_,
    output logic [1:0]         hit,
    output logic               way, old_way,    // of port 0
    output logic [15:0][7:0]   b,
    output logic [15:0]        s, e, f,
    // Eight bytes, or only their predecode bits
    input  logic               we, we_b,
    input  logic [14:3]        wa,
    input  logic               ww,
    input  logic [63:0]        wd,
    input  logic [7:0]         ws, we_, wf,
    // The line `fill_at` becomes valid or invalid
    input  logic               fill, fill_v,
    input  logic [14:6]        fill_at,
    input  logic               fill_way,
    input  page_t              fill_page,
    input  logic               inv,
    input  pline_t             inv_line,
    input  logic               clear            // nothing is left
);
    logic [1:0] ways;
    assign way = ways[0];
    k7_tags #(.P(2)) u_tags (.clk, .rst_n, .set({at[1][14:6], at[0][14:6]}), .page, .use_({1'b0, use_}), .hit, .way(ways), .st(),
        .out(1'b0), .old_way, .old_page(), .old_st(), .snoop(inv_line), .found(), .found_set(), .fill, .fill_set(fill_at), .fill_way, .fill_page,
        .fill_st(fill_v ? L_S : L_I), .put('0), .put_st({L_I, L_I}), .drop(inv), .clear);
    for (genvar i = 0; i < 2; i++) begin : half
        logic [63:0] ram [2][2048];
        logic [23:0] pre [2][2048];
        assign b[8 * i +: 8] = ram[way][at[0]];
        assign {s[8 * i +: 8], e[8 * i +: 8], f[8 * i +: 8]} = pre[way][at[0]];
        always_ff @(posedge clk) begin
            if (we && wa[3] == 1'(i)) pre[ww][wa[14:4]] <= {ws, we_, wf};
            if (we && we_b && wa[3] == 1'(i)) ram[ww][wa[14:4]] <= wd;
        end
    end
endmodule
