// Code cache of the K6: 32 Kbytes, two ways of 256 sectors. A sector of 64 bytes
// has one tag and two lines, each valid or not. The predecode bits lie beside
// the bytes (DS 8.2). The least recently used sector is replaced.
module k6_icache
    import k6_pkg::*;
#(
    parameter int SETS = 256
) (
    input  logic              clk, rst_n,
    // Fetch
    input  logic [26:0]       f_a,            // physical address of a line
    input  logic              f_use,
    output logic              f_hit,
    output logic [31:0][7:0]  f_data,
    output pre_t [31:0]       f_pre,
    // Memory control
    input  logic [26:0]       m_a,
    output logic              m_hit, m_sect,  // the line; the sector
    input  logic              m_inv, m_put,   // drop the line; write it
    input  logic [31:0][7:0]  m_data,
    input  pre_t [31:0]       m_pre,
    input  logic              clear,
    // Self-test: data, tags and predecode bits are arrays 0 to 2
    input  bist_t             t,
    output logic [2:0]        t_bad
);
    localparam int S = $clog2(SETS);          // a line's address: tag, set, line of the sector
    logic [1:0][SETS-1:0][1:0] v;
    logic [SETS-1:0]          old;            // way 1 is the least recently used
    logic [25-S:0]            tag  [2][SETS];
    logic [31:0][7:0]         data [2][2 * SETS];
    pre_t [31:0]              pre  [2][2 * SETS];

    // Way and line, way and set
    logic                t_w, t_tw;
    logic [S:0]          t_l;
    logic [S-1:0]        t_s;
    logic [255:0]        t_bg;
    logic [159:0]        t_pbg;
    logic [25-S:0]       t_tbg;
    assign {t_w, t_l}  = t.a[S+1:0];
    assign {t_tw, t_s} = t.a[S:0];
    assign t_bg  = {128{t.bg, 1'b0}};
    assign t_pbg = {80{t.bg, 1'b0}};
    assign t_tbg = (26-S)'({16{t.bg, 1'b0}});
    assign t_bad = {pre[t_w][t_l] != (t_pbg ^ {160{t.old}}), tag[t_tw][t_s] != (t_tbg ^ {(26-S){t.old}}),
                    data[t_w][t_l] != (t_bg ^ {256{t.old}})} & t.sel[2:0];

    logic [S-1:0] fs, ms;
    logic [1:0] ft, mt;
    logic       fw, mw;
    assign fs = f_a[S:1];
    assign ms = m_a[S:1];
    always_comb begin
        for (int w = 0; w < 2; w++) begin
            ft[w] = v[w][fs] != 2'b00 && tag[w][fs] == f_a[26:S+1];
            mt[w] = v[w][ms] != 2'b00 && tag[w][ms] == m_a[26:S+1];
        end
        fw     = ft[1];
        f_hit  = ft != 2'b00 && v[fw][fs][f_a[0]];
        f_data = data[fw][f_a[S:0]];
        f_pre  = pre[fw][f_a[S:0]];
        m_sect = mt != 2'b00;
        mw     = mt[1];
        m_hit  = m_sect && v[mw][ms][m_a[0]];
        if (!m_sect) mw = v[0][ms] == 2'b00 ? 1'b0 : v[1][ms] == 2'b00 ? 1'b1 : old[ms];
    end

    always_ff @(posedge clk) begin
        if (t.we) begin
            if (t.sel[0]) data[t_w][t_l] <= t_bg ^ {256{t.nw}};
            if (t.sel[1]) tag[t_tw][t_s] <= t_tbg ^ {(26-S){t.nw}};
            if (t.sel[2]) pre[t_w][t_l]  <= t_pbg ^ {160{t.nw}};
        end
        if (m_put) begin
            tag[mw][ms]        <= m_a[26:S+1];
            data[mw][m_a[S:0]] <= m_data;
            pre[mw][m_a[S:0]]  <= m_pre;
        end
        for (int s = 0; s < SETS; s++) begin
            if (f_use && f_hit && fs == S'(s)) old[s] <= !fw;
            if (m_put && ms == S'(s)) old[s] <= !mw;
            for (int w = 0; w < 2; w++) begin
                if (((m_inv && m_hit) || m_put) && ms == S'(s) && mw == (w != 0)) begin
                    v[w][s][m_a[0]] <= m_put;
                    if (m_put && !m_sect) v[w][s][!m_a[0]] <= 1'b0;
                end
                if (clear || !rst_n) v[w][s] <= 2'b00;
            end
        end
        if (!rst_n) old <= '0;
    end
`ifdef FORMAL
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    always_comb assume (t.sel == '0);
    // Any one line: its sector is in one way at most, and it is valid only if it was put
    // there since its sector came in, and not dropped since
    // Any constant: what an input happens to be during reset
    logic [26:0] f_x;
    always_ff @(posedge clk) if (!rst_n) f_x <= m_a;
    logic [1:0] f_in;
    always_comb for (int w = 0; w < 2; w++) f_in[w] = v[w][f_x[S:1]] != 2'b00 && tag[w][f_x[S:1]] == f_x[26:S+1];
    logic f_ok;
    always_ff @(posedge clk) begin
        if (m_inv && m_a == f_x) f_ok <= 1'b0;
        if (m_put && !m_sect && m_a[26:1] == f_x[26:1]) f_ok <= 1'b0;
        if (m_put && m_a == f_x) f_ok <= 1'b1;
        if (clear || !rst_n) f_ok <= 1'b0;
    end
    always_comb if (past) begin
        assert (f_in != 2'b11);
        for (int w = 0; w < 2; w++) if (f_in[w] && v[w][f_x[S:1]][f_x[0]]) assert (f_ok);
    end
    (* keep *) logic cov;
    assign cov = past && f_in == 2'b10;
`endif
endmodule
