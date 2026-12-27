// 64 KB display memory: one CPU read/write port and one display read port.
// Both reads are synchronous (data valid the cycle after the address).
// The real card uses 64 KB of DRAM/SRAM shared by CPU and display without
// snow (spec 8); the model gives the display its own port.
module ati_gs_vram #(
    parameter int ADDR_WIDTH = 16
) (
    input  logic                  clk,
    input  logic                  cpu_we,
    input  logic [ADDR_WIDTH-1:0] cpu_addr,
    input  logic [7:0]            cpu_din,
    output logic [7:0]            cpu_dout,
    input  logic [ADDR_WIDTH-1:0] disp_addr,
    output logic [7:0]            disp_dout
);
`ifdef FORMAL
    // Formal: the memory is a black box; its read data are unconstrained.
    (* anyseq *) logic [7:0] f_cpu, f_disp;
    always_ff @(posedge clk) begin
        cpu_dout  <= f_cpu;
        disp_dout <= f_disp;
    end
    logic f_unused;
    assign f_unused = &{1'b0, cpu_we, cpu_addr, cpu_din, disp_addr};
`else
    logic [7:0] mem [0:(1 << ADDR_WIDTH) - 1];

    always_ff @(posedge clk) begin
        if (cpu_we) mem[cpu_addr] <= cpu_din;
        cpu_dout  <= mem[cpu_addr];
        disp_dout <= mem[disp_addr];
    end
`endif
endmodule
