// x87 floating-point unit for p5_core. Intel 241430-004 chapters 6, 7 and
// 25 define the architecture. Arithmetic results, NaN propagation, status
// bits and the stack bookkeeping follow the reference model, QEMU 5.0 as
// built into Unicorn 2.1.4 (target/i386/fpu_helper.c with SoftFloat-2
// floatx80 routines), which the replay oracle runs:
//  * Values are rounded as roundAndPackFloatx80 does, to 24, 53 or 64 bits
//    (FCW.PC) with the FCW.RC rounding mode and the extended exponent range.
//  * The status word only gains ZE (division of anything by zero) and the
//    condition codes; ES/B follow from an unmasked ZE. The reference keeps
//    no other exception flags and never faults on stack overflow or
//    underflow (ASSUMPTION, measured, see spec.md).
//  * Tags are only empty or valid; FSTENV computes the two-bit tags from
//    the register contents.
//  * Division and square root produce the exact 128-bit quotient or root
//    with a sticky bit. SoftFloat's estimate-and-correct sequence differs
//    from that only when the bits after the 64-bit result lie within 2^-126
//    of one half (ASSUMPTION, see spec.md).
// Transcendental instructions run in p5_fpu_trans.
//
// Operation interface (driven by p5_core):
//  go:   start the instruction `opc` = {escape opcode bits 2:0, ModR/M}
//        after the core loaded any memory operand into `mval` (bytes in
//        little-endian order). Store forms only prepare `sval`. `done`
//        pulses when the state change, if any, is complete.
//  fin:  the instruction's memory stores are complete: pop for the store
//        and pop forms, FNINIT for FNSAVE, and the instruction and data
//        pointer updates.
//  env_*/st_*: the FNSTENV/FLDENV/FNSAVE/FRSTOR transfers.
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off BLKSEQ */
module p5_fpu
    import p5_fpu_pkg::*;
