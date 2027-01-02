// ATI EGA Wonder video BIOS ROM, U18 (27C256, 32 KB) at C0000h-C7FFFh.
//
// ROM_FILE is a $readmemh image in processor order: the DOS Days dump of
// "ATI EGA WONDER VER. 4.03" boots from offset 0 (55h AAh, signature at
// 30h-4Fh), so it is taken as CPU order. ASSUMPTION A13: the board does not
// permute the EPROM address lines (unlike the IBM EGA, ega_rom.sv).
module ati_egaw_rom #(
    parameter ROM_FILE = ""
) (
    input  logic        clk,
    input  logic [14:0] addr,
    output logic [7:0]  rdata
);
`ifdef FORMAL
    (* anyseq *) logic [7:0] f_d;
    always_ff @(posedge clk) rdata <= f_d;
    logic f_unused;
    assign f_unused = ^addr;
`else
    logic [7:0] mem [0:32767];

    initial begin
        for (int i = 0; i < 32768; i++) mem[i] = 8'hFF;
        if (ROM_FILE != "") $readmemh(ROM_FILE, mem);
    end

    always_ff @(posedge clk) rdata <= mem[addr];
`endif
endmodule
