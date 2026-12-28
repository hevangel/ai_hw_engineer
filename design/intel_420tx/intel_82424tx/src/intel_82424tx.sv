`timescale 1ns/1ps
// Intel 82424TX CDC as far as it is built: the Intel486 bus, configuration,
// memory decode, the second level cache and DRAM controllers, the PCI master
// and the PCI target; see spec/spec.md.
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
    // DRAM
    output logic [4:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             we_n,
    output logic [10:0]      ma,
    input  wire logic [31:0] md_i,
    output logic [31:0]      md_o,
    output logic             md_oe,
    // second level cache SRAMs
    output logic [18:4]      c_idx,
    output logic [3:2]       c_dw,
    output logic [31:0]      cd_o,
    input  wire logic [31:0] cd_i,
    output logic [3:0]       cwe_n,
    output logic             coe_n,
    output logic [8:0]       ta_o,
    input  wire logic [8:0]  ta_i,
    output logic             valid_o,
    input  wire logic        valid_i,
    output logic             twe_n,
    output logic             dirty_o,
    input  wire logic        dirty_i,
    output logic             dwe_n,
    // cache invalidation on the processor bus
    output logic             ahold,
    output logic             eads_n,
    output logic [31:4]      a_o,
    output logic             a_oe,
    // PCI target side; ad, cbe and par are shared with the master
    input  wire logic        memcs_n,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic             tgt_oe,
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
    output logic             pci_mem_access_en,
    // the 82423TX data path unit (its spec's control protocol). The memory
    // group is idle: memory data still passes through md_i and md_o here.
    output logic             hstb_n,
    output logic             hm_p_n,
    output logic             hw_r_n,
    output logic             mstb_n,
    output logic             mh_p_n,
    output logic             mr_w_n,
    output logic             pstb_n,
    output logic             pm_h_n,
    output logic             pw_r_n,
    input  wire logic        pcidp
);
    logic        dram_req, dram_we, dram_code, dram_done;
    logic        c_req, c_we, c_code, c_done, t_req, t_we, t_done;
    logic [31:2] c_addr, t_addr;
    logic [2:0]  c_row, t_row;
    logic [3:0]  c_be, t_be;
    logic [31:0] c_wdata, t_wdata;
    logic [31:0] pci_dec_addr, m_ad, t_ad;
    logic        pci_dec_we, pci_to_dram, m_ad_oe, t_ad_oe, m_par, m_par_oe;
    logic        t_par_q, t_par_oe_q, snoop_req, snoop_done;
    logic [2:0]  pci_row;
    logic [31:4] snoop_addr;
    logic [31:2] dram_addr;
    logic [2:0]  dram_row;
    logic [3:0]  dram_be;
    logic [31:0] dram_wdata, dram_rdata;
    logic [5:0]  dram_mode;
    logic        pci_req, pci_done, pci_mabort, pci_tabort;
    logic [3:0]  pci_cmd, pci_be;
    logic [31:0] pci_ad;
    logic        hd_push, hd_take;

    logic        c_alloc, sel_b, flush_req, flush_done, v_ok;
    logic        ram_req, ram_we, ram_done;
    logic [31:2] ram_addr;
    logic [2:0]  ram_row, v_row;
    logic [3:0]  ram_be;
    logic [31:0] ram_wdata, ram_rdata, v_addr;
    logic [7:0]  scc;

    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0]  hbc, pbc;               // the reserved bits are not used
    /* verilator lint_on UNUSEDSIGNAL */
    logic [3:0]  mlt;
    logic        ev_post_mabort, ev_post_tabort;
    logic        x_req, x_done, x_accept, x_more, x_mabort, x_tabort;
    logic [3:0]  x_cmd, x_be;
    logic [31:0] x_ad;

    logic        p_req, p_we, p_code, p_thru, p_done;
    logic [31:2] p_addr;
    logic [2:0]  p_row;
    logic [3:0]  p_be;
    logic [31:0] p_wdata;

    logic        unwritten, unsnooped;

    cdc_bridge #(.CPU_TYPE(CPU_TYPE), .L2_STRAP(L2_STRAP)) u_bridge (
        .dram_req(c_req), .dram_we(c_we), .dram_code(c_code),
        .dram_addr(c_addr), .dram_row(c_row), .dram_be(c_be),
        .dram_wdata(c_wdata), .dram_done(c_done), .dram_alloc(c_alloc), .*);

    cdc_target u_target (
        .clk, .rst_n, .enable(pci_mem_access_en), .post_en(pbc[0]),
        .own_cycle(frame_oe),
        .memcs_n, .frame_n_i, .irdy_n_i, .ad_i, .cbe_n_i, .devsel_n_o,
        .trdy_n_o, .stop_n_o, .tgt_oe, .ad_o(t_ad), .ad_oe(t_ad_oe),
        .dec_addr(pci_dec_addr), .dec_we(pci_dec_we),
        .dec_to_dram(pci_to_dram), .dec_row(pci_row), .dram_req(t_req),
        .dram_we(t_we), .dram_addr(t_addr), .dram_row(t_row), .dram_be(t_be),
        .dram_wdata(t_wdata), .dram_done(t_done), .dram_rdata, .snoop_req,
        .snoop_addr, .snoop_done, .unwritten, .unsnooped);

    // The processor and PCI masters share one path: the cache, then the
    // posting buffer, then DRAM. A PCI master's posted data that is not yet in
    // memory holds new processor accesses back.
    cdc_dram_arb u_arb (
        .clk, .rst_n, .a_req(c_req), .a_we(c_we), .a_code(c_code),
        .a_hold(unwritten), .a_addr(c_addr), .a_row(c_row), .a_be(c_be),
        .a_wdata(c_wdata), .a_done(c_done), .b_req(t_req), .b_we(t_we),
        .b_addr(t_addr), .b_row(t_row), .b_be(t_be), .b_wdata(t_wdata),
        .b_done(t_done), .req(dram_req), .we(dram_we), .code(dram_code),
        .addr(dram_addr), .row(dram_row), .be(dram_be), .wdata(dram_wdata),
        .done(dram_done), .sel_b);

    cdc_l2 u_l2 (
        .clk, .rst_n, .scc, .req(dram_req), .we(dram_we), .code(dram_code),
        .alloc(c_alloc && !sel_b && !dram_we), .thru(sel_b), .addr(dram_addr),
        .row(dram_row), .be(dram_be), .wdata(dram_wdata), .done(dram_done),
        .rdata(dram_rdata), .flush_req, .flush_done, .m_req(p_req),
        .m_thru(p_thru), .m_we(p_we), .m_code(p_code), .m_addr(p_addr),
        .m_row(p_row), .m_be(p_be), .m_wdata(p_wdata), .m_done(p_done),
        .m_rdata(ram_rdata), .v_addr, .v_ok, .v_row,
        .c_idx, .c_dw, .cd_o, .cd_i, .cwe_n, .coe_n, .ta_o, .ta_i, .valid_o,
        .valid_i, .twe_n, .dirty_o, .dirty_i, .dwe_n);

    cdc_mpost u_mpost (
        .clk, .rst_n, .post_en(hbc[0]), .raw_en(hbc[3]), .thru(p_thru),
        .empty(), .h_req(p_req), .h_we(p_we), .h_addr(p_addr), .h_row(p_row),
        .h_be(p_be), .h_wdata(p_wdata), .h_done(p_done), .d_req(ram_req),
        .d_we(ram_we), .d_addr(ram_addr), .d_row(ram_row), .d_be(ram_be),
        .d_wdata(ram_wdata), .d_done(ram_done));

    cdc_dram u_dram (
        .clk, .rst_n, .req(ram_req), .we(ram_we), .code(p_code),
        .addr(ram_addr), .row(ram_row), .be(ram_be), .wdata(ram_wdata),
        .done(ram_done), .rdata(ram_rdata), .page_write(dram_mode[0]),
        .page_code(dram_mode[1]), .page_read(dram_mode[2]),
        .refresh_off(dram_mode[3]), .cas_wait(dram_mode[4]),
        .mhz33(dram_mode[5]), .ras_n, .cas_n, .we_n, .ma, .md_i, .md_o,
        .md_oe);

    cdc_post u_post (
        .clk, .rst_n, .post_en(hbc[1]), .burst_en(pbc[1]), .hold(unsnooped),
        .h_req(pci_req),
        .h_cmd(pci_cmd), .h_ad(pci_ad), .h_be(pci_be),
        .h_done(pci_done), .h_mabort(pci_mabort), .h_tabort(pci_tabort),
        .m_req(x_req), .m_cmd(x_cmd), .m_ad(x_ad), .m_be(x_be), .m_more(x_more), .m_accept(x_accept),
        .m_done(x_done), .m_mabort(x_mabort), .m_tabort(x_tabort),
        .ev_mabort(ev_post_mabort), .ev_tabort(ev_post_tabort), .hd_push);

    cdc_pci u_pci (
        .clk, .rst_n, .req(x_req), .cmd(x_cmd), .addr(x_ad), .be(x_be), .more(x_more), .accept(x_accept), .mlt,
        .done(x_done), .mabort(x_mabort), .tabort(x_tabort), .req_n, .gnt_n, .frame_n_i,
        .irdy_n_i, .devsel_n_i, .trdy_n_i, .stop_n_i, .frame_n_o,
        .irdy_n_o, .frame_oe, .irdy_oe, .ad_o(m_ad), .ad_oe(m_ad_oe), .cbe_n_o,
        .cbe_oe, .par_o(m_par), .par_oe(m_par_oe), .pstb_n, .pw_r_n, .pcidp);

    // Host port: the processor's data into the PCI post buffer, and PCI read
    // data back out. Never both in one clock.
    assign hstb_n = !(hd_push || hd_take);
    assign hw_r_n = hd_push;
    assign hm_p_n = 1'b0;
    assign pm_h_n = 1'b0;
    assign mstb_n = 1'b1;
    assign mh_p_n = 1'b1;
    assign mr_w_n = 1'b1;

    // Master and target never drive AD at once. Read data parity covers AD and
    // the initiator's C/BE#, a clock behind.
    assign ad_oe  = m_ad_oe || t_ad_oe;
    assign ad_o   = t_ad_oe ? t_ad : m_ad;
    assign par_oe = m_par_oe || t_par_oe_q;
    assign par_o  = t_par_oe_q ? t_par_q : m_par;
    always_ff @(posedge clk) begin
        t_par_q <= ^{t_ad, cbe_n_i};
        t_par_oe_q <= rst_n && t_ad_oe;
    end
endmodule
