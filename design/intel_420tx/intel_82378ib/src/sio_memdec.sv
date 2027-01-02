// 82378IB memory decoding: MEMCS# for PCI masters, forwarding of ISA/DMA
// memory cycles to PCI, and the BIOS ranges. Combinational.
`default_nettype none
module sio_memdec (
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    input  wire logic [31:0]   pci_addr,     // PCI master memory address
    input  wire logic [31:0]   isa_addr,     // ISA master or DMA address
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic          pci_write,
    output logic               memcs,        // MEMCS# (active high here)
    output logic               bios_hit,     // BIOS chip select range
    output logic               bios_positive,// else subtractively decoded
    output logic               isa_to_pci,
    output logic               isa_bios_range  // BIOSCS# for an ISA master
);
    `define R(o) cfg[8*(o) +: 8]
    // verilator lint_off UNUSEDSIGNAL
    logic [7:0] mcscon, iadcon, iadrbe, ubcsa;
    // verilator lint_on UNUSEDSIGNAL
    assign mcscon = `R('h44);
    assign iadcon = `R('h48);
    assign iadrbe = `R('h49);
    assign ubcsa  = `R('h4E);

    // A hole in A23-A16 between a bottom and a top register, below 16 MB.
    // verilator lint_off UNUSEDSIGNAL
    function automatic logic in_hole(input logic [31:0] a, input logic [7:0] lo,
                                     input logic [7:0] hi);
        in_hole = a[31:24] == 8'h00 && a[23:16] >= lo && a[23:16] <= hi;
    endfunction
    // verilator lint_on UNUSEDSIGNAL

    // ---- MEMCS# (4.1.9-4.1.12, 4.1.21-4.1.23) ---------------------
    logic [3:0] blk;                          // 16 KB block above C0000h
    logic [7:0] mar;
    assign blk = pci_addr[17:14];
    assign mar = `R(7'h54 + 7'(blk[3:2]));
    always_comb begin
        memcs = 1'b0;
        if (pci_addr[31:20] == 12'h000) begin
            unique case (pci_addr[19:16])
                4'h0, 4'h1, 4'h2, 4'h3, 4'h4, 4'h5, 4'h6, 4'h7: memcs = 1'b1;
                4'h8, 4'h9: memcs = pci_write ? mcscon[1] : mcscon[0];
                4'hA, 4'hB: memcs = 1'b0;
                4'hF: memcs = pci_write ? mcscon[3] : mcscon[2];
                default: memcs = mar[{blk[1:0], pci_write}];
            endcase
        end else
            // ASSUMPTION A3: the region is 1 MB to (47h + 1) * 2 MB - 1.
            memcs = pci_addr[31:29] == 3'b000
                    && pci_addr[28:21] <= `R('h47)
                    && !in_hole(pci_addr, `R('h45), `R('h46));
        if (!mcscon[4]) memcs = 1'b0;
    end

    // ---- BIOS ranges (4.1.19, 4.1.18 bit 6) -----------------------
    logic window, upper, lower, extended;
    assign window   = pci_addr[31:20] == 12'h000 || pci_addr[31:20] == 12'hFFF
                      || pci_addr[31:20] == 12'hFFE;
    assign upper    = window && pci_addr[19:16] == 4'hF;
    assign lower    = window && pci_addr[19:16] == 4'hE && ubcsa[6];
    assign extended = pci_addr[31:20] == 12'hFFF && pci_addr[19]
                      && pci_addr[19:17] != 3'b111 && ubcsa[7];
    assign bios_hit = upper || lower || extended;
    assign bios_positive = extended
                           || (lower && !mcscon[4])
                           || (upper && !mcscon[4] && cfg[8*'h4D + 6]);

    // ---- ISA master and DMA to PCI (4.1.13-4.1.16) ----------------
    always_comb begin
        if (isa_addr[31:24] != 8'h00) isa_to_pci = 1'b1;   // ASSUMPTION A4
        else if (isa_addr[23:20] != 4'h0)
            // 1 MB up to (48h[7:4] + 1) MB, less the hole
            isa_to_pci = isa_addr[23:20] <= iadcon[7:4]
                         && !in_hole(isa_addr, `R('h4A), `R('h4B));
        else unique case (isa_addr[19:16])
            4'h0, 4'h1, 4'h2, 4'h3, 4'h4, 4'h5, 4'h6, 4'h7: isa_to_pci = iadcon[0];
            4'h8, 4'h9: isa_to_pci = iadcon[1];
            4'hA, 4'hB: isa_to_pci = iadcon[2];
            4'hC, 4'hD: isa_to_pci = iadrbe[isa_addr[16:14]];
            4'hE: isa_to_pci = iadcon[3] && !ubcsa[6];
            default: isa_to_pci = 1'b0;                      // BIOS stays on ISA
        endcase
    end
    // An ISA master reaches only the 000E0000h-000FFFFFh BIOS (5.5.2.3).
    assign isa_bios_range = isa_addr[31:16] == 16'h000F
                            || isa_addr[31:16] == 16'h000E && ubcsa[6];
    `undef R
endmodule
`default_nettype wire
