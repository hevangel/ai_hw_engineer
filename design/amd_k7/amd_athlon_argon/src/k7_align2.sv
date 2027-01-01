// ALIGN2: prefixes, opcode, mod r/m, SIB, displacement and constant of one instruction.
//
// It works out the length and the path from the bytes and compares them with the predecode bits (specification 7.1).
module k7_align2
    import k7_pkg::*;
(
    input  insn_t in,
    input  logic  d32,                      // CS.D
    output dec_t  out
);
    logic [21:0][7:0] w;                    // from the opcode, or the 0Fh, on
    logic             osz, asz;
    logic             pfx_ok, op_pfx, mrm, sib;
    logic [3:0]       at;                   // of the displacement
    logic [2:0]       dlen;
    logic [4:0]       total;
    logic [1:0]       kind;
    always_comb begin
        logic [21:0][7:0] x;
        out = '0;
        // Prefixes. ASSUMPTION A18: 66h, F2h and F3h do nothing in front of MMX and 3DNow! instructions
        osz = 1'b0; asz = 1'b0; pfx_ok = 1'b1;
        for (int i = 0; i < 15; i++)
            if (4'(i) < in.npfx) begin
                case (in.b[i])
                    8'h26, 8'h2e, 8'h36, 8'h3e: begin out.segv = 1'b1; out.seg = {1'b0, in.b[i][4:3]}; end
                    8'h64, 8'h65: begin out.segv = 1'b1; out.seg = {2'b10, in.b[i][0]}; end
                    8'h66: osz = 1'b1;
                    8'h67: asz = 1'b1;
                    8'hf0: out.lock = 1'b1;
                    8'hf2, 8'hf3: out.rep = in.b[i][1:0];
                    default: pfx_ok = 1'b0;
                endcase
            end
        out.d32 = d32 ^ osz;
        out.a32 = d32 ^ asz;
        w = 176'(in.b) >> {in.npfx, 3'd0};
        op_pfx  = is_prefix(w[0]);
        out.two = w[0] == 8'h0f;
        if (out.two) w = w >> 8;
        // The instruction
        out.op  = w[0];
        mrm     = has_modrm(out.two, out.op);
        out.m   = mrm ? operand(out.two, out.op, w[1]) : 8'd0;
        sib     = mrm && has_sib(out.m, out.a32);
        out.sib = sib ? w[2] : 8'd0;
        dlen    = mrm ? disp_len(out.m, out.sib[2:0], out.a32) : 3'd0;
        at      = 4'd1 + 4'(mrm) + 4'(sib);
        x       = w >> {at, 3'd0};
        unique case (dlen)
            3'd0:    out.disp = '0;
            3'd1:    out.disp = 32'($signed(x[0]));
            3'd2:    out.disp = 32'($signed({x[1], x[0]}));
            default: out.disp = {x[3], x[2], x[1], x[0]};
        endcase
        out.ilen = imm_len(out.two, out.op, out.m[5:3], out.d32, out.a32);
        x        = x >> {dlen, 3'd0};
        for (int i = 0; i < 6; i++) out.imm[i * 8 +: 8] = i < 32'(out.ilen) ? x[i] : 8'd0;
        total = 5'(in.npfx) + 5'(out.two) + 5'(at) + 5'(dlen) + 5'(out.ilen);
        kind  = path(out.two, out.op, out.m, out.d32);
        // Checks
        out.v   = in.v;
        out.eip = in.eip;
        out.cl  = in.cl;
        out.len = in.len;
        out.vec = in.vec;
        out.exc = in.exc;
        out.taken  = in.taken;
        out.target = in.target;
        out.bad = in.bad || !pfx_ok;
        if (in.exc != X_NONE)               // the instruction must need the byte that is missing
            out.bad = out.bad || (in.npfx != in.len && (op_pfx || total <= 5'(in.len)));
        else if (op_pfx || total > 5'd15) begin
            out.exc = X_LONG;
            // A prefix as the opcode: too long only if fourteen of them are in front of it
            out.bad = out.bad || in.len != 4'd15 || (op_pfx && in.npfx != 4'd14);
        end else
            out.bad = out.bad || total != 5'(in.len) || in.vec != kind[0] ||
                (in.taken && branch_kind(out.two, out.op, out.m) == B_NONE);
        if (out.exc == X_NONE && (kind[1] || (out.lock && !lockable(out.two, out.op, out.m)))) out.exc = X_UD;
        if (!out.two && out.op inside {8'h86, 8'h87}) out.lock = 1'b1;         // XCHG with memory always (PRM)
    end
endmodule
