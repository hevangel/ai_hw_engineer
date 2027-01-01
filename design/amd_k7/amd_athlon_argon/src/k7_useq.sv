// Microcode sequencer: MEROM, MEDEC and MESEQ of the vector path, and the start of exceptions (specification 8.5, 8.7).
//
// The word that belongs to the instruction in EDEC, or to an exception, is always at the output of the ROM when it is needed.
module k7_useq
    import k7_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        flush,
    input  mode_t       mode,
    // The instruction that enters EDEC, and the one that is there
    input  logic        load,
    input  logic [8:0]  entry,
    input  logic        ed_v,                   // of the vector path
    input  mop_t        op,
    input  info_t       about,
    input  logic        d32,                    // its operand size
    // An exception begins
    input  logic        xc_v,
    input  exc_t        xc,
    input  logic [31:0] xc_eip,
    input  logic        slow,                   // a group of elements had a fault
    input  logic        again,                  // a line left the caches between two loads
    input  logic        ret_end,                // an instruction is complete
    // A test or a counter from the core
    input  logic        seq_v, seq_yes,
    input  logic [31:0] seq_d,
    // Lines
    input  logic        go,
    output logic        active,                 // decoded instructions have to wait
    output logic        last,                   // the instruction ends with this line
    output logic        out_v,
    output mop_t [2:0]  line,
    output info_t       info,
    output logic        after,                  // the next line needs an empty ICU
    input  logic [3:0]  xc_code,                // of a page fault
    output logic        exact,                  // between two tasks: a fault is one at once, and belongs to the new EIP
    input  logic        rf,                     // RF of the next instruction
    output logic        halted, stopped, shutdown       // waits; it is Stop Grant; it is shutdown
);
    uword_t      w;
    logic [10:0] a, a_n;
    logic [2:0][10:0] back;                     // of subroutines
    logic        osv, os32;                     // the operand size has been set by a word
    logic        tss;
    logic [31:0] new_eip;
    logic        hold, done, hx, element, careful;       // waits; nothing more to come; an exception is delivered; one element at a time
    logic [31:0] ctr, left;
    logic [31:0] hx_eip;
    logic [7:0]  hx_vec, vec;
    exc_t        hx_exc;
    logic [3:0]  hx_code;
    logic        ext;                           // bit EXT of an error code
    logic        hx_ev, hx_rf;                  // an event, and RF then
    k7_urom u_rom (.clk, .a(a_n), .q(w));

    // ---- MEDEC: the templates of the word with what the instruction says ----
    mop_t  o;
    info_t i;
    logic  wide;                                // operand size without bytes
    always_comb begin
        o = op; i = about; wide = d32;
        if (hx) begin
            o = '0; o.sz = 2'd1; o.seg = 3'd3; i = '0; wide = mode.d32;
            i.eip[0] = hx_eip;
        end
        if (osv) begin wide = os32; o.sz = os32 ? 2'd2 : 2'd1; end
        if (exact) begin i.eip[0] = new_eip; i.len[0] = '0; end
    end
    function automatic logic [1:0] size(usz_t z);
        unique case (z)
            Z_O:     return o.sz;
            Z_V:     return wide ? 2'd2 : 2'd1;
            Z_B:     return 2'd0;
            Z_W:     return 2'd1;
            Z_A:     return o.a32 ? 2'd2 : 2'd1;
            Z_S:     return mode.ss32 ? 2'd2 : 2'd1;
            Z_K:     return mode.stk32 ? 2'd2 : 2'd1;
            default: return 2'd2;
        endcase
    endfunction
    function automatic logic [2:0] seg_l(logic [7:0] opc);      // LES, LDS, LSS, LFS, LGS
        return opc[7:4] == 4'hc ? (opc[0] ? 3'd3 : 3'd0) : opc[2] ? {2'b10, opc[0]} : 3'd2;
    endfunction
    // The segment register that MOV, PUSH, POP, LDS and its like name
    function automatic logic [2:0] seg_x();
        return i.opc[7:4] == 4'h8 ? i.modrm[5:3] : i.opc[7:4] inside {4'hb, 4'hc} ? seg_l(i.opc) : i.opc[5:3];
    endfunction
    typedef struct packed {logic v, h; reg_t r;} regsel_t;
    function automatic regsel_t register(ureg_t u);
        case (u)
            U_REG:   return '{v: 1'b1, h: o.ah, r: o.a};
            U_RM:    return '{v: 1'b1, h: o.bh, r: o.b};
            U_OPR:   return '{v: 1'b1, h: 1'b0, r: 5'(i.opc[2:0])};
            U_AH:    return '{v: 1'b1, h: 1'b1, r: R_AX};
            U_CRN:   return '{v: 1'b1, h: 1'b0, r: 5'(i.modrm[2:0])};
            U_NONE:  return '0;
            default: return '{v: 1'b1, h: 1'b0, r: u[4:0]};
        endcase
    endfunction
    // What POPF or IRET may change of EF. ASSUMPTION A92: only IRETD at level 0 changes VIF and VIP
    logic ifok, iok, vif;
    logic [31:0] err;
    function automatic logic [31:0] flag_mask(logic iret);
        logic [31:0] m;
        m = 32'h0024_4500 | (iret ? 32'h0001_0000 : 32'd0);         // ID, AC, NT, DF, TF; RF
        if (mode.cpl == 2'd0) m = m | 32'h0000_3000 | (iret && mode.pe ? 32'h0018_0000 : 32'd0);
        if (ifok) m[9] = 1'b1;
        return wide ? m : m & 32'h0000_ffff;
    endfunction
    function automatic logic [31:0] constant(ucon_t c, logic [7:0] k8);
        unique case (c)
            C_IMM:   return o.imm;
            C_IMZ:   return 32'(o.imm[15:0]);
            C_IMB:   return 32'(o.imm[7:0]);
            C_LVL:   return 32'(o.imm[20:16]);
            C_IMM2:  return 32'(i.imm2);
            C_NEXT:  return i.eip[0] + 32'(i.len[0]);
            C_VEC:   return 32'(hx_vec);
            C_K:     return w.c.k;
            C_K8:    return 32'(signed'(k8));
            C_PS:    return 32'd1 << (wide ? 2'd2 : 2'd1);
            C_MS:    return -(32'd1 << (wide ? 2'd2 : 2'd1));
            C_LOG:   return 32'(o.sz);
            C_KS:    return wide ? 32'(signed'(k8)) << 2 : 32'(signed'(k8)) << 1;
            C_SRX:   return 32'(k8) + 32'(seg_x());
            C_SRM:   return 32'(k8) + 32'(o.seg);
            C_ERR:   return err;
            C_EFM:   return flag_mask(k8[0]) ^ {32{k8[1]}};
            // ASSUMPTION A107
            C_RFM:   return {15'd0, !hx_ev || hx_rf, 16'd0};
            C_IOM:   return o.sz == 2'd0 ? 32'h1 : o.sz == 2'd1 ? 32'h3 : 32'hf;
            C_CRN:   return 32'(S_CR0) + 32'(i.modrm[5:3]);
            C_DRN:   return 32'(S_DR0) + 32'({i.modrm[5], i.modrm[5] | i.modrm[4], i.modrm[3]});        // DR4 and DR5 are 6 and 7
            default: return '0;
        endcase
    endfunction
    function automatic mop_t fill(uop_t u);
        mop_t    m;
        regsel_t d, a_, b, c, x;
        m = '0;
        d = register(u.d); a_ = register(u.a); b = register(u.b); c = register(u.c); x = register(u.idx);
        m.v = u.v; m.exc = u.exc; m.op = u.op; m.nop = u.op == I_NONE;
        m.sz = size(u.sz); m.ssz = u.ssz;
        {m.dv, m.dh, m.d} = {d.v, d.h, d.r};
        {m.av, m.ah, m.a} = {a_.v, a_.h, a_.r};
        {m.bv, m.bh, m.b} = {b.v, b.h, b.r};
        m.ma = u.ma; m.mb = u.mb;
        m.fr = group_mask(u.fr); m.fw = group_mask(u.fw);
        unique case (u.ccs)
            Y_REP:   m.cc = i.rep == 2'd2 ? 4'h4 : 4'h5;
            Y_OPC:   m.cc = i.opc[1:0] == 2'd0 ? 4'b0011 : i.opc[1:0] == 2'd1 ? 4'b0111 : i.opc[1:0] == 2'd2 ? 4'b0001 : 4'b0000;
            default: m.cc = u.cc;
        endcase
        if (u.op == I_JCX) m.ssz = o.a32;
        if (u.op inside {I_SHLD, I_SHRD}) m.ssz = !i.opc[0];                   // the count is a constant
        if (u.op inside {I_RCL, I_RCR}) begin m.ssz = 1'b1; m.bv = i.opc[4]; end
        if (u.op == I_MULR && u.cc[0] && o.sz == 2'd0) m.dv = 1'b0;             // AX has both halves
        if (u.kb != C_NONE) begin m.imm = constant(u.kb, u.k8); m.bi = !m.bv && !u.mb; end
        // Memory
        m.msz = 3'(size(u.msz));
        // Of the register of a product only 16 bits keep a part
        {m.basev, m.base} = {c.v && !(u.op inside {I_MUL, I_IMUL} && m.sz != 2'd1), c.r};
        m.agu = u.mem != M_NONE; m.ld = u.ld; m.st = u.st; m.lock = u.lock && i.lock; m.wchk = u.wchk || m.lock; m.io = u.mem == M_IO;
        if (u.mem == M_OP) begin
            {m.seg, m.basev, m.base, m.idxv, m.idx, m.scale, m.a32} = {o.seg, o.basev, o.base, o.idxv, o.idx, o.scale, o.a32};
            m.disp = o.disp + constant(u.kd, u.k8);
        end else if (u.mem != M_NONE) begin
            m.seg   = u.mem == M_IO ? 3'd6 : u.seg[3] ? o.seg : u.seg[2:0];
            {m.idxv, m.idx} = {x.v, x.r};
            m.scale = u.scale == 3'd4 ? o.sz : u.scale[1:0];
            m.a32   = size(u.asz) == 2'd2;
            m.disp  = constant(u.kd, u.k8);
        end
        if (u.push) begin
            m.agu = 1'b1; m.st = 1'b1; m.push = 1'b1; m.seg = 3'd2; m.basev = 1'b1; m.base = R_SP; m.a32 = mode.ss32;
            m.disp = -(32'd1 << m.sz);
        end
        // Selectors from a task state segment
        if (tss && u.op inside {I_TRPS, I_TRPF} && m.imm[4:0] == X_GPS) m.imm[4:0] = X_TS;
        if (u.op == I_PROT) m.imm[5] = tss;
        return m;
    endfunction

    // ---- MESEQ ----
    logic yes;
    always_comb begin
        ifok = !mode.pe || mode.cpl <= mode.iopl;
        iok  = !mode.pe || (!mode.vm && mode.cpl <= mode.iopl);
        vif  = mode.pe && mode.iopl != 2'd3 && (mode.vm ? mode.vme : mode.pvi && mode.cpl == 2'd3);
        unique case (hx_exc)
            X_PAGE, X_DPAGE: err = 32'(hx_code);
            default:         err = 32'(ext);
        endcase
        if (hx_vec == 8'd8) err = '0;
        active = hx || ed_v || halted;
        out_v  = active && !hold && !done && !halted;
        left   = ctr - 32'(w.c.dec);
        unique case (w.c.n)
            N_D32:   yes = wide;
            N_A32:   yes = o.a32;
            N_S32:   yes = mode.ss32;
            N_PE:    yes = mode.pe;
            N_BYTE:  yes = o.sz == 2'd0;
            N_SLOW:  yes = element || mode.step;
            N_DR45:  yes = mode.de && i.modrm[5:4] == 2'b10;
            N_GD:    yes = mode.gd;
            N_PROT:  yes = mode.pe && !mode.vm;
            N_VM:    yes = mode.vm;
            N_SS:    yes = seg_x() == 3'd2;
            N_ERR:   yes = hx && hx_vec inside {8'd8, [8'd10:8'd14], 8'd17};
            N_SEL:   yes = hx_exc inside {X_GPS, X_SSS, X_NPS, X_TS} && hx_vec != 8'd8;
            N_IFOK:  yes = ifok;
            N_IOK:   yes = iok;
            N_VIF:   yes = vif;
            N_V3:    yes = mode.vm && mode.iopl != 2'd3;
            N_CPL0:  yes = mode.cpl == 2'd0;
            N_HX:    yes = hx;
            N_MOVED: yes = exact;
            default: yes = left > 32'd2;
        endcase
        yes  = yes != w.c.not_;
        last = out_v && (w.c.q == Q_END || (w.c.q == Q_LOOP && left == '0 && w.c.next == '0));
    end
    always_comb begin
        a_n  = a;
        if (xc_v) a_n = start;
        else if (load) a_n = {2'd0, entry};
        else if (hold && seq_v) a_n = seq_yes != w.c.not_ && w.c.q != Q_MOVE ? w.c.alt : w.c.next;
        else if (out_v && go) a_n = (w.c.q == Q_MODE && yes) || (w.c.q == Q_LOOP && left != '0) || w.c.q == Q_CALL ? w.c.alt :
                                    w.c.q == Q_RET ? back[0] : w.c.q inside {Q_TEST, Q_COUNT, Q_MOVE} ? a : w.c.next;
    end
    always_comb begin
        for (int k = 0; k < 3; k++) line[k] = fill(w.u[k]);
        info = i;
        info.vec = 1'b1; info.atom = 1'b1; info.mid = !last && !w.c.done; info.multi = w.c.multi; info.start = hx; info.ser = w.c.ser || w.c.drain || exact || careful; info.drain = w.c.drain;
        if (last) begin
            info.mark.iret = !hx && i.opc == 8'hcf;
            info.mark.rf   = hx || exact || i.opc == 8'hcf;
            info.mark.ss   = !hx && (i.opc == 8'h17 || (i.opc == 8'h8e && i.modrm[5:3] == 3'd2));
            info.mark.sti  = !hx && i.opc == 8'hfb;
            info.mark.swint = !hx && (i.opc inside {8'hcc, 8'hcd, 8'hf1} || (i.opc == 8'hce && line[0].op != I_NONE));
        end
        for (int k = 0; k < 3; k++) begin
            info.eip[k]   = i.eip[0]; info.cl[k] = i.cl[0];
            info.len[k]   = last ? i.len[0] : 4'd0;
            info.taken[k] = last && i.taken[0] && line[k].v && line[k].op inside {I_JMP, I_JMPR, I_JCX, I_JCCR, I_JMPF};
        end
        after = w.c.after;
    end

    // ---- Exceptions: number, and a second one during the first ----
    function automatic logic [7:0] number(exc_t e);
        unique case (e)
            X_DE:            return 8'd0;
            X_BR:            return 8'd5;
            X_UD:            return 8'd6;
            X_NM:            return 8'd7;
            X_TS:            return 8'd10;
            X_NPS:           return 8'd11;
            X_SS, X_SSS:     return 8'd12;
            X_AC:            return 8'd17;
            X_PAGE, X_DPAGE: return 8'd14;
            X_NMI:           return 8'd2;
            X_DB, X_GD:      return 8'd1;
            X_MC:            return 8'd18;
            X_INTR, X_SMI, X_INIT, X_STOP, X_SHUT, X_HALT: return 8'd32;        // no exception has it
            default:         return 8'd13;
        endcase
    endfunction
    function automatic logic serious(logic [7:0] n);            // contributory
        return n inside {8'd0, [8'd10:8'd13]};
    endfunction
    logic twice, dead, event_;
    logic [10:0] start;                         // where the microcode begins
    always_comb begin
        vec   = number(xc);
        event_ = xc inside {X_NMI, X_INTR, X_SMI, X_INIT, X_STOP, X_SHUT, X_HALT, X_DB, X_MC};
        twice = hx && ((serious(hx_vec) && serious(vec)) || (hx_vec == 8'd14 && (serious(vec) || vec == 8'd14)));
        dead  = hx && hx_vec == 8'd8 && (serious(vec) || vec == 8'd14);
        unique case (xc)
            X_INTR:  start = 11'd2046;
            X_SMI:   start = 11'd2045;
            X_INIT:  start = 11'd2044;
            X_STOP:  start = 11'd2043;
            X_SHUT:  start = 11'd2042;
            X_HALT:  start = 11'd2041;
            default: start = dead ? 11'd2042 : 11'd2047;
        endcase
    end

    always_ff @(posedge clk) begin
        a <= a_n;
        if (out_v && go) begin
            ctr <= left;
            if (w.c.q inside {Q_TEST, Q_COUNT, Q_MOVE}) hold <= 1'b1;
            if (w.c.q == Q_CALL) back <= {back[1:0], w.c.next};
            if (w.c.q == Q_RET) back <= back >> 11;
            if (w.c.o16 || w.c.o32) begin osv <= 1'b1; os32 <= w.c.o32; end
            if (w.c.tss) tss <= 1'b1;
            if (w.c.halt) halted <= 1'b1;
            if (last && !hx) begin osv <= 1'b0; tss <= 1'b0; end
            if (last && hx) done <= 1'b1;
            if (last) element <= 1'b0;
        end
        if (hold && seq_v) begin
            hold <= 1'b0;
            if (w.c.q == Q_COUNT) ctr <= seq_d;
            if (w.c.q == Q_MOVE) begin exact <= 1'b1; new_eip <= seq_d; end
        end
        if (flush) begin
            hold <= 1'b0; done <= 1'b0; hx <= 1'b0; osv <= 1'b0; tss <= 1'b0; exact <= 1'b0; {halted, stopped, shutdown} <= '0;
        end
        if (slow) element <= 1'b1;
        // ASSUMPTION A98: line by line, so that no load can be done before an older one of another line
        if (again) careful <= 1'b1;
        else if (ret_end) careful <= 1'b0;
        if (xc_v) begin
            hx <= 1'b1; element <= 1'b0; shutdown <= dead || xc == X_SHUT; stopped <= xc == X_STOP;
            hx_ev <= event_; hx_rf <= rf;
            // An event can not be repeated: a page fault during its delivery is one at once
            if (exact || event_) begin exact <= 1'b1; new_eip <= exact ? new_eip : xc_eip; end
            // A second fault finds the state before the first instruction, which is still the one to come back to
            if (exact) hx_eip <= new_eip;
            else if (!hx) hx_eip <= xc_eip;
            hx_exc <= xc; hx_code <= xc_code; ext <= hx;
            hx_vec <= twice ? 8'd8 : vec;
        end
        if (!rst_n) begin hold <= 1'b0; done <= 1'b0; hx <= 1'b0; element <= 1'b0; careful <= 1'b0; {stopped, shutdown} <= '0; osv <= 1'b0; tss <= 1'b0; exact <= 1'b0; halted <= 1'b0; end
    end
endmodule
