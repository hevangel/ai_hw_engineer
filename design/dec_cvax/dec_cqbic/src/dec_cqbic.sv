module dec_cqbic (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        pwr_ok,

    // CVAX CPU bus side (30-bit physical address)
    input  logic        cpu_req,
    input  logic        cpu_wr,
    input  logic [29:0] cpu_addr,
    input  logic [3:0]  cpu_be,
    input  logic [31:0] cpu_wdata,
    output logic        cpu_hit,
    output logic        cpu_ack,
    output logic [31:0] cpu_rdata,
    output logic        cpu_err,

    // Q22 master port (CPU -> Q22 I/O or Q22 memory)
    output logic        q22m_req,
    output logic        q22m_wr,
    output logic        q22m_io,
    output logic [21:0] q22m_addr,
    output logic [3:0]  q22m_be,
    output logic [31:0] q22m_wdata,
    input  logic        q22m_ack,
    input  logic [31:0] q22m_rdata,
    input  logic        q22m_nxm,

    // Q22 DMA slave port (Q22 device -> system memory via scatter-gather map)
    input  logic        dma_req,
    input  logic        dma_wr,
    input  logic [21:0] dma_qaddr,
    input  logic [3:0]  dma_be,
    input  logic [31:0] dma_wdata,
    output logic        dma_ack,
    output logic [31:0] dma_rdata,
    output logic        dma_err,

    // System memory port (shared between DMA FSM and CPU map-window aliasing)
    output logic        mem_req,
    output logic        mem_wr,
    output logic [29:0] mem_addr,
    output logic [3:0]  mem_be,
    output logic [31:0] mem_wdata,
    input  logic        mem_ack,
    input  logic [31:0] mem_rdata,
    input  logic        mem_err,

    // Q22 interrupt lines [3]=BR7, [2]=BR6, [1]=BR5, [0]=BR4
    input  logic [3:0]  br_irq,
    output logic        cpu_irq_valid,
    output logic [4:0]  cpu_irq_ipl
);
    import dec_cqbic_pkg::*;

    typedef enum logic [1:0] {
        DMA_IDLE    = 2'd0,
        DMA_MAP_RD  = 2'd1,
        DMA_MEM_ACC = 2'd2
    } dma_state_t;

    // Registers
    logic [31:0] scr_rw_q;
    logic [31:0] dser_q;
    logic [31:0] qbear_q;
    logic [31:0] dear_q;
    logic [31:0] qbmbr_q;
    logic [15:0] ipcr_q;

    // DMA state and latched request
    dma_state_t  dma_state_q;
    logic        dma_wr_q;
    logic [21:0] dma_qaddr_q;
    logic [3:0]  dma_be_q;
    logic [31:0] dma_wdata_q;
    logic [29:0] dma_phys_addr_q;

    // Address decode
    logic [29:0] cpu_addr_al;
    logic        hit_scr, hit_dser, hit_qbear, hit_dear, hit_qbmbr, hit_ipcr;
    logic        hit_csr, hit_map, hit_q22_io, hit_q22_mem;
    logic [31:0] cpu_be_mask;

    assign cpu_addr_al = {cpu_addr[29:2], 2'b00};
    assign hit_scr     = cpu_req && (cpu_addr_al == CQBIC_ADDR_SCR);
    assign hit_dser    = cpu_req && (cpu_addr_al == CQBIC_ADDR_DSER);
    assign hit_qbear   = cpu_req && (cpu_addr_al == CQBIC_ADDR_QBEAR);
    assign hit_dear    = cpu_req && (cpu_addr_al == CQBIC_ADDR_DEAR);
    assign hit_qbmbr   = cpu_req && (cpu_addr_al == CQBIC_ADDR_QBMBR);
    assign hit_ipcr    = cpu_req && (cpu_addr_al == CQBIC_ADDR_IPCR);
    assign hit_csr     = hit_scr || hit_dser || hit_qbear || hit_dear || hit_qbmbr || hit_ipcr;
    assign hit_map     = cpu_req && (cpu_addr[29:15] == 15'h4011); // 0x20088000..0x2008FFFF
    assign hit_q22_io  = cpu_req && !hit_ipcr && (cpu_addr[29:13] == 17'h10000); // 0x20000000..0x20001FFF
    assign hit_q22_mem = cpu_req && (cpu_addr[29:22] == 8'hC0); // 0x30000000..0x303FFFFF
    assign cpu_hit     = hit_csr || hit_map || hit_q22_io || hit_q22_mem;

    assign cpu_be_mask = {
        {8{cpu_be[3]}},
        {8{cpu_be[2]}},
        {8{cpu_be[1]}},
        {8{cpu_be[0]}}
    };

    // Interrupt priority encoder: BR7 > BR6 > BR5 > BR4
    always_comb begin
        cpu_irq_valid = |br_irq;
        if      (br_irq[3]) cpu_irq_ipl = IPL_BR7;
        else if (br_irq[2]) cpu_irq_ipl = IPL_BR6;
        else if (br_irq[1]) cpu_irq_ipl = IPL_BR5;
        else if (br_irq[0]) cpu_irq_ipl = IPL_BR4;
        else                cpu_irq_ipl = 5'h00;
    end

    // Q22 master forwarding (CPU -> Q22 I/O or Q22 memory)
    assign q22m_req   = hit_q22_io || hit_q22_mem;
    assign q22m_wr    = cpu_wr;
    assign q22m_io    = hit_q22_io;
    assign q22m_addr  = hit_q22_io ? {9'h1FF, cpu_addr[12:0]} : cpu_addr[21:0];
    assign q22m_be    = cpu_be;
    assign q22m_wdata = cpu_wdata;

    // Shared system memory port (DMA holds priority over CPU map-window alias)
    logic dma_owns_mem;
    assign dma_owns_mem = (dma_state_q == DMA_MAP_RD) || (dma_state_q == DMA_MEM_ACC);

    always_comb begin
        mem_req   = 1'b0;
        mem_wr    = 1'b0;
        mem_addr  = 30'd0;
        mem_be    = 4'hF;
        mem_wdata = 32'd0;

        if (dma_state_q == DMA_MAP_RD) begin
            mem_req  = 1'b1;
            mem_wr   = 1'b0;
            mem_addr = {qbmbr_q[29:15], dma_qaddr_q[21:9], 2'b00};
            mem_be   = 4'hF;
        end else if (dma_state_q == DMA_MEM_ACC) begin
            mem_req   = 1'b1;
            mem_wr    = dma_wr_q;
            mem_addr  = dma_phys_addr_q;
            mem_be    = dma_be_q;
            mem_wdata = dma_wdata_q;
        end else if (hit_map) begin
            mem_req   = 1'b1;
            mem_wr    = cpu_wr;
            mem_addr  = {qbmbr_q[29:15], cpu_addr[14:2], 2'b00};
            mem_be    = cpu_be;
            mem_wdata = cpu_wdata;
        end
    end

    // CPU response mux
    logic [31:0] scr_val;
    assign scr_val = scr_rw_q | ({31'd0, pwr_ok} << SCR_POK_BIT);

    always_comb begin
        cpu_ack   = 1'b0;
        cpu_rdata = 32'd0;
        cpu_err   = 1'b0;

        if (hit_csr) begin
            cpu_ack = 1'b1;
            if      (hit_scr)   cpu_rdata = scr_val;
            else if (hit_dser)  cpu_rdata = dser_q;
            else if (hit_qbear) cpu_rdata = qbear_q;
            else if (hit_dear)  cpu_rdata = dear_q;
            else if (hit_qbmbr) cpu_rdata = qbmbr_q;
            else if (hit_ipcr)  cpu_rdata = {16'd0, ipcr_q};
        end else if (hit_map) begin
            if (!dma_owns_mem) begin
                cpu_ack   = mem_ack;
                cpu_rdata = mem_rdata;
                cpu_err   = mem_err;
            end
        end else if (hit_q22_io || hit_q22_mem) begin
            cpu_ack   = q22m_ack;
            cpu_rdata = q22m_rdata;
            cpu_err   = q22m_nxm;
        end
    end

    // DMA completion combinational response
    always_comb begin
        dma_ack   = 1'b0;
        dma_rdata = 32'd0;
        dma_err   = 1'b0;

        case (dma_state_q)
            DMA_IDLE: begin
                if (dma_req && !ipcr_q[IPCR_LMEAE_BIT]) begin
                    dma_ack = 1'b1;
                    dma_err = 1'b1;
                end
            end
            DMA_MAP_RD: begin
                if (mem_ack && (mem_err || !mem_rdata[31])) begin
                    dma_ack = 1'b1;
                    dma_err = 1'b1;
                end
            end
            DMA_MEM_ACC: begin
                if (mem_ack) begin
                    dma_ack   = 1'b1;
                    dma_rdata = mem_rdata;
                    dma_err   = mem_err;
                end
            end
            default: begin
                dma_ack = 1'b0;
            end
        endcase
    end

    // Keep unused high bits cleanly sunk under -Wall
    wire _unused = &{1'b0, mem_rdata[30:21]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            scr_rw_q        <= 32'd0;
            dser_q          <= 32'd0;
            qbear_q         <= 32'd0;
            dear_q          <= 32'd0;
            qbmbr_q         <= 32'd0;
            ipcr_q          <= 16'd0;
            dma_state_q     <= DMA_IDLE;
            dma_wr_q        <= 1'b0;
            dma_qaddr_q     <= 22'd0;
            dma_be_q        <= 4'd0;
            dma_wdata_q     <= 32'd0;
            dma_phys_addr_q <= 30'd0;
        end else begin
            // CSR writes
            if (cpu_wr) begin
                if (hit_scr) begin
                    scr_rw_q <= ((scr_rw_q & ~cpu_be_mask) | (cpu_wdata & cpu_be_mask)) & SCR_RW_MASK;
                end else if (hit_dser) begin
                    dser_q <= dser_q & ~(cpu_wdata & cpu_be_mask & DSER_W1C_MASK);
                end else if (hit_qbmbr) begin
                    qbmbr_q <= ((qbmbr_q & ~cpu_be_mask) | (cpu_wdata & cpu_be_mask)) & QBMBR_RW_MASK;
                end else if (hit_ipcr) begin
                    ipcr_q <= ((ipcr_q & ~cpu_be_mask[15:0]) | (cpu_wdata[15:0] & cpu_be_mask[15:0])) & IPCR_RW_MASK;
                end
            end

            // Q22 master NXM error capture (takes priority over same-cycle W1C)
            if ((hit_q22_io || hit_q22_mem) && q22m_ack && q22m_nxm) begin
                dser_q[DSER_QNXM_BIT] <= 1'b1;
                // ASSUMPTION: QBEAR holds full 22-bit Q22 byte address zero-extended to 32 bits.
                qbear_q               <= {10'd0, q22m_addr};
            end

            // Scatter-gather DMA FSM
            case (dma_state_q)
                DMA_IDLE: begin
                    if (dma_req) begin
                        if (!ipcr_q[IPCR_LMEAE_BIT]) begin
                            dser_q[DSER_QBM_BIT] <= 1'b1;
                            qbear_q              <= {10'd0, dma_qaddr};
                        end else begin
                            dma_wr_q    <= dma_wr;
                            dma_qaddr_q <= dma_qaddr;
                            dma_be_q    <= dma_be;
                            dma_wdata_q <= dma_wdata;
                            dma_state_q <= DMA_MAP_RD;
                        end
                    end
                end
                DMA_MAP_RD: begin
                    if (mem_ack) begin
                        if (mem_err || !mem_rdata[31]) begin
                            dser_q[DSER_QBM_BIT] <= 1'b1;
                            qbear_q              <= {10'd0, dma_qaddr_q};
                            dma_state_q          <= DMA_IDLE;
                        end else begin
                            dma_phys_addr_q <= {mem_rdata[20:0], dma_qaddr_q[8:0]};
                            dma_state_q     <= DMA_MEM_ACC;
                        end
                    end
                end
                DMA_MEM_ACC: begin
                    if (mem_ack) begin
                        if (mem_err) begin
                            dser_q[DSER_DMAM_BIT] <= 1'b1;
                            // ASSUMPTION: DEAR holds full 30-bit physical byte address zero-extended to 32 bits.
                            dear_q                <= {2'd0, dma_phys_addr_q};
                        end
                        dma_state_q <= DMA_IDLE;
                    end
                end
                default: begin
                    dma_state_q <= DMA_IDLE;
                end
            endcase
        end
    end

`ifdef FORMAL
    always_comb begin
        if (rst_n) begin
            assert ((scr_rw_q & ~SCR_RW_MASK) == 32'd0);
            assert (scr_val[SCR_POK_BIT] == pwr_ok);
            assert ((qbmbr_q & ~QBMBR_RW_MASK) == 32'd0);
            assert ((ipcr_q & ~IPCR_RW_MASK) == 16'd0);
            assert ((dser_q & ~DSER_W1C_MASK) == 32'd0);
            assert (dma_state_q != 2'd3);

            // Strict interrupt priority encoding
            if (br_irq[3])      assert (cpu_irq_valid && cpu_irq_ipl == IPL_BR7);
            else if (br_irq[2]) assert (cpu_irq_valid && cpu_irq_ipl == IPL_BR6);
            else if (br_irq[1]) assert (cpu_irq_valid && cpu_irq_ipl == IPL_BR5);
            else if (br_irq[0]) assert (cpu_irq_valid && cpu_irq_ipl == IPL_BR4);
            else                assert (!cpu_irq_valid && cpu_irq_ipl == 5'h00);

            // Map-window alias translation contract when CPU owns memory bus
            if (!dma_owns_mem && hit_map) begin
                assert (mem_req && mem_addr == {qbmbr_q[29:15], cpu_addr[14:2], 2'b00});
            end

            // LMEAE=0 rejects DMA without touching system memory
            if (dma_state_q == DMA_IDLE && dma_req && !ipcr_q[IPCR_LMEAE_BIT]) begin
                assert (dma_ack && dma_err);
                if (!hit_map) assert (!mem_req);
            end
        end
    end
`endif

endmodule
