// Pentium Pro local APIC (V3 7.4), adapted from the repository's
// intel_pentium/p5/src/p5_apic.sv. The fifth LVT entry handles PMIs.
// The timer counts in core clocks pending bus clock ratio support.
// Messages use a parallel valid/ready port in place of the 3-wire serial
// APIC bus: arbitration cycles, checksums and the arbitration ID are left to
// the agent behind the port, and the checksum bits of the ESR stay clear.
//
// ASSUMPTIONS, where the manual is silent:
//  * The timer base clock is clk, which is also the bus clock here.
//  * A bus message has an interrupt slot when fewer than two other vectors of
//    its priority level are requested or in service.
//  * Local sources (timer, error, LINT, self) always find a slot.
//  * An ExtINT request goes to the processor before the APIC's own vectors.
//    The LINT0 level is passed on, as an 8259A drops INTR itself.
//  * Register writes other than aligned dwords are ignored.
//  * The vector is chosen while the processor accepts INTR, so the spurious
//    vector is never needed.
module p6_apic import p6_pkg::*; (
    input  logic clk, rst_n,
    input  logic pmi,
    output logic sw_enabled,
    input  logic init,                   // INIT pin
    input  logic [3:0] id_pins,          // BE3#-BE0# at reset
    // registers
    input  logic req, we, dword,
    input  logic [11:0] addr,
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output logic ready,
    // local interrupt pins
    input  logic lint0, lint1,
    // to the processor
    output logic intr, extint,           // request; extint: the 8259A has the vector
    output logic [7:0] vector,
    input  logic ack,                    // the processor takes `vector`
    output logic nmi, smi, init_out,
    // messages sent; status 0 accepted, 1 retry, 2 no agent accepted it
    output logic tx_valid,
    output apic_msg_t tx_msg,
    input  logic tx_ready,
    input  logic [1:0] tx_status,
    input  logic rr_valid,               // remote read: rr_data is good
    input  logic [31:0] rr_data,
    // messages received, one clock each; never the APIC's own
    input  logic rx_valid,
    input  apic_msg_t rx_msg,
    output logic rx_hit, rx_retry,       // addressed here; no slot
    output logic rx_focus,               // lowest priority: already held here
    output logic [7:0] apr,              // priority for that arbitration
    output logic [31:0] rx_rdata         // remote read reply
);
    // delivery modes; 6 is StartUp
    localparam logic [2:0] FIXED = 0, LOWEST = 1, SMI = 2, REMOTE = 3, NMI = 4, INIT = 5, EXTINT = 7;
    logic [255:0] irr, isr, tmr;
    logic [3:0] id;
    logic [7:0] tpr, ppr, ldr;
    logic [3:0] dfr;
    logic [9:4] svr;
    logic [7:0] esr;
    logic [31:0] rrr;
    // LVT: vector, mode, polarity, trigger, mask, periodic
    typedef struct packed {logic periodic, mask, level, rirr, low; logic [2:0] mode; logic [7:0] vec;} lvt_t;
    lvt_t [4:0] lvt;                     // timer, LINT0, LINT1, error, performance
    logic [31:0] ic, cc;
    logic [2:0] dcr;
    logic [6:0] presc;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] icr_lo;                 // bit 12 reads as icr_busy
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0] icr_dest;
    logic icr_busy, eoi_busy;
    logic [7:0] eoi_vec;
    logic [1:0] pin_q;

    function automatic logic [7:0] top(input logic [255:0] v);
        top = 0;
        for (int i = 0; i < 256; i++) if (v[i]) top = 8'(i);
    endfunction
    logic [7:0] irrv, isrv;
    assign irrv = top(irr);
    assign isrv = top(isr);
    assign ppr = tpr[7:4] > isrv[7:4] ? tpr : {isrv[7:4], 4'b0};
    always_comb begin
        logic [3:0] m;
        m = irrv[7:4] > isrv[7:4] ? irrv[7:4] : isrv[7:4];
        if (tpr[7:4] >= irrv[7:4] && tpr[7:4] > isrv[7:4]) apr = tpr;
        else apr = {tpr[7:4] > m ? tpr[7:4] : m, 4'b0};
    end

    // Local pins, active high after the polarity bit
    logic [1:0] pin, pin_edge;
    assign pin = {lint1 ^ lvt[2].low, lint0 ^ lvt[1].low};
    assign pin_edge = pin & ~pin_q;
    always_comb begin
        extint = 0;
        for (int i = 0; i < 2; i++)
            if (pin[i] && lvt[i + 1].mode == EXTINT && !lvt[i + 1].mask) extint = 1;
    end
    assign sw_enabled = svr[8];
    assign intr = svr[8] && irrv[7:4] > ppr[7:4];
    assign vector = irrv;

    // Destination match, sec. 19.3.1.5
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic addressed(input apic_msg_t m);
        if (m.eoi) addressed = 0;
        else if (!m.logical) addressed = m.dest[3:0] == 4'hf || m.dest[3:0] == id;
        else if (dfr == 4'hf) addressed = (m.dest & ldr) != 0;
        else addressed = (m.dest[7:4] == 4'hf || m.dest[7:4] == ldr[7:4]) && (m.dest[3:0] & ldr[3:0]) != 0;
        // INIT level de-assert only synchronizes arbitration IDs.
        if (m.mode == INIT && m.trig && !m.level) addressed = 0;
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    logic rx_vectored, rx_illegal;
    assign rx_vectored = rx_msg.mode == FIXED || rx_msg.mode == LOWEST;
    assign rx_hit = rx_valid && addressed(rx_msg) && (svr[8] || !rx_vectored);
    assign rx_focus = irr[rx_msg.vector] || isr[rx_msg.vector];
    assign rx_illegal = rx_vectored && rx_msg.vector[7:4] == 0;
    always_comb begin
        logic [4:0] used;
        used = 0;
        for (int i = 0; i < 16; i++)
            if (4'(i) != rx_msg.vector[3:0] && (irr[{rx_msg.vector[7:4], 4'(i)}] || isr[{rx_msg.vector[7:4], 4'(i)}]))
                used = used + 5'd1;
        rx_retry = rx_hit && rx_vectored && !rx_illegal && used >= 2;
    end

    // Interrupt command register
    logic self_only, self_too, icr_vectored;
    apic_msg_t icr_msg;
    always_comb begin
        icr_msg = '0;
        icr_msg.mode = icr_lo[10:8];
        icr_msg.logical = icr_lo[11] && !icr_lo[19];
        icr_msg.level = icr_lo[14];
        icr_msg.trig = icr_lo[15];
        icr_msg.vector = icr_lo[7:0];
        icr_msg.dest = icr_lo[19] ? 8'h0f : icr_dest;
        self_only = icr_lo[19:18] == 2'b01;
        self_too = self_only || (icr_lo[19:18] != 2'b11 && addressed(icr_msg));
        tx_msg = icr_msg;
        if (eoi_busy) begin
            tx_msg = '0;
            tx_msg.eoi = 1;
            tx_msg.vector = eoi_vec;
        end
    end
    assign icr_vectored = icr_lo[10:8] == FIXED || icr_lo[10:8] == LOWEST;
    assign tx_valid = eoi_busy || (icr_busy && !self_only);
    // The command ends with this clock.
    logic icr_end, self_now;
    assign icr_end = icr_busy && !eoi_busy && (self_only || (tx_ready && !(tx_status == 1 && icr_vectored)));
    assign self_now = icr_end && self_too && (svr[8] || !icr_vectored || self_only);

    // Register file
    function automatic logic [31:0] read_reg(input logic [7:0] n);
        logic [7:0] w;
        w = {n[2:0], 5'b0};
        read_reg = 0;
        case (n)
            8'h02: read_reg = {4'b0, id, 24'b0};
            8'h03: read_reg = 32'h00040011;
            8'h08: read_reg = {24'b0, tpr};
            8'h09: read_reg = {24'b0, apr};
            8'h0a: read_reg = {24'b0, ppr};
            8'h0c: read_reg = rrr;
            8'h0d: read_reg = {ldr, 24'b0};
            8'h0e: read_reg = {dfr, 28'hfffffff};
            8'h0f: read_reg = {22'b0, svr, 4'hf};
            8'h28: read_reg = {24'b0, esr};
            8'h30: read_reg = {icr_lo[31:13], icr_busy, icr_lo[11:0]};
            8'h31: read_reg = {icr_dest, 24'b0};
            8'h32: read_reg = {14'b0, lvt[0].periodic, lvt[0].mask, 8'b0, lvt[0].vec};
            8'h34: read_reg = {15'b0, lvt[4].mask, 5'b0, lvt[4].mode, lvt[4].vec};
            8'h35, 8'h36: read_reg = {15'b0, lvt[n[1:0]].mask, lvt[n[1:0]].level, lvt[n[1:0]].rirr, lvt[n[1:0]].low, 2'b0,
                                      lvt[n[1:0]].mode, lvt[n[1:0]].vec};
            8'h37: read_reg = {15'b0, lvt[3].mask, 8'b0, lvt[3].vec};
            8'h38: read_reg = ic;
            8'h39: read_reg = cc;
            8'h3e: read_reg = {28'b0, dcr[2], 1'b0, dcr[1:0]};
            default: case (n[7:3])
                5'h02: read_reg = isr[w +: 32];
                5'h03: read_reg = tmr[w +: 32];
                5'h04: read_reg = irr[w +: 32];
                default: ;
            endcase
        endcase
    endfunction
    function automatic logic present(input logic [7:0] n);
        present = (n >= 8'h10 && n <= 8'h28) || (n inside {8'h02, 8'h03, [8'h08:8'h0f], 8'h30, 8'h31, 8'h32,
                                                           [8'h34:8'h39], 8'h3e});
    endfunction
    logic [7:0] rn;
    logic [1:0] li;
    logic wr, rd, wr_eoi, wr_icr;
    assign rn = addr[11:4];
    assign li = rn[1:0];
    assign rdata = addr[3:2] == 0 ? read_reg(rn) >> {addr[1:0], 3'b000} : 32'd0;
    assign rx_rdata = read_reg(rx_msg.vector);
    assign wr_eoi = we && rn == 8'h0b;
    assign wr_icr = we && rn == 8'h30;
    // A second command or EOI message waits for the one being sent.
    assign ready = !((wr_eoi && eoi_busy) || (wr_icr && icr_busy));
    assign wr = req && we && ready && dword && addr[3:0] == 0;
    assign rd = req && !we && addr[3:2] == 0;

    // Timer: prescaler 2, 4, ... 128, or 1
    logic tick, expire;
    assign tick = dcr == 3'd7 || (presc & 7'((8'd2 << dcr) - 8'd1)) == 7'((8'd2 << dcr) - 8'd1);
    assign expire = tick && cc == 1 && !(wr && rn == 8'h38);

    // Requests and errors collected in one clock
    logic [255:0] set_irr, set_tmr, clr_tmr;
    logic [7:0] err;
    logic want_nmi, want_smi, want_init;
    always_comb begin
        set_irr = '0;
        set_tmr = '0;
        err = 0;
        want_nmi = 0;
        want_smi = 0;
        want_init = 0;
        // local sources
        if (pmi && !lvt[4].mask) begin
            case (lvt[4].mode)
                FIXED: if (lvt[4].vec[7:4] == 0) err[6] = 1; else set_irr[lvt[4].vec] = 1;
                NMI: want_nmi = 1;
                SMI: want_smi = 1;
                default: ;
            endcase
        end
        if (expire && !lvt[0].mask) begin
            if (lvt[0].vec[7:4] == 0) err[6] = 1;
            else set_irr[lvt[0].vec] = 1;
        end
        for (int i = 1; i < 3; i++) if (!lvt[i].mask) begin
            if (lvt[i].mode == NMI && pin_edge[i - 1]) want_nmi = 1;
            if (lvt[i].mode == FIXED && (lvt[i].level ? pin[i - 1] && !lvt[i].rirr : pin_edge[i - 1])) begin
                if (lvt[i].vec[7:4] == 0) err[6] = 1;
                else begin
                    set_irr[lvt[i].vec] = 1;
                    set_tmr[lvt[i].vec] = lvt[i].level;
                end
            end
        end
        // self interrupts, and commands that include this processor
        if (self_now) case (icr_lo[10:8])
            FIXED, LOWEST: if (icr_lo[7:4] == 0) err[6] = 1;
                           else set_irr[icr_lo[7:0]] = 1;
            SMI: want_smi = 1;
            NMI: want_nmi = 1;
            INIT: want_init = 1;
            default: ;
        endcase
        if (icr_end && !self_only) begin
            if (icr_vectored && icr_lo[7:4] == 0) err[5] = 1;
            if (tx_status == 2 && !self_too) err[2] = 1;
        end
        // messages
        if (rx_hit && !rx_retry) begin
            if (rx_illegal) err[6] = 1;
            else case (rx_msg.mode)
                FIXED, LOWEST: begin
                    set_irr[rx_msg.vector] = 1;
                    set_tmr[rx_msg.vector] = rx_msg.trig;
                end
                SMI: want_smi = 1;
                NMI: want_nmi = 1;
                INIT: want_init = 1;
                default: ;               // The package consumes accepted startup messages
            endcase
        end
        clr_tmr = set_irr & ~set_tmr;
        // unimplemented registers
        if (req && ready && (!present(rn) || addr[3:2] != 0)) err[7] = 1;
        // the error interrupt itself
        if ((err & ~esr) != 0 && !lvt[3].mask && lvt[3].vec[7:4] != 0) set_irr[lvt[3].vec] = 1;
    end

    logic init_q, state_init;
    assign state_init = want_init || (init && !init_q);
    always_ff @(posedge clk) begin
        nmi <= rst_n && want_nmi;
        smi <= rst_n && want_smi;
        init_out <= rst_n && want_init;
        init_q <= init || !rst_n;
        pin_q <= pin;
        if (!rst_n || state_init) begin
            // INIT does everything RESET does except to the APIC ID.
            if (!rst_n) id <= id_pins;
            irr <= '0; isr <= '0; tmr <= '0;
            tpr <= 0; ldr <= 0; dfr <= 4'hf; svr <= 6'h0f; esr <= 0; rrr <= 0;
            for (int i = 0; i < 5; i++) lvt[i] <= '{mask: 1'b1, default: '0};
            ic <= 0; cc <= 0; dcr <= 0; presc <= 0;
            icr_lo <= 0; icr_dest <= 0; icr_busy <= 0; eoi_busy <= 0; eoi_vec <= 0;
        end else begin
            irr <= (irr & ~(ack ? 256'd1 << vector : 256'd0)) | set_irr;
            if (ack) isr[vector] <= 1;
            tmr <= (tmr & ~clr_tmr) | set_tmr;
            esr <= (rd && rn == 8'h28 ? 8'd0 : esr) | err;
            // timer
            presc <= presc + 7'd1;
            if (tick && cc != 0) cc <= cc == 1 && lvt[0].periodic ? ic : cc - 32'd1;
            // level-triggered pins wait for their EOI
            for (int i = 1; i < 3; i++)
                if (!lvt[i].mask && lvt[i].mode == FIXED && lvt[i].level && pin[i - 1] && lvt[i].vec[7:4] != 0) lvt[i].rirr <= 1;
            // sending
            if (eoi_busy && tx_ready) eoi_busy <= 0;
            if (icr_end) begin
                icr_busy <= 0;
                if (icr_lo[10:8] == REMOTE && !self_only) begin
                    icr_lo[17:16] <= rr_valid ? 2'b10 : 2'b00;
                    if (rr_valid) rrr <= rr_data;
                end
            end
            if (pmi) lvt[4].mask <= 1;
            if (wr) case (rn)
                8'h02: id <= wdata[27:24];
                8'h08: tpr <= wdata[7:0];
                8'h0b: begin
                    isr[isrv] <= 0;
                    if (tmr[isrv] && isrv != 0) begin
                        eoi_busy <= 1;
                        eoi_vec <= isrv;
                    end
                    for (int i = 1; i < 3; i++) if (lvt[i].vec == isrv) lvt[i].rirr <= 0;
                end
                8'h0d: ldr <= wdata[31:24];
                8'h0e: dfr <= wdata[31:28];
                8'h0f: begin
                    svr <= wdata[9:4];
                    if (!wdata[8]) for (int i = 0; i < 5; i++) lvt[i].mask <= 1;
                end
                8'h30: begin
                    icr_lo <= {12'b0, wdata[19:18], wdata[10:8] == REMOTE ? 2'b01 : 2'b00, wdata[15:14], 2'b0, wdata[11:0]};
                    icr_busy <= 1;
                end
                8'h31: icr_dest <= wdata[31:24];
                8'h32: begin
                    lvt[0].vec <= wdata[7:0];
                    lvt[0].mask <= wdata[16] || !svr[8];
                    lvt[0].periodic <= wdata[17];
                end
                8'h34: begin
                    lvt[4].vec <= wdata[7:0]; lvt[4].mode <= wdata[10:8];
                    lvt[4].mask <= wdata[16] || !svr[8];
                end
                8'h35, 8'h36: begin
                    lvt[li].vec <= wdata[7:0];
                    lvt[li].mode <= wdata[10:8];
                    lvt[li].low <= wdata[13];
                    lvt[li].level <= wdata[15];
                    lvt[li].mask <= wdata[16] || !svr[8];
                end
                8'h37: begin
                    lvt[3].vec <= wdata[7:0];
                    lvt[3].mask <= wdata[16] || !svr[8];
                end
                8'h38: begin
                    ic <= wdata;
                    cc <= wdata;
                    presc <= 0;
                end
                8'h3e: dcr <= {wdata[3], wdata[1:0]};
                default: ;
            endcase
        end
    end
endmodule
