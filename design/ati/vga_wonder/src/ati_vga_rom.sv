// ATI VGA Wonder BIOS ROM, 32 KB at C0000h-C7FFFh, $readmemh image in CPU
// order (ASSUMPTION A6: the dump's offset 0 is C0000h; it begins 55h AAh).
module ati_vga_rom #(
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
