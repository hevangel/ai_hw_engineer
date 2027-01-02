// Shared types of the Pentium Pro core: micro-op format, register numbers
// and the result buses. The encoding is this design's own (ASSUMPTION P6).
package p6_pkg;
    // Intel 243337-011 SL264 and AP-485 table 9. Keep reset, CPUID and
    // the actual arrays on the same family-member selection.
`ifdef PENTIUM_II
    localparam logic [31:0] CPU_SIGNATURE = 32'h633;
    localparam int IC_SETS = 128, DC_WAYS = 4, DEFAULT_L2_KB = 512;
    localparam logic [23:0] L1_DESCRIPTORS = 24'h0c0408;
    localparam logic [31:0] CPU_FEATURES = 32'h0080f9f9; // MMX and SEP
`else
    localparam logic [31:0] CPU_SIGNATURE = 32'h617;
    localparam int IC_SETS = 64, DC_WAYS = 2, DEFAULT_L2_KB = 256;
    localparam logic [23:0] L1_DESCRIPTORS = 24'h06040a;
    localparam logic [31:0] CPU_FEATURES = 32'h0000f1f9;
`endif
    // Return stack as a branch leaves it: position and top entry. A wrong path can
    // overwrite the entry, so both are put back after a misprediction
    typedef struct packed {
        logic        v;                          // the top entry is known
        logic [3:0]  sp;
        logic [31:0] top;
    } rsp_t;

    typedef enum logic [1:0] {BT_COND = 0, BT_JUMP = 1, BT_CALL = 2, BT_RET = 3} btype_t;
    localparam int DW = 80;                      // result width: x87 extended format
    // Logical registers: 0-7 integer, 8-15 microcode temporaries,
    // 16-23 x87 registers, 24-31 x87 temporaries
    typedef logic [4:0] lreg_t;
    typedef logic [5:0] tag_t;                   // reorder buffer entry

    // V3 table B-1. Count each decoder slot once, independently of
    // how many lines of microcode its instruction occupies.
    typedef struct packed {
        logic [1:0] instructions, branches, misses, bogus;
    } decode_events_t;

    // Reservation station ports (OPT table 2-1). P_01 is bound at allocation.
    typedef enum logic [2:0] {P_0 = 0, P_1 = 1, P_LD = 2, P_STA = 3, P_STD = 4, P_01 = 5, P_NONE = 7} port_t;

    // Flags {OF,SF,ZF,AF,PF,CF}, renamed in two groups: CF and the others
    localparam int F_CF = 0, F_PF = 1, F_AF = 2, F_ZF = 3, F_SF = 4, F_OF = 5;

    typedef struct packed {
        logic        v;
        lreg_t       r;
        logic [1:0]  sz;                         // 0 byte, 1 word, 2 dword
        logic        hi;                         // AH, CH, DH, BH
    } opnd_t;

    // The x87 register stack as the decoder sees it: TOP, the register that
    // holds each slot (FXCH only exchanges these) and the empty slots
    typedef struct packed {
        logic [2:0]      top;
        logic [7:0][2:0] map;
        logic [7:0]      empty;
    } fps_t;
    localparam fps_t FPS_RESET = '{top: 3'd0, map: {3'd7, 3'd6, 3'd5, 3'd4, 3'd3, 3'd2, 3'd1, 3'd0}, empty: 8'hff};
    typedef enum logic [2:0] {FA_NONE, FA_PUSH, FA_POP, FA_POP2, FA_XCH, FA_FREE, FA_INC, FA_DEC} fpa_t;
    function automatic fps_t fp_step(input fps_t s, input fpa_t a, input logic [2:0] i);
        fps_t n;
        logic [2:0] o;
        n = s; o = s.top + i;
        case (a)
            FA_PUSH: begin n.top = s.top - 3'd1; n.empty[n.top] = 0; end
            FA_POP: begin n.empty[s.top] = 1; n.top = s.top + 3'd1; end
            FA_POP2: begin n.empty[s.top] = 1; n.empty[3'(s.top + 3'd1)] = 1; n.top = s.top + 3'd2; end
            FA_XCH: begin n.map[s.top] = s.map[o]; n.map[o] = s.map[s.top]; n.empty[s.top] = s.empty[o]; n.empty[o] = s.empty[s.top]; end
            FA_FREE: n.empty[o] = 1;
            FA_INC: n.top = s.top + 3'd1;
            FA_DEC: n.top = s.top - 3'd1;
            default: ;
        endcase
        return n;
    endfunction
    // Operations of p6_fpx; on port 0 they are X_FP plus this number
    localparam logic [4:0] FX_ADD = 0, FX_SUB = 1, FX_MUL = 2, FX_DIV = 3, FX_SQRT = 4, FX_RND = 5, FX_COM = 6, FX_UCOM = 7,
        FX_LD32 = 8, FX_LD64 = 9, FX_ILD = 10, FX_LD80 = 11, FX_ST32 = 12, FX_ST64 = 13, FX_IST16 = 14, FX_IST32 = 15, FX_IST64 = 16,
        FX_ST80 = 17, FX_CHS = 18, FX_ABS = 19, FX_ILD64 = 20,
        FX_COMI = 21, FX_UCOMI = 22,             // compare into EFLAGS
        FX_XAM = 23,
        FX_CMOV = 24, FX_JOIN = 25, FX_HIGH = 26, FX_BLD = 27, FX_BST = 28; // port 0 only: select, 80 bits from two loads, bits 79-64
`ifdef PENTIUM_II
    localparam logic [6:0] X_MMX = 7'd47;
