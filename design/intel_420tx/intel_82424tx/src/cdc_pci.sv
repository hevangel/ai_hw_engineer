`timescale 1ns/1ps
// PCI master of the 82424TX: one single-dword transaction per request, for
// memory, I/O, configuration, interrupt acknowledge and special cycles. A
// retried transaction is run again. Parity is even over AD and C/BE#, one
// clock behind them. Rules: PCI Local Bus Specification 2.0 chapter 3 and the
// 82434LX data sheet's REQ#/GNT#. In the chipset AD and PAR pass through the
// 82423TX data path unit, which is not modelled apart from the pins.
module cdc_pci (
    input  wire logic        clk,          // PCICLK; the CPU bus runs on it too
    input  wire logic        rst_n,
    // request, held until done
    input  wire logic        req,
    input  wire logic [3:0]  cmd,
    input  wire logic [31:0] addr,
    input  wire logic [3:0]  be,           // active high
    input  wire logic [31:0] wdata,
    output logic             done,
    output logic             mabort,
    output logic             tabort,
    output logic [31:0]      rdata,
    // PCI
    output logic             req_n,
    input  wire logic        gnt_n,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [31:0] ad_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             frame_oe,
    output logic             irdy_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             cbe_oe,
    output logic             par_o,
    output logic             par_oe
);
    typedef enum logic [2:0] {
        PIdle, PReq, PAddr, PData, PTurn, PBackoff, PDone
    } state_e;
    state_e      state_q;
    logic [2:0]  count_q;                  // data phase clocks, up to 3
    logic        seen_q;                   // DEVSEL# was asserted
    logic        retry_q, mabort_q, tabort_q;
    logic [31:0] rdata_q;

    logic write, idle_bus, parked;
    assign write    = cmd[0];
    assign idle_bus = frame_n_i && irdy_n_i;
    // A granted master parks the bus: it drives AD, C/BE# and PAR.
    assign parked   = !gnt_n && idle_bus && (state_q == PIdle || state_q == PReq);

    // Terminations, sampled in the data phase.
    logic seen, complete, no_devsel, abort_t, retry;
    assign seen      = seen_q || !devsel_n_i;
    assign complete  = state_q == PData && !trdy_n_i && !devsel_n_i;
    assign no_devsel = state_q == PData && !seen && count_q == 3'd3;
    assign abort_t   = state_q == PData && !stop_n_i && devsel_n_i && seen_q;
    assign retry     = state_q == PData && !stop_n_i && !devsel_n_i && trdy_n_i;

    assign req_n     = state_q != PReq;
    assign frame_n_o = state_q != PAddr;
    assign frame_oe  = state_q == PAddr || state_q == PData;
    assign irdy_n_o  = state_q != PData;
    assign irdy_oe   = state_q == PData || state_q == PTurn;
    assign ad_oe     = state_q == PAddr || state_q == PData && write || parked;
    assign ad_o      = state_q == PAddr ? addr : state_q == PData ? wdata : 32'h0;
    assign cbe_oe    = state_q == PAddr || state_q == PData || parked;
    assign cbe_n_o   = state_q == PAddr ? cmd : state_q == PData ? ~be : 4'h0;

    assign done   = state_q == PDone;
    assign mabort = done && mabort_q;
    assign tabort = done && tabort_q;
    assign rdata  = rdata_q;

    always_ff @(posedge clk) begin
        par_o  <= ^{ad_o, cbe_n_o};
        par_oe <= rst_n && ad_oe;
        if (!rst_n) begin
            state_q <= PIdle; count_q <= '0; seen_q <= 1'b0;
            retry_q <= 1'b0; mabort_q <= 1'b0; tabort_q <= 1'b0; rdata_q <= '0;
        end else begin
            unique case (state_q)
                PIdle: if (req) state_q <= PReq;
                PReq: if (!gnt_n && idle_bus) state_q <= PAddr;
                PAddr: begin
                    count_q <= '0; seen_q <= 1'b0;
                    retry_q <= 1'b0; mabort_q <= 1'b0; tabort_q <= 1'b0;
                    state_q <= PData;
                end
                PData: begin
                    seen_q <= seen;
                    if (count_q != 3'd3) count_q <= count_q + 3'd1;
                    // Disconnect with data (TRDY# and STOP#) is a completion.
                    if (complete) begin
                        rdata_q <= ad_i;
                        state_q <= PTurn;
                    end else if (abort_t) begin
                        tabort_q <= 1'b1;
                        state_q <= PTurn;
                    end else if (retry) begin
                        retry_q <= 1'b1;
                        state_q <= PTurn;
                    end else if (no_devsel) begin
                        mabort_q <= 1'b1;
                        state_q <= PTurn;
                    end
                end
                PTurn: begin                 // IRDY# driven high for a clock
                    count_q <= '0;
                    state_q <= retry_q ? PBackoff : PDone;
                end
                // REQ# stays off for two clocks or more after a retry.
                PBackoff: begin
                    count_q <= count_q + 3'd1;
                    if (count_q == 3'd2) state_q <= PReq;
                end
                PDone: state_q <= PIdle;
                default: state_q <= PIdle;
            endcase
        end
    end

`ifdef FORMAL
    logic f_past = 1'b0;
    always_ff @(posedge clk) f_past <= rst_n;

    always_comb if (rst_n) begin
        if (!frame_n_o) assert (frame_oe && ad_oe && cbe_oe);
        // One data phase: FRAME# is off once IRDY# is on.
        assert (frame_n_o || irdy_n_o);
        // A read releases AD after the address phase.
        if (!irdy_n_o && !write) assert (!ad_oe);
        assert (!(mabort_q && tabort_q));
        if (state_q == PAddr || state_q == PData) assert (req_n);
        if (state_q == PData) assert (!mabort_q && !tabort_q && !retry_q);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // A transaction starts only when granted on an idle bus.
        if ($past(frame_n_o) && !frame_n_o)
            assert ($past(!gnt_n && frame_n_i && irdy_n_i && !req_n));
        // Parity follows what was driven.
        if ($past(ad_oe))
            assert (par_oe && par_o == $past(^{ad_o, cbe_n_o}));
        // IRDY# lasts until the target or the DEVSEL# time-out ends it.
        if ($past(!irdy_n_o && trdy_n_i && stop_n_i) && $past(seen))
            assert (!irdy_n_o);
        // IRDY# goes high for a clock before it is released.
        if ($past(!irdy_n_o) && irdy_n_o) assert (irdy_oe);
        if ($past(done)) assert (!done);
        cover (done && mabort);
        cover (done && tabort);
        cover (done && !mabort && !tabort && !write);
        cover (state_q == PBackoff);
    end
`endif
endmodule
