// 82378IB internal PCI arbiter (data book 5.2): two requesters per bank,
// banks 0 and 1 feeding bank 2. Each bank is fixed (42h bits 2-0) or
// rotating (bits 6-4). On top of the priorities: request masking after a
// retry, with the master retry timer and RESUME#; bus and resource lock;
// and the grant held for guaranteed access time.
//   req/gnt bit 0: the SIO itself, 1: REQ0#, 2: CPUREQ#, 3: REQ1#
`default_nettype none
module sio_arbiter (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic [7:0] papc,        // register 42h
    input  wire logic       park,        // 41h bit 2: park on the CPU
    input  wire logic       bus_lock,    // 41h bit 1: else resource lock
    input  wire logic [1:0] mrt,         // 41h bits 4-3: off, 16, 32, 64
    input  wire logic [3:0] req,
    input  wire logic       frame,       // FRAME# asserted
    input  wire logic       irdy,        // IRDY# asserted
    input  wire logic       trdy,
    input  wire logic       stop,
    input  wire logic       devsel,
    input  wire logic       lock,        // LOCK# asserted
    input  wire logic       sio_retry,   // the SIO as target is retrying
    input  wire logic       sio_blocked, // why it retried still holds
    input  wire logic       gat_hold,    // keep the SIO's grant
    output logic [3:0]      gnt,
    output logic            resume       // one clock: RESUME#
);
    logic [2:0] sel;                     // current priority of banks 2, 1, 0
    logic [3:0] by_sio, by_timer;        // requests masked, and why
    logic [3:0] owner, locker;
    logic [6:0] timer;
    logic       owed;                    // RESUME# is due after an SIO retry

    logic [3:0] eff;
    assign eff = req & ~(by_sio | by_timer);

    logic [1:0] w0, w1;                  // one-hot winners inside a bank
    logic [3:0] win;
    always_comb begin
        w0 = eff[1:0];
        if (&eff[1:0]) w0 = sel[0] ? 2'b10 : 2'b01;
        w1 = eff[3:2];
        if (&eff[3:2]) w1 = sel[1] ? 2'b10 : 2'b01;
        if (|w0 && (!sel[2] || !(|w1))) win = {2'b00, w0};
        else win = {w1, 2'b00};
        // A master holding LOCK# comes first; with bus lock, alone.
        // ASSUMPTION A20: that priority applies with resource lock too.
        if (locker != 4'h0) begin
            if ((eff & locker) != 4'h0) win = locker;
            else if (bus_lock) win = 4'h0;
        end
        if (win == 4'h0 && park && !(locker != 4'h0 && bus_lock)
                && !by_sio[2] && !by_timer[2])
            win = 4'b0100;
    end

    // A transaction starts when FRAME# goes active; its owner held the grant
    // the clock before. A retry is STOP# with DEVSEL# and nothing moved.
    logic       frame_q, start, moved, seen, retry;
    logic [3:0] gnt_q;
    assign start = frame && !frame_q;
    assign retry = stop && devsel && !trdy && !moved && !seen && !start;

    logic [2:0] toggle;
    assign toggle = {|gnt, |gnt[3:2], |gnt[1:0]} & {3{start}};

    logic mask_now;                      // this retry starts a timed mask
    assign mask_now = retry && !sio_retry && mrt != 2'b00 && owner != 4'h0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sel <= 3'b100; gnt <= 4'h0; frame_q <= 1'b0; gnt_q <= 4'h0;
            by_sio <= 4'h0; by_timer <= 4'h0; owner <= 4'h0; locker <= 4'h0;
            timer <= 7'd0; owed <= 1'b0; resume <= 1'b0;
            moved <= 1'b0; seen <= 1'b0;
        end else begin
            frame_q <= frame;
            gnt_q <= gnt;
            if (start) begin
                owner <= gnt_q; moved <= 1'b0; seen <= 1'b0;
            end else begin
                if (irdy && trdy) moved <= 1'b1;
                if (retry) seen <= 1'b1;
            end

            for (int k = 0; k < 3; k++)
                if (!papc[4 + k]) sel[k] <= papc[k];
                // ASSUMPTION A5: a rotating bank toggles whenever a grant
                // through it is used, whichever of its inputs won.
                else if (toggle[k]) sel[k] <= !sel[k];

            // SIO retries are undone by RESUME#, others by the timer.
            resume <= 1'b0;
            if (retry && sio_retry) begin
                by_sio <= by_sio | owner;
                owed <= 1'b1;
            end else if (owed && !sio_blocked) begin
                by_sio <= 4'h0;
                owed <= 1'b0;
                resume <= 1'b1;
            end
            if (mask_now) begin
                by_timer <= by_timer | owner;
                if (by_timer == 4'h0)
                    timer <= mrt == 2'b01 ? 7'd16 : (mrt == 2'b10 ? 7'd32 : 7'd64);
                else if (timer > 7'd1) timer <= timer - 7'd1;
            end else if (by_timer != 4'h0) begin
                // unmask at expiry, or when nobody else wants the bus
                if (timer <= 7'd1 || eff == 4'h0) begin
                    by_timer <= 4'h0;
                    timer <= 7'd0;
                end else timer <= timer - 7'd1;
            end

            // LOCK# is acquired inside a transaction, and lasts until both
            // it and FRAME# are away.
            if (!lock && !frame) locker <= 4'h0;
            else if (lock && !start && (frame || irdy) && locker == 4'h0)
                locker <= owner;

            // Moving the grant on an idle bus takes one clock with none.
            if (!(gat_hold && gnt == 4'b0001)) begin
                if (gnt == 4'h0 || gnt == win) gnt <= win;
                else if (frame || irdy) gnt <= win;
                else gnt <= 4'h0;
            end
        end
    end
`ifdef FORMAL
    // without a STOP# or LOCK# since reset nothing is masked or locked
    logic f_plain = 1'b1;
    always @(posedge clk) begin
        if (stop || lock || gat_hold) f_plain <= 1'b0;
        if (rst_n && f_plain)
            assert (by_sio == 4'h0 && by_timer == 4'h0 && locker == 4'h0
                    && !owed && !resume);
    end
    // and the grants then follow the plain rules
    logic [2:0] f_past = 3'b000;
    always @(posedge clk) begin
        f_past <= {f_past[1:0], rst_n};
        if (rst_n && f_plain && f_past[0]) begin
            // a new grant goes to a requester, or parks on the CPU
            if (gnt != 4'h0 && gnt != $past(gnt))
                assert ((gnt & $past(req)) != 4'h0
                        || (gnt == 4'b0100 && $past(park && req == 4'h0)));
            // never moved on an idle bus without a clock between
            if (gnt != 4'h0 && $past(gnt) != 4'h0 && gnt != $past(gnt))
                assert ($past(frame || irdy));
            // a lone requester is served within two clocks
            if (&f_past && req == $past(req) && req == $past(req, 2)
                    && $onehot(req))
                assert (gnt == req);
        end
    end
    // nothing is left masked or owed without a way out
    always @(posedge clk)
        if (rst_n) begin
            assert ($onehot0(gnt_q) && $onehot0(owner) && $onehot0(locker));
            if (by_sio != 4'h0) assert (owed);
            if (by_timer != 4'h0) assert (timer != 7'd0 && timer <= 7'd64);
        end
`endif
endmodule
`default_nettype wire
