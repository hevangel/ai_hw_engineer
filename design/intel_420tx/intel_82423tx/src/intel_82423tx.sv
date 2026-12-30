`timescale 1ns/1ps
// Intel 82423TX data path unit: the 32-bit paths between the Intel486, main
// memory and PCI, with posting buffers and byte parity. The pins are Intel's;
// what the CDC's control pins mean here is this project's own assumption,
// because the data sheet was not located; see spec/spec.md.
module intel_82423tx (
    input  wire logic        clk,        // RCLK
    input  wire logic        rst_n,      // RST#
    // host data bus
    input  wire logic [31:0] hd_i,
    input  wire logic [3:0]  hdp_i,
    output logic [31:0]      hd_o,
    output logic [3:0]       hdp_o,
    output logic             hd_oe,
    // main memory data bus
    input  wire logic [31:0] md_i,
    input  wire logic [3:0]  mdp_i,
    output logic [31:0]      md_o,
    output logic [3:0]       mdp_o,
    output logic             md_oe,
    // PCI
    input  wire logic [31:0] ad_i,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    input  wire logic        irdy_n,
    input  wire logic        trdy_n,
    input  wire logic        devsel_n,
    // CDC: host port
    input  wire logic        hstb_n,     // HSTB#
    input  wire logic        hm_p_n,     // HM/P#: 1 memory, 0 PCI
    input  wire logic        hw_r_n,     // HW/R#: 1 the processor writes
    // CDC: memory port
    input  wire logic        mstb_n,     // MSTB#
    input  wire logic        mh_p_n,     // MH/P#: 1 host, 0 PCI
    input  wire logic        mr_w_n,     // MR/W#: 1 read, 0 write
    // CDC: PCI port
    input  wire logic        pstb_n,     // PSTB#
    input  wire logic        pm_h_n,     // PM/H#: 1 memory, 0 host
    input  wire logic        pw_r_n,     // PW/R#: 1 a PCI write
    // parity
    input  wire logic        fpe,        // force bad memory parity
    input  wire logic        pmode,      // 1: keep and check host parity
    output logic             dpupe_n,    // DPUPE#
    output logic             pcidp       // even parity of AD[31:0]
);
    function automatic logic [3:0] parity(input logic [31:0] d);
        parity = {^d[31:24], ^d[23:16], ^d[15:8], ^d[7:0]};
    endfunction

    logic        h_write, h_read, m_read, m_write;
    logic        p_on, p_xfer, p_drive;
    logic        ph_write, ph_read, pm_write, pm_read;
    logic [3:0]  h_par;
    logic [35:0] hm_head, pm_head, mp_head;
    logic [31:0] hp_head;
    logic [35:0] mh_q;
    logic [31:0] ph_q;
    logic        par_error;

    assign h_write = !hstb_n && hw_r_n;
    assign h_read  = !hstb_n && !hw_r_n;
    assign m_read  = !mstb_n && mr_w_n;
    assign m_write = !mstb_n && !mr_w_n;

    // The PCI data phase now on the bus, by who is master and which way.
    assign p_on     = !pstb_n;
    assign p_xfer   = !irdy_n && !trdy_n && !devsel_n;
    assign ph_write = p_on && !pm_h_n && pw_r_n;    // processor writes PCI
    assign ph_read  = p_on && !pm_h_n && !pw_r_n;   // processor reads PCI
    assign pm_write = p_on && pm_h_n && pw_r_n;     // PCI master writes memory
    assign pm_read  = p_on && pm_h_n && !pw_r_n;    // PCI master reads memory
    assign p_drive  = ph_write || pm_read;

    assign h_par = pmode ? hdp_i : parity(hd_i);

    // processor to memory
    dpu_fifo #(.WIDTH(36)) u_hm (
        .clk, .rst_n, .clear(1'b0), .push(h_write && hm_p_n),
        .pop(m_write && mh_p_n), .wdata({h_par, hd_i}), .head(hm_head));
    // processor to PCI; IRDY# off with the strobe on drops the head
    dpu_fifo #(.WIDTH(32)) u_hp (
        .clk, .rst_n, .clear(1'b0), .push(h_write && !hm_p_n),
        .pop(ph_write && (p_xfer || irdy_n)), .wdata(hd_i), .head(hp_head));
    // PCI master to memory; PSTB# alone times it, as data is taken before
    // TRDY# for a write that is not posted
    dpu_fifo #(.WIDTH(36)) u_pm (
        .clk, .rst_n, .clear(1'b0), .push(pm_write),
        .pop(m_write && !mh_p_n), .wdata({parity(ad_i), ad_i}), .head(pm_head));
    // memory to PCI master; emptied whenever the PCI port turns to the host
    dpu_fifo #(.WIDTH(36)) u_mp (
        .clk, .rst_n, .clear(!pm_h_n), .push(m_read && !mh_p_n),
        .pop(pm_read && p_xfer), .wdata({mdp_i, md_i}), .head(mp_head));

    // single registers for reads towards the processor
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mh_q <= '0; ph_q <= '0; dpupe_n <= 1'b1;
        end else begin
            if (m_read && mh_p_n) mh_q <= {mdp_i, md_i};
            if (ph_read && p_xfer) ph_q <= ad_i;
            dpupe_n <= !par_error;
        end
    end

    // memory data as read, and host data as written when its parity is kept
    assign par_error = m_read && mdp_i != parity(md_i)
                       || pmode && h_write && hdp_i != parity(hd_i);

    assign hd_oe = h_read;
    assign hd_o  = hm_p_n ? mh_q[31:0] : ph_q;
    assign hdp_o = hm_p_n ? mh_q[35:32] : parity(ph_q);

    assign md_oe = !mr_w_n;
    assign md_o  = mh_p_n ? hm_head[31:0] : pm_head[31:0];
    assign mdp_o = (mh_p_n ? hm_head[35:32] : pm_head[35:32]) ^ {4{fpe}};

    assign ad_oe = p_drive;
    assign ad_o  = pm_h_n ? mp_head[31:0] : hp_head;
    assign pcidp = ^(p_drive ? ad_o : ad_i);

    /* verilator lint_off UNUSEDSIGNAL */
    logic [3:0] unused_mp_par;          // PCI carries its own parity
    /* verilator lint_on UNUSEDSIGNAL */
    assign unused_mp_par = mp_head[35:32];

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;
    initial assume (!rst_n);

    always_comb begin
        assert (ad_oe == (!pstb_n && pm_h_n != pw_r_n));
        assert (hd_oe == (!hstb_n && !hw_r_n));
        assert (md_oe == !mr_w_n);
        assert (pcidp == ^(ad_oe ? ad_o : ad_i));
        if (!hm_p_n) assert (hdp_o == parity(hd_o));
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // what a read strobe took is what the processor is given
        if ($past(m_read && mh_p_n) && hm_p_n)
            assert (hd_o == $past(md_i) && hdp_o == $past(mdp_i));
        if ($past(ph_read && p_xfer) && !hm_p_n)
            assert (hd_o == $past(ad_i));
        assert (dpupe_n == !$past(par_error));
        cover (!dpupe_n);
        cover (ad_oe && pm_h_n && ad_o != 32'd0);
        cover (md_oe && !mh_p_n && md_o != 32'd0);
    end
`endif
endmodule
