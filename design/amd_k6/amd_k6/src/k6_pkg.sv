// RISC86 operations and x86 opcode properties of the AMD-K6.
//
// Operation formats: US patent 5,926,642 (RISC86 Instruction Set), figures 6A
// to 6E as described in its text. "Own" marks encodings that it does not give.
package k6_pkg;

    // An operation as it enters the scheduler. `val` holds a large immediate or
    // displacement, or the result of a LIMM; the scheduler keeps it in DestVal.
    typedef struct packed {
        logic [37:0] op;
        logic [31:0] val;
    } op_t;

    // Operation class, bits 37:36, and 35 where that is a class bit
    localparam logic [1:0] ID_REG = 2'b00, ID_LDST = 2'b01, ID_LIMM = 2'b11;
    localparam logic [2:0] ID_FP = 3'b100, ID_SPEC = 3'b101;

    // RegOp types
    localparam logic [5:0] R_ADD = 6'h00, R_MOV = 6'h02, R_ADC = 6'h04, R_SBB = 6'h06,
        R_AND = 6'h08, R_SUB = 6'h0a, R_XOR = 6'h0c,
        R_SLL = 6'h10, R_SRL = 6'h12, R_SLC = 6'h14, R_SRC = 6'h16, R_SRA = 6'h1a,
        R_SLD = 6'h1c, R_RLD = 6'h1d, R_SRD = 6'h1e, R_RRD = 6'h1f, // own: bit 0 rotates one operand
        R_SEXT = 6'h22, R_ZEXT = 6'h23, // the patent prints 22h for both; EXT: source size, own
        R_RDFLGS = 6'h24, R_MOVCC = 6'h26,
        R_MUL1S = 6'h28, R_MUL1U = 6'h29, R_MULEH = 6'h2a, R_MULEL = 6'h2b,
        R_DIV1 = 6'h2c, R_DIV2 = 6'h2d, R_DIVER = 6'h2e, R_DIVEQ = 6'h2f,
        R_RDSEG = 6'h30,                // RDxxx; EXT selects the special register
        // Own, in codes that the patent leaves blank: byte swap, load of the
        // extension register, decimal adjustments
        R_BSWAP = 6'h32, R_WRX = 6'h33, R_DAA = 6'h34, R_DAS = 6'h35, R_AAA = 6'h36, R_AAS = 6'h37,
        R_WRDR = 6'h38, R_WRDL = 6'h39, // descriptor from a selector in real mode; low half
        R_WRSR = 6'h3a,                 // WRxxx; with SS it is WRFLG. Bit 0 (own): registers 16 to 31
        R_CHKS = 6'h3c,                 // selector to address in TS; EZF: null
        R_WRDH = 6'h3d,                 // high half of a descriptor
        R_WRIP = 6'h3e;

    // LdStOp types
    localparam logic [3:0] M_LD = 4'h0, M_LDF = 4'h1, M_LDST = 4'h2, M_LDM = 4'h3,
        M_CDAF = 4'h4,                  // check for writing; the line leaves the caches
        M_LDSTL = 4'h6,                 // with LOCK#
        M_ST = 4'h8, M_STF = 4'h9, M_STUPD = 4'ha, M_STM = 4'hb,
        M_CDA = 4'hc, M_CIA = 4'hd,     // check an address: of data for writing, of code
        M_TIA = 4'he,                   // the page leaves the TLBs
        M_LEA = 4'hf;

    // Sizes of operands and addresses
    localparam logic [1:0] B1 = 2'd0, B2 = 2'd1, B4 = 2'd2;
    // Sizes of LDF, STF, LDM and STM
    localparam logic [1:0] F2 = 2'd1, F4 = 2'd2, F8 = 2'd3;

    // Registers. Byte operations use 0 to 3 for AL to BL and 4 to 7 for AH to BH.
    localparam logic [4:0] SP = 5'd4, T1 = 5'd8, T2 = 5'd9, T6 = 5'd13, T7 = 5'd14,
        T0 = 5'd15, T8 = 5'd16;

    // Segment registers: 0 to 5 as in x86; own: the number of the task state segment
    localparam logic [3:0] ES = 4'd0, CS = 4'd1, SS = 4'd2, DS = 4'd3, HS = 4'd6, TSS = 4'd7,
        TS = 4'd8, LS = 4'd10, MS = 4'd11;

    // Special registers. 0 to 8: selectors of ES to GS, HS, TSS and LDT
    localparam logic [4:0] SR_GDTB = 5'd9, SR_GDTL = 5'd10, SR_IDTB = 5'd11, SR_IDTL = 5'd12, SR_CR0 = 5'd13,
        SR_EFL = 5'd14,                 // EFLAGS without the six arithmetic flags
        SR_FPC = 5'd15,                 // address of the instruction that had a fault
        SR_CR2 = 5'd16, SR_CR3 = 5'd17, SR_CR4 = 5'd18, SR_CPL = 5'd19,
        SR_FID = 5'd20,                 // kind of the fault, and the immediate of FAULT or the page fault code
        SR_FADDR = 5'd21,               // linear address of a page fault
        SR_TSCL = 5'd22, SR_TSCH = 5'd23,
        SR_SYNC = 5'd24,                // a write waits until all stores have ended
        SR_CACHE = 5'd25,               // empty the caches; bit 0: write them back
        SR_IDX = 5'd26, SR_DATA = 5'd27, // the register that IDX selects: see k6_sys
        SR_EVT = 5'd28,                 // events: read what waits, write what was done
        SR_EFLS = 5'd29, SR_EFLI = 5'd30, SR_EFLE = 5'd31;  // EFLAGS for STI, for IRET, for a handler

    // Kinds of events, the first ones before the others
    localparam logic [2:0] E_TRAP = 3'd0, E_FLUSH = 3'd1, E_SMI = 3'd2, E_INIT = 3'd3, E_NMI = 3'd4, E_INTR = 3'd5,
        E_STPCLK = 3'd6, E_CODE = 3'd7;
    // Bits of a write of SR_EVT
    localparam int EV_NMI = 0, EV_SMI = 1, EV_INIT = 2, EV_FLUSH = 3, // taken
        EV_SS = 4,                      // MOV SS, POP SS
        EV_HALT = 5, EV_RAN = 6,        // in Halt; out of Stop Grant
        EV_ENV = 7, EV_RSM = 8, EV_DROP = 9, // registers of SMM; the end of SMM; and forget the trap that waits
        EV_ENTER = 10,                  // an interrupt through a task gate
        EV_TRAP = 11,                   // debug trap taken
        EV_IRET = 12,                   // back to another task
        EV_STILL = 13,                  // no code is fetched until the decoders start elsewhere
        EV_IO = 15;                     // instead: an I/O instruction. 31:16 port, 4 byte, 3 REP, 2 string, 1, 0 input

    // An access that breakpoints can meet
    typedef struct packed {
        logic        v, io;
        logic [31:0] a;
        logic [1:0]  sz;
    } acc_t;

    // What went wrong: kinds of faults
    localparam logic [2:0] F_PAGE = 3'd0, F_SEG = 3'd1, F_STK = 3'd2, F_ALIGN = 3'd3, F_OP = 3'd4, F_LIM = 3'd5,
        F_TAB = 3'd6, F_TSS = 3'd7;     // beyond the limit of a descriptor table, of the task state segment

    // A segment as the load and store units check it
    typedef struct packed {
        logic [31:0] base, limit;
        logic        v;                 // usable: not null
        logic        r, w;              // may be read, written
        logic        down;              // expand down
        logic        big;               // D or B bit
    } seg_t;

    // Environment of the instruction that runs from the ROM
    typedef struct packed {
        logic [2:0]  rg, rm;            // registers of the mod r/m byte
        logic        a32, d32;
        logic [3:0]  seg;
        logic        lock;
        logic [11:0] ret;               // where a call returns
        logic [31:0] npc;               // the next x86 instruction
        logic        evt;               // an event, not an instruction
    } emenv_t;

    // Fields of a group of the ROM: what follows it, and four operations
    localparam logic [1:0] A_BR = 2'd0, A_BSR = 2'd1, A_ERET = 2'd2, A_SRET = 2'd3;
    typedef struct packed {
        logic [1:0]       act;
        logic [11:0]      next;
        logic [3:0][37:0] ops;          // 0 is the first
    } uquad_t;

    // Status groups that a RegOp changes: {EZF ECF, OF, SF ZF AF PF, CF}
    localparam logic [3:0] ST_ALL = 4'b0111, ST_NC = 4'b0110, ST_E = 4'b1000;

    localparam logic [4:0] CC_TRUE = 5'b00000, CC_NEZF = 5'b00101;

    // src2 is a register, or with i an immediate: 8 bits signed, or val with li
    function automatic op_t reg_op(logic [5:0] typ, logic [3:0] ext, logic r1, logic [1:0] dsz,
            logic [4:0] dst, logic [4:0] src1, logic [7:0] src2,
            logic ss = 1'b0, logic i = 1'b0, logic li = 1'b0, logic [31:0] val = 32'd0);
        return '{{ID_REG, typ, ext, r1, 1'b0, dsz, dst, src1, 1'b0, li, ss, i, src2}, val};
    endfunction

    // Bit 16 (LD) is always set: the displacement is in val, also a short one.
    function automatic op_t mem_op(logic [3:0] typ, logic [1:0] isf, logic [3:0] seg,
            logic [1:0] asz, logic [1:0] dsz, logic [4:0] data, logic [3:0] base,
            logic [3:0] index, logic [31:0] disp);
        return '{{ID_LDST, typ, isf, seg, asz, dsz, data, 1'b1, base, 8'd0, index}, disp};
    endfunction

    // The destination is 4 bits wide: only registers 0 to 15 can be loaded.
    // Bit 37:36 = 11. A byte or word destination uses LDK instead.
    function automatic op_t limm(logic [4:0] dst, logic [31:0] val);
        return '{{ID_LIMM, val[31:16], dst[3:0], val[15:0]}, val};
    endfunction

    function automatic op_t ldk(logic [1:0] dsz, logic [4:0] dst, logic [31:0] val);
        return '{{ID_SPEC, 4'b1000, 5'd0, 2'b00, dsz, dst, val[16:0]}, val};
    endfunction

    function automatic op_t brcond(logic [4:0] cc);
        return '{{ID_SPEC, 4'b0000, cc, 26'd0}, 32'd0};
    endfunction

    // Own: multimedia operation. The scratch register is number 8.
    function automatic op_t mm_op(logic [7:0] code, logic [4:0] dst, logic [4:0] src2,
            logic i = 1'b0, logic [2:0] grp = 3'd0, logic [7:0] imm = 8'd0);
        return '{{ID_FP, 1'b1, code, 1'b0, grp, dst, dst, 3'b000, i, i ? imm : {3'd0, src2}}, 32'd0};
    endfunction

    // Own: x87 operation: D8h to DFh by its low bits, and the second byte.
    // With `mem` the operand comes from, or goes to, the scratch register.
    function automatic op_t fp_op(logic [2:0] esc, logic [7:0] sub, logic mem);
        return '{{ID_FP, 1'b0, 2'b00, esc, sub, mem, 20'd0}, 32'd0};
    endfunction

    localparam op_t NOOP = {ID_LIMM, 16'd0, 4'd15, 16'd0, 32'd0};

    // ---- Scheduler ----

    // Execution classes: {executes in, register unit, any of the two}
    localparam logic [2:0] K_NONE = 3'b000, K_LU = 3'b010, K_SU = 3'b100, K_ST = 3'b101,
        K_X = 3'b110, K_XY = 3'b111;

    // State of an operation, a growing field of ones
    localparam logic [3:0] S_WAIT = 4'b0000, S_0 = 4'b0001, S_1 = 4'b0011, S_2 = 4'b0111, S_DONE = 4'b1111;

    // Status flags and their groups in StatMod: {OF SF ZF AF PF CF EZF ECF}
    typedef struct packed {
        logic of, sf, zf, af, pf, cf, ezf, ecf;
    } stat_t;

    function automatic stat_t stat_mask(logic [3:0] g);
        return '{g[2], g[1], g[1], g[1], g[1], g[0], g[3], g[3]};
    endfunction

    // One of the 24 entries
    typedef struct packed {
        logic [2:0]  typ;
        logic [37:0] op;
        logic [4:0]  src1, src2, srcst, dst;
        logic [2:0]  bm1, bm2, bmst, dbm;   // bytes 31:16, 15:8, 7:0
        logic [3:0]  state;
        logic        x;                     // issued to unit X
        logic [31:0] val;                   // immediate or displacement, then the result
        logic [3:0]  smod;
        stat_t       sval;
        logic        fault;                 // val holds the reason
        logic        wrong;                 // branch resolved: not as predicted
        logic        unc;                   // store to memory that has not committed
        logic        pk;                    // load that missed and has left stage 2
        logic [3:0]  met;                   // breakpoints that its access met
    } ent_t;

    // Fields for a group of four entries
    typedef struct packed {
        logic        v;
        logic        emc;                   // of an instruction that runs from the ROM
        logic        last;                  // and its last group
        emenv_t      env;
        logic [3:0]  second;
        logic [1:0]  count;
        logic [3:0]  ilen0;
        logic [31:0] ipc;
        logic [14:0] sa1, sa2;              // physical address bits 19:5 of the code, first and last byte
    } quad_t;

    // Byte operands name AH to BH as 4 to 7
    function automatic logic [4:0] reg_num(logic byt, logic [4:0] r);
        return byt && r != T0 ? r & 5'b11011 : r;
    endfunction

    function automatic logic [2:0] marks(logic [1:0] size, logic [4:0] r);
        if (r == T0) return 3'b000;
        return size == B1 ? (r[2] ? 3'b010 : 3'b001) : size == B2 ? 3'b011 : 3'b111;
    endfunction

    function automatic logic is_ccdep(ent_t e);
        return e.typ[2:1] == 2'b11 && e.op[33:32] == 2'b01;
    endfunction

    function automatic logic is_nonab(ent_t e);
        return e.typ[2:1] == 2'b11 && (e.op[35:32] == 4'b1110 || e.op[35:30] == R_WRDH) &&
            !(e.op[35:31] == R_WRSR[5:1] && e.op[9]);          // WRFLG can be undone
    endfunction

    function automatic logic is_wrip(ent_t e);
        return e.typ[2:1] == 2'b11 && e.op[35:31] == 5'b11111;
    endfunction

    // Special operations that only the commitment looks at
    function automatic logic is_handler(ent_t e);              // LDDHA, LDAHA
        return e.op[37:33] == {ID_SPEC, 2'b01};
    endfunction

    function automatic logic is_branch(ent_t e);
        return e.op[37:31] == {ID_SPEC, 4'b0000};
    endfunction

    // Flag groups that a condition reads
    function automatic logic [3:0] cc_groups(logic [4:0] cc);
        unique case (cc[4:1])
            4'd0: return 4'b0000;
            4'd1, 4'd2, 4'd4, 4'd5, 4'd6: return 4'b1000;
            4'd3, 4'd7: return 4'b1010;
            4'd8: return 4'b0100;
            4'd9: return 4'b0001;
            4'd10, 4'd12, 4'd13: return 4'b0010;
            4'd11: return 4'b0011;
            4'd14, 4'd15: return 4'b0110;
        endcase
    endfunction

    // `stop`: an interrupt or trap waits, which ends the loops of string instructions
    function automatic logic cc_true(logic [4:0] cc, stat_t s, logic stop);
        logic t;
        unique case (cc[4:1])
            4'd0: t = 1'b1;
            4'd1: t = s.ecf;
            4'd2: t = s.ezf;
            4'd3: return s.ezf || (cc[0] ^ !s.zf);
            4'd4, 4'd5: t = !s.ezf && !stop;
            4'd6: t = !s.ecf && !stop;
            4'd7: return !s.ezf && !stop && (cc[0] ^ s.zf);
            4'd8: t = s.of;
            4'd9: t = s.cf;
            4'd10: t = s.zf;
            4'd11: t = s.cf || s.zf;
            4'd12: t = s.sf;
            4'd13: t = s.pf;
            4'd14: t = s.sf ^ s.of;
            4'd15: t = (s.sf ^ s.of) || s.zf;
        endcase
        return t ^ cc[0];
    endfunction

    // An operation as it enters the scheduler. A branch operation asks whether the
    // prediction was right, so its condition turns around with `untaken`.
    // `alt`: where execution goes on after a wrong one
    function automatic ent_t new_entry(op_t o, logic v, logic [31:0] alt, logic untaken);
        logic [37:0] op;
        logic [1:0]  dsz;
        logic        byt, ext;
        ent_t e;
        op    = o.op;
        dsz   = op[23:22];
        byt   = dsz == B1;
        e     = '0;
        e.op  = op;
        e.val = o.val;
        e.state = S_DONE;
        e.src1 = T0; e.src2 = T0; e.srcst = T0; e.dst = T0;
        if (op[37:36] == ID_REG) begin
            ext     = op[35:31] == R_SEXT[5:1];                 // the source has its own size
            e.typ   = op[25] ? K_X : K_XY;
            e.state = S_WAIT;
            e.src1  = reg_num(byt, op[16:12]);
            e.bm1   = marks(dsz, op[16:12]);
            if (!op[8]) begin
                e.src2 = reg_num(ext ? !op[26] : byt, op[4:0]);
                e.bm2  = marks(ext ? {1'b0, op[26]} : dsz, op[4:0]);
            end else if (!op[10]) e.val = {{24{op[7]}}, op[7:0]};
            e.dst  = reg_num(byt, op[21:17]);
            e.dbm  = marks(dsz, op[21:17]);
            if (op[9]) e.smod = op[29:26];
        end else if (op[37:36] == ID_LDST) begin
            e.typ   = !op[35] ? K_LU : op[35:32] == M_LEA ? K_SU : K_ST;
            e.state = S_WAIT;
            e.src1  = {1'b0, op[15:12]};
            e.src2  = {1'b0, op[3:0]};
            e.bm1   = marks(op[25:24], e.src1);
            e.bm2   = marks(op[25:24], e.src2);
            if (!op[16]) e.val = {{24{op[11]}}, op[11:4]};
            e.unc = e.typ == K_ST && op[35:34] != M_CDA[3:2];   // CDA, CIA and TIA write nothing
            if (e.typ == K_ST) begin
                e.srcst = reg_num(byt, op[21:17]);
                e.bmst  = marks(dsz, op[21:17]);
            end else begin
                e.dst = reg_num(byt, op[21:17]);
                e.dbm = marks(dsz, op[21:17]);
            end
            if (op[35:32] == M_STUPD) begin
                e.dst = e.src1;
                e.dbm = marks(op[25:24], e.src1);
            end
        end else if (op[37:36] == ID_LIMM) begin
            e.dst = {1'b0, op[19:16]};
            e.dbm = marks(B4, e.dst);
        end else if (op[37:31] == {ID_SPEC, 4'b0000}) begin
            e.state = S_WAIT;
            e.val   = alt;
            e.op[26] = op[26] ^ untaken;
        end else if (op[37:33] == {ID_SPEC, 2'b11}) begin       // FAULT
            e.fault = 1'b1;
            e.val   = {15'd0, op[16:0]};
            e.sval  = {2'b00, F_OP, 3'd0};
        end else begin                                          // LDK
            e.dst = reg_num(byt, op[21:17]);
            e.dbm = marks(dsz, op[21:17]);
            if (byt && op[21:17] != T0 && op[19]) e.val = {16'd0, o.val[7:0], 8'd0};
        end
        if (!v) begin
            e.typ = K_NONE; e.state = S_DONE; e.dbm = 3'd0; e.smod = 4'd0; e.op = NOOP.op; e.unc = 1'b0;
        end
        return e;
    endfunction

    // Five predecode bits per byte: distance to the next instruction (0: not a
    // short decodable start), length depends on the D bit, has a mod r/m byte
    typedef struct packed {
        logic [2:0] len;
        logic       ddep;
        logic       modrm;
    } pre_t;

    // Decode classes of data sheet tables 10 to 12
    typedef enum logic [1:0] {VEC, LONG, SHORT} cls_t;

    // Prefixes and operating mode that apply to one instruction
    typedef struct packed {
        logic       a32;     // effective address size
        logic       d32;     // effective operand size
        logic       s32;     // B bit of the stack segment
        logic       seg_v;   // segment override
        logic [2:0] seg;
        logic       df;      // direction flag
    } env_t;

    // Exceptions that the decoder itself raises, in place of an instruction
    typedef enum logic [2:0] {X_NONE, X_FETCH, X_LONG, X_LOCK, X_NA, X_FPERR, X_UD, X_LIM} exc_t;

    function automatic logic is_prefix(logic [7:0] b);
        return b inside {8'h26, 8'h2e, 8'h36, 8'h3e, [8'h64:8'h67], 8'hf0, 8'hf2, 8'hf3};
    endfunction

    // For a two-byte opcode `f` is 1 and `op` is the byte after 0Fh.
    function automatic logic has_modrm(logic f, logic [7:0] op);
        if (f)
            return !(op inside {[8'h05:8'h0b], [8'h30:8'h37], 8'h77, [8'h80:8'h8f],
                                [8'ha0:8'ha2], [8'ha8:8'haa], [8'hc8:8'hcf]});
        return (op < 8'h40 && !op[2]) ||
            op inside {8'h62, 8'h63, 8'h69, 8'h6b, [8'h80:8'h8f], 8'hc0, 8'hc1, [8'hc4:8'hc7],
                       [8'hd0:8'hd3], [8'hd8:8'hdf], 8'hf6, 8'hf7, 8'hfe, 8'hff};
    endfunction

    // Bytes of mod r/m, SIB and displacement
    function automatic logic [2:0] modrm_len(logic [7:0] m, logic [2:0] sib_base, logic a32);
        logic sib;
        sib = a32 && m[2:0] == 3'd4;
        unique case (m[7:6])
            2'b11: return 3'd1;
            2'b01: return sib ? 3'd3 : 3'd2;
            2'b10: return !a32 ? 3'd3 : sib ? 3'd6 : 3'd5;
            2'b00:
                if (!a32) return m[2:0] == 3'd6 ? 3'd3 : 3'd1;
                else if (sib) return sib_base == 3'd5 ? 3'd6 : 3'd2;
                else return m[2:0] == 3'd5 ? 3'd5 : 3'd1;
        endcase
    endfunction

    // Bytes of immediate data, including direct addresses and branch distances
    function automatic logic [2:0] imm_len(logic f, logic [7:0] op, logic [2:0] ext,
            logic a32, logic d32);
        logic [2:0] z;
        z = d32 ? 3'd4 : 3'd2;
        if (f)
            return op[7:4] == 4'h8 ? z :
                op inside {8'h71, 8'h72, 8'h73, 8'ha4, 8'hac, 8'hba} ? 3'd1 : 3'd0;
        if (op < 8'h40)
            return op[2:0] == 3'd4 ? 3'd1 : op[2:0] == 3'd5 ? z : 3'd0;
        case (op) inside
            8'h68, 8'h69, 8'h81, 8'ha9, [8'hb8:8'hbf], 8'hc7, 8'he8, 8'he9: return z;
            8'h6a, 8'h6b, [8'h70:8'h7f], 8'h80, 8'h82, 8'h83, 8'ha8, [8'hb0:8'hb7], 8'hc0, 8'hc1,
            8'hc6, 8'hcd, 8'hd4, 8'hd5, [8'he0:8'he7], 8'heb: return 3'd1;
            [8'ha0:8'ha3]: return a32 ? 3'd4 : 3'd2;
            8'hc2, 8'hca: return 3'd2;
            8'hc8: return 3'd3;
            8'h9a, 8'hea: return z + 3'd2;
            8'hf6: return ext < 3'd2 ? 3'd1 : 3'd0;
            8'hf7: return ext < 3'd2 ? z : 3'd0;
            default: return 3'd0;
        endcase
    endfunction

    // The microcoded instructions that address memory in steps of an element
    function automatic logic is_string(logic f, logic [7:0] op);
        return !f && op inside {[8'ha4:8'ha7], [8'haa:8'haf], [8'h6c:8'h6f]};
    endfunction

    // An exception in place of an operation: vector, error code pushed, page fault of the code
    function automatic op_t fault_op(exc_t x);
        logic [7:0] n;
        unique case (x)
            X_FETCH:       n = 8'hae;
            X_LONG, X_LIM: n = 8'h2d;
            X_NA:          n = 8'h07;
            X_FPERR:       n = 8'h10;
            default:       n = 8'h06;
        endcase
        return '{{ID_SPEC, 2'b11, 2'b00, 7'd0, 2'b00, T0, 9'd0, n}, {24'd0, n}};
    endfunction

    // An MMX instruction that the first short decoder takes (all but EMMS)
    function automatic logic is_mmx(logic f, logic [7:0] op);
        return f && op inside {[8'h60:8'h6b], 8'h6e, 8'h6f, [8'h71:8'h76], 8'h7e, 8'h7f,
            [8'hd1:8'hd3], 8'hd5, 8'hd8, 8'hd9, [8'hdb:8'hdd], 8'hdf, 8'he1, 8'he2, 8'he5, 8'he8,
            8'he9, [8'heb:8'hed], 8'hef, [8'hf1:8'hf3], 8'hf5, [8'hf8:8'hfa], [8'hfc:8'hfe]};
    endfunction

    function automatic logic is_esc(logic f, logic [7:0] op);
        return !f && op[7:3] == 5'b11011;
    endfunction

    // Class by opcode and mod r/m byte. An invalid encoding is VEC.
    function automatic cls_t op_class(logic f, logic [7:0] op, logic [7:0] m);
        logic mem;
        logic [2:0] ext;
        mem = m[7:6] != 2'b11;
        ext = m[5:3];
        if (f) begin
            case (op) inside
                [8'h80:8'h8f], 8'hb6, 8'hb7, 8'hbe, 8'hbf: return SHORT;
                [8'hc8:8'hcf]: return LONG;
                8'h71, 8'h72: return !mem && ext inside {3'd2, 3'd4, 3'd6} ? SHORT : VEC;
                8'h73: return !mem && ext inside {3'd2, 3'd6} ? SHORT : VEC;
                default: return is_mmx(f, op) ? SHORT : VEC;
            endcase
        end
        if (op < 8'h40 && op[2:0] < 3'd6)
            return op[5:3] != 3'd7 && !op[2] && !op[1] && mem ? LONG : SHORT;
        case (op) inside
            8'h06, 8'h1e, 8'h68, 8'h6a, [8'h91:8'h97], 8'ha4, 8'ha5, [8'ha8:8'had], 8'hc9: return LONG;
            [8'h40:8'h5f], [8'h70:8'h7f], [8'h88:8'h8b], 8'h90, [8'ha0:8'ha3], [8'hb0:8'hbf],
            8'he2, 8'he8, 8'he9, 8'heb: return SHORT;
            8'h80, 8'h81: return mem && ext != 3'd7 ? LONG : SHORT;
            8'h83: return mem || ext == 3'd7 ? LONG : SHORT;
            8'h84, 8'h85: return mem ? VEC : SHORT;
            8'h8c: return !mem && ext < 3'd6 ? LONG : VEC;
            8'h8d: return mem ? SHORT : VEC;
            8'h8f, 8'hc6, 8'hc7: return ext != 3'd0 ? VEC : mem ? LONG : SHORT;
            8'hc0, 8'hc1, [8'hd0:8'hd3]: return !mem && ext inside {3'd4, 3'd5, 3'd7} ? SHORT : VEC;
            8'hf6, 8'hf7: return ext == 3'd0 ? LONG : !mem && ext inside {3'd2, 3'd3} ? SHORT : VEC;
            8'hfe: return mem && ext < 3'd2 ? LONG : VEC;
            8'hff: return mem && ext inside {3'd0, 3'd1, 3'd6} ? LONG : VEC;
            [8'hd8:8'hdf]: return esc_short(op[2:0], m) ? SHORT : VEC;
            default: return VEC;
        endcase
    endfunction

    // x87 instructions of table 11 that are not vector decoded
    function automatic logic esc_short(logic [2:0] esc, logic [7:0] m);
        if (m[7:6] != 2'b11)
            unique case (esc)
                3'd0, 3'd2, 3'd4, 3'd6: return 1'b1;
                3'd1, 3'd3, 3'd5: return m[5:3] inside {3'd0, 3'd2, 3'd3};
                3'd7: return m[5:3] inside {3'd0, 3'd2, 3'd3, 3'd5, 3'd7};
            endcase
        unique case (esc)
            3'd0: return 1'b1;
            3'd1: return m[7:4] == 4'hc || m inside {8'hd0, 8'he0, 8'he1, 8'he4, 8'he5, [8'he8:8'hee],
                      8'hf0, 8'hf1, 8'hf3, [8'hf5:8'hfa], [8'hfc:8'hff]};
            3'd2: return m == 8'he9;
            3'd3, 3'd7: return 1'b0;
            3'd4: return m[5:4] != 2'b01;
            3'd5: return m[5:3] inside {3'd0, 3'd2, 3'd3, 3'd4, 3'd5};
            3'd6: return m[5:4] != 2'b01 || m == 8'hd9;
        endcase
    endfunction

    // Instructions that LOCK may precede
    function automatic logic lockable(logic f, logic [7:0] op, logic [7:0] m);
        if (m[7:6] == 2'b11) return 1'b0;
        if (f)
            return op inside {8'hab, 8'hb3, 8'hbb, 8'hb0, 8'hb1, 8'hc0, 8'hc1} ||
                (op == 8'hba && m[5:3] > 3'd4) || (op == 8'hc7 && m[5:3] == 3'd1);
        if (op < 8'h38) return op[2:1] == 2'b00;
        return op inside {8'h86, 8'h87} || (op[7:2] == 6'h20 && m[5:3] != 3'd7) ||
            (op[7:1] == 7'h7f && m[5:3] < 3'd2) || (op[7:1] == 7'h7b && m[5:3] inside {3'd2, 3'd3});
    endfunction


    // ---- Caches and memory ----

    typedef enum logic [1:0] {INV, SHR, EXC, MOD} mesi_t;

    // A translation as a TLB holds it
    typedef struct packed {
        logic        big;                   // 4-Mbyte page
        logic [19:0] pfn;
        logic        u, w, d;               // user, writable, dirty
        logic        pcd, pwt;
    } tlbe_t;

    // Request to the bus unit
    typedef struct packed {
        logic         wr, mio, dc;          // W/R#, M/IO#, D/C#
        logic         burst;                // a line: CACHE# low
        logic         lock, more;           // LOCK#; more cycles of the locked sequence follow
        logic         scyc;                 // the sequence has a misaligned operand
        logic         ack;                  // tell when it has ended; reads always do
        logic         pcd, pwt;
        logic [28:0]  addr;                 // quadword
        logic [7:0]   be;
        logic [255:0] data;                 // a single write uses bits 63:0
    } preq_t;

    // Its answer: one quadword per transfer, for a burst in the order of data sheet table 21
    typedef struct packed {
        logic        v, last;
        logic [1:0]  qw;                    // which quadword of the line
        logic        ken, wb;               // KEN# low and WB/WT# high, as they counted for this cycle
        logic [63:0] data;
        logic        early;                 // at any time: KEN# of the running read is known to be low
    } prsp_t;

    // Inquiry of another bus master, for one clock, and the answer in the same clock
    typedef struct packed {
        logic        v, inv;
        logic [26:0] a;                     // line
    } snoop_t;
    typedef struct packed {
        logic         hit, hitm;
        logic [255:0] line;                 // valid with hitm; it has left the caches
    } sreply_t;
endpackage
