// One channel of the AMD-645 bus-master IDE engine (data sheet 21095B
// sections 5.10, 5.12.3 and 7.4.3): command, status and PRD-table registers,
// PRD walk, and 16-bit DMA on the drive side. PRD format is the PCI IDE bus
// master standard: dword 0 base address, dword 1 {EOT, byte count}; a count
// of 0 means 64 KB.
//
// The drive side is a DMARQ/DMACK word handshake (multiword DMA). Ultra DMA
// strobing is not modelled; amd645_udma_crc provides the UDMA checksum.
`default_nettype none
module amd645_ide_bm (
    input  wire logic        clk,
    input  wire logic        rst_n,

    // registers, offsets 0 (command), 2 (status), 4-7 (PRD pointer)
    input  wire logic        wr,
    input  wire logic [2:0]  addr,
    input  wire logic [7:0]  wdata,
    output logic [7:0]       rdata,
    input  wire logic        drive_irq,     // INTRQ level from the drive
    output logic             irq,

    // PCI memory side, one dword at a time
    output logic             mem_req,
    output logic             mem_we,
    output logic [31:0]      mem_addr,
    output logic [3:0]       mem_be,
    output logic [31:0]      mem_wdata,
    input  wire logic        mem_ack,
    input  wire logic [31:0] mem_rdata,

    // drive side
    input  wire logic        dmarq,
    output logic             dmack,
    output logic             dior,
    output logic             diow,
    input  wire logic [15:0] dd_i,
    output logic [15:0]      dd_o
);
    typedef enum logic [2:0] {IDLE, PRD0, PRD1, FETCH, XFER, STORE, NEXT} state_t;
    state_t state;
    logic        start, to_mem, active, err, intr;
    logic [1:0]  capable;
    logic [31:0] prd_ptr, buf_addr, word;
    logic [16:0] count;        // bytes left in this region
    logic        eot, strobe;
    logic        irq_q;

    always_comb begin
        unique case (addr)
            3'd0: rdata = {4'h0, to_mem, 2'h0, start};
            3'd2: rdata = {1'b0, capable, 2'b0, intr, err, active};
            3'd4: rdata = {prd_ptr[7:2], 2'b00};
            3'd5: rdata = prd_ptr[15:8];
            3'd6: rdata = prd_ptr[23:16];
            3'd7: rdata = prd_ptr[31:24];
            default: rdata = 8'h00;
        endcase
    end
    assign irq = drive_irq;

    assign mem_req   = state == PRD0 || state == PRD1 || state == FETCH
                       || state == STORE;
    assign mem_we    = state == STORE;
    assign mem_addr  = state == PRD0 ? prd_ptr
                     : state == PRD1 ? prd_ptr + 32'd4
                     : {buf_addr[31:2], 2'b00};
    assign mem_be    = buf_addr[1] ? 4'b1100 : 4'b0011;
    assign mem_wdata = word;

    assign dmack = state == XFER;
    assign dior  = state == XFER && strobe && to_mem;
    assign diow  = state == XFER && strobe && !to_mem;
    assign dd_o  = buf_addr[1] ? word[31:16] : word[15:0];

    logic start_wr;
    assign start_wr = wr && addr == 3'd0 && wdata[0] && !start;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; start <= 1'b0; to_mem <= 1'b0; active <= 1'b0;
            err <= 1'b0; intr <= 1'b0; capable <= 2'b0; prd_ptr <= 32'h0;
            buf_addr <= 32'h0; word <= 32'h0; count <= 17'd0; eot <= 1'b0;
            strobe <= 1'b0; irq_q <= 1'b0;
        end else begin
            irq_q <= drive_irq;
            // register writes
            if (wr && addr == 3'd2) begin
                capable <= wdata[6:5];
                if (wdata[2]) intr <= 1'b0;
                if (wdata[1]) err <= 1'b0;
            end
            if (drive_irq && !irq_q) intr <= 1'b1;
            if (wr && addr == 3'd4) prd_ptr[7:0]   <= {wdata[7:2], 2'b00};
            if (wr && addr == 3'd5) prd_ptr[15:8]  <= wdata;
            if (wr && addr == 3'd6) prd_ptr[23:16] <= wdata;
            if (wr && addr == 3'd7) prd_ptr[31:24] <= wdata;

            unique case (state)
                IDLE: ;
                PRD0: if (mem_ack) begin
                    buf_addr <= {mem_rdata[31:1], 1'b0};
                    state <= PRD1;
                end
                PRD1: if (mem_ack) begin
                    count <= (mem_rdata[15:1] == 15'd0) ? 17'h10000
                             : {1'b0, mem_rdata[15:1], 1'b0};
                    eot <= mem_rdata[31];
                    state <= to_mem ? XFER : FETCH;
                end
                FETCH: if (mem_ack) begin
                    word <= mem_rdata;
                    state <= XFER;
                end
                XFER: begin
                    if (!strobe) strobe <= dmarq;
                    else begin                       // one word moves
                        strobe <= 1'b0;
                        if (to_mem) begin
                            word <= {dd_i, dd_i};
                            state <= STORE;
                        end else state <= NEXT;
                    end
                end
                STORE: if (mem_ack) state <= NEXT;
                NEXT: begin
                    buf_addr <= buf_addr + 32'd2;
                    count <= count - 17'd2;
                    if (count == 17'd2) begin
                        if (eot) begin active <= 1'b0; state <= IDLE; end
                        else begin prd_ptr <= prd_ptr + 32'd8; state <= PRD0; end
                    end else if (!to_mem && buf_addr[1]) state <= FETCH;
                    else state <= XFER;
                end
                default: state <= IDLE;
            endcase

            if (wr && addr == 3'd0) begin
                start  <= wdata[0];
                to_mem <= wdata[3];
                if (!wdata[0]) begin            // stop
                    state <= IDLE; active <= 1'b0; strobe <= 1'b0;
                end
            end
            if (start_wr) begin state <= PRD0; active <= 1'b1; strobe <= 1'b0; end
        end
    end

`ifdef FORMAL
    // State invariants used by the induction proof.
    always @(posedge clk) if (rst_n) begin
        // Software does not flip the direction of a running transfer.
        if (start && wr && addr == 3'd0) assume (!wdata[0] || wdata[3] == to_mem);
        if (state != IDLE) assert (start && active);
        if (state == STORE) assert (to_mem);
        if (state == FETCH) assert (!to_mem);
        assert (prd_ptr[1:0] == 2'b00 && buf_addr[0] == 1'b0);
        assert (state <= NEXT);
    end
`endif
endmodule
`default_nettype wire
