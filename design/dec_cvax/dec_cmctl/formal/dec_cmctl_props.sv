module dec_cmctl_props (
    input logic        clk,
    input logic        csr_req,
    input logic        csr_wr,
    input logic [29:0] csr_addr,
    input logic [3:0]  csr_be,
    input logic [31:0] csr_wdata,
    input logic        mem_req,
    input logic        mem_wr,
    input logic [29:0] mem_addr,
    input logic [3:0]  mem_be,
    input logic [31:0] mem_wdata,
    input logic [31:0] dram_rdata,
    input logic [6:0]  dram_rchk
);
    import dec_cmctl_pkg::*;

    logic rst_n = 1'b0;
    logic [2:0] cyc = 3'd0;
    always_ff @(posedge clk) begin
        if (cyc < 3'd1) begin
            cyc   <= cyc + 3'd1;
            rst_n <= 1'b0;
        end else begin
            rst_n <= 1'b1;
        end
    end

    logic        csr_hit, csr_ack;
    logic [31:0] csr_rdata;
    logic        mem_ack, mem_err;
    logic [31:0] mem_rdata;
    logic        dram_rd, dram_wr;
    logic [29:0] dram_addr;
    logic [31:0] dram_wdata;
    logic [6:0]  dram_wchk;
    logic        crd_irq, nxm_err;
    logic [6:0]  ecc_syndrome;

    dec_cmctl #(.NUM_BANKS(4), .BANK_SIZE_CODE(5'h17)) u_dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .csr_req      (csr_req),
        .csr_wr       (csr_wr),
        .csr_addr     (csr_addr),
        .csr_be       (csr_be),
        .csr_wdata    (csr_wdata),
        .csr_hit      (csr_hit),
        .csr_ack      (csr_ack),
        .csr_rdata    (csr_rdata),
        .mem_req      (mem_req),
        .mem_wr       (mem_wr),
        .mem_addr     (mem_addr),
        .mem_be       (mem_be),
        .mem_wdata    (mem_wdata),
        .mem_ack      (mem_ack),
        .mem_rdata    (mem_rdata),
        .mem_err      (mem_err),
        .dram_rd      (dram_rd),
        .dram_wr      (dram_wr),
        .dram_addr    (dram_addr),
        .dram_wdata   (dram_wdata),
        .dram_wchk    (dram_wchk),
        .dram_rdata   (dram_rdata),
        .dram_rchk    (dram_rchk),
        .crd_irq      (crd_irq),
        .nxm_err      (nxm_err),
        .ecc_syndrome (ecc_syndrome)
    );

    logic past_valid = 1'b0;
    logic prev_rst_n = 1'b0;
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        prev_rst_n <= rst_n;
    end

    always_comb begin
        if (rst_n) begin
            assert (csr_ack == csr_hit);
            assert (mem_ack == mem_req);

            if (past_valid && !prev_rst_n) begin
                assert (u_dut.cmcsr_q == 32'd0);
                assert (!u_dut.cmerr_rds_q && !u_dut.cmerr_frq_q && !u_dut.cmerr_crd_q);
                assert (u_dut.cmcnf_q[0] == 32'd0);
                assert (u_dut.cmcnf_siz_q[0] == 5'd0);
            end

            // Unpopulated bank size code is always 0
            for (int i = 4; i < CMCTL_MAX_BANKS; i++) begin
                assert (u_dut.cmcnf_siz_q[i] == 5'd0);
            end
            // Populated bank size code is either 0 (unsensed) or 5'h17
            for (int i = 0; i < 4; i++) begin
                assert ((u_dut.cmcnf_siz_q[i] == 5'd0) || (u_dut.cmcnf_siz_q[i] == 5'h17));
            end

            // Cover non-vacuous scenarios
            cover (u_dut.cmcnf_siz_q[0] == 5'h17 && u_dut.cmcnf_siz_q[4] == 5'd0);
            cover (u_dut.cmerr_crd_q && crd_irq);
            cover (u_dut.cmerr_rds_q && mem_err && u_dut.is_rmw && !dram_wr);
            cover (u_dut.cmerr_frq_q);
            cover (u_dut.cmcsr_q[CMCSR_DIAG_EN_BIT] && dram_wr && (dram_wchk == u_dut.cmcsr_q[6:0]));
            cover (nxm_err);
        end
    end

    wire _unused = &{1'b0, csr_rdata, mem_rdata, dram_addr, dram_wdata, dram_rd, ecc_syndrome};
endmodule
