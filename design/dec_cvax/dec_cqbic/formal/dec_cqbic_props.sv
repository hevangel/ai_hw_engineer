module dec_cqbic_props (
    input logic        clk,
    input logic        pwr_ok,
    input logic        cpu_req,
    input logic        cpu_wr,
    input logic [29:0] cpu_addr,
    input logic [3:0]  cpu_be,
    input logic [31:0] cpu_wdata,
    input logic        q22m_ack,
    input logic [31:0] q22m_rdata,
    input logic        q22m_nxm,
    input logic        dma_req,
    input logic        dma_wr,
    input logic [21:0] dma_qaddr,
    input logic [3:0]  dma_be,
    input logic [31:0] dma_wdata,
    input logic        mem_ack,
    input logic [31:0] mem_rdata,
    input logic        mem_err,
    input logic [3:0]  br_irq
);
    import dec_cqbic_pkg::*;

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

    logic        cpu_hit, cpu_ack, cpu_err;
    logic [31:0] cpu_rdata;
    logic        q22m_req, q22m_wr, q22m_io;
    logic [21:0] q22m_addr;
    logic [3:0]  q22m_be;
    logic [31:0] q22m_wdata;
    logic        dma_ack, dma_err;
    logic [31:0] dma_rdata;
    logic        mem_req, mem_wr;
    logic [29:0] mem_addr;
    logic [3:0]  mem_be;
    logic [31:0] mem_wdata;
    logic        cpu_irq_valid;
    logic [4:0]  cpu_irq_ipl;

    dec_cqbic u_dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .pwr_ok        (pwr_ok),
        .cpu_req       (cpu_req),
        .cpu_wr        (cpu_wr),
        .cpu_addr      (cpu_addr),
        .cpu_be        (cpu_be),
        .cpu_wdata     (cpu_wdata),
        .cpu_hit       (cpu_hit),
        .cpu_ack       (cpu_ack),
        .cpu_rdata     (cpu_rdata),
        .cpu_err       (cpu_err),
        .q22m_req      (q22m_req),
        .q22m_wr       (q22m_wr),
        .q22m_io       (q22m_io),
        .q22m_addr     (q22m_addr),
        .q22m_be       (q22m_be),
        .q22m_wdata    (q22m_wdata),
        .q22m_ack      (q22m_ack),
        .q22m_rdata    (q22m_rdata),
        .q22m_nxm      (q22m_nxm),
        .dma_req       (dma_req),
        .dma_wr        (dma_wr),
        .dma_qaddr     (dma_qaddr),
        .dma_be        (dma_be),
        .dma_wdata     (dma_wdata),
        .dma_ack       (dma_ack),
        .dma_rdata     (dma_rdata),
        .dma_err       (dma_err),
        .mem_req       (mem_req),
        .mem_wr        (mem_wr),
        .mem_addr      (mem_addr),
        .mem_be        (mem_be),
        .mem_wdata     (mem_wdata),
        .mem_ack       (mem_ack),
        .mem_rdata     (mem_rdata),
        .mem_err       (mem_err),
        .br_irq        (br_irq),
        .cpu_irq_valid (cpu_irq_valid),
        .cpu_irq_ipl   (cpu_irq_ipl)
    );

    logic past_valid = 1'b0;
    logic prev_rst_n = 1'b0;
    logic prev_qnxm  = 1'b0;
    logic prev_qbm   = 1'b0;
    logic prev_dmam  = 1'b0;
    logic prev_ev_qnxm = 1'b0;
    logic prev_ev_qbm  = 1'b0;
    logic prev_ev_dmam = 1'b0;

    always_ff @(posedge clk) begin
        past_valid   <= 1'b1;
        prev_rst_n   <= rst_n;
        prev_qnxm    <= u_dut.dser_q[DSER_QNXM_BIT];
        prev_qbm     <= u_dut.dser_q[DSER_QBM_BIT];
        prev_dmam    <= u_dut.dser_q[DSER_DMAM_BIT];
        prev_ev_qnxm <= rst_n && (u_dut.hit_q22_io || u_dut.hit_q22_mem) && q22m_ack && q22m_nxm;
        prev_ev_qbm  <= rst_n && (((u_dut.dma_state_q == 2'd0) && dma_req && !u_dut.ipcr_q[IPCR_LMEAE_BIT]) ||
                                  ((u_dut.dma_state_q == 2'd1) && mem_ack && (mem_err || !mem_rdata[31])));
        prev_ev_dmam <= rst_n && (u_dut.dma_state_q == 2'd2) && mem_ack && mem_err;
    end

    always_comb begin
        if (rst_n) begin
            if (past_valid && !prev_rst_n) begin
                assert (u_dut.scr_rw_q == 32'd0);
                assert (u_dut.dser_q == 32'd0);
                assert (u_dut.qbear_q == 32'd0);
                assert (u_dut.dear_q == 32'd0);
                assert (u_dut.qbmbr_q == 32'd0);
                assert (u_dut.ipcr_q == 16'd0);
            end

            // DSER bits never rise spontaneously without a matching error event
            if (past_valid && prev_rst_n) begin
                if (!prev_qnxm && !prev_ev_qnxm) assert (!u_dut.dser_q[DSER_QNXM_BIT]);
                if (!prev_qbm  && !prev_ev_qbm)  assert (!u_dut.dser_q[DSER_QBM_BIT]);
                if (!prev_dmam && !prev_ev_dmam) assert (!u_dut.dser_q[DSER_DMAM_BIT]);
            end

            // Non-vacuity covers
            cover (u_dut.dma_state_q == 2'd2 && dma_ack && !dma_err);
            cover (u_dut.dma_state_q == 2'd0 && dma_req && !u_dut.ipcr_q[IPCR_LMEAE_BIT] && dma_err);
            cover (u_dut.dma_state_q == 2'd1 && mem_ack && !mem_rdata[31] && dma_err);
            cover (u_dut.dser_q[DSER_DMAM_BIT]);
            cover (u_dut.dser_q[DSER_QNXM_BIT]);
            cover (u_dut.hit_map && !u_dut.dma_owns_mem && mem_req && (u_dut.qbmbr_q != 32'd0));
            cover (br_irq[3] && br_irq[0] && cpu_irq_ipl == IPL_BR7);
        end
    end

    wire _unused = &{1'b0, cpu_hit, cpu_ack, cpu_err, cpu_rdata, q22m_req, q22m_wr, q22m_io,
                     q22m_addr, q22m_be, q22m_wdata, dma_rdata, mem_wr, mem_addr, mem_be, mem_wdata,
                     cpu_irq_valid};
endmodule
