// Scatter/gather DMA (data book 4.2.15-4.2.18, 5.4.10): the command, status,
// descriptor table pointer and interrupt status registers, descriptor fetches
// over PCI, and the reserve buffer that reloads a channel when its current
// buffer reaches terminal count.
//
// ASSUMPTION A14: an eight-byte descriptor is a buffer address and, in the
// second dword, the value for the byte/word count register (transfers less
// one) with bit 31 marking the last buffer, which is transferred too.
// ASSUMPTION A15: IRQ13 stands until the channel gets a start or stop command.
`default_nettype none
module sio_sg (
    input  wire logic        clk,
    input  wire logic        rst_n,

    // registers, dword access from PCI: offset[7:2] is 02h, 04h-0Fh
    input  wire logic        we,
    input  wire logic [7:2]  offset,
    input  wire logic [3:0]  be,
    input  wire logic [31:0] wdata,
    output logic [31:0]      rdata,

    // the DMA cycle
    input  wire logic [2:0]  ch,           // channel on the bus
    input  wire logic        xfer_done,
    input  wire logic        xfer_tc,      // its count expired
    input  wire logic        hlda,
    input  wire logic        pci_busy,     // the PCI target is inside a cycle
    output logic             busy,         // work pending: keep DMA off the bus
    output logic             quiet,        // no EOP for this channel's TC
    output logic             irq,

    // descriptor reads
    output logic             fetching,     // the PCI master is ours
    output logic             m_req,
    output logic [31:0]      m_addr,
    input  wire logic        m_done,
    input  wire logic [31:0] m_rdata,

    // channel register loads, in the AT block
    output logic             op_req,       // held until op_done
    output logic             op_stop,      // only set the mask bit
    output logic             op_unmask,    // clear the mask bit after loading
    output logic [2:0]       op_ch,
    output logic [31:0]      op_addr,
    output logic [15:0]      op_count,
    input  wire logic        op_done
);
    logic [7:0]  active, base_full, cur_full, last_seen, use_irq, pending;
    logic [7:0]  stop_req, ran;            // ran: a buffer expired since start
    logic [31:0] table_ptr [8];
    logic [31:0] base_addr [8];
    logic [15:0] base_count [8];

    // the lowest channel with something to do
    logic [2:0] pick;
    logic       want_stop, want_load, want_fetch;
    always_comb begin
        pick = 3'd0; want_stop = 1'b0; want_load = 1'b0; want_fetch = 1'b0;
        for (int c = 7; c >= 0; c--) begin
            if (stop_req[c] || active[c] && (base_full[c] ? !cur_full[c]
                                                          : !last_seen[c])) begin
                pick = 3'(c);
                want_stop = stop_req[c];
                want_load = !stop_req[c] && base_full[c];
                want_fetch = !stop_req[c] && !base_full[c];
            end
        end
    end

    typedef enum logic [1:0] {G_IDLE, G_ADDR, G_COUNT, G_OP} state_t;
    state_t     state;
    logic [2:0] sel;
    logic       drop;                      // a command arrived during the work

    assign busy  = state != G_IDLE || want_stop || want_load || want_fetch;
    assign fetching = state == G_ADDR || state == G_COUNT;
    assign m_req = fetching && !m_done;
    // descriptors are dword aligned (5.4.10)
    assign m_addr = {table_ptr[sel][31:2] + 30'(state == G_COUNT), 2'b00};
    assign op_req = state == G_OP && !op_done;
    assign op_ch = sel;
    assign op_addr = base_addr[sel];
    assign op_count = base_count[sel];

    logic last;                            // the buffer in use is the last one
    assign last  = last_seen[ch] && !base_full[ch];
    assign quiet = active[ch] && !(last && !use_irq[ch]);
    assign irq   = pending != 8'h00;

    // register read: command registers are write only
    logic [7:0] status [8];
    always_comb
        for (int c = 0; c < 8; c++)
            status[c] = c == 4 ? 8'h00
                        : {last_seen[c], 1'b0, use_irq[c], 1'b0,
                           base_full[c], cur_full[c], 1'b0, active[c]};
    always_comb begin
        rdata = 32'h0;
        if (offset == 6'h02) rdata[23:16] = pending;
        else if (offset[7:3] == 5'b00011)              // 18h-1Fh status
            rdata = offset[2] ? {status[7], status[6], status[5], status[4]}
                              : {status[3], status[2], status[1], status[0]};
        else if (offset[7:5] == 3'b001 && offset[4:2] != 3'd4)
            rdata = table_ptr[offset[4:2]];            // 20h-3Fh
    end

    // command register writes, one byte per channel (10h-17h)
    logic [7:0] cmd_be;
    // verilator lint_off UNUSEDSIGNAL
    logic [7:0] cmd_byte [8];              // bits 5-2 are reserved
    // verilator lint_on UNUSEDSIGNAL
    always_comb
        for (int c = 0; c < 8; c++) begin
            cmd_byte[c] = wdata[8*(c % 4) +: 8];
            cmd_be[c] = we && offset[7:3] == 5'b00010
                        && offset[2] == (c >= 4) && be[c % 4];
        end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            active <= 8'h00; base_full <= 8'h00; cur_full <= 8'h00;
            last_seen <= 8'h00; use_irq <= 8'h00; pending <= 8'h00;
            stop_req <= 8'h00; ran <= 8'h00; state <= G_IDLE; sel <= 3'd0;
            drop <= 1'b0; op_stop <= 1'b0; op_unmask <= 1'b0;
            for (int c = 0; c < 8; c++) begin
                table_ptr[c] <= 32'h0; base_addr[c] <= 32'h0;
                base_count[c] <= 16'h0;
            end
        end else begin
            // the current buffer expired
            if (xfer_done && xfer_tc && active[ch]) begin
                cur_full[ch] <= 1'b0;
                ran[ch] <= 1'b1;
                if (last) begin
                    active[ch] <= 1'b0;
                    if (use_irq[ch]) pending[ch] <= 1'b1;
                end
            end

            unique case (state)
                G_IDLE: if (!hlda && !pci_busy
                            && (want_stop || want_load || want_fetch)) begin
                    sel <= pick;
                    drop <= 1'b0;
                    op_stop <= want_stop;
                    op_unmask <= ran[pick];
                    state <= want_fetch ? G_ADDR : G_OP;
                end
                G_ADDR: if (m_done) begin
                    if (!drop) base_addr[sel] <= m_rdata;
                    state <= G_COUNT;
                end
                G_COUNT: if (m_done) begin
                    if (!drop) begin
                        base_count[sel] <= m_rdata[15:0];
                        base_full[sel] <= 1'b1;
                        last_seen[sel] <= m_rdata[31];
                        table_ptr[sel] <= table_ptr[sel] + 32'd8;
                    end
                    state <= G_IDLE;
                end
                G_OP: if (op_done) begin
                    if (op_stop) stop_req[sel] <= 1'b0;
                    else if (!drop) begin
                        base_full[sel] <= 1'b0;
                        cur_full[sel] <= 1'b1;
                    end
                    state <= G_IDLE;
                end
                default: state <= G_IDLE;
            endcase

            if (we && offset[7:5] == 3'b001 && offset[4:2] != 3'd4) begin
                for (int i = 0; i < 4; i++)
                    if (be[i])
                        table_ptr[offset[4:2]][8*i +: 8] <= wdata[8*i +: 8];
            end
            for (int c = 0; c < 8; c++) begin
                if (cmd_be[c] && c != 4) begin
                    if (cmd_byte[c][6]) use_irq[c] <= !cmd_byte[c][7];
                    if (cmd_byte[c][1:0] == 2'b01) begin            // start
                        active[c] <= 1'b1; base_full[c] <= 1'b0;
                        cur_full[c] <= 1'b0; last_seen[c] <= 1'b0;
                        ran[c] <= 1'b0; pending[c] <= 1'b0;
                        if (3'(c) == sel) drop <= 1'b1;
                    end else if (cmd_byte[c][1:0] == 2'b10) begin   // stop
                        active[c] <= 1'b0; base_full[c] <= 1'b0;
                        cur_full[c] <= 1'b0; pending[c] <= 1'b0;
                        stop_req[c] <= 1'b1;
                        if (3'(c) == sel) drop <= 1'b1;
                    end
                end
            end
        end
    end
`ifdef FORMAL
    // channel 4 is the cascade and never does anything
    always @(posedge clk)
        if (rst_n) assert (!active[4] && !stop_req[4] && sel != 3'd4);
`endif
endmodule
`default_nettype wire
