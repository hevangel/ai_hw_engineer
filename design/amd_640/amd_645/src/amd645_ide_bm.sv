// One channel of the AMD-645 bus-master IDE engine (data sheet 21095B
// sections 5.10, 5.12.3 and 7.4.3): command, status and PRD-table registers,
// PRD walk, and 16-bit multiword or Ultra DMA on the drive side. PRD format is the PCI IDE bus
// master standard: dword 0 base address, dword 1 {EOT, byte count}; a count
// of 0 means 64 KB.
//
// Drive signals are given by their meaning, 1 = asserted. In multiword DMA
// dior/diow are the word strobes. In Ultra DMA (ATA/ATAPI-4) dior is
// HDMARDY (input) or the HSTROBE level (output), diow is STOP, and iordy is
// DSTROBE (input) or DDMARDY (output); data moves on both strobe edges and
// the host puts the burst CRC on DD as it releases DMACK. The udma mode is
// taken when the transfer starts.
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
    input  wire logic        udma,          // Ultra DMA selected
    input  wire logic [1:0]  cycle,         // 50h-53h cycle time, 2T to 5T
    input  wire logic        iordy,
    input  wire logic        dmarq,
    output logic             dmack,
    output logic             dior,
    output logic             diow,
    input  wire logic [15:0] dd_i,
    output logic [15:0]      dd_o
);
    typedef enum logic [3:0] {IDLE, PRD0, PRD1, FETCH, XFER, STORE, NEXT,
                              UIN, UOUT, UEND, UCRC} state_t;
    state_t state;
    logic        start, to_mem, active, err, intr;
    logic [1:0]  capable;
    logic [31:0] prd_ptr, buf_addr, word;
    logic [16:0] count;        // bytes left in this region
    logic        eot, strobe;
    logic        irq_q;

    // ---- Ultra DMA ------------------------------------------------
    logic        ud, burst, resume, iordy_q, hstrobe;
    logic [2:0]  timer;
    logic [15:0] fifo [4];
    logic [2:0]  fifo_n;
    logic        rx, tx, pop, burst_start;
    logic [15:0] crc;
    state_t      data_state;
    assign data_state  = to_mem ? (ud ? UIN : XFER) : (ud ? UOUT : XFER);
    assign burst_start = !burst && dmarq && (state == UIN || state == UOUT);
    assign rx  = burst && to_mem && iordy != iordy_q && state != UEND
                 && state != UCRC && fifo_n != 3'd4;
    assign tx  = burst && state == UOUT && dmarq && iordy && timer == 3'd0;
    assign pop = state == UIN && fifo_n != 3'd0;

    amd645_udma_crc u_crc (
        .clk, .rst_n, .init(burst_start), .en(rx || tx),
        .data(to_mem ? dd_i : dd_o), .crc
    );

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

    assign dmack = burst || state == XFER;
    assign dior  = ud ? burst && (to_mem ? fifo_n == 3'd0 && state != UEND
                                            && state != UCRC : hstrobe)
                      : state == XFER && strobe && to_mem;
    assign diow  = ud ? state == UEND || state == UCRC
                      : state == XFER && strobe && !to_mem;
    assign dd_o  = state == UCRC ? crc : buf_addr[1] ? word[31:16] : word[15:0];

    logic start_wr;
    assign start_wr = wr && addr == 3'd0 && wdata[0] && !start;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; start <= 1'b0; to_mem <= 1'b0; active <= 1'b0;
            err <= 1'b0; intr <= 1'b0; capable <= 2'b0; prd_ptr <= 32'h0;
            buf_addr <= 32'h0; word <= 32'h0; count <= 17'd0; eot <= 1'b0;
            strobe <= 1'b0; irq_q <= 1'b0;
            ud <= 1'b0; burst <= 1'b0; resume <= 1'b0; iordy_q <= 1'b0;
            hstrobe <= 1'b1; timer <= 3'd0; fifo_n <= 3'd0;
            for (int i = 0; i < 4; i++) fifo[i] <= 16'h0;
        end else begin
            iordy_q <= iordy;
            if (timer != 3'd0) timer <= timer - 3'd1;
            if (burst_start) begin
                burst <= 1'b1; hstrobe <= 1'b1; timer <= 3'd1 + {1'b0, cycle};
            end
            // input FIFO: the drive may send a few words after HDMARDY drops
            if (pop)
                for (int i = 0; i < 3; i++) fifo[i] <= fifo[i + 1];
            if (rx) fifo[2'(fifo_n - {2'b00, pop})] <= dd_i;
            fifo_n <= fifo_n + {2'b00, rx} - {2'b00, pop};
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
                    state <= to_mem ? data_state : FETCH;
                end
                FETCH: if (mem_ack) begin
                    word <= mem_rdata;
                    state <= data_state;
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
                        if (eot && ud) begin resume <= 1'b0; state <= UEND; end
                        else if (eot) begin active <= 1'b0; state <= IDLE; end
                        else begin prd_ptr <= prd_ptr + 32'd8; state <= PRD0; end
                    end else if (!to_mem && buf_addr[1]) state <= FETCH;
                    else state <= data_state;
                end
                UIN: if (pop) begin
                    word  <= {fifo[0], fifo[0]};
                    state <= STORE;
                end else if (burst && !dmarq && !rx) begin   // drive ends burst
                    resume <= 1'b1;
                    state  <= UEND;
                end
                UOUT: if (tx) begin
                    hstrobe <= !hstrobe;
                    timer   <= 3'd1 + {1'b0, cycle};
                    state   <= NEXT;
                end else if (burst && !dmarq) begin
                    resume <= 1'b1;
                    state  <= UEND;
                end
                UEND: if (!dmarq) state <= UCRC;
                UCRC: begin                       // DMACK falls with the CRC
                    burst  <= 1'b0;
                    fifo_n <= 3'd0;
                    if (resume) state <= to_mem ? UIN : UOUT;
                    else begin active <= 1'b0; state <= IDLE; end
                end
                default: state <= IDLE;
            endcase

            if (wr && addr == 3'd0) begin
                start  <= wdata[0];
                to_mem <= wdata[3];
                if (!wdata[0]) begin            // stop
                    state <= IDLE; active <= 1'b0; strobe <= 1'b0;
                    burst <= 1'b0; fifo_n <= 3'd0;
                end
            end
            if (start_wr) begin
                state <= PRD0; active <= 1'b1; strobe <= 1'b0;
                ud <= udma; burst <= 1'b0; fifo_n <= 3'd0;
            end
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
        assert (state <= UCRC);
        assert (fifo_n <= 3'd4);
        if (!ud) begin
            assert (!burst && fifo_n == 3'd0 && state < UIN);
            assert (!(dior && diow));
            assert (!(dmack && mem_req));
        end
        if (state == UIN) assert (to_mem);
        if (state == UOUT) assert (!to_mem);
        if (state == IDLE && !start) assert (!burst);
    end
`endif
endmodule
`default_nettype wire
