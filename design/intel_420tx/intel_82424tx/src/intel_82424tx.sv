`timescale 1ns/1ps
// Intel 82424TX CDC as far as it is built: the Intel486 bus, configuration,
// memory decode and the PCI master. DRAM is a request/done port; see
// spec/spec.md.
module intel_82424tx #(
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
    output logic [31:2]      dram_addr,
    output logic [2:0]       dram_row,
    output logic [3:0]       dram_be,
    output logic [31:0]      dram_wdata,
    input  wire logic        dram_done,
    input  wire logic [31:0] dram_rdata,
    // PCI
    output logic             req_n,
    input  wire logic        gnt_n,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [31:0] ad_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             frame_oe,
    output logic             irdy_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             cbe_oe,
    output logic             par_o,
    output logic             par_oe,
    output logic             pci_mem_access_en
);
    logic        pci_req, pci_done, pci_mabort, pci_tabort;
    logic [3:0]  pci_cmd, pci_be;
    logic [31:0] pci_ad, pci_wdata, pci_rdata;

    cdc_bridge #(.CPU_TYPE(CPU_TYPE), .L2_STRAP(L2_STRAP)) u_bridge (.*);

    cdc_pci u_pci (
        .clk, .rst_n, .req(pci_req), .cmd(pci_cmd), .addr(pci_ad), .be(pci_be),
        .wdata(pci_wdata), .done(pci_done), .mabort(pci_mabort),
        .tabort(pci_tabort), .rdata(pci_rdata), .req_n, .gnt_n, .frame_n_i,
        .irdy_n_i, .devsel_n_i, .trdy_n_i, .stop_n_i, .ad_i, .frame_n_o,
        .irdy_n_o, .frame_oe, .irdy_oe, .ad_o, .ad_oe, .cbe_n_o, .cbe_oe,
        .par_o, .par_oe);
endmodule
