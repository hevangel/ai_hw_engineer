// Shared types of the Pentium Pro core: micro-op format, register numbers
// and the result buses. The encoding is this design's own (ASSUMPTION P6).
package p6_pkg;
    localparam int DW = 80;                      // result width: x87 extended format
    // Logical registers: 0-7 integer, 8-15 microcode temporaries,
    // 16-23 x87 registers, 24-31 x87 temporaries
    typedef logic [4:0] lreg_t;
    typedef logic [5:0] tag_t;                   // reorder buffer entry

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

    typedef struct packed {
        port_t       port;
        logic [6:0]  op;
        opnd_t       d, a, b;
        logic        zero;                       // XOR r,r or SUB r,r: the upper part is known to be zero
        logic        bimm;
        logic [31:0] imm;
        logic [1:0]  fw, fr;                     // flag groups written and read: {others, CF}
        logic        br;                         // branch: may be mispredicted
        logic        first, last;                // of an instruction
        logic        flush;                      // restart fetching after retirement
        logic        fault;                      // exception found by the front end
        logic [31:0] eip;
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

    typedef enum logic [1:0] {BT_COND = 0, BT_JUMP = 1, BT_CALL = 2, BT_RET = 3} btype_t;
endpackage
