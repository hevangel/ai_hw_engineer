// 8 KB character generator ROM, synchronous read.
// ASSUMPTION: the ATI font ROM was never dumped (spec A1); FONT_FILE holds
// the IBM 5788005 MDA/CGA image fetched by scripts/get_inputs.py.
module ati_gs_font_rom #(
    parameter FONT_FILE = ""
) (
    input  logic        clk,
    input  logic [12:0] addr,
    output logic [7:0]  dout
);
`ifdef FORMAL
    // Formal: the ROM is a black box; its read data are unconstrained.
    (* anyseq *) logic [7:0] f_dout;
    always_ff @(posedge clk) dout <= f_dout;
    logic f_unused;
    assign f_unused = &{1'b0, addr};
`else
    logic [7:0] rom [0:8191];

    initial begin
        if (FONT_FILE != "") $readmemh(FONT_FILE, rom);
    end

    always_ff @(posedge clk) dout <= rom[addr];
`endif
endmodule
