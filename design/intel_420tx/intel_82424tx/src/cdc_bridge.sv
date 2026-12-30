`timescale 1ns/1ps
// The 82424TX behind its PCI pins: the Intel486 bus, configuration and memory
// decode, with DRAM and PCI as request/done ports.
module cdc_bridge #(
    parameter logic [2:0] CPU_TYPE = 3'b010,
    parameter logic [2:0] L2_STRAP = 3'b111
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        ads_n,
    input  wire logic        m_io_n,
    input  wire logic        d_c_n,
    input  wire logic        w_r_n,
    input  wire logic [31:2] a,
    input  wire logic [3:0]  be_n,
    input  wire logic [31:0] d_i,
    output logic [31:0]      d_o,
    input  wire logic        blast_n,
    input  wire logic        smiact_n,
    output logic             brdy_n,
    output logic             ken_n,
    output logic             cpurst_req,
    output logic             init_req,
    output logic             deturbo,
    output logic             dram_req,
    output logic             dram_we,
    output logic             dram_code,
    output logic             dram_alloc,
    output logic [31:2]      dram_addr,
    output logic [2:0]       dram_row,
    output logic [3:0]       dram_be,
    input  wire logic        dram_done,
    input  wire logic        hit_hold,
    input  wire logic        wb_busy,
    output logic             hd_mem,
    input  wire logic        wb_pci,
    output logic             boff_n,
    output logic             backed_off,
    output logic             flush_req,
    input  wire logic        flush_done,
    output logic [7:0]       scc,
    input  wire logic [31:0] v_addr,
    output logic             v_ok,
    output logic [2:0]       v_row,
    output logic             pci_req,
    output logic [3:0]       pci_cmd,
    output logic [31:0]      pci_ad,
    output logic [3:0]       pci_be,
    input  wire logic        pci_done,
    input  wire logic        pci_mabort,
    input  wire logic        pci_tabort,
    output logic             hd_take,
    output logic             pci_mem_access_en,
    output logic [7:0]       hbc,
    output logic [7:0]       pbc,
    output logic [3:0]       mlt,
    input  wire logic        ev_post_mabort,   // posted writes that failed
    input  wire logic        ev_post_tabort,
    input  wire logic [31:0] pci_dec_addr,
    input  wire logic        pci_dec_we,
    output logic             pci_to_dram,
    output logic [2:0]       pci_row,
    input  wire logic        snoop_req,
    input  wire logic [31:4] snoop_addr,
    output logic             snoop_done,
    output logic             ahold,
    output logic             eads_n,
    output logic [31:4]      a_o,
    output logic             a_oe,
    output logic [5:0]       dram_mode
);
    logic [31:0] mem_addr, cfg_ad;
    logic        mem_we, mem_code, smiact, mem_to_dram, mem_cacheable;
    logic [2:0]  mem_row;
    logic        io_req, io_we, io_claim, cfg_fwd, core_init;
    logic [15:0] io_addr;
    logic [7:0]  io_wdata, io_rdata;
    logic        ev_master_abort, ev_target_abort, ev_shutdown;

    cdc_host u_host (.*);

    intel_82424tx_core #(.CPU_TYPE(CPU_TYPE), .L2_STRAP(L2_STRAP)) u_core (
        .clk, .rst_n, .io_req, .io_we, .io_addr, .io_wdata, .io_claim,
        .io_rdata, .cfg_fwd, .cfg_ad, .cpurst_req, .init_req(core_init),
        .deturbo, .mem_addr, .mem_we, .mem_code, .smiact, .mem_to_dram,
        .mem_row, .mem_cacheable, .ev_target_abort(ev_target_abort || ev_post_tabort),
        .ev_master_abort(ev_master_abort || ev_post_mabort),
        .ev_shutdown, .pci_mem_access_en, .dram_mode, .hbc, .pbc, .mlt,
        .pci_addr(pci_dec_addr), .pci_we(pci_dec_we),
        .pci_to_dram, .pci_row, .scc, .v_addr, .v_ok, .v_row);

    // A shutdown cycle also gives the CPU a soft reset (82434LX 3.2.23).
    logic shutdown_q;
    always_ff @(posedge clk) shutdown_q <= rst_n && ev_shutdown;
    assign init_req = core_init || shutdown_q;
endmodule
