// System state and the sequences that change it: exception and interrupt
// delivery through interrupt and trap gates, IRET, MOV CR, LGDT, LIDT, LTR,
// INVLPG, CLI and STI (V3 chapters 2 to 6).
//
// A state machine and not microcode (ASSUMPTION P21). It starts when the
// oldest micro-op reports an exception or is a system instruction. By then
// everything younger is cancelled; it waits for the stores, works on memory
// through the MMU and the data cache, changes the state at the end and says
// where fetching goes on. Nothing is changed if a check fails.
//
// Hardware interrupts: INTR with its vector, taken between instructions while
// IF is set, and NMI. `hold` makes retirement stop at the next instruction
// boundary, and `take` says it has. HLT waits here for one.
// ASSUMPTION P22: the vector is on `intr_vec` in the clock of `inta`; the
// bus cycles of the acknowledge come with the bus unit.
//
// Not there: task gates and task switches, 16-bit gates and stacks, LDT,
// virtual-8086 mode. These stop the core.
module p6_sys
    import p6_pkg::*;
(
    input  logic          clk, rst_n,
    input  sys_t          rst_sys,               // state after reset
    output sys_t          sys,
    // Interrupts
    input  logic          intr,
    input  logic [7:0]    intr_vec,
    input  logic          nmi,
    output logic          inta,
    output logic          hold,                  // stop at the next instruction boundary
    input  logic          take,                  // ... it has; `eip` is the instruction not started
    input  logic          retired,               // an instruction has retired
    output logic          shadow,                // one instruction runs before interrupts count again
    output logic          halted_if0,            // HLT with interrupts off: only NMI wakes it
    // The oldest micro-op
    input  logic          fault,
    input  logic [9:0]    code,                  // vector, V_SOFT | vector, V_SYS | {field, SY_*}
    input  logic [3:0]    f_err,                 // page fault: {RSVD, U, W, P}
    input  logic [31:0]   f_cr2,
    input  logic [31:0]   eip, next,
    input  lreg_t         dst,
    input  logic          sb_empty,
    input  logic          df,
    // Registers, only written while nothing is in the engine
    input  logic [31:0]   esp, t0,
    input  logic [5:0]    af,
    output logic          reg_we,
    output lreg_t         reg_r,
    output logic [31:0]   reg_d,
    output logic          fl_we,
    output logic [5:0]    fl,
    output logic          df_d,
    // Translation
    output logic          busy,                  // fetching stands still
    output logic          m_v, m_wr, m_sup,
    output logic [31:0]   m_la,
    input  logic          m_hit, m_fault,
    input  logic [35:12]  m_pa,
    input  logic [31:0]   m_cr2,
    input  logic [3:0]    m_err,
    output logic          forget,                // forget walks and reported faults
    output logic          tlb_flush, tlb_flush_all, tlb_inv,
    output logic [31:0]   inv_la,
    // Data cache
    output logic          c_v, c_wr,
    output logic [35:3]   c_pa,
    output logic [7:0]    c_be,
    output logic [63:0]   c_wd,
    input  logic          c_ack,
    input  logic [63:0]   c_rd,
    // Results
    output logic          go,                    // fetch at go_la
    output logic [31:0]   go_la,
    output logic          stop,                  // the core halts
    output logic [31:0]   stop_vector, stop_eip,
    output logic [31:0]   cr2,
    output logic [3:0]    pf_err,
    // For the test bench: a system instruction has ended (1), an exception or
    // software interrupt has been delivered (2), a hardware interrupt (3)
    output logic [1:0]    ev,
    output logic [7:0]    ev_vec,
    output logic [31:0]   ev_err, ev_eip
);
    typedef enum logic [4:0] {
        IDLE, DRAIN, START, MT, MA,
        GATE, GATEC, CSC, TSSR, TSSC, SSC, ACC1, ACC2, PUSH, COMMIT,
        POPC, RCS, ROUT, RSS, RACC1, RACC2, RET,
        DTR, TRD, DONE, SHUT, HALT
    } st_t;
    st_t st, ret;

    logic [31:0] cr0, cr4;
    logic [31:0] gdt_base, idt_base, tr_base;
    logic [15:0] gdt_limit, idt_limit;
    logic [31:0] tr_limit;
    logic [15:0] cs_sel, ss_sel;
    logic [1:0]  cpl;
    logic        cs32, ss32;
    logic [17:0] eflh;                           // EFLAGS 31-14, 13-12 (IOPL), 9-8 (IF, TF)
    logic [5:0][31:0] base;
    logic [31:0] cr3;
    logic [1:0]  iopl;
    logic        ifl, tf;

    always_comb begin
        sys.cs32 = cs32; sys.ss32 = ss32;
        sys.efl = 32'h2; sys.efl[31:14] = eflh; sys.efl[13:12] = iopl; sys.efl[9] = ifl; sys.efl[8] = tf;
        sys.base = base;
        sys.pe = cr0[0]; sys.pg = cr0[31]; sys.wp = cr0[16];
        sys.pse = cr4[4]; sys.pae = cr4[5]; sys.pge = cr4[7];
        sys.user = cpl == 3; sys.cr3 = cr3;
    end

    // ------------------------------------------------------------------
    // The request
    logic [9:0]  rcode;
    logic [31:0] reip, rnext;
    lreg_t       rdst;
    logic [3:0]  sop;                            // system instruction
    logic [2:0]  sf;                             // ... its field
    assign sop = rcode[3:0];
    assign sf = rcode[6:4];

    // The event being delivered
    logic [7:0]  vec;
    logic        swi, dlv, hw;                      // INT n; a delivery is under way
    logic [31:0] err;
    function automatic logic has_err(input logic [7:0] v);
        return v == 8 || (v >= 10 && v <= 14) || v == 17;
    endfunction
    function automatic logic contributory(input logic [7:0] v);
        return v == 0 || (v >= 10 && v <= 13);
    endfunction

    // ------------------------------------------------------------------
    // NMI is taken on its edge, and then not again until an IRET
    logic nmi_q, nmi_pend, nmi_blk, sti_shadow;
    logic nmi_req, intr_req;
    assign nmi_req = nmi_pend && !nmi_blk;
    assign intr_req = intr && ifl;
    assign hold = cr0[0] && st == IDLE && !sti_shadow && (intr_req || nmi_req);
    assign shadow = sti_shadow;
    logic accept;                                // the interrupt is taken in this clock
    assign accept = (st == IDLE && take) || (st == HALT && (intr_req || nmi_req));
    assign inta = accept && !nmi_req;
    assign halted_if0 = st == HALT && !ifl;

    // ------------------------------------------------------------------
    // One access of up to eight bytes, in pieces of one quadword each
    logic [31:0] ma;                             // address
    logic [3:0]  mlen, mdone;
    logic        mwr, msup;
    logic [63:0] mwd, mrd;
    logic [35:12] mpa;
    logic [31:0] cur;
    logic [3:0]  off, piece;
    logic [63:0] bmask;
    assign cur = ma + 32'(mdone);
    assign off = {1'b0, cur[2:0]};
    assign piece = mlen - mdone < 4'd8 - off ? mlen - mdone : 4'd8 - off;
    always_comb for (int i = 0; i < 8; i++) bmask[8*i +: 8] = {8{4'(i) < piece}};
    assign m_v = st == MT;
    assign m_wr = mwr;
    assign m_sup = msup;
    assign m_la = cur;
    assign c_v = st == MA;
    assign c_wr = mwr;
    assign c_pa = {mpa, cur[11:3]};
    assign c_be = 8'((9'd1 << piece) - 9'd1) << off[2:0];
    assign c_wd = (mwd >> {mdone[2:0], 3'b0}) << {off[2:0], 3'b0};

    // ------------------------------------------------------------------
    // Descriptors
    // Not every bit of a descriptor or of EFLAGS is looked at
    /* verilator lint_off UNUSEDSIGNAL */
    logic [63:0] gate, csd, ssd;
    logic [15:0] nsel, nss;                      // selectors to load
    logic [31:0] neip, nesp, nfl;
    logic [1:0]  ncpl;
    logic        inner, outer;                   // the stack changes
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [31:0] dbase(input logic [63:0] d);
        return {d[63:56], d[39:16]};
    endfunction
    function automatic logic in_gdt(input logic [15:0] s);
        return {s[15:3], 3'b111} <= gdt_limit;
    endfunction
    function automatic logic [31:0] sel_err(input logic [15:0] s, input logic ext);
        return {16'b0, s[15:2], 1'b0, ext};
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    logic ext;                                   // the fault comes while delivering an exception
    assign ext = dlv && !swi;                    // also set for a hardware interrupt

    // Frame to push, deepest first: SS, ESP, EFLAGS, CS, EIP, error code
    logic [2:0]  pi;                             // next of them
    logic        perr;
    logic [31:0] pword;
    logic [31:0] eflags;
    always_comb begin
        eflags = sys.efl;
        {eflags[11], eflags[7], eflags[6], eflags[4], eflags[2], eflags[0]} = af;
        eflags[10] = df;
    end
    always_comb case (pi)
        0: pword = {16'b0, ss_sel};
        1: pword = esp;
        2: begin pword = eflags; if (!swi && !hw && vec != 8) pword[16] = 1; end   // RF for faults
        3: pword = {16'b0, cs_sel};
        4: pword = swi ? rnext : reip;
        default: pword = err;
    endcase

    assign busy = st != IDLE;
    assign stop = st == SHUT;
    assign go = st == DONE;
    assign stop_eip = reip;

    // Where things are written
    logic done_int, done_ret;
    assign done_int = st == COMMIT;
    assign done_ret = st == RET;
    always_comb begin
        reg_we = 0; reg_r = 5'd4; reg_d = nesp; fl_we = 0;
        fl = {nfl[11], nfl[7], nfl[6], nfl[4], nfl[2], nfl[0]}; df_d = nfl[10];
        if (done_int || done_ret) reg_we = 1;
        if (done_ret) fl_we = 1;
        if (st == START && sop == SY_MOVFCR && rcode[9:8] == 2'b01 && cpl == 0 && sf inside {3'd0, 3'd2, 3'd3, 3'd4}) begin
            reg_we = 1; reg_r = rdst;
            reg_d = sf == 0 ? cr0 : sf == 2 ? cr2 : sf == 3 ? cr3 : cr4;
        end
    end

    logic [31:0] gsel;                           // address of a descriptor in the GDT
    assign gsel = gdt_base + {16'b0, nsel[15:3], 3'b0};

    always_ff @(posedge clk) begin
        // Access memory, then go on at `after`
        `define ACCESS(addr, n, write, data, sup, after) \
            begin ma <= addr; mlen <= n; mwr <= write; mwd <= data; msup <= sup; mdone <= 0; mrd <= '0; ret <= after; st <= MT; end
        // An exception found here: of a system instruction, or during a delivery
        `define RAISE(v, e) \
            begin \
                if (dlv && !swi && !hw && vec == 8) begin st <= SHUT; stop_vector <= 8; end \
                else begin \
                    if (dlv && !swi && !hw && ((contributory(vec) && contributory(v)) || (vec == 14 && (contributory(v) || (v) == 8'd14)))) \
                        begin vec <= 8; err <= 0; end \
                    else begin vec <= v; err <= e; end \
                    swi <= 0; hw <= 0; dlv <= 1; st <= GATE; \
                end \
            end
        nmi_q <= nmi;
        if (nmi && !nmi_q) nmi_pend <= 1;
        if (retired) sti_shadow <= 0;
        ev <= 0; forget <= 0; tlb_flush <= 0; tlb_flush_all <= 0; tlb_inv <= 0;
        case (st)
            IDLE: if (take) begin
                reip <= eip; dlv <= 1; swi <= 0; hw <= 1; st <= DRAIN; sti_shadow <= 0;
                if (nmi_req) begin vec <= 8'd2; nmi_pend <= 0; nmi_blk <= 1; end
                else vec <= intr_vec;
                err <= 0; rcode <= 10'h3ff;
            end else if (fault && cr0[0]) begin
                sti_shadow <= 0; hw <= 0;
                rcode <= code; reip <= eip; rnext <= next; rdst <= dst; dlv <= 0; swi <= 0; st <= DRAIN;
                if (code == {2'b0, 8'd14}) begin cr2 <= f_cr2; pf_err <= f_err; end
            end
            DRAIN: if (sb_empty) begin st <= START; forget <= 1; end
            START: if (hw) st <= GATE;
                   else case (rcode[9:8])
                2'b00: begin                     // an exception
                    vec <= rcode[7:0]; dlv <= 1; st <= GATE;
                    err <= rcode[7:0] == 14 ? {28'b0, pf_err} : 32'd0;
                end
                2'b11: begin vec <= rcode[7:0]; swi <= 1; dlv <= 1; err <= 0; st <= GATE; end
                2'b10: if (cpl != 0) `RAISE(8'd13, 32'd0) else st <= HALT;
                default: begin                   // system instructions
                    st <= DONE; go_la <= base[1] + rnext; ev <= 1; ev_eip <= reip;
                    if (sop == 0) begin st <= SHUT; stop_vector <= 32'h100; ev <= 0; end
                    else if (sop inside {SY_CLI, SY_STI}) begin
                        if (cpl > iopl) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                        else begin ifl <= sop == SY_STI; if (sop == SY_STI && !ifl) sti_shadow <= 1; end
                    end else if (sop != SY_IRET && cpl != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                    else case (sop)
                        SY_IRET: begin
                            ev <= 0; dlv <= 0;
                            if (eflags[14] || !ss32 || !cs32) begin st <= SHUT; stop_vector <= 32'h100; end
                            else `ACCESS(base[2] + esp, 4'd8, 1'b0, 64'b0, cpl != 3, POPC)
                        end
                        SY_MOVTCR: case (sf)
                            0: if ((t0[31] && !t0[0]) || (t0[29] && !t0[30])) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                               else begin cr0 <= (t0 & 32'he005003f) | 32'h10; tlb_flush_all <= 1; end
                            2: cr2 <= t0;
                            3: begin cr3 <= t0 & 32'hfffff018 | (cr4[5] ? t0 & 32'hfe0 : 32'b0); tlb_flush <= 1; end
                            4: if ((t0 & ~32'h000001ff) != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                               else begin cr4 <= t0; tlb_flush_all <= 1; end
                            default: begin ev <= 0; `RAISE(8'd6, 32'd0) end
                        endcase
                        SY_MOVFCR: if (!(sf inside {3'd0, 3'd2, 3'd3, 3'd4})) begin ev <= 0; `RAISE(8'd6, 32'd0) end
                        SY_INVLPG: begin tlb_inv <= 1; inv_la <= base[sf] + t0; end
                        SY_LGDT, SY_LIDT: begin ev <= 0; `ACCESS(base[sf] + t0, 4'd6, 1'b0, 64'b0, 1'b1, DTR) end
                        SY_LTR: begin
                            ev <= 0; nsel <= t0[15:0];
                            if (t0[15:2] == 0 || t0[2] || !in_gdt(t0[15:0])) `RAISE(8'd13, sel_err(t0[15:0], 1'b0))
                            else `ACCESS(gdt_base + {16'b0, t0[15:3], 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, TRD)
                        end
                        default: begin st <= SHUT; stop_vector <= 32'h100; ev <= 0; end
                    endcase
                end
            endcase

            HALT: if (intr_req || nmi_req) begin
                reip <= rnext; dlv <= 1; swi <= 0; hw <= 1; err <= 0; st <= GATE;
                if (nmi_req) begin vec <= 8'd2; nmi_pend <= 0; nmi_blk <= 1; end
                else vec <= intr_vec;
            end

            // --------------------------------------------------------------
            // Memory
            MT: if (m_hit) begin
                if (m_fault) begin
                    cr2 <= m_cr2; pf_err <= m_err; forget <= 1;
                    `RAISE(8'd14, {28'b0, m_err})
                end else begin mpa <= m_pa; st <= MA; end
            end
            MA: if (c_ack) begin
                mrd <= mrd | (((c_rd >> {off[2:0], 3'b0}) & bmask) << {mdone[2:0], 3'b0});
                mdone <= mdone + piece;
                st <= mdone + piece == mlen ? ret : MT;
            end

            // --------------------------------------------------------------
            // Delivery: gate, code segment, new stack, frame
            GATE: if ({8'b0, vec, 3'b111} > {3'b0, idt_limit}) `RAISE(8'd13, {21'b0, vec, 1'b0, 1'b1, ext})
                  else `ACCESS(idt_base + {21'b0, vec, 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, GATEC)
            GATEC: begin
                gate <= mrd; nsel <= mrd[31:16]; neip <= {mrd[63:48], mrd[15:0]}; inner <= 0;
                if (mrd[44] || !(mrd[43:40] inside {4'h5, 4'h6, 4'h7, 4'he, 4'hf})) `RAISE(8'd13, {21'b0, vec, 1'b0, 1'b1, ext})
                else if (swi && mrd[46:45] < cpl) `RAISE(8'd13, {21'b0, vec, 3'b010})
                else if (!mrd[47]) `RAISE(8'd11, {21'b0, vec, 1'b0, 1'b1, ext})
                else if (!(mrd[43:40] inside {4'he, 4'hf})) begin st <= SHUT; stop_vector <= 32'h100; end
                else if (mrd[31:18] == 0) `RAISE(8'd13, {31'b0, ext})
                else if (mrd[18]) begin st <= SHUT; stop_vector <= 32'h100; end
                else if (!in_gdt(mrd[31:16])) `RAISE(8'd13, sel_err(mrd[31:16], ext))
                else `ACCESS(gdt_base + {16'b0, mrd[31:19], 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, CSC)
            end
            CSC: begin
                csd <= mrd;
                if (!mrd[44] || !mrd[43] || mrd[46:45] > cpl) `RAISE(8'd13, sel_err(nsel, ext))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, ext))
                else if (!mrd[54] || !ss32) begin st <= SHUT; stop_vector <= 32'h100; end
                else begin
                    ncpl <= mrd[42] ? cpl : mrd[46:45];
                    if (!mrd[42] && mrd[46:45] < cpl) begin inner <= 1; st <= TSSR; end
                    else st <= ACC1;
                end
            end
            TSSR: if ({27'b0, ncpl, 3'b0} + 32'd9 > tr_limit) `RAISE(8'd10, sel_err(16'h0, ext))
                  else `ACCESS(tr_base + 32'd4 + {27'b0, ncpl, 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, TSSC)
            TSSC: begin
                nesp <= mrd[31:0]; nss <= mrd[47:32];
                if (mrd[47:34] == 0) `RAISE(8'd10, {31'b0, ext})
                else if (mrd[34] || !in_gdt(mrd[47:32]) || mrd[33:32] != ncpl) `RAISE(8'd10, sel_err(mrd[47:32], ext))
                else `ACCESS(gdt_base + {16'b0, mrd[47:35], 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, SSC)
            end
            SSC: begin
                ssd <= mrd;
                if (!mrd[44] || mrd[43] || !mrd[41] || mrd[46:45] != ncpl) `RAISE(8'd10, sel_err(nss, ext))
                else if (!mrd[47]) `RAISE(8'd12, sel_err(nss, ext))
                else if (!mrd[54]) begin st <= SHUT; stop_vector <= 32'h100; end
                else st <= ACC1;
            end
            // The accessed bits of the descriptors
            ACC1: begin
                pi <= inner ? 3'd0 : 3'd2; perr <= !swi && !hw && has_err(vec);
                if (!inner) nesp <= esp;
                if (!csd[40]) `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, csd[47:41], 1'b1}, 1'b1, ACC2)
                else st <= ACC2;
            end
            ACC2: if (inner && !ssd[40]) begin ssd[40] <= 1; `ACCESS(gdt_base + {16'b0, nss[15:3], 3'b0} + 32'd5, 4'd1, 1'b1, {56'b0, ssd[47:41], 1'b1}, 1'b1, ACC2) end
                  else st <= PUSH;
            PUSH: if (pi == 6 || (pi == 5 && !perr)) st <= COMMIT;
                  else begin
                      pi <= pi + 3'd1; nesp <= nesp - 32'd4;
                      `ACCESS((inner ? dbase(ssd) : base[2]) + nesp - 32'd4, 4'd4, 1'b1, {32'b0, pword}, ncpl != 3, PUSH)
                  end
            COMMIT: begin
                cs_sel <= {nsel[15:2], ncpl}; base[1] <= dbase(csd); cs32 <= 1; cpl <= ncpl;
                if (inner) begin ss_sel <= nss; base[2] <= dbase(ssd); ss32 <= 1; end
                tf <= 0; eflh[0] <= 0; eflh[2] <= 0; eflh[3] <= 0;        // NT, RF, VM
                if (!gate[40]) ifl <= 0;          // an interrupt gate
                go_la <= dbase(csd) + neip; st <= DONE; dlv <= 0;
                ev <= hw ? 2'd3 : 2'd2; ev_vec <= vec; ev_err <= err; ev_eip <= swi ? rnext : reip;
            end

            // --------------------------------------------------------------
            // IRET
            POPC: begin
                neip <= mrd[31:0]; nsel <= mrd[47:32];
                `ACCESS(base[2] + esp + 32'd8, 4'd4, 1'b0, 64'b0, cpl != 3, RCS)
            end
            RCS: begin
                nfl <= mrd[31:0]; outer <= nsel[1:0] > cpl; ncpl <= nsel[1:0];
                if (mrd[17] && cpl == 0) begin st <= SHUT; stop_vector <= 32'h100; end
                else if (nsel[15:2] == 0) `RAISE(8'd13, 32'd0)
                else if (nsel[2]) begin st <= SHUT; stop_vector <= 32'h100; end
                else if (!in_gdt(nsel) || nsel[1:0] < cpl) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else `ACCESS(gsel, 4'd8, 1'b0, 64'b0, 1'b1, ROUT)
            end
            ROUT: begin
                csd <= mrd;
                if (!mrd[44] || !mrd[43] || (mrd[42] ? mrd[46:45] > ncpl : mrd[46:45] != ncpl)) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 1'b0))
                else if (!mrd[54]) begin st <= SHUT; stop_vector <= 32'h100; end
                else if (outer) `ACCESS(base[2] + esp + 32'd12, 4'd8, 1'b0, 64'b0, cpl != 3, RSS)
                else begin nesp <= esp + 32'd12; st <= RACC1; end
            end
            RSS: begin
                nesp <= mrd[31:0]; nss <= mrd[47:32];
                if (mrd[47:34] == 0) `RAISE(8'd13, 32'd0)
                else if (mrd[34] || !in_gdt(mrd[47:32]) || mrd[33:32] != ncpl) `RAISE(8'd13, sel_err(mrd[47:32], 1'b0))
                else `ACCESS(gdt_base + {16'b0, mrd[47:35], 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, RACC1)
            end
            RACC1: begin
                if (outer && ret == RACC1) begin     // the stack descriptor has just been read
                    ssd <= mrd; ret <= RACC2;
                    if (!mrd[44] || mrd[43] || !mrd[41] || mrd[46:45] != ncpl) `RAISE(8'd13, sel_err(nss, 1'b0))
                    else if (!mrd[47]) `RAISE(8'd12, sel_err(nss, 1'b0))
                    else if (!mrd[54]) begin st <= SHUT; stop_vector <= 32'h100; end
                end else if (!csd[40]) begin
                    csd[40] <= 1; `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, csd[47:41], 1'b1}, 1'b1, RACC2)
                end else st <= RACC2;
            end
            RACC2: if (outer && !ssd[40]) begin ssd[40] <= 1; `ACCESS(gdt_base + {16'b0, nss[15:3], 3'b0} + 32'd5, 4'd1, 1'b1, {56'b0, ssd[47:41], 1'b1}, 1'b1, RACC2) end
                   else if (outer && !csd[40]) begin csd[40] <= 1; `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, csd[47:41], 1'b1}, 1'b1, RACC2) end
                   else st <= RET;
            RET: begin
                cs_sel <= nsel; base[1] <= dbase(csd); cs32 <= 1; cpl <= ncpl;
                if (outer) begin ss_sel <= nss; base[2] <= dbase(ssd); ss32 <= 1; end
                nmi_blk <= 0;
                // What the level before the return may change
                tf <= nfl[8]; eflh[0] <= nfl[14]; eflh[2] <= 0; eflh[4] <= nfl[18]; eflh[7] <= nfl[21];
                if (cpl <= iopl) ifl <= nfl[9];
                if (cpl == 0) begin iopl <= nfl[13:12]; eflh[5] <= nfl[19]; eflh[6] <= nfl[20]; end
                go_la <= dbase(csd) + neip; st <= DONE; ev <= 1; ev_eip <= reip;
            end

            // --------------------------------------------------------------
            DTR: begin
                if (sop == SY_LGDT) begin gdt_limit <= mrd[15:0]; gdt_base <= mrd[47:16]; end
                else begin idt_limit <= mrd[15:0]; idt_base <= mrd[47:16]; end
                st <= DONE; ev <= 1; ev_eip <= reip;
            end
            TRD: begin
                if (mrd[44] || (mrd[43:40] & 4'b0111) != 4'b0001 || mrd[41]) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 1'b0))
                else begin
                    tr_base <= dbase(mrd); tr_limit <= mrd[55] ? {mrd[51:48], mrd[15:0], 12'hfff} : {12'b0, mrd[51:48], mrd[15:0]};
                    // the descriptor becomes busy
                    `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, mrd[47:42], 1'b1, mrd[40]}, 1'b1, DONE)
                    ev <= 1; ev_eip <= reip;
                end
            end
            DONE: begin st <= IDLE; forget <= 1; end
            default: ;
        endcase
        if (!rst_n) begin
            st <= IDLE; dlv <= 0; swi <= 0; hw <= 0; nmi_q <= 0; nmi_pend <= 0; nmi_blk <= 0; sti_shadow <= 0; cr2 <= 0; pf_err <= 0;
            cr0 <= 32'h10 | {31'b0, rst_sys.pe} | {rst_sys.pg, 14'b0, rst_sys.wp, 16'b0};
            cr4 <= {24'b0, rst_sys.pge, 1'b0, rst_sys.pae, rst_sys.pse, 4'b0};
            cr3 <= rst_sys.cr3; base <= rst_sys.base; cs32 <= rst_sys.cs32; ss32 <= rst_sys.ss32;
            eflh <= rst_sys.efl[31:14]; iopl <= rst_sys.efl[13:12]; ifl <= rst_sys.efl[9]; tf <= rst_sys.efl[8];
            cpl <= rst_sys.user ? 2'd3 : 2'd0;
            cs_sel <= rst_sys.user ? 16'h1b : 16'h08; ss_sel <= rst_sys.user ? 16'h23 : 16'h10;
            gdt_base <= 0; idt_base <= 0; tr_base <= 0; gdt_limit <= 0; idt_limit <= 0; tr_limit <= 0;
        end
        `undef ACCESS
        `undef RAISE
    end
endmodule
