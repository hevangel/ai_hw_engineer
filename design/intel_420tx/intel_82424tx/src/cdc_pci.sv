`timescale 1ns/1ps
// PCI master of the 82424TX, for memory, I/O, configuration, interrupt
// acknowledge and special cycles. A transaction carries one dword, or a memory
// write burst while the requester has the next one in sequence (`more`); each
// transfer is reported with `accept`, after which the requester presents the
// next. A retried transaction is run again. Parity is even over AD and C/BE#, one
// clock behind them. Rules: PCI Local Bus Specification 2.0 chapter 3 and the
// 82434LX data sheet's REQ#/GNT#. Data phases go through the 82423TX: PSTB#
// has it drive write data on AD or take read data, and its PCIDP gives the
// parity. This chip drives addresses, commands and the special cycle's message.
module cdc_pci (
    input  wire logic        clk,          // PCICLK; the CPU bus runs on it too
    input  wire logic        rst_n,
    // request, held until done
    input  wire logic        req,
    input  wire logic [3:0]  cmd,
    input  wire logic [31:0] addr,
    input  wire logic [3:0]  be,           // active high
    input  wire logic        more,         // the next dword follows this one
    output logic             accept,       // this dword transferred
    input  wire logic [3:0]  mlt,          // 0Dh: latency timer, in 16 clocks
    output logic             done,
    output logic             mabort,
    output logic             tabort,
    // PCI
    output logic             req_n,
    input  wire logic        gnt_n,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             frame_oe,
    output logic             irdy_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             cbe_oe,
    output logic             par_o,
    output logic             par_oe,
    // the 82423TX's PCI port
    output logic             pstb_n,
    output logic             pw_r_n,
    input  wire logic        pcidp
);
    typedef enum logic [2:0] {
        PIdle, PReq, PAddr, PData, PStop, PTurn, PBackoff, PDone
    } state_e;
    state_e      state_q;
    logic [2:0]  count_q;                  // data phase clocks, up to 3
    logic        seen_q;                   // DEVSEL# was asserted
    logic        last_q;                   // FRAME# is off in this data phase
    logic [7:0]  timer_q;                  // clocks since FRAME#, saturating
    logic        retry_q, mabort_q, tabort_q;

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
    assign accept    = complete;

    // The data phase is the last if no dword follows, or if the latency timer
    // has run out and the grant is gone (3.5). FRAME# stays off once off.
    logic last;
    assign last = last_q || !more || !write
                  || (timer_q >= {mlt, 4'h0} && gnt_n);

    assign req_n     = state_q != PReq;
    // PStop: the target ended the transaction with FRAME# still on; FRAME#
    // goes off with IRDY# on for one clock.
    logic in_data;
    assign in_data   = state_q == PData || state_q == PStop;
    assign frame_n_o = !(state_q == PAddr || state_q == PData && !last);
    assign frame_oe  = state_q == PAddr || in_data;
    assign irdy_n_o  = !in_data;
    assign irdy_oe   = in_data || state_q == PTurn;
    // The message of a special cycle (shutdown, 0000h) is made here; other
    // write data is the 82423TX's.
    logic special, dp_write, dp_drop, dp_ad;
    assign dp_ad     = dp_write || dp_drop;     // the 82423TX drives AD
    assign special   = cmd == 4'h1;
    assign dp_write  = state_q == PData && write && !special;
    // After an abort the data still at the head of the buffer is dropped:
    // PSTB# with IRDY# off.
    assign dp_drop   = state_q == PTurn && write && !special
                       && (mabort_q || tabort_q);
    assign pstb_n    = !(state_q == PData && !special || dp_drop);
    assign pw_r_n    = write;
    assign ad_oe     = state_q == PAddr || parked
                       || in_data && write && (special || state_q == PStop);
    assign ad_o      = state_q == PAddr ? addr : 32'h0;
    assign cbe_oe    = state_q == PAddr || in_data || parked;
    assign cbe_n_o   = state_q == PAddr ? cmd : in_data ? ~be : 4'h0;

    assign done   = state_q == PDone;
    assign mabort = done && mabort_q;
    assign tabort = done && tabort_q;

    always_ff @(posedge clk) begin
        par_o  <= dp_ad ? pcidp ^ ^cbe_n_o : ^{ad_o, cbe_n_o};
        par_oe <= rst_n && (ad_oe || dp_ad);
        if (!rst_n) begin
            state_q <= PIdle; count_q <= '0; seen_q <= 1'b0;
            retry_q <= 1'b0; mabort_q <= 1'b0; tabort_q <= 1'b0;
            last_q <= 1'b0; timer_q <= '0;
        end else begin
            if (state_q == PAddr) timer_q <= '0;
            else if (timer_q != 8'hFF) timer_q <= timer_q + 8'd1;
            unique case (state_q)
                PIdle: if (req) state_q <= PReq;
                PReq: if (!gnt_n && idle_bus) state_q <= PAddr;
                PAddr: begin
                    count_q <= '0; seen_q <= 1'b0; last_q <= 1'b0;
                    retry_q <= 1'b0; mabort_q <= 1'b0; tabort_q <= 1'b0;
                    state_q <= PData;
                end
                PData: begin
                    seen_q <= seen;
                    if (count_q != 3'd3) count_q <= count_q + 3'd1;
                    last_q <= last;
                    // Disconnect with data (TRDY# and STOP#) is a completion.
                    if (complete) begin
                        if (last) state_q <= PTurn;
                        else if (!stop_n_i) state_q <= PStop;
                        else last_q <= 1'b0;          // the next data phase
                    end else if (abort_t || retry || no_devsel) begin
                        tabort_q <= abort_t;
                        retry_q <= retry;
                        mabort_q <= no_devsel;
                        state_q <= last ? PTurn : PStop;
                    end
                end
                PStop: state_q <= PTurn;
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
        if (!frame_n_o) assert (frame_oe && cbe_oe && (ad_oe || dp_write));
        // A read releases AD after the address phase.
        if (!irdy_n_o && !write) assert (!ad_oe);
        // AD has one driver
        assert (!(ad_oe && dp_ad));
        assert (!(mabort_q && tabort_q));
        if (state_q == PAddr || in_data) assert (req_n);
        if (accept) assert (!irdy_n_o);
        if (state_q == PData) assert (!mabort_q && !tabort_q && !retry_q);
    end

    always_ff @(posedge clk) if (f_past && rst_n) begin
        // A transaction starts only when granted on an idle bus.
        if ($past(frame_n_o) && !frame_n_o)
            assert ($past(!gnt_n && frame_n_i && irdy_n_i && !req_n));
        // Parity follows what was driven.
        if ($past(ad_oe))
            assert (par_oe && par_o == $past(^{ad_o, cbe_n_o}));
        if ($past(dp_ad))
            assert (par_oe && par_o == $past(pcidp ^ ^cbe_n_o));
        // IRDY# lasts until the target or the DEVSEL# time-out ends it.
        if ($past(state_q == PData && trdy_n_i && stop_n_i) && $past(seen))
            assert (!irdy_n_o);
        // FRAME# goes off only with IRDY# on, and does not come back.
        if ($past(!frame_n_o) && frame_n_o) assert (!irdy_n_o);
        if ($past(!irdy_n_o && frame_n_o) && !irdy_n_o) assert (frame_n_o);
        // IRDY# goes high for a clock before it is released.
        if ($past(!irdy_n_o) && irdy_n_o) assert (irdy_oe);
        if ($past(done)) assert (!done);
        cover (done && mabort);
        cover (done && tabort);
        cover (done && !mabort && !tabort && !write);
        cover (state_q == PBackoff);
        cover (accept && !frame_n_o);                  // a burst
        cover (state_q == PStop);
    end
`endif
endmodule
