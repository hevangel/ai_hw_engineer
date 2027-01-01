// IDEC, clock 6: a line of MacroOps becomes entries of the queues, of LS1 and of the ICU.
//
// Specification 8.1 and 8.3. Every place reads up to three registers. A register that an older place of the same line
// writes comes from there.
module k7_idec
    import k7_pkg::*;
(
    input  mop_t [2:0]        mop,
    input  logic [4:0]        line,             // the ICU's next line
    output reg_t [2:0][2:0]   rd,               // future file: place, operand
    input  src_t [2:0][2:0]   rs,
    input  fsrc_t             fs,
    output ent_t [2:0]        ent,
    output logic [2:0]        queue,            // needs an entry of its queue
    output lsd_t [2:0]        ls,
    output logic [2:0]        wr,               // writes register `wd`
    output reg_t [2:0]        wd,
    output flags_t [2:0]      fw
);
    logic [2:0] ok;
    always_comb
        for (int k = 0; k < 3; k++) begin
            ok[k] = mop[k].v && mop[k].exc == X_NONE;
            wr[k] = ok[k] && (mop[k].dv || mop[k].push);
            wd[k] = mop[k].push ? R_SP : mop[k].d;
            fw[k] = ok[k] ? mop[k].fw : '0;
        end

    always_comb
        for (int k = 0; k < 3; k++)
            rd[k] = {mop[k].base, mop[k].agu ? mop[k].idx : mop[k].b, mop[k].agu && !mop[k].av ? mop[k].b : mop[k].a};

    always_comb
        for (int k = 0; k < 3; k++) begin
            mop_t       m;
            ent_t       e;
            logic [2:0] rv;
            logic       fast, move;
            m = mop[k];
            e = '0;
            e.tag = '{line: line, place: 2'(k)};
            fast  = m.ld && m.op == I_MOV && m.sz == 2'd2;      // the load alone makes the result
            move  = m.st && m.op == I_MOV;
            e.a = ok[k] && m.agu;
            e.s = ok[k] && move;
            e.x = ok[k] && !m.nop && !m.fp && !fast && !(move && !m.push) && !(m.op inside {I_LEA, I_PREF, I_MULR});
            {e.op, e.sz, e.ssz, e.ah, e.bh, e.dh, e.bi, e.ma, e.mb} = {m.op, m.sz, m.ssz, m.ah, m.bh, m.dh, m.bi, m.ma, m.mb};
            {e.agu, e.push, e.st, e.cc, e.fw, e.dv, e.d} = {m.agu, m.push, m.st, m.cc, m.fw, m.dv, m.d};
            {e.seg, e.scale, e.basev, e.idxv, e.a32, e.disp, e.imm} = {m.seg, m.scale, m.basev, m.idxv, m.a32, m.disp, m.imm};
            {e.msz, e.ld, e.wchk, e.io} = {m.msz, m.ld, m.wchk, m.io};
            // Registers
            rv    = {m.basev, m.agu ? m.idxv : m.bv, m.av || (m.agu && m.bv)};
            e.nx  = m.push ? 4'b0100 : m.agu ? {m.ma || m.mb, 2'b00, rv[0]} : {1'b0, rv};
            e.na  = {1'b0, rv[2:1], 1'b0};
            for (int i = 0; i < 3; i++) begin
                e.r[i] = rs[k][i];
                for (int j = 0; j < k; j++)
                    if (wr[j] && wd[j] == rd[k][i]) begin e.r[i].pend = 1'b1; e.r[i].tag = '{line: line, place: 2'(j)}; end
                if (!rv[i]) e.r[i].pend = 1'b0;
            end
            // Flags
            e.nf = groups(m.fr);
            e.f  = fs;
            for (int g = 0; g < 3; g++)
                for (int j = 0; j < k; j++) begin
                    logic [2:0] w;
                    w = groups(fw[j]);
                    if (w[g]) begin e.f.pend[g] = 1'b1; e.f.tag[g] = '{line: line, place: 2'(j)}; end
                end
            // The IEU adds the displacement to ESP
            if (m.push) begin
                e.op = I_ADD; e.sz = m.a32 ? 2'd2 : 2'd1; e.dv = 1'b1; e.d = R_SP; {e.ah, e.dh} = '0;
            end
            // Place 1 tells where the second result goes
            if (k == 0 && is_long(m.op))
                {e.dv2, e.hi2, e.d2, e.fw2} = {mop[1].dv, mop[1].cc[0], mop[1].d, mop[1].fw};
            ent[k]   = e;
            queue[k] = e.x || e.a || e.s;
            ls[k]    = '{v: ok[k] && m.agu && m.op != I_LEA, ld: m.ld, st: m.st, pref: m.op == I_PREF, lock: m.lock, own: !fast, io: m.io,
                         wr: m.st || m.wchk, sup: m.seg >= 3'd6,
                         hb: move && m.bh && !m.bi,
                         tag: e.tag, d: m.d, msz: m.msz, kind: m.cc,
                         nt: m.fp && m.st && m.fc == FC_MMX && m.fop == 8'he7};
        end
endmodule
