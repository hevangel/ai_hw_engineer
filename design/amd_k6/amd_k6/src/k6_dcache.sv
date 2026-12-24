// Data cache of the K6: 32 Kbytes, two ways of 256 sectors. A sector of 64 bytes
// has one tag and two lines, each with a MESI state. The least recently
// allocated sector is replaced (DS 8.6). One read and one write per clock.
module k6_dcache
    import k6_pkg::*;
(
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
    input  logic          clear
);
    mesi_t [1:0][255:0][1:0] st;
    logic [255:0]            old;          // way 1 was allocated first
    logic [17:0]             tag  [2][256];
    logic [255:0]            data [2][512];

    function automatic logic there(logic w, logic [26:0] a);
        return (st[w][a[8:1]][0] != INV || st[w][a[8:1]][1] != INV) && tag[w][a[8:1]] == a[26:9];
    endfunction

    logic lw, sw, tw, vw, mw, ml;
    logic [7:0] ms;
    always_comb begin
        lw      = there(1'b1, l_a[28:2]);
        l_hit   = (lw || there(1'b0, l_a[28:2])) && st[lw][l_a[10:3]][l_a[2]] != INV;
        l_data  = data[lw][l_a[10:2]][64 * l_a[1:0] +: 64];
        sw      = there(1'b1, s_a[28:2]);
        s_sect  = sw || there(1'b0, s_a[28:2]);
        s_state = s_sect ? st[sw][s_a[10:3]][s_a[2]] : INV;

    end
    assign tw     = there(1'b1, m_a);
    assign m_sect = tw || there(1'b0, m_a);
    always_comb begin
        vw      = st[0][m_a[8:1]] == {INV, INV} ? 1'b0 : st[1][m_a[8:1]] == {INV, INV} ? 1'b1 : old[m_a[8:1]];
        mw      = m_idx ? m_ix[9] : m_sect ? tw : vw;
        ms      = m_idx ? m_ix[8:1] : m_a[8:1];
        ml      = m_idx ? m_ix[0] : m_vic ? m_vl : m_a[0];
        m_state = m_sect || m_vic || m_idx ? st[mw][ms][ml] : INV;
        m_adr   = {tag[mw][ms], ms, ml};
        m_line  = data[mw][{ms, ml}];
    end

    always_ff @(posedge clk) begin
        if (s_we) begin
            for (int i = 0; i < 8; i++)
                if (s_be[i]) data[sw][s_a[10:2]][64 * s_a[1:0] + 8 * i +: 8] <= s_data[8 * i +: 8];
            st[sw][s_a[10:3]][s_a[2]] <= s_new;
        end
        if (m_set) st[mw][ms][ml] <= m_new;
        if (m_put) begin
            data[mw][m_a[8:0]] <= m_data;
            tag[mw][ms]        <= m_a[26:9];
            if (!m_sect) begin
                st[mw][ms][!m_a[0]] <= INV;
                old[ms]             <= !mw;
            end
            st[mw][ms][m_a[0]] <= m_new;
        end
        if (clear || !rst_n) st <= '0;
        if (!rst_n) old <= '0;
    end
endmodule
