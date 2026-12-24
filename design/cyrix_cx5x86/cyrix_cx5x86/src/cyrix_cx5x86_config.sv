// Cyrix 5x86 configuration registers behind ports 22h/23h (BIOS Writer's
// Guide 94246-00, October 1995, Tables 2-1 and 4-1 to 4-8).
module cyrix_cx5x86_config #(
    parameter logic [7:0] STEPPING = 8'h10,      // DIR1
    // Reset values. The silicon clears these; a test can stand in for the BIOS.
    parameter logic [7:0] PCR0_RESET = 8'h00,
    parameter logic [7:0] CCR2_RESET = 8'h00,
    parameter logic [7:0] CCR4_RESET = 8'h05     // IORT resets to 32 clocks
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clkmul,        // CLKMUL pin: 0 = 2x, 1 = 3x
    // One pulse per accepted byte-wide I/O transaction.
    input  logic        access,
    input  logic        we,
    input  logic [15:0] port,
    input  logic [7:0]  wdata,
    output logic        internal,      // this access stays on the chip
    output logic [7:0]  rdata,

    output logic [7:0]  dir0,
    output logic        return_stack_en,   // PCR0.RSTK_EN
    output logic        btb_en,            // PCR0.BTB_EN
    output logic        loop_en,           // PCR0.LOOP_EN
    output logic        serialize,         // PCR0.LSSER
    output logic        cpuid_en,      // CCR4.CPUIDEN
    output logic        use_wbak,      // CCR2.USE_WBAK
    output logic        lock_nw,       // CCR2.LOCK_NW
    output logic        wt1            // CCR2.WT1
);
    logic [7:0] index;
    logic       armed;                 // a port 22h write selected an on-chip index
    logic [7:0] pcr0, ccr1, ccr2, ccr3, ccr4, pmr, smar0, smar1, smar2;
    logic       mapen;

    assign mapen = ccr3[7:4] == 4'h1;
    // DIR0: 29h for 2x, 2Dh for 3x (Table 3-1).
    assign dir0 = clkmul ? 8'h2D : 8'h29;

    // Indexes C0h-CFh and FEh-FFh are always on chip; MAPEN=1 adds the rest.
    function automatic logic on_chip(input logic [7:0] i, input logic all);
        on_chip = all || i[7:4] == 4'hC || i == 8'hFE || i == 8'hFF;
    endfunction

    // ASSUMPTION C1: only the next port 23h access is claimed; other I/O in
    // between does not disarm the selection.
    assign internal = (port == 16'h0022 && we && on_chip(wdata, mapen)) ||
                      (port == 16'h0023 && armed);

    // ASSUMPTION C2: reserved indexes and bits read zero and ignore writes.
    always_comb begin
        case (index)
            8'h20: rdata = pcr0;
            8'hC1: rdata = ccr1;
            8'hC2: rdata = ccr2;
            8'hC3: rdata = ccr3;
            8'hCD: rdata = smar0;
            8'hCE: rdata = smar1;
            8'hCF: rdata = smar2;
            8'hE8: rdata = ccr4;
            8'hF0: rdata = pmr;
            8'hFE: rdata = dir0;
            8'hFF: rdata = STEPPING;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            index <= 8'h00;
            armed <= 1'b0;
            {ccr1, ccr3, smar0, smar1, smar2} <= '0;
            pcr0 <= PCR0_RESET;
            ccr2 <= CCR2_RESET;
            ccr4 <= CCR4_RESET;
            pmr <= clkmul ? 8'h03 : 8'h01;     // CLK(1-0) follows CLKMUL
        end else if (access) begin
            if (port == 16'h0022 && we) begin
                index <= wdata;
                armed <= on_chip(wdata, mapen);
            end else if (port == 16'h0023) begin
                armed <= 1'b0;
                if (armed && we) begin
                    // SMI_LOCK freezes USE_SMI, SMAC, MMAC, NMI_EN, SMM_MODE
                    // and SMAR until RESET (Table 4-4).
                    case (index)
                        8'h20: pcr0 <= wdata & 8'h87;
                        8'hC1: if (!ccr3[0]) ccr1 <= wdata & 8'h0E;
                        8'hC2: ccr2 <= wdata & 8'hDE;
                        8'hC3: ccr3 <= ccr3[0] ? {wdata[7:4], ccr3[3], wdata[2], ccr3[1:0]}
                                               : wdata;
                        8'hCD: if (!ccr3[0]) smar0 <= wdata;
                        8'hCE: if (!ccr3[0]) smar1 <= wdata;
                        8'hCF: if (!ccr3[0]) smar2 <= wdata;
                        8'hE8: ccr4 <= wdata & 8'h9F;
                        // ASSUMPTION C3: PMR stores CLK(1-0); the model has no
                        // clock generator, so it changes nothing.
                        8'hF0: pmr <= wdata & 8'h07;
                        default: ;
                    endcase
                end
            end
        end
    end

    assign return_stack_en = pcr0[0];
    assign btb_en = pcr0[1];
    assign loop_en = pcr0[2];
    assign serialize = pcr0[7];
    assign cpuid_en = ccr4[7];
    assign use_wbak = ccr2[1];
    assign lock_nw  = ccr2[2];
    assign wt1      = ccr2[4];
endmodule
