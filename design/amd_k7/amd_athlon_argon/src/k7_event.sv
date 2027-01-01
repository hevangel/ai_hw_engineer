// What happens between two instructions: interrupts, Halt, Stop Grant, shutdown, INIT#, A20M# (specification 8.14).
//
// An event becomes a trap of its own kind when the ICU is empty behind the end of an instruction and all stores have left.
module k7_event
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  pins_t        pins,                  // asynchronous, active high
    input  logic         if_, ef_rf,            // EFLAGS
    input  logic         smm, again, drop,      // k7_smm.sv
    input  logic         mc, mc_dead,           // machine check; it is a shutdown (k7_msr.sv)
    output logic         mc_take,
    // Dispatch: the last line, and is it inside an instruction
    input  logic         disp, mid, sti,
    output logic         hold,                  // nothing new
    // Retirement
    input  logic         empty, quiet,          // nothing is in the ICU, and no recovery; all stores have left
    input  logic         kill,                  // of a wrong branch
    input  logic         trap, xc_v,
    input  logic         sent_back,             // the instruction at trap_eip had begun; it begins again if that is no exception (order of loads, confirmation of a page fault)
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
    output logic         was_halted,            // when the last event came
    // Debugging (specification 8.15)
    input  logic         flush, step,           // the decoders begin again; one instruction at a time
    input  logic         tf, tbit,              // TF; a task with bit T begins
    input  logic [3:0]   met, here, on,         // breakpoints: met by accesses, by the next instruction; enabled
    output logic [15:0]  db,                    // for DR6
    output logic         db_clear,
    output logic [31:0]  now                    // EIP of the next instruction
);
    pins_t       p0, p, q;                      // q: one clock ago
    logic        nmi, smi, init;                // remembered
    logic        nmi_off;                       // until IRET
    logic        inside_, d_sti;                // the last line that was dispatched is inside an instruction; is STI
    logic        sh_ss, sh_sti, rf_on;
    logic        step_q;                        // what the decoders have worked with since the last flush
    logic        tf_q, bs, bt, t_new;           // TF when the instruction began; for DR6; bt is for the next end of an instruction
    logic        ready;                         // nothing was in flight one clock ago
    logic        smm_q, nmi_was, rehalt, rsm;   // nmi_was: nmi_off outside of SMM; RSM returns to Halt; RSM is not complete yet
    logic        again_q;                       // it has not ended since then
    logic [5:0]  held;                          // what an SMI# came in front of: BT, BS, B3 to B0

    logic stop_, soon, data, code;
    always_comb begin
        rf       = rf_on && ef_rf;
        data     = bt || bs || (met & on) != '0 || (held != '0 && !smm);
        code     = step_q && (here & on) != '0 && !rf && !sh_ss && !halted;
        db       = {bt, bs, 10'd0, data ? met : here} | (smm ? '0 : {held[5:4], 10'd0, held[3:0]});
        db_clear = (trap && !ret_end) || (disp && !inside_ && !sh_ss);            // ASSUMPTION A105
        want = 1'b1; ev = X_NONE;
        stop_ = stopped && p.stpclk;            // what comes in Stop Grant is remembered
        if (stop_)                                                    want = 1'b0;
        else if (mc && !shutdown)                                     ev = mc_dead ? X_SHUT : X_MC;
        else if (again_q)                                             want = 1'b0;         // events that come often must not stop it for ever
        else if (smi && !smm)                                         ev = X_SMI;
        else if (init && !smm)                                        ev = X_INIT;
        else if (rehalt)                                              ev = X_HALT;         // ASSUMPTION A101
        else if (data)                                                ev = X_DB;
        else if (nmi && !nmi_off)                                     ev = X_NMI;
        else if (shutdown)                                            want = 1'b0;
        else if (p.intr && if_)                                       ev = X_INTR;
        else if (stopped)                                             ev = was_halted ? X_HALT : X_SYNC;
        else if (p.stpclk)                                            ev = X_STOP;
        else if ((a20 != (p.a20m && !smm) || step != step_q) && !halted)    ev = X_SYNC;
        else if (code)                                                ev = X_DB;
        else                                                          want = 1'b0;
        // One line may go on behind MOV SS or STI. Nothing behind STI starts early: one instruction before CLI is enough for INTR
        soon  = (sh_ss || sh_sti) && empty;
        hold  = (((want || (d_sti && p.intr && !empty)) && !soon) || (step_q && !ready) || t_new) && !inside_;
        ev_v  = want && !inside_ && empty && quiet && (ready || !step_q) && !sh_ss && !(sh_sti && ev inside {X_SMI, X_INTR});
        mc_take = ev_v && ev inside {X_MC, X_SHUT};
        ev_eip = now;
        a20_new = (ev_v && ev inside {X_SYNC, X_SMI}) || smm != smm_q || q.a20m != p.a20m;
    end
    always_ff @(posedge clk) begin
        p0 <= pins; p <= p0; q <= p;
        ready <= empty && !disp && !trap;
        if (flush) step_q <= step;
        if (disp && !inside_) begin tf_q <= tf; if (!sh_ss) bs <= 1'b0; end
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
                rf_on  <= ret_mark.rf || rsm;
                rsm    <= 1'b0;
            end
            if (ret_mark.iret) nmi_off <= 1'b0;
            if (tf_q && !ret_start && !ret_mark.swint) bs <= 1'b1;       // ASSUMPTION A104
            bt <= t_new; t_new <= 1'b0;
        end
        if (xc_v) {bs, bt, t_new} <= '0;
        if (trap) begin d_sti <= 1'b0; inside_ <= xc_v; now <= trap_eip; end
        if (xc_v) begin sh_ss <= 1'b0; sh_sti <= 1'b0; end
        if (ev_v) begin
            was_halted <= rehalt || (halted && !shutdown && (!stopped || was_halted));
            rehalt <= 1'b0;                     // RSM would have gone back to Halt: an event in front of that came out of Halt
            unique case (ev)
                X_SMI:   begin smi <= 1'b0; nmi_was <= nmi_off; nmi_off <= 1'b1; a20 <= 1'b0; held <= data ? {bt, bs, met} | held : '0; end
                X_DB:    held <= '0;
                X_INIT:  begin init <= 1'b0; nmi <= 1'b0; nmi_off <= 1'b0; held <= '0; end      // ASSUMPTION A103
                X_NMI:   begin nmi <= 1'b0; nmi_off <= 1'b1; end
                X_SYNC:  a20 <= p.a20m && !smm;
                default: ;
            endcase
        end
        if (ret_end || xc_v || go) again_q <= 1'b0;
        if (sent_back && !xc_v) again_q <= 1'b1;
        if (tbit) t_new <= 1'b1;
        smm_q <= smm;
        if (smm_q && !smm) begin nmi_off <= nmi_was; a20 <= p.a20m; rsm <= 1'b1; end
        if (again) rehalt <= 1'b1;
        if (drop) held <= '0;
        if (go) begin inside_ <= 1'b0; now <= go_eip; end
        if (!rst_n) begin
            {p0, p, q} <= '0; {nmi, smi, init, nmi_off, inside_, d_sti, sh_ss, sh_sti, rf_on, a20, was_halted, step_q, tf_q, bs, bt, t_new, ready, smm_q, nmi_was, rehalt, rsm, again_q, held} <= '0; now <= '0;
        end
    end
`ifdef FORMAL
    logic f_on, past;
    initial f_on = 1'b0;
    initial past = 1'b0;
    always_ff @(posedge clk) begin f_on <= 1'b1; past <= rst_n; end
    // Requests are neither lost nor invented
    logic f_nmi, f_smi, f_ret, f_irq, f_smm, f_take;
    exc_t f_ev;
    always_ff @(posedge clk) begin
        f_nmi  <= nmi || (p.nmi && !q.nmi);
        f_smi  <= smi || (p.smi && !q.smi);
        f_ret  <= ret_end && ret_mark.iret;
        f_irq  <= nmi_off; f_smm <= smm_q && !smm; f_take <= ev_v; f_ev <= ev;
    end
    // A return to Halt is asked for by RSM and is over with the next event, whatever that is
    logic f_halt;
    initial f_halt = 1'b0;
    always_ff @(posedge clk) f_halt <= rst_n && (again || (f_halt && !ev_v));
    logic f_back;                               // an instruction that was sent back ends first
    initial f_back = 1'b0;
    always_ff @(posedge clk) f_back <= rst_n && ((sent_back && !xc_v) || (f_back && !ret_end && !xc_v && !go));
    always_comb begin
        assume (rst_n == f_on);
        assume (!(again && ev_v));                      // RSM is an instruction in flight
        if (!f_on) begin end
        else begin
            if (ev_v) assert (want && ev != X_NONE && empty && quiet && !inside_ && !sh_ss);
            if (ev_v && ev == X_INTR) assert (if_ && p.intr && !sh_sti && !shutdown);
            if (ev_v && ev inside {X_SMI, X_INIT}) assert (!smm);
            if (ev_v && ev == X_NMI) assert (!nmi_off && nmi);
            if (ev_v && ev == X_STOP) assert (p.stpclk && !shutdown);
            if (stopped && p.stpclk) assert (!ev_v);    // nothing happens in Stop Grant
            if (want) assert (hold || inside_ || ((sh_ss || sh_sti) && empty));
        end
        if (past) begin
            if (f_nmi) assert (nmi || (f_take && f_ev inside {X_NMI, X_INIT}));
            if (f_smi) assert (smi || (f_take && f_ev == X_SMI));
            if (f_take && f_ev inside {X_NMI, X_SMI}) assert (nmi_off || f_ret || f_smm);
            if (f_irq && !nmi_off) assert (f_ret || f_smm || (f_take && f_ev == X_INIT));
        end
        assert (!f_on || rehalt == f_halt);
        assert (!f_on || again_q == f_back);
        if (ev_v && f_back) assert (ev inside {X_MC, X_SHUT});
        if (ev_v && ev == X_HALT) assert (f_halt || stopped);
    end
    (* keep *) logic cov;
    assign cov = past && f_take && f_ev == X_SMI && was_halted && nmi;
`endif
endmodule