`endif
    localparam logic [6:0] X_FP = 7'd96;

    typedef struct packed {
        port_t       port;
        logic [6:0]  op;
        opnd_t       d, a, b;
        logic        zero;                       // XOR r,r or SUB r,r: the upper part is known to be zero
        logic        bimm;
        logic [31:0] imm;
        logic [1:0]  fw, fr;                     // flag groups written and read: {others, CF}
        logic        br;                         // branch: may be mispredicted
        logic [1:0]  check_br;                   // distance to branch before committing side effects
        logic        first, last;                // of an instruction
        logic        rmw;                        // check write permission on the operand load
        logic        locked;                     // explicit LOCK or memory XCHG
        logic        rep_end;                    // interruptible REP iteration boundary
        logic        flush;                      // restart fetching after retirement
        logic        fault;                      // exception found by the front end
        logic [1:0]  sc;                         // memory: a + (b << sc) + imm in segment seg
        logic [2:0]  seg;
        logic        a16;                        // ... modulo 64 Kbytes
        btype_t      bt;                         // branch
        logic        ptaken;                     // predicted taken
        rsp_t        rsp;                        // return stack after this instruction
        logic        df;                         // direction flag after this instruction
        fps_t        fps;                        // x87 stack after it
        logic        fp_wait, fp_record;
        logic [10:0] fp_opcode;
        logic [2:0]  fpe;                        // {the push finds no room, b empty, a empty}
        logic [31:0] eip, next;                  // of this and the following instruction
    } uop_t;

    // A micro-op leaving the reservation station with its operands
    typedef struct packed {
        logic          v;
        tag_t          tag;
        uop_t          u;
        logic [DW-1:0] a, b;
        logic [5:0]    f;
    } iss_t;

    // Result bus. Byte and word results have zeros above; a result for AH
    // comes in bits 7-0.
    typedef struct packed {
        logic          v;
        tag_t          tag;
        logic [DW-1:0] d;
        logic [5:0]    f;
        logic          fault;
        logic [10:0]   fx;                       // x87: {PE UE OE ZE DE IE, stack fault, C1, C3 C2 C0}
        logic          bad;                      // mispredicted branch
        logic          taken;
    } wb_t;

    // The part of a result that an operand reads
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [DW-1:0] opart(input logic [DW-1:0] x, input logic sh, input opnd_t o);
        logic [DW-1:0] y;
        y = sh ? x >> 8 : x;
        if (o.r[4:3] == 0) case (o.sz)
            2'd0: y = {{(DW-8){1'b0}}, y[7:0]};
            2'd1: y = {{(DW-16){1'b0}}, y[15:0]};
            default: y = {{(DW-32){1'b0}}, y[31:0]};
        endcase
        return y;
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // Operations of ports 0 and 1. `d.sz` is the operation size, also without
    // a destination. As in the P6 a micro-op has two sources: one that needs
    // two registers and the flags (ADC, SBB, RCL, RCR, CMOV) takes a
    // temporary made by X_CC, which carries the flags in bits 69-64.
    typedef enum logic [6:0] {
        X_ADD = 0, X_OR = 1, X_ADC = 2, X_SBB = 3, X_AND = 4, X_SUB = 5, X_XOR = 6, X_CMP = 7,
        X_ROL = 8, X_ROR = 9, X_RCL = 10, X_RCR = 11, X_SHL = 12, X_SHR = 13, X_SHLD = 14, X_SAR = 15,
        X_BT = 16, X_BTS = 17, X_BTR = 18, X_BTC = 19, X_BSF = 20, X_BSR = 21, X_BSWAP = 22, X_SHRD = 23,
        X_LEA = 24,                              // 24-27: a + (b << op[1:0]) + imm
        X_MOV = 28, X_SX8 = 29, X_SX16 = 30, X_NOT = 31,
        X_CC = 32, X_CMOV = 33, X_SET = 34,      // condition in imm[3:0]
        X_CAT = 35,                              // {a, b} as one operand of twice the size
        X_HIGH = 36,                             // upper half of such an operand
        X_RDF = 37, X_WRF = 38, X_CMC = 39,      // flags as in EFLAGS 7-0 and 11
        X_DAA = 40, X_DAS = 41, X_AAA = 42, X_AAS = 43,
        X_SAHF = 44, X_ZF = 45,                  // ZF = (a | b) == 0
        X_ARPL = 46,
        X_MUL8 = 52, X_IMUL8 = 53,               // AL times byte with a word as result
        X_MUL = 48, X_IMUL = 49, X_DIV = 50, X_IDIV = 51,
        X_JMP = 57, X_JIND = 58,                 // port 1
        X_JZ = 59, X_JNZ = 60,                   // a is zero, not zero
        X_JNZE = 61, X_JNZNE = 62,               // ... and ZF, not ZF (LOOPE, LOOPNE)
        X_JCC = 64                               // 64-79, by condition
    } xop_t;

    function automatic logic cond(input logic [3:0] c, input logic [5:0] f);
        logic r;
        case (c[3:1])
            0: r = f[F_OF];
            1: r = f[F_CF];
            2: r = f[F_ZF];
            3: r = f[F_CF] || f[F_ZF];
            4: r = f[F_SF];
            5: r = f[F_PF];
            6: r = f[F_SF] != f[F_OF];
            default: r = f[F_ZF] || f[F_SF] != f[F_OF];
        endcase
        return r ^ c[0];
    endfunction

    // Flag groups a condition reads
    function automatic logic [1:0] cond_fr(input logic [2:0] c);
        return c == 1 ? 2'b01 : c == 3 ? 2'b11 : 2'b10;
    endfunction

    // What a micro-op of port P_NONE asks for, in its immediate: an exception
    // vector, or one of these
    localparam logic [9:0] V_SYS = 10'h100, V_HLT = 10'h200, V_SOFT = 10'h300;   // V_SYS alone: not implemented yet
    localparam logic [3:0] SY_IRET = 1, SY_MOVTCR = 2, SY_MOVFCR = 3, SY_LGDT = 4, SY_LIDT = 5, SY_INVLPG = 6, SY_LTR = 7, SY_CLI = 8, SY_STI = 9;
    localparam logic [9:0] V_CPUID = 10'h1c1, V_WRMSR = 10'h1c2, V_RDTSC = 10'h1c3, V_RDMSR = 10'h1c4, V_RDPMC = 10'h1c5;
    localparam logic [9:0] V_VERR = 10'h1c6, V_VERW = 10'h1c7, V_LAR = 10'h1c8, V_LSL = 10'h1c9;
    localparam logic [9:0] V_INVD = 10'h1ca, V_WBINVD = 10'h1cb;
    localparam logic [9:0] V_INTO = 10'h1cc, V_BOUND = 10'h1cd;
    localparam logic [9:0] V_FROM_DR = 10'h1d0, V_TO_DR = 10'h1d8;
`ifdef PENTIUM_II
    localparam logic [9:0] V_MMX = 10'h1ce, V_SEP = 10'h1cf;
