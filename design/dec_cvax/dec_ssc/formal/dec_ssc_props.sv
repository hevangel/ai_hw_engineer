module dec_ssc_props (
    input  logic        clk,
    input  logic        bus_req,
    input  logic        bus_wr,
    input  logic [29:0] bus_addr,
    input  logic [3:0]  bus_be,
    input  logic [31:0] bus_wdata,
    input  logic        timer_tick,
    input  logic        bto_in,
    input  logic        mon_valid,
    input  logic [29:0] mon_addr,
    input  logic        cons_rd,
    input  logic        cons_wr,
    input  logic [2:0]  cons_sel,
    input  logic [31:0] cons_wdata,
    input  logic        rx_in_valid,
    input  logic [7:0]  rx_in_data,
    input  logic        tx_out_ready,
    input  logic [2:0]  f_nv_idx
);
    import dec_ssc_pkg::*;

    logic rst_n = 1'b0;
    logic [3:0] cyc = 4'd0;
    always_ff @(posedge clk) begin
        if (cyc < 4'd2) begin
            cyc   <= cyc + 4'd1;
            rst_n <= 1'b0;
        end else begin
            rst_n <= 1'b1;
        end
    end

    logic        bus_hit, bus_ack;
    logic [31:0] bus_rdata;
    logic [31:0] cons_rdata;
    logic        rx_in_ready, tx_out_valid;
    logic [7:0]  tx_out_data;
    logic [3:0]  led_out;
    logic        bto_err, ad0_match, ad1_match;
    logic        irq_t0, irq_t1;
    logic [9:0]  t0_vec, t1_vec;
    logic        cons_rx_irq, cons_tx_irq;

    dec_ssc #(.NVRAM_WORDS(8)) u_dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .bus_req      (bus_req),
        .bus_wr       (bus_wr),
        .bus_addr     (bus_addr),
        .bus_be       (bus_be),
        .bus_wdata    (bus_wdata),
        .bus_hit      (bus_hit),
        .bus_ack      (bus_ack),
        .bus_rdata    (bus_rdata),
        .timer_tick   (timer_tick),
        .bto_in       (bto_in),
        .mon_valid    (mon_valid),
        .mon_addr     (mon_addr),
        .cons_rd      (cons_rd),
        .cons_wr      (cons_wr),
        .cons_sel     (cons_sel),
        .cons_wdata   (cons_wdata),
        .cons_rdata   (cons_rdata),
        .rx_in_valid  (rx_in_valid),
        .rx_in_data   (rx_in_data),
        .rx_in_ready  (rx_in_ready),
        .tx_out_valid (tx_out_valid),
        .tx_out_data  (tx_out_data),
        .tx_out_ready (tx_out_ready),
        .led_out      (led_out),
        .bto_err      (bto_err),
        .ad0_match    (ad0_match),
        .ad1_match    (ad1_match),
        .irq_t0       (irq_t0),
        .t0_vec       (t0_vec),
        .irq_t1       (irq_t1),
        .t1_vec       (t1_vec),
        .cons_rx_irq  (cons_rx_irq),
        .cons_tx_irq  (cons_tx_irq)
    );

    // Track past state for transition assertions
    logic        past_valid = 1'b0;
    logic        prev_rst_n = 1'b0;
    logic        prev_btl   = 1'b1;
    logic        prev_t0_int = 1'b0;
    logic        prev_t0_err = 1'b0;
    logic        prev_t0_ovf = 1'b0;
    logic        prev_tir0_wr = 1'b0;
    logic [31:0] prev_tnir0  = 32'd0;
    logic        prev_bto    = 1'b0;
    logic        prev_bus_wr = 1'b0;
    logic        prev_bus_hit = 1'b0;
    logic [10:0] prev_off    = 11'd0;
    logic [3:0]  prev_be     = 4'd0;
    logic [31:0] prev_wdata  = 32'd0;
    logic [31:0] prev_nvram0 = 32'd0;

    // Shadow NVRAM byte-enable coherence across a solver-chosen constant index
    logic [2:0]  prev_nv_idx = 3'd0;
    logic [31:0] f_nv_exp = 32'd0;
    logic [10:0] bus_off;
    logic        f_reg_half;
    logic        f_nvr_half;
    assign f_reg_half = (bus_addr[29:10] == u_dut.sscbr_q[29:10]);
    assign f_nvr_half = (u_dut.sscbr_q[29:10] != 20'hFFFFF) && (bus_addr[29:10] == (u_dut.sscbr_q[29:10] + 20'd1));
    assign bus_off    = {f_nvr_half, bus_addr[9:2], 2'b00};

    always_ff @(posedge clk) begin
        past_valid   <= 1'b1;
        prev_nv_idx  <= f_nv_idx;
        prev_rst_n   <= rst_n;
        prev_btl     <= u_dut.ssccr_q[31];
        prev_t0_int  <= u_dut.tcr0_int_q;
        prev_t0_err  <= u_dut.tcr0_err_q;
        prev_tnir0   <= u_dut.tnir0_q;
        prev_bto     <= bto_err;
        prev_bus_wr  <= bus_wr;
        prev_bus_hit <= bus_hit;
        prev_off     <= bus_off;
        prev_be      <= bus_be;
        prev_wdata   <= bus_wdata;
        prev_nvram0  <= u_dut.nvram_q[f_nv_idx];
        prev_tir0_wr <= rst_n && bus_hit && bus_wr && (bus_off == SSC_OFF_TIR0);

        prev_t0_ovf <= rst_n &&
                       (u_dut.tir0_q == 32'hFFFF_FFFF) &&
                       ((bus_hit && bus_wr && (bus_off == SSC_OFF_TCR0) &&
                         !(bus_be[0] && bus_wdata[SSC_TCR_XFR_BIT]) &&
                         ((bus_be[0] && bus_wdata[SSC_TCR_SGL_BIT]) || (u_dut.tcr0_run_q && timer_tick))) ||
                        (!(bus_hit && bus_wr && (bus_off == SSC_OFF_TCR0)) &&
                         u_dut.tcr0_run_q && timer_tick));

        if (!rst_n) begin
            f_nv_exp <= 32'd0;
        end else if (bus_hit && bus_wr && bus_off[10] && (bus_addr[9:2] == {5'd0, f_nv_idx})) begin
            if (bus_be[0]) f_nv_exp[7:0]   <= bus_wdata[7:0];
            if (bus_be[1]) f_nv_exp[15:8]  <= bus_wdata[15:8];
            if (bus_be[2]) f_nv_exp[23:16] <= bus_wdata[23:16];
            if (bus_be[3]) f_nv_exp[31:24] <= bus_wdata[31:24];
        end
    end

    always_comb begin
        if (past_valid) assume (f_nv_idx == prev_nv_idx);
        if (rst_n) begin
            // Bus hit/ack and match contracts
            assert (bus_hit == (bus_req && (f_reg_half || f_nvr_half)));
            assert (bus_ack == bus_hit);
            assert (ad0_match == (mon_valid && (({2'b00, mon_addr[29:2], 2'b00} ^ u_dut.ad0mat_q) & ~u_dut.ad0msk_q) == 32'd0));
            assert (ad1_match == (mon_valid && (({2'b00, mon_addr[29:2], 2'b00} ^ u_dut.ad1mat_q) & ~u_dut.ad1msk_q) == 32'd0));

            // NVRAM byte-enable coherence
            assert (u_dut.nvram_q[f_nv_idx] == f_nv_exp);

            // Reset values on first active cycle
            if (past_valid && !prev_rst_n) begin
                assert (u_dut.sscbr_q == SSC_BASE_RST);
                assert (u_dut.ssccr_q == SSC_SSCCR_RST);
                assert (led_out == 4'd0);
                assert (bto_err == 1'b0);
                assert (irq_t0 == 1'b0);
                assert (irq_t1 == 1'b0);
                assert (cons_tx_irq == 1'b0);
                assert (tx_out_valid == 1'b0);
            end

            // SSCCR[31] (BTL) is strictly W1C (never rises after reset)
            if (past_valid && prev_rst_n) begin
                if (!prev_btl) begin
                    assert (!u_dut.ssccr_q[31]);
                end
                if (prev_btl && !(prev_bus_hit && prev_bus_wr && prev_off == SSC_OFF_SSCCR && prev_be[3] && prev_wdata[31])) begin
                    assert (u_dut.ssccr_q[31]);
                end

                // Timer 0 overflow sets INT, reloads TNIR (unless overridden by explicit TIR0 write), and sets ERR on double overflow
                if (prev_t0_ovf) begin
                    assert (u_dut.tcr0_int_q == 1'b1);
                    if (!prev_tir0_wr) begin
                        assert (u_dut.tir0_q == prev_tnir0);
                    end
                    if (prev_t0_int) begin
                        assert (u_dut.tcr0_err_q == 1'b1);
                    end
                end
            end

            // Cover scenarios for non-vacuity
            cover (past_valid && prev_rst_n && prev_btl && !u_dut.ssccr_q[31]);
            cover (u_dut.sscbr_q != SSC_BASE_RST && bus_hit);
            cover (u_dut.tcr0_int_q && irq_t0);
            cover (u_dut.tcr0_err_q);
            cover (past_valid && prev_t0_err && !u_dut.tcr0_err_q);
            cover (past_valid && prev_t0_ovf && u_dut.tcr0_stp_q && !u_dut.tcr0_run_q);
            cover (ad0_match);
            cover (bto_err);
            cover (tx_out_valid && tx_out_ready);
            cover (cons_rx_irq);
        end
    end

    wire _unused = &{1'b0, bus_rdata, cons_rdata, rx_in_ready, tx_out_data,
                     ad1_match, irq_t1, t0_vec, t1_vec, cons_tx_irq, prev_bto, prev_nvram0};

endmodule
