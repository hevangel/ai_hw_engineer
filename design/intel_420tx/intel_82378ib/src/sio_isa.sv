// The 82378IB as owner of the ISA bus (data book 5.3, 5.4): SYSCLK, cycles
// forwarded from PCI with 8/16-bit sizing and byte assembly, wait states,
// ZEROWS#, I/O recovery, refresh and DMA cycles. Signals change on PCICLK;
// cycle lengths are whole SYSCLKs.
`default_nettype none
module sio_isa (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [7:0]  icd,          // 4Dh: bits 2-0 SYSCLK divisor
    input  wire logic [7:0]  icrt,         // 4Ch: I/O recovery
    // verilator lint_on UNUSEDSIGNAL

    // cycles from the PCI target: req held until ack
    input  wire logic        req,
    input  wire logic        we,
    input  wire logic        mem,
    input  wire logic        word,         // both bytes of an even address
    input  wire logic [23:0] addr,
    input  wire logic [15:0] wdata,
    output logic             ack,
    output logic [15:0]      rdata,
    input  wire logic        pci_busy,     // the target is inside a cycle

    // refresh
    input  wire logic        refresh_req,  // pulse from timer counter 1
    output logic             refresh_done,

    // DMA controllers
    input  wire logic        mem_ack,      // posted write buffers are flushed
    input  wire logic        hrq,
    output logic             hlda,
    // the read strobe names the direction; the write strobes are generated here
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic        dma_memr_n, dma_memw_n, dma_ior_n, dma_iow_n,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic        dma_word,
    input  wire logic [1:0]  dma_timing,   // 0 compatible, then types A, B, F
    input  wire logic        dma_quiet,    // no EOP out for this channel now
    input  wire logic        sg_busy,      // scatter/gather wants the chip
    input  wire logic [31:0] dma_addr,
    input  wire logic        dma_to_pci,   // address decode of dma_addr
    input  wire logic [7:0]  dma_dack_n,
    input  wire logic        dma_eop,
    input  wire logic        dma_done,
    output logic             dma_ready,
    // PCI master
    output logic             m_req,
    output logic             m_we,
    output logic [31:0]      m_addr,
    output logic [3:0]       m_be,
    output logic [31:0]      m_wdata,
    input  wire logic        m_done,
    input  wire logic [31:0] m_rdata,

    // ISA bus
    output logic             sysclk,
    output logic             bale,
    output logic             aen,
    output logic [23:0]      sa,
    output logic             sbhe_n,
    output logic             memr_n, memw_n, smemr_n, smemw_n, ior_n, iow_n,
    output logic [15:0]      sd_o,
    output logic [1:0]       sd_oe,
    input  wire logic [15:0] sd_i,
    input  wire logic        memcs16_n,
    input  wire logic        iocs16_n,
    input  wire logic        iochrdy,
    input  wire logic        zerows_n,
    output logic             refresh_n,
    output logic [7:0]       dack_n,
    output logic             tc
);
    // ---- SYSCLK = PCICLK / 4, or / 3 (Table 5-8) -----------------------
    logic [1:0] phase, last;
    logic       tick;                       // last PCICLK of a SYSCLK
    assign last   = icd[2:0] == 3'b001 ? 2'd2 : 2'd3;
    assign tick   = phase >= last;
    assign sysclk = phase < 2'd2;
    always_ff @(posedge clk)
        phase <= (!rst_n || tick) ? 2'd0 : phase + 2'd1;

    // I/O recovery, in SYSCLKs from command to next BALE (Table 4-21)
    function automatic logic [3:0] recovery(input logic wide);
        if (wide)
            recovery = !icrt[2] ? 4'd4
                     : (icrt[1:0] == 2'b00 ? 4'd8 : 4'd4 + 4'(icrt[1:0]));
        else
            recovery = !icrt[6] ? 4'd4
                     : (icrt[5:3] == 3'b000 ? 4'd12 : 4'd4 + 4'(icrt[5:3]));
    endfunction

    typedef enum logic [2:0] {S_IDLE, S_ALE, S_CMD, S_REF, D_SETUP, D_PCI,
                              D_CMD, D_END} state_t;
    state_t state;

    logic        c_we, c_mem, c_word, is16, sub;
    logic [23:0] c_addr;
    logic [15:0] c_wdata;
    logic [3:0]  n;                         // command SYSCLKs, this one too
    logic [3:0]  recover;
    logic        ref_pend;
    logic [15:0] ref_addr;

    // DMA cycle
    logic        to_mem, to_pci, d_word, mem16, got_done;
    logic [3:0]  d_len;                     // command SYSCLKs, this one too
    logic        d_quiet;
    logic [31:0] d_addr;
    logic [15:0] d_data;
    logic [7:0]  d_dack_n;
    logic        d_tc, swap;
    assign swap = !d_word && d_addr[0] && mem16;       // Table 5-6

    logic is_dma;
    assign is_dma = state == D_SETUP || state == D_PCI || state == D_CMD
                    || state == D_END;

    // ASSUMPTION A11: bus priority is refresh, then DMA, then PCI; the data
    // book's three-way rotation is not modelled.
    logic start_dma;
    assign start_dma = state == S_IDLE && hlda && hrq
                       && !(dma_ior_n && dma_memr_n);

    assign dma_ready = state == D_END && !got_done;
    assign m_req   = state == D_PCI;
    assign m_we    = to_mem;
    assign m_addr  = {d_addr[31:2], 2'b00};
    assign m_be    = d_word ? (d_addr[1] ? 4'b1100 : 4'b0011)
                            : 4'b0001 << d_addr[1:0];
    assign m_wdata = d_word ? {2{d_data}} : {4{d_data[7:0]}};

    // command lengths (5.3.2): 6 SYSCLK for 8-bit, 3 for 16-bit
    logic [3:0] std_cmds, min_cmds;
    logic       end_cycle;
    assign std_cmds  = is16 ? 4'd2 : 4'd5;
    assign min_cmds  = is16 ? 4'd1 : 4'd2;            // compressed: 2 or 3
    assign end_cycle = tick && iochrdy
                       && (n >= std_cmds
                           || !zerows_n && !(is16 && !c_mem) && n >= min_cmds);

    logic [15:0] rd_merge;
    always_comb begin
        rd_merge = rdata;
        if (is16 && c_word)  rd_merge = sd_i;
        else if (sub)        rd_merge[15:8] = sd_i[7:0];
        else                 rd_merge[7:0] = is16 && c_addr[0] ? sd_i[15:8]
                                                               : sd_i[7:0];
    end

    always_ff @(posedge clk) begin
        ack <= 1'b0;
        refresh_done <= 1'b0;
        if (!rst_n) begin
            state <= S_IDLE; hlda <= 1'b0; ref_pend <= 1'b0; recover <= 4'd0;
            ref_addr <= 16'h0; rdata <= 16'h0; c_we <= 1'b0; c_mem <= 1'b0;
            c_word <= 1'b0; c_addr <= 24'h0; c_wdata <= 16'h0; is16 <= 1'b0;
            sub <= 1'b0; n <= 4'd0; to_mem <= 1'b0; to_pci <= 1'b0;
            d_word <= 1'b0; d_addr <= 32'h0; d_data <= 16'h0; d_tc <= 1'b0;
            d_quiet <= 1'b0; d_len <= 4'd6; d_dack_n <= 8'hFF; mem16 <= 1'b0; got_done <= 1'b0;
        end else begin
            if (refresh_req) ref_pend <= 1'b1;
            if (tick && recover != 4'd0) recover <= recover - 4'd1;
            unique case (state)
                S_IDLE: begin
                    if (!hrq) hlda <= 1'b0;
                    if (start_dma) begin
                        to_mem <= !dma_ior_n;
                        to_pci <= dma_to_pci;
                        d_word <= dma_word;
                        // Compatible timing is 8 SYSCLKs a transfer, types A,
                        // B and F 6, 5 and 3; ISA memory gets compatible
                        // timing whatever the channel says (4.2.3).
                        unique case (dma_to_pci ? dma_timing : 2'b00)
                            2'b00: d_len <= 4'd6;
                            2'b01: d_len <= 4'd4;
                            2'b10: d_len <= 4'd3;
                            default: d_len <= 4'd1;
                        endcase
                        d_addr <= dma_addr;
                        d_dack_n <= dma_dack_n;
                        d_quiet <= dma_quiet;
                        d_tc <= 1'b0; got_done <= 1'b0;
                        state <= D_SETUP;
                    end else if (tick && !hlda) begin
                        if (ref_pend) begin
                            n <= 4'd0;
                            state <= S_REF;
                        end else if (hrq && !pci_busy && !sg_busy
                                     && mem_ack) begin
                            hlda <= 1'b1;
                        end else if (req && !ack && (mem || recover == 4'd0)) begin
                            c_we <= we; c_mem <= mem; c_word <= word;
                            c_addr <= addr; c_wdata <= wdata;
                            sub <= 1'b0; is16 <= 1'b0;
                            state <= S_ALE;
                        end
                    end
                end
                S_ALE: if (tick) begin
                    // MEMCS16# / IOCS16# decide the size once
                    if (!sub) is16 <= c_mem ? !memcs16_n : !iocs16_n;
                    n <= 4'd1;
                    state <= S_CMD;
                end
                S_CMD: if (end_cycle) begin
                    if (!c_we) rdata <= rd_merge;
                    if (c_word && !is16 && !sub) begin
                        sub <= 1'b1;
                        c_addr[0] <= 1'b1;
                        state <= S_ALE;
                    end else begin
                        ack <= 1'b1;
                        if (!c_mem) recover <= recovery(is16);
                        state <= S_IDLE;
                    end
                end else if (tick && n != 4'd15) n <= n + 4'd1;
                // ASSUMPTION A12: a refresh cycle lasts four SYSCLKs.
                S_REF: if (tick) begin
                    if (n >= 4'd3 && iochrdy) begin
                        ref_pend <= 1'b0;
                        ref_addr <= ref_addr + 16'd1;
                        refresh_done <= 1'b1;
                        state <= S_IDLE;
                    end else if (n != 4'd15) n <= n + 4'd1;
                end
                D_SETUP: if (tick) begin
                    mem16 <= !to_pci && !memcs16_n;
                    n <= 4'd1;
                    // memory reads from PCI are fetched before IOW#
                    state <= to_pci && !to_mem ? D_PCI : D_CMD;
                end
                D_PCI: if (m_done) begin
                    if (!to_mem) begin
                        d_data <= d_word ? m_rdata[16*d_addr[1] +: 16]
                                         : {2{m_rdata[8*d_addr[1:0] +: 8]}};
                        n <= 4'd1;
                        state <= D_CMD;
                    end else
                        state <= D_END;
                end
                D_CMD: if (tick) begin
                    if (n >= d_len && iochrdy) begin
                        if (to_mem) d_data <= swap ? {2{sd_i[7:0]}} : sd_i;
                        state <= to_pci && to_mem ? D_PCI : D_END;
                    end else if (n != 4'd15) n <= n + 4'd1;
                end
                // the 8237 finishes the transfer while the commands stand
                D_END: begin
                    if (dma_done) begin
                        got_done <= 1'b1;
                        d_tc <= dma_eop;
                    end
                    if (got_done && tick) state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    // ---- bus outputs ---------------------------------------------------
    logic cmd, ref_cmd, d_rd, d_wr;
    assign cmd     = state == S_CMD;
    assign ref_cmd = state == S_REF && n != 4'd0;
    // ASSUMPTION A13: of a DMA cycle's strobes the source stands for the whole
    // command time and the destination from its third SYSCLK.
    logic d_active;
    assign d_active = state == D_CMD || state == D_END
                      || state == D_PCI && to_mem;
    assign d_rd = d_active;
    assign d_wr = d_active && (state == D_END || n >= 4'd3);

    assign memr_n = !(cmd && c_mem && !c_we || ref_cmd
                      || d_rd && !to_mem && !to_pci);
    assign memw_n = !(cmd && c_mem && c_we || d_wr && to_mem && !to_pci);
    assign ior_n  = !(cmd && !c_mem && !c_we || d_rd && to_mem);
    assign iow_n  = !(cmd && !c_mem && c_we || d_wr && !to_mem);
    assign smemr_n = memr_n || !ref_cmd && sa[23:20] != 4'h0;
    assign smemw_n = memw_n || sa[23:20] != 4'h0;

    assign bale = state == S_ALE && sysclk || state == S_REF || is_dma;
    assign aen  = hlda || state == S_REF;
    assign sa   = is_dma ? d_addr[23:0]
                : state == S_REF ? {8'h0, ref_addr} : c_addr;
    assign sbhe_n = is_dma ? !(d_word || d_addr[0])
                           : !(c_addr[0] || c_word && !sub);
    assign refresh_n = state != S_REF;
    assign dack_n = is_dma ? d_dack_n : dma_dack_n;
    assign tc     = is_dma ? !d_quiet && (d_tc || dma_done && dma_eop)
                           : !dma_quiet && dma_eop;

    logic writing;
    assign writing = (state == S_ALE || state == S_CMD) && c_we;
    always_comb begin
        sd_o = 16'h0;
        sd_oe = 2'b00;
        if (writing) begin
            if (is16 && c_word) begin
                sd_o = c_wdata; sd_oe = 2'b11;
            end else begin
                sd_o = {2{sub ? c_wdata[15:8] : c_wdata[7:0]}};
                sd_oe = is16 && c_addr[0] ? 2'b10 : 2'b01;
            end
        end else if (is_dma && to_pci && !to_mem
                     && (state == D_CMD || state == D_END)) begin
            sd_o = d_data;                       // data fetched from PCI
            sd_oe = d_word ? 2'b11 : 2'b01;
        end else if (d_active && !to_pci && swap) begin
            // byte swap between an 8-bit device and an odd 16-bit address
            sd_o = to_mem ? {2{sd_i[7:0]}} : {2{sd_i[15:8]}};
            sd_oe = to_mem ? 2'b10 : 2'b01;
        end
    end
`ifdef FORMAL
    // the bus is granted only once the system has flushed (5.2.3)
    always @(posedge clk)
        if (rst_n && $rose(hlda)) assert ($past(mem_ack));
    // a DMA cycle only exists while the bus is granted to it
    always @(posedge clk)
        if (rst_n && is_dma) assert (hlda);
    // and PCI-originated and refresh cycles only while it is not
    always @(posedge clk)
        if (rst_n && (state == S_ALE || state == S_CMD || state == S_REF))
            assert (!hlda);
`endif
endmodule
`default_nettype wire
