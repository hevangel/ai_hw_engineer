// Shared types of the AMD K5 core: ROP format, register numbers, execution
// unit operations and the bus request between the core and the bus unit.
package k5_pkg;
    // ------------------------------------------------------------------
    // Register numbers of ROP operands. FP registers hold 82 bits as two
    // 41-bit halves, one per ROP of a pair (SDG 20007E ch. 2).
    localparam logic [5:0] R_EAX = 6'd0, R_ECX = 6'd1, R_EDX = 6'd2, R_EBX = 6'd3,
                           R_ESP = 6'd4, R_EBP = 6'd5, R_ESI = 6'd6, R_EDI = 6'd7,
                           R_T0 = 6'd8,                 // T0..T15: 8..23
                           R_FP = 6'd32,                // FPR n: 32+2n low, 33+2n high
                           R_FT = 6'd48;                // FP temporaries FT0..FT7
    localparam int ROB_N = 16;

    typedef enum logic [2:0] {
        U_ALU = 0, U_ALU0 = 1, U_ALU1 = 2, U_BRU = 3, U_LD = 4, U_ST = 5, U_FPU = 6, U_NONE = 7
    } unit_t;

    // ALU operations. 0-7 follow the x86 opcode field.
    typedef enum logic [5:0] {
        A_ADD = 0, A_OR = 1, A_ADC = 2, A_SBB = 3, A_AND = 4, A_SUB = 5, A_XOR = 6, A_CMP = 7,
        A_MOV = 8, A_NOT = 9, A_NEG = 10, A_INC = 11, A_DEC = 12, A_MOVZX = 13, A_CMC = 14, A_CLC = 15,
        A_ROL = 16, A_ROR = 17, A_RCL = 18, A_RCR = 19, A_SHL = 20, A_SHR = 21, A_SAL = 22, A_SAR = 23,
        A_BT = 24, A_BTS = 25, A_BTR = 26, A_BTC = 27, A_BSF = 28, A_BSR = 29, A_MOVSX = 30, A_SIGN = 31,
        A_BSWAP = 32, A_SHXC = 33, A_SHLD = 34, A_SHRD = 35, A_STC = 36, A_LAHF = 37, A_SAHF = 38,
        A_DAA = 39, A_DAS = 40, A_AAA = 41, A_AAS = 42, A_DIVH = 43, A_DIVU = 44, A_DIVS = 45, A_DIVR = 46,
        A_RDFL = 47, A_WRFL = 48, A_SZP = 49, A_ARPL = 50, A_CARRY = 51, A_BITOFF = 52
    } alu_op_t;

    // Branch unit operations; also special registers and protection checks.
    typedef enum logic [5:0] {
        B_JCC = 0, B_JMP = 1, B_JMPR = 2, B_JCXZ = 3, B_LOOP = 4, B_SETCC = 5, B_UCC = 6, B_FXCH = 7,
        B_RDSR = 8, B_WRSR = 9, B_CHK = 10, B_FAULT = 11, B_ACT = 12, B_LOOPCC = 13
    } bru_op_t;

    typedef enum logic [5:0] {
        L_LOAD = 0, L_LOADM = 1, L_LEA = 2, L_STORE = 3, L_STD = 4, L_IN = 5, L_OUT = 6, L_PROBE = 7
    } ls_op_t;

    typedef enum logic [5:0] {
        F_FILL = 0, F_ADD = 1, F_SUB = 2, F_SUBR = 3, F_MUL = 4, F_DIV = 5, F_DIVR = 6, F_SQRT = 7,
        F_MOV = 8, F_CHS = 9, F_ABS = 10, F_COM = 11, F_UCOM = 12, F_TST = 13, F_XAM = 14, F_LDS = 15,
        F_LDD = 16, F_LDX = 17, F_ILD = 18, F_STS = 19, F_STD = 20, F_STXM = 21, F_STXE = 22, F_IST16 = 23,
        F_IST32 = 24, F_IST64 = 25, F_RND = 26, F_SCALE = 27, F_XEXP = 28, F_XSIG = 29, F_IMUL = 30, F_UMUL = 31,
        F_BLD = 32, F_BST = 33, F_REM = 34, F_REM1 = 35, F_BSTH = 36, F_LDC = 38, F_MULL = 39, F_REMQ = 40, F_CLS = 41, F_FLG = 42
    } fpu_op_t;

    // Segment and table selectors of memory ROPs
    localparam logic [3:0] S_ES = 0, S_CS = 1, S_SS = 2, S_DS = 3, S_FS = 4, S_GS = 5,
                           S_GDT = 6, S_LDT = 7, S_IDT = 8, S_TR = 9, S_FLAT = 10, S_PHYS = 11, S_TMP = 12,
                           S_DT = 13;      // GDT or LDT, by bit 2 of the A operand (a selector)

    // Flag bit positions on the 6-bit flag bus {OF,SF,ZF,AF,PF,CF}
    localparam int F_CF = 0, F_PF = 1, F_AF = 2, F_ZF = 3, F_SF = 4, F_OF = 5;
    // Flag groups for renaming; U is the microcode's private flag set
    localparam logic [3:0] G_CF = 4'b0001, G_OF = 4'b0010, G_SZ = 4'b0100, G_U = 4'b1000, G_ALL = 4'b0111;

    // Speculative x87 stack state: map[i] is the physical register behind
    // stack slot i (FXCH renames), v[i] is set when slot i is not empty.
    typedef struct packed {
        logic [2:0] top;
        logic [7:0] v;
        logic [7:0][2:0] map;
    } fpst_t;

    typedef struct packed {
        unit_t       unit;
        logic [5:0]  op;
        logic [1:0]  sz;        // 0 byte, 1 word, 2 dword (operation and result)
        logic        dv;        // writes dst
        logic [5:0]  dst;
        logic        dhi;       // AH-type destination
        logic        av;
        logic [5:0]  a;
        logic        ahi;
        logic [1:0]  asz;       // lanes needed from A
        logic        bv;
        logic [5:0]  b;
        logic        bhi;
        logic [1:0]  bsz;
        logic        bimm;      // B operand is imm
        logic [31:0] imm;       // immediate, displacement or branch target EIP
        logic [3:0]  seg;
        logic [1:0]  scale;
        logic        a16;       // 16-bit address arithmetic
        logic [3:0]  fw;        // flag groups written
        logic [3:0]  fr;        // flag groups read
        logic [3:0]  cc;        // condition
        logic        first;     // first ROP of an instruction
        logic        last;      // last ROP of an instruction
        logic        atom;      // the instruction retires as one group
        logic        flush;     // restart fetching after retirement
        logic        ib;        // interrupt boundary inside a repeated instruction
        logic        ser;       // dispatch only when all earlier ROPs retired
        logic        lock;
        logic        sys;       // supervisor access (tables, TSS)
        logic        um;        // microcode ROP
        logic        pt;        // predicted taken
        logic [31:0] ptgt;      // predicted linear target
        logic [11:0] uaddr;     // microbranch: address of the other path
        logic        fault;     // decode-time exception
        logic [4:0]  vec;
        logic [15:0] err;
        logic        fpi;       // x87 instruction: check ES, record FIP
        logic        fpn;       // waiting x87 instruction that leaves FIP alone
        logic [10:0] fop;
        logic        ea;        // A empty: stack underflow
        logic        eb;
        logic        ed;        // destination not empty: overflow
        logic        fpw;       // changes the x87 stack state
        fpst_t       fst;       // x87 stack state after this ROP
        logic [31:0] eip;
        logic [31:0] neip;
    } rop_t;

    // Microcode ROM word, one ROP or sequencer operation
    typedef struct packed {
        logic [1:0]  kind;      // 0 ROP, 1 conditional jump, 2 call, 3 sequencer operation
        logic [2:0]  unit;
        logic [5:0]  op;
        logic [2:0]  sz, bz;    // 0-2 fixed, 3 operand, 4 stack, 5 address size, 6 opcode bit 0; bz: B size
        logic [6:0]  dst, a, b; // 127 none, 64.. substituted fields
        logic        bi;
        logic [3:0]  isel;
        logic [31:0] imm;
        logic [3:0]  seg;       // 14 instruction's segment, 15 plus segment index
        logic [1:0]  aw;        // address width: 0 32 bits, 1 instruction, 2 stack, 3 S_TMP.B
        logic        m;         // full memory operand of the instruction
        logic [3:0]  fw, fr, cc;
        logic        last, flush, ser, ib, atom;
        logic [1:0]  lock;      // 1 if prefixed, 2 always
        logic        sys, hint, fpi, fpn;
        logic [2:0]  fst;       // x87 stack action
    } uword_t;

    // Decoded instruction handed to the microcode sequencer
    typedef struct packed {
        logic        tb;        // 0Fh opcode
        logic [7:0]  op;
        logic [7:0]  mrm;
        logic        hasm, mem;
        logic        osz, asz;  // 1: 32 bits
        logic [3:0]  seg;       // segment of the memory operand
        logic        segov;     // segment override present
        logic        av;        // base register present
        logic [2:0]  base;
        logic        bv;        // index register present
        logic [2:0]  index;
        logic [1:0]  scale;
        logic [31:0] disp;
        logic [31:0] imm;
        logic [15:0] imm2;      // selector of a far pointer, level of ENTER
        logic        repe, repne, lock;
        logic        exc;       // exception, interrupt or other hardware entry
        logic [11:0] entry;
        logic [31:0] eip, neip;
        logic        pt;
        logic [31:0] ptgt;
        fpst_t       fst;
        logic [2:0]  sx;        // segment register being loaded
    } uctx_t;

    typedef struct packed {
        logic [15:0] sel;
        logic [31:0] base;
        logic [31:0] limit;
        logic [11:0] attr;      // {G,D/B,0,AVL,P,DPL[1:0],S,type[3:0]}
        logic        nul;       // no valid descriptor
    } seg_t;

    // Result buses: 0 ALU 0, 1 ALU 1, 2 load/store 0, 3 load/store 1 or FPU
    // low half, 4 branch unit or FPU high half
    typedef struct packed {
        logic        v;
        logic [3:0]  tag;
        logic [40:0] d;
        logic [5:0]  f;
        logic        fault;
        logic [4:0]  vec;
        logic [15:0] err;
        logic [3:0]  dbg;       // data breakpoints hit
        logic        fp;        // from the FPU: already in the internal format
        logic [13:0] fx;        // {abort, C1 valid, C3 C2 C0 valid, C3, C2, C1, C0, SF, PE, UE, OE, ZE, DE, IE}
    } res_t;

    // Reservation station entry: operands or the tags of their producers
    typedef struct packed {
        logic        v;
        logic [3:0]  tag;
        rop_t        r;
        logic        ar, br, fr;        // operand present
        logic        ac, bc;            // operand converted to the FPU format
        logic [3:0]  at, bt, ft;
        logic [40:0] a, b;
        logic [5:0]  f;
    } rs_t;

    // Reservation station entry handed to a unit
    typedef struct packed {
        logic        v;
        logic [3:0]  tag;
        rop_t        r;
        logic [40:0] a;
        logic [40:0] b;
        logic [5:0]  f;
    } iss_t;

    // ------------------------------------------------------------------
    // Load/store unit <-> memory unit. An access never crosses a quadword.
    typedef struct packed {
        logic        v;
        logic        rd, wr;    // read data; check write permission
        logic        io, lock, phys;
        logic        split;     // part of a misaligned access
        logic        out;       // I/O write
        logic        spec;      // older ROPs are unresolved: answer from TLB and cache or refuse
        logic        user;
        logic [31:0] la;
        logic [3:0]  n;         // bytes
        logic [31:0] data;
    } dreq_t;
    typedef struct packed {
        logic        v;
        logic        nack;
        logic        fault;     // page fault
        logic [2:0]  err;
        logic [31:0] data;
        logic [31:0] pa;
        logic        pcd, pwt;
    } drsp_t;
    typedef struct packed {
        logic        v;
        logic [31:0] pa;
        logic [31:0] la;
        logic [3:0]  n;
        logic [63:0] data;
        logic        lock, last, split;
        logic        pcd, pwt;
    } creq_t;
    // Fetch unit <-> memory unit. A cacheable line comes in four beats,
    // requested quadword first; otherwise one quadword.
    typedef struct packed {
        logic        v;
        logic [31:3] la;
        logic        user;
    } ireq_t;
    typedef struct packed {
        logic        beat;
        logic [1:0]  q;         // quadword in the line
        logic [63:0] data;
        logic        nc;        // not cacheable: this quadword only
        logic        done;
        logic        ihit;      // the line is in the cache: restore the linear tag of `way`
        logic [1:0]  way;
        logic        fault;
        logic [2:0]  err;
        logic [31:5] pa;
        logic        us;
    } irsp_t;
    // Branch prediction written by the branch unit
    typedef struct packed {
        logic        v;
        logic        taken;
        logic [31:0] la;        // last byte of the branch
        logic [31:0] tgt;
    } bpu_t;
    // Linear tag of a data cache line
    typedef struct packed {
        logic        v;
        logic [20:0] tag;       // linear address 31:11
        logic        us, rw, d; // accessible to users, writable, dirty bit set
        logic        pwt, pcd;
    } ltag_t;

    // ------------------------------------------------------------------
    // Bus unit request, one at a time
    typedef enum logic [3:0] {
        BR_READ, BR_FILL, BR_WRITE, BR_WB, BR_IOR, BR_IOW, BR_INTA, BR_SPEC, BR_CODE, BR_CODEFILL
    } bus_op_t;
    // Who waits for the request: the data side, the instruction fetch or
    // nobody (a posted write)
    typedef enum logic [1:0] {BK_D, BK_I, BK_W} bus_kind_t;
    typedef struct packed {
        bus_op_t     op;
        bus_kind_t   kind;
        logic [31:0] addr;
        logic [7:0]  be;        // active high
        logic [63:0] data;
        logic        lock;      // part of a locked sequence
        logic        last;      // last cycle of the locked sequence
        logic        split;     // misaligned locked operation: SCYC
        logic        pcd, pwt;
    } bus_req_t;

    // Bus unit answer (core clock domain)
    typedef struct packed {
        logic        beat;      // one quadword, requested one first
        logic [1:0]  q;
        logic [63:0] data;
        logic        nc;        // KEN# was high: a single transfer
        logic        wt;        // WB/WT# was low
        logic        done;
        bus_kind_t   kind;      // of the request that `beat` and `done` belong to
        logic        ready;     // a request is taken in this clock
        logic        empty;     // no request is under way
    } bus_rsp_t;
    // Inquire cycle and its answer
    typedef struct packed {
        logic        v;
        logic [31:5] pa;
        logic        inv;
    } snq_t;
    typedef struct packed {
        logic        hit, hitm;
        logic [255:0] line;
    } snr_t;
    // Cache-wide operations and bus cycles without a memory operand
    typedef enum logic [2:0] {X_INVD, X_WBINVD, X_BUS, X_INTA, X_SYNC} xop_t;
    typedef struct packed {
        logic        v;
        xop_t        op;
        logic [7:0]  be;
        logic [31:0] addr;
        logic [31:0] data;
    } xreq_t;
    // Requests of the retirement unit to the system unit
    typedef enum logic [2:0] {C_NONE, C_FLUSH, C_STOP, C_PRDY, C_SHUT, C_TRACE} creqop_t;
    // Array access through MSR 82h
    typedef struct packed {
        logic        v, w;
        logic [31:0] ptr;
        logic [31:0] data;
    } areq_t;

    function automatic logic cond(input logic [3:0] cc, input logic [5:0] f);
        logic r;
        case (cc[3:1])
            0: r = f[F_OF];
            1: r = f[F_CF];
            2: r = f[F_ZF];
            3: r = f[F_CF] | f[F_ZF];
            4: r = f[F_SF];
            5: r = f[F_PF];
            6: r = f[F_SF] ^ f[F_OF];
            default: r = f[F_ZF] | (f[F_SF] ^ f[F_OF]);
        endcase
        return r ^ cc[0];
    endfunction
    // Flag groups a condition reads
    function automatic logic [3:0] ccgrp(input logic [3:0] cc);
        case (cc[3:1])
            0: return G_OF;
            1: return G_CF;
            2, 4, 5: return G_SZ;
            3: return G_CF | G_SZ;
            default: return G_OF | G_SZ;
        endcase
    endfunction
endpackage
