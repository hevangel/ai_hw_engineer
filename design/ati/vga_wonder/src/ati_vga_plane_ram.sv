// One map of the ATI cards' display memory (four maps). Same ports as
// design/ibm_vga/src/vga_plane_ram.sv with a wider address. Plain
// dual-port RAM for block-RAM mapping.
module ati_vga_plane_ram #(
    parameter int AW = 17             // 17: 128 KB, 18: 256 KB (1 MB card)
) (
    input  logic        clk,
    input  logic [AW-1:0] a_addr,
    input  logic        a_we,
    input  logic [7:0]  a_wdata,
    output logic [7:0]  a_rdata,
    input  logic [AW-1:0] b_addr,
    output logic [7:0]  b_rdata,
    input  logic [AW-1:0] dbg_addr,
    output logic [7:0]  dbg_rdata
);
`ifdef FORMAL
    (* anyseq *) logic [7:0] f_a, f_b, f_d;
    always_ff @(posedge clk) begin
        a_rdata <= f_a;
        b_rdata <= f_b;
    end
    assign dbg_rdata = f_d;
    logic f_unused;
    assign f_unused = ^{a_addr, a_we, a_wdata, b_addr, dbg_addr};
`else
    logic [7:0] mem [0:(1<<AW)-1];

    initial begin
        for (int i = 0; i < (1<<AW); i++) mem[i] = 8'h00;
    end

    always_ff @(posedge clk) begin
        if (a_we) mem[a_addr] <= a_wdata;
        a_rdata <= mem[a_addr];
        b_rdata <= mem[b_addr];
    end

    assign dbg_rdata = mem[dbg_addr];
`endif
endmodule
