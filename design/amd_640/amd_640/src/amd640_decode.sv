// AMD-640 host memory address decode: DRAM or PCI, shadow RAM, memory hole,
// SMM redirection, row (bank) selection and cacheability. Combinational.
// Source: data sheet 21090C sections 5.3.4, 7.4 and 7.5.
`default_nettype none
module amd640_decode (
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic [31:0]   addr,
    input  wire logic          we,
    input  wire logic          smiact_n,
    output logic               to_dram,     // else the cycle goes to PCI
    output logic [29:0]        dram_addr,   // after SMM redirection
    output logic [2:0]         bank,
    output logic               cacheable,   // may be held by L2
    output logic               write_protect
);
    `define R(o) cfg[8*(o) +: 8]
    logic       smm;
    logic [7:0] r63;
    assign r63 = `R(8'h63);
    assign smm = !smiact_n || cfg[8*'h6D + 4];      // 6Dh bit 4: force SMM

    // Shadow control pair for C0000h-FFFFFh: bit 0 write, bit 1 read enable.
    logic [1:0] shadow;
    always_comb begin
        unique case (addr[19:16])
            4'hC: shadow = cfg[8*'h61 + 2*addr[15:14] +: 2];
            4'hD: shadow = cfg[8*'h62 + 2*addr[15:14] +: 2];
            4'hE: shadow = r63[7:6];
            4'hF: shadow = r63[5:4];
            default: shadow = 2'b00;
        endcase
    end

    logic low1m, vga_area, uma_area, redirect, hole;
    assign low1m    = addr[31:20] == 12'h000;
    assign vga_area = low1m && addr[19:17] == 3'b101;            // A0000-BFFFF
    assign uma_area = low1m && addr[19:18] == 2'b11;             // C0000-FFFFF
    // 63h bit 1: in SMM, 3xxxxh goes to Bxxxxh and 4xxxxh to Axxxxh.
    assign redirect = smm && r63[1] && low1m
                      && (addr[19:16] == 4'h3 || addr[19:16] == 4'h4);

    always_comb begin
        unique case (r63[3:2])
            2'b01: hole = low1m && addr[19:17] == 3'b100;        // 512K-640K
            2'b10: hole = addr[31:20] == 12'h00F;                // 15M-16M
            2'b11: hole = addr[31:21] == 11'h007;                // 14M-16M
            default: hole = 1'b0;
        endcase
    end

    always_comb begin
        dram_addr = addr[29:0];
        if (redirect) dram_addr[19:16] = (addr[19:16] == 4'h3) ? 4'hB : 4'hA;
    end

    // Row selection: registers 5Ah-5Fh hold the ending address (HA29-22) of
    // each bank; 59h bits 2-0 name the last populated bank.
    logic [2:0] last;
    logic       in_dram;
    assign last = (cfg[8*'h59 +: 3] > 3'd5) ? 3'd5 : cfg[8*'h59 +: 3];
    always_comb begin
        in_dram = 1'b0;
        bank    = 3'd0;
        for (int i = 5; i >= 0; i--)
            if (3'(i) <= last && dram_addr[29:22] < cfg[8*('h5A + i) +: 8]) begin
                in_dram = 1'b1;
                bank    = 3'(i);
            end
        if (addr[31:30] != 2'b00) in_dram = 1'b0;
    end

    always_comb begin
        if (redirect)      to_dram = in_dram;
        else if (vga_area) to_dram = in_dram && r63[0];
        else if (uma_area) to_dram = in_dram && (we ? shadow[0] : shadow[1]);
        else if (hole)     to_dram = 1'b0;
        else               to_dram = in_dram;
    end

    // Non-cacheable regions (54h-57h): low byte is A28-A21, high byte is
    // {A20-A16, size}; the region is aligned to its size (64 KB << (size-1)).
    // verilator lint_off UNUSEDSIGNAL
    function automatic logic in_nc(input logic [15:0] r, input logic [31:0] a);
        logic [12:0] base, a_hi, mask;
        base  = {r[7:0], r[15:11]};
        a_hi  = a[28:16];
        mask  = 13'h1FFF << (r[10:8] - 3'd1);
        in_nc = (r[10:8] != 3'd0) && (a[31:29] == 3'b000)
                && ((a_hi & mask) == (base & mask));
    endfunction
    // verilator lint_on UNUSEDSIGNAL

    logic uma_cacheable;
    always_comb begin
        uma_cacheable = 1'b0;
        if (uma_area) unique case (addr[19:16])
            4'hC: uma_cacheable = !addr[15] && cfg[8*'h52 + 7];   // C0000-C7FFF
            4'hD: uma_cacheable = cfg[8*'h52 + 6];
            4'hE: uma_cacheable = cfg[8*'h52 + 5];
            4'hF: uma_cacheable = cfg[8*'h52 + 4];
            default: uma_cacheable = 1'b0;
        endcase
    end

    logic nc_region;
    assign nc_region = in_nc({`R(8'h55), `R(8'h54)}, addr)
                       || in_nc({`R(8'h57), `R(8'h56)}, addr);
    assign write_protect = uma_area && uma_cacheable;
    assign cacheable = in_dram && !nc_region && !redirect && !hole && !vga_area
                       && (!uma_area || (uma_cacheable && (we || shadow[1])));
    `undef R
endmodule
`default_nettype wire
