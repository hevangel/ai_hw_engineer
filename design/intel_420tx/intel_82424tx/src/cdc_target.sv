`timescale 1ns/1ps
// PCI target of the 82424TX: other masters reach main memory. It answers memory
// commands for which MEMCS# is sampled one or two clocks after FRAME# (82434LX
// data sheet 3.2.4 and PCI slave signals) and whose address the decoder sends
// to DRAM. One dword per transaction: a burst is disconnected. A write is done
// in DRAM, then the processor's cache is told to drop the line, then TRDY# is
// given. No posting.
// ASSUMPTION: A14 (spec): one dword, no posting, write then snoop, slow DEVSEL#.
module cdc_target (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        enable,       // PCICMD bit 1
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
    output logic [31:0]      ad_o,
    output logic             ad_oe,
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
    output logic [31:0]      dram_wdata,
    input  wire logic        dram_done,
    input  wire logic [31:0] dram_rdata,
    // processor cache invalidation, held until done
    output logic             snoop_req,
    output logic [31:4]      snoop_addr,
    input  wire logic        snoop_done
);
    typedef enum logic [3:0] {
        TIdle, TSel1, TSel2, TData, TMem, TSnoop, TXfer, TStop, TOff, TIgnore
    } state_e;
    state_e      state_q;
    logic        frame_q, hit_q;
    logic [31:2] addr_q;
    logic        we_q;
    logic [3:0]  be_q;
    logic [31:0] data_q;

    logic is_mem;                        // memory read, write and their forms
    assign is_mem = cbe_n_i == 4'h6 || cbe_n_i == 4'h7 || cbe_n_i == 4'hC
                    || cbe_n_i == 4'hE || cbe_n_i == 4'hF;

    assign dec_addr = {addr_q, 2'b00};
    assign dec_we   = we_q;

    logic claimed;
    assign claimed = state_q == TData || state_q == TMem || state_q == TSnoop
                     || state_q == TXfer || state_q == TStop;
    assign devsel_n_o = !claimed;
    // DEVSEL#, TRDY# and STOP# are driven high for a clock before release.
    assign tgt_oe     = claimed || state_q == TOff;
    assign trdy_n_o   = state_q != TXfer;
    // A master that wants more than one dword is disconnected.
    assign stop_n_o   = !(state_q == TStop || state_q == TXfer && !frame_n_i);
    assign ad_o       = data_q;
    assign ad_oe      = !we_q && (state_q == TXfer);

    assign dram_req   = state_q == TMem;
    assign dram_we    = we_q;
    assign dram_addr  = addr_q;
    assign dram_row   = dec_row;
    assign dram_be    = we_q ? be_q : 4'hF;
    assign dram_wdata = data_q;

    assign snoop_req  = state_q == TSnoop;
    assign snoop_addr = addr_q[31:4];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q <= TIdle; frame_q <= 1'b1; hit_q <= 1'b0; addr_q <= '0;
            we_q <= 1'b0; be_q <= '0; data_q <= '0;
        end else begin
            frame_q <= frame_n_i;
            unique case (state_q)
                TIdle: if (frame_q && !frame_n_i) begin
                    addr_q <= ad_i[31:2];
                    we_q <= cbe_n_i[0];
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
                    be_q <= ~cbe_n_i;
                    if (we_q) data_q <= ad_i;
                    // a write with no byte enabled touches nothing
                    state_q <= we_q && cbe_n_i == 4'hF ? TXfer : TMem;
                end
                TMem: if (dram_done) begin
                    if (!we_q) data_q <= dram_rdata;
                    state_q <= we_q ? TSnoop : TXfer;
                end
                TSnoop: if (snoop_done) state_q <= TXfer;
                TXfer: if (!irdy_n_i) state_q <= frame_n_i ? TOff : TStop;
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
        assert (!(dram_req && snoop_req));
        if (dram_req && dram_we) assert (dram_be != 4'h0);
        if (!devsel_n_o) assert (tgt_oe);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        if ($past(devsel_n_o) && !devsel_n_o)
            assert ($past(state_q == TSel2 && dec_to_dram));
        // TRDY# and the read data stay until the master takes them
        if ($past(!trdy_n_o && irdy_n_i)) assert (!trdy_n_o && $stable(ad_o));
        // the line is invalidated after the write, before TRDY#
        if (!trdy_n_o && $past(trdy_n_o) && we_q && be_q != 4'h0)
            assert ($past(snoop_req && snoop_done));
        if ($past(dram_req && !dram_done))
            assert (dram_req && $stable({dram_we, dram_addr, dram_be, dram_wdata}));
        cover (!trdy_n_o && we_q);
        cover (!trdy_n_o && !we_q);
        cover (state_q == TStop);
    end
`endif
endmodule
