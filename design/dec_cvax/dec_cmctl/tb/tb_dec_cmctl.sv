module tb_dec_cmctl;
    import dec_cmctl_pkg::*;

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;

    // 4-bank (16m) DUT
    logic        csr_req = 1'b0, csr_wr = 1'b0;
    logic [29:0] csr_addr = 30'd0;
    logic [3:0]  csr_be = 4'hF;
    logic [31:0] csr_wdata = 32'd0;
    logic        csr_hit, csr_ack;
    logic [31:0] csr_rdata;
    logic        mem_req = 1'b0, mem_wr = 1'b0;
    logic [29:0] mem_addr = 30'd0;
    logic [3:0]  mem_be = 4'hF;
    logic [31:0] mem_wdata = 32'd0;
    logic        mem_ack, mem_err;
    logic [31:0] mem_rdata;
    logic        dram_rd, dram_wr;
    logic [29:0] dram_addr;
    logic [31:0] dram_wdata;
    logic [6:0]  dram_wchk;
    logic [31:0] dram_rdata;
    logic [6:0]  dram_rchk;
    logic        crd_irq, nxm_err;
    logic [6:0]  ecc_syndrome;

    // 16-bank (64m = 16 x 4 MB banks) CSR probe DUT
    logic        c8_hit, c8_ack, c8_mem_ack, c8_mem_err, c8_dram_rd, c8_dram_wr, c8_crd_irq, c8_nxm_err;
    logic [31:0] c8_rdata, c8_mem_rdata, c8_dram_wdata;
    logic [29:0] c8_dram_addr;
    logic [6:0]  c8_dram_wchk, c8_syn;

    // Small 64-word behavioral 39-bit backing DRAM
    logic [31:0] dram_data_mem [0:63];
    logic [6:0]  dram_chk_mem  [0:63];

    // Fault injection xor masks (controlled by TB)
    logic [31:0] inj_data_xor = 32'd0;
    logic [6:0]  inj_chk_xor  = 7'd0;

    assign dram_rdata = dram_data_mem[dram_addr[7:2]] ^ inj_data_xor;
    assign dram_rchk  = dram_chk_mem[dram_addr[7:2]]  ^ inj_chk_xor;

    always_ff @(posedge clk) begin
        if (dram_wr) begin
            dram_data_mem[dram_addr[7:2]] <= dram_wdata;
            dram_chk_mem[dram_addr[7:2]]  <= dram_wchk;
        end
    end

    dec_cmctl #(.NUM_BANKS(4), .BANK_SIZE_CODE(5'h17)) u_dut4 (
        .clk(clk), .rst_n(rst_n),
        .csr_req(csr_req), .csr_wr(csr_wr), .csr_addr(csr_addr), .csr_be(csr_be),
        .csr_wdata(csr_wdata), .csr_hit(csr_hit), .csr_ack(csr_ack), .csr_rdata(csr_rdata),
        .mem_req(mem_req), .mem_wr(mem_wr), .mem_addr(mem_addr), .mem_be(mem_be),
        .mem_wdata(mem_wdata), .mem_ack(mem_ack), .mem_rdata(mem_rdata), .mem_err(mem_err),
        .dram_rd(dram_rd), .dram_wr(dram_wr), .dram_addr(dram_addr),
        .dram_wdata(dram_wdata), .dram_wchk(dram_wchk), .dram_rdata(dram_rdata), .dram_rchk(dram_rchk),
        .crd_irq(crd_irq), .nxm_err(nxm_err), .ecc_syndrome(ecc_syndrome)
    );

    dec_cmctl #(.NUM_BANKS(16), .BANK_SIZE_CODE(5'h17)) u_dut16 (
        .clk(clk), .rst_n(rst_n),
        .csr_req(csr_req), .csr_wr(csr_wr), .csr_addr(csr_addr), .csr_be(csr_be),
        .csr_wdata(csr_wdata), .csr_hit(c8_hit), .csr_ack(c8_ack), .csr_rdata(c8_rdata),
        .mem_req(1'b0), .mem_wr(1'b0), .mem_addr(30'd0), .mem_be(4'hF),
        .mem_wdata(32'd0), .mem_ack(c8_mem_ack), .mem_rdata(c8_mem_rdata), .mem_err(c8_mem_err),
        .dram_rd(c8_dram_rd), .dram_wr(c8_dram_wr), .dram_addr(c8_dram_addr),
        .dram_wdata(c8_dram_wdata), .dram_wchk(c8_dram_wchk), .dram_rdata(32'd0), .dram_rchk(7'd0),
        .crd_irq(c8_crd_irq), .nxm_err(c8_nxm_err), .ecc_syndrome(c8_syn)
    );

    always #5 clk = ~clk;

    int err_cnt = 0;

    task automatic do_reset();
        rst_n = 1'b0;
        csr_req = 1'b0; csr_wr = 1'b0; csr_be = 4'hF;
        mem_req = 1'b0; mem_wr = 1'b0; mem_be = 4'hF;
        inj_data_xor = 32'd0; inj_chk_xor = 7'd0;
        repeat (2) @(posedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    task automatic csr_write(input logic [29:0] addr, input logic [31:0] data);
        @(negedge clk);
        csr_req = 1'b1; csr_wr = 1'b1; csr_addr = addr; csr_wdata = data; csr_be = 4'hF;
        @(posedge clk);
        if (!csr_hit || !csr_ack) begin
            $display("FAIL: csr_write miss at %08x", addr);
            err_cnt++;
        end
        @(negedge clk);
        csr_req = 1'b0; csr_wr = 1'b0;
    endtask

    task automatic csr_read(input logic [29:0] addr, output logic [31:0] d4, output logic [31:0] d8);
        @(negedge clk);
        csr_req = 1'b1; csr_wr = 1'b0; csr_addr = addr; csr_be = 4'hF;
        #1;
        d4 = csr_rdata;
        d8 = c8_rdata;
        if (!csr_hit || !csr_ack || !c8_hit || !c8_ack) begin
            $display("FAIL: csr_read miss at %08x", addr);
            err_cnt++;
        end
        @(posedge clk);
        @(negedge clk);
        csr_req = 1'b0;
    endtask

    task automatic check_eq(input string name, input logic [31:0] got, input logic [31:0] exp);
        if (got !== exp) begin
            $display("FAIL: %s got=%08x exp=%08x", name, got, exp);
            err_cnt++;
        end
    endtask

    // Reference LFSR for deterministic ECC stress
    logic [31:0] lfsr = 32'hACE1_1234;
    function automatic logic [31:0] next_rand();
        lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
        next_rand = lfsr;
    endfunction

    logic [31:0] v4, v8, wval, rval;
    logic [6:0]  wchk;
    int bit_a, bit_b;

    initial begin
        // 1. CSR reset & SIMH differential values (16m and 64m)
        do_reset();
        csr_read(30'h2008_0100, v4, v8); $display("DIFF16 CMCNF0_RST=%08x", v4);
        csr_read(30'h2008_0140, v4, v8); $display("DIFF16 CMERR_RST=%08x", v4);
        csr_read(30'h2008_0144, v4, v8); $display("DIFF16 CMCSR_RST=%08x", v4);

        csr_write(30'h2008_0100, 32'h8000_0000);
        csr_read(30'h2008_0100, v4, v8); $display("DIFF16 CMCNF0_ENB=%08x", v4);

        for (int b = 0; b < 16; b++) begin
            csr_write(30'h2008_0100 + 30'(b * 4), 32'h0000_0020);
            csr_read(30'h2008_0100 + 30'(b * 4), v4, v8);
            $display("DIFF16 CMCNF%0d_SIZ=%08x", b, v4);
            $display("DIFF64 CMCNF%0d_SIZ=%08x", b, v8);
        end

        csr_write(30'h2008_0100, 32'hFFFF_FFFF);
        csr_read(30'h2008_0100, v4, v8); $display("DIFF16 CMCNF0_MSK=%08x", v4);
        csr_write(30'h2008_0120, 32'hFFFF_FFFF);
        csr_read(30'h2008_0120, v4, v8); $display("DIFF16 CMCNF8_MSK=%08x", v4);
        csr_write(30'h2008_0144, 32'hFFFF_FFFF);
        csr_read(30'h2008_0144, v4, v8); $display("DIFF16 CMCSR_MSK=%08x", v4);
        csr_write(30'h2008_0144, 32'h0000_0000);
        csr_read(30'h2008_0144, v4, v8); $display("DIFF16 CMCSR_CLR=%08x", v4);

        // 2. Enable banks 0..3 at 0 MB, 4 MB, 8 MB, 12 MB; enable CRD_IE
        do_reset();
        for (int b = 0; b < 4; b++) begin
            csr_write(30'h2008_0100 + 30'(b * 4), 32'h8000_0000 | (32'(b) << 22));
        end
        csr_write(30'h2008_0144, 32'h0000_2000); // CRD_IE = 1

        // 3. 100 random words x 39 single-bit flips = 3,900 SBE checks
        for (int w = 0; w < 100; w++) begin
            wval = next_rand();
            @(negedge clk);
            mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0000_0000 + 30'((w & 63) * 4);
            mem_be = 4'hF; mem_wdata = wval;
            #1;
            wchk = dram_wchk;
            @(posedge clk);
            @(negedge clk);
            mem_req = 1'b0; mem_wr = 1'b0;
            // Emit first 16 words for independent Python Hamming oracle verification
            if (w < 16) $display("ECC_ENC %08x %02x", wval, wchk);

            for (int f = 0; f < 39; f++) begin
                // Clear CMERR before each flip test
                csr_write(30'h2008_0140, 32'hE000_0000);
                @(negedge clk);
                inj_data_xor = (f < 32) ? (32'd1 << f) : 32'd0;
                inj_chk_xor  = (f >= 32) ? (7'd1 << (f - 32)) : 7'd0;
                mem_req = 1'b1; mem_wr = 1'b0; mem_addr = 30'h0000_0000 + 30'((w & 63) * 4);
                #1;
                check_eq($sformatf("sbe_w%0d_f%0d_data", w, f), mem_rdata, wval);
                check_eq($sformatf("sbe_w%0d_f%0d_err", w, f), {31'd0, mem_err}, 32'd0);
                @(posedge clk);
                @(negedge clk);
                mem_req = 1'b0; inj_data_xor = 32'd0; inj_chk_xor = 7'd0;
                check_eq($sformatf("sbe_w%0d_f%0d_irq", w, f), {31'd0, crd_irq}, 32'd1);
                csr_read(30'h2008_0140, v4, v8);
                check_eq($sformatf("sbe_w%0d_f%0d_crd", w, f), v4 & 32'hE000_0000, 32'h2000_0000);
            end
        end

        // 4. 500 random double-bit flips verifying RDS + mem_err + fault page capture + FRQ
        for (int t = 0; t < 500; t++) begin
            bit_a = int'(next_rand() % 39);
            bit_b = int'(next_rand() % 38);
            if (bit_b >= bit_a) bit_b++;
            wval = next_rand();
            @(negedge clk);
            mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0040_0008; mem_be = 4'hF; mem_wdata = wval;
            @(posedge clk);
            @(negedge clk);
            mem_req = 1'b0; mem_wr = 1'b0;

            csr_write(30'h2008_0140, 32'hE000_0000);
            @(negedge clk);
            inj_data_xor = ((bit_a < 32) ? (32'd1 << bit_a) : 32'd0) ^ ((bit_b < 32) ? (32'd1 << bit_b) : 32'd0);
            inj_chk_xor  = ((bit_a >= 32) ? (7'd1 << (bit_a - 32)) : 7'd0) ^ ((bit_b >= 32) ? (7'd1 << (bit_b - 32)) : 7'd0);
            mem_req = 1'b1; mem_wr = 1'b0; mem_addr = 30'h0040_0008;
            #1;
            check_eq($sformatf("dbe_%0d_err", t), {31'd0, mem_err}, 32'd1);
            @(posedge clk);
            @(negedge clk);
            mem_req = 1'b0; inj_data_xor = 32'd0; inj_chk_xor = 7'd0;
            csr_read(30'h2008_0140, v4, v8);
            check_eq($sformatf("dbe_%0d_rds", t), v4 & 32'hE000_0000, 32'h8000_0000);
            check_eq($sformatf("dbe_%0d_pg", t), (v4 >> 9) & 32'h000F_FFFF, 32'h0000_2000);
        end

        // FRQ check: trigger SBE right after pending RDS
        @(negedge clk);
        inj_data_xor = 32'h0000_0001; mem_req = 1'b1; mem_wr = 1'b0; mem_addr = 30'h0040_0008;
        @(posedge clk);
        @(negedge clk);
        mem_req = 1'b0; inj_data_xor = 32'd0;
        csr_read(30'h2008_0140, v4, v8);
        check_eq("frq_multi_err", v4 & 32'hE000_0000, 32'hE000_0000);

        // 5. Diagnostic check-bit write (CMCSR[12]=1)
        csr_write(30'h2008_0144, 32'h0000_1055);
        @(negedge clk);
        mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0000_0040; mem_be = 4'hF; mem_wdata = 32'h1234_5678;
        #1;
        check_eq("diag_chk_out", {25'd0, dram_wchk}, 32'h0000_0055);
        @(posedge clk);
        @(negedge clk);
        mem_req = 1'b0; mem_wr = 1'b0;
        csr_write(30'h2008_0144, 32'h0000_0000);

        // 6. Partial-byte RMW: clean, SBE (corrects & writes back), DBE (aborts writeback)
        @(negedge clk);
        mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0000_0080; mem_be = 4'hF; mem_wdata = 32'h1122_3344;
        @(posedge clk);
        @(negedge clk);
        mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0000_0080; mem_be = 4'b0010; mem_wdata = 32'h0000_AA00;
        @(posedge clk);
        @(negedge clk);
        mem_req = 1'b1; mem_wr = 1'b0; mem_addr = 30'h0000_0080; mem_be = 4'hF;
        #1;
        check_eq("rmw_clean", mem_rdata, 32'h1122_AA44);
        @(posedge clk);
        // SBE during RMW corrects bit 0 and writes back clean word
        @(negedge clk);
        inj_data_xor = 32'h0000_0001;
        mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0000_0080; mem_be = 4'b1000; mem_wdata = 32'hCC00_0000;
        #1;
        check_eq("rmw_sbe_wr_en", {31'd0, dram_wr}, 32'd1);
        @(posedge clk);
        @(negedge clk);
        inj_data_xor = 32'd0; mem_req = 1'b1; mem_wr = 1'b0; mem_addr = 30'h0000_0080; mem_be = 4'hF;
        #1;
        check_eq("rmw_sbe_res", mem_rdata, 32'hCC22_AA44);
        @(posedge clk);
        // DBE during RMW aborts writeback and preserves prior DRAM word
        @(negedge clk);
        inj_data_xor = 32'h0000_0003;
        mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0000_0080; mem_be = 4'b0001; mem_wdata = 32'h0000_00FF;
        #1;
        check_eq("rmw_dbe_abort", {31'd0, dram_wr}, 32'd0);
        check_eq("rmw_dbe_err", {31'd0, mem_err}, 32'd1);
        @(posedge clk);
        @(negedge clk);
        inj_data_xor = 32'd0; mem_req = 1'b1; mem_wr = 1'b0; mem_addr = 30'h0000_0080; mem_be = 4'hF;
        #1;
        rval = mem_rdata;
        check_eq("rmw_dbe_preserved", rval, 32'hCC22_AA44);
        @(posedge clk);

        // 7. Unmapped bank NXM error
        @(negedge clk);
        mem_req = 1'b1; mem_wr = 1'b1; mem_addr = 30'h0100_0000; mem_be = 4'hF; mem_wdata = 32'hBAD0_0000;
        #1;
        check_eq("nxm_err_flag", {31'd0, nxm_err}, 32'd1);
        check_eq("nxm_mem_err", {31'd0, mem_err}, 32'd1);
        check_eq("nxm_no_dram_wr", {31'd0, dram_wr}, 32'd0);
        @(posedge clk);
        @(negedge clk);
        mem_req = 1'b0;

        if (err_cnt != 0) begin
            $display("TB_DEC_CMCTL FAILED (%0d errors)", err_cnt);
            $finish(1);
        end
        $display("TB_DEC_CMCTL STRESS PASSED (3900 SBE + 500 DBE + diag + RMW + NXM)");
        $finish(0);
    end
endmodule
