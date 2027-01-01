// Special registers: segments, control and debug registers, descriptor tables, system calls (specification 8.6, 8.10). Written when
// a MacroOp retires.
module k7_sreg
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  sreg_t        init,                  // after reset
    input  logic         vm,                    // EFLAGS.VM
    input  sr_t          ri,
    output logic [31:0]  rd,
    input  logic         we,
    input  sr_t          wi,
    input  logic [31:0]  wd,
    input  logic         xc_v,                  // an exception begins: CR2
    input  exc_t         xc,
    input  pf_t          xc_pf,
    input  logic [15:0]  db,                    // for DR6, with X_DB
    output logic         tbit,                  // a new task with bit T
    output sreg_t        s,
    output logic         tlb_flush, tlb_flush_all, tlb_inv,
    output logic [31:12] tlb_lin,
    // The page walker reads the PDPTEs
    output logic         pd_v,
    output logic [31:3]  pd_a,                  // with PCD and PWT, as in CR3
    input  pdpt_t        pd
);
    // Bits of CR0 that exist; ET is always 1. ASSUMPTION A74: writes of others are ignored
    localparam logic [31:0] CR0_BITS = 32'he005_002f, CR4_BITS = 32'h0000_01ff;

    logic [2:0] r, w;
    assign r = ri[2:0];
    assign w = wi[2:0];
    assign tbit = we && wi == S_TASK && wd[0];
    always_comb begin
        rd = '0;
        unique case (ri) inside
            [S_BASE:S_BASE + 7'd7]: rd = s.base[r];
            [S_LIM:S_LIM + 7'd7]:   rd = s.limit[r];
            [S_ATTR:S_ATTR + 7'd7]: rd = 32'(s.attr[r]);
            [S_SEL:S_SEL + 7'd7]:   rd = 32'(s.sel[r]);
            S_CR0:    rd = s.cr0;
            S_CR2:    rd = s.cr2;
            S_CR3:    rd = s.cr3;
            S_CR4:    rd = s.cr4;
            S_CPL:    rd = 32'(s.cpl);
            S_GDTB:   rd = s.gdt_base;
            S_GDTL:   rd = 32'(s.gdt_limit);
            S_IDTB:   rd = s.idt_base;
            S_IDTL:   rd = 32'(s.idt_limit);
            S_PDPT:   rd = {30'd0, pd.bad, pd.busy || pd_v};
            [S_DR0:S_DR0 + 7'd7]: rd = s.dr[r];
            S_EFER:   rd = 32'(s.sce);
            S_STARL:  rd = s.star[31:0];
            S_STARH:  rd = s.star[63:32];
            S_SYSCS:  rd = 32'(s.syscs);
            S_SYSESP: rd = s.sysesp;
            S_SYSEIP: rd = s.syseip;
            S_LDLO:   rd = {s.base[6][15:0], s.attr[6][15] ? s.limit[6][27:12] : s.limit[6][15:0]};
            S_LDHI:   rd = {s.base[6][31:24], s.attr[6][15:12], s.attr[6][15] ? s.limit[6][31:28] : s.limit[6][19:16], s.attr[6][7:0], s.base[6][23:16]};
            [S_MATTR:S_MATTR + 7'd7]: rd = {20'd0, s.attr[r][15:14], 2'd0, s.attr[r][7:0]};
            [S_MLIM:S_MLIM + 7'd7]:   rd = s.attr[r][15] ? s.limit[r] >> 12 : s.limit[r];
            default:  rd = '0;
        endcase
    end

    // Paging with PAE goes on or begins: the entries that were read before count from now on (ASSUMPTION A95)
    logic pae;
    assign pae = we && ((wi == S_CR0 && wd[31] && s.cr4[5]) || (wi == S_CR3 && s.cr0[31] && s.cr4[5]) || (wi == S_CR4 && s.cr0[31] && wd[5]));

    always_ff @(posedge clk) begin
        tlb_flush <= 1'b0; tlb_flush_all <= 1'b0; tlb_inv <= 1'b0; pd_v <= 1'b0;
        if (we) begin
            unique case (wi) inside
                S_HLO:  s.hlo  <= wd;
                S_HSEL: s.hsel <= wd[15:0];
                [S_SEG:S_SEG + 7'd7]: begin
                    s.base[w] <= desc_base(wd, s.hlo); s.limit[w] <= desc_limit(wd, s.hlo); s.attr[w] <= wd[23:8]; s.sel[w] <= s.hsel;
                    if (w == 3'd1) s.cpl <= s.hsel[1:0];
                end
                // ASSUMPTION A78: real mode keeps limit and attributes, but CS can be written
                [S_RSEG:S_RSEG + 7'd7]: begin
                    s.base[w] <= {12'd0, wd[15:0], 4'd0}; s.sel[w] <= wd[15:0];
                    if (vm) begin s.limit[w] <= 32'h0000_ffff; s.attr[w] <= 16'h00f3; end
                    else if (w == 3'd1) s.attr[1][7:0] <= 8'h93;
                    if (w == 3'd1) s.cpl <= {2{vm}};
                end
                // ASSUMPTION A79. LDTR: no selector is inside
                [S_UNU:S_UNU + 7'd7]: begin
                    s.sel[w] <= wd[15:0]; s.attr[w][7] <= 1'b0;
                    if (w == 3'd6) s.limit[6] <= '0;
                end
                [S_SEL:S_SEL + 7'd7]: s.sel[w] <= wd[15:0];                     // SYSRET: the rest of SS stays
                S_STK: begin s.stk_base <= desc_base(wd, s.hlo); s.stk_limit <= desc_limit(wd, s.hlo); s.stk_attr <= wd[23:8]; s.stk_sel <= s.hsel; end
                S_SSTK: begin s.base[2] <= s.stk_base; s.limit[2] <= s.stk_limit; s.attr[2] <= s.stk_attr; s.sel[2] <= s.stk_sel; end
                // Not usable, or not conforming code and of a level inside the new one. ASSUMPTION A86
                S_DROP: for (int i = 0; i < 6; i++) if (i != 1 && i != 2 && (!s.attr[i][7] || (s.attr[i][3:2] != 2'b11 && s.attr[i][6:5] < s.cpl))) begin
                    s.sel[i] <= '0; s.attr[i][7] <= 1'b0;
                end
                S_CPL: s.cpl <= wd[1:0];
                S_CR0: begin
                    s.cr0 <= wd & CR0_BITS | 32'h10;
                    tlb_flush_all <= ((s.cr0 ^ wd) & 32'h8001_0001) != '0;      // PG, WP, PE
                end
                S_CR2: s.cr2 <= wd;
                S_CR3: begin s.cr3 <= wd; tlb_flush <= 1'b1; end
                S_CR4: begin
                    s.cr4 <= wd & CR4_BITS;
                    tlb_flush_all <= ((s.cr4 ^ wd) & 32'h0000_00b0) != '0;      // PSE, PAE, PGE
                end
                S_PDPT: begin pd_v <= 1'b1; pd_a <= wd[31:3]; end
                S_INVLPG: begin tlb_inv <= 1'b1; tlb_lin <= wd[31:12]; end
                S_GDTB: s.gdt_base  <= wd;
                S_GDTL: s.gdt_limit <= wd[15:0];
                S_IDTB: s.idt_base  <= wd;
                S_IDTL: s.idt_limit <= wd[15:0];
                [S_DR0:S_DR0 + 7'd7]:                                           // some bits of DR6 and DR7 are fixed
                    s.dr[w] <= w == 3'd6 ? wd & 32'h0000_e00f | 32'hffff_0ff0 : w == 3'd7 ? wd & 32'hffff_23ff | 32'h0000_0400 : wd;
                S_EFER:   s.sce         <= wd[0];
                S_STARL:  s.star[31:0]  <= wd;
                S_STARH:  s.star[63:32] <= wd;
                S_SYSCS:  s.syscs       <= wd[15:0];
                S_SYSESP: s.sysesp      <= wd;
                S_SYSEIP: s.syseip      <= wd;
                [S_BASE:S_BASE + 7'd7]:   s.base[w] <= wd;
                [S_MATTR:S_MATTR + 7'd7]: s.attr[w] <= {wd[11:10], 6'd0, wd[7:0]};
                [S_MLIM:S_MLIM + 7'd7]:   s.limit[w] <= s.attr[w][15] ? {wd[19:0], 12'hfff} : wd;
                S_SMM: if (wd[0]) begin                                         // flat segments of 4 Gbytes, 16 bits
                    for (int i = 0; i < 6; i++) begin s.base[i] <= '0; s.limit[i] <= '1; s.attr[i] <= 16'h8093; s.sel[i] <= '0; end
                    {s.cr0[31], s.cr0[3:2], s.cr0[0]} <= '0; s.cr4 <= '0; s.cpl <= 2'd0; s.dr[7] <= 32'h0000_0400;
                end
                S_TASK: {s.dr[7][8], s.dr[7][6], s.dr[7][4], s.dr[7][2], s.dr[7][0]} <= '0;
                S_INIT: begin                                                   // ASSUMPTION A103
                    s <= sreg_reset();
                    s.cr0[30:29] <= s.cr0[30:29];
                    {s.sce, s.star, s.syscs, s.sysesp, s.syseip} <= {s.sce, s.star, s.syscs, s.sysesp, s.syseip};
                    tlb_flush_all <= 1'b1;
                end
                default: ;
            endcase
        end
        if (pae) {s.pdpte, s.pdpte_v, s.pdpte_t} <= {pd.page, pd.v, pd.t};
        if (xc_v && xc inside {X_PAGE, X_DPAGE}) s.cr2 <= xc_pf.cr2;
        if (xc_v && xc inside {X_DB, X_GD}) begin
            s.dr[6][15:0] <= s.dr[6][15:0] | (xc == X_GD ? 16'h2000 : db);
            s.dr[7][13] <= 1'b0;
        end
        if (!rst_n) begin s <= init; pd_v <= 1'b0; end
    end
endmodule
