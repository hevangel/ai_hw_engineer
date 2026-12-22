// Cyrix on-chip configuration registers reached through ports 22h/23h.
// VARIANT 0: Cx486DLC (order 94076-01) Tables 2-7 and 2-8.
// VARIANT 1: Cx486SLC (February 1992) Tables 2-7 and 2-8.
// VARIANT 2: Cx486DX: CCR1-CCR3 and SMAR from TI SRZU019A §2.3; DIR0/DIR1
//            from the Cyrix CPU detection guide.
module cyrix_cx486_config #(
    parameter int VARIANT = 0,
    parameter logic [7:0] STEPPING = 8'h00     // DIR1, VARIANT 2 only
) (
    input  logic        clk,
    input  logic        rst_n,
    // One pulse per accepted byte-wide I/O transaction.
    input  logic        access,
    input  logic        we,
    input  logic [15:0] port,
    input  logic [7:0]  wdata,
    output logic        internal,   // this access stays on the chip
    output logic [7:0]  rdata,
    // Non-cacheable decode of a physical memory address (VARIANT 0 and 1).
    input  logic [31:0] addr,
    input  logic        real_mode,  // real or virtual-8086 mode
    output logic        nc,
    // CCR0 controls (VARIANT 0 and 1).
    output logic        a20m_en,
    output logic        ken_en,
    output logic        flush_en,
    output logic        barb,
    output logic        direct_mapped
);
    logic [7:0] index;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [11:0] unused_page_offset;
    assign unused_page_offset = addr[11:0];
    /* verilator lint_on UNUSEDSIGNAL */
    logic       armed;          // a port 22h write selected an on-chip index
    logic [7:0] regs [16];      // indexes C0h-CFh

    function automatic logic on_chip(input logic [7:0] i);
        on_chip = i[7:4] == 4'hC || (VARIANT == 2 && (i == 8'hFE || i == 8'hFF));
    endfunction

    // Implemented bits of each index. ASSUMPTION C2: reserved bits and
    // reserved on-chip indexes read zero and ignore writes.
    function automatic logic [7:0] writable(input logic [3:0] i);
        writable = 8'h00;
        if (VARIANT == 2) begin
            case (i)
                4'h1: writable = 8'h1F;
                4'h2: writable = 8'hFE;
                4'h3: writable = 8'h0B;
                4'hD, 4'hE, 4'hF: writable = 8'hFF;
                default: writable = 8'h00;
            endcase
        end else begin
            case (i)
                4'h0: writable = 8'hFF;
                4'h1: writable = 8'h01;
                4'h5, 4'h6, 4'h8, 4'h9, 4'hB, 4'hC, 4'hE, 4'hF: writable = 8'hFF;
                // The A31-A24 bytes exist only with 32 address bits.
                4'h4, 4'h7, 4'hA, 4'hD: writable = VARIANT == 0 ? 8'hFF : 8'h00;
                default: writable = 8'h00;
            endcase
        end
    endfunction

    // SMI_LOCK freezes the SMM controls until RESET (SRZU019A Table 2-4).
    // No SMM handler is modelled, so a set lock always applies.
    function automatic logic [7:0] locked_bits(input logic [3:0] i);
        locked_bits = 8'h00;
        if (VARIANT == 2 && regs[3][0]) begin
            case (i)
                4'h1: locked_bits = 8'h0E;
                4'h3: locked_bits = 8'h0B;
                4'hD, 4'hE, 4'hF: locked_bits = 8'hFF;
                default: locked_bits = 8'h00;
            endcase
        end
    endfunction

    // ASSUMPTION C1: only the next port 23h access is claimed; other I/O in
    // between does not disarm the selection.
    assign internal = (port == 16'h0022 && we && on_chip(wdata)) ||
                      (port == 16'h0023 && armed);

    always_comb begin
        rdata = 8'h00;
        if (index[7:4] == 4'hC) rdata = regs[index[3:0]];
        else if (VARIANT == 2 && index == 8'hFE) rdata = 8'h1A;     // DIR0: Cx486DX
        else if (VARIANT == 2 && index == 8'hFF) rdata = STEPPING;  // DIR1
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            index <= 8'h00;
            armed <= 1'b0;
            // NCR1 size resets to 4 GBytes (index C6h = 0Fh).
            for (int i = 0; i < 16; i++)
                regs[i] <= (VARIANT != 2 && i == 6) ? 8'h0F : 8'h00;
        end else if (access) begin
            if (port == 16'h0022 && we) begin
                index <= wdata;
                armed <= on_chip(wdata);
            end else if (port == 16'h0023) begin
                if (armed && we && index[7:4] == 4'hC)
                    regs[index[3:0]] <=
                        (regs[index[3:0]] & locked_bits(index[3:0])) |
                        (wdata & writable(index[3:0]) & ~locked_bits(index[3:0]));
                armed <= 1'b0;
            end
        end
    end

    // Non-cacheable regions: A31-A12 (DLC) or A23-A12 (SLC) base and a
    // power-of-two size code; 0 disables and Fh covers all memory.
    function automatic logic in_region(input int r, input logic [31:12] a);
        logic [3:0] size;
        logic [19:0] base, care;
        size = regs[6 + 3 * r][3:0];
        base = {regs[4 + 3 * r], regs[5 + 3 * r], regs[6 + 3 * r][7:4]};
        care = 20'hFFFFF << (size - 4'd1);
        if (VARIANT == 1) care = care & 20'h00FFF;
        if (size == 4'h0) in_region = 1'b0;
        else if (size == 4'hF) in_region = 1'b1;
        else in_region = ((a ^ base) & care) == 20'h0;
    endfunction

    always_comb begin
        nc = 1'b0;
        if (VARIANT != 2) begin
            // NC0: first 64 KBytes of every MByte. The SLC data sheet limits
            // it to real and virtual-8086 mode; the DLC data sheet does not.
            if (regs[0][0] && addr[19:16] == 4'h0 && (VARIANT == 0 || real_mode)) nc = 1'b1;
            // NC1: 640 KBytes up to 1 MByte.
            if (regs[0][1] && addr[31:20] == 12'h0 && addr[19:16] >= 4'hA) nc = 1'b1;
            for (int r = 0; r < 4; r++)
                if (in_region(r, addr[31:12])) nc = 1'b1;
        end
    end

    assign a20m_en       = VARIANT != 2 && regs[0][2];
    assign ken_en        = VARIANT != 2 && regs[0][3];
    assign flush_en      = VARIANT != 2 && regs[0][4];
    assign barb          = VARIANT != 2 && regs[0][5];
    assign direct_mapped = VARIANT != 2 && regs[0][6];
endmodule
