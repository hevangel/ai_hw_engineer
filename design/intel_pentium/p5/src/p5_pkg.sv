// Shared types of the P5 pipeline: decoded instruction packets and the
// controls of instructions the U and V pipes execute without microcode.
package p5_pkg;
    typedef struct packed {
        logic valid;
        logic [31:0] pc;             // linear address of the first byte
        logic [31:0] pnext;          // linear address the front end continued at
        logic [7:0] first, op, modrm, sib;
        logic two, has_modrm, osz, asz, segv, rep, repne, lock, prefixed, too_long;
        logic [2:0] seg;             // ES CS SS DS FS GS
        logic [31:0] disp, imm;
        logic [15:0] imm2;           // far selector or ENTER level
        logic [3:0] len;
    } packet_t;

    typedef enum logic [1:0] {B_REG, B_RM, B_IMM, B_LEA} bsel_t;
    typedef enum logic [1:0] {BR_NONE, BR_JCC, BR_JMP, BR_CALL} br_t;
    typedef struct packed {
        logic fast;                  // hardwired; otherwise microcoded
        logic pu, pv;                // may issue in U with a partner, or in V
        logic fp, fxch;              // x87 instruction for the FPU pipeline; it is FXCH
        logic fset;                  // may start together with an FXCH
        logic [1:0] size;            // 0 byte, 1 word, 2 dword, 3 qword (x87)
        logic [4:0] alu;             // p5_x86_alu operation
        logic a_rm;                  // operand a is r/m, else the register dreg
        bsel_t b;
        logic [2:0] breg;            // register for B_REG
        logic mrd, mwr;              // memory operand read, written
        logic dwr;                   // writes register dreg
        logic [2:0] dreg;
        logic movx, sx;              // MOVZX/MOVSX source extension (dest osz)
        logic setcc;
        logic fl;                    // updates EFLAGS
        logic push, pop;
        br_t br;
        logic [31:0] imm;
        logic [4:0] cnt;
        logic [7:0] rd, wr, ard;     // registers read, written, used for addressing;
                                     // the implicit ESP of push and pop is excluded
        logic [1:0] clocks;          // extra EX clocks: 0, 1 (load-op), 2 (load-op-store)
    } uop_t;

    // Events of the caches and the bus for the performance counters
    typedef struct packed {
        logic rd_miss, wr_miss, write_back, snoop, snoop_hit;
        logic bus_busy, locked_cycle, io_cycle, nc_read, code_miss;
    } perf_ext_t;

    // Local APIC messages, Intel 241430-004 sec. 19.3.2.2
    typedef struct packed {
        logic eoi, logical;
        logic [2:0] mode;
        logic trig, level;
        logic [7:0] dest, vector;
    } apic_msg_t;
    // TLB entry: page frame, PCD, PWT, and the combined U/S, R/W and D bits
    typedef struct packed {
        logic [19:0] ppn;
        logic cd, wt, u, w, d;
    } tlb_t;
endpackage
