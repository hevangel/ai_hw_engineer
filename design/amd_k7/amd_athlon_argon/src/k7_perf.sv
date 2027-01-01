// Performance counters (specification 8.17): four, each with a register that selects its event.
//
// Numbers and unit masks are those of OPT rev. D table 26. Numbers that are not in the list below count nothing. ASSUMPTION A115: what
// exactly counts as one event, where the table has only a name.
module k7_perf
    import k7_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        we,
    input  logic [31:0] a,
    input  logic [63:0] d,
    output logic [63:0] q,
    output logic        known,
    input  logic [1:0]  cpl,
    input  pm_core_t    c,
    input  pm_mem_t     m
);
    typedef struct packed {
        logic [7:0] mask;
        logic       inv, en, apic, pin, edge_, os, usr;
        logic [7:0] unit, event_;
    } sel_t;
    sel_t [3:0]        sel;
    logic [3:0][47:0]  ctr;
    logic [3:0]        was;                     // the condition one clock ago
    logic [3:0][3:0]   n, inc, inc_q;
    logic [3:0]        on;

    function automatic logic [3:0] two(logic [1:0] x);
        return 4'(x[0]) + 4'(x[1]);
    endfunction
    function automatic logic [3:0] three(logic [2:0] x);
        return 4'(x[0]) + 4'(x[1]) + 4'(x[2]);
    endfunction
    function automatic logic state(moesi_t s, logic [7:0] u);           // bits M, O, E, S, I
        unique case (s)
            L_M:     return u[4];
            L_O:     return u[3];
            L_E:     return u[2];
            L_S:     return u[1];
            default: return u[0];
        endcase
    endfunction
    // How often in this clock
    function automatic logic [3:0] count(logic [7:0] e, logic [7:0] u);
        unique case (e)
            8'h20:   return 4'(c.seg_v && u[c.seg] && c.seg < 3'd6);
            8'h21:   return 4'(c.smc);
            8'h40:   return two(m.ls.use_);
            8'h41:   return two(m.ms.miss);
            8'h42:   return 4'(m.l2.d_l2 && state(m.l2.st, u));
            8'h43:   return 4'(m.l2.d_sys && state(m.l2.st, u));
            8'h44:   return 4'(m.ms.out && state(m.ms.st, u));
            8'h45:   return 4'(m.ls.tlb2);
            8'h46:   return 4'(m.ls.walk);
            8'h47:   return two(m.ls.split);
            8'h64:   return 4'(m.dram);
            8'h73:   return 4'(m.ms.snoop && u[1]) + 4'(m.l2.snoop && u[2]);
            8'h74:   return 4'(c.ecc_sys && u[0]) + 4'(c.ecc_l2 && u[1]);
            8'h76:   return 4'(c.run);
            8'h79:   return 4'(m.l2.tag_r && u[0]) + 4'(m.l2.tag_w && u[1]) + 4'(m.l2.rd_code && u[2]) + 4'(m.l2.rd_load && u[3]) +
                            4'(m.l2.rd_store && u[4]) + 4'(m.l2.wr_sys && u[5]) + 4'(m.l2.wr_dc && u[6]);
            8'h7a:   return 4'(m.l2.wait_);
            8'h80:   return 4'(m.ft.use_);
            8'h81:   return 4'(m.ft.miss);
            8'h82:   return 4'(m.l2.i_l2);
            8'h83:   return 4'(m.l2.i_sys);
            8'h84:   return 4'(m.ft.tlb2);
            8'h85:   return 4'(m.ft.walk);
            8'h86:   return 4'(c.redo);
            8'h87:   return 4'(c.no_win);
            8'hc0:   return 4'(c.ret_n) + 4'(c.exc) + 4'(c.sync);
            8'hc1:   return three(c.ops);
            8'hc2:   return three(c.br) + 4'(c.exc);
            8'hc3:   return three(c.br & c.wrong);
            8'hc4:   return three(c.br & c.taken);
            8'hc5:   return three(c.br & c.taken & c.wrong);
            8'hc6:   return 4'(c.seg_v && c.seg == 3'd1);
            8'hcd:   return 4'(c.masked);
            8'hce:   return 4'(c.masked && c.intr);
            8'hcf:   return 4'(c.taken_intr);
            8'hd0:   return 4'(c.no_line);
            8'hd1:   return 4'(c.stall != '0);
            8'hd2:   return 4'(c.stall.lost);
            8'hd3:   return 4'(c.stall.ser);
            8'hd5:   return 4'(c.stall.icu);
            8'hd6:   return 4'(c.stall.sched);
            8'hd8:   return 4'(c.stall.ls);
            8'hd9:   return 4'(c.stall.quiet);
            8'hdc, 8'hdd, 8'hde, 8'hdf: return 4'(c.bp[e[1:0]]);
            default: return 4'd0;
        endcase
    endfunction
    always_comb
        for (int i = 0; i < 4; i++) begin
            n[i]  = count(sel[i].event_, sel[i].unit);
            on[i] = sel[i].mask == '0 ? n[i] != '0 : (8'(n[i]) >= sel[i].mask) != sel[i].inv;
            inc[i] = sel[i].edge_ ? 4'(on[i] && !was[i]) : sel[i].mask == '0 ? n[i] : 4'(on[i]);
            if (!sel[i].en || !(cpl == 2'd0 ? sel[i].os : sel[i].usr)) inc[i] = '0;
        end

    // ASSUMPTION A110: bits 63:48 of a counter are 0. ASSUMPTION A115: reserved bits of PerfEvtSel are ignored and read as 0
    always_comb begin
        known = a[31:3] == 29'(32'hc001_0000 >> 3);
        q = '0;
        if (known) q = a[2] ? 64'(ctr[a[1:0]]) : 64'({sel[a[1:0]].mask, sel[a[1:0]].inv, sel[a[1:0]].en, 1'b0, sel[a[1:0]][20:0]});
    end
    always_ff @(posedge clk) begin
        was <= on; inc_q <= inc;
        for (int i = 0; i < 4; i++) ctr[i] <= ctr[i] + 48'(inc_q[i]);
        if (we && known) begin
            if (a[2]) ctr[a[1:0]] <= d[47:0];
            else sel[a[1:0]] <= {d[31:22], d[20:0]};
        end
        if (!rst_n) begin sel <= '0; ctr <= '0; was <= '0; inc_q <= '0; end
    end
endmodule
