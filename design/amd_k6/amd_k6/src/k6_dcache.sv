// Data cache of the K6: 32 Kbytes, two ways of 256 sectors. A sector of 64 bytes
// has one tag and two lines, each with a MESI state. The least recently
// allocated sector is replaced (DS 8.6). One read and one write per clock.
module k6_dcache
    import k6_pkg::*;
#(
    parameter int SETS = 256
) (
    input  logic          clk, rst_n,
    // Load unit
    input  logic [28:0]   l_a,             // physical address of a quadword
    output logic          l_hit,
    output logic [63:0]   l_data,
    // Second stage of store commitment
    input  logic [28:0]   s_a,
    output mesi_t         s_state,
    output logic          s_sect,          // its sector is there
    input  logic          s_we,
    input  logic [7:0]    s_be,
    input  logic [63:0]   s_data,
    input  mesi_t         s_new,
    // Memory control. It selects the line with its address, a line of the sector
    // that would be replaced for it, or a line by its number.
    input  logic [26:0]   m_a,
    input  logic          m_vic, m_idx,
    input  logic          m_vl,            // which line of that sector
    input  logic [9:0]    m_ix,            // way, set, line
    output mesi_t         m_state,
    output logic          m_sect,
    output logic [26:0]   m_adr,           // address of the selected line
    output logic [255:0]  m_line,
    input  logic          m_set, m_put,    // change its state; write the line with m_a
    input  mesi_t         m_new,
    input  logic [255:0]  m_data,
    input  logic          clear,
    // Self-test: data and tags are arrays 3 and 4
    input  bist_t         t,
    output logic [1:0]    t_bad
);
    localparam int S = $clog2(SETS);       // a line's address: tag, set, line of the sector
    mesi_t [1:0][SETS-1:0][1:0] st;
    logic [SETS-1:0]            old;       // way 1 was allocated first
    logic [25-S:0]              tag  [2][SETS];
    logic [255:0]               data [2][2 * SETS];

    function automatic logic there(logic w, logic [26:0] a);
        return (st[w][a[S:1]][0] != INV || st[w][a[S:1]][1] != INV) && tag[w][a[S:1]] == a[26:S+1];
    endfunction

    logic                t_w, t_tw;
    logic [S:0]          t_l;
    logic [S-1:0]        t_s;
    logic [255:0]        t_bg;
    logic [25-S:0]       t_tbg;
    assign {t_w, t_l}  = t.a[S+1:0];
    assign {t_tw, t_s} = t.a[S:0];
    assign t_bg  = {128{t.bg, 1'b0}};
    assign t_tbg = (26-S)'({16{t.bg, 1'b0}});
    assign t_bad = {tag[t_tw][t_s] != (t_tbg ^ {(26-S){t.old}}), data[t_w][t_l] != (t_bg ^ {256{t.old}})} & {t.sel[4], t.sel[3]};

    logic lw, sw, tw, vw, mw, ml;
    logic [S-1:0] ms;
    always_comb begin
        lw      = there(1'b1, l_a[28:2]);
        l_hit   = (lw || there(1'b0, l_a[28:2])) && st[lw][l_a[S+2:3]][l_a[2]] != INV;
        l_data  = data[lw][l_a[S+2:2]][64 * l_a[1:0] +: 64];
        sw      = there(1'b1, s_a[28:2]);
        s_sect  = sw || there(1'b0, s_a[28:2]);
        s_state = s_sect ? st[sw][s_a[S+2:3]][s_a[2]] : INV;

    end
    assign tw     = there(1'b1, m_a);
    assign m_sect = tw || there(1'b0, m_a);
    always_comb begin
        vw      = st[0][m_a[S:1]] == {INV, INV} ? 1'b0 : st[1][m_a[S:1]] == {INV, INV} ? 1'b1 : old[m_a[S:1]];
        mw      = m_idx ? m_ix[S+1] : m_sect ? tw : vw;
        ms      = m_idx ? m_ix[S:1] : m_a[S:1];
        ml      = m_idx ? m_ix[0] : m_vic ? m_vl : m_a[0];
        m_state = m_sect || m_vic || m_idx ? st[mw][ms][ml] : INV;
        m_adr   = {tag[mw][ms], ms, ml};
        m_line  = data[mw][{ms, ml}];
    end

    logic ms_l;                            // the line whose state changes
    assign ms_l = m_put ? m_a[0] : ml;

    always_ff @(posedge clk) begin
        if (t.we) begin
            if (t.sel[3]) data[t_w][t_l] <= t_bg ^ {256{t.nw}};
            if (t.sel[4]) tag[t_tw][t_s] <= t_tbg ^ {(26-S){t.nw}};
        end
        if (s_we) begin
            for (int i = 0; i < 8; i++)
                if (s_be[i]) data[sw][s_a[S+2:2]][64 * s_a[1:0] + 8 * i +: 8] <= s_data[8 * i +: 8];
        end
        if (m_put) begin
            data[mw][m_a[S:0]] <= m_data;
            tag[mw][ms]        <= m_a[26:S+1];
        end
        for (int s = 0; s < SETS; s++) begin
            if (m_put && !m_sect && ms == S'(s)) old[s] <= !mw;
            for (int w = 0; w < 2; w++) begin
                if (s_we && s_a[S+2:3] == S'(s) && sw == (w != 0)) st[w][s][s_a[2]] <= s_new;
                if ((m_set || m_put) && ms == S'(s) && mw == (w != 0)) begin
                    st[w][s][ms_l] <= m_new;
                    if (m_put && !m_sect) st[w][s][!ms_l] <= INV;
                end
                if (clear || !rst_n) st[w][s] <= {INV, INV};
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
    // Any one line: its sector is in one way at most, whatever the memory control does, and
    // it has the state written last since it came in; none if it went with its sector
    // Any constant: what an input happens to be during reset
    logic [26:0] f_a;
    always_ff @(posedge clk) if (!rst_n) f_a <= m_a;
    always_comb begin
        assume (!s_we || s_state != INV);
        assume (!(s_we && (m_put || clear)));      // if both set a state, that of m_set stays
        assume (!m_put || (!m_idx && m_new != INV));
        assume (!m_set || m_new == INV || m_state != INV);
    end
    mesi_t f_st;
    always_ff @(posedge clk) begin
        if (s_we && s_a[28:2] == f_a) f_st <= s_new;
        if (m_set && !m_put && m_state != INV && m_adr == f_a) f_st <= m_new;
        if (m_put && !m_sect && m_a[26:1] == f_a[26:1]) f_st <= INV;
        if (m_put && m_a == f_a) f_st <= m_new;
        if (clear || !rst_n) f_st <= INV;
    end
    always_comb if (past) begin
        assert (!(there(1'b0, f_a) && there(1'b1, f_a)));
        for (int w = 0; w < 2; w++) if (there(w != 0, f_a) && st[w][f_a[S:1]][f_a[0]] != INV) assert (st[w][f_a[S:1]][f_a[0]] == f_st);
    end
    (* keep *) logic cov;
    assign cov = past && there(1'b0, f_a) && there(1'b1, {f_a[26:S+2], !f_a[S+1], f_a[S:0]}) && m_put && !m_sect;
`endif
endmodule
