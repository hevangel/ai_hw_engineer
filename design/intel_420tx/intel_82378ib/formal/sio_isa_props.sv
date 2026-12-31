// ISA ownership and command rules of sio_isa, for any inputs.
module sio_isa_props (input logic clk);
    (* anyseq *) logic [7:0]  icd, icrt, dma_dack_n;
    (* anyseq *) logic        req, we, mem, word, pci_busy, refresh_req, hrq;
    (* anyseq *) logic [23:0] addr;
    (* anyseq *) logic [15:0] wdata, sd_i;
    (* anyseq *) logic        dma_memr_n, dma_memw_n, dma_ior_n, dma_iow_n,
                              dma_word, dma_to_pci, dma_eop, dma_done, m_done,
                              dma_quiet, sg_busy,
                              mem_ack, dma_half, pci_want, pci_served, nmi,
                              other_dreq, xref,
                              memcs16_n, iocs16_n, iochrdy, zerows_n;
    (* anyseq *) logic [31:0] dma_addr, m_rdata;
    (* anyseq *) logic [1:0]  dma_timing;

    logic        rst_n = 1'b0, past = 1'b0;
    logic        preempt, refreshing;
    logic        sysclk_tick;
    logic        ack, refresh_done, hlda, dma_ready, m_req, m_we;
    logic [15:0] rdata, sd_o;
    logic [31:0] m_addr, m_wdata;
    logic [3:0]  m_be;
    logic        sysclk, bale, aen, sbhe_n, memr_n, memw_n, smemr_n, smemw_n,
                 ior_n, iow_n, refresh_n, tc;
    logic [23:0] sa;
    logic [1:0]  sd_oe;
    logic [7:0]  dack_n;

    sio_isa dut (.*);

    logic memc, ioc;
    assign memc = !memr_n || !memw_n;
    assign ioc  = !ior_n || !iow_n;

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // the target holds its request unchanged until it is acknowledged
        if (past && $past(req && !ack))
            assume (req && $stable({we, mem, word, addr, wdata}));
        if (rst_n) begin
            assert (memr_n || memw_n);
            assert (ior_n || iow_n);
            if (!aen) assert (!(memc && ioc));      // only DMA moves both
            if (ack) assert (!hlda);
            if (!refresh_n) assert (aen && !ioc);
            if (m_req) assert (hlda);
            if (dma_ready) assert (hlda);
            if (refreshing) assert (!refresh_n);
        end
        if (past) begin
            if ($past(hlda && hrq)) assert (hlda);  // never taken away
            if ($rose(hlda)) assert ($past(!pci_busy && !sg_busy));
            // preemption belongs to a DMA service
            if (preempt) assert (hlda || $past(hlda));
            // the master request is held until it completes
            if ($past(m_req && !m_done)) assert (m_req && $stable(m_addr));
        end
        cover (past && ack);
        cover (past && refresh_done);
        cover (past && dma_ready && !dma_to_pci);
        cover (past && m_req && m_we);
        cover (past && preempt);
        cover (past && refreshing && hlda);
    end
endmodule
