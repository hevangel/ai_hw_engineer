// x87 floating-point unit for p5_core. Intel 241430-004 chapters 6, 7 and
// 25 define the architecture.
//
// REF = 0, the processor: all six exceptions with masked and unmasked
// responses, stack faults, rounding direction in C1, exact FPREM and
// FPREM1, 64-bit transcendentals. An operation runs through S_CHK (operand
// checks and special results), the arithmetic, S_RND and S_COM. Verified
// against an Intel processor (tb/test_fpu_hw.py).
//
// REF = 1, for replays against Unicorn only: arithmetic results, NaN propagation, status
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
#(parameter bit REF = 0) (
    input  logic clk, rst_n,
    input  logic go,
    input  logic [10:0] opc,
    input  logic memop,
    input  logic [79:0] mval,
    output logic done,
    output logic ud,                     // the opcode raises #UD in the reference
    output logic unsup,                  // not implemented here: the core stops
    output logic [79:0] sval,
    output logic nostore,                // an unmasked exception: do not write memory
    input  logic fin,
    input  logic [31:0] fip_in, fdp_in,
    input  logic [15:0] fcs_in, fds_in,
    // Environment access. env_rd_idx: 0 FCW, 1 FSW, 2 tag word, 3 FIP,
    // 4 FCS, 5 FDP, 6 FDS. st_idx selects ST(i). With REF = 0 the last four
    // words have the real or protected, 16-bit or 32-bit format of Intel
    // 241430-004 figures 6-6 to 6-9.
    input  logic env_real, env_32,
    input  logic [2:0] env_rd_idx,
    output logic [31:0] env_rd,
    input  logic [2:0] st_idx,
    output logic [79:0] st_rd,
    input  logic env_wr,                 // FLDENV word: env_rd_idx as for reads
    input  logic [31:0] env_wdata,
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
    logic [10:0] fpop;                   // opcode of the last non-control instruction

    // ES and B show whether an unmasked exception is pending.
    logic es;
    assign es = REF ? fpus[7] : (fpus[5:0] & ~fpuc[5:0]) != 0;
    assign fsw = {REF ? fpus[15] : es, fpus[14], top, fpus[10:8], es, fpus[6:0]};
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
    logic [31:0] lip, ldp;               // real mode: linear addresses
    assign lip = fpip + {12'b0, fpcs, 4'b0};
    assign ldp = fpdp + {12'b0, fpds, 4'b0};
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
        if (!REF) begin
            // ASSUMPTION (spec.md): reserved fields read as ones, as on the
            // Intel processor used for the vectors.
            if (env_rd_idx != 3 && env_rd_idx != 5) env_rd[31:16] = 16'hffff;
            if (env_real) case (env_rd_idx)
                3: env_rd = {16'hffff, lip[15:0]};
                4: env_rd = env_32 ? {4'b0, lip[31:16], 1'b0, fpop} : {16'b0, lip[19:16], 1'b0, fpop};
                5: env_rd = {16'hffff, ldp[15:0]};
                6: env_rd = env_32 ? {4'b0, ldp[31:16], 12'b0} : {16'b0, ldp[19:16], 12'b0};
                default: ;
            endcase
            else if (env_rd_idx == 4) env_rd[31:16] = {5'b0, fpop};
        end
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
        fpuc <= REF ? v : (v & 16'h1f3f) | 16'h0040;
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
        if (memop) ud = op == 6'h09 || (!REF && (op == 6'h19 || op == 6'h29 || op == 6'h39)) ||   // FISTTP is SSE3
                         op == 6'h1c || op == 6'h1e || op == 6'h2d;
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
    typedef enum logic [3:0] {S_IDLE, S_DIV, S_SQRT, S_BCD, S_TRANS, S_DONE, S_CHK, S_REM, S_RND, S_COM} fstate_t;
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
    u_t tr_u0, tr_u1;
    p5_fpu_trans #(.REF(REF)) trans (
        .clk, .rst_n, .go(tr_go), .op(tr_op), .rc(rc), .x0(tr_a), .x1(tr_b), .done(tr_done),
        .r0(tr_r0), .r1(tr_r1), .cc(tr_cc), .ccmask(tr_ccmask), .kind(tr_kind), .nores(tr_nores), .u0(tr_u0), .u1(tr_u1)
    );

    // ------------------------------------------------------------------
    // REF = 0: one operation at a time
    typedef enum logic [2:0] {K_ARITH, K_COMP, K_PUSH, K_STORE, K_MOVE, K_XCH, K_XTRACT, K_TRANS} kind_t;
    typedef enum logic [2:0] {A_ADD, A_MUL, A_SUB, A_DIV, A_SQRT, A_SCALE, A_INT} alu_t;
    typedef enum logic [1:0] {W_NONE, W_ST, W_PUSH, W_TWO} dest_t;   // W_TWO: ST0, then push
    kind_t xk;
    alu_t xalu;
    logic [79:0] xa, xb, xv, xv1;         // operands, results
    logic xea, xeb;                       // an operand register is empty
    logic xie, xde;                       // memory operand: SNaN, denormal
    logic xuno;                           // unordered compare
    logic [2:0] xdst;
    dest_t xw;
    logic [5:0] xf;                       // flags PE UE OE ZE DE IE
    logic xsf, xc1, xabort, xsecond;
    logic xinx;                           // the quotient only approximates the result
    logic [15:0] xcc, xccm;               // condition codes and their mask
    logic [1:0] xp;                       // precision
    u_t xu, xu1;                          // results before rounding
    logic [65:0] rm_r, rm_b;              // FPREM remainder, divisor
    logic [2:0] rm_q;
    logic [6:0] rm_n;
    logic rm_near, rm_part;
    localparam logic [127:0] PI_M = 128'hc90fdaa22168c234c4c6628b80dc1cd1;
    localparam logic [127:0] PI34_M = 128'h96cbe3f9990e91a79394c9e8a0a5159d;
    localparam logic [79:0] BCD_NAN = 80'hffffc000000000000000;
    // An operand as pnan needs it: signaling again after mconv
    function automatic logic [79:0] resig(input logic [79:0] v, input logic sn);
        return sn ? v & ~80'h00004000000000000000 : v;
    endfunction
    logic msn, mden;
    always_comb begin
        if (op[5:4] == 0) begin
            msn = mval[30:23] == 8'hff && !mval[22] && mval[21:0] != 0;
            mden = mval[30:23] == 0 && mval[22:0] != 0;
        end else begin
            msn = mval[62:52] == 11'h7ff && !mval[51] && mval[50:0] != 0;
            mden = mval[62:52] == 0 && mval[51:0] != 0;
        end
        if (op[4]) {msn, mden} = 2'b00;
    end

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
            fpuc <= REF ? 16'h0000 : 16'h0040;
            rc <= RN;
            pc <= 2'd2;
            fpip <= 0; fpdp <= 0; fpcs <= 0; fpds <= 0; fpop <= 0;
            fs <= S_IDLE;
            done <= 0;
            sval_r <= 0;
            fin_pop <= 0; fin_pop2 <= 0; fin_init <= 0; fin_ip <= 0; fin_dp <= 0;
            lop <= 0; lmem <= 0;
            tr_go <= 0;
            nostore <= 0;
            xinx <= 0;
            xk <= K_ARITH; xalu <= A_ADD; xa <= 0; xb <= 0; xv <= 0; xv1 <= 0; xea <= 0; xeb <= 0; xie <= 0; xde <= 0;
            xuno <= 0; xdst <= 0; xw <= W_NONE; xf <= 0; xsf <= 0; xc1 <= 0; xabort <= 0; xsecond <= 0; xcc <= 0;
            xccm <= 0; xp <= 0; xu <= '0; xu1 <= '0; rm_r <= 0; rm_b <= 0; rm_q <= 0; rm_n <= 0; rm_near <= 0; rm_part <= 0;
            // Dividing and rooting registers are loaded before use.
        end else begin
            done <= 0;
            tr_go <= 0;
            if (env_wr) begin
                case (env_rd_idx)
                    0: set_fcw(env_wdata[15:0]);
                    1: begin
                        top <= env_wdata[13:11];
                        fpus <= (env_wdata[15:0] & ~16'hb800) | (env_wdata[7] ? 16'h8000 : 16'h0);
                    end
                    2: for (int i = 0; i < 8; i++) empty[i] <= env_wdata[2*i +: 2] == 2'b11;
                    3: begin
                        fpip <= env_32 && !env_real ? env_wdata : {16'b0, env_wdata[15:0]};
                        if (env_real) fpcs <= 0;
                    end
                    4: if (env_real) begin
                        fpip[31:16] <= env_32 ? env_wdata[27:12] : {12'b0, env_wdata[15:12]};
                        fpop <= env_wdata[10:0];
                    end else begin
                        fpcs <= env_wdata[15:0];
                        if (env_32) fpop <= env_wdata[26:16];
                    end
                    5: begin
                        fpdp <= env_32 && !env_real ? env_wdata : {16'b0, env_wdata[15:0]};
                        if (env_real) fpds <= 0;
                    end
                    default: if (env_real) fpdp[31:16] <= env_32 ? env_wdata[27:12] : {12'b0, env_wdata[15:12]};
                             else fpds <= env_wdata[15:0];
                endcase
            end
            if (st_wr) st[top + st_idx] <= st_wdata;
            if (fin) begin
                if (fin_init) begin
                    fpus <= 0; top <= 0; fpcs <= 0; fpds <= 0; fpip <= 0; fpdp <= 0; fpop <= 0;
                    set_fcw(16'h037f); empty <= 8'hff;
                end else begin
                    if (fin_pop && fin_pop2) begin
                        empty[top] <= 1; empty[top + 3'd1] <= 1; top <= top + 3'd2;
                    end else if (fin_pop) begin
                        empty[top] <= 1; top <= top + 3'd1;
                    end
                    if (fin_ip) begin fpip <= fip_in; fpcs <= fcs_in; fpop <= lop; end
                    if (fin_dp) begin fpdp <= fdp_in; fpds <= fds_in; end
                end
                // FNSTENV masks all exceptions after storing the environment.
                if (!REF && lmem && {lop[10:8], lop[5:3]} == 6'h0e) fpuc[5:0] <= 6'h3f;
                lmem <= 0;
                fin_pop <= 0; fin_pop2 <= 0; fin_init <= 0;
            end
            case (fs)
            S_IDLE: if (go && !REF) start_op();
            else if (go) begin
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
                            fpus <= 0; top <= 0; fpcs <= 0; fpds <= 0; fpip <= 0; fpdp <= 0; fpop <= 0;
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
                if (it == 127 && !REF) begin
                    xu <= '{s: rsign, e: rexp, m: {quo[126:0], qb} | {127'b0, (qb ? r2 - {1'b0, dvs} : r2) != 0 || xinx}};
                    fs <= S_RND;
                end else if (it == 127) begin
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
                    xu <= '{s: 1'b0, e: rexp, m: {root[126:0], (qb ? r2 - t2 : r2) != 0}};
                    // QEMU: result = (zSig0:zSig1) << 1, zSig1 with a sticky bit
                    if (REF) set_st(0, rpack(pc, rc, 1'b0, rexp, root[126:63],
                                    {root[62:0], 1'b0} | {63'b0, (qb ? r2 - t2 : r2) != 0}));
                    fs <= REF ? S_DONE : S_RND;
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
                    fs <= REF ? S_DONE : S_COM;
                end else it <= it + 1'b1;
            end
            S_CHK: check_op();
            S_REM: begin
                // Restoring division for FPREM and FPREM1: rm_n + 1 quotient bits
                logic [65:0] r2;
                logic [2:0] q;
                logic up1;
                r2 = rm_r >= rm_b ? rm_r - rm_b : rm_r;
                q = {rm_q[1:0], rm_r >= rm_b};
                if (rm_n != 0) begin
                    rm_r <= r2 << 1;
                    rm_q <= q;
                    rm_n <= rm_n - 7'd1;
                end else begin
                    up1 = rm_near && !rm_part && ((r2 << 1) > rm_b || ((r2 << 1) == rm_b && q[0]));
                    if (up1) begin r2 = rm_b - r2; q = q + 3'd1; end
                    xu <= unorm(xa[79] ^ up1, rexp, {r2[64:0], 63'b0});
                    if (r2 == 0) xu <= '{s: xa[79], e: 0, m: '0};
                    xcc <= rm_part ? 16'h0400 : {1'b0, q[1], 4'b0, q[0], q[2], 8'b0};
                    fs <= S_RND;
                end
            end
            S_RND: begin
                r80_t r;
                r = round80(xsecond ? xu1 : xu, xp, rc, fpuc[4], fpuc[3]);
                if (xsecond) xv1 <= r.v;
                else xv <= r.v;
                xf <= xf | {r.pe, r.ue, r.oe, 3'b0};
                if (!xsecond) xc1 <= r.up;
                xsecond <= xw == W_TWO && !xsecond;
                fs <= xw == W_TWO && !xsecond ? S_RND : S_COM;
            end
            S_COM: begin
                logic [15:0] m;
                m = xccm | 16'h0200;
                fpus <= (fpus & ~m) | (xc1 ? 16'h0200 : 16'h0) | (xcc & xccm) | {9'b0, xsf, xf};
                nostore <= xabort;
                if (xabort) begin
                    fin_pop <= 0; fin_pop2 <= 0;
                end else case (xw)
                    W_ST: begin set_st(xdst, xv); empty[top + xdst] <= 0; end
                    W_PUSH: push(xv);
                    W_TWO: begin set_st(0, xv); empty[top] <= 0; push(xv1); end
                    default: ;
                endcase
                fs <= S_DONE;
            end
            S_TRANS: if (tr_done && !REF) begin
                xu <= tr_u0;
                xu1 <= tr_u1;
                if (lop[7:0] == 8'hf2) xu1 <= '{s: 1'b0, e: 32'sh3fff, m: 128'h1 << 127};
                fs <= S_RND;
            end else if (tr_done) begin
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

    // REF = 0: read the operands.
    task automatic start_op;
        logic [2:0] f;
        f = op[2:0];
        lop <= opc;
        lmem <= memop;
        fin_pop <= 0; fin_pop2 <= 0; fin_init <= 0;
        fin_ip <= 1;
        fin_dp <= memop;
        nostore <= 0;
        xinx <= 0;
        xk <= K_ARITH; xalu <= A_ADD;
        xa <= st0; xea <= empty[top];
        xb <= st[top + rm]; xeb <= empty[top + rm];
        xie <= 0; xde <= 0; xuno <= 0;
        xdst <= 0;
        xw <= W_ST;
        xf <= 0; xsf <= 0; xc1 <= 0; xabort <= 0; xsecond <= 0;
        xcc <= 0; xccm <= 0;
        xp <= pc;
        xu <= '0;
        fs <= S_CHK;
        if (memop && !op[3]) begin
            // ST0 with a memory operand: 0 ADD 1 MUL 2 COM 3 COMP 4 SUB 5 SUBR 6 DIV 7 DIVR
            xb <= resig(mconv(op[5:4], mval), msn);
            xeb <= 0;
            xde <= mden;
            case (f)
                1: xalu <= A_MUL;
                2, 3: begin xk <= K_COMP; xw <= W_NONE; fin_pop <= f[0]; end
                4: xalu <= A_SUB;
                5: begin xalu <= A_SUB; xa <= resig(mconv(op[5:4], mval), msn); xea <= 0; xb <= st0; xeb <= empty[top]; end
                6: xalu <= A_DIV;
                7: begin xalu <= A_DIV; xa <= resig(mconv(op[5:4], mval), msn); xea <= 0; xb <= st0; xeb <= empty[top]; end
                default: ;
            endcase
        end else if (memop) case (op)
            6'h08, 6'h18, 6'h28, 6'h38, 6'h1d, 6'h3c, 6'h3d: begin
                xk <= K_PUSH;
                xw <= W_PUSH;
                xea <= 0;
                xie <= msn && !op[4] && op[2:0] == 0;
                xde <= mden && !op[4] && op[2:0] == 0;
                case (op)
                    6'h1d: xa <= mval;
                    6'h3c: xa <= from_bcd(mval);
                    6'h3d: xa <= from_i64(mval[63:0]);
                    default: xa <= mconv(op[5:4], mval);
                endcase
            end
            6'h0a, 6'h0b, 6'h1a, 6'h1b, 6'h2a, 6'h2b, 6'h3a, 6'h3b, 6'h1f, 6'h3e, 6'h3f: begin
                xk <= K_STORE;
                xw <= W_NONE;
                fin_pop <= op[0] || op == 6'h3e;
            end
            6'h0d: begin set_fcw(mval[15:0]); fin_ip <= 0; fin_dp <= 0; fs <= S_DONE; end
            6'h0f: begin sval_r <= {64'b0, fpuc}; fin_ip <= 0; fin_dp <= 0; fs <= S_DONE; end
            6'h2f: begin sval_r <= {64'b0, fsw}; fin_ip <= 0; fin_dp <= 0; fs <= S_DONE; end
            6'h2e: begin fin_ip <= 0; fin_dp <= 0; fin_init <= 1; fs <= S_DONE; end
            default: begin fin_ip <= 0; fin_dp <= 0; fs <= S_DONE; end      // FLDENV, FNSTENV, FRSTOR
        endcase
        else case (op)
            6'h00, 6'h01, 6'h04, 6'h05, 6'h06, 6'h07,
            6'h20, 6'h21, 6'h24, 6'h25, 6'h26, 6'h27,
            6'h30, 6'h31, 6'h34, 6'h35, 6'h36, 6'h37: begin
                // ST0 op ST(i), or the reverse operand order into ST(i)
                xalu <= f == 1 ? A_MUL : f == 0 ? A_ADD : f[1] ? A_DIV : A_SUB;
                if (f[0] && f[2]) begin
                    xa <= st[top + rm]; xea <= empty[top + rm];
                    xb <= st0; xeb <= empty[top];
                end
                if (op[5]) xdst <= rm;
                fin_pop <= op[5] && op[4];
            end
            6'h02, 6'h03, 6'h22, 6'h23, 6'h32, 6'h33, 6'h15, 6'h2c, 6'h2d: begin
                xk <= K_COMP;
                xw <= W_NONE;
                xuno <= op == 6'h2c || op == 6'h2d || op == 6'h15;
                fin_pop <= op[0] || op == 6'h32;
                fin_pop2 <= op == 6'h33 || op == 6'h15;
            end
            6'h08: begin xk <= K_PUSH; xw <= W_PUSH; xa <= st[top + rm]; xea <= empty[top + rm]; end
            6'h09, 6'h29, 6'h39: begin xk <= K_XCH; xw <= W_NONE; end
            6'h0c: case (rm)
                0, 1: xk <= K_MOVE;
                4: begin xk <= K_COMP; xw <= W_NONE; xb <= 0; xeb <= 0; end
                default: begin                                              // FXAM
                    logic [2:0] c;                                          // C3 C2 C0
                    if (empty[top]) c = 3'b101;
                    else if (bad_enc(st0)) c = 3'b000;
                    else if (st0[78:64] == 15'h7fff) c = {2'b01 & {2{is_inf(st0)}}, 1'b1};
                    else if (st0[78:64] == 0) c = st0[63:0] == 0 ? 3'b100 : 3'b110;
                    else c = 3'b010;
                    fpus <= (fpus & ~16'h4700) | {1'b0, c[2], 3'b0, c[1], st0[79], c[0], 8'b0};
                    fs <= S_DONE;
                end
            endcase
            6'h0d: begin
                // Constants, rounded from their 66-bit internal values
                logic up;
                up = rc == RU;
                xk <= K_PUSH;
                xw <= W_PUSH;
                xea <= 0;
                case (rm)
                    0: xa <= {16'h3fff, 64'h8000000000000000};
                    1: xa <= {16'h4000, 64'hd49a784bcd1b8afe + 64'(up)};
                    2: xa <= {16'h3fff, 64'hb8aa3b295c17f0bb + 64'(up || rc == RN)};
                    3: xa <= {16'h4000, 64'hc90fdaa22168c234 + 64'(up || rc == RN)};
                    4: xa <= {16'h3ffd, 64'h9a209a84fbcff798 + 64'(up || rc == RN)};
                    5: xa <= {16'h3ffe, 64'hb17217f7d1cf79ab + 64'(up || rc == RN)};
                    default: xa <= 80'b0;
                endcase
            end
            6'h0e: case (rm)
                4: begin xk <= K_XTRACT; xw <= W_TWO; end
                6: begin top <= top - 3'd1; fpus <= fpus & ~16'h0200; fs <= S_DONE; end
                7: begin top <= top + 3'd1; fpus <= fpus & ~16'h0200; fs <= S_DONE; end
                default: start_trans();
            endcase
            6'h0f: case (rm)
                2: begin xalu <= A_SQRT; xb <= 80'b0; xeb <= 0; end
                4: begin xalu <= A_INT; xb <= 80'b0; xeb <= 0; end
                5: begin xalu <= A_SCALE; xb <= st1; xeb <= empty[top + 3'd1]; xp <= 2'd2; end
                default: start_trans();
            endcase
            6'h1c: begin
                fin_ip <= 0;
                fs <= S_DONE;
                if (rm == 2) fpus <= fpus & 16'h7f00;
                if (rm == 3) begin
                    fpus <= 0; top <= 0; fpcs <= 0; fpds <= 0; fpip <= 0; fpdp <= 0; fpop <= 0;
                    set_fcw(16'h037f); empty <= 8'hff;
                end
            end
            6'h28, 6'h38: begin empty[top + rm] <= 1; fpus <= fpus & ~16'h0200; fin_pop <= op[4]; fs <= S_DONE; end    // FFREE, FFREEP
            6'h2a, 6'h2b, 6'h0b, 6'h3a, 6'h3b: begin xk <= K_MOVE; xdst <= rm; fin_pop <= op != 6'h2a; end
            default: begin fin_ip <= op != 6'h0a; fs <= S_DONE; end          // FNOP, FNSTSW AX
        endcase
    endtask
    task automatic start_trans;
        // F2XM1, FSIN, FCOS, FPTAN and FSINCOS use only ST0.
        logic two;
        two = op == 6'h0e ? rm == 1 || rm == 3 || rm == 5 : rm == 0 || rm == 1;
        xk <= K_TRANS;
        xp <= 2'd2;
        xb <= two ? st1 : 80'b0;
        xeb <= two && empty[top + 3'd1];
        tr_op <= {op[0], rm};
        tr_a <= st0; tr_b <= st1;
        if (rm == 1 || {op[0], rm} == 4'b0011) begin xdst <= 3'd1; fin_pop <= 1; end
        if ({op[0], rm} == 4'b0010 || {op[0], rm} == 4'b1011) xw <= W_TWO;
    endtask

    // REF = 0: exceptions found in the operands, in the priority of
    // 241430-004 sec. 7.3 (stack, unsupported format and signaling NaN,
    // quiet NaN, other invalid and zero-divide, denormal), and results
    // that need no arithmetic. Everything else goes on to S_RND.
    task automatic check_op;
        logic ie, sf, de, ze, c1, nan, rounds, full;
        logic [79:0] v, v1, ri;
        logic [15:0] cc;
        fstate_t nx;
        logic signed [31:0] d;
        u_t ua, ub;
        rmem_t rs;
        logic [64:0] i64;
        logic [79:0] stv;
        logic pe, ue, oe, stop;
        ie = 0; sf = 0; de = 0; ze = 0; c1 = 0;
        pe = 0; ue = 0; oe = 0; stop = 0;
        v = X_NAN; v1 = X_NAN;
        cc = xcc;
        nx = S_COM;
        rounds = 0;
        full = !empty[top - 3'd1];
        nan = is_nan(xa) || is_nan(xb);
        ua = u80(xa);
        ub = u80(xb);
        d = ua.e - ub.e;
        stv = 0;
        case (xk)
        K_ARITH, K_TRANS: begin
            if (xea || xeb) begin ie = 1; sf = 1; end
            else if (xk == K_TRANS && xw == W_TWO && full) begin ie = 1; sf = 1; c1 = 1; end
            else if (bad_enc(xa) || bad_enc(xb)) ie = 1;
            else if (nan) begin
                ie = is_snan(xa) || is_snan(xb);
                v = is_nan(xb) && is_nan(xa) ? pnan(xa, xb) : is_nan(xa) ? pnan(xa, xa) : pnan(xb, xb);
                v1 = v;
            end else begin
                de = xde || is_den(xa) || is_den(xb);
                rounds = 1;
                xu <= ua;
                if (xk == K_ARITH) case (xalu)
                    A_ADD, A_SUB: begin
                        logic [79:0] b;
                        b = {xb[79] ^ (xalu == A_SUB), xb[78:0]};
                        rounds = 0;
                        if (is_inf(xa) && is_inf(b) && xa[79] != b[79]) ie = 1;
                        else if (is_inf(xa)) v = xa;
                        else if (is_inf(b)) v = b;
                        else if (is_zero(xa) && is_zero(b)) v = {xa[79] == b[79] ? xa[79] : rc == RD, 79'b0};
                        else begin rounds = 1; xu <= uadd(xa, b, rc); end
                    end
                    A_MUL: begin
                        rounds = 0;
                        if ((is_inf(xa) && is_zero(xb)) || (is_zero(xa) && is_inf(xb))) ie = 1;
                        else if (is_inf(xa) || is_inf(xb)) v = {xa[79] ^ xb[79], X_INF};
                        else if (is_zero(xa) || is_zero(xb)) v = {xa[79] ^ xb[79], 79'b0};
                        else begin rounds = 1; xu <= umul(xa, xb); end
                    end
                    A_DIV: begin
                        rounds = 0;
                        if ((is_inf(xa) && is_inf(xb)) || (is_zero(xa) && is_zero(xb))) ie = 1;
                        else if (is_inf(xa)) v = {xa[79] ^ xb[79], X_INF};
                        else if (is_zero(xb)) begin ze = 1; v = {xa[79] ^ xb[79], X_INF}; end
                        else if (is_inf(xb) || is_zero(xa)) v = {xa[79] ^ xb[79], 79'b0};
                        else begin start_quotient(ua, ub); nx = S_DIV; end
                    end
                    A_SQRT: begin
                        rounds = 0;
                        if (is_zero(xa) || (is_inf(xa) && !xa[79])) v = xa;
                        else if (xa[79]) ie = 1;
                        else begin start_root(ua); nx = S_SQRT; end
                    end
                    A_SCALE: begin
                        logic signed [31:0] n;
                        rounds = 0;
                        n = to_i32z(xb);
                        if (n > 32'sh20000) n = 32'sh20000;
                        if (n < -32'sh20000) n = -32'sh20000;
                        if (is_inf(xb)) begin
                            if (xb[79] ? is_inf(xa) : is_zero(xa)) ie = 1;
                            else v = xb[79] ? {xa[79], 79'b0} : {xa[79], X_INF};
                        end else if (is_inf(xa) || is_zero(xa) || is_zero(xb)) v = xa;
                        else begin rounds = 1; xu <= '{s: ua.s, e: ua.e + n, m: ua.m}; end
                    end
                    default: begin                                          // FRNDINT
                        rounds = 0;
                        v = rndint(xa, rc);
                        pe = v != xa && !is_inf(xa);
                        c1 = v[78:0] > xa[78:0];
                    end
                endcase
                else case (tr_op)
                    4'b1000, 4'b0101: begin                                 // FPREM, FPREM1
                        rounds = 0;
                        rm_near <= tr_op == 4'b0101;
                        rm_part <= d >= 64;
                        rm_r <= d < 0 ? {2'b0, ua.m[127:64]} : {1'b0, ua.m[127:64], 1'b0};
                        rm_b <= {1'b0, ub.m[127:64], 1'b0};
                        rm_q <= 0;
                        rm_n <= d < 0 ? 7'd0 : d >= 64 ? 7'(32 + (d & 31)) : 7'(d);
                        rexp <= d >= 64 ? ub.e + d - (32 + (d & 31)) : ub.e;
                        if (is_inf(xa) || is_zero(xb)) ie = 1;
                        else if (is_zero(xa)) v = xa;
                        else if (is_inf(xb) || d < (tr_op == 4'b0101 ? -1 : 0)) rounds = 1;
                        else nx = S_REM;
                    end
                    4'b1110, 4'b1111, 4'b1011, 4'b0010: begin               // FSIN FCOS FSINCOS FPTAN
                        rounds = 0;
                        v1 = {16'h3fff, 64'h8000000000000000};
                        if (is_inf(xa)) begin ie = 1; v1 = X_NAN; end
                        else if (xa[78:64] >= 15'h403e) begin
                            cc = 16'h0400;                                  // out of range: C2, no result
                            xw <= W_NONE;
                        end else if (is_zero(xa)) v = tr_op == 4'b1111 ? v1 : xa;
                        else begin tr_go <= 1; nx = S_TRANS; end
                    end
                    4'b0000: begin                                          // F2XM1
                        rounds = 0;
                        if (is_inf(xa)) v = xa[79] ? {16'hbfff, 64'h8000000000000000} : xa;
                        else if (is_zero(xa) || (xa[78:64] >= 15'h3fff && xa[78:0] != {15'h3fff, 64'h8000000000000000})) begin
                            v = xa;
                            pe = !is_zero(xa);
                        end else begin tr_go <= 1; nx = S_TRANS; end
                    end
                    4'b0001: begin                                          // FYL2X
                        logic one, big;
                        rounds = 0;
                        one = xa[78:0] == {15'h3fff, 64'h8000000000000000};
                        big = xa[78:64] >= 15'h3fff;
                        if (is_zero(xa)) begin
                            if (is_zero(xb)) ie = 1;
                            else begin v = {!xb[79], X_INF}; ze = !is_inf(xb); end
                        end else if (xa[79]) ie = 1;
                        else if (is_inf(xa) || is_inf(xb)) begin
                            if (is_zero(xb) || one) ie = 1;
                            else v = {xb[79] ^ !big, X_INF};
                        end else if (one || is_zero(xb)) v = {xb[79] ^ !big, 79'b0};
                        else begin tr_go <= 1; nx = S_TRANS; end
                    end
                    4'b1001: begin                                          // FYL2XP1
                        rounds = 0;
                        if (is_inf(xa)) begin
                            if (xa[79] || is_zero(xb)) ie = 1;
                            else v = {xb[79], X_INF};
                        end else if (is_inf(xb)) begin
                            if (is_zero(xa)) ie = 1;
                            else v = {xa[79] ^ xb[79], X_INF};
                        end else if (is_zero(xa) || is_zero(xb)) v = {xa[79] ^ xb[79], 79'b0};
                        else begin tr_go <= 1; nx = S_TRANS; end
                    end
                    default: begin                                          // FPATAN: ST1 / ST0
                        if (is_zero(xb) || (is_inf(xa) && !is_inf(xb))) begin
                            xu <= '{s: xb[79], e: 32'sh4000, m: PI_M};
                            if (!xa[79]) begin rounds = 0; v = {xb[79], 79'b0}; end
                        end else if (is_inf(xa)) xu <= '{s: xb[79], e: xa[79] ? 32'sh4000 : 32'sh3ffe, m: xa[79] ? PI34_M : PI_M};
                        else if (is_zero(xa) || is_inf(xb) || d < -70) xu <= '{s: xb[79], e: 32'sh3fff, m: PI_M};
                        else if (d > 70) begin
                            if (xa[79]) xu <= '{s: xb[79], e: 32'sh4000, m: PI_M};
                            else begin
                                // atan z = z, inexact
                                ub.s = ub.s ^ ua.s;
                                start_quotient(ub, ua);
                                xinx <= 1;
                                rounds = 0;
                                nx = S_DIV;
                            end
                        end else begin rounds = 0; tr_go <= 1; nx = S_TRANS; end
                    end
                endcase
            end
        end
        K_COMP: begin
            cc = 16'h4500;
            if (xea || xeb) begin ie = 1; sf = 1; end
            else if (bad_enc(xa) || bad_enc(xb)) ie = 1;
            else if (nan) ie = !xuno || is_snan(xa) || is_snan(xb);
            else begin
                de = xde || is_den(xa) || is_den(xb);
                cc = ucmp(xa, xb);
            end
        end
        K_PUSH: begin
            v = xa;
            if (xea) begin ie = 1; sf = 1; v = X_NAN; end
            else if (full) begin ie = 1; sf = 1; c1 = 1; v = X_NAN; end
            else begin
                ie = xie;
                de = xde;
                if (xie) v[62] = 1;
            end
        end
        K_MOVE: begin
            v = lop[10:8] == 1 && lop[5:3] == 4 ? {lop[0] ? 1'b0 : !xa[79], xa[78:0]} : xa;
            if (xea) begin ie = 1; sf = 1; v = X_NAN; end
        end
        K_XCH: begin
            ie = xea || xeb;
            sf = ie;
        end
        K_XTRACT: begin
            if (xea) begin ie = 1; sf = 1; end
            else if (full) begin ie = 1; sf = 1; c1 = 1; end
            else if (bad_enc(xa)) ie = 1;
            else if (is_nan(xa)) begin ie = is_snan(xa); v = pnan(xa, xa); v1 = v; end
            else if (is_zero(xa)) begin ze = 1; v = {1'b1, X_INF}; v1 = xa; end
            else if (is_inf(xa)) begin v = {1'b0, X_INF}; v1 = xa; end
            else begin
                de = is_den(xa);
                v = from_i64(64'(ua.e - 32'sd16383));
                v1 = {ua.s, 15'h3fff, ua.m[127:64]};
            end
        end
        default: begin                                                      // K_STORE
            ri = rndint(xa, rc);
            i64 = to_i64(ri, RZ);
            rs = roundmem(xa, lop[10], rc, fpuc[4], fpuc[3]);
            case ({lop[10:8], lop[5:4]})
                5'b00101, 5'b10101: begin                                   // m32real, m64real
                    stv = lop[10] ? 80'hfff8000000000000 : 80'hffc00000;
                    if (xea) begin ie = 1; sf = 1; end
                    else if (bad_enc(xa)) ie = 1;
                    else if (is_nan(xa)) begin
                        ie = is_snan(xa);
                        stv = lop[10] ? {16'b0, xa[79], 12'hfff, xa[61:11]} : {48'b0, xa[79], 9'h1ff, xa[61:40]};
                    end else if (is_inf(xa)) stv = lop[10] ? {16'b0, xa[79], 11'h7ff, 52'b0} : {48'b0, xa[79], 8'hff, 23'b0};
                    else begin
                        stv = {16'b0, rs.v};
                        pe = rs.pe; ue = rs.ue; oe = rs.oe; c1 = rs.up; stop = rs.stop;
                    end
                end
                5'b01111: begin                                             // m80real
                    stv = xa;
                    if (xea) begin ie = 1; sf = 1; stv = X_NAN; end
                end
                default: begin
                    logic [63:0] ind;
                    // integers and packed decimal
                    if (xea) begin ie = 1; sf = 1; end
                    else if (bad_enc(xa) || xa[78:64] == 15'h7fff || i64[64]) ie = 1;
                    else if (lop[10:8] == 3 && i64[63:31] != 0 && i64[63:31] != 33'h1ffffffff) ie = 1;
                    else if (lop[10:8] == 7 && !lop[5] && i64[63:15] != 0 && i64[63:15] != 49'h1ffffffffffff) ie = 1;
                    else if (lop[10:8] == 7 && lop[5:3] == 6 &&
                             (i64[63] ? -i64[63:0] : i64[63:0]) > 64'd999999999999999999) ie = 1;
                    else begin
                        pe = ri != xa;
                        c1 = ri[78:0] > xa[78:0];
                    end
                    ind = lop[10:8] == 3 ? 64'h80000000 : lop[5] ? 64'h8000000000000000 : 64'h8000;
                    stv = {16'b0, ie ? ind : i64[63:0]};
                    if (lop[10:8] == 7 && lop[5:3] == 6) begin
                        stv = BCD_NAN;
                        bcd_neg <= xa[79];
                        bcd_min <= 0;
                        bcd_bin <= i64[63] ? -i64[63:0] : i64[63:0];
                        bcd_digits <= 0;
                        it <= 0;
                        if (!ie) nx = S_BCD;
                    end
                end
            endcase
            sval_r <= stv;
        end
        endcase
        // Invalid and zero-divide results take precedence over a denormal
        // operand; an unmasked one of the three leaves everything as it was.
        if (ie || ze) de = 0;
        if (ie) begin
            c1 = c1 && sf;
            rounds = 0;
        end
        xf <= {pe, ue, oe, ze, de, ie};
        xsf <= sf;
        xc1 <= c1;
        xv <= v;
        xv1 <= v1;
        xcc <= cc;
        if (xk == K_COMP) xccm <= 16'h4500;
        else if (xk == K_TRANS) xccm <= tr_op == 4'b1000 || tr_op == 4'b0101 ? 16'h4700 : xw == W_TWO || tr_op[3:1] == 3'b111 ? 16'h0400 : 16'h0;
        if ((ie && !fpuc[0]) || (de && !fpuc[1]) || (ze && !fpuc[2])) begin
            // ASSUMPTION (spec.md): FLD of a denormal pushes the value even so, as
            // the Intel processor used for the vectors does.
            xabort <= !(xk == K_PUSH && de);
            tr_go <= 0;
            xf <= {3'b0, ze, de, ie};
            xc1 <= c1 && sf;
            xccm <= xk == K_COMP ? 16'h4500 : xk == K_TRANS ? 16'h0400 : 16'h0;
            fs <= S_COM;
        end else begin
            xabort <= stop;
            fs <= rounds ? S_RND : ie || ze ? S_COM : nx;
            if (xk == K_XCH) begin
                st[top] <= xeb ? X_NAN : xb;
                st[top + lop[2:0]] <= xea ? X_NAN : xa;
                empty[top] <= 0;
                empty[top + lop[2:0]] <= 0;
            end
        end
    endtask
    task automatic start_quotient(input u_t a, input u_t b);
        logic lt;
        logic [127:0] num;
        lt = a.m[127:64] < b.m[127:64];
        num = lt ? {a.m[127:64], 64'b0} : {1'b0, a.m[127:64], 63'b0};
        dr <= {1'b0, num[127:64]};
        feed <= {num[63:0], 64'b0};
        dvs <= b.m[127:64];
        quo <= 0;
        rexp <= a.e - b.e + (lt ? 32'sh3ffe : 32'sh3fff);
        rsign <= a.s ^ b.s;
        it <= 0;
    endtask
    task automatic start_root(input u_t a);
        logic [127:0] rad;
        rexp <= ((a.e - 32'sh3fff) >>> 1) + 32'sh3fff;
        rad = {a.m[127:64], 64'b0} >> (2 + a.e[0]);
        sq_a <= {rad, 128'b0};
        sq_r <= 0;
        sq_q <= 0;
        it <= 0;
    endtask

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
