`timescale 1ns/1ps
// Where a CPU memory cycle goes: DRAM (and which row) or PCI, and whether it
// may be cached. 82434LX data sheet 3.2.19, 3.2.20 and 3.2.24, applied to the
// 82424TX's registers. Combinational.
// Address bits below the 16 KB granule, the reserved attribute bit and the
// SMRAM bits that only the register uses are not decoded.
/* verilator lint_off UNUSEDSIGNAL */
module cdc_memdec (
    input  wire logic [31:0]     addr,
    input  wire logic            we,
    input  wire logic            code,      // instruction fetch
    input  wire logic            smiact,    // CPU in system management mode
    input  wire logic            l1_en,
    input  wire logic [6:0][7:0] pam,
    input  wire logic [4:0][7:0] drb,
    input  wire logic [7:0]      smram,
    output logic                 to_dram,
    output logic [2:0]           row,       // meaningful with to_dram
    output logic                 cacheable, // KEN# for this cycle
    output logic                 ram        // a DRAM row holds the address
);
/* verilator lint_on UNUSEDSIGNAL */
    logic       populated;
    logic [7:0] mb;
    assign mb = addr[27:20];
    assign ram = populated && addr[31:28] == 4'h0;

    // The first row whose upper boundary lies above the address.
    always_comb begin
        populated = 1'b0;
        row = 3'd0;
        for (int i = 4; i >= 0; i--) begin
            if (mb < drb[i]) begin
                populated = 1'b1;
                row = 3'(i);
            end
        end
    end

    logic low_mb, video, pam_range;
    assign low_mb    = addr[31:20] == 12'h000;
    assign video     = low_mb && addr[19:17] == 3'b101;          // A0000-BFFFF
    assign pam_range = low_mb && (addr[19:17] == 3'b100          // 80000-9FFFF
                                  || addr[19:18] == 2'b11);      // C0000-FFFFF

    /* verilator lint_off UNUSEDSIGNAL */
    logic [3:0] attr;               // {reserved, cacheable, write, read}
    /* verilator lint_on UNUSEDSIGNAL */
    always_comb begin
        attr = 4'b0111;             // ordinary DRAM
        if (pam_range) begin
            if (!addr[18])                 attr = pam[0][3:0];
            else if (addr[17:16] == 2'b11) attr = pam[0][7:4];   // F0000-FFFFF
            else begin                      // 16 KB pieces from C0000h
                attr = addr[14] ? pam[3'd1 + addr[17:15]][7:4]
                                : pam[3'd1 + addr[17:15]][3:0];
            end
        end
    end

    // SMRAM at A0000-BFFFF. ASSUMPTION A3.
    logic sopen, scls, smrame, smm_hit;
    assign sopen  = smram[6];
    assign scls   = smram[5];
    assign smrame = smram[3];
    assign smm_hit = video && smrame && (sopen || (smiact && (code || !scls)));

    always_comb begin
        if (video) to_dram = smm_hit && populated;
        else to_dram = addr[31:28] == 4'h0 && populated
                       && (we ? attr[1] : attr[0]);
    end

    // Write-protected areas are cached for code reads only; SMRAM never.
    assign cacheable = l1_en && to_dram && !video && !we && attr[2]
                       && (attr[1] || code);
endmodule
