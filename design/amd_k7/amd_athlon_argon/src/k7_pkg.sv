// Types and tables shared by the units of the Athlon Model 1 core.
package k7_pkg;

    // ---- MacroOps ----

    // Registers 0 to 7 are EAX to EDI, 8 and up belong to microcode
    typedef logic [4:0] reg_t;
    localparam reg_t R_AX = 5'd0, R_CX = 5'd1, R_DX = 5'd2, R_SP = 5'd4, R_BP = 5'd5;

    // Operations of the integer units. 0 to 15 follow the opcodes of the arithmetic and shift groups
    typedef enum logic [6:0] {
        I_ADD, I_OR, I_ADC, I_SBB, I_AND, I_SUB, I_XOR, I_CMP,
        I_ROL, I_ROR, I_RCL, I_RCR, I_SHL, I_SHR, I_NONE, I_SAR,
        I_MOV, I_INC, I_DEC, I_NOT, I_NEG, I_TEST, I_MOVZX, I_MOVSX,
        I_SIGN,                                 // CWD, CDQ
        I_BSWAP, I_BT, I_CMOV, I_SET, I_CLC, I_STC, I_CMC,
        I_JCC, I_JMP, I_JMPR,                   // JMPR: to the address in B
        I_LEA, I_PREF, I_WAIT,
        // Only from microcode. A multiplication is in place 0; MULR behind it receives the high half (cc = 1) or the low one
        I_MUL, I_IMUL, I_MULR,
        I_DIV, I_IDIV,                          // place 0; the remainder goes to MULR behind it. A low half, B divisor, C high half
        I_BTS, I_BTR, I_BTC, I_BTO,             // BTO: the operand of a bit string that has bit B
        I_BSF, I_BSR, I_SHLD, I_SHRD,           // count: C, or with `ssz` the constant
        I_DAA, I_DAS, I_AAA, I_AAS,
        I_SETZ, I_SEL, I_STEP,                  // Z = B is 0; C is 0 ? B : A; A + B * scale (constant)
        I_RDF, I_WRF, I_DFS,                    // B with the flags; flags from B; direction from B
        I_RSR, I_WSR,                           // special register `imm`
        I_TSTS, I_TSTA, I_TSTF, I_CTR,          // for the sequencer: condition of A - B, of A & B, of the flags; a number
        I_TRPS, I_TRPF,                         // exception `imm` if the condition of A - B, or of the flags, is true
        I_JCX, I_JCCR, I_JMPF,                  // branch if A is 0 (cc); conditional to B; to B, always a new fetch
        // Descriptors with low half A and high half B: limit, base. Checks of high half A, selector B and level C, by k7_prot.sv
        I_DLIM, I_DBASE, I_PROT
    } iop_t;
    function automatic logic is_long(iop_t o);  // two results on the buses of pipes 0 and 1
        return o inside {I_MUL, I_IMUL, I_DIV, I_IDIV};
    endfunction
    function automatic logic to_seq(iop_t o);
        return o inside {I_TSTS, I_TSTA, I_TSTF, I_CTR};
    endfunction

    // What stops an instruction. A MacroOp with one does nothing and traps when it retires
    typedef enum logic [4:0] {
        X_NONE, X_UD, X_NM, X_LONG,             // X_LONG: more than 15 bytes
        X_LIMIT, X_PAGE,                        // of the fetch
        X_DPAGE,                                // page fault of a load or store
        X_SYNC,                                 // no exception: a store changed code in flight (specification 9.5)
        X_GP, X_SS, X_DE, X_BR,                 // with error code 0
        X_AC,
        X_GPS, X_SSS, X_NPS, X_TS,              // #GP, #SS, #NP, #TS with the selector in R_ER
        // Events between two instructions (specification 8.14)
        X_NMI, X_INTR, X_SMI, X_INIT, X_STOP, X_SHUT, X_HALT, X_DB,
        X_GD,                                   // access to a debug register that DR7.GD protects
        X_MC                                    // machine check (specification 8.17)
    } exc_t;

    // Pins that act between instructions
    typedef struct packed {logic intr, nmi, smi, init, stpclk, a20m;} pins_t;
    // What the end of an instruction means for them: IRET; RF counts now; MOV SS, POP SS; STI; INT n and its like
    typedef struct packed {logic iret, rf, ss, sti, swint;} mark_t;

    // Flags, as masks
    typedef struct packed {logic o, s, z, a, p, c;} flags_t;

    // One of the sixteen lines of code that are in flight (specification 9.5)
    typedef logic [3:0] cl_t;

    // Floating-point operations. FC_MMX: `fop` is the byte after 0Fh; FC_NOW: the last byte
    typedef enum logic [1:0] {FC_X87, FC_MMX, FC_NOW} fcls_t;
    localparam logic [7:0] F_ADD = 8'd0, F_MUL = 8'd1, F_SUB = 8'd2, F_DIV = 8'd3, F_COM = 8'd4, F_UCOM = 8'd5,
        F_TST = 8'd6, F_ABS = 8'd7, F_CHS = 8'd8, F_LD = 8'd9, F_ILD = 8'd10, F_IST = 8'd11, F_MOV = 8'd12,
        F_XCH = 8'd13, F_FREE = 8'd14, F_INC = 8'd15, F_DEC = 8'd16, F_NOP = 8'd17, F_CONST = 8'd18,
        F_PREM = 8'd19, F_PREM1 = 8'd20, F_SQRT = 8'd21,
        F_ST = 8'd22,                           // single and double numbers to memory
        // Only from microcode. TMP: loaded bits as they are; LD80: significand A, sign and exponent B; ST80L, ST80H: the same parts to memory
        F_LD80 = 8'd23, F_ST80L = 8'd24, F_ST80H = 8'd25, F_RND = 8'd26, F_SCALE = 8'd27, F_STCW = 8'd28, F_STSW = 8'd29,
        F_TMP = 8'd30, F_XAM = 8'd31, F_LDCW = 8'd32, F_CLEX = 8'd33, F_INIT = 8'd34,
        F_NORM = 8'd35, F_FIX = 8'd36;          // of the unit itself: a loaded denormal number; a result below the range
    // Pipes that may take the operation
    localparam logic [2:0] P_ADD = 3'b001, P_MUL = 3'b010, P_ALU = 3'b011, P_ST = 3'b100, P_ANY = 3'b111;

    typedef struct packed {
        logic        v;                         // the place is used
        exc_t        exc;
        logic        nop;                       // no unit has to do anything
        logic        fp;                        // for the floating-point unit
        iop_t        op;
        logic [1:0]  sz;                        // 1, 2, 4 bytes
        logic        ssz;                       // MOVZX, MOVSX: the source has 1 or 2 bytes. RCL, RCR: not by 1
        logic        dv, av, bv;                // operands in registers
        reg_t        d, a, b;
        logic        dh, ah, bh;                // AH, CH, DH, BH
        logic        bi;                        // B is the constant
        logic        ma, mb;                    // the loaded value is A, or B
        logic [3:0]  cc;                        // condition; kind of a prefetch
        flags_t      fr, fw;                    // flags read and written
        // Memory
        logic        agu, ld, st, push, lock;   // push: the address is written to ESP
        logic        wchk;                      // a load that needs the right to write
        logic        io;                        // a port, not memory
        logic [2:0]  seg;                       // 6: none, no limit; 7: stack of an inner level. Both with the rights of the supervisor
        logic        basev, idxv;
        reg_t        base, idx;
        logic [1:0]  scale;
        logic        a32;
        logic [2:0]  msz;                       // logarithm of the number of bytes
        logic [31:0] disp, imm;
        // Floating point
        fcls_t       fc;
        logic [7:0]  fop;
        logic [2:0]  pipe;
        logic        fdv, fav, fbv;
        logic [3:0]  fd, fa, fb;                // 8 to 15: registers of microcode
        logic        fpush;
        logic [1:0]  fpop;
        logic        fsw;                       // writes C3 to C0
    } mop_t;

    // Three MacroOps, and what belongs to their instructions
    typedef struct packed {
        logic [2:0][31:0] eip;
        logic [2:0][3:0]  len;
        cl_t [2:0]        cl;
        logic [2:0]       taken;                // predicted taken
        logic [31:0]      target;               // of the last taken one; of one before it: the next place's EIP
        logic             vec;                  // vector path: place 0 has the operands for the microcode
        logic [8:0]       entry;
        logic [1:0]       rep;                  // 2: REPNE, 3: REP
        logic [7:0]       opc, modrm;
        logic             lock;
        logic [15:0]      imm2;                 // selector of a far pointer
        logic             redo;                 // fetch again, with new predecode bits
        logic [31:0]      redo_eip;
        cl_t              redo_cl;
        // Lines of microcode (specification 8.5)
        logic             ser;                  // any line: waits until the ICU is empty
        logic             atom;                 // retires as a whole
        logic             mid;                  // the instruction, or its element, does not end here
        logic             drain;                // it waits until all stores have left the processor (serializing instructions)
        logic             multi;                 // a fault: again, element by element
        logic             start;                // the start of a handler: no instruction
        mark_t            mark;
    } info_t;

    // Modes that the decoder depends on. They change only together with a flush
    typedef struct packed {
        logic d32, ss32;                        // CS.D, SS.B
        logic em, ts, mp, pe;                   // CR0
        logic stk32;                            // B of the segment 7
        logic vm, vme, pvi, ac;                 // EFLAGS.VM, CR4; ac: alignment is checked
        logic step;                             // one instruction at a time (specification 8.15)
        logic gd, de;                           // DR7, CR4
        logic [1:0] cpl, iopl;
    } mode_t;

    // ---- Fetch ----

    // Kind of a branch, at its last byte
    typedef enum logic [2:0] {B_NONE, B_JCC, B_JMP, B_CALL, B_RET, B_IND} bkind_t;

    typedef struct packed {
        exc_t             exc;                  // the byte at `last` could not be fetched
        cl_t              cl;                   // line of code it comes from
        logic [31:0]      eip;                  // of byte 0
        logic [3:0]       first, last;
        logic             taken;                // a branch that ends at `last` is predicted taken
        logic [31:0]      target;
        logic [15:0][7:0] b;
        logic [15:0]      s, e, f;              // start, end, functional
    } win_t;

    // One quadword with at most three instruction ends, in the buffers of ALIGN1
    typedef struct packed {
        exc_t             exc;                  // of the byte at `hi`
        cl_t              cl;
        logic [31:0]      eip;
        logic [2:0]       lo, hi;
        logic             taken;
        logic [31:0]      target;
        logic [7:0][7:0]  b;
        logic [7:0]       s, e, f;
    } quad_t;

    // An instruction that leaves ALIGN1
    typedef struct packed {
        logic             v;
        exc_t             exc;                  // the byte behind the last one could not be fetched
        cl_t              cl;                   // of its first byte
        logic             bad;                  // the predecode bits make no sense
        logic [31:0]      eip;
        logic [3:0]       len, npfx;
        logic             vec;
        logic             taken;
        logic [31:0]      target;
        logic [14:0][7:0] b;
    } insn_t;

    // The same after ALIGN2
    typedef struct packed {
        logic             v;
        exc_t             exc;
        cl_t              cl;
        logic             bad, vec;
        logic [31:0]      eip;
        logic [3:0]       len;
        logic             taken;
        logic [31:0]      target;
        logic             d32, a32, lock, segv;
        logic [2:0]       seg;
        logic [1:0]       rep;
        logic             two;
        logic [7:0]       op, m, sib;
        logic [31:0]      disp;
        logic [47:0]      imm;
        logic [2:0]       ilen;
    } dec_t;

    // ---- Integer core (specification 8) ----

