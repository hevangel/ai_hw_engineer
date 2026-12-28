// 82378IB I/O decoding for the utility bus and the relocatable registers
// (data book 4.1.19, 4.1.20, 4.1.24, 4.1.25). Combinational.
`default_nettype none
module sio_iodec (
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [1023:0] cfg,
    input  wire logic [15:0]   timer_base,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic [15:0]   addr,
    input  wire logic          write,
    output logic               cs_rtc, cs_kbc, cs_ide, cs_fdc,
    output logic               cs_com_a, cs_com_b, cs_lpt, cs_port92,
    output logic               cs_cfg_page, cs_cfg_ram,
    output logic               cs_bios_timer, cs_sg,
    output logic               cs_ide_alt      // cs_ide at 3F6h/376h
);
    // verilator lint_off UNUSEDSIGNAL
    logic [7:0] a, b;
    // verilator lint_on UNUSEDSIGNAL
    assign a = cfg[8*'h4E +: 8];
    assign b = cfg[8*'h4F +: 8];

    assign cs_rtc = a[0] && addr[15:3] == 13'h000E;            // 70h-77h
    assign cs_kbc = a[1] && addr[15:3] == 13'h000C && !addr[0]; // 60h-66h even
    // 4Eh bit 5 selects the secondary ranges for both IDE and floppy.
    logic ide_alt;
    assign ide_alt = addr[15:1] == (a[5] ? 15'h01BB : 15'h01FB); // 376h/3F6h
    assign cs_ide_alt = a[4] && ide_alt;
    assign cs_ide = a[4] && (ide_alt
                             || addr[15:3] == (a[5] ? 13'h002E : 13'h003E));
    logic fdc_page;
    assign fdc_page = addr[15:3] == (a[5] ? 13'h006E : 13'h007E); // 370h/3F0h
    assign cs_fdc = fdc_page && !(a[4] && ide_alt)
                    && (addr[2:1] == 2'b00 ? a[3] : a[2]);

    // verilator lint_off UNUSEDSIGNAL
    function automatic logic com_hit(input logic [1:0] sel, input logic [15:0] x);
        com_hit = (sel == 2'b00 && x[15:3] == 13'h007F)        // 3F8h
                  || (sel == 2'b01 && x[15:3] == 13'h005F);    // 2F8h
    endfunction
    // verilator lint_on UNUSEDSIGNAL
    assign cs_com_a = com_hit(b[1:0], addr);
    // Port B is not selected when both ports have the same address.
    assign cs_com_b = com_hit(b[3:2], addr) && b[3:2] != b[1:0];

    always_comb unique case (b[5:4])
        2'b00: cs_lpt = addr[15:2] == 14'h00EF;                // 3BCh-3BFh
        2'b01: cs_lpt = addr[15:3] == 13'h006F;                // 378h-37Fh
        2'b10: cs_lpt = addr[15:3] == 13'h004F;                // 278h-27Fh
        default: cs_lpt = 1'b0;
    endcase

    assign cs_port92 = b[6] && addr == 16'h0092;
    assign cs_cfg_page = b[7] && write && addr == 16'h0C00;
    assign cs_cfg_ram  = b[7] && addr[15:8] == 8'h08;

    assign cs_bios_timer = timer_base[0] && addr[15:2] == timer_base[15:2];
    // Scatter/gather interrupt status at xx0Ah, then command, status and
    // descriptor pointer registers at xx10h-xx3Fh, xx from register 57h.
    assign cs_sg = addr[15:8] == cfg[8*'h57 +: 8]
                   && (addr[7:0] == 8'h0A
                       || addr[7:6] == 2'b00 && addr[5:4] != 2'b00);
endmodule
`default_nettype wire
