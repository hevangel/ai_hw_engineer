// The processor side with the 82423TX: what the PCI port read, and what DRAM
// read, is put on the processor's data bus by the data path unit.
module host_top #(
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
    // a line written back for a PCI master, from the testbench
    input  wire logic        wb_pci,
    input  wire logic        wb_busy,
    output logic             boff_n,
    output logic             hd_driven,
    output logic             cpu_off,      // backed off: not driving HD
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
    output logic [31:0]      dram_wdata,
    input  wire logic        dram_done,
    input  wire logic [31:0] dram_rdata,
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
    output logic [31:0]      pci_wdata,
    input  wire logic        pci_done,
    input  wire logic        pci_mabort,
    input  wire logic        pci_tabort,
    input  wire logic [31:0] pci_rdata,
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
    logic        hd_take, hd_mem, hd_oe, take_ad, hit_hold;
    logic        backed_off;
    assign cpu_off = backed_off;
    assign hit_hold = 1'b0;              // no cache SRAMs here
    logic [31:0] c_d_o, h_d_o;

    cdc_bridge #(.CPU_TYPE(CPU_TYPE), .L2_STRAP(L2_STRAP)) u_bridge (
        .d_o(c_d_o), .*);

    // the data phase of a read that ends well
    assign take_ad   = pci_req && pci_done && !pci_mabort && !pci_tabort
                       && !pci_cmd[0];
    assign pci_wdata = d_i;
    assign dram_wdata = d_i;             // HD holds the data of a write

    intel_82423tx u_dpu (
        .clk, .rst_n, .hd_i(d_i), .hdp_i(4'h0), .hd_o(h_d_o), .hdp_o(), .hd_oe,
        .md_i(dram_rdata), .mdp_i(4'h0), .md_o(), .mdp_o(), .md_oe(),
        .ad_i(pci_rdata), .ad_o(), .ad_oe(), .irdy_n(!take_ad),
        .trdy_n(!take_ad), .devsel_n(!take_ad), .hstb_n(!(hd_take || hd_mem)),
        .hm_p_n(hd_mem), .hw_r_n(1'b0),
        .mstb_n(!(dram_req && dram_done && !dram_we)), .mh_p_n(1'b1),
        .mr_w_n(1'b1), .pstb_n(!take_ad), .pm_h_n(1'b0), .pw_r_n(1'b0),
        .fpe(1'b0), .pmode(1'b0), .dpupe_n(), .pcidp());

    assign d_o = hd_oe ? h_d_o : c_d_o;
    assign hd_driven = hd_oe || wb_busy;
endmodule