`ifdef F_SMALL                                  // for proofs
    localparam int LINES = 3;
    localparam int REGS  = 3;
`else
    localparam int LINES = 24;                  // of the ICU
    localparam int REGS  = 24;                  // of the future and the architectural file
`endif

    // Names a MacroOp in flight, and its result
    typedef struct packed {logic [4:0] line; logic [1:0] place;} tag_t;

    // What comes back over a result bus. `own`: a loaded value that the MacroOp itself works on, not a register's
    typedef struct packed {
        logic        v, own;
        tag_t        tag;
        logic        dv;
        reg_t        d;
        logic [31:0] data;
        flags_t      fw, f;
    } res_t;

    // A register or flag group as the future file knows it: the value, or who will make it
    typedef struct packed {logic pend; tag_t tag; logic [31:0] val;} src_t;
    typedef struct packed {logic [2:0] pend; tag_t [2:0] tag; flags_t val;} fsrc_t;

    // Remove everything younger than `tag`, or everything
    typedef struct packed {logic v, all; tag_t tag; logic [4:0] head;} kill_t;

    // One entry of an integer queue. Operands: 0 is A, or B with a memory operand; 1 is B, or the index;
    // 2 the base, ESP of a PUSH, or the old register of a multiplication; 3 the loaded value
    typedef struct packed {
        tag_t             tag;
        logic             x, a, s;              // has arithmetic, an address, store data
        logic [3:0]       nx, na;               // operands that these need
        logic [2:0]       nf;                   // flag groups: C, SZAP, O
        iop_t             op;
        logic [1:0]       sz;
        logic             ssz, ah, bh, dh, bi, ma, mb, agu, push, st, ld, wchk, io;
        logic [3:0]       cc;
        flags_t           fw;
        logic             dv;
        reg_t             d;
        logic [2:0]       seg, msz;
        logic [1:0]       scale;
        logic             basev, idxv, a32;
        logic [31:0]      disp, imm;
        logic             dv2, hi2;             // the second result of a multiplication
        reg_t             d2;
        flags_t           fw2;
        src_t [2:0]       r;
        fsrc_t            f;
    } ent_t;

    // An operation on its way to the IEU or the multiplier
    typedef struct packed {
        tag_t        tag;
        iop_t        op;
        logic [1:0]  sz;
        logic        ssz, ah, bh, dh, st;
        logic [3:0]  cc;
        flags_t      fw, f;
        logic        dv;
        reg_t        d;
        logic [31:0] a, b, old, old2;           // old: the register whose other bits stay
        logic        dv2, hi2;
        reg_t        d2;
        flags_t      fw2;
        logic [31:0] imm;                       // branch distance
    } xop_t;

    // An address computation
    typedef struct packed {
        tag_t        tag;
        logic        lea, pref, rd, wr, io;     // rd, wr: needs the right to
        reg_t        d;
        logic [2:0]  seg;
        logic [1:0]  scale;
        logic        a32;
        logic [2:0]  msz;
        logic [31:0] base, idx, disp;
    } aop_t;

    // An access, for the breakpoints
    typedef struct packed {logic v, rd, wr, io; logic [2:0] seg, msz; logic [31:0] lin;} dacc_t;

    // What a branch was predicted to do
    typedef struct packed {logic [31:0] next; logic taken; logic [31:0] target;} pred_t;

    // To the load/store unit: a place in LS1, in program order
    typedef struct packed {
        logic       v, ld, st, pref, lock, own, io;
        logic       wr, sup;                    // needs the right to write; has the rights of the supervisor
        logic       nt;                         // MOVNTQ
        logic       hb;                         // store data from AH, BH, CH or DH
        tag_t       tag;
        reg_t       d;
        logic [2:0] msz;
        logic [3:0] kind;                       // of a prefetch
    } lsd_t;
    typedef struct packed {logic v; tag_t tag; logic [31:0] lin;} lsa_t;    // an address
    typedef struct packed {logic v; tag_t tag; logic [31:0] data;} lss_t;   // store data

    typedef struct packed {logic v; tag_t tag; exc_t exc;} flt_t;           // this MacroOp cannot complete

    // ---- Microcode (specification 8.5). ucode/uasm.py reads these definitions ----

    localparam reg_t R_T0 = 5'd8, R_ER = 5'd21, R_EF = 5'd22, R_DF = 5'd23;       // R_ER: T13, the selector of an error code
    // Special registers. Of ES, CS, SS, DS, FS, GS, LDTR (6) and TR (7): base, limit, attributes, selector; SEG: all of them, from HLO, HSEL
    // and the high half of a descriptor that is written; RSEG: from a selector as in real or V86 mode; UNU: a selector, not usable.
    // STK: segment 7 of the addresses, in the same way; SSTK: SS gets that one. DROP: ES, DS, FS, GS as after a return to an outer level.
    // INIT: reset values of most. TASK: a new task, bit T; the local breakpoints go
    // SMM: bit 0 the mode, with its environment; 1 back to Halt, 2 repeat (k7_smm.sv). IOT: a port is used. LD: the descriptor of LDTR, MATTR and MLIM:
    // attributes and limits, as the state map has them. TSC: bits 63:32 are those of the last read of 31:0. MSRA: number of a model-specific register;
    // reads: bit 0 it can not be read, 1 the data can not be written, 2 the caches are not empty yet. MSRL, MSRH: its value; MSRW: bit 1 write it, 2 empty
    // the caches, 3 without writing anything back (k7_msr.sv)
    typedef logic [6:0] sr_t;
    localparam sr_t S_BASE = 7'd0, S_LIM = 7'd8, S_ATTR = 7'd16, S_SEL = 7'd24, S_SEG = 7'd32, S_RSEG = 7'd40, S_CR0 = 7'd48, S_CR2 = 7'd50,
        S_CR3 = 7'd51, S_CR4 = 7'd52, S_INVLPG = 7'd53, S_STK = 7'd54, S_CPL = 7'd55, S_GDTB = 7'd56, S_GDTL = 7'd57, S_IDTB = 7'd58, S_IDTL = 7'd59,
        S_HLO = 7'd60, S_HSEL = 7'd61, S_SSTK = 7'd62, S_PDPT = 7'd63, S_DR0 = 7'd64, S_EFER = 7'd72, S_STARL = 7'd73, S_STARH = 7'd74,
        S_SYSCS = 7'd75, S_SYSESP = 7'd76, S_SYSEIP = 7'd77, S_DROP = 7'd78, S_UNU = 7'd80,
        S_INIT = 7'd88, S_TASK = 7'd89, S_SMM = 7'd90, S_SMBASE = 7'd91, S_SMST = 7'd92, S_IOD = 7'd93, S_IOEIP = 7'd94, S_IOCX = 7'd95,
        S_IOT = 7'd96, S_IODI = 7'd104, S_IOSI = 7'd105, S_LDLO = 7'd106, S_LDHI = 7'd107,
        S_TSCL = 7'd49, S_TSCH = 7'd79, S_MSRA = 7'd108, S_MSRL = 7'd109, S_MSRH = 7'd110, S_MSRW = 7'd111, S_MATTR = 7'd112, S_MLIM = 7'd120;
    // Checks of k7_prot.sv
    localparam logic [4:0] G_DATA = 5'd0, G_STACK = 5'd1, G_JCODE = 5'd2, G_GCODE = 5'd3, G_JGCODE = 5'd4, G_RCODE = 5'd5, G_TCODE = 5'd6,
        G_VCODE = 5'd7, G_GATE = 5'd8, G_IGATE = 5'd9, G_TSS = 5'd10, G_TSSG = 5'd11, G_TSSB = 5'd12, G_LDT = 5'd13, G_LAR = 5'd16, G_LSL = 5'd17,
        G_VERR = 5'd18, G_VERW = 5'd19;
    // Registers in a template: 0 to 23, or from the instruction: REG and RM of mod r/m, register in the opcode; AH
    typedef logic [5:0] ureg_t;
    localparam ureg_t U_REG = 6'd32, U_RM = 6'd33, U_OPR = 6'd34, U_AH = 6'd38,
        U_CRN = 6'd39, U_NONE = 6'd63;
    // Sizes: of the operand, the same if it is not a byte, 1, 2, 4 bytes, of an address, of the stack pointer, of that of segment 7
    typedef enum logic [2:0] {Z_O, Z_V, Z_B, Z_W, Z_D, Z_A, Z_S, Z_K} usz_t;
    // Constants: 0; immediate with its sign, 16 or 8 bits of it without; nesting level; selector; EIP behind the instruction; vector;
    // of the word; of the template; bytes of the operand, negative; their logarithm; that of the template times
    // the bytes of the operand; the segment register that the instruction loads, or the segment of its operand, plus that of the template; an
    // error code or its bit EXT; flags that POPF (0) or IRET (1) may change, or the others (+ 2); a mask of the operand's ports;
    // RF in the flags that an exception or event saves
    typedef enum logic [4:0] {C_NONE, C_IMM, C_IMZ, C_IMB, C_LVL, C_IMM2, C_NEXT, C_VEC, C_K, C_K8, C_PS, C_MS, C_LOG, C_KS, C_SRX,
                              C_SRM, C_CRN, C_DRN, C_ERR, C_EFM, C_IOM, C_RFM} ucon_t;
    typedef enum logic [1:0] {M_NONE, M_OP, M_EXP, M_IO} umem_t;            // no memory; the instruction's operand; as written; port
    typedef enum logic [1:0] {Y_LIT, Y_REP, Y_OPC} ucc_t;                   // as written; ends REPE or REPNE; of the opcode
    typedef struct packed {
        logic       v;
        iop_t       op;
        usz_t       sz;
        logic       ssz;
        ureg_t      d, a, b, c;                 // c: in place of the base
        ucon_t      kb;                         // B is this constant
        logic       ma, mb;
        logic [3:0] cc;
        ucc_t       ccs;
        logic [2:0] fr, fw;                     // flag groups: O, SZAP, C
        umem_t      mem;
        logic       ld, st, push, lock, wchk;
        logic [3:0] seg;                        // 8: DS, or the prefix
        ureg_t      idx;
        logic [2:0] scale;                      // 4: size of the operand
        usz_t       asz, msz;
        ucon_t      kd;                         // displacement
        logic [7:0] k8;
        exc_t       exc;
    } uop_t;
    // Go on; if a mode is set; if a test is true; load the counter, or if it is 0; count, and go back unless it was the last; end;
    // subroutine; its end; the number is the EIP that belongs to exceptions from now on (specification 8.11)
    typedef enum logic [3:0] {Q_NEXT, Q_MODE, Q_TEST, Q_COUNT, Q_LOOP, Q_END, Q_CALL, Q_RET, Q_MOVE} useq_t;
    // N_THREE: the counter is above 2. PROT: protected mode without V86; SS: the instruction loads SS; ERR, SEL: the exception has an error
    // code, it is a selector; IFOK: IOPL allows CLI; IOK: and ports; VIF: CLI changes VIF; V3: V86 mode with IOPL below 3; HX: an exception
    // is delivered; MOVED: after Q_MOVE; DR45: DR4 or DR5, and they do not exist; GD: debug registers are protected
    typedef enum logic [4:0] {N_D32, N_A32, N_S32, N_PE, N_BYTE, N_SLOW, N_THREE, N_PROT, N_VM, N_SS, N_ERR, N_SEL, N_IFOK, N_IOK, N_VIF,
                              N_V3, N_CPL0, N_HX, N_MOVED, N_DR45, N_GD} umode_t;
    typedef struct packed {
        logic        ser, after, drain, done, multi; // wait for an empty ICU: this line, the next one; drain: also for all stores.
                                                // done: a restart may begin here
        logic        o16, o32;                  // operand size from the next line on
        logic        tss;                       // from here on bad selectors are #TS
        logic        halt;
        useq_t       q;
        umode_t      n;
        logic        not_;
        logic [1:0]  dec;                       // of the counter
        logic [10:0] next, alt;
        logic [31:0] k;
    } uctl_t;
    typedef struct packed {uctl_t c; uop_t [2:0] u;} uword_t;

    function automatic logic [31:0] desc_limit(logic [31:0] hi, lo);
        return hi[23] ? {hi[19:16], lo[15:0], 12'hfff} : {12'd0, hi[19:16], lo[15:0]};
    endfunction
    function automatic logic [31:0] desc_base(logic [31:0] hi, lo);
        return {hi[31:24], hi[7:0], lo[31:16]};
    endfunction

    // What is not renamed (specification 8.6)
    typedef struct packed {
        logic [7:0][31:0] base, limit;          // by segment; 6: LDTR, 7: TR
        logic [7:0][15:0] attr;                 // bits 8 to 23 of a descriptor
        logic [7:0][15:0] sel;
        logic [31:0]      stk_base, stk_limit, hlo;
        logic [15:0]      stk_attr, stk_sel, hsel;
        logic [1:0]       cpl;
        logic [31:0]      cr0, cr2, cr3, cr4, gdt_base, idt_base, sysesp, syseip;
        logic [63:0]      star;
        logic [15:0]      syscs;
        logic             sce;                  // bit 0 of EFER
        logic [3:0][35:12] pdpte;
        logic [3:0]       pdpte_v;
        logic [3:0][1:0]  pdpte_t;
        logic [15:0]      gdt_limit, idt_limit;
        logic [7:0][31:0] dr;
    } sreg_t;
    function automatic sreg_t sreg_reset();
        sreg_t s;
        s = '0;
        for (int i = 0; i < 8; i++) begin s.limit[i] = 32'h0000_ffff; s.attr[i] = 16'h0093; end
        s.base[1]   = 32'hffff_0000; s.sel[1] = 16'hf000;
        s.attr[6]   = 16'h0082; s.attr[7] = 16'h008b;
        s.cr0       = 32'h6000_0010;
        s.gdt_limit = 16'hffff; s.idt_limit = 16'hffff;
        s.dr[6]     = 32'hffff_0ff0; s.dr[7] = 32'h0000_0400;
        return s;
    endfunction
    localparam logic [31:0] SIGNATURE = 32'h0000_0612;              // family 6, model 1. ASSUMPTION A9: stepping 2
    function automatic logic [REGS-1:0][31:0] regs_reset();
        logic [REGS-1:0][31:0] r;
        for (int i = 0; i < REGS; i++) r[i] = i == 32'(R_EF) ? 32'd2 : i == 32'(R_DX) ? SIGNATURE : i == 32'(R_DF) ? 32'd1 : 32'd0;
        return r;
    endfunction

    // ---- Errors and events that are counted (specification 8.17) ----
    typedef struct packed {logic l2_one, l2_two, bus_one, bus_two, bus_data;} err_t;       // one wrong bit, two; ReadDataError
    typedef struct packed {logic lost, ser, icu, sched, ls, quiet;} stall_t;               // why a line is not dispatched
    typedef struct packed {
        logic       seg_v;                      // a segment register is loaded
        logic [2:0] seg;
        logic       smc, redo, sync, exc, taken_intr, masked, intr, no_win, no_line, run, ecc_l2, ecc_sys;
        logic [1:0] ret_n;
        logic [2:0] ops, br, taken, wrong;      // by place in the line that retires
        stall_t     stall;
        logic [3:0] bp;
    } pm_core_t;

    // ---- Bus (specification 5) ----
    typedef logic [14:2] xfer_t;                // one transfer on SADDIN or SADDOUT, active high
    typedef logic [34:3] bpa_t;                 // address on the pins
    typedef enum logic [4:0] {
        BC_NOP = 5'h00, BC_RESP = 5'h01, BC_NZNOP = 5'h02, BC_VICTIM = 5'h04, BC_RDBYTES = 5'h08, BC_RDLWS = 5'h09, BC_RDQWS = 5'h0a,
        BC_WRBYTES = 5'h0c, BC_WRLWS = 5'h0d, BC_WRQWS = 5'h0e, BC_RDBLK = 5'h10, BC_RDMOD = 5'h11, BC_RDI = 5'h12, BC_DIRTY = 5'h1d
    } bcmd_t;
    // Four transfers of a command (EV6 table 4-10). M1 is added on the pins
    function automatic xfer_t [3:0] packet(bcmd_t c, bpa_t a, logic [7:0] mask, logic [2:0] id);
        packet[0] = {1'b0, c, a[34:28]};
        packet[1] = {a[27:22], a[12:6]};
        packet[2] = {1'b0, mask, 1'b0, id};
        packet[3] = {1'b1, a[21:13], a[5:3]};
    endfunction
    // Answer to a probe
    typedef struct packed {
        logic       miss;
        logic [1:0] status;
        logic       dm, vs;
        logic [2:0] vdb;
        logic       ms;
        logic [2:0] maf;
    } resp_t;

    typedef struct packed {logic v; tag_t tag; logic [63:0] data;} lsf_t;   // the same from the floating-point unit

    // ---- Floating-point unit (specification 13) ----

    // Kinds of numbers. DEN: normalized, but a denormal operand. BAD: unsupported. RAW: 64 bits at the top of `m`
    typedef enum logic [2:0] {K_ZERO, K_NUM, K_DEN, K_INF, K_NAN, K_BAD, K_RAW} fkind_t;
    typedef struct packed {fkind_t k; logic s; logic [17:0] e; logic [67:0] m;} freg_t;
    localparam logic [17:0] FBIAS = 18'd131071, FEMIN = 18'd114689, FEMAX = 18'd147454, FWRAP = 18'd24576;    // range of 80 bits; 3 * 2^13
    localparam freg_t FINDEF = '{k: K_NAN, s: 1'b1, e: '1, m: {2'b11, 66'd0}};
    localparam int FREGS = 3 * LINES + 16;      // 88
    typedef logic [6:0] preg_t;
    typedef struct packed {logic ind; preg_t p;} fname_t;       // a register, or the indefinite NaN in place of an empty one

    typedef struct packed {logic zero, den, inf, nan, snan, bad, s; logic [17:0] e; logic [67:0] m;} fnum_t;
    function automatic fnum_t fnum(freg_t r);
        fnum_t n;
        n = '{zero: r.k == K_ZERO, den: r.k == K_DEN || (r.k == K_NUM && r.e < FEMIN), inf: r.k == K_INF, nan: r.k == K_NAN, snan: 1'b0,
              bad: r.k == K_BAD, s: r.s, e: r.e, m: r.m};
        if (r.k == K_RAW) begin
            n.s = 1'b1; n.bad = !r.m[67]; n.inf = r.m[67] && r.m[66:4] == '0; n.nan = r.m[67] && !n.inf;
        end
        n.snan = n.nan && !r.m[66];
        return n;
    endfunction
    function automatic freg_t fquiet(fnum_t n);
        return '{k: K_NAN, s: n.s, e: '1, m: {n.m[67], 1'b1, n.m[65:0]}};
    endfunction
    function automatic freg_t finf(logic s);
        return '{k: K_INF, s: s, e: '1, m: {1'b1, 67'd0}};
    endfunction
    function automatic freg_t fzero(logic s);
        return '{k: K_ZERO, s: s, e: '0, m: '0};
    endfunction
    // The NaN with the greater fraction. A signaling one gives way to a quiet one
    function automatic freg_t nan_of(fnum_t a, fnum_t b, logic au, logic bu);
        logic pick;
        pick = !(au && a.nan) || (bu && b.nan && (a.snan != b.snan ? a.snan : a.m[65:4] != b.m[65:4] ? b.m[65:4] > a.m[65:4] : a.s));
        return fquiet(pick ? b : a);
    endfunction

    // Control word: bit 12, which does nothing; rounding (near, down, up, zero), precision, masks P U O Z D I
    typedef struct packed {logic x; logic [1:0] rc, pc; logic [5:0] m;} fcw_t;
    // What an operation does to the status word when it retires. f: SF P U O Z D I; cc: C3, C2, C0
    typedef struct packed {
        logic       drop;                       // registers and stack stay as they are
        logic       fix, fix64;                 // the register holds an unrounded number below the range; 64 bits whatever PC says
        logic       stop;                       // start again behind the instruction
        logic       nost;                       // nothing is stored
        logic [6:0] f;
        logic       c1_we, c1;
        logic [2:0] ccm, cc;
    } fst_t;
    // From renaming to the scheduler. ma, mb: the loaded operand, which is in the register `d` first
    typedef struct packed {
        logic       v;
        tag_t       tag;
        logic [7:0] fop;
        logic [2:0] pipe;
        logic       st, pop;
        logic [2:0] msz, k;
        logic       av, bv, ma, mb, su, so, dv;
        preg_t      d;
        fname_t     a, b;
    } fop_t;
    // From the scheduler to FREG. now: the loaded operand comes from this port in the next clock. own: normalize it
    typedef struct packed {logic v, own, now, port_; fop_t o;} fpick_t;
    // An operation in FEXE1
    typedef struct packed {
        tag_t       tag;
        logic       own;                        // of the unit itself, for a register only
        logic [7:0] fop;
        logic       st, pop;
        logic [2:0] msz, k;                     // k: number of the constant
        logic       au, bu, su, so;             // operands used; stack: a register is empty; no room
        logic       dv;
        preg_t      d;
        freg_t      a, b;
    } fx_t;
    // What leaves a pipe in the last clock
    typedef struct packed {logic v, own, dv; tag_t tag; preg_t d; freg_t r; fst_t s;} fout_t;
    typedef struct packed {logic v; tag_t tag; logic stop, nost;} fdone_t;              // to the ICU

    // Rounding. `u` is normalized, with one more bit and whether there was something below. p: 24, 53, 64, 68 bits
    typedef struct packed {logic s; logic [17:0] e; logic [67:0] m; logic g, t;} fraw_t;
    typedef struct packed {logic up, pe; logic [67:0] m; logic c;} fcut_t;              // c: the sum is 2.0, `m` is 1.0
    function automatic logic [6:0] fbits(logic [1:0] p);
        return p == 2'd0 ? 7'd24 : p == 2'd1 ? 7'd53 : p == 2'd2 ? 7'd64 : 7'd68;
    endfunction
    function automatic logic [1:0] fprec(logic [1:0] pc);       // ASSUMPTION A125
        return pc == 2'd0 ? 2'd0 : pc == 2'd2 ? 2'd1 : 2'd2;
    endfunction
    function automatic fcut_t fcut(logic s, logic [67:0] m, logic g, t, logic [1:0] p, rc);
        fcut_t       r;
        logic [68:0] keep, one, x, sum;
        logic        half, rest, last;
        keep = ~({69{1'b1}} >> fbits(p));
        one  = 69'd1 << (7'd69 - fbits(p));
        x    = {m, g};
        half = |(x & (one >> 1));
        rest = |(x & ~keep & ~(one >> 1)) || t;
        last = |(x & one);
        r.pe = half || rest;
        unique case (rc)
            2'd0: r.up = half && (rest || last);
            2'd1: r.up = s && r.pe;
            2'd2: r.up = !s && r.pe;
            2'd3: r.up = 1'b0;
        endcase
        sum  = (x & keep) + (r.up ? one : 69'd0);
        r.c  = r.up && sum == '0;
        r.m  = r.c ? {1'b1, 67'd0} : sum[68:1];
        return r;
    endfunction
    // The same, and the range of the 80-bit format. `grid`: a number below it has no bits that do not fit there
    typedef struct packed {freg_t r; logic pe, up, oe, ue, fix;} fres_t;
    // `c`: the rounded significand of `u`
    function automatic fres_t frange(fraw_t u, fcut_t c, logic [1:0] p, rc, logic om, um, grid);
        fres_t       o;
        logic signed [18:0] e;                  // FSCALE goes far beyond the range: callers limit it
        logic        tiny;
        e = signed'({1'b0, u.e}) + 19'(c.c);
        tiny = e < signed'({1'b0, FEMIN});
        o = '{r: '{k: K_NUM, s: u.s, e: e[17:0], m: c.m}, pe: c.pe, up: c.up, oe: 1'b0, ue: 1'b0, fix: 1'b0};
        if (e > signed'({1'b0, FEMAX})) begin
            o.oe = 1'b1;
            if (om) begin
                o.pe = 1'b1;
                o.up = rc == 2'd0 || (rc == 2'd1 && u.s) || (rc == 2'd2 && !u.s);
                o.r  = o.up ? finf(u.s) : '{k: K_NUM, s: u.s, e: FEMAX, m: ~({68{1'b1}} >> fbits(p))};
            end else begin
                o.r.e = 18'(e - signed'({1'b0, FWRAP}));
                if (e > signed'({1'b0, FEMAX}) + signed'({1'b0, FWRAP})) begin o.r = finf(u.s); o.pe = 1'b1; o.up = 1'b1; end
            end
        end else if (tiny && !um) begin
            o.ue  = 1'b1;
            o.r.e = 18'(e + signed'({1'b0, FWRAP}));
            if (e + signed'({1'b0, FWRAP}) < signed'({1'b0, FEMIN})) begin o.r = fzero(u.s); o.pe = 1'b1; o.up = 1'b0; end
        end else if (tiny && !(grid && !c.pe)) begin
            // FSTORE finishes it from here: all bits, the lowest one also stands for the rest
            o = '{r: '{k: K_NUM, s: u.s, e: u.e, m: {u.m[67:1], u.m[0] || u.g || u.t}}, pe: 1'b0, up: 1'b0, oe: 1'b0, ue: 1'b0, fix: 1'b1};
        end
        return o;
    endfunction
    function automatic fres_t fround(fraw_t u, logic [1:0] p, rc, logic om, um, grid);
        return frange(u, fcut(u.s, u.m, u.g, u.t, p, rc), p, rc, om, um, grid);
    endfunction
    function automatic logic [6:0] fzeros(logic [68:0] v);      // in front of the highest one; 69 if there is none
        logic [6:0] n;
        n = 7'd69;
        for (int i = 0; i < 69; i++) if (v[i]) n = 7'(68 - i);
        return n;
    endfunction
    // Status of an operation that has rounded: `bar` if nothing may be stored then
    function automatic fst_t fst_of(fres_t r, logic [5:0] m, logic de);
        fst_t s;
        s = '0;
        s.f = {1'b0, r.pe, r.ue, r.oe, 1'b0, de, 1'b0};
        s.c1_we = 1'b1; s.c1 = r.up; s.fix = r.fix;
        s.stop = r.fix || (s.f[5:0] & ~m) != '0;
        return s;
    endfunction
    // Status of an operation that ends before it computes
    function automatic fst_t fst_pre(logic sf, c1, ze, de, ie, logic [5:0] m);
        fst_t s;
        s = '0;
        s.f = {sf, 3'd0, ze, de, ie};
        s.c1_we = 1'b1; s.c1 = c1;
        s.stop = (s.f[5:0] & ~m) != '0;
        s.drop = s.stop;
        return s;
    endfunction

    // Clocks; 0: the unit tells when it is done
    function automatic logic [2:0] fclocks(logic [7:0] fop, logic pop);
        return fop inside {F_DIV, F_SQRT, F_PREM, F_PREM1} ? 3'd0 :
               fop inside {F_ADD, F_SUB, F_MUL, F_ILD, F_IST, F_CONST, [F_LD80:F_SCALE], F_STCW, F_STSW, F_NORM, F_FIX} || (fop == F_ST && pop) ? 3'd4 : 3'd2;
    endfunction
    // A loaded number in the format of memory, not an integer or bits
    function automatic logic ffloat(logic [7:0] fop);
        return fop <= F_LD;
    endfunction
    // Single and double numbers become internal ones. den: this one has to be normalized first
    typedef struct packed {logic den; freg_t r;} fconv_t;
    function automatic fconv_t fconv(logic [63:0] d, logic dbl);
        fconv_t c;
        logic   top, none, s;
        logic [51:0] f;
        s    = dbl ? d[63] : d[31];
        f    = dbl ? d[51:0] : {d[22:0], 29'd0};
        top  = dbl ? &d[62:52] : &d[30:23];
        none = dbl ? d[62:52] == '0 : d[30:23] == '0;
        c.den = none && f != '0;
        c.r   = '{k: K_NUM, s: s, e: dbl ? 18'(d[62:52]) + 18'd130048 : 18'(d[30:23]) + 18'd130944, m: {1'b1, f, 15'd0}};
        if (none) c.r = fzero(s);
        if (top)  c.r = f == '0 ? finf(s) : '{k: K_NAN, s: s, e: '1, m: {1'b1, f, 15'd0}};
        return c;
    endfunction

    // Stack: what one MacroOp does to the top and to the empty bits. Registers 8 to 15 belong to microcode
    typedef struct packed {
        logic       v, dv, av, bv, push;
        logic [1:0] pop;
        logic [3:0] d, a, b;
        logic [7:0] fop;
    } fstk_t;
    typedef struct packed {logic [2:0] top; logic [7:0] emp;} fst_top_t;
    typedef struct packed {fst_top_t t; logic [3:0] d, a, b; logic su, so;} fstep_t;
    function automatic logic [3:0] fphys(logic [3:0] r, logic [2:0] top);
        return r[3] ? r : {1'b0, r[2:0] + top};
    endfunction
    function automatic fstep_t fstep(fstk_t m, fst_top_t t);
        fstep_t     r;
        logic [2:0] n;
        r.t = t;
        n   = t.top - 3'(m.push);
        r.a = fphys(m.a, t.top);
        r.b = fphys(m.b, t.top);
        r.d = m.push && !m.d[3] ? {1'b0, n} : fphys(m.d, t.top);
        r.su = (m.av && !r.a[3] && t.emp[r.a[2:0]]) || (m.bv && !r.b[3] && t.emp[r.b[2:0]]);
        r.so = m.push && !t.emp[n];
        if (m.v) begin
            if (m.fop == F_XCH) r.t.emp[r.a[2:0]] = 1'b0;
            if (m.fop == F_XCH) r.t.emp[r.b[2:0]] = 1'b0;
            if (m.dv && !r.d[3]) r.t.emp[r.d[2:0]] = 1'b0;
            if (m.fop == F_FREE) r.t.emp[r.d[2:0]] = 1'b1;
            if (m.pop != 2'd0) r.t.emp[n] = 1'b1;
            if (m.pop[1]) r.t.emp[n + 3'd1] = 1'b1;
            r.t.top = n + 3'(m.pop) + 3'(m.fop == F_INC) - 3'(m.fop == F_DEC);
            if (m.fop == F_INIT) r.t = '{top: 3'd0, emp: '1};
        end
        return r;
    endfunction

    // ---- Load/store unit and caches (specification 9) ----

    typedef logic [35:12] page_t;               // physical
    typedef logic [35:6]  pline_t;
    typedef struct packed {logic [1:0] want; logic [2:0] next; pline_t line;} probe_t;      // specification 5.2
    typedef enum logic [2:0] {L_I, L_S, L_E, L_O, L_M} moesi_t;
    // Events of the memory side: load/store unit, miss unit, fetch, L2. tlb2, walk: found in the second TLB, or only by the walker
    typedef struct packed {logic [1:0] use_, split; logic tlb2, walk;} pm_ls_t;
    typedef struct packed {logic [1:0] miss; logic out, snoop; moesi_t st;} pm_ms_t;
    typedef struct packed {logic use_, miss, tlb2, walk;} pm_ft_t;
    typedef struct packed {
        logic   d_l2, d_sys, i_l2, i_sys;       // a line arrives in the D- or I-cache, from here or from the system
        moesi_t st;
        logic   tag_r, tag_w, rd_code, rd_load, rd_store, wr_sys, wr_dc, wait_, snoop;
    } pm_l2_t;
    typedef struct packed {pm_ls_t ls; pm_ms_t ms; pm_ft_t ft; pm_l2_t l2; logic dram;} pm_mem_t;
    typedef enum logic [2:0] {L_FILL, L_CAST, L_SHARE, L_UP, L_OUT} lop_t;  // what is done with a whole line; L_OUT: any line of the set leaves
    typedef enum logic [1:0] {K_LOAD, K_PROBE, K_WRITE, K_WALK} acc_t;      // an access through a port
    // Read; read to write; right to write; read of code; read that shares; read past the caches; remove from the L2
    typedef enum logic [2:0] {C_RD, C_RDM, C_UP, C_RDI, C_RDS, C_RDN, C_FLUSH} cmd_t;

    // Memory types (specification 9.6). CD: uncached, but the caches may have it. rd, wr: memory, not a device
    typedef enum logic [2:0] {T_UC, T_WC, T_CD, T_WT = 3'd4, T_WP, T_WB} mtype_t;
    typedef struct packed {mtype_t t; logic rd, wr;} mem_t;
    function automatic logic cached(mem_t m);
        return m.t inside {T_WT, T_WP, T_WB};
    endfunction

    // Parts of a line on their way to or from the system: eight, four or single bytes (OPT table 10)
    typedef enum logic [1:0] {P_BYTES, P_LWS, P_QWS} pcmd_t;
    typedef struct packed {
        pcmd_t       cmd;
        logic [35:3] a;                         // quadword of P_BYTES; bits 4:3 count for it only, bit 5 not for P_QWS
        logic [7:0]  mask;                      // of bytes, doublewords of half a line, quadwords
        logic        io;                        // for a device
    } part_t;
    // Some bytes of one quadword
    function automatic part_t part_of(logic [35:3] a, logic [7:0] be, logic io);
        part_t p;
        p = '{cmd: P_BYTES, a: a, mask: be, io: io};
        if (be == 8'hff) p = '{cmd: P_QWS, a: {a[35:6], 3'd0}, mask: 8'd1 << a[5:3], io: io};
        else if (be inside {8'h0f, 8'hf0}) p = '{cmd: P_LWS, a: {a[35:5], 2'd0}, mask: 8'd1 << {a[4:3], be[7]}, io: io};
        return p;
    endfunction
    // Stores in the write buffers: each by itself, combined in any order, combined upwards within a quadword
    typedef enum logic [1:0] {B_ONE, B_WC, B_WT} comb_t;

    // What waits in LS1, on its way to LS2
    typedef struct packed {
        tag_t        tag;
        logic        ld, st, pref, own, hb, nt, io;
        logic        lock;                      // a store: the last one of the instruction
        logic        pw;                        // PREFETCHW
        logic        wr, sup;
        reg_t        d;
        logic [2:0]  msz;
        logic [31:0] lin;
        logic        sdv;
        logic [63:0] sd;
    } lsq_t;

    // Why an access tries again: line missing, no miss buffer, data of a store, a store to be written, translation, the unit
    // for uncached accesses, write buffers
    typedef enum logic [2:0] {W_NONE, W_MAB, W_ANY, W_DATA, W_WRITE, W_TLB, W_UNC, W_BUF} wait_t;

    // An entry of LS2 as it goes to a port, and what comes out
    typedef struct packed {
        tag_t        tag;
        logic        own;
        reg_t        d;
        logic [2:0]  msz;
        logic [31:0] lin;
        logic        load, st, pref, pw, senior, io, wr, sup;
        logic        pv;                        // `page` is valid, for both parts
        page_t [1:0] page;
        mem_t [1:0]  mem;                       // their types; of MOVNTQ: WC
        logic        nt;
        logic        bad;                       // page fault
        logic        half;                      // the first part is written already
        logic        lock, turn;                // turn: a locked load may begin
        logic [63:0] sd;
    } try_t;
    typedef struct packed {
        logic [4:0]  i;
        wait_t       w;
        logic [4:0]  on;
        logic        part;
        logic        sync, loaded, probed;
    } result_t;

    // One of the two ports of the D-cache in $
    typedef struct packed {
        logic        v, rd, wr, or_;            // or_: write the old value with the bits of `d` set
        logic        after;                     // writes only if port 0 does
        logic        thru;                      // WT: changes a line in any state, and leaves the state
        logic [8:0]  set;
        page_t       page;
        logic [2:0]  bank;
        logic [7:0]  be;
        logic [63:0] d;
    } dport_t;
    typedef struct packed {
        logic         v;
        lop_t         op;
        logic [8:0]   set;
        page_t        page;
        moesi_t       st;
        logic [511:0] d;
    } dline_t;

    // The modes of translation
    typedef struct packed {
        logic             pg, wp, pse, pae, pge, user;
        logic             a20;                  // bit 20 of physical addresses is 0
        logic [31:5]      cr3;
        logic [3:0][35:12] pdpte;
        logic [3:0]       pdpte_v;
        logic [1:0]       cr3_t;                // PCD, PWT
        logic [3:0][1:0]  pdpte_t;
    } pmode_t;
    function automatic pmode_t paging(sreg_t s, logic a20);
        return '{pg: s.cr0[31], wp: s.cr0[16], pse: s.cr4[4], pae: s.cr4[5], pge: s.cr4[7], user: s.cpl == 2'd3, cr3: s.cr3[31:5],
                 a20: a20, pdpte: s.pdpte, pdpte_v: s.pdpte_v, cr3_t: s.cr3[4:3], pdpte_t: s.pdpte_t};
    endfunction
    // The four entries of the first level, read for a write of CR0, CR3 or CR4
    typedef struct packed {logic busy, bad; logic [3:0][35:12] page; logic [3:0] v; logic [3:0][1:0] t;} pdpt_t;
    typedef struct packed {
        page_t page;                            // of the 4 KB that were asked for
        logic  u, w, d, g, big;
        logic  piece;                           // 4 KB of a large page
        mem_t  mem;
    } trans_t;
    typedef struct packed {logic [31:0] cr2; logic [3:0] code;} pf_t;       // RSVD, U, W, P

    // The quadword address and the bytes of both parts of an access
    function automatic logic [15:0] bytes_of(logic [2:0] off, logic [2:0] msz);
        logic [15:0] m;
        m = msz == 3'd0 ? 16'h1 : msz == 3'd1 ? 16'h3 : msz == 3'd2 ? 16'hf : 16'hff;
        return m << off;
    endfunction

    // Position in the ICU counted from the oldest line
    function automatic logic [6:0] age(tag_t t, logic [4:0] head);
        logic [5:0] n;
        n = {1'b0, t.line} - {1'b0, head};
        if (n[5]) n = n + 6'(LINES);
        return {n[4:0], t.place};
    endfunction
    function automatic logic killed(tag_t t, kill_t k);
        return k.v && (k.all || age(t, k.head) > age(k.tag, k.head));
    endfunction
    function automatic logic [4:0] line_inc(logic [4:0] l);
        return l == 5'(LINES - 1) ? 5'd0 : l + 5'd1;
    endfunction
    // Flag groups: C, SZAP, O
    function automatic logic [2:0] groups(flags_t f);
        return {f.o, f.s | f.z | f.a | f.p, f.c};
    endfunction
    function automatic flags_t group_mask(logic [2:0] g);
        return {g[2], {4{g[1]}}, g[0]};
    endfunction

    // ---- Opcode map ----
    // `two`: `op` follows a 0Fh. `m`: the mod r/m byte, if there is one

    function automatic logic is_prefix(logic [7:0] b);
        return b inside {8'h26, 8'h2e, 8'h36, 8'h3e, 8'h64, 8'h65, 8'h66, 8'h67, 8'hf0, 8'hf2, 8'hf3};
    endfunction

    function automatic logic has_modrm(logic two, logic [7:0] op);
        if (two)
            case (op[7:4])
                4'h0:    return op[3:0] inside {4'h0, 4'h1, 4'h2, 4'h3, 4'hd, 4'hf};
                4'h3, 4'h8: return 1'b0;
                4'h7:    return op[3:0] != 4'h7;
                4'ha:    return op[2:0] > 3'd2;
                4'hc:    return !op[3];
                default: return 1'b1;
            endcase
        case (op[7:4])
            4'h0, 4'h1, 4'h2, 4'h3: return !op[2];
            4'h6:    return op[3:0] inside {4'h2, 4'h3, 4'h9, 4'hb};
            4'h8:    return 1'b1;
            4'hc:    return op[3:0] inside {4'h0, 4'h1, 4'h4, 4'h5, 4'h6, 4'h7};
            4'hd:    return !(op[3:0] inside {4'h4, 4'h5, 4'h6, 4'h7});
            4'hf:    return op[2:1] == 2'b11;
            default: return 1'b0;
        endcase
    endfunction

    // The mod r/m byte as the length and the operands see it. ASSUMPTION A118: MOV with control and debug registers ignores mod
    function automatic logic [7:0] operand(logic two, logic [7:0] op, logic [7:0] m);
        return two && op[7:2] == 6'b001000 ? {2'b11, m[5:0]} : m;
    endfunction

    function automatic logic has_sib(logic [7:0] m, logic a32);
        return a32 && m[7:6] != 2'b11 && m[2:0] == 3'd4;
    endfunction

    // Bytes of displacement. `base`: of the SIB byte
    function automatic logic [2:0] disp_len(logic [7:0] m, logic [2:0] base, logic a32);
        unique case (m[7:6])
            2'b00:
                if (!a32) return m[2:0] == 3'd6 ? 3'd2 : 3'd0;
                else return (m[2:0] == 3'd4 ? base : m[2:0]) == 3'd5 ? 3'd4 : 3'd0;
            2'b01: return 3'd1;
            2'b10: return a32 ? 3'd4 : 3'd2;
            2'b11: return 3'd0;
        endcase
    endfunction

    // Bytes of constants, with direct addresses, branch distances and the last byte of 3DNow!
    function automatic logic [2:0] imm_len(logic two, logic [7:0] op, logic [2:0] ext, logic d32, logic a32);
        logic [2:0] z;
        z = d32 ? 3'd4 : 3'd2;
        if (two)
            case (op) inside
                8'h0f, [8'h70:8'h73], 8'ha4, 8'hac, 8'hba, 8'hc4, 8'hc5: return 3'd1;
                [8'h80:8'h8f]: return z;
                default: return 3'd0;
            endcase
        case (op) inside
            8'b00??_?100, 8'h6a, 8'h6b, [8'h70:8'h7f], 8'h80, 8'h82, 8'h83, 8'ha8, [8'hb0:8'hb7], 8'hc0, 8'hc1, 8'hc6,
            8'hcd, 8'hd4, 8'hd5, [8'he0:8'he7], 8'heb: return 3'd1;
            8'b00??_?101, 8'h68, 8'h69, 8'h81, 8'ha9, [8'hb8:8'hbf], 8'hc7, 8'he8, 8'he9: return z;
            [8'ha0:8'ha3]: return a32 ? 3'd4 : 3'd2;
            8'hc2, 8'hca: return 3'd2;
            8'hc8: return 3'd3;
            8'h9a, 8'hea: return z + 3'd2;
            8'hf6: return ext < 3'd2 ? 3'd1 : 3'd0;     // ASSUMPTION A15: extension 1 is TEST
            8'hf7: return ext < 3'd2 ? z : 3'd0;
            default: return 3'd0;
        endcase
    endfunction

    // Path of the x87 instructions, OPT table 22: {undefined, vector}
    // ASSUMPTION A16: what the table does not list is undefined
    function automatic logic [1:0] x87_path(logic [2:0] esc, logic [7:0] m);
        localparam logic [1:0] DIR = 2'b00, VEC = 2'b01, UD = 2'b10;
        if (m[7:6] != 2'b11)
            unique case (esc)
                3'd0, 3'd4: return DIR;
                3'd2, 3'd6: return VEC;
                3'd1: return m[5:3] == 3'd1 ? UD : m[5] ? VEC : DIR;
                3'd3: return m[5:3] inside {3'd1, 3'd4, 3'd6} ? UD : m[5] ? VEC : DIR;
                3'd5: return m[5:3] inside {3'd1, 3'd5} ? UD : m[5] ? VEC : DIR;
                3'd7: return m[5:3] == 3'd1 ? UD : m[5:3] inside {3'd4, 3'd6} ? VEC : DIR;
            endcase
        unique case (esc)
            3'd0: return DIR;
            3'd1: case (m) inside
                [8'hc0:8'hd0], 8'he0, 8'he1, 8'he4, [8'he8:8'hee], [8'hf5:8'hf8], 8'hfa: return DIR;
                8'he5, [8'hf0:8'hf4], 8'hf9, [8'hfb:8'hff]: return VEC;
                default: return UD;
            endcase
            3'd2: return !m[5] ? VEC : m == 8'he9 ? DIR : UD;
            // ASSUMPTION A13: FENI, FDISI, FSETPM (E0h, E1h, E4h) do nothing
            3'd3: return !m[5] || m inside {8'he2, 8'he3, [8'he8:8'hf7]} ? VEC : m inside {8'he0, 8'he1, 8'he4} ? DIR : UD;
            3'd4: return m[5:4] == 2'b01 ? UD : DIR;
            3'd5: return m[5:3] inside {3'd0, 3'd2, 3'd3, 3'd4, 3'd5} ? DIR : UD;
            3'd6: return m[5:4] != 2'b01 || m == 8'hd9 ? DIR : UD;
            3'd7: return m[5:3] == 3'd0 ? DIR : m == 8'he0 || m[5:3] inside {3'd5, 3'd6} ? VEC : UD;
        endcase
    endfunction

    // Path of all instructions, OPT tables 19 to 24: {undefined, vector}. An undefined one is never on the vector path
    // 3DNow! instructions count as direct here, whatever their last byte is
    function automatic logic [1:0] path(logic two, logic [7:0] op, logic [7:0] m, logic d32);
        localparam logic [1:0] DIR = 2'b00, VEC = 2'b01, UD = 2'b10;
        logic       r;
        logic [2:0] x;
        r = m[7:6] == 2'b11;
        x = m[5:3];
        if (two)
            case (op) inside
                8'h00: return x < 3'd6 ? VEC : UD;
                8'h01: return x == 3'd5 || (r && x != 3'd4 && x != 3'd6) ? UD : VEC;
                8'h02, 8'h03, [8'h05:8'h09], [8'h20:8'h23], [8'h30:8'h35], [8'ha0:8'ha2], 8'ha4, 8'ha5, [8'ha8:8'had], 8'haf,
                    8'hb0, 8'hb1, 8'hb3, [8'hbb:8'hbd], 8'hc0, 8'hc1, 8'hc4: return VEC;
                8'h0d: return r ? UD : DIR;
                8'h0e, 8'h0f, 8'h18, [8'h40:8'h4f], [8'h60:8'h6b], 8'h6f, 8'h70, [8'h74:8'h77], 8'h7f, [8'h80:8'h9f],
                    8'hb6, 8'hb7, 8'hbe, 8'hbf, [8'hc8:8'hcf]: return DIR;
                8'h6e, 8'h7e: return r ? VEC : DIR;
                8'h71, 8'h72: return r && x inside {3'd2, 3'd4, 3'd6} ? DIR : UD;
                8'h73: return r && x inside {3'd2, 3'd6} ? DIR : UD;
                8'ha3: return r ? DIR : VEC;
                8'hae: return m == 8'hf8 ? VEC : UD;            // SFENCE
                8'hb2, 8'hb4, 8'hb5: return r ? UD : VEC;
                8'hba: return !x[2] ? UD : x == 3'd4 ? DIR : VEC;
                8'hc5, 8'hd7, 8'hf7: return r ? VEC : UD;
                8'hc7: return !r && x == 3'd1 ? VEC : UD;
                8'he7: return r ? UD : DIR;
                [8'hd1:8'hd3], 8'hd5, [8'hd8:8'hdf], [8'he0:8'he5], [8'he8:8'hef], [8'hf1:8'hf3], 8'hf5, 8'hf6, [8'hf8:8'hfa],
                    [8'hfc:8'hfe]: return DIR;
                default: return UD;
            endcase
        case (op) inside
            8'b00??_?0??, 8'b00??_?10?, [8'h40:8'h57], 8'h68, 8'h6a, [8'h70:8'h85], [8'h88:8'h8b], 8'h90, 8'h98, 8'h99, 8'h9b,
                [8'ha0:8'ha3], 8'ha8, 8'ha9, [8'hb0:8'hbf], 8'hd0, 8'hd1, 8'he9, 8'heb, 8'hf5, 8'hf8, 8'hf9: return DIR;
            8'h62, 8'hc4, 8'hc5: return r ? UD : VEC;
            8'h8c: return x > 3'd5 ? UD : VEC;
            8'h8d: return r ? UD : d32 ? DIR : VEC;
            8'h8e: return x > 3'd5 || x == 3'd1 ? UD : VEC;
            8'h8f: return x != 3'd0 ? UD : VEC;
            8'hc0, 8'hc1, 8'hd2, 8'hd3: return !r && x[2:1] == 2'b01 ? VEC : DIR;
            8'hc6, 8'hc7: return x != 3'd0 ? UD : DIR;
            8'hd6: return UD;                                   // ASSUMPTION A16
            [8'hd8:8'hdf]: return x87_path(op[2:0], m);
            8'hf6, 8'hf7: return x[2] ? VEC : DIR;
            8'hfe: return x > 3'd1 ? UD : DIR;
            8'hff:
                unique case (x)
                    3'd0, 3'd1, 3'd4: return DIR;
                    3'd2, 3'd6:       return VEC;
                    3'd3, 3'd5:       return r ? UD : VEC;
                    3'd7:             return UD;
                endcase
            default: return VEC;
        endcase
    endfunction

    function automatic bkind_t branch_kind(logic two, logic [7:0] op, logic [7:0] m);
        if (two) return op[7:4] == 4'h8 ? B_JCC : B_NONE;
        case (op) inside
            [8'h70:8'h7f], [8'he0:8'he3]: return B_JCC;
            8'he9, 8'hea, 8'heb: return B_JMP;
            8'h9a, 8'he8: return B_CALL;
            8'hc2, 8'hc3, 8'hca, 8'hcb: return B_RET;
            8'hff: return m[5:4] == 2'b01 ? B_CALL : m[5:4] == 2'b10 ? B_IND : B_NONE;
            default: return B_NONE;
        endcase
    endfunction

    function automatic logic known_3dnow(logic [7:0] s);
        return s inside {8'h0c, 8'h0d, 8'h1c, 8'h1d, 8'h8a, 8'h8e, 8'h90, 8'h94, 8'h96, 8'h97, 8'h9a, 8'h9e, 8'ha0, 8'ha4,
            8'ha6, 8'ha7, 8'haa, 8'hae, 8'hb0, 8'hb4, 8'hb6, 8'hb7, 8'hbb, 8'hbf};
    endfunction

    // MMX, its extensions and 3DNow!
    function automatic logic is_mmx(logic two, logic [7:0] op);
        return two && op inside {8'h0e, 8'h0f, [8'h60:8'h7f], 8'hc4, 8'hc5, [8'hd0:8'hff]};
    endfunction

    // Instructions that LOCK may precede. ASSUMPTION A14: it does not change their path
    function automatic logic lockable(logic two, logic [7:0] op, logic [7:0] m);
        logic [2:0] x;
        x = m[5:3];
        if (m[7:6] == 2'b11) return 1'b0;
        if (two)
            return op inside {8'hab, 8'hb0, 8'hb1, 8'hb3, 8'hbb, 8'hc0, 8'hc1, 8'hc7} || (op == 8'hba && x > 3'd4);
        case (op) inside
            8'b00??_?00?: return op[5:3] != 3'd7;
            [8'h80:8'h83]: return x != 3'd7;
            8'h86, 8'h87: return 1'b1;
            8'hf6, 8'hf7: return x[2:1] == 2'b01;
            8'hfe, 8'hff: return x[2:1] == 2'b00;
            default: return 1'b0;
        endcase
    endfunction

    // Flags that a condition reads
    function automatic flags_t cc_flags(logic [3:0] cc);
        unique case (cc[3:1])
            3'd0: return 6'b100000;
            3'd1: return 6'b000001;
            3'd2: return 6'b001000;
            3'd3: return 6'b001001;
            3'd4: return 6'b010000;
            3'd5: return 6'b000010;
            3'd6: return 6'b110000;
            3'd7: return 6'b111000;
        endcase
    endfunction

`ifdef FORMAL
    // The contract between SCAN and ALIGN1: SCAN's proof shows it, ALIGN1's proof assumes it
    function automatic logic piece_ok(quad_t q);
        return q.lo <= q.hi && !(q.taken && q.exc != X_NONE) && ((q.exc == X_NONE && !q.taken) || q.e[q.hi]);
    endfunction
    function automatic logic [31:0] piece_next(quad_t q);
        return q.taken ? q.target : q.eip + 32'(q.hi) + 32'd1;
    endfunction
    // `r` follows `q`: at the next address, and without a gap if an instruction goes on
    function automatic logic piece_link(quad_t q, quad_t r);
        return q.exc == X_NONE && r.eip + 32'(r.lo) == piece_next(q) && (q.e[q.hi] || (q.hi == 3'd7 && r.lo == 3'd0));
    endfunction
    // The byte at one address is the one that memory has there, and its end bit, too
    function automatic logic piece_data(quad_t q, logic [31:0] a, logic [7:0] b, logic e);
        logic [31:0] i;
        i = a - q.eip;
        if (i > 32'(q.hi) || i < 32'(q.lo) || (i == 32'(q.hi) && q.exc != X_NONE)) return 1'b1;
        return q.b[i[2:0]] == b && ((i == 32'(q.hi) && q.taken) || q.e[i[2:0]] == e);
    endfunction
`endif
endpackage
