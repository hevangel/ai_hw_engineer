module tb_dec_ssc;
    import dec_ssc_pkg::*;

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        bus_req = 1'b0;
    logic        bus_wr = 1'b0;
    logic [29:0] bus_addr = 30'd0;
    logic [3:0]  bus_be = 4'hF;
    logic [31:0] bus_wdata = 32'd0;
    logic        bus_hit, bus_ack;
    logic [31:0] bus_rdata;
    logic        timer_tick = 1'b0;
    logic        bto_in = 1'b0;
    logic        mon_valid = 1'b0;
    logic [29:0] mon_addr = 30'd0;
    logic        cons_rd = 1'b0;
    logic        cons_wr = 1'b0;
    logic [2:0]  cons_sel = 3'd0;
    logic [31:0] cons_wdata = 32'd0;
    logic [31:0] cons_rdata;
    logic        rx_in_valid = 1'b0;
    logic [7:0]  rx_in_data = 8'd0;
    logic        rx_in_ready;
    logic        tx_out_valid;
    logic [7:0]  tx_out_data;
    logic        tx_out_ready = 1'b0;
    logic [3:0]  led_out;
    logic        bto_err, ad0_match, ad1_match;
    logic        irq_t0, irq_t1;
    logic [9:0]  t0_vec, t1_vec;
    logic        cons_rx_irq, cons_tx_irq;

    int err_cnt = 0;

    dec_ssc #(.NVRAM_WORDS(256)) u_dut (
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

    always #5 clk = ~clk;

    task automatic do_reset();
        rst_n = 1'b0;
        bus_req = 1'b0;
        bus_wr = 1'b0;
        bus_be = 4'hF;
        timer_tick = 1'b0;
        bto_in = 1'b0;
        mon_valid = 1'b0;
        cons_rd = 1'b0;
        cons_wr = 1'b0;
        rx_in_valid = 1'b0;
        tx_out_ready = 1'b0;
        repeat (2) @(posedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    task automatic bus_write(input logic [29:0] addr, input logic [31:0] data, input logic [3:0] be = 4'hF);
        @(negedge clk);
        bus_req   = 1'b1;
        bus_wr    = 1'b1;
        bus_addr  = addr;
        bus_wdata = data;
        bus_be    = be;
        @(posedge clk);
        if (!bus_hit || !bus_ack) begin
            $display("FAIL: bus_write miss at %08x", addr);
            err_cnt++;
        end
        @(negedge clk);
        bus_req = 1'b0;
        bus_wr  = 1'b0;
    endtask

    task automatic bus_read(input logic [29:0] addr, output logic [31:0] data);
        @(negedge clk);
        bus_req  = 1'b1;
        bus_wr   = 1'b0;
        bus_addr = addr;
        bus_be   = 4'hF;
        #1;
        data = bus_rdata;
        if (!bus_hit || !bus_ack) begin
            $display("FAIL: bus_read miss at %08x", addr);
            err_cnt++;
        end
        @(posedge clk);
        @(negedge clk);
        bus_req = 1'b0;
    endtask

    task automatic check_eq(input string name, input logic [31:0] got, input logic [31:0] exp);
        if (got !== exp) begin
            $display("FAIL: %s got=%08x exp=%08x", name, got, exp);
            err_cnt++;
        end
    endtask

    task automatic cons_read_reg(input logic [2:0] sel, output logic [31:0] data);
        @(negedge clk);
        cons_sel = sel;
        cons_rd  = 1'b1;
        cons_wr  = 1'b0;
        #1;
        data = cons_rdata;
        @(posedge clk);
        @(negedge clk);
        cons_rd = 1'b0;
    endtask

    task automatic cons_write_reg(input logic [2:0] sel, input logic [31:0] data);
        @(negedge clk);
        cons_sel   = sel;
        cons_wr    = 1'b1;
        cons_rd    = 1'b0;
        cons_wdata = data;
        @(posedge clk);
        @(negedge clk);
        cons_wr = 1'b0;
    endtask

    logic [31:0] v, v2;

    initial begin
        // 1. Reset values (printed for SIMH differential oracle)
        do_reset();
        bus_read(30'h2014_0000, v); $display("DIFF SSCBR_RST=%08x", v);
        bus_read(30'h2014_0010, v); $display("DIFF SSCCR_RST=%08x", v);
        bus_read(30'h2014_0020, v); $display("DIFF BTO_RST=%08x", v);
        bus_read(30'h2014_0030, v); $display("DIFF LED_RST=%08x", v);
        bus_read(30'h2014_0100, v); $display("DIFF TCR0_RST=%08x", v);
        bus_read(30'h2014_010C, v); $display("DIFF TIVR0_RST=%08x", v);
        bus_read(30'h2014_0110, v); $display("DIFF TCR1_RST=%08x", v);
        bus_read(30'h2014_011C, v); $display("DIFF TIVR1_RST=%08x", v);
        bus_read(30'h2014_0130, v); $display("DIFF AD0MAT_RST=%08x", v);
        bus_read(30'h2014_0134, v); $display("DIFF AD0MSK_RST=%08x", v);
        bus_read(30'h2014_0140, v); $display("DIFF AD1MAT_RST=%08x", v);
        bus_read(30'h2014_0144, v); $display("DIFF AD1MSK_RST=%08x", v);
        cons_read_reg(CONS_SEL_RXCS, v); $display("DIFF RXCS_RST=%08x", v);
        cons_read_reg(CONS_SEL_TXCS, v); $display("DIFF TXCS_RST=%08x", v);

        // 2. Write masks (including SSCCR BTL W1C)
        bus_write(30'h2014_0010, 32'h0000_0000);
        bus_read(30'h2014_0010, v); $display("DIFF SSCCR_BTL_KEEP=%08x", v);
        bus_write(30'h2014_0010, 32'hFFFF_FFFF);
        bus_read(30'h2014_0010, v); $display("DIFF SSCCR_MSK=%08x", v);

        bus_write(30'h2014_0020, 32'hFFFF_FFFF);
        bus_read(30'h2014_0020, v); $display("DIFF BTO_MSK=%08x", v);

        bus_write(30'h2014_0030, 32'hFFFF_FFFF);
        bus_read(30'h2014_0030, v); $display("DIFF LED_MSK=%08x", v);
        check_eq("led_out_mask", {28'd0, led_out}, 32'h0000_000F);

        bus_write(30'h2014_0100, 32'hFFFF_FFFF);
        bus_read(30'h2014_0100, v); $display("DIFF TCR0_MSK=%08x", v);
        bus_write(30'h2014_010C, 32'hFFFF_FFFF);
        bus_read(30'h2014_010C, v); $display("DIFF TIVR0_MSK=%08x", v);
        bus_write(30'h2014_0110, 32'hFFFF_FFFF);
        bus_read(30'h2014_0110, v); $display("DIFF TCR1_MSK=%08x", v);
        bus_write(30'h2014_011C, 32'hFFFF_FFFF);
        bus_read(30'h2014_011C, v); $display("DIFF TIVR1_MSK=%08x", v);
        bus_write(30'h2014_0130, 32'hFFFF_FFFF);
        bus_read(30'h2014_0130, v); $display("DIFF AD0MAT_MSK=%08x", v);
        bus_write(30'h2014_0134, 32'hFFFF_FFFF);
        bus_read(30'h2014_0134, v); $display("DIFF AD0MSK_MSK=%08x", v);
        bus_write(30'h2014_0140, 32'hFFFF_FFFF);
        bus_read(30'h2014_0140, v); $display("DIFF AD1MAT_MSK=%08x", v);
        bus_write(30'h2014_0144, 32'hFFFF_FFFF);
        bus_read(30'h2014_0144, v); $display("DIFF AD1MSK_MSK=%08x", v);

        // Check SSCBR write mask on clean reset, then restore base
        bus_write(30'h2014_0000, 32'hFFFF_FFFF);
        bus_read(30'h3FFF_FC00, v); $display("DIFF SSCBR_MSK=%08x", v);
        // Relocate to 0x20150000 and verify old window misses, new window hits
        do_reset();
        bus_write(30'h2014_0000, 32'h2015_0000);
        @(negedge clk);
        bus_req = 1'b1; bus_wr = 1'b0; bus_addr = 30'h2014_0000; #1;
        check_eq("old_base_miss", {31'd0, bus_hit}, 32'd0);
        @(negedge clk);
        bus_req = 1'b0;
        bus_write(30'h2015_0030, 32'h0000_000A);
        bus_read(30'h2015_0030, v);
        check_eq("relocated_led", v, 32'h0000_000A);
        bus_write(30'h2015_0000, 32'h2014_0000);

        // Relocate to 1 KB-aligned 0x2014_0400 and verify reg/NVRAM halves
        do_reset();
        bus_write(30'h2014_0000, 32'h2014_0400);
        @(negedge clk);
        bus_req = 1'b1; bus_wr = 1'b0; bus_addr = 30'h2014_0000; #1;
        check_eq("reloc_1k_old_miss", {31'd0, bus_hit}, 32'd0);
        @(negedge clk);
        bus_req = 1'b0;
        bus_read(30'h2014_0400, v);
        check_eq("reloc_1k_sscbr", v, 32'h2014_0400);
        bus_write(30'h2014_0800, 32'h5A5A_1234);
        bus_read(30'h2014_0800, v);
        check_eq("reloc_1k_nvram0", v, 32'h5A5A_1234);
        bus_write(30'h2014_0400, 32'h2014_0000);

        // 3. Timer 0 sequence (exact match against SIMH)
        do_reset();
        bus_write(30'h2014_0108, 32'hFFFF_FFFE); // TNIR0
        bus_write(30'h2014_0100, 32'h0000_0010); // XFR
        bus_read(30'h2014_0104, v); $display("DIFF T0_TIR_XFR=%08x", v);
        bus_write(30'h2014_0100, 32'h0000_0020); // SGL -> FFFFFFFF
        bus_read(30'h2014_0104, v); $display("DIFF T0_TIR_SGL1=%08x", v);
        bus_read(30'h2014_0100, v); $display("DIFF T0_TCR_SGL1=%08x", v);
        bus_write(30'h2014_0100, 32'h0000_0020); // SGL -> overflow 1
        bus_read(30'h2014_0104, v); $display("DIFF T0_TIR_OVF1=%08x", v);
        bus_read(30'h2014_0100, v); $display("DIFF T0_TCR_OVF1=%08x", v);
        bus_write(30'h2014_0100, 32'h0000_0020); // SGL -> FFFFFFFF
        bus_write(30'h2014_0100, 32'h0000_0020); // SGL -> overflow 2 (ERR)
        bus_read(30'h2014_0100, v); $display("DIFF T0_TCR_OVF2=%08x", v);
        bus_write(30'h2014_0100, 32'h8000_0080); // W1C ERR+INT
        bus_read(30'h2014_0100, v); $display("DIFF T0_TCR_CLR=%08x", v);

        // 4. Timer 0 STP sequence (TNIR0=-1, XFR+STP, SGL+STP)
        do_reset();
        bus_write(30'h2014_0108, 32'hFFFF_FFFF);
        bus_write(30'h2014_0100, 32'h0000_0014); // XFR + STP
        bus_write(30'h2014_0100, 32'h0000_0024); // SGL + STP
        bus_read(30'h2014_0104, v); $display("DIFF T0_STP_TIR=%08x", v);
        bus_read(30'h2014_0100, v); $display("DIFF T0_STP_TCR=%08x", v);

        // 5. Timer 1 sequence
        do_reset();
        bus_write(30'h2014_0118, 32'hFFFF_FFFE);
        bus_write(30'h2014_0110, 32'h0000_0010);
        bus_write(30'h2014_0110, 32'h0000_0020);
        bus_write(30'h2014_0110, 32'h0000_0020);
        bus_read(30'h2014_0114, v); $display("DIFF T1_TIR_OVF1=%08x", v);
        bus_read(30'h2014_0110, v); $display("DIFF T1_TCR_OVF1=%08x", v);

        // 6. NVRAM R/W (longword + byte/word enables)
        do_reset();
        bus_write(30'h2014_0400, 32'hDEAD_BEEF);
        bus_write(30'h2014_0404, 32'h1234_5678);
        bus_write(30'h2014_07FC, 32'hA5A5_5A5A);
        bus_read(30'h2014_0400, v); $display("DIFF NVR_0=%08x", v);
        bus_read(30'h2014_0404, v); $display("DIFF NVR_4=%08x", v);
        bus_read(30'h2014_07FC, v); $display("DIFF NVR_7FC=%08x", v);
        // Partial byte & word writes
        bus_write(30'h2014_0400, 32'h0000_0042, 4'b0001);
        bus_write(30'h2014_0404, 32'hABCD_0000, 4'b1100);
        bus_read(30'h2014_0400, v); check_eq("nvram_byte_wr", v, 32'hDEAD_BE42);
        bus_read(30'h2014_0404, v); check_eq("nvram_word_wr", v, 32'hABCD_5678);

        // 7. Directed RTL-only checks
        // 7a. Free-running Timer 0 & 1 ticks + IRQ + STP stop
        do_reset();
        bus_write(30'h2014_010C, 32'h0000_00C0); // TIVR0
        bus_write(30'h2014_0108, 32'hFFFF_FFFE); // TNIR0
        bus_write(30'h2014_0100, 32'h0000_0055); // IE + XFR + STP + RUN
        bus_read(30'h2014_0104, v); check_eq("t0_fr_load", v, 32'hFFFF_FFFE);
        @(negedge clk); timer_tick = 1'b1; @(posedge clk);
        @(posedge clk); // tick 2 overflows
        @(negedge clk); timer_tick = 1'b0; #1;
        check_eq("t0_irq_assert", {31'd0, irq_t0}, 32'd1);
        check_eq("t0_vec", {22'd0, t0_vec}, 32'h0000_00C0);
        bus_read(30'h2014_0100, v); check_eq("t0_stp_cleared_run", v & 32'h1, 32'd0);

        bus_write(30'h2014_011C, 32'h0000_00C4); // TIVR1
        bus_write(30'h2014_0118, 32'hFFFF_FFFF); // TNIR1
        bus_write(30'h2014_0110, 32'h0000_0051); // IE + XFR + RUN
        @(negedge clk); timer_tick = 1'b1; @(posedge clk);
        @(negedge clk); timer_tick = 1'b0; #1;
        check_eq("t1_irq_assert", {31'd0, irq_t1}, 32'd1);
        check_eq("t1_vec", {22'd0, t1_vec}, 32'h0000_00C4);

        // 7b. BTO pulse latch & W1C
        @(negedge clk); bto_in = 1'b1; @(posedge clk);
        @(negedge clk); bto_in = 1'b0; #1;
        check_eq("bto_err_set", {31'd0, bto_err}, 32'd1);
        bus_write(30'h2014_0020, 32'h8000_0000);
        check_eq("bto_err_clr", {31'd0, bto_err}, 32'd0);

        // 7c. AD0 / AD1 address-match comparators with mask
        bus_write(30'h2014_0130, 32'h2000_1000);
        bus_write(30'h2014_0134, 32'h0000_00F0); // ignore bits [7:4]
        bus_write(30'h2014_0140, 32'h2008_0000);
        bus_write(30'h2014_0144, 32'h0000_0000);
        @(negedge clk); mon_valid = 1'b1; mon_addr = 30'h2000_10AC; #1;
        check_eq("ad0_match_hit", {31'd0, ad0_match}, 32'd1);
        check_eq("ad1_match_miss", {31'd0, ad1_match}, 32'd0);
        @(negedge clk); mon_addr = 30'h2008_0003; #1;
        check_eq("ad1_match_hit", {31'd0, ad1_match}, 32'd1);
        check_eq("ad0_match_miss", {31'd0, ad0_match}, 32'd0);
        @(negedge clk); mon_valid = 1'b0;

        // 7d. Console TODR + TX/RX UART sideband
        cons_write_reg(CONS_SEL_TODR, 32'h0000_1000);
        @(negedge clk); timer_tick = 1'b1; @(posedge clk);
        @(negedge clk); timer_tick = 1'b0;
        cons_read_reg(CONS_SEL_TODR, v);
        check_eq("todr_inc", v, 32'h0000_1001);

        cons_write_reg(CONS_SEL_TXCS, 32'h0000_0040); // IE=1
        check_eq("tx_irq_rdy", {31'd0, cons_tx_irq}, 32'd1);
        cons_write_reg(CONS_SEL_TXDB, 32'h0000_005A);
        #1;
        check_eq("tx_valid", {31'd0, tx_out_valid}, 32'd1);
        check_eq("tx_data", {24'd0, tx_out_data}, 32'h0000_005A);
        check_eq("tx_irq_busy", {31'd0, cons_tx_irq}, 32'd0);
        @(negedge clk); tx_out_ready = 1'b1; @(posedge clk);
        @(negedge clk); tx_out_ready = 1'b0; #1;
        check_eq("tx_done", {31'd0, tx_out_valid}, 32'd0);

        cons_write_reg(CONS_SEL_RXCS, 32'h0000_0040);
        @(negedge clk); rx_in_valid = 1'b1; rx_in_data = 8'h3C; @(posedge clk);
        @(negedge clk); rx_in_valid = 1'b0; #1;
        check_eq("rx_irq", {31'd0, cons_rx_irq}, 32'd1);
        cons_read_reg(CONS_SEL_RXCS, v); check_eq("rxcs_done", v, 32'h0000_00C0);
        cons_read_reg(CONS_SEL_RXDB, v2); check_eq("rxdb_data", v2, 32'h0000_003C);
        check_eq("rx_irq_clr", {31'd0, cons_rx_irq}, 32'd0);

        if (err_cnt != 0) begin
            $display("TB_DEC_SSC FAILED (%0d errors)", err_cnt);
            $finish(1);
        end
        $display("TB_DEC_SSC DIRECTED PASSED");
        $finish(0);
    end
endmodule
