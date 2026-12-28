// The 82378IB as a PCI target (data book 5.1): type 0 configuration, I/O and
// memory cycles (positive or subtractive), interrupt acknowledge. One data
// phase per transaction. What is bound for ISA goes to sio_isa a byte or an
// aligned byte pair at a time. While DMA owns the ISA bus, cycles other than
// configuration are retried. A master that locks the SIO with LOCK# keeps
// it: others are retried until it lets go.
`default_nettype none
module sio_pci_target (
    input  wire logic        clk,
    input  wire logic        rst_n,

    input  wire logic        idsel,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        lock_n_i,     // LOCK#
    input  wire logic        devsel_n_i,   // other targets
    input  wire logic [31:0] ad_i,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic [31:0]      ad_o,
    output logic             ad_oe,

    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [7:0]  pcicon,       // 40h
    // verilator lint_on UNUSEDSIGNAL
    output logic             set_stabort,

    output logic             cfg_we,
    output logic [7:2]       cfg_addr,
    output logic [3:0]       cfg_be,
    output logic [31:0]      cfg_wdata,
    input  wire logic [31:0] cfg_rdata,

    output logic [31:0]      mem_addr,     // latched PCI address
    output logic             mem_first,    // the clock after a memory address phase
    output logic             is_write,
    input  wire logic        bios_hit,
    input  wire logic        bios_positive,

    // AT blocks, core I/O decode and BIOS timer
    output logic [15:0]      io_addr,
    input  wire logic        at_claim,
    input  wire logic        at_to_isa,
    input  wire logic        at_local_rd,
    output logic             at_strobe,
    output logic [7:0]       byte_wdata,
    input  wire logic [7:0]  at_rdata,
    input  wire logic        cs_bios_timer,
    input  wire logic        cs_sg,
    output logic             sg_we,        // scatter/gather, dword access
    output logic [7:2]       sg_offset,
    output logic [3:0]       sg_be,
    output logic [31:0]      sg_wdata,
    input  wire logic [31:0] sg_rdata,
    output logic [1:0]       timer_we,
    output logic [15:0]      timer_wdata,
    input  wire logic [15:0] timer_count,

    output logic             inta_start,
    input  wire logic        inta_done,
    input  wire logic [7:0]  inta_vector,

    input  wire logic        own_cycle,    // the SIO's master is driving
    input  wire logic        dma_active,   // DMA owns the ISA bus
    output logic             busy,         // inside a cycle
    output logic             retrying,     // asserting STOP# for a retry
    output logic             locked,       // the SIO is a locked resource
    output logic             want_isa,     // one clock: retried for DMA
    output logic             served,       // one clock: a cycle completed
    input  wire logic        at_snoop,     // the SIO watches this ISA cycle

    // posted memory writes (40h bit 2)
    output logic             post,         // one clock
    output logic [3:0]       post_be,
    output logic             wrote,        // a memory or I/O write was taken

    // cycles for the ISA bus, held until acknowledged
    output logic             isa_req,
    output logic             isa_word,     // two bytes from an even address
    output logic             isa_we,
    output logic             isa_mem,
    output logic             isa_bios,     // BIOS range (BIOSCS#)
    output logic [23:0]      isa_addr,
    output logic [15:0]      isa_wdata,
    input  wire logic        isa_ack,
    input  wire logic [15:0]  isa_rdata
);
    typedef enum logic [3:0] {T_IDLE, T_DECODE, T_DATA, T_REG, T_ISA, T_GAP,
                              T_INTA, T_XFER, T_ABORT, T_RETRY, T_BUSY} state_t;
    state_t      state;
    logic [31:0] addr, data;
    logic [3:0]  cmd, be;
    logic [1:0]  lane, wait_cnt;
    logic        frame_q;
    logic        lock_addr;                 // LOCK# at the address phase
    logic        lock_new;                  // this master asks for a lock
    logic        refused;                   // locked by someone else
    assign refused = locked && lock_addr;

    logic is_cfg_cmd, is_io_cmd, is_mem_cmd, is_inta_cmd;
    assign is_cfg_cmd  = cmd[3:1] == 3'b101;
    assign is_io_cmd   = cmd[3:1] == 3'b001;
    assign is_mem_cmd  = cmd == 4'h6 || cmd == 4'h7 || cmd == 4'hC
                         || cmd == 4'hE || cmd == 4'hF;
    assign is_inta_cmd = cmd == 4'h0;
    logic cfg_sel;                          // IDSEL sampled with the address

    // Addresses presented to the decoders: the address phase value while
    // deciding, the byte lane while transferring.
    assign io_addr   = state == T_DECODE ? addr[15:0] : {addr[15:2], lane};
    assign mem_addr  = addr;
    assign is_write  = cmd[0];
    // Every address phase on the bus is latched, the SIO's own master cycles
    // included: MEMCS# must tell the host bridge about its DMA too.
    // ASSUMPTION: A11; the data book does not except them.
    logic fresh;
    assign mem_first = fresh && is_mem_cmd;

    logic io_internal;                      // answered without an ISA cycle
    assign io_internal = at_claim || cs_bios_timer || cs_sg;

    // Subtractive decode: how many clocks to wait, by 40h bits 4-3.
    logic [1:0] sample;
    assign sample = pcicon[4] ? 2'd0 : (pcicon[3] ? 2'd1 : 2'd2);

    logic claim_now, claim_sub;
    always_comb begin
        claim_now = 1'b0;
        claim_sub = 1'b0;
        // ASSUMPTION A7: the function number (AD10-8) is ignored.
        if (is_cfg_cmd) claim_now = cfg_sel && addr[1:0] == 2'b00;
        else if (is_inta_cmd) claim_now = pcicon[5];
        else if (is_io_cmd && addr[31:16] == 16'h0000) begin
            claim_now = io_internal;
            claim_sub = !io_internal;
        end else if (is_mem_cmd) begin
            claim_now = bios_hit && bios_positive;
            claim_sub = !claim_now && (bios_hit || addr[31:24] == 8'h00);
        end
    end

    // Internal byte registers take one byte per access (5.1.2.3).
    logic [3:0] be_in;
    logic       abort;
    assign be_in = ~cbe_n_i;
    assign abort = is_io_cmd && at_claim && !cs_bios_timer && !cs_sg
                   && (be_in & (be_in - 4'd1)) != 4'h0;

    logic need_isa;
    assign need_isa = is_mem_cmd || at_to_isa && !cs_bios_timer && !cs_sg;

    assign cfg_addr  = addr[7:2];
    assign cfg_be    = be_in;
    assign cfg_wdata = ad_i;
    assign cfg_we    = state == T_DATA && is_cfg_cmd && cmd[0] && !irdy_n_i
                       && !refused;

    assign byte_wdata = data[8*lane +: 8];
    assign at_strobe  = is_io_cmd && be[lane]
                        && (state == T_REG || state == T_ISA && isa_ack);
    // The BIOS timer is written and read as a whole (16 bits).
    assign timer_we    = state == T_DATA && is_io_cmd && cmd[0] && !irdy_n_i
                         && !dma_active && !refused
                         && addr[31:16] == 16'h0 && cs_bios_timer
                         ? be_in[1:0] : 2'b00;
    assign timer_wdata = ad_i[15:0];
    assign sg_we     = state == T_DATA && is_io_cmd && cmd[0] && !irdy_n_i
                       && !dma_active && !refused
                       && addr[31:16] == 16'h0 && cs_sg;
    assign sg_offset = addr[7:2];
    assign sg_be     = be_in;
    assign sg_wdata  = ad_i;

    assign isa_req   = state == T_ISA && be[lane];
    assign isa_we    = cmd[0];
    assign isa_mem   = is_mem_cmd;
    assign isa_bios  = is_mem_cmd && bios_hit;
    assign isa_addr  = is_mem_cmd ? {addr[23:2], lane} : {8'h00, addr[15:2], lane};
    logic [1:0] hi;
    assign hi = {lane[1], 1'b1};
    assign isa_word  = !lane[0] && be[hi] && !(is_io_cmd && at_snoop);
    assign isa_wdata = {data[8*hi +: 8], byte_wdata};

    logic pair;                             // this ISA cycle covers two lanes
    assign pair = state == T_ISA && isa_word;
    logic last_lane;
    assign last_lane = lane == 2'd3 || pair && lane == 2'd2;

    logic postable;
    assign postable = is_mem_cmd && cmd[0] && pcicon[2];
    assign post     = state == T_DATA && !irdy_n_i && postable && !dma_active
                      && !refused;
    assign post_be  = be_in;
    assign wrote    = state == T_DATA && !irdy_n_i && cmd[0] && !dma_active
                      && !refused && (is_io_cmd || is_mem_cmd);
    assign retrying = state == T_RETRY;
    assign want_isa = state == T_DATA && !irdy_n_i && !is_cfg_cmd
                      && dma_active && !refused;
    assign served   = state == T_XFER && !irdy_n_i && !is_cfg_cmd;

    logic served_any;                       // configuration cycles included
    assign served_any = state == T_XFER && !irdy_n_i;

    assign busy = !is_cfg_cmd && (state == T_DATA || state == T_REG
                  || state == T_ISA || state == T_GAP || state == T_INTA
                  || state == T_XFER);

    assign inta_start = state == T_INTA && !inta_done;

    assign devsel_n_o = !(state == T_DATA || state == T_REG || state == T_ISA
                          || state == T_GAP || state == T_INTA
                          || state == T_XFER || state == T_RETRY);
    assign trdy_n_o   = !(state == T_XFER);
    assign stop_n_o   = !(state == T_XFER && !frame_n_i || state == T_ABORT
                          || state == T_RETRY);
    assign ad_o       = data;
    assign ad_oe      = state == T_XFER && !cmd[0];
    assign set_stabort = state == T_DATA && !irdy_n_i && abort;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= T_IDLE; frame_q <= 1'b1; addr <= 32'h0; data <= 32'h0;
            cmd <= 4'h0; be <= 4'h0; lane <= 2'd0; wait_cnt <= 2'd0;
            cfg_sel <= 1'b0; fresh <= 1'b0;
            lock_addr <= 1'b0; lock_new <= 1'b0; locked <= 1'b0;
        end else begin
            // LOCK# away at the address phase and asserted a clock later
            // asks for a lock, which the first transfer establishes.
            if (frame_n_i && lock_n_i) locked <= 1'b0;
            else if (served_any && lock_new) locked <= 1'b1;
            if (state == T_DECODE) lock_new <= !lock_addr && !lock_n_i;
            frame_q <= frame_n_i;
            fresh <= state == T_IDLE && frame_q && !frame_n_i;
            unique case (state)
                T_IDLE: if (frame_q && !frame_n_i) begin
                    addr     <= ad_i;
                    cmd      <= cbe_n_i;
                    cfg_sel  <= idsel;
                    lane     <= ad_i[1:0];
                    lock_addr <= !lock_n_i;
                    wait_cnt <= 2'd0;
                    state    <= own_cycle ? T_BUSY : T_DECODE;
                end
                T_DECODE: begin
                    if (claim_now) state <= T_DATA;
                    else if (!claim_sub || !devsel_n_i) state <= T_BUSY;
                    else if (wait_cnt == sample) state <= T_DATA;
                    else wait_cnt <= wait_cnt + 2'd1;
                end
                T_DATA: if (!irdy_n_i) begin
                    be   <= be_in;
                    lane <= 2'd0;
                    if (cmd[0]) data <= ad_i;
                    if (refused) begin
                        state <= T_RETRY;
                    end else if (is_cfg_cmd) begin
                        if (!cmd[0]) data <= cfg_rdata;
                        state <= T_XFER;
                    end else if (dma_active) begin
                        state <= T_RETRY;
                    end else if (is_inta_cmd) begin
                        data  <= 32'h0;
                        state <= T_INTA;
                    end else if (abort) begin
                        state <= T_ABORT;
                    end else if (postable) begin
                        state <= T_XFER;
                    end else if (is_io_cmd && (cs_bios_timer || cs_sg)) begin
                        if (!cmd[0])
                            data <= cs_bios_timer ? {16'h0, timer_count}
                                                  : sg_rdata;
                        state <= T_XFER;
                    end else begin
                        if (!cmd[0]) data <= 32'hFFFF_FFFF;
                        state <= T_GAP;
                    end
                end
                // one clock for the decoders to see the new lane address
                T_GAP: state <= !be[lane] ? (lane == 2'd3 ? T_XFER : T_GAP)
                                          : (need_isa ? T_ISA : T_REG);
                T_REG: begin
                    if (!cmd[0]) data[8*lane +: 8] <= at_rdata;
                    state <= lane == 2'd3 ? T_XFER : T_GAP;
                end
                T_ISA: if (isa_ack) begin
                    if (!cmd[0]) begin
                        data[8*lane +: 8] <= is_io_cmd && at_local_rd
                                             ? at_rdata : isa_rdata[7:0];
                        if (pair) data[8*hi +: 8] <= isa_rdata[15:8];
                    end
                    state <= last_lane ? T_XFER : T_GAP;
                end
                T_INTA: if (inta_done) begin
                    data  <= {24'h0, inta_vector};
                    state <= T_XFER;
                end
                T_XFER: if (!irdy_n_i) state <= T_BUSY;
                T_ABORT, T_RETRY: if (frame_n_i) state <= T_BUSY;
                T_BUSY: if (frame_n_i && irdy_n_i) state <= T_IDLE;
                default: state <= T_IDLE;
            endcase
            // step over lanes
            if ((state == T_GAP && !be[lane] || state == T_REG) && lane != 2'd3)
                lane <= lane + 2'd1;
            if (state == T_ISA && isa_ack && !last_lane)
                lane <= lane + (pair ? 2'd2 : 2'd1);
        end
    end
`ifdef FORMAL
    // configuration cycles never reach the ISA states
    always @(posedge clk)
        if (rst_n && (state == T_GAP || state == T_ISA || state == T_REG))
            assert (!is_cfg_cmd);
`endif
endmodule
`default_nettype wire
