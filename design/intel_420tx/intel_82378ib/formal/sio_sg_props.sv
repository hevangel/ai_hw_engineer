// Scatter/gather engine handshakes and state rules, for any register writes,
// memory and DMA activity.
module sio_sg_props (input logic clk);
    (* anyseq *) logic        we, xfer_done, xfer_tc, hlda, pci_busy;
    (* anyseq *) logic        m_done, op_done;
    (* anyseq *) logic [7:2]  offset;
    (* anyseq *) logic [3:0]  be;
    (* anyseq *) logic [31:0] wdata, m_rdata;
    (* anyseq *) logic [2:0]  ch;

    logic        rst_n = 1'b0, past = 1'b0;
    logic [31:0] rdata, m_addr, op_addr;
    logic        busy, quiet, irq, fetching, m_req, op_req, op_stop, op_unmask;
    logic [2:0]  op_ch;
    logic [15:0] op_count;

    sio_sg dut (.*);

    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // the PCI master and the loader answer only what was asked
        if (m_done) assume (past && $past(m_req));
        if (op_done) assume (past && $past(op_req));
        if (rst_n) begin
            if (m_req || op_req) assert (busy);     // DMA is held off the bus
            assert (!(m_req && op_req));
            if (op_req) assert (op_ch != 3'd4);
            if (m_req) assert (m_addr[1:0] == 2'b00);
        end
        if (past) begin
            // work starts only with DMA and the PCI target off the bus
            if ($rose(m_req) && !$past(m_done))
                assert ($past(!hlda && !pci_busy));
            if ($rose(op_req) && !$past(m_done))
                assert ($past(!hlda && !pci_busy));
            if ($past(op_req) && !op_done) assert (op_req && $stable(op_ch));
            if ($past(m_req) && !m_done) assert (m_req);
        end
        cover (past && irq);
        cover (past && op_req && op_unmask && !op_stop);
        cover (past && op_req && op_stop);
        cover (past && quiet);
    end
endmodule
