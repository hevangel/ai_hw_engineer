// The posted write buffer and the PCI master together.
module post_top (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        post_en,
    input  wire logic        burst_en,
    input  wire logic        hold,
    input  wire logic [3:0]  mlt,
    input  wire logic        h_req,
    input  wire logic [3:0]  h_cmd,
    input  wire logic [31:0] h_ad,
    input  wire logic [3:0]  h_be,
    input  wire logic [31:0] h_wdata,
    output logic             h_done,
    output logic             h_mabort,
    output logic             h_tabort,
    output logic [31:0]      h_rdata,
    output logic             ev_mabort,
    output logic             ev_tabort,
    output logic             req_n,
    input  wire logic        gnt_n,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [31:0] ad_i,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             frame_oe,
    output logic             irdy_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             cbe_oe,
    output logic             par_o,
    output logic             par_oe
);
    logic        m_req, m_more, m_accept, m_done, m_mabort, m_tabort;
    logic [3:0]  m_cmd, m_be;
    logic [31:0] m_ad, m_wdata;

    cdc_post u_post (.*);
    cdc_pci u_pci (
        .clk, .rst_n, .req(m_req), .cmd(m_cmd), .addr(m_ad), .be(m_be),
        .wdata(m_wdata), .more(m_more), .accept(m_accept), .mlt, .done(m_done),
        .mabort(m_mabort), .tabort(m_tabort), .rdata(h_rdata), .req_n, .gnt_n,
        .frame_n_i, .irdy_n_i, .devsel_n_i, .trdy_n_i, .stop_n_i, .ad_i,
        .frame_n_o, .irdy_n_o, .frame_oe, .irdy_oe, .ad_o, .ad_oe, .cbe_n_o,
        .cbe_oe, .par_o, .par_oe);
endmodule
