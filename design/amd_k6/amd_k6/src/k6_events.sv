// What may interrupt the K6 between two instructions, in the order of the
// specification ("Events, debugging and system management mode"). The decoders
// take the first one in place of the next instruction, and its microcode reports
// back with a write to SR_EVT.
module k6_events
    import k6_pkg::*;
(
    input  logic        clk, rst_n,
    // Pins, and what tells them that a request was taken
    input  logic        nmi_q, init_q, flush_q, smi_q, intr_q, stpclk_q,
    output logic        nmi_ack, init_ack, flush_ack, smi_ack,
    // Writes of special registers
    input  logic        evt_we,
    input  logic [31:0] wdata,
    input  logic        sti,                // STI sets IF
    input  logic        iret,               // IRET loads EFLAGS
    input  logic        enter,              // a handler gets its EFLAGS
    // State
    input  logic        intf, tf,
    input  logic        retired,            // an x86 instruction is complete
    input  logic        trap, code_bp,      // from k6_debug
    output logic        smm,
    output logic [31:0] rdata,              // of SR_EVT
    output logic        any,
    output logic [2:0]  kind,               // the first one
    output logic        shaded,             // one waits for the end of an interrupt shadow
    // Clock control (DS ch. 12)
    input  logic        quiet,              // nothing is under way
    output logic        resting,            // the microcode only polls, in Halt or stop grant
    output logic        wake                // and what it polls for is there
);
    // Something that lasts until the instruction after the one that set it is complete
    typedef struct packed {logic v, fresh;} mark_t;
    mark_t ss, sh, halted, io, ran;         // MOV SS; STI; HLT; I/O instruction; stop grant was left
    logic  nmi_off, nmi_off_out;            // NMI waits for IRET; outside of SMM
    logic  cmd;
    logic  waits, granted;                  // the microcode polls; in stop grant
    assign cmd       = evt_we && !wdata[EV_IO];
    assign nmi_ack   = cmd && wdata[EV_NMI];
    assign smi_ack   = cmd && wdata[EV_SMI];
    assign init_ack  = cmd && wdata[EV_INIT];
    assign flush_ack = cmd && wdata[EV_FLUSH];

    // ---- Which may come now ----
    logic [7:0] ask, now;                   // by kind
    always_comb begin
        ask = '0;
        ask[E_TRAP]   = trap;
        ask[E_FLUSH]  = flush_q;
        ask[E_SMI]    = smi_q && !smm;
        ask[E_INIT]   = init_q && !smm;
        ask[E_NMI]    = nmi_q && !nmi_off;
        ask[E_INTR]   = intr_q && intf;
        ask[E_STPCLK] = stpclk_q && !ran.v;
        ask[E_CODE]   = code_bp;
        now = ask;
        if (sh.v) {now[E_INTR], now[E_SMI]} = '0;       // ASSUMPTION A84: SMI# too, or STI and HLT could part
        if (ss.v) now = '0;
        any    = now != '0;
        shaded = (ask & ~now & ~(8'd1 << E_CODE)) != '0;
        kind   = E_CODE;
        for (int i = 6; i >= 0; i--) if (now[i]) kind = 3'(i);
        // The debug trap of an I/O instruction waits if SMI# traps it
        if (now[E_SMI] && io.v) kind = now[E_FLUSH] ? E_FLUSH : E_SMI;
        rdata = {19'd0, io.v, tf, stpclk_q, halted.v, smm, now};
    end

    // In stop grant the loop looks at STPCLK# alone, in Halt at all events but that
    assign wake    = granted ? !stpclk_q : (now & ~(8'd1 << E_STPCLK)) != '0;
    assign resting = waits && quiet;

    // ---- State ----
    function automatic mark_t age(mark_t m, logic next);
        return next ? '{m.v && m.fresh, 1'b0} : m;
    endfunction
    always_ff @(posedge clk) begin
        ss     <= age(ss, retired);
        sh     <= age(sh, retired);
        halted <= age(halted, retired);
        io     <= age(io, retired);
        ran    <= age(ran, retired);
        if (sti) sh <= 2'b11;
        if (iret || (cmd && wdata[EV_IRET])) nmi_off <= 1'b0;
        if (evt_we && wdata[EV_IO]) io <= 2'b11;
        if (enter || (cmd && wdata[EV_ENTER])) {ss, sh, halted, io} <= '0;
        // The loop writes nothing and completes nothing: anything else means that it has ended
        if (retired || cmd) waits <= 1'b0;
        if (cmd && wdata[EV_WAIT]) {waits, granted} <= {1'b1, wdata[EV_STILL]};
        if (!rst_n) waits <= 1'b0;
        if (cmd) begin
            if (wdata[EV_NMI]) nmi_off <= 1'b1;
            if (wdata[EV_SS]) ss <= 2'b11;
            if (wdata[EV_HALT]) begin
                halted   <= 2'b11;
                {ss, sh} <= '0;             // it is over: HLT is the instruction behind
            end
            if (wdata[EV_RAN]) ran <= 2'b10;
            if (wdata[EV_SMI]) begin
                smm         <= 1'b1;
                halted      <= '0;
                nmi_off_out <= nmi_off;
                nmi_off     <= 1'b1;
            end
            if (wdata[EV_RSM]) begin
                smm     <= 1'b0;
                nmi_off <= nmi_off_out;
            end
        end
        if (!rst_n || init_ack) begin
            {ss, sh, halted, io, ran} <= '0;
            {nmi_off, nmi_off_out, smm} <= '0;
        end
    end
endmodule
