// Code cache of the K6: 32 Kbytes, two ways of 256 sectors. A sector of 64 bytes
// has one tag and two lines, each valid or not. The predecode bits lie beside
// the bytes (DS 8.2). The least recently used sector is replaced.
module k6_icache
    import k6_pkg::*;
(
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
    input  logic              clear
);
    logic [1:0][255:0][1:0]   v;
    logic [255:0]             old;            // way 1 is the least recently used
    logic [17:0]              tag  [2][256];
    logic [31:0][7:0]         data [2][512];
    pre_t [31:0]              pre  [2][512];

    logic [7:0] fs, ms;
    logic [1:0] ft, mt;
    logic       fw, mw;
    assign fs = f_a[8:1];
    assign ms = m_a[8:1];
    always_comb begin
        for (int w = 0; w < 2; w++) begin
            ft[w] = v[w][fs] != 2'b00 && tag[w][fs] == f_a[26:9];
            mt[w] = v[w][ms] != 2'b00 && tag[w][ms] == m_a[26:9];
        end
        fw     = ft[1];
        f_hit  = ft != 2'b00 && v[fw][fs][f_a[0]];
        f_data = data[fw][f_a[8:0]];
        f_pre  = pre[fw][f_a[8:0]];
        m_sect = mt != 2'b00;
        mw     = mt[1];
        m_hit  = m_sect && v[mw][ms][m_a[0]];
        if (!m_sect) mw = v[0][ms] == 2'b00 ? 1'b0 : v[1][ms] == 2'b00 ? 1'b1 : old[ms];
    end

    always_ff @(posedge clk) begin
        if (f_use && f_hit) old[fs] <= !fw;
        if (m_inv && m_hit) v[mw][ms][m_a[0]] <= 1'b0;
        if (m_put) begin
            if (!m_sect) v[mw][ms][!m_a[0]] <= 1'b0;
            v[mw][ms][m_a[0]] <= 1'b1;
            tag[mw][ms]        <= m_a[26:9];
            data[mw][m_a[8:0]] <= m_data;
            pre[mw][m_a[8:0]]  <= m_pre;
            old[ms]            <= !mw;
        end
        if (clear || !rst_n) v <= '0;
        if (!rst_n) old <= '0;
    end
endmodule
