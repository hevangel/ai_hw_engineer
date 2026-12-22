// Cx486DX on the 486 pin interface with explicit output enables. Cyrix
// write-back and SMM pins (HITM#, INVAL, SMI#, SMADS#, SUSP#) are not modelled.
module cyrix_cx486dx_native32 #(
    parameter logic [7:0] STEPPING = 8'h00
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         intr,
    input  logic         nmi,
    input  logic         ignne_n,
    input  logic         a20m_n,
    output logic         ferr_n,
    input  logic         flush_n,
    input  logic         snoop_valid,
    input  logic [31:4]  snoop_addr,
    input  logic         ken_n,
    input  logic         bs8_n,
    input  logic         bs16_n,
    input  logic         ready_n,
    input  logic         brdy_n,
    input  logic         hold,
    input  logic         ahold,
    input  logic         eads_n,
    input  logic [31:4]  a_i,
    input  logic         boff_n,
    input  logic [31:0]  d_i,
    input  logic [3:0]   dp_i,
    output logic         hlda,
    output logic         breq,
    output logic         bus_oe,
    output logic         addr_oe,
    output logic         ads_n,
    output logic         blast_n,
    output logic         plock_n,
    output logic         lock_n,
    output logic [31:2]  a_o,
    output logic [3:0]   be_n,
    output logic         mio_o,
    output logic         dc_o,
    output logic         wr_o,
    output logic         pcd_o,
    output logic         pwt_o,
    output logic [31:0]  d_o,
    output logic [3:0]   dp_o,
    output logic         dp_oe,
    output logic         pchk_n,
    output logic         d_oe,
    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic [1791:0] debug_state
);
    logic flush;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last;
    logic mem_write, mem_io, mem_fetch, mem_locked, mem_inta, mem_special, mem_pcd, mem_pwt;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic mem_ready, mem_cacheable;

    assign flush = !flush_n;

    cyrix_cx486dx #(.STEPPING(STEPPING)) processor (
        .snoop_valid(snoop_valid || !eads_n),
        .snoop_addr(eads_n ? snoop_addr : addr_oe ? a_o[31:4] : a_i),
        .*
    );
    i486_reference_bus32 bus (.*);
endmodule
