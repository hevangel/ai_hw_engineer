// AMD Am486DX Bx with the shared 486 transaction interface.
module amd_am486dx (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         intr,
    input  logic         nmi,
    input  logic         ignne_n,
    input  logic         a20m_n,
    output logic         ferr_n,
    input  logic         flush,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,

    output logic         mem_valid,
    output logic         mem_fill_first,
    output logic         mem_fill_follow,
    output logic         mem_fill_last,
    output logic [31:2]  mem_addr,
    output logic         mem_write,
    output logic [3:0]   mem_be,
    output logic [31:0]  mem_wdata,
    output logic         mem_io,
    output logic         mem_fetch,
    output logic         mem_locked,
    output logic         mem_inta,
    output logic         mem_special,
    output logic         mem_pcd,
    output logic         mem_pwt,
    input  logic         mem_ready,
    input  logic [31:0]  mem_rdata,
    input  logic         mem_cacheable,

    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic [1791:0] debug_state
);
    i486_reference #(
        .RESET_ID(8'h11), .HAS_FPU(1'b1), .FIXED_ET(1'b1)
    ) processor (.*);
endmodule
