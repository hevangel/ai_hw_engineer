// Special registers: segments, control and debug registers, descriptor tables (specification 8.6). Written when a MacroOp retires.
module k7_sreg
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  sreg_t        init,                  // after reset
    input  logic [5:0]   ri,
    output logic [31:0]  rd,
    input  logic         we,
    input  logic [5:0]   wi,
    input  logic [31:0]  wd,
    input  logic         xc_v,                  // an exception begins: CR2
    input  exc_t         xc,
    input  pf_t          xc_pf,
    output sreg_t        s,
    output logic         tlb_flush, tlb_flush_all, tlb_inv,
    output logic [31:12] tlb_lin
);
    // Bits of CR0 that exist; ET is always 1. ASSUMPTION A74: writes of others are ignored outside of protected mode
    localparam logic [31:0] CR0_BITS = 32'he005_002f, CR4_BITS = 32'h0000_01ff;

    always_comb begin
        rd = '0;
        unique case (ri[5:3])
            3'd0: rd = s.base[ri[2:0]];
            3'd1: rd = s.limit[ri[2:0]];
            3'd2: rd = 32'(s.attr[ri[2:0]]);
            3'd3: unique case (ri[2:0])
                3'd0:    rd = s.cr0;
                3'd2:    rd = s.cr2;
                3'd3:    rd = s.cr3;
                3'd4:    rd = s.cr4;
                default: rd = '0;
            endcase
            3'd4: unique case (ri[2:0])
                3'd0:    rd = s.gdt_base;
                3'd1:    rd = 32'(s.gdt_limit);
                3'd2:    rd = s.idt_base;
                3'd3:    rd = 32'(s.idt_limit);
                default: rd = '0;
            endcase
            3'd5: rd = s.dr[ri[2:0]];
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        tlb_flush <= 1'b0; tlb_flush_all <= 1'b0; tlb_inv <= 1'b0;
        if (we) begin
            unique case (wi) inside
                [S_BASE:S_BASE + 6'd7]: s.base[wi[2:0]]  <= wd;
                [S_LIM:S_LIM + 6'd7]:   s.limit[wi[2:0]] <= wd;
                [S_ATTR:S_ATTR + 6'd7]: s.attr[wi[2:0]]  <= wd[15:0];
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
                S_INVLPG: begin tlb_inv <= 1'b1; tlb_lin <= wd[31:12]; end
                S_GDTB: s.gdt_base  <= wd;
                S_GDTL: s.gdt_limit <= wd[15:0];
                S_IDTB: s.idt_base  <= wd;
                S_IDTL: s.idt_limit <= wd[15:0];
                [S_DR0:S_DR0 + 6'd7]:                                           // some bits of DR6 and DR7 are fixed
                    s.dr[wi[2:0]] <= wi[2:0] == 3'd6 ? wd & 32'h0000_e00f | 32'hffff_0ff0 : wi[2:0] == 3'd7 ? wd & 32'hffff_23ff | 32'h0000_0400 : wd;
                default: ;
            endcase
        end
        if (xc_v && xc inside {X_PAGE, X_DPAGE}) s.cr2 <= xc_pf.cr2;
        s.base[6] <= '0; s.limit[6] <= '1;
        if (!rst_n) s <= init;
    end
endmodule
