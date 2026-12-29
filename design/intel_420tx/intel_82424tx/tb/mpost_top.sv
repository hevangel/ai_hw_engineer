// The processor's and a PCI master's path to memory, wired as in the chip set:
// the arbiter, the second level cache, then the memory posting buffer, with the
// 82423TX carrying the data and the cache's SRAMs on HD.
module mpost_top (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        post_en,
    input  wire logic        raw_en,
    input  wire logic        hold,         // PCI data is not yet in memory
    input  wire logic [7:0]  scc,
    input  wire logic        h_req, h_we, h_alloc,
    input  wire logic [31:2] h_addr,
    input  wire logic [2:0]  h_row,
    input  wire logic [3:0]  h_be,
    input  wire logic [31:0] h_wdata,
    output logic             h_done,
    input  wire logic        t_req, t_we,
    input  wire logic [31:2] t_addr,
    input  wire logic [2:0]  t_row,
    input  wire logic [3:0]  t_be,
    input  wire logic [31:0] t_wdata,
    output logic             t_done,
    output logic [31:0]      rdata,        // of either, when done
    output logic             hit_hold,
    input  wire logic        flush_req,
    output logic             flush_done,
    // DRAM, as at its CAS# clock: the controller's done is a clock later
    output logic             req, we,
    output logic [31:2]      addr,
    output logic [2:0]       row,
    output logic [3:0]       be,
    output logic [31:0]      wdata,        // MD, when written
    input  wire logic        done,
    input  wire logic [31:0] m_rdata,
    // cache SRAMs and the decoder for a line written back
    output logic [31:0]      v_addr,
    input  wire logic        v_ok,
    input  wire logic [2:0]  v_row,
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
    output logic             empty
);
    logic        a_req, a_we, a_code, a_done, sel_b;
    logic [31:2] a_addr;
    logic [2:0]  a_row;
    logic [3:0]  a_be;
    /* verilator lint_off UNUSEDSIGNAL */
    logic        p_code;
    /* verilator lint_on UNUSEDSIGNAL */
    logic        p_req, p_we, p_thru, p_done;
    logic [31:2] p_addr;
    logic [2:0]  p_row;
    logic [3:0]  p_be;
    logic        d_thru, hm_push, hd_mem, hd_oe, pushed_q, pm_take;
    logic [31:0] hd, h_d_o, md_o, rd_q;
    logic        d_req, done_q;          // the controller's done
    assign req = d_req && !done_q;
    always_ff @(posedge clk) begin
        done_q <= rst_n && done && req;
        if (done) rd_q <= m_rdata;
    end

    cdc_dram_arb u_arb (
        .clk, .rst_n, .a_req(h_req), .a_we(h_we), .a_code(1'b0), .a_hold(hold),
        .a_addr(h_addr), .a_row(h_row), .a_be(h_be), .a_done(h_done),
        .b_req(t_req), .b_we(t_we), .b_addr(t_addr), .b_row(t_row),
        .b_be(t_be), .b_done(t_done), .req(a_req), .we(a_we), .code(a_code),
        .addr(a_addr), .row(a_row), .be(a_be), .done(a_done), .sel_b);
    cdc_l2 u_l2 (
        .clk, .rst_n, .scc, .req(a_req), .we(a_we), .code(a_code),
        .alloc(h_alloc && !sel_b && !a_we), .thru(sel_b), .addr(a_addr),
        .row(a_row), .be(a_be), .done(a_done), .flush_req, .flush_done, .m_req(p_req), .m_thru(p_thru), .m_we(p_we),
        .m_code(p_code), .m_addr(p_addr), .m_row(p_row), .m_be(p_be),
        .m_done(p_done), .hd_mem, .hit_hold, .wb_busy(), .wb_pci(), .v_addr, .v_ok,
        .v_row, .c_idx, .c_dw, .cwe_n, .coe_n, .ta_o, .ta_i, .valid_o,
        .valid_i, .twe_n, .dirty_o, .dirty_i, .dwe_n);
    cdc_mpost u_mpost (
        .clk, .rst_n, .post_en, .raw_en, .thru(p_thru), .empty, .h_req(p_req),
        .h_we(p_we), .h_addr(p_addr), .h_row(p_row), .h_be(p_be),
        .h_done(p_done), .d_req, .d_we(we), .d_addr(addr), .d_row(row),
        .d_be(be), .d_thru, .d_done(done_q), .hm_push);

    // the PCI target's write data is taken as its request begins
    assign pm_take = t_req && t_we && !pushed_q;
    always_ff @(posedge clk) pushed_q <= rst_n && t_req && t_we && !t_done;

    // HSTB# for a processor read from DRAM, as the bridge gives it
    logic h_read;
    assign h_read = h_done && !h_we && coe_n;
    assign hd   = !coe_n ? cd_i : hd_oe ? h_d_o : h_wdata;
    assign cd_o = hd;
    // what either reads in the clock done is given
    assign rdata = !coe_n && !sel_b ? cd_i : sel_b ? rd_q : h_d_o;
    assign wdata = md_o;

    intel_82423tx u_dpu (
        .clk, .rst_n, .hd_i(hd), .hdp_i(4'h0), .hd_o(h_d_o), .hdp_o(), .hd_oe,
        .md_i(m_rdata), .mdp_i(4'h0), .md_o, .mdp_o(), .md_oe(),
        .ad_i(t_wdata), .ad_o(), .ad_oe(), .irdy_n(1'b1), .trdy_n(1'b1),
        .devsel_n(1'b1), .hstb_n(!(hm_push || hd_mem || h_read)),
        .hm_p_n(1'b1), .hw_r_n(hm_push), .mstb_n(!(done && req)), .mh_p_n(!d_thru), .mr_w_n(!we),
        .pstb_n(!pm_take), .pm_h_n(1'b1), .pw_r_n(t_we), .fpe(1'b0),
        .pmode(1'b0), .dpupe_n(), .pcidp());
endmodule
