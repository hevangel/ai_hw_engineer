module tb_dec_cqbic;
    import dec_cqbic_pkg::*;

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        pwr_ok = 1'b1;

    logic        cpu_req = 1'b0, cpu_wr = 1'b0;
    logic [29:0] cpu_addr = 30'd0;
    logic [3:0]  cpu_be = 4'hF;
    logic [31:0] cpu_wdata = 32'd0;
    logic        cpu_hit, cpu_ack, cpu_err;
    logic [31:0] cpu_rdata;

    logic        q22m_req, q22m_wr, q22m_io;
    logic [21:0] q22m_addr;
    logic [3:0]  q22m_be;
    logic [31:0] q22m_wdata;
    logic        q22m_ack = 1'b0;
    logic [31:0] q22m_rdata = 32'd0;
    logic        q22m_nxm = 1'b0;

    logic        dma_req = 1'b0, dma_wr = 1'b0;
    logic [21:0] dma_qaddr = 22'd0;
    logic [3:0]  dma_be = 4'hF;
    logic [31:0] dma_wdata = 32'd0;
    logic        dma_ack, dma_err;
    logic [31:0] dma_rdata;

    logic        mem_req, mem_wr;
    logic [29:0] mem_addr;
    logic [3:0]  mem_be;
    logic [31:0] mem_wdata;
    logic        mem_ack;
    logic [31:0] mem_rdata;
    logic        mem_err;

    logic [3:0]  br_irq = 4'd0;
    logic        cpu_irq_valid;
    logic [4:0]  cpu_irq_ipl;

    dec_cqbic u_dut (
        .clk(clk), .rst_n(rst_n), .pwr_ok(pwr_ok),
        .cpu_req(cpu_req), .cpu_wr(cpu_wr), .cpu_addr(cpu_addr), .cpu_be(cpu_be),
        .cpu_wdata(cpu_wdata), .cpu_hit(cpu_hit), .cpu_ack(cpu_ack), .cpu_rdata(cpu_rdata), .cpu_err(cpu_err),
        .q22m_req(q22m_req), .q22m_wr(q22m_wr), .q22m_io(q22m_io), .q22m_addr(q22m_addr),
        .q22m_be(q22m_be), .q22m_wdata(q22m_wdata), .q22m_ack(q22m_ack), .q22m_rdata(q22m_rdata), .q22m_nxm(q22m_nxm),
        .dma_req(dma_req), .dma_wr(dma_wr), .dma_qaddr(dma_qaddr), .dma_be(dma_be),
        .dma_wdata(dma_wdata), .dma_ack(dma_ack), .dma_rdata(dma_rdata), .dma_err(dma_err),
        .mem_req(mem_req), .mem_wr(mem_wr), .mem_addr(mem_addr), .mem_be(mem_be),
        .mem_wdata(mem_wdata), .mem_ack(mem_ack), .mem_rdata(mem_rdata), .mem_err(mem_err),
        .br_irq(br_irq), .cpu_irq_valid(cpu_irq_valid), .cpu_irq_ipl(cpu_irq_ipl)
    );

    always #5 clk = ~clk;

    // Simple behavioral system memory backing 0x00080000..0x000800FF (map table) and 0x00100000..0x001000FF (DMA buf)
    logic [31:0] map_ram [0:63];
    logic [31:0] buf_ram [0:63];
    logic        force_mem_err = 1'b0;
    logic        mem_delay_en  = 1'b0;

    assign mem_ack = mem_req && !mem_delay_en;
    assign mem_err = mem_req && (force_mem_err || ((mem_addr[29:8] != 22'h000800) && (mem_addr[29:8] != 22'h001000)));
    assign mem_rdata = (mem_addr[29:8] == 22'h000800) ? map_ram[mem_addr[7:2]] :
                       (mem_addr[29:8] == 22'h001000) ? buf_ram[mem_addr[7:2]] : 32'd0;

    always_ff @(posedge clk) begin
        if (mem_req && mem_wr && !mem_err && !mem_delay_en) begin
            if (mem_addr[29:8] == 22'h000800) map_ram[mem_addr[7:2]] <= mem_wdata;
            if (mem_addr[29:8] == 22'h001000) buf_ram[mem_addr[7:2]] <= mem_wdata;
        end
    end

    int err_cnt = 0;

    task automatic do_reset();
        rst_n = 1'b0;
        pwr_ok = 1'b1;
        cpu_req = 1'b0; cpu_wr = 1'b0; cpu_be = 4'hF;
        q22m_ack = 1'b0; q22m_nxm = 1'b0; q22m_rdata = 32'd0;
        dma_req = 1'b0; dma_wr = 1'b0; dma_be = 4'hF;
        force_mem_err = 1'b0; mem_delay_en = 1'b0;
        br_irq = 4'd0;
        repeat (2) @(posedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    task automatic cpu_write(input logic [29:0] addr, input logic [31:0] data, input logic [3:0] be = 4'hF);
        @(negedge clk);
        cpu_req = 1'b1; cpu_wr = 1'b1; cpu_addr = addr; cpu_wdata = data; cpu_be = be;
        @(posedge clk);
        if (!cpu_hit || !cpu_ack) begin
            $display("FAIL: cpu_write miss/no-ack at %08x", addr);
            err_cnt++;
        end
        @(negedge clk);
        cpu_req = 1'b0; cpu_wr = 1'b0;
    endtask

    task automatic cpu_read(input logic [29:0] addr, output logic [31:0] data);
        @(negedge clk);
        cpu_req = 1'b1; cpu_wr = 1'b0; cpu_addr = addr; cpu_be = 4'hF;
        #1;
        data = cpu_rdata;
        if (!cpu_hit || !cpu_ack) begin
            $display("FAIL: cpu_read miss/no-ack at %08x", addr);
            err_cnt++;
        end
        @(posedge clk);
        @(negedge clk);
        cpu_req = 1'b0;
    endtask

    task automatic check_eq(input string name, input logic [31:0] got, input logic [31:0] exp);
        if (got !== exp) begin
            $display("FAIL: %s got=%08x exp=%08x", name, got, exp);
            err_cnt++;
        end
    endtask

    logic [31:0] v;

    initial begin
        // 1. SIMH KA655 differential CSR & QBMBR map aliasing checks
        do_reset();
        cpu_read(CQBIC_ADDR_SCR, v);   $display("DIFF SCR_RST=%08x", v);
        cpu_read(CQBIC_ADDR_DSER, v);  $display("DIFF DSER_RST=%08x", v);
        cpu_read(CQBIC_ADDR_QBEAR, v); $display("DIFF QBEAR_RST=%08x", v);
        cpu_read(CQBIC_ADDR_DEAR, v);  $display("DIFF DEAR_RST=%08x", v);
        cpu_read(CQBIC_ADDR_QBMBR, v); $display("DIFF QBMBR_RST=%08x", v);
        cpu_read(CQBIC_ADDR_IPCR, v);  $display("DIFF IPCR_RST=%08x", v & 32'hFFFF);

        cpu_write(CQBIC_ADDR_SCR, 32'hFFFF_FFFF);
        cpu_read(CQBIC_ADDR_SCR, v);   $display("DIFF SCR_MSK=%08x", v);
        cpu_write(CQBIC_ADDR_SCR, 32'h0000_0000);
        cpu_read(CQBIC_ADDR_SCR, v);   $display("DIFF SCR_CLR=%08x", v);
        cpu_write(CQBIC_ADDR_SCR, 32'h0000_0004);
        cpu_read(CQBIC_ADDR_SCR, v);   $display("DIFF SCR_B2=%08x", v);
        cpu_write(CQBIC_ADDR_SCR, 32'h0000_0008);
        cpu_read(CQBIC_ADDR_SCR, v);   $display("DIFF SCR_B3=%08x", v);
        cpu_write(CQBIC_ADDR_SCR, 32'h0000_4000);
        cpu_read(CQBIC_ADDR_SCR, v);   $display("DIFF SCR_B14=%08x", v);

        cpu_write(CQBIC_ADDR_QBMBR, 32'hFFFF_FFFF);
        cpu_read(CQBIC_ADDR_QBMBR, v); $display("DIFF QBMBR_MSK=%08x", v);
        cpu_write(CQBIC_ADDR_IPCR, 32'h0000_FFFF, 4'b0011);
        cpu_read(CQBIC_ADDR_IPCR, v);  $display("DIFF IPCR_MSK=%08x", v & 32'hFFFF);

        // QBMBR map-window aliasing (QBMBR=0x00080000, write 0x80005678 to 0x20088008)
        cpu_write(CQBIC_ADDR_QBMBR, 32'h0008_0000);
        cpu_write(30'h2008_8008, 32'h8000_5678);
        cpu_read(30'h2008_8008, v);    $display("DIFF MAP_ALIAS=%08x", v);
        check_eq("map_ram_backing", map_ram[2], 32'h8000_5678);
        $display("DIFF RAM_ALIAS=%08x", map_ram[2]);

        // 2. Q22 I/O and memory forwarding + QNXM
        @(negedge clk);
        cpu_req = 1'b1; cpu_wr = 1'b1; cpu_addr = 30'h2000_0400; cpu_wdata = 32'hCAFE_BABE; cpu_be = 4'hF;
        q22m_ack = 1'b1; q22m_nxm = 1'b0; #1;
        check_eq("q22_io_req", {31'd0, q22m_req}, 32'd1);
        check_eq("q22_io_flag", {31'd0, q22m_io}, 32'd1);
        check_eq("q22_io_addr", {10'd0, q22m_addr}, 32'h003F_E400);
        check_eq("q22_io_wdata", q22m_wdata, 32'hCAFE_BABE);
        @(posedge clk);

        @(negedge clk);
        cpu_req = 1'b1; cpu_wr = 1'b0; cpu_addr = 30'h3001_2340;
        q22m_ack = 1'b1; q22m_nxm = 1'b0; q22m_rdata = 32'h1357_9BDF; #1;
        check_eq("q22_mem_req", {31'd0, q22m_req}, 32'd1);
        check_eq("q22_mem_io", {31'd0, q22m_io}, 32'd0);
        check_eq("q22_mem_addr", {10'd0, q22m_addr}, 32'h0001_2340);
        check_eq("q22_mem_rdata", cpu_rdata, 32'h1357_9BDF);
        @(posedge clk);

        // QNXM fault
        @(negedge clk);
        cpu_req = 1'b1; cpu_wr = 1'b0; cpu_addr = 30'h3002_0004;
        q22m_ack = 1'b1; q22m_nxm = 1'b1; #1;
        check_eq("q22_nxm_err", {31'd0, cpu_err}, 32'd1);
        @(posedge clk);
        @(negedge clk);
        cpu_req = 1'b0; q22m_ack = 1'b0; q22m_nxm = 1'b0;
        cpu_read(CQBIC_ADDR_DSER, v);  check_eq("dser_qnxm", v, 32'h0000_0080);
        cpu_read(CQBIC_ADDR_QBEAR, v); check_eq("qbear_qnxm", v, 32'h0002_0004);
        cpu_write(CQBIC_ADDR_DSER, 32'h0000_0080);
        cpu_read(CQBIC_ADDR_DSER, v);  check_eq("dser_qnxm_clr", v, 32'd0);

        // 3. DMA scatter-gather: LMEAE=0 abort
        cpu_write(CQBIC_ADDR_IPCR, 32'h0000_0000, 4'b0011);
        @(negedge clk);
        dma_req = 1'b1; dma_wr = 1'b1; dma_qaddr = 22'h0004_04; dma_wdata = 32'hDEAD_C0DE; #1;
        check_eq("dma_lmeae0_ack", {31'd0, dma_ack}, 32'd1);
        check_eq("dma_lmeae0_err", {31'd0, dma_err}, 32'd1);
        check_eq("dma_lmeae0_nomem", {31'd0, mem_req}, 32'd0);
        @(posedge clk);
        @(negedge clk); dma_req = 1'b0;
        cpu_read(CQBIC_ADDR_DSER, v);  check_eq("dser_qbm_lmeae0", v, 32'h0000_0020);
        cpu_read(CQBIC_ADDR_QBEAR, v); check_eq("qbear_lmeae0", v, 32'h0000_0404);
        cpu_write(CQBIC_ADDR_DSER, 32'h0000_0020);

        // 4. DMA valid map write & read (page 2 -> PFN 0x800 => phys 0x0010_0000)
        // Map entry index 2 = Q22 addr 0x000400..0x0005FF (dma_qaddr[21:9]=2, offset 0x0008)
        cpu_write(30'h2008_8008, 32'h8000_0800); // valid=1, PFN=0x800 -> 0x00100000
        cpu_write(CQBIC_ADDR_IPCR, 32'h0000_0020, 4'b0011); // LMEAE=1
        // Also verify CPU stalls when DMA holds memory bus
        @(negedge clk);
        dma_req = 1'b1; dma_wr = 1'b1; dma_qaddr = 22'h0004_10; dma_be = 4'hF; dma_wdata = 32'h55AA_F00D;
        @(posedge clk); // IDLE -> MAP_RD
        @(negedge clk);
        dma_req = 1'b0;
        cpu_req = 1'b1; cpu_wr = 1'b0; cpu_addr = 30'h2008_8008; #1;
        check_eq("cpu_stall_dma_map", {31'd0, cpu_ack}, 32'd0);
        @(posedge clk); // MAP_RD -> MEM_ACC
        #1;
        check_eq("dma_wr_phys_addr", {2'd0, mem_addr}, 32'h0010_0010);
        check_eq("cpu_stall_dma_mem", {31'd0, cpu_ack}, 32'd0);
        @(posedge clk); // MEM_ACC -> IDLE (writes buf_ram[4])
        @(negedge clk);
        cpu_req = 1'b0;
        check_eq("dma_buf_written", buf_ram[4], 32'h55AA_F00D);

        // DMA read back
        @(negedge clk);
        dma_req = 1'b1; dma_wr = 1'b0; dma_qaddr = 22'h0004_10;
        @(posedge clk); // IDLE -> MAP_RD
        @(negedge clk); dma_req = 1'b0;
        @(posedge clk); // MAP_RD -> MEM_ACC
        #1;
        check_eq("dma_rd_ack", {31'd0, dma_ack}, 32'd1);
        check_eq("dma_rd_err", {31'd0, dma_err}, 32'd0);
        check_eq("dma_rd_data", dma_rdata, 32'h55AA_F00D);
        @(posedge clk);

        // 5. DMA invalid map entry fault (map[31] == 0 at index 3 = Q22 addr 0x000600)
        cpu_write(30'h2008_800C, 32'h0000_0800);
        @(negedge clk);
        dma_req = 1'b1; dma_wr = 1'b0; dma_qaddr = 22'h0006_20;
        @(posedge clk); // IDLE -> MAP_RD
        @(negedge clk); dma_req = 1'b0; #1;
        check_eq("dma_inv_ack", {31'd0, dma_ack}, 32'd1);
        check_eq("dma_inv_err", {31'd0, dma_err}, 32'd1);
        @(posedge clk);
        cpu_read(CQBIC_ADDR_DSER, v);  check_eq("dser_qbm_inv", v, 32'h0000_0020);
        cpu_read(CQBIC_ADDR_QBEAR, v); check_eq("qbear_inv", v, 32'h0000_0620);
        cpu_write(CQBIC_ADDR_DSER, 32'h0000_0020);

        // 6. DMA system memory error (DMAM + DEAR)
        cpu_write(30'h2008_8010, 32'h8000_0900); // unbacked phys 0x00120000 -> mem_err=1
        @(negedge clk);
        dma_req = 1'b1; dma_wr = 1'b0; dma_qaddr = 22'h0008_04;
        @(posedge clk); // IDLE -> MAP_RD
        @(negedge clk); dma_req = 1'b0;
        @(posedge clk); // MAP_RD -> MEM_ACC
        #1;
        check_eq("dma_dmam_err", {31'd0, dma_err}, 32'd1);
        @(posedge clk);
        cpu_read(CQBIC_ADDR_DSER, v); check_eq("dser_dmam", v, 32'h0000_0010);
        cpu_read(CQBIC_ADDR_DEAR, v); check_eq("dear_dmam", v, 32'h0012_0004);
        cpu_write(CQBIC_ADDR_DSER, 32'h0000_0010);

        // 7. BR4-BR7 interrupt priority encoder (all 16 combinations)
        for (int m = 0; m < 16; m++) begin
            @(negedge clk);
            br_irq = m[3:0]; #1;
            if (m == 0) begin
                check_eq("irq_none_v", {31'd0, cpu_irq_valid}, 32'd0);
                check_eq("irq_none_ipl", {27'd0, cpu_irq_ipl}, 32'd0);
            end else if (m[3]) begin
                check_eq("irq_br7", {27'd0, cpu_irq_ipl}, 32'h17);
            end else if (m[2]) begin
                check_eq("irq_br6", {27'd0, cpu_irq_ipl}, 32'h16);
            end else if (m[1]) begin
                check_eq("irq_br5", {27'd0, cpu_irq_ipl}, 32'h15);
            end else begin
                check_eq("irq_br4", {27'd0, cpu_irq_ipl}, 32'h14);
            end
        end

        if (err_cnt != 0) begin
            $display("TB_DEC_CQBIC FAILED (%0d errors)", err_cnt);
            $finish(1);
        end
        $display("TB_DEC_CQBIC DIRECTED PASSED");
        $finish(0);
    end
endmodule