`endif
    localparam logic [9:0] V_MATH = 10'h1e0;    // D9 E0..FF plus low five bits
    // With the operation 0 and a field: more of them
    localparam logic [2:0] SX_POPF = 1, SX_FSTSW = 2, SX_FLDCW = 3, SX_FNINIT = 4, SX_FNCLEX = 5, SX_FSTSWM = 6, SX_CLTS = 7;
    // Descriptor register queries and machine status word. Bit 3
    // distinguishes stores from register reads.
    localparam logic [9:0] V_SLDT = 10'h1b1, V_STR = 10'h1b2, V_SMSW = 10'h1b3,
                           V_LMSW = 10'h1b4, V_SGDT = 10'h1bc, V_SIDT = 10'h1bd;
    // x87 environment and state: V_SYS | V_FENV | {load, all registers} << 4
    // Scalar I/O uses the low nibble above the environment operation
    // 180h. {port in DX, output, size (1 byte, 2 word, 3 dword)}.
    localparam logic [9:0] V_IO = 10'h180, V_STRIO = 10'h1a0;
    localparam logic [9:0] V_FENV = 10'h80;
    // Segment loads and far transfers. The operand is in T0, a selector also in
    // T1; `d.sz` of the micro-op is the operand size
    localparam logic [3:0] SY_MOVSR = 10, SY_POPSR = 11, SY_LSEG = 12, SY_JMPF = 13, SY_CALLF = 14, SY_RETF = 15;

    // V3 4.5. Check the full byte range before truncating the linear address.
    function automatic logic seg_fault(input logic [31:0] offset, limit,
                                      input logic [3:0] attr, input logic wr,
                                      input logic [7:0] count);
        logic [32:0] last;
        last = {1'b0, offset} + 33'(count) - 33'd1;
        if (wr ? !attr[1] : !attr[0]) return 1;
        if (attr[2]) return offset <= limit || last > (attr[3] ? 33'hffffffff : 33'hffff);
        return last > {1'b0, limit};
    endfunction

    // State that is not renamed. Changing it restarts fetching.
    typedef struct packed {
        logic             cs32, ss32;            // default sizes of code and stack
        logic [31:0]      efl;                   // only the bits outside the renamed flags
        logic [5:0][31:0] base;                  // ES CS SS DS FS GS
        logic [5:0][15:0] sel;                   // ... their selectors
        logic [5:0][31:0] limit;                 // ... the last offset, or for expand-down the last one below
        logic [5:0][3:0]  attr;                  // ... {B, expand-down, writable, readable}
        logic [15:0]      fcw;                   // x87 control word
        logic             pe, pg, wp, em, ts, mp, ne;            // CR0
        logic             pse, pae, pge, vme;         // CR4
        logic             user;                  // CPL 3
        logic [31:0]      cr3;
    } sys_t;

    // What the length decoder (IFU2) finds and the next stage (ID0) needs
    typedef struct packed {
        logic [3:0]   len;                       // with at most one prefix
        logic         p, more;                   // starts with a prefix, with two
        logic         os, as, tb;
        logic         m, moffs, im8;             // has ModR/M, a direct address, a byte immediate
        logic [2:0]   dsz;                       // bytes of displacement
    } len_t;
    // Prefixes that were taken off before
    typedef struct packed {
        logic [3:0]   n;
        logic         os, as, lock, segv;
        logic [1:0]   rep;
        logic [2:0]   seg;
    } pfx_t;

    // An instruction with its fields separated, from the length decoder
    typedef struct packed {
        logic        v;
        logic [31:0] la, nla;                    // linear address of this and of the next instruction
        logic [3:0]  len;
        logic        bad;                        // longer than 15 bytes
        logic        pf;                         // page fault while fetching
        logic [7:0]  op;
        logic        tb;                         // 0F xx
        logic        lock;
        logic [1:0]  rep;                        // 2: F2, 3: F3
        logic        os, as;                     // 32-bit operands, addresses
        logic        mem;
        logic [1:0]  mod_bits;
        logic [2:0]  rg, rm;
        opnd_t       base, idx;
        logic [1:0]  sc;
        logic [2:0]  seg;
        logic [31:0] disp, imm;
        logic [7:0]  imm2;                       // second immediate of ENTER
        logic        known, hit;                 // the branch target buffer has it, predicts it taken
        logic [31:0] tgt;
        rsp_t        rsp;                        // return stack after it, as predicted
    } insn_t;
    // V3 7.4, APIC message payload at the agent boundary.
    typedef struct packed {
        logic eoi, logical;
        logic [2:0] mode;
        logic trig, level;
        logic [7:0] dest, vector;
    } apic_msg_t;
    // V3 11.11. The addresses here are 36-bit physical page numbers.
    localparam logic [2:0] MT_UC = 0, MT_WC = 1, MT_WT = 4, MT_WP = 5, MT_WB = 6;
    typedef struct packed {
        logic enable, fixed_en;
        logic [2:0] fallback;
        logic [10:0][63:0] fixed_range;
        logic [7:0][35:0] base, mask;
    } mtrr_t;
    function automatic logic [2:0] memory_type(input mtrr_t cfg, input logic [35:12] page,
                                               input logic [4:3] attr);
        logic [2:0] kind;
        logic [3:0] regno;
        logic [2:0] slot;
        logic matched;
        kind = cfg.fallback;
        matched = 0;
        if (!cfg.enable) return MT_UC;
        if (cfg.fixed_en && page[35:20] == 0) begin
            if (!page[19]) begin regno = 0; slot = page[18:16]; end
            else if (!page[18]) begin regno = 1 + 4'(page[17]); slot = page[16:14]; end
            else begin regno = 3 + 4'(page[17:15]); slot = page[14:12]; end
            kind = cfg.fixed_range[regno][{slot, 3'b0} +: 3];
        end else for (int i = 0; i < 8; i++) begin
            if (cfg.mask[i][11] && ((page ^ cfg.base[i][35:12]) & cfg.mask[i][35:12]) == 0) begin
                if (!matched) kind = cfg.base[i][2:0];
                else if (kind != cfg.base[i][2:0]) kind = MT_UC;
                matched = 1;
            end
        end
        // Table 11-4. WC is overridden only by PCD and PWT together.
        if (attr[4] && (kind != MT_WC || attr[3])) return MT_UC;
        if (attr[3] && kind == MT_WB) return MT_WT;
        return kind;
    endfunction
endpackage
