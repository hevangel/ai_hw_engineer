`timescale 1ns/1ps
// PCI target of the 82424TX: other masters reach main memory. It answers memory
// commands for which MEMCS# is sampled one or two clocks after FRAME# (82434LX
// data sheet 3.2.4 and PCI slave signals) and whose address the decoder sends
// to DRAM. Reads burst to the end of the 16 byte line. With posting on (54h bit
// 0) writes do too: the line is buffered and written to memory afterwards;
// without it each write is one dword, in memory before TRDY#. Written lines are
// invalidated in the processor's cache.
// ASSUMPTION: A14, A22 (spec): timing, one line buffer, write then snoop.
module cdc_target (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        enable,       // PCICMD bit 1
    input  wire logic        post_en,      // 54h bit 0
    input  wire logic        own_cycle,    // the CDC's master is driving
    // PCI
    input  wire logic        memcs_n,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic [31:0] ad_i,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic             tgt_oe,       // drives DEVSEL#, TRDY#, STOP#
    output logic             ad_oe,        // a read's data phase
    // the 82423TX, which holds the data: PSTB# takes a written dword from AD,
    // or has a read dword driven onto it
    output logic             pstb_n,
    output logic             pw_r_n,
    // decoder
    output logic [31:0]      dec_addr,
    output logic             dec_we,
    input  wire logic        dec_to_dram,
    input  wire logic [2:0]  dec_row,
    // DRAM, held until done
    output logic             dram_req,
    output logic             dram_we,
    output logic [31:2]      dram_addr,
    output logic [2:0]       dram_row,
    output logic [3:0]       dram_be,
    input  wire logic        dram_done,
    // processor cache invalidation, held until done
    output logic             snoop_req,
    output logic [31:4]      snoop_addr,
    input  wire logic        snoop_done,
    // written data not yet in memory; not yet invalidated as well
    output logic             unwritten,
    output logic             unsnooped
);
    typedef enum logic [3:0] {
        TIdle, TSel1, TSel2, TData, TRead, TWait, TXfer, TStop, TOff, TIgnore
    } state_e;
    state_e      state_q;
    logic        frame_q, hit_q;
    logic [31:2] addr_q;
    logic        we_q, linear_q;
    logic        post_q;             // the setting when the transaction began:
                                     // the processor may change it at any time

    // The line buffer and the engine that empties it.
    typedef enum logic [1:0] {EIdle, EWrite, ESnoop} engine_e;
    engine_e          engine_q;
    logic [31:4]      line_q;
    logic [2:0]       line_row_q;
    logic [3:0][3:0]  be_q;
    logic [1:0]       word_q;
    logic             held;                 // the buffer has bytes to write

    logic is_mem;                        // memory read, write and their forms
    assign is_mem = cbe_n_i == 4'h6 || cbe_n_i == 4'h7 || cbe_n_i == 4'hC
                    || cbe_n_i == 4'hE || cbe_n_i == 4'hF;

    assign dec_addr = {addr_q, 2'b00};
    assign dec_we   = we_q;

    // Posted writes are taken in TData as soon as the engine is free; other
    // data is transferred in TXfer.
    logic posting, take, give, more, last;
    assign posting = we_q && post_q;
    assign take    = state_q == TData && posting && engine_q == EIdle;
    assign give    = take || state_q == TXfer;
    assign more    = linear_q && addr_q[3:2] != 2'd3 && !(we_q && !post_q);
    // A master that wants more than this is disconnected.
    assign last    = !more;

    logic claimed;
    assign claimed = state_q == TData || state_q == TRead || state_q == TWait
                     || state_q == TXfer || state_q == TStop;
    assign devsel_n_o = !claimed;
    // DEVSEL#, TRDY# and STOP# are driven high for a clock before release.
    assign tgt_oe     = claimed || state_q == TOff;
    assign trdy_n_o   = !give;
    assign stop_n_o   = !(state_q == TStop || give && last && !frame_n_i);
    assign ad_oe      = !we_q && state_q == TXfer;

    assign held = be_q != '0;
    assign dram_req   = state_q == TRead && !held
                        || engine_q == EWrite && be_q[word_q] != 4'h0;
    assign dram_we    = engine_q == EWrite;
    assign dram_addr  = dram_we ? {line_q, word_q} : addr_q;
    assign dram_row   = dram_we ? line_row_q : dec_row;
    assign dram_be    = dram_we ? be_q[word_q] : 4'hF;
    // A dword without a byte enabled is not kept: the buffer in the 82423TX
    // holds just what will be written, in the order it will be.
    logic capture;
    assign capture = state_q == TData && !irdy_n_i && we_q && engine_q == EIdle;
    assign pstb_n  = !(capture && cbe_n_i != 4'hF || state_q == TXfer && !we_q);
    assign pw_r_n  = we_q;

    assign snoop_req  = engine_q == ESnoop;
    assign snoop_addr = line_q;
    assign unwritten  = held && engine_q != ESnoop;
    assign unsnooped  = held;

    // The transaction is over and the buffer goes to memory: after the last
    // posted transfer, or with the one dword of a write not posted.
    logic flush_now;
    assign flush_now = held && engine_q == EIdle && state_q != TData;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q <= TIdle; frame_q <= 1'b1; hit_q <= 1'b0; addr_q <= '0;
            we_q <= 1'b0; linear_q <= 1'b0; post_q <= 1'b0;
            engine_q <= EIdle; line_q <= '0; line_row_q <= '0; be_q <= '0;
            word_q <= '0;
        end else begin
            frame_q <= frame_n_i;
            unique case (engine_q)
                EIdle: if (flush_now) begin
                    engine_q <= EWrite;
                    word_q <= '0;
                end
                EWrite: if (be_q[word_q] == 4'h0 || dram_done) begin
                    word_q <= word_q + 2'd1;
                    if (word_q == 2'd3) engine_q <= ESnoop;
                end
                ESnoop: if (snoop_done) begin
                    engine_q <= EIdle;
                    be_q <= '0;
                end
                default: engine_q <= EIdle;
            endcase
            unique case (state_q)
                TIdle: if (frame_q && !frame_n_i) begin
                    addr_q <= ad_i[31:2];
                    linear_q <= ad_i[1:0] == 2'b00;
                    we_q <= cbe_n_i[0];
                    post_q <= post_en;
                    hit_q <= 1'b0;
                    state_q <= enable && is_mem && !own_cycle ? TSel1 : TIgnore;
                end
                TSel1: begin
                    hit_q <= !memcs_n;
                    state_q <= TSel2;
                end
                TSel2: state_q <= (hit_q || !memcs_n) && dec_to_dram
                                  ? TData : TIgnore;
                TData: if (!irdy_n_i) begin
                    if (we_q && engine_q == EIdle) begin
                        line_q <= addr_q[31:4];
                        line_row_q <= dec_row;
                        be_q[addr_q[3:2]] <= ~cbe_n_i;
                        if (!post_q) state_q <= TWait;
                        else if (frame_n_i) state_q <= TOff;
                        else if (last) state_q <= TStop;
                        else addr_q <= addr_q + 30'd1;
                    end else if (!we_q) begin
                        state_q <= TRead;
                    end
                end
                TRead: if (!held && dram_done) begin
                    state_q <= TXfer;
                end
                // A write not posted: in memory and invalidated before TRDY#.
                TWait: if (!held) state_q <= TXfer;
                TXfer: if (!irdy_n_i) begin
                    if (frame_n_i) state_q <= TOff;
                    else if (last) state_q <= TStop;
                    else begin
                        addr_q <= addr_q + 30'd1;
                        state_q <= TRead;
                    end
                end
                TStop: if (frame_n_i) state_q <= TOff;
                TOff: state_q <= TIgnore;
                TIgnore: if (frame_n_i && irdy_n_i) state_q <= TIdle;
                default: state_q <= TIdle;
            endcase
        end
    end

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;

    always_comb if (rst_n) begin
        if (!trdy_n_o) assert (!devsel_n_o);
        if (ad_oe) assert (!trdy_n_o && !we_q);
        if (ad_oe) assert (!pstb_n && !pw_r_n);
        assert (!(dram_req && snoop_req));
        if (dram_req && dram_we) assert (dram_be != 4'h0);
        if (!devsel_n_o) assert (tgt_oe);
        if (engine_q != EIdle) assert (held);
        // the buffer is not filled while it is being emptied
        if (engine_q != EIdle) assert (!take);
        // a read waits for the buffer
        if (dram_req && !dram_we) assert (!held);
        if (state_q == TXfer && !we_q) assert (!held);
        if (state_q == TWait) assert (we_q);
        // bytes wait for the engine only while a burst fills the buffer, or for
        // the clock after; a burst fills upwards
        if (engine_q == EIdle && held)
            assert (state_q == TData && posting || state_q == TOff
                    || state_q == TStop || state_q == TWait);
        if (engine_q == EIdle && state_q == TData && posting)
            for (int i = 0; i < 4; i++)
                if (2'(i) >= addr_q[3:2]) assert (be_q[i] == 4'h0);
        if (state_q == TRead) assert (!we_q);
        if (we_q && (state_q == TWait || state_q == TXfer)) assert (!post_q);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        if ($past(devsel_n_o) && !devsel_n_o)
            assert ($past(state_q == TSel2 && dec_to_dram));
        // TRDY# and the read data stay until the master takes them
        if ($past(!trdy_n_o && irdy_n_i)) assert (!trdy_n_o);
        // bytes leave the buffer only after the line is invalidated
        if ($past(held) && !held) assert ($past(snoop_req && snoop_done));
        if ($past(dram_req && !dram_done))
            assert (dram_req && $stable({dram_we, dram_addr, dram_be}));
        cover (!trdy_n_o && we_q && state_q == TData);
        cover (!trdy_n_o && !we_q);
        cover (state_q == TStop);
        cover (snoop_req && be_q[0] != 4'h0 && be_q[1] != 4'h0);
    end
`endif
endmodule
