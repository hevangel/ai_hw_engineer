// Instruction decoder of the K6 (DS 2.4): two short decoders, a long and a
// vectoring decoder on two byte rotators. One kind works per clock and makes a
// group of four operations.
//
// Pairing follows OPT table 10 and US 5,926,642: the length of the first
// instruction comes from its predecode bits; a branch ends the clock; MMX, x87
// and flag-reading instructions need the first decoder (K6-2: only x87; ADC and SBB are vector decoded); a prefix is decoded
// like an instruction and kept, except that a single prefix in front of a
// short instruction that fits the second decoder costs no clock.
module k6_decode
    import k6_pkg::*;
#(
    parameter bit M8 = 1'b0         // Model 8, the K6-2
) (
    input  logic             clk,
    input  logic             rst_n,
    // Instruction buffer: byte i holds an address of i modulo 16
    input  logic [15:0][7:0] ib,
    input  pre_t [15:0]      ibp,
    input  logic [4:0]       avail,      // valid bytes from pc on
    input  logic [31:0]      pc,         // logical address of the next byte
    input  logic [3:0]       lpc,        // low bits of its linear address
    input  logic             fetch_fault,// the byte after the valid ones faults
    input  logic [31:0]      cs_limit,
    // Mode
    input  logic             cs_d, ss_b, eflags_df,
    input  logic             single,     // decode one instruction per clock
    input  logic             fpu_na, wait_na, mmx_ud, fpu_err,
    input  logic             fpu_quiet,  // Model 8: an MMX instruction need not wait for the x87 unit
    input  logic [31:0]      ras_top,    // predicted return address
    input  logic             ras_v,      // there is one
    input  logic             flush,      // a restart: forget prefixes
    input  logic             ready,      // the group, or a vector instruction, is taken
    // Result
    output logic             valid,      // a group of operations
    output op_t [3:0]        ops,
    output logic [3:0]       second,     // the operation belongs to the second instruction
    output logic [1:0]       count,      // instructions in the group
    output logic [3:0]       used,       // bytes consumed this clock, prefixes included
    output logic [3:0]       ilen0,      // bytes of the first instruction, with prefixes
    output logic [31:0]      ipc,        // address of the first instruction, with prefixes
    // A branch in the group; the target is relative to the next instruction
    output logic             branch, is_call,
    output logic             ret,        // a near RET, which goes on at ret_pc
    output logic [31:0]      ret_pc,
    output logic [31:0]      br_seq, br_target,
    // Vector decode
    output logic             vector,
    output exc_t             exc,
    output logic [10:0]      v_fop,      // x87 opcode
    output logic             fp_ins,     // an instruction that waits for x87 errors is next
    output logic             mmx_ins,    // an MMX instruction that uses its registers is next
    output logic             x87_ins,    // an instruction that uses the x87 state is next
    output logic             v_two,      // 0Fh opcode
    output logic [7:0]       v_op, v_modrm,
    output logic [1:0]       v_rep,      // 1: F2h, 2: F3h was the last one
    output logic             v_lock,
    output env_t             v_env,
    output logic [3:0]       v_seg
);
    // Accumulated prefixes
    typedef struct packed {
        logic       a, d, lock, seg_v;
        logic [2:0] seg;
        logic [1:0] rep;
        logic [3:0] n;
    } pfx_t;
    pfx_t pfx, pfx_next;

    function automatic pfx_t add_prefix(pfx_t p, logic [7:0] b);
        add_prefix = p;
        if (p.n != 4'd15) add_prefix.n = p.n + 4'd1;
        unique case (b) inside
            8'h26, 8'h2e, 8'h36, 8'h3e: begin
                add_prefix.seg_v = 1'b1;
                add_prefix.seg = {1'b0, b[4:3]};
            end
            8'h64, 8'h65: begin
                add_prefix.seg_v = 1'b1;
                add_prefix.seg = {2'b10, b[0]};
            end
            8'h66: add_prefix.d = 1'b1;
            8'h67: add_prefix.a = 1'b1;
            8'hf2: add_prefix.rep = 2'd1;
            8'hf3: add_prefix.rep = 2'd2;
            default: add_prefix.lock = 1'b1;
        endcase
    endfunction

    function automatic env_t environment(pfx_t p);
        return '{p.a ^ cs_d, p.d ^ cs_d, ss_b, p.seg_v, p.seg, eflags_df};
    endfunction

    // Code behind the limit of the segment does not exist
    logic [4:0]  have;
    logic        limited;
    logic [31:0] left;
    assign left    = cs_limit - pc;
    assign limited = pc > cs_limit || left < 32'(avail);
    assign have    = pc > cs_limit ? 5'd0 : limited ? 5'(left) + 5'd1 : avail;

    // Rotators
    logic [10:0][7:0] b0;
    logic [6:0][7:0]  b1;
    pre_t             p0, p1;
    logic [3:0]       start1, skip;     // where decoder 2 starts, and how far that is
    logic             lead;             // decoder 1 holds a prefix, decoder 2 its instruction
    assign p0 = ibp[lpc];
    assign lead = is_prefix(b0[0]);
    assign skip   = lead ? 4'd1 : {1'b0, p0.len};
    assign start1 = lpc + skip;
    assign p1 = ibp[start1];
    always_comb begin
        for (int i = 0; i < 11; i++) b0[i] = ib[lpc + 4'(i)];
        for (int i = 0; i < 7; i++)  b1[i] = ib[start1 + 4'(i)];
    end

    // First short decoder, and long and vectoring decoder
    env_t        env0, env1;
    pfx_t        pfx1;
    logic [3:0]  len0, len1;
    logic [31:0] next0, next1, imm0, disp0, imm1;
    op_t [3:0]   l_ops;
    op_t [1:0]   s1;
    op_t         lea;
    logic [1:0]  v1;
    logic        br0, br1, cc0, cc1, f0, f1, mrm0;
    logic [7:0]  op0, op1, m0, m1;
    cls_t        cls0, cls1;

    assign f0    = b0[0] == 8'h0f;
    assign op0   = f0 ? b0[1] : b0[0];
    assign m0    = f0 ? b0[2] : b0[1];
    assign mrm0  = has_modrm(f0, op0, M8);
    assign cls0  = op_class(f0, op0, m0, M8);
    assign env0  = environment(pfx);
    assign next0 = pc + 32'(len0);
    k6_long #(.M8(M8)) dec0 (.b(b0), .mrm(mrm0), .env(env0), .next(next0), .ops(l_ops), .len(len0),
        .branch(br0), .ccdep(cc0), .imm(imm0), .lea, .disp(disp0), .seg(v_seg));

    // Second short decoder
    assign pfx1  = lead ? add_prefix(pfx, b0[0]) : '0;
    assign env1  = environment(pfx1);
    assign next1 = pc + 32'(skip) + 32'(len1);
    k6_opgen #(.M8(M8)) dec1 (.bytes({32'd0, b1}), .mrm(p1.modrm), .env(env1), .next(next1), .ops(s1), .v(v1),
        .f(f1), .op(op1), .m(m1), .imm(imm1), .len(len1), .branch(br1), .ccdep(cc1),
        .isf(), .seg(), .base(), .index(), .disp());
    assign cls1 = op_class(f1, op1, m1, M8);

    // Validation
    logic first_only0, first_only1, short0, short1, long0, whole0, pair, is_ret, stringy, starts_pfx;
    logic x_too_long, x_na, x_ud, x_lock, x_err;
    // FNINIT, FNCLEX, FNSTENV, FNSAVE, FNSTCW and FNSTSW do not wait
    logic nowait, waits;
    logic [31:0] ret_to;
    logic mm0;                  // MMX or EMMS
    logic plain;
    // ASSUMPTION A96: an x87 instruction without predecode bits
    // Also MMX (OPT ch. 5: vector decoded without predecode bits)
    // Model 8: also ADC and SBB, unless LOCK sends them to the ROM (C201 of the K6-2)
    assign plain = ((is_esc(f0, op0) || is_mmx(f0, op0)) && cls0 == SHORT) || (M8 && is_adc(f0, op0, m0) && !pfx.lock);
    assign mm0 = is_mmx_insn(f0, op0, m0, M8);     // ASSUMPTION A102: 66h, F2h and F3h do not change it
    // Nor do FENI, FDISI and FSETPM, which do nothing
    assign nowait = op0 == 8'hdb && m0 inside {[8'he0:8'he4]} || op0 == 8'hdf && m0 == 8'he0 ||
        op0 == 8'hd9 && m0[7:6] != 2'b11 && m0[5:4] == 2'b11 ||
        op0 == 8'hdd && m0[7:6] != 2'b11 && m0[5:4] == 2'b11;

    always_comb begin
        // Without predecode bits these are vector decoded, but 3DNow! instructions long (OPT ch. 5)
        first_only0 = is_mmx(f0, op0) || is_esc(f0, op0);
        // Model 8: an MMX instruction may be second. But the first decoder looks at its exceptions, and it
        // does not decode with an x87 instruction (A202 of the K6-2)
        first_only1 = is_esc(f1, op1) || (is_mmx(f1, op1, M8) && !(M8 && !mmx_ud && !fpu_na && fpu_quiet &&
            (lead || !is_esc(f0, op0)) && !(is_3dnow(f1, op1) && !known_3dnow(imm1[7:0]))));
        whole0  = 5'(len0) <= have;
        // REP makes the string instructions vector decoded
        stringy = is_string(f0, op0);
        is_ret  = !f0 && op0 inside {8'hc2, 8'hc3};
        short0  = p0.len != 3'd0 && len0 < 4'd8 && cls0 == SHORT && !pfx.lock;
        long0   = cls0 != VEC && !first_only0 && !pfx.lock && !(stringy && pfx.rep != 2'd0);
        // The second decoder
        starts_pfx = is_prefix(b1[0]);
        short1  = p1.len != 3'd0 && len1 < 4'd8 && cls1 == SHORT && !first_only1 &&
            5'(skip) + 5'(len1) <= have;
        // Both predecode lengths must hold in the current mode
        pair = !single && short0 && !br0 && !(p0.ddep && !(env0.a32 && env0.d32)) &&
            5'({1'b0, p0.len}) < have;
        if (!cs_d && p1.ddep && !lead) short1 = 1'b0;
        if (cc1 && !lead) short1 = 1'b0;
        // Exceptions that the decoder finds. 15 bytes is the limit.
        x_too_long = 5'({1'b0, pfx.n}) + 5'(len0) > 5'd15 || pfx.n == 4'd15;
        x_ud   = (mm0 && mmx_ud) || (M8 && is_3dnow(f0, op0) && !known_3dnow(imm0[7:0])) ||
            // The ROM knows PREFETCH and FEMMS
            (!M8 && f0 && op0 inside {8'h0d, 8'h0e});
        x_na   = (mm0 || is_esc(f0, op0)) && fpu_na || !f0 && op0 == 8'h9b && wait_na;
        waits  = mm0 || is_esc(f0, op0) && !nowait || !f0 && op0 == 8'h9b;
        x_err  = fpu_err && waits;
        x_lock = pfx.lock && !lockable(f0, op0, m0);
    end
    // Immediate parts of a vector decoded instruction
    logic [31:0] v_t2, v_t1;
    always_comb begin
        v_t2 = imm0;
        v_t1 = mrm0 ? disp0 : 32'd0;
        if (!f0) begin
            if (op0 inside {8'h9a, 8'hea}) begin                        // far pointer
                v_t2 = env0.d32 ? {b0[4], b0[3], b0[2], b0[1]} : {16'd0, b0[2], b0[1]};
                v_t1 = {16'd0, env0.d32 ? {b0[6], b0[5]} : {b0[4], b0[3]}};
            end else if (op0 == 8'hc8) begin                            // ENTER
                v_t2 = {16'd0, b0[2], b0[1]};
                v_t1 = {24'd0, b0[3]};
            end else if (stringy) begin
                v_t2 = 32'(!op0[0] ? 1 : env0.d32 ? 4 : 2);
                if (eflags_df) v_t2 = -v_t2;
                v_t1 = v_t2 << 1;
            end else if (is_ret) begin
                v_t2 = env0.d32 ? 32'd4 : 32'd2;
                v_t1 = op0[0] ? 32'd0 : {16'd0, b0[2], b0[1]};
            end
        end
    end

    // Selection
    logic [2:0] n0;
    always_comb begin
        ops       = {4{NOOP}};
        second    = 4'd0;
        valid     = 1'b0;
        vector    = 1'b0;
        exc       = X_NONE;
        count     = 2'd1;
        used      = 4'd0;
        ilen0     = len0 + pfx.n;         // prefixes may have come a clock earlier
        branch    = 1'b0;
        br_seq    = next0;
        br_target = env0.d32 ? next0 + imm0 : (next0 + imm0) & 32'h0000ffff;
        is_call   = !f0 && op0 == 8'he8;
        fp_ins    = have != 5'd0 && pfx.n != 4'd15 && !lead && whole0 && !x_too_long && !x_lock && !x_ud && !x_na && waits;
        pfx_next  = pfx;
        n0        = 3'd0;
        // Looked at before a restart or a fault is known to be wrong, they only delay
        mmx_ins   = have != 5'd0 && !lead && mm0 && !(f0 && op0 inside {8'h77, 8'h0e});
        x87_ins   = have != 5'd0 && !lead && (is_esc(f0, op0) || (f0 && mm0 && op0 inside {8'h77, 8'h0e}) || !f0 && op0 == 8'h9b);
        if (have == 5'd0) begin
            if (limited) exc = X_LIM;
            else if (fetch_fault) exc = X_FETCH;
        end else if (pfx.n == 4'd15) begin
            exc = X_LONG;
        end else if (lead) begin
            if (!single && pfx.n == 4'd0 && short1 && !pfx1.lock && !is_prefix(b1[0]) && have > 5'd1) begin
                valid     = 1'b1;
                ops[0]    = s1[0];
                if (v1[1]) ops[1] = s1[1];
                used      = 4'd1 + len1;
                ilen0     = used;
                branch    = br1;
                br_seq    = next1;
                br_target = env1.d32 ? next1 + imm1 : (next1 + imm1) & 32'h0000ffff;
                is_call   = !f1 && op1 == 8'he8;
            end else begin
                used     = 4'd1;
                ilen0    = 4'd1;
                pfx_next = pfx1;
            end
        end else if (!whole0) begin
            // ASSUMPTION A119: the limit comes before an opcode extension that does not exist
            if (5'({1'b0, pfx.n}) + have >= 5'd15) exc = X_LONG;
            else if (limited) exc = X_LIM;
            else if (fetch_fault) exc = X_FETCH;
        end else if (x_too_long) begin
            exc = X_LONG;
        end else if (x_lock || x_ud) begin
            exc = x_lock ? X_LOCK : X_UD;
        end else if (x_na) begin
            exc = X_NA;
        end else if (x_err) begin
            exc = X_FPERR;
        end else begin
            valid    = 1'b1;
            used     = len0;
            pfx_next = '0;
            branch   = br0 && cls0 != VEC;
            if (short0 || long0) begin
                ops = l_ops;
                if (pair) begin
                    if (starts_pfx) begin
                        used     = len0 + 4'd1;
                        pfx_next = add_prefix('0, b1[0]);
                    end else if (short1) begin
                        n0 = l_ops[1] != NOOP ? 3'd2 : 3'd1;
                        ops[n0[1:0]]    = s1[0];
                        second[n0[1:0]] = 1'b1;
                        if (v1[1]) begin
                            ops[n0[1:0] + 2'd1]    = s1[1];
                            second[n0[1:0] + 2'd1] = 1'b1;
                        end
                        count     = 2'd2;
                        used      = len0 + len1;
                        branch    = br1;
                        br_seq    = next1;
                        br_target = env1.d32 ? next1 + imm1 : (next1 + imm1) & 32'h0000ffff;
                        is_call   = !f1 && op1 == 8'he8;
                    end
                end
            end else begin
                vector = 1'b1;
                ops[0] = limm(T2, v_t2);
                ops[1] = limm(T1, v_t1);
                ops[3] = limm(T7, is_ret ? ret_pc : next0);
                if (is_ret)
                    ops[2] = mem_op(M_LD, 2'd0, SS, ss_b ? B4 : B2, env0.d32 ? B4 : B2, T6, 4'd4, 4'd15, 32'd0);
                else if (mrm0 && m0[7:6] != 2'b11)
                    ops[2] = lea;
                else if (stringy)                                       // to start again after an interrupt
                    ops[2] = limm(T6, ipc);
                // An x87 instruction without predecode bits: its own operations, then a group that ends it
                if (plain) ops = l_ops;
            end
        end
        if (exc != X_NONE) begin
            valid    = 1'b1;
            vector   = 1'b1;
            count    = 2'd0;
            ops      = {{3{NOOP}}, fault_op(exc)};
            pfx_next = '0;
        end
        if (!valid && !lead) used = 4'd0;
    end

    // A near RET goes on at the return address on top of the stack, if there is one, else
    // behind itself. Microcode finds in t7 where that is, and compares as many bits as the
    // operand has, so the address is cut to them here
    assign ret    = vector && exc == X_NONE && is_ret;
    assign ret_to = ras_v ? ras_top : next0;
    assign ret_pc = env0.d32 ? ret_to : {16'd0, ret_to[15:0]};
    assign v_two   = f0 && !plain;
    assign v_op    = plain ? 8'h9b : op0;
    assign v_fop   = {op0[2:0], m0};
    assign v_modrm = m0;
    assign v_rep   = pfx.rep;
    assign v_lock  = pfx.lock;
    assign v_env   = env0;
    assign ipc     = pc - 32'(pfx.n);

    // A lone prefix needs no room in the scheduler
    always_ff @(posedge clk) begin
        if (!rst_n || flush) pfx <= '0;
        else if (ready || !valid) pfx <= pfx_next;
    end
endmodule
