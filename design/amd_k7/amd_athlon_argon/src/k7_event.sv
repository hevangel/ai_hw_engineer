// What happens between two instructions: interrupts, Halt, Stop Grant, shutdown, INIT#, A20M# (specification 8.14).
//
// An event becomes a trap of its own kind when the ICU is empty behind the end of an instruction and all stores have left.
module k7_event
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  pins_t        pins,                  // asynchronous, active high
    input  logic         if_, ef_rf,            // EFLAGS
    input  logic         smm,
    // Dispatch: the last line, and is it inside an instruction
    input  logic         disp, mid, sti,
    output logic         hold,                  // nothing new
    // Retirement
    input  logic         empty, quiet,          // nothing is in the ICU, and no recovery; all stores have left
    input  logic         kill,                  // of a wrong branch
    input  logic         trap, xc_v,
    input  exc_t         xc,
    input  logic [31:0]  trap_eip,
    input  logic         ret_end,               // of an instruction, an element of a string, or the start of a handler
    input  logic [1:0]   ret_n,
    input  logic         ret_start,
    input  logic [31:0]  ret_eip,
    input  mark_t        ret_mark,
    input  logic         go,
    input  logic [31:0]  go_eip,
    // The sequencer waits; in Stop Grant; in shutdown
    input  logic         halted, stopped, shutdown,
    // The event: in place of a line of the ICU
    output logic         want,                  // also: close the write buffers
    output logic         ev_v,
    output exc_t         ev,
    output logic [31:0]  ev_eip,
    output logic         rf,                    // the next instruction has RF = 1
    output logic         a20, a20_new,          // bit 20 of addresses is 0; it changes: all TLBs have to be emptied
    output logic         was_halted             // when the last event came
);
    pins_t       p0, p, q;                      // q: one clock ago
    logic        nmi, smi, init;                // remembered
    logic        nmi_off;                       // until IRET
    logic        inside_, d_sti;                // the last line that was dispatched is inside an instruction; is STI
    logic        sh_ss, sh_sti, rf_on;
    logic [31:0] now;

    logic stop_, soon;
    always_comb begin
        want = 1'b1; ev = X_NONE;
        stop_ = stopped && p.stpclk;            // what comes in Stop Grant is remembered
        if (stop_)                                                    want = 1'b0;
        else if (smi && !smm)                                         ev = X_SMI;
        else if (init && !smm)                                        ev = X_INIT;
        else if (nmi && !nmi_off)                                     ev = X_NMI;
        else if (shutdown)                                            want = 1'b0;
        else if (p.intr && if_)                                       ev = X_INTR;
        else if (stopped)                                             ev = was_halted ? X_HALT : X_SYNC;
        else if (p.stpclk)                                            ev = X_STOP;
        else if (a20 != (p.a20m && !smm) && !halted)                  ev = X_SYNC;
        else                                                          want = 1'b0;
        // One line may go on behind MOV SS or STI. Nothing behind STI starts early: one instruction before CLI is enough for INTR
        soon  = (sh_ss || sh_sti) && empty;
        hold  = (want || (d_sti && p.intr && !empty)) && !inside_ && !soon;
        ev_v  = want && !inside_ && empty && quiet && !sh_ss && !(sh_sti && ev inside {X_SMI, X_INTR});
        ev_eip = now;
        rf    = rf_on && ef_rf;
        a20_new = (ev_v && ev == X_SYNC) || q.a20m != p.a20m;
    end
    always_ff @(posedge clk) begin
        p0 <= pins; p <= p0; q <= p;
        if (p.nmi  && !q.nmi)  nmi  <= 1'b1;
        if (p.smi  && !q.smi)  smi  <= 1'b1;
        if (p.init && !q.init) init <= 1'b1;
        if (disp) begin inside_ <= mid; d_sti <= sti; end
        if (kill) begin inside_ <= 1'b0; d_sti <= 1'b0; end
        if (ret_end) begin
            now <= ret_eip;
            // An element of a string is not the instruction behind MOV SS
            if (ret_n != 2'd0 || ret_start) begin
                sh_ss  <= ret_mark.ss;
                sh_sti <= ret_mark.sti && !if_;
                rf_on  <= ret_mark.rf;
            end
            if (ret_mark.iret) nmi_off <= 1'b0;
        end
        if (trap) begin d_sti <= 1'b0; inside_ <= xc_v; now <= trap_eip; end
        if (xc_v) begin sh_ss <= 1'b0; sh_sti <= 1'b0; end
        if (ev_v) begin
            was_halted <= halted && (!stopped || was_halted);
            unique case (ev)
                X_SMI:   smi <= 1'b0;
                X_INIT:  begin init <= 1'b0; nmi <= 1'b0; nmi_off <= 1'b0; end      // ASSUMPTION A103
                X_NMI:   begin nmi <= 1'b0; nmi_off <= 1'b1; end
                X_SYNC:  a20 <= p.a20m && !smm;
                default: ;
            endcase
        end
        if (go) begin inside_ <= 1'b0; now <= go_eip; end
        if (!rst_n) begin
            {p0, p, q} <= '0; {nmi, smi, init, nmi_off, inside_, d_sti, sh_ss, sh_sti, rf_on, a20, was_halted} <= '0; now <= '0;
        end
    end
endmodule
