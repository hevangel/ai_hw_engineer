// Types and tables shared by the units of the Athlon Model 1 core.
package k7_pkg;

    // ---- MacroOps ----

    // Registers 0 to 7 are EAX to EDI, 8 and up belong to microcode
    typedef logic [4:0] reg_t;
    localparam reg_t R_AX = 5'd0, R_CX = 5'd1, R_DX = 5'd2, R_SP = 5'd4, R_BP = 5'd5;

    // Operations of the integer units. 0 to 15 follow the opcodes of the arithmetic and shift groups
    typedef enum logic [5:0] {
        I_ADD, I_OR, I_ADC, I_SBB, I_AND, I_SUB, I_XOR, I_CMP,
        I_ROL, I_ROR, I_RCL, I_RCR, I_SHL, I_SHR, I_NONE, I_SAR,
        I_MOV, I_INC, I_DEC, I_NOT, I_NEG, I_TEST, I_MOVZX, I_MOVSX,
        I_SIGN,                                 // CWD, CDQ
        I_BSWAP, I_BT, I_CMOV, I_SET, I_CLC, I_STC, I_CMC,
        I_JCC, I_JMP, I_JMPR,                   // JMPR: to the address in B
        I_LEA, I_PREF, I_WAIT,
        // Only from microcode. A multiplication is in place 0; MULR behind it receives the high half (cc = 1) or the low one
        I_MUL, I_IMUL, I_MULR
    } iop_t;

    // What stops an instruction. A MacroOp with one does nothing and traps when it retires
    typedef enum logic [2:0] {
        X_NONE, X_UD, X_NM, X_LONG,             // X_LONG: more than 15 bytes
        X_LIMIT, X_PAGE,                        // of the fetch
        X_DPAGE,                                // page fault of a load or store
        X_SYNC                                  // no exception: a store changed code in flight (specification 9.5)
    } exc_t;

    // Flags, as masks
    typedef struct packed {logic o, s, z, a, p, c;} flags_t;

    // One of the sixteen lines of code that are in flight (specification 9.5)
    typedef logic [3:0] cl_t;

    // Floating-point operations. FC_MMX: `fop` is the byte after 0Fh; FC_NOW: the last byte
    typedef enum logic [1:0] {FC_X87, FC_MMX, FC_NOW} fcls_t;
    localparam logic [7:0] F_ADD = 8'd0, F_MUL = 8'd1, F_SUB = 8'd2, F_DIV = 8'd3, F_COM = 8'd4, F_UCOM = 8'd5,
        F_TST = 8'd6, F_ABS = 8'd7, F_CHS = 8'd8, F_LD = 8'd9, F_ILD = 8'd10, F_IST = 8'd11, F_MOV = 8'd12,
        F_XCH = 8'd13, F_FREE = 8'd14, F_INC = 8'd15, F_DEC = 8'd16, F_NOP = 8'd17, F_CONST = 8'd18,
        F_PREM = 8'd19, F_PREM1 = 8'd20, F_SQRT = 8'd21;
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
        logic [2:0]  seg;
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
        logic [2:0]  fd, fa, fb;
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
        logic [15:0]      imm2;                 // selector of a far pointer
        logic             redo;                 // fetch again, with new predecode bits
        logic [31:0]      redo_eip;
        cl_t              redo_cl;
    } info_t;

    // Modes that the decoder depends on. They change only together with a flush
    typedef struct packed {
        logic d32, ss32;                        // CS.D, SS.B
        logic em, ts, mp;                       // CR0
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
        logic             ssz, ah, bh, dh, bi, ma, mb, agu, push, st;
        logic [3:0]       cc;
        flags_t           fw;
        logic             dv;
        reg_t             d;
        logic [2:0]       seg;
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
        logic        lea;
        reg_t        d;
        logic [2:0]  seg;
        logic [1:0]  scale;
        logic        a32;
        logic [31:0] base, idx, disp;
    } aop_t;

    // What a branch was predicted to do
    typedef struct packed {logic [31:0] next; logic taken; logic [31:0] target;} pred_t;

    // To the load/store unit: a place in LS1, in program order
    typedef struct packed {
        logic       v, ld, st, pref, lock, own;
        logic       nt;                         // MOVNTQ
        logic       hb;                         // store data from AH, BH, CH or DH
        tag_t       tag;
        reg_t       d;
        logic [2:0] msz;
        logic [3:0] kind;                       // of a prefetch
    } lsd_t;
    typedef struct packed {logic v; tag_t tag; logic [31:0] lin;} lsa_t;    // an address
    typedef struct packed {logic v; tag_t tag; logic [31:0] data;} lss_t;   // store data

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

    // ---- Load/store unit and caches (specification 9) ----

    typedef logic [35:12] page_t;               // physical
    typedef logic [35:6]  pline_t;
    typedef struct packed {logic [1:0] want; logic [2:0] next; pline_t line;} probe_t;      // specification 5.2
    typedef enum logic [2:0] {L_I, L_S, L_E, L_O, L_M} moesi_t;
    typedef enum logic [1:0] {L_FILL, L_CAST, L_SHARE, L_UP} lop_t;         // what is done with a whole line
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
        logic        ld, st, pref, own, hb, nt;
        logic        pw;                        // PREFETCHW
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
        logic        load, st, pref, pw, senior;
        logic        pv;                        // `page` is valid, for both parts
        page_t [1:0] page;
        mem_t [1:0]  mem;                       // their types; of MOVNTQ: WC
        logic        nt;
        logic        bad;                       // page fault
        logic        half;                      // the first part is written already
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
        logic [31:5]      cr3;
        logic [3:0][35:12] pdpte;
        logic [3:0]       pdpte_v;
        logic [1:0]       cr3_t;                // PCD, PWT
        logic [3:0][1:0]  pdpte_t;
    } pmode_t;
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