(
    input  logic clk, rst_n,
    input  logic go,
    input  logic [10:0] opc,
    input  logic memop,
    input  logic [79:0] mval,
    output logic done,
    output logic ud,                     // the opcode raises #UD in the reference
    output logic unsup,                  // not implemented here: the core stops
    output logic [79:0] sval,
    input  logic fin,
    input  logic [31:0] fip_in, fdp_in,
    input  logic [15:0] fcs_in, fds_in,
    // Environment access. env_rd_idx: 0 FCW, 1 FSW, 2 tag word, 3 FIP,
    // 4 FCS, 5 FDP, 6 FDS. st_idx selects ST(i).
    input  logic [2:0] env_rd_idx,
    output logic [31:0] env_rd,
    input  logic [2:0] st_idx,
    output logic [79:0] st_rd,
    input  logic env_wr,                 // FLDENV word: env_rd_idx 0 FCW, 1 FSW, 2 tag word
    input  logic [15:0] env_wdata,
    input  logic st_wr,                  // FRSTOR: ST(st_idx) <= st_wdata
    input  logic [79:0] st_wdata,
    output logic [15:0] fsw, fcw_out,
    // State for the replay bench: physical registers, empty bits, status.
    output logic [7:0][79:0] st_out,
    output logic [7:0] empty_out
);
    // ------------------------------------------------------------------
    // Architectural state
    logic [7:0][79:0] st;                // physical registers
    logic [7:0] empty;                   // QEMU fptags: 1 = empty
    logic [2:0] top;
    logic [15:0] fpus;                   // status word without TOP
    logic [15:0] fpuc;
    logic [31:0] fpip, fpdp;
    logic [15:0] fpcs, fpds;

    assign fsw = (fpus & ~16'h3800) | {2'b0, top, 11'b0};
    assign fcw_out = fpuc;
    assign st_out = st;
    assign empty_out = empty;

    function automatic logic [2:0] phys(input logic [2:0] i);
        phys = top + i;
    endfunction
    logic [79:0] st0, st1;
    assign st0 = st[top];
    assign st1 = st[top + 3'd1];

    // Two-bit tags as FSTENV stores them.
    logic [15:0] tagword;
    always_comb begin
        tagword = 0;
        for (int i = 0; i < 8; i++) begin
            logic [1:0] t;
            if (empty[i]) t = 3;
            else if (st[i][78:64] == 0 && st[i][63:0] == 0) t = 1;
            else if (st[i][78:64] == 0 || st[i][78:64] == 15'h7fff || !st[i][63]) t = 2;
            else t = 0;
            tagword[2*i +: 2] = t;
        end
    end
    always_comb begin
        case (env_rd_idx)
            0: env_rd = {16'b0, fpuc};
            1: env_rd = {16'b0, fsw};
            2: env_rd = {16'b0, tagword};
            3: env_rd = fpip;
            4: env_rd = {16'b0, fpcs};
            5: env_rd = fpdp;
            default: env_rd = {16'b0, fpds};
        endcase
    end
    assign st_rd = st[phys(st_idx)];

    // ------------------------------------------------------------------
    // Rounding control and precision control
    // QEMU keeps the rounding state in fp_status and updates it only when
    // FCW is written (cpu_set_fpuc: FLDCW, FNINIT, FLDENV, FRSTOR, FNSAVE).
    // At reset Unicorn's FCW reads 0000h but fp_status rounds to nearest at
    // 64 bits (ASSUMPTION, measured, spec.md).
    logic [1:0] rc;                       // rounding control in effect
    logic [1:0] pc;                       // 0: 24 bits, 1: 53 bits, 2: 64 bits (QEMU: PC=1 is 64)
    task automatic set_fcw(input logic [15:0] v);
        fpuc <= v;
        rc <= v[11:10];
        pc <= v[9:8] == 0 ? 2'd0 : v[9:8] == 2 ? 2'd1 : 2'd2;
    endtask

    // ------------------------------------------------------------------
    // Instruction decode (QEMU translate.c, op = escape bits 2:0 and ModR/M.reg)
    logic [5:0] op;
    logic [2:0] rm;
    assign op = {opc[10:8], opc[5:3]};
    assign rm = opc[2:0];

    // QEMU unknown_op encodings (#UD). FCMOVcc, FCOMI and FUCOMI depend on
    // the reference CPU model's CMOV feature and are not implemented.
    always_comb begin
        ud = 0;
        unsup = 0;
        if (memop) ud = op == 6'h09 || op == 6'h1c || op == 6'h1e || op == 6'h2d;
        else case (op)
            6'h0a: ud = rm != 0;
            6'h0c: ud = rm == 2 || rm == 3 || rm == 6 || rm == 7;
            6'h0d: ud = rm == 7;
            6'h15, 6'h33: ud = rm != 1;
            6'h1c: ud = rm > 4;
            6'h3c: ud = rm != 0;
            6'h14, 6'h16, 6'h17, 6'h1f, 6'h2e, 6'h2f, 6'h3f: ud = 1;
            6'h10, 6'h11, 6'h12, 6'h13, 6'h18, 6'h19, 6'h1a, 6'h1b,
            6'h1d, 6'h1e, 6'h3d, 6'h3e: unsup = 1;
            6'h0e: unsup = !TRANS_IMPLEMENTED && rm != 4 && rm != 6 && rm != 7;
            6'h0f: unsup = !TRANS_IMPLEMENTED && rm != 2 && rm != 4 && rm != 5;
            default: ;
        endcase
    end

    // Operand from memory for arithmetic and loads, by format
    // (op[5:4]: 0 m32real, 1 m32int, 2 m64real, 3 m16int).
    function automatic logic [79:0] mconv(input logic [1:0] f, input logic [79:0] v);
        case (f)
            0: mconv = from_f32(v[31:0]);
            1: mconv = from_i64({{32{v[31]}}, v[31:0]});
            2: mconv = from_f64(v[63:0]);
            default: mconv = from_i64({{48{v[15]}}, v[15:0]});
        endcase
    endfunction

    // Iterative division and square root
    typedef enum logic [2:0] {S_IDLE, S_DIV, S_SQRT, S_BCD, S_TRANS, S_DONE} fstate_t;
    fstate_t fs;
    logic [7:0] it;
    logic [64:0] dr;                      // partial remainder
    logic [127:0] feed;                   // dividend bits still to enter
    logic [127:0] quo;
    logic [63:0] dvs;
    logic signed [31:0] rexp;
    logic rsign;
    logic [2:0] rdst;                     // ST index of the result
    logic rpop;                           // pop after the result is written
    logic [255:0] sq_a;                   // square root radicand bits, consumed two at a time
    logic [131:0] sq_r;                   // root remainder
    logic [127:0] sq_q;                   // root
    logic [63:0] bcd_bin;
    logic [79:0] bcd_digits;
    logic bcd_neg, bcd_min;

    // Stored values for FBSTP while the conversion runs.
    logic [79:0] sval_r;
    assign sval = sval_r;

    logic fin_pop, fin_pop2, fin_init, fin_ip, fin_dp;
    logic [10:0] lop;                     // latched opcode
    logic lmem;

    // Transcendentals
    logic tr_go, tr_done;
    logic [3:0] tr_op;
    logic [79:0] tr_a, tr_b, tr_r0, tr_r1;
    logic [15:0] tr_cc;                   // C3 C2 C1 C0 result and mask
    logic [15:0] tr_ccmask;
    logic [1:0] tr_kind;                  // 0 write ST0, 1 ST1 then pop, 2 ST0 then push r1
    logic tr_nores;                       // out of range: no register change
    p5_fpu_trans trans (
        .clk, .rst_n, .go(tr_go), .op(tr_op), .rc(rc), .x0(tr_a), .x1(tr_b), .done(tr_done),
        .r0(tr_r0), .r1(tr_r1), .cc(tr_cc), .ccmask(tr_ccmask), .kind(tr_kind), .nores(tr_nores)
    );

    task automatic set_st(input logic [2:0] i, input logic [79:0] v);
        st[top + i] <= v;
    endtask
    task automatic push(input logic [79:0] v);
        st[top - 3'd1] <= v;
        empty[top - 3'd1] <= 0;
        top <= top - 3'd1;
    endtask

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Reset state. Intel 241430-004 table 4-2 gives FCW 0040h, FSW 0,
            // TW 5555h (all registers valid, +0). ASSUMPTION (measured, spec.md):
            // the reference resets FCW to 0000h; the RTL follows it.
            for (int i = 0; i < 8; i++) st[i] <= 0;
            empty <= 8'h00;
            top <= 0;
            fpus <= 0;
            fpuc <= 16'h0000;
            rc <= RN;
            pc <= 2'd2;
            fpip <= 0; fpdp <= 0; fpcs <= 0; fpds <= 0;
            fs <= S_IDLE;
            done <= 0;
            sval_r <= 0;
            fin_pop <= 0; fin_pop2 <= 0; fin_init <= 0; fin_ip <= 0; fin_dp <= 0;
            lop <= 0; lmem <= 0;
            tr_go <= 0;
        end else begin
            done <= 0;
            tr_go <= 0;
            if (env_wr) begin
                case (env_rd_idx)
                    0: set_fcw(env_wdata);
                    1: begin
                        top <= env_wdata[13:11];
                        fpus <= (env_wdata & ~16'hb800) | (env_wdata[7] ? 16'h8000 : 16'h0);
                    end
                    default: for (int i = 0; i < 8; i++) empty[i] <= env_wdata[2*i +: 2] == 2'b11;
                endcase
            end
            if (st_wr) st[top + st_idx] <= st_wdata;
            if (fin) begin
                if (fin_init) begin
                    fpus <= 0; top <= 0; fpcs <= 0; fpds <= 0; fpip <= 0; fpdp <= 0;
                    set_fcw(16'h037f); empty <= 8'hff;
                end else begin
                    if (fin_pop && fin_pop2) begin
                        empty[top] <= 1; empty[top + 3'd1] <= 1; top <= top + 3'd2;
                    end else if (fin_pop) begin
                        empty[top] <= 1; top <= top + 3'd1;
                    end
                    if (fin_ip) begin fpip <= fip_in; fpcs <= fcs_in; end
                    if (fin_dp) begin fpdp <= fdp_in; fpds <= fds_in; end
                end
                fin_pop <= 0; fin_pop2 <= 0; fin_init <= 0;
            end
            case (fs)
            S_IDLE: if (go) begin
                logic [79:0] ft, a, r;
                logic [2:0] op1;
                logic [32:0] i32;
                logic [64:0] i64;
                logic [15:0] cc;
                lop <= opc;
                lmem <= memop;
                fin_pop <= 0; fin_pop2 <= 0; fin_init <= 0;
                fin_ip <= 1;
                fin_dp <= memop;
                fs <= S_DONE;
                op1 = op[2:0];
                if (memop) begin
                    if (!op[3]) begin
                        // fxxx m32real/m32int/m64real/m16int
                        ft = mconv(op[5:4], mval);
                        case (op1)
                            0: set_st(0, fadd(st0, ft, 0, pc, rc));
                            1: set_st(0, fmul(st0, ft, pc, rc));
                            2, 3: begin
                                fpus <= (fpus & ~16'h4500) | fcmp(st0, ft);
                                fin_pop <= op1 == 3;
                            end
                            4: set_st(0, fadd(st0, ft, 1, pc, rc));
                            5: set_st(0, fadd(ft, st0, 1, pc, rc));
                            6, 7: begin
                                a = op1 == 6 ? st0 : ft;
                                r = op1 == 6 ? ft : st0;
                                start_div(a, r, 3'd0, 1'b0);
                            end
                            default: ;
                        endcase
                    end else case (op)
                        6'h08, 6'h18, 6'h28, 6'h38: push(mconv(op[5:4], mval));
                        6'h09, 6'h19, 6'h29, 6'h39: begin
                            // FISTTP (QEMU executes it although P5 has no SSE3)
                            if (op[5:4] == 1) sval_r <= {48'b0, to_i32z(st0)};
                            else if (op[5:4] == 2) sval_r <= {16'b0, to_i64z(st0)};
                            else begin
                                logic [31:0] v;
                                v = to_i32z(st0);
                                sval_r <= {64'b0, v[31:15] == 0 || v[31:15] == 17'h1ffff ? v[15:0] : 16'h8000};
                            end
                            fin_pop <= 1;
                        end
                        6'h0a, 6'h0b: begin sval_r <= {48'b0, to_f32(st0, rc)}; fin_pop <= op[0]; end
                        6'h1a, 6'h1b: begin
                            i32 = to_i32(st0, rc);
                            sval_r <= {48'b0, i32[32] ? 32'h80000000 : i32[31:0]};
                            fin_pop <= op[0];
                        end
                        6'h2a, 6'h2b: begin sval_r <= {16'b0, to_f64(st0, rc)}; fin_pop <= op[0]; end
                        6'h3a, 6'h3b: begin
                            i32 = to_i32(st0, rc);
                            sval_r <= {64'b0, (i32[31:15] == 0 || i32[31:15] == 17'h1ffff) ? i32[15:0] : 16'h8000};
                            fin_pop <= op[0];
                        end
                        6'h0d: begin set_fcw(mval[15:0]); fin_ip <= 0; fin_dp <= 0; end
                        6'h0f: begin sval_r <= {64'b0, fpuc}; fin_ip <= 0; fin_dp <= 0; end
                        6'h2f: begin sval_r <= {64'b0, fsw}; fin_ip <= 0; fin_dp <= 0; end
                        6'h0c, 6'h0e, 6'h2c: begin fin_ip <= 0; fin_dp <= 0; end
                        6'h2e: begin fin_ip <= 0; fin_dp <= 0; fin_init <= 1; end
                        6'h1d: push(mval);
                        6'h1f: begin sval_r <= st0; fin_pop <= 1; end
                        6'h3c: push(from_bcd(mval));
                        6'h3d: push(from_i64(mval[63:0]));
                        6'h3e: begin
                            i64 = to_i64(st0, rc);
                            bcd_neg <= i64[63];
                            bcd_min <= i64[63:0] == 64'h8000000000000000;
                            bcd_bin <= i64[63] ? -i64[63:0] : i64[63:0];
                            bcd_digits <= 0;
                            it <= 0;
                            fin_pop <= 1;
                            fs <= S_BCD;
                        end
                        6'h3f: begin
                            i64 = to_i64(st0, rc);
                            sval_r <= {16'b0, i64[64] ? 64'h8000000000000000 : i64[63:0]};
                            fin_pop <= 1;
                        end
                        default: ;
                    endcase
                end else case (op)
                    6'h08: begin
                        // FLD ST(i): push, then ST0 = old ST(i)
                        push(st[top + rm]);
                    end
                    6'h09, 6'h29, 6'h39: begin
                        st[top] <= st[top + rm];
                        st[top + rm] <= st0;
                    end
                    6'h0a: fin_ip <= 0;                                   // FNOP
                    6'h0c: case (rm)
                        0: set_st(0, {!st0[79], st0[78:0]});
                        1: set_st(0, {1'b0, st0[78:0]});
                        4: fpus <= (fpus & ~16'h4500) | fcmp(st0, 80'b0);
                        default: begin                                     // FXAM
                            logic [15:0] c;
                            c = st0[79] ? 16'h0200 : 16'h0;
                            if (empty[top]) c = c | 16'h4100;
                            else if (st0[78:64] == 15'h7fff) c = c | (st0[63:0] == 64'h8000000000000000 ? 16'h0500 : 16'h0100);
                            else if (st0[78:64] == 0) c = c | (st0[63:0] == 0 ? 16'h4000 : 16'h4400);
                            else c = c | 16'h0400;
                            fpus <= (fpus & ~16'h4700) | c;
                        end
                    endcase
                    6'h0d: case (rm)
                        0: push({16'h3fff, 64'h8000000000000000});
                        1: push({16'h4000, 64'hd49a784bcd1b8afe});
                        2: push({16'h3fff, 64'hb8aa3b295c17f0bc});
                        3: push({16'h4000, 64'hc90fdaa22168c235});
                        4: push({16'h3ffd, 64'h9a209a84fbcff799});
                        5: push({16'h3ffe, 64'hb17217f7d1cf79ac});
                        default: push(80'b0);
                    endcase
                    6'h0e: case (rm)
                        4: begin                                           // FXTRACT
                            if (st0[78:0] == 0) begin
                                st[top] <= {1'b1, X_INF[78:0]};
                                push(st0);
                            end else begin
                                st[top] <= from_i64(64'({49'b0, st0[78:64]}) - 64'd16383);
                                push({st0[79], 15'h3fff, st0[63:0]});
                            end
                        end
                        6: begin top <= top - 3'd1; fpus <= fpus & ~16'h4700; end
                        7: begin top <= top + 3'd1; fpus <= fpus & ~16'h4700; end
                        default: begin                                     // F2XM1 FYL2X FPTAN FPATAN FPREM1
                            tr_op <= {1'b0, rm};
                            tr_a <= st0; tr_b <= st1;
                            tr_go <= 1;
                            fs <= S_TRANS;
                        end
                    endcase
                    6'h0f: case (rm)
                        2: begin                                           // FSQRT
                            if (st0[79]) fpus <= (fpus & ~16'h4700) | 16'h0400;
                            start_sqrt(st0);
                        end
                        4: set_st(0, rndint(st0, rc));
                        5: begin                                           // FSCALE
                            if (is_nan(st1)) set_st(0, st1);
                            else set_st(0, scalbn(st0, to_i32z(st1), pc, rc));
                        end
                        default: begin                                     // FPREM FYL2XP1 FSINCOS FSIN FCOS
                            tr_op <= {1'b1, rm};
                            tr_a <= st0; tr_b <= st1;
                            tr_go <= 1;
                            fs <= S_TRANS;
                        end
                    endcase
                    6'h00, 6'h01, 6'h04, 6'h05, 6'h06, 6'h07: begin
                        ft = st[top + rm];
                        case (op1)
                            0: set_st(0, fadd(st0, ft, 0, pc, rc));
                            1: set_st(0, fmul(st0, ft, pc, rc));
                            4: set_st(0, fadd(st0, ft, 1, pc, rc));
                            5: set_st(0, fadd(ft, st0, 1, pc, rc));
                            6: start_div(st0, ft, 3'd0, 1'b0);
                            default: start_div(ft, st0, 3'd0, 1'b0);
                        endcase
                    end
                    6'h20, 6'h21, 6'h24, 6'h25, 6'h26, 6'h27,
                    6'h30, 6'h31, 6'h34, 6'h35, 6'h36, 6'h37: begin
                        a = st[top + rm];
                        case (op1)
                            0: set_st(rm, fadd(a, st0, 0, pc, rc));
                            1: set_st(rm, fmul(a, st0, pc, rc));
                            4: set_st(rm, fadd(st0, a, 1, pc, rc));        // FSUBR ST(i)
                            5: set_st(rm, fadd(a, st0, 1, pc, rc));        // FSUB ST(i)
                            6: start_div(st0, a, rm, 1'b0);                // FDIVR ST(i)
                            default: start_div(a, st0, rm, 1'b0);          // FDIV ST(i)
                        endcase
                        fin_pop <= op[4];
                    end
                    6'h02, 6'h22, 6'h03, 6'h23, 6'h32: begin
                        fpus <= (fpus & ~16'h4500) | fcmp(st0, st[top + rm]);
                        fin_pop <= op != 6'h02 && op != 6'h22;
                    end
                    6'h15: begin                                           // FUCOMPP
                        fpus <= (fpus & ~16'h4500) | fcmp(st0, st1);
                        fin_pop <= 1; fin_pop2 <= 1;
                    end
                    6'h33: begin                                           // FCOMPP
                        fpus <= (fpus & ~16'h4500) | fcmp(st0, st1);
                        fin_pop <= 1; fin_pop2 <= 1;
                    end
                    6'h1c: case (rm)
                        2: begin fpus <= fpus & 16'h7f00; fin_ip <= 0; end
                        3: begin
                            fpus <= 0; top <= 0; fpcs <= 0; fpds <= 0; fpip <= 0; fpdp <= 0;
                            set_fcw(16'h037f); empty <= 8'hff; fin_ip <= 0;
                        end
                        default: ;                                         // FENI FDISI FSETPM
                    endcase
                    6'h28: empty[top + rm] <= 1;                           // FFREE
                    6'h2a: set_st(rm, st0);                                // FST ST(i)
                    6'h2b, 6'h0b, 6'h3a, 6'h3b: begin set_st(rm, st0); fin_pop <= 1; end
                    6'h2c, 6'h2d: begin
                        fpus <= (fpus & ~16'h4500) | fcmp(st0, st[top + rm]);
                        fin_pop <= op[0];
                    end
                    6'h38: begin empty[top + rm] <= 1; fin_pop <= 1; end   // FFREEP
                    6'h3c: ;                                               // FNSTSW AX (core reads fsw)
                    default: ;
                endcase
            end
            S_DIV: begin
                // Restoring division, one quotient bit per cycle: 128 bits of
                // num * 2^64 / dvs, where num < dvs * 2^64.
                logic [64:0] r2;
                logic qb;
                r2 = {dr[63:0], feed[127]};
                qb = r2 >= {1'b0, dvs};
                dr <= qb ? r2 - {1'b0, dvs} : r2;
                feed <= {feed[126:0], 1'b0};
                quo <= {quo[126:0], qb};
                if (it == 127) begin
                    fs <= S_DONE;
                    set_st(rdst, rpack(pc, rc, rsign, rexp, quo[126:63],
                                       {quo[62:0], qb} | {63'b0, (qb ? r2 - {1'b0, dvs} : r2) != 0}));
                end else it <= it + 1'b1;
            end
            S_SQRT: begin
                // Digit-by-digit square root: two radicand bits per result bit.
                logic [133:0] r2, t2;
                logic qb;
                r2 = {sq_r, sq_a[255:254]};
                t2 = {4'b0, sq_q, 2'b01};
                qb = r2 >= t2;
                sq_r <= qb ? 132'(r2 - t2) : 132'(r2);
                sq_q <= {sq_q[126:0], qb};
                sq_a <= {sq_a[253:0], 2'b00};
                if (it == 127) begin
                    logic [127:0] root;
                    root = {sq_q[126:0], qb};
                    // QEMU: result = (zSig0:zSig1) << 1, zSig1 with a sticky bit
                    set_st(0, rpack(pc, rc, 1'b0, rexp, root[126:63],
                                    {root[62:0], 1'b0} | {63'b0, (qb ? r2 - t2 : r2) != 0}));
                    fs <= S_DONE;
                end else it <= it + 1'b1;
            end
            S_BCD: begin
                // Double dabble: 64 shifts of the magnitude into 20 BCD digits.
                logic [79:0] d;
                d = bcd_digits;
                for (int j = 0; j < 20; j++) if (d[4*j +: 4] >= 5) d[4*j +: 4] = d[4*j +: 4] + 4'd3;
                bcd_digits <= {d[78:0], bcd_bin[63]};
                bcd_bin <= {bcd_bin[62:0], 1'b0};
                if (it == 63) begin
                    logic [79:0] fd;
                    fd = {d[78:0], bcd_bin[63]};
                    if (bcd_min) sval_r <= {8'h80, 72'hfefdfefdf8fcf9f8f8};
                    else sval_r <= {bcd_neg ? 8'h80 : 8'h00, fd[71:0]};
                    fs <= S_DONE;
                end else it <= it + 1'b1;
            end
            S_TRANS: if (tr_done) begin
                fpus <= (fpus & ~tr_ccmask) | tr_cc;
                if (!tr_nores) case (tr_kind)
                    0: set_st(0, tr_r0);
                    1: begin set_st(1, tr_r0); empty[top] <= 1; top <= top + 3'd1; end
                    default: begin
                        set_st(0, tr_r0);
                        st[top - 3'd1] <= tr_r1;
                        empty[top - 3'd1] <= 0;
                        top <= top - 3'd1;
                    end
                endcase
                fs <= S_DONE;
            end
            S_DONE: begin
                done <= 1;
                fs <= S_IDLE;
            end
            default: fs <= S_IDLE;
            endcase
        end
    end

    // floatx80_div special cases; the general case starts S_DIV.
    task automatic start_div(input logic [79:0] a, input logic [79:0] b, input logic [2:0] dst, input logic pop);
        logic signed [31:0] ae, be;
        logic [63:0] as_, bs;
        logic zs;
        logic [6:0] n;
        as_ = a[63:0]; bs = b[63:0];
        ae = a[78:64]; be = b[78:64];
        zs = a[79] ^ b[79];
        rdst <= dst;
        rpop <= pop;
        // helper_fdiv/fpu_set_exception: ZE for any zero divisor; ES and B
        // when any flag now set in the status word is unmasked.
        if (b[78:64] == 0 && b[63:0] == 0) begin
            if ((fpus | 16'h0004) & ~fpuc & 16'h003f) fpus <= fpus | 16'h8084;
            else fpus <= fpus | 16'h0004;
        end
        if (bad_enc(a) || bad_enc(b)) set_st(dst, X_NAN);
        else if (ae == 32'sh7fff) begin
            if ((as_ << 1) != 0) set_st(dst, pnan(a, b));
            else if (be == 32'sh7fff) set_st(dst, (bs << 1) != 0 ? pnan(a, b) : X_NAN);
            else set_st(dst, {zs, X_INF[78:0]});
        end else if (be == 32'sh7fff) set_st(dst, (bs << 1) != 0 ? pnan(a, b) : {zs, 79'b0});
        else if (be == 0 && bs == 0) set_st(dst, (ae == 0 && as_ == 0) ? X_NAN : {zs, X_INF[78:0]});
        else if (ae == 0 && as_ == 0) set_st(dst, {zs, 79'b0});
        else begin
            logic signed [31:0] ze;
            logic [127:0] num;
            if (be == 0) begin n = clz64(bs); bs = bs << n; be = 32'sd1 - n; end
            if (ae == 0) begin n = clz64(as_); as_ = as_ << n; ae = 32'sd1 - n; end
            ze = ae - be + 32'sh3ffe;
            num = {as_, 64'b0};
            if (bs <= as_) begin num = num >> 1; ze = ze + 1; end
            // Quotient bits of num * 2^64 / bs: the dividend is num (128 bits)
            // followed by 64 zero bits, so 128 quotient bits come out.
            dr <= {1'b0, num[127:64]};
            feed <= {num[63:0], 64'b0};
            dvs <= bs;
            quo <= 0;
            rexp <= ze;
            rsign <= zs;
            it <= 0;
            fs <= S_DIV;
        end
    endtask

    // floatx80_sqrt special cases; the general case starts S_SQRT.
    task automatic start_sqrt(input logic [79:0] a);
        logic signed [31:0] ae;
        logic [63:0] s;
        logic [6:0] n;
        logic [127:0] rad;
        s = a[63:0];
        ae = a[78:64];
        if (bad_enc(a)) set_st(0, X_NAN);
        else if (ae == 32'sh7fff) begin
            if ((s << 1) != 0) set_st(0, pnan(a, a));
            else if (a[79]) set_st(0, X_NAN);
        end else if (a[79]) begin
            if (!(ae == 0 && s == 0)) set_st(0, X_NAN);
        end else if (ae == 0 && s == 0) set_st(0, 80'b0);
        else begin
            if (ae == 0) begin n = clz64(s); s = s << n; ae = 32'sd1 - n; end
            rexp <= ((ae - 32'sh3fff) >>> 1) + 32'sh3fff;
            // QEMU: (aSig0:aSig1) = aSig >> (2 + (aExp & 1)) as a 128-bit value;
            // the result is floor(sqrt(that * 2^128)) shifted left by one.
            rad = {s, 64'b0} >> (2 + ae[0]);
            sq_a <= {rad, 128'b0};
            sq_r <= 0;
            sq_q <= 0;
            it <= 0;
            fs <= S_SQRT;
        end
    endtask
endmodule
/* verilator lint_on BLKSEQ */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on WIDTHTRUNC */
/* verilator lint_on WIDTHEXPAND */
