// Motorola MC68000 — architectural recreation on a functional transaction bus.
//
// Contract: final architectural state per instruction (D0-D7, A0-A6, USP, SSP,
// PC, SR, memory bytes) verified against the SingleStepTests 680x0 suite
// (1,000,060 vectors across 124 opcode files).
//
// Bus contract (big-endian byte-addressed 24-bit space, combinational read):
//   Read  (!bus_we && !bus_bwe): bus_data_i = {mem[bus_addr], mem[bus_addr+1]}
//   WordW (bus_we):              mem[bus_addr] = bus_data_o[15:8];
//                                mem[bus_addr+1] = bus_data_o[7:0];
//   ByteW (bus_bwe):             mem[bus_addr] = bus_data_o[7:0];
//
// Out of contract: pin protocol, prefetch queue, per-opcode cycle counts,
// per-cycle bus-transaction traces.
`timescale 1ns/1ps

module motorola_68060 (
    input  logic        clk,
    input  logic        rst_n,
    output logic [31:0] bus_addr,
    output logic [15:0] bus_data_o,
    input  logic [15:0] bus_data_i,
    output logic        bus_we,       // word write (big-endian)
    output logic        bus_bwe,      // byte write
    output logic        vma_o,
    input  logic [2:0]  ipl_n,        // tie 111 (no interrupt) in the TB
    output logic        done_o,       // one-cycle instruction-retired pulse
    output logic [2:0]  fc_o,         // function code (SFC/DFC during MOVES)
    output logic        halted_o
);

    // SR bit positions
    localparam int FC  = 0, FV  = 1, FZ  = 2, FN  = 3, FX  = 4;
    localparam int FM  = 12, FS = 13, FT = 15;
    localparam logic [15:0] SR_MASK = 16'hf71f; // T1, T0, S, M, I2-0, X, N, Z, V, C

    // Architectural registers (public for fast testbench access)
    logic [31:0] d_reg [0:7] /* verilator public_flat_rw */;
    logic [31:0] a_reg [0:6] /* verilator public_flat_rw */;
    logic [31:0] usp         /* verilator public_flat_rw */;
    logic [31:0] ssp         /* verilator public_flat_rw */; // ISP on MC68020
    logic [31:0] msp         /* verilator public_flat_rw */; // Master Stack Pointer
    logic [31:0] pc          /* verilator public_flat_rw */;
    logic [15:0] sr          /* verilator public_flat_rw */;
    logic [31:0] vbr         /* verilator public_flat_rw */;
    logic [2:0]  sfc         /* verilator public_flat_rw */;
    logic [2:0]  dfc         /* verilator public_flat_rw */;
    logic [31:0] cacr        /* verilator public_flat_rw */;
    logic [31:0] caar        /* verilator public_flat_rw */;
    logic [2:0]  fc_q;
    logic        moves_active;
    logic [15:0] moves_ext;
    logic [31:0] rte_pc_save;
    logic [15:0] muldivl_ext;
    logic [127:0] div32_rem;
    logic [63:0]  div32_dvr;
    logic [6:0]   div32_cnt;
    logic         div32_signed;
    logic         div32_qneg;
    logic         div32_rneg;
    logic         div32_64;
    // MC68030 on-chip PMMU registers
    logic [31:0]  mmu_tc        /* verilator public_flat_rw */;
    logic [63:0]  mmu_srp       /* verilator public_flat_rw */;
    logic [63:0]  mmu_crp       /* verilator public_flat_rw */;
    logic [31:0]  mmu_tt0       /* verilator public_flat_rw */;
    logic [31:0]  mmu_tt1       /* verilator public_flat_rw */;
    logic [15:0]  mmu_sr        /* verilator public_flat_rw */;
    logic [7:0]   atc_flush_cnt /* verilator public_flat_rw */;
    logic [15:0]  pmmu_ext;
    logic [31:0]  pmmu_hi;
    // MC68040 MMU, cache control, and MOVE16 registers
    logic [31:0]  itt0            /* verilator public_flat_rw */;
    logic [31:0]  itt1            /* verilator public_flat_rw */;
    logic [31:0]  dtt0            /* verilator public_flat_rw */;
    logic [31:0]  dtt1            /* verilator public_flat_rw */;
    logic [31:0]  urp             /* verilator public_flat_rw */;
    logic [31:0]  srp40           /* verilator public_flat_rw */;
    logic [31:0]  mmusr40         /* verilator public_flat_rw */;
    logic [7:0]   icache_inv_cnt  /* verilator public_flat_rw */;
    logic [7:0]   dcache_inv_cnt  /* verilator public_flat_rw */;
    logic [7:0]   dcache_push_cnt /* verilator public_flat_rw */;
    logic [31:0]  m16_src;
    logic [31:0]  m16_dst;
    logic [2:0]   m16_cnt;
    logic [2:0]   m16_ay;
    // MC68060 registers (PCR, BUSCR, PLPA counter, LPSTOP latch)
    logic [31:0]  pcr             /* verilator public_flat_rw */;
    logic [31:0]  buscr           /* verilator public_flat_rw */;
    logic [7:0]   plpa_cnt        /* verilator public_flat_rw */;
    logic         lpstop_q        /* verilator public_flat_rw */;

    // Internal micro-architectural state
    logic [15:0] ir;
    logic [15:0] ir_pc_hi; // unused placeholder
    logic [31:0] op_pc;    // PC of the fetched opcode word
    logic [31:0] src_end_pc; // PC after MOVE source EA evaluation
    logic [15:0] ext1, ext2;
    logic [31:0] ea;       // computed effective address
    logic [31:0] src_ea;
    logic [31:0] dst_ea;
    logic [31:0] src_val;
    logic [31:0] dst_val;
    logic [31:0] res_val;
    logic [15:0] res_sr;
    logic [1:0]  sizeb;    // 0=byte, 1=word, 2=long
    logic [2:0]  ea_mode, ea_reg;
    logic        ea_is_dst;
    logic        ea_need_val;
    logic [3:0]  alu_op;
    logic [3:0]  cc_code;
    logic [31:0] mem_addr;
    logic [31:0] mem_wdata;
    logic [1:0]  mem_size;
    logic        mem_we_q, mem_bwe_q;
    logic [31:0] mem_rdata;
    logic        mem_is_hi;
    logic        mem_err;
    logic [31:0] err_addr;
    logic [15:0] err_code;
    logic [31:0] imm_val;
    logic [15:0] movem_mask;
    logic [4:0]  movem_idx;
    logic        movem_toreg;
    logic        movem_predec;
    logic [31:0] movem_ptr;
    logic [2:0]  movep_cnt;
    logic [31:0] movep_addr;
    logic [31:0] movep_data;
    logic        trace_pend;
    logic [5:0]  exc_vec;
    logic [2:0]  exc_step;
    logic        exc_grp0;
    logic [31:0] exc_pc_save;
    logic [15:0] exc_sr_save;
    logic [31:0] exc_vec_addr;
    logic [31:0] shift_cnt;
    logic [2:0]  shift_type;
    logic        shift_left;
    logic        shift_mem;
    logic        halted_q;
    logic [63:0] div_rem_q;
    logic [15:0] div_dvr;
    logic [5:0]  div_cnt;
    logic        div_signed;
    logic        div_dvd_neg;
    logic        div_dvr_neg;

    // Return states for micro-subroutines (read/write/ea)
    typedef enum logic [6:0] {
        S_FETCH0,
        S_FETCH1,
        S_DECODE,

        // Generic extension-word fetch subroutine
        S_EXT_REQ,
        S_EXT_ACK,

        // Generic memory read subroutine (big-endian B/W/L)
        S_MRD_REQ,
        S_MRD_ACK,
        S_MRD_REQ2,
        S_MRD_ACK2,

        // Generic memory write subroutine (big-endian B/W/L)
        S_MWR_REQ,
        S_MWR_ACK,
        S_MWR_REQ2,
        S_MWR_ACK2,

        // EA evaluation micro-FSM
        S_EA_START,
        S_EA_DISP,
        S_EA_IDX,
        S_EA_ABSW,
        S_EA_ABSL1,
        S_EA_ABSL2,
        S_EA_IMM1,
        S_EA_IMM2,
        S_EA_READ,
        S_EA_READ_DONE,

        // Instruction execution states
        S_MOVE_DST,
        S_MOVE_WRITE,
        S_MOVE_DONE,

        S_ALU_DST,
        S_ALU_EXEC,
        S_ALU_WB,

        S_IMMI_SRC,
        S_IMMI_DST,
        S_IMMI_EXEC,

        S_IMM_SR_DONE,

        S_BIT_EA,
        S_BIT_EXEC,

        S_SGL_EA,
        S_SGL_EXEC,

        S_SHIFT_EA,
        S_SHIFT_EXEC,

        S_BCC_EXT,
        S_DBCC_EXT,
        S_JMP_EA,
        S_JSR_PUSH,
        S_RTS_POP,
        S_RTR_SR,
        S_RTR_PC,
        S_RTE_SR,
        S_RTE_PC,
        S_PEA_EA,
        S_LEA_EA,
        S_LINK_EXT,
        S_LINK_PUSH,
        S_UNLK_POP,

        S_MOVEM_EXT,
        S_MOVEM_EA,
        S_MOVEM_LOOP,
        S_MOVEM_RD_DONE,
        S_MOVEM_WR_DONE,

        S_MOVEP_EXT,
        S_MOVEP_STEP,
        S_MOVEP_CAP,

        S_CHK_EA,
        S_CHK_EXEC,

        S_BCD_STEP,
        S_DIV_LOOP,
        S_MOVEC_EXT,
        S_RTD_EXT,
        S_RTE_FMT,
        S_MOVES_EXT,
        S_MOVES_EXEC,
        S_BCC_L_HI,
        S_BCC_L_LO,
        S_LINKL_HI,
        S_LINKL_LO,
        S_LINKL_PUSH,
        S_MULDIVL_EXT,
        S_MULDIVL_EXEC,
        S_DIV32_LOOP,
        S_PMMU_EXT,
        S_PMMU_EXEC,
        S_PMMU_RD2,
        S_PMMU_WR2,
        S_M16_EXT,
        S_M16_HI,
        S_M16_LO,
        S_M16_RD,
        S_M16_WR,
        S_LPSTOP_EXT,
        S_LPSTOP_IMM,

        S_EXC_START,
        S_EXC_PUSH,
        S_EXC_VEC_RD,
        S_EXC_FINISH,

        S_FINISH,
        S_DONE
    } state_e;

    state_e state;
    state_e ret_ea;
    state_e ret_mrd;
    state_e ret_mwr;
    state_e ret_ext;

    // Bus outputs (full 32-bit address bus on MC68020)
    assign bus_addr   = mem_addr;
    assign bus_data_o = mem_wdata[15:0];
    assign bus_we     = mem_we_q;
    assign bus_bwe    = mem_bwe_q;
    assign vma_o      = 1'b1;
    assign fc_o       = moves_active ? fc_q : {sr[FS], 2'b01};
    assign halted_o   = halted_q;

    // Unused tie-offs for clean lint
    wire _unused_ok = ^{ipl_n, ir_pc_hi, mem_is_hi, mem_err, src_ea, imm_val, div32_64};

    // ---------------- Register helpers ----------------
    function automatic logic [31:0] get_a(input logic [2:0] r, input logic s_flag);
        if (r == 3'd7) get_a = s_flag ? (sr[FM] ? msp : ssp) : usp;
        else           get_a = a_reg[r];
    endfunction

    task automatic set_a(input logic [2:0] r, input logic [31:0] v, input logic s_flag);
        if (r == 3'd7) begin
            if (s_flag) begin
                if (sr[FM]) msp <= v;
                else        ssp <= v;
            end else begin
                usp <= v;
            end
        end else begin
            a_reg[r] <= v;
        end
    endtask

    function automatic logic [31:0] sz_bytes(input logic [1:0] sz);
        case (sz)
            2'd0:    sz_bytes = 32'd1;
            2'd1:    sz_bytes = 32'd2;
            default: sz_bytes = 32'd4;
        endcase
    endfunction

    function automatic logic [31:0] ea_step(input logic [2:0] r, input logic [1:0] sz);
        if (r == 3'd7 && sz == 2'd0) ea_step = 32'd2;
        else                         ea_step = sz_bytes(sz);
    endfunction

    function automatic logic [31:0] sext8(input logic [7:0] v);
        sext8 = {{24{v[7]}}, v};
    endfunction

    function automatic logic [31:0] sext16(input logic [15:0] v);
        sext16 = {{16{v[15]}}, v};
    endfunction

    function automatic logic [31:0] mask_sz(input logic [31:0] v, input logic [1:0] sz);
        case (sz)
            2'd0:    mask_sz = {24'h0, v[7:0]};
            2'd1:    mask_sz = {16'h0, v[15:0]};
            default: mask_sz = v;
        endcase
    endfunction

    function automatic logic sign_bit(input logic [31:0] v, input logic [1:0] sz);
        case (sz)
            2'd0:    sign_bit = v[7];
            2'd1:    sign_bit = v[15];
            default: sign_bit = v[31];
        endcase
    endfunction

    function automatic logic [31:0] merge_sz(input logic [31:0] oldv, input logic [31:0] newv, input logic [1:0] sz);
        case (sz)
            2'd0:    merge_sz = {oldv[31:8], newv[7:0]};
            2'd1:    merge_sz = {oldv[31:16], newv[15:0]};
            default: merge_sz = newv;
        endcase
    endfunction

    function automatic logic [15:0] nzvc_move(input logic [15:0] cur_sr, input logic [31:0] v, input logic [1:0] sz);
        logic [31:0] mv;
        mv = mask_sz(v, sz);
        nzvc_move = cur_sr;
        nzvc_move[FN] = sign_bit(mv, sz);
        nzvc_move[FZ] = (mv == 32'd0);
        nzvc_move[FV] = 1'b0;
        nzvc_move[FC] = 1'b0;
    endfunction

    function automatic logic cond_true(input logic [3:0] cc, input logic [15:0] cur_sr);
        logic n, z, v, c;
        n = cur_sr[FN]; z = cur_sr[FZ]; v = cur_sr[FV]; c = cur_sr[FC];
        case (cc)
            4'h0: cond_true = 1'b1;                   // T
            4'h1: cond_true = 1'b0;                   // F
            4'h2: cond_true = (~c) & (~z);            // HI
            4'h3: cond_true = c | z;                  // LS
            4'h4: cond_true = ~c;                     // CC
            4'h5: cond_true = c;                      // CS
            4'h6: cond_true = ~z;                     // NE
            4'h7: cond_true = z;                      // EQ
            4'h8: cond_true = ~v;                     // VC
            4'h9: cond_true = v;                      // VS
            4'ha: cond_true = ~n;                     // PL
            4'hb: cond_true = n;                      // MI
            4'hc: cond_true = (n == v);               // GE
            4'hd: cond_true = (n != v);               // LT
            4'he: cond_true = (~z) & (n == v);        // GT
            default: cond_true = z | (n != v);        // LE
        endcase
    endfunction

    // ALU codes
    localparam logic [3:0]
        ALU_ADD  = 4'd0,
        ALU_SUB  = 4'd1,
        ALU_CMP  = 4'd2,
        ALU_AND  = 4'd3,
        ALU_OR   = 4'd4,
        ALU_EOR  = 4'd5,
        ALU_ADDX = 4'd6,
        ALU_SUBX = 4'd7,
        ALU_NEG  = 4'd8,
        ALU_NEGX = 4'd9,
        ALU_NOT  = 4'd10,
        ALU_CLR  = 4'd11,
        ALU_TST  = 4'd12,
        ALU_MULU = 4'd13,
        ALU_MULS = 4'd14;

    // 32-bit sized add/sub/logic ALU helper
    function automatic logic [47:0] run_alu(
        input logic [3:0]  op,
        input logic [1:0]  sz,
        input logic [31:0] dst,
        input logic [31:0] src,
        input logic [15:0] cur_sr
    );
        logic [32:0] a, b, sum;
        logic [31:0] r, msk;
        logic [15:0] nsr;
        logic        sm, dm, rm, x_in, c_out, v_out;
        msk = (sz == 2'd0) ? 32'h0000_00ff : (sz == 2'd1) ? 32'h0000_ffff : 32'hffff_ffff;
        a = {1'b0, dst & msk};
        b = {1'b0, src & msk};
        nsr = cur_sr;
        x_in = cur_sr[FX];
        r = 32'd0;
        case (op)
            ALU_ADD, ALU_ADDX: begin
                sum = a + b + ((op == ALU_ADDX && x_in) ? 33'd1 : 33'd0);
                r = sum[31:0] & msk;
                c_out = (sz == 2'd0) ? sum[8] : (sz == 2'd1) ? sum[16] : sum[32];
                sm = sign_bit(src, sz); dm = sign_bit(dst, sz); rm = sign_bit(r, sz);
                v_out = (sm == dm) && (rm != dm);
                nsr[FN] = rm;
                nsr[FZ] = (op == ALU_ADDX) ? ((r == 32'd0) ? cur_sr[FZ] : 1'b0) : (r == 32'd0);
                nsr[FV] = v_out;
                nsr[FC] = c_out;
                nsr[FX] = c_out;
            end
            ALU_SUB, ALU_CMP, ALU_SUBX: begin
                sum = a - b - ((op == ALU_SUBX && x_in) ? 33'd1 : 33'd0);
                r = sum[31:0] & msk;
                c_out = (sz == 2'd0) ? sum[8] : (sz == 2'd1) ? sum[16] : sum[32];
                sm = sign_bit(src, sz); dm = sign_bit(dst, sz); rm = sign_bit(r, sz);
                v_out = (sm != dm) && (rm == sm);
                nsr[FN] = rm;
                nsr[FZ] = (op == ALU_SUBX) ? ((r == 32'd0) ? cur_sr[FZ] : 1'b0) : (r == 32'd0);
                nsr[FV] = v_out;
                nsr[FC] = c_out;
                if (op != ALU_CMP) nsr[FX] = c_out;
            end
            ALU_NEG, ALU_NEGX: begin
                sum = 33'd0 - a - ((op == ALU_NEGX && x_in) ? 33'd1 : 33'd0);
                r = sum[31:0] & msk;
                c_out = (sz == 2'd0) ? sum[8] : (sz == 2'd1) ? sum[16] : sum[32];
                dm = sign_bit(dst, sz); rm = sign_bit(r, sz);
                v_out = dm & rm;
                nsr[FN] = rm;
                nsr[FZ] = (op == ALU_NEGX) ? ((r == 32'd0) ? cur_sr[FZ] : 1'b0) : (r == 32'd0);
                nsr[FV] = v_out;
                nsr[FC] = c_out;
                nsr[FX] = c_out;
            end
            ALU_AND: begin
                r = (dst & src) & msk;
                nsr = nzvc_move(cur_sr, r, sz);
            end
            ALU_OR: begin
                r = (dst | src) & msk;
                nsr = nzvc_move(cur_sr, r, sz);
            end
            ALU_EOR: begin
                r = (dst ^ src) & msk;
                nsr = nzvc_move(cur_sr, r, sz);
            end
            ALU_NOT: begin
                r = (~dst) & msk;
                nsr = nzvc_move(cur_sr, r, sz);
            end
            ALU_CLR: begin
                r = 32'd0;
                nsr[FN] = 1'b0; nsr[FZ] = 1'b1; nsr[FV] = 1'b0; nsr[FC] = 1'b0;
            end
            ALU_TST: begin
                r = dst & msk;
                nsr = nzvc_move(cur_sr, r, sz);
            end
            default: begin
                r = dst & msk;
                nsr = cur_sr;
            end
        endcase
        run_alu = {nsr, r};
    endfunction

    // Brief extension word index calculation: base + sext8(ext[7:0]) + Xn
    function automatic logic [31:0] calc_idx(input logic [31:0] base, input logic [15:0] ext, input logic s_flag);
        logic [31:0] xn;
        if (ext[15]) xn = get_a(ext[14:12], s_flag);
        else         xn = d_reg[ext[14:12]];
        if (!ext[11]) xn = sext16(xn[15:0]);
        calc_idx = base + sext8(ext[7:0]) + xn;
    endfunction

    // Move size decode (ir[13:12]): 01=B, 11=W, 10=L
    function automatic logic [1:0] move_sz_fn(input logic [1:0] c);
        if (c == 2'b01)      move_sz_fn = 2'd0;
        else if (c == 2'b11) move_sz_fn = 2'd1;
        else                 move_sz_fn = 2'd2;
    endfunction

    // Shift/rotate helper: 1 step
    function automatic logic [47:0] shift_one(
        input logic [31:0] val,
        input logic [1:0]  sz,
        input logic [2:0]  stype,   // 0=AS, 1=LS, 2=ROX, 3=RO
        input logic        is_left,
        input logic [15:0] cur_sr
    );
        logic [31:0] msk, v, r;
        logic        msb, lsb, x, c, ov;
        logic [15:0] nsr;
        int          topb;
        msk  = (sz == 2'd0) ? 32'h0000_00ff : (sz == 2'd1) ? 32'h0000_ffff : 32'hffff_ffff;
        topb = (sz == 2'd0) ? 7 : (sz == 2'd1) ? 15 : 31;
        v    = val & msk;
        msb  = v[topb];
        lsb  = v[0];
        x    = cur_sr[FX];
        nsr  = cur_sr;
        ov   = cur_sr[FV];
        c    = 1'b0;
        r    = v;
        if (is_left) begin
            c = msb;
            case (stype)
                3'd0: begin // ASL
                    r  = (v << 1) & msk;
                    ov = ov | (r[topb] ^ msb);
                    nsr[FX] = c;
                end
                3'd1: begin // LSL
                    r  = (v << 1) & msk;
                    ov = 1'b0;
                    nsr[FX] = c;
                end
                3'd2: begin // ROXL
                    r  = ((v << 1) | {31'd0, x}) & msk;
                    ov = 1'b0;
                    nsr[FX] = c;
                end
                default: begin // ROL
                    r  = ((v << 1) | {31'd0, msb}) & msk;
                    ov = 1'b0;
                end
            endcase
        end else begin
            c = lsb;
            case (stype)
                3'd0: begin // ASR
                    r  = ((v >> 1) | (msb ? (32'h1 << topb) : 32'd0)) & msk;
                    ov = 1'b0;
                    nsr[FX] = c;
                end
                3'd1: begin // LSR
                    r  = (v >> 1) & msk;
                    ov = 1'b0;
                    nsr[FX] = c;
                end
                3'd2: begin // ROXR
                    r  = ((v >> 1) | (x ? (32'h1 << topb) : 32'd0)) & msk;
                    ov = 1'b0;
                    nsr[FX] = c;
                end
                default: begin // ROR
                    r  = ((v >> 1) | (lsb ? (32'h1 << topb) : 32'd0)) & msk;
                    ov = 1'b0;
                end
            endcase
        end
        nsr[FN] = r[topb];
        nsr[FZ] = (r == 32'd0);
        nsr[FV] = ov;
        nsr[FC] = c;
        shift_one = {nsr, r};
    endfunction

    // BCD add/sub helper (exact 68000 microcode behavior incl. non-BCD digits A-F)
    function automatic logic [47:0] run_bcd(
        input logic        is_sub,
        input logic [7:0]  dst,
        input logic [7:0]  src,
        input logic [15:0] cur_sr
    );
        logic [15:0] nsr;
        logic [8:0]  res, tmp;
        logic        x_in, c_out, hb, corrf;
        logic [7:0]  r;
        logic signed [31:0] res_lo, res_hi, diff;
        nsr    = cur_sr;
        x_in   = cur_sr[FX];
        res_lo = 32'sd0;
        res_hi = 32'sd0;
        diff   = 32'sd0;
        if (!is_sub) begin
            res = {1'b0, dst} + {1'b0, src} + {8'd0, x_in};
            tmp = res;
            hb  = ((dst[3:0] + src[3:0] + {3'd0, x_in}) > 4'd9) || ((dst[4] ^ src[4] ^ res[4]));
            corrf = 1'b0;
            if (hb) begin
                res = res + 9'd6;
                corrf = 1'b1;
            end
            c_out = res[8] || (tmp > 9'h099);
            if (c_out) res = res + 9'h060;
            // Suppress unused warning
            if (corrf && 1'b0) res = 9'd0;
            r = res[7:0];
            nsr[FN] = r[7];
            nsr[FV] = (~tmp[7]) & r[7];
            if (r != 8'h00) nsr[FZ] = 1'b0;
            nsr[FC] = c_out;
            nsr[FX] = c_out;
        end else begin
            // Exact 68000 SBCD/NBCD algorithm
            diff   = $signed({24'd0, dst}) - $signed({24'd0, src}) - (x_in ? 32'sd1 : 32'sd0);
            res_lo = $signed({28'd0, dst[3:0]}) - $signed({28'd0, src[3:0]}) - (x_in ? 32'sd1 : 32'sd0);
            res_hi = diff; // save raw diff before -6 low-nibble correction
            c_out  = 1'b0;
            if (res_lo < 32'sd0) begin
                diff = diff - 32'sd6;
            end
            if (res_hi < 32'sd0) begin
                diff  = diff - 32'sd96; // 0x60
                c_out = 1'b1;
            end
            if (diff < 32'sd0) c_out = 1'b1;
            tmp = {1'b0, dst} - {1'b0, src} - {8'd0, x_in};
            r   = diff[7:0];
            nsr[FN] = r[7];
            nsr[FV] = tmp[7] & (~r[7]);
            if (r != 8'h00) nsr[FZ] = 1'b0;
            nsr[FC] = c_out;
            nsr[FX] = c_out;
        end
        run_bcd = {nsr, 24'h0, r};
    endfunction

    // Main sequential FSM
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state       <= S_FETCH0;
            ret_ea      <= S_DONE;
            ret_mrd     <= S_DONE;
            ret_mwr     <= S_DONE;
            ret_ext     <= S_DONE;
            pc          <= 32'h0;
            op_pc       <= 32'h0;
            src_end_pc  <= 32'h0;
            sr          <= 16'h2700;
            ssp         <= 32'h0;
            usp         <= 32'h0;
            ir          <= 16'h4e71;
            ir_pc_hi    <= 16'h0;
            ext1        <= 16'h0;
            ext2        <= 16'h0;
            ea          <= 32'h0;
            src_ea      <= 32'h0;
            dst_ea      <= 32'h0;
            src_val     <= 32'h0;
            dst_val     <= 32'h0;
            res_val     <= 32'h0;
            res_sr      <= 16'h0;
            sizeb       <= 2'd1;
            ea_mode     <= 3'd0;
            ea_reg      <= 3'd0;
            ea_is_dst   <= 1'b0;
            ea_need_val <= 1'b0;
            alu_op      <= 4'd0;
            cc_code     <= 4'd0;
            mem_addr    <= 32'h0;
            mem_wdata   <= 32'h0;
            mem_size    <= 2'd1;
            mem_we_q    <= 1'b0;
            mem_bwe_q   <= 1'b0;
            mem_rdata   <= 32'h0;
            mem_is_hi   <= 1'b0;
            mem_err     <= 1'b0;
            err_addr    <= 32'h0;
            err_code    <= 16'h0;
            imm_val     <= 32'h0;
            movem_mask  <= 16'h0;
            movem_idx   <= 5'd0;
            movem_toreg <= 1'b0;
            movem_predec<= 1'b0;
            movem_ptr   <= 32'h0;
            movep_cnt   <= 3'd0;
            movep_addr  <= 32'h0;
            movep_data  <= 32'h0;
            trace_pend  <= 1'b0;
            exc_vec     <= 6'd0;
            exc_step    <= 3'd0;
            exc_grp0    <= 1'b0;
            exc_pc_save <= 32'h0;
            exc_sr_save <= 16'h0;
            exc_vec_addr<= 32'h0;
            shift_cnt   <= 32'd0;
            shift_type  <= 3'd0;
            shift_left  <= 1'b0;
            shift_mem   <= 1'b0;
            halted_q    <= 1'b0;
            div_rem_q   <= 64'd0;
            div_dvr     <= 16'd0;
            div_cnt     <= 6'd0;
            div_signed  <= 1'b0;
            div_dvd_neg <= 1'b0;
            div_dvr_neg <= 1'b0;
            vbr         <= 32'h0;
            sfc         <= 3'd0;
            dfc         <= 3'd0;
            fc_q        <= 3'd0;
            moves_active<= 1'b0;
            moves_ext   <= 16'h0;
            rte_pc_save <= 32'h0;
            msp         <= 32'h0;
            cacr        <= 32'h0;
            caar        <= 32'h0;
            muldivl_ext <= 16'h0;
            div32_rem   <= 128'd0;
            div32_dvr   <= 64'd0;
            div32_cnt   <= 7'd0;
            div32_signed<= 1'b0;
            div32_qneg  <= 1'b0;
            div32_rneg  <= 1'b0;
            div32_64      <= 1'b0;
            mmu_tc        <= 32'd0;
            mmu_srp       <= 64'd0;
            mmu_crp       <= 64'd0;
            mmu_tt0       <= 32'd0;
            mmu_tt1       <= 32'd0;
            mmu_sr        <= 16'd0;
            atc_flush_cnt <= 8'd0;
            pmmu_ext      <= 16'd0;
            pmmu_hi         <= 32'd0;
            itt0            <= 32'd0;
            itt1            <= 32'd0;
            dtt0            <= 32'd0;
            dtt1            <= 32'd0;
            urp             <= 32'd0;
            srp40           <= 32'd0;
            mmusr40         <= 32'd0;
            icache_inv_cnt  <= 8'd0;
            dcache_inv_cnt  <= 8'd0;
            dcache_push_cnt <= 8'd0;
            m16_src         <= 32'd0;
            m16_dst         <= 32'd0;
            m16_cnt         <= 3'd0;
            m16_ay          <= 3'd0;
            pcr             <= 32'h0430_0100;
            buscr           <= 32'd0;
            plpa_cnt        <= 8'd0;
            lpstop_q        <= 1'b0;
            done_o      <= 1'b0;
            for (int i = 0; i < 8; i++) d_reg[i] <= 32'h0;
            for (int i = 0; i < 7; i++) a_reg[i] <= 32'h0;
        end else begin
            // Default: single-cycle strobes off
            done_o    <= 1'b0;
            mem_we_q  <= 1'b0;
            mem_bwe_q <= 1'b0;

            case (state)
                // ================= FETCH =================
                S_FETCH0: begin
                    trace_pend <= sr[FT];
                    op_pc      <= pc;
                    mem_addr   <= pc;
                    mem_size   <= 2'd1;
                    state      <= S_FETCH1;
                end
                S_FETCH1: begin
                    ir    <= bus_data_i;
                    pc    <= pc + 32'd2;
                    state <= S_DECODE;
                end

                // ================= EXTENSION WORD FETCH =================
                S_EXT_REQ: begin
                    mem_addr <= pc;
                    mem_size <= 2'd1;
                    state    <= S_EXT_ACK;
                end
                S_EXT_ACK: begin
                    ext1  <= bus_data_i;
                    pc    <= pc + 32'd2;
                    state <= ret_ext;
                end

                // ================= MEMORY READ (big-endian) =================
                S_MRD_REQ: begin
                    // Odd-address check for W/L
                    if (mem_size != 2'd0 && mem_addr[0]) begin
                        if ((ret_mrd == S_EA_READ_DONE) && ea_mode == 3'd4 && sizeb == 2'd2 &&
                            ((ir[15:12] == 4'hd || ir[15:12] == 4'h9) && ir[8] && ir[5:4] == 2'b00)) begin
                            set_a(ea_reg, get_a(ea_reg, sr[FS]) + 32'd2, sr[FS]);
                            err_addr <= mem_addr + 32'd2;
                        end else begin
                            err_addr <= mem_addr;
                        end
                        if (ret_mrd == S_MOVEM_RD_DONE && ir[5:3] == 3'd3 && movem_toreg)
                            set_a(ir[2:0], (sizeb == 2'd2) ? (movem_ptr - 32'd2) : movem_ptr, sr[FS]);
                        err_code    <= (ir & 16'hffe0) | 16'h0010 | (sr[FS] ? 16'h0005 : 16'h0001);
                        exc_vec     <= 6'd3;
                        exc_grp0    <= 1'b1;
                        exc_pc_save <= pc - 32'd2;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else begin
                        state <= S_MRD_ACK;
                    end
                end
                S_MRD_ACK: begin
                    if (mem_size == 2'd0) begin
                        mem_rdata <= {24'h0, bus_data_i[15:8]};
                        state     <= ret_mrd;
                    end else if (mem_size == 2'd1) begin
                        mem_rdata <= {16'h0, bus_data_i};
                        state     <= ret_mrd;
                    end else begin
                        mem_rdata[31:16] <= bus_data_i;
                        mem_addr         <= mem_addr + 32'd2;
                        state            <= S_MRD_REQ2;
                    end
                end
                S_MRD_REQ2: begin
                    state <= S_MRD_ACK2;
                end
                S_MRD_ACK2: begin
                    mem_rdata[15:0] <= bus_data_i;
                    state           <= ret_mrd;
                end

                // ================= MEMORY WRITE (big-endian) =================
                S_MWR_REQ: begin
                    if (mem_size != 2'd0 && mem_addr[0]) begin
                        if (ir[15:12] <= 4'h3 && ir[8:6] == 3'd3 && mem_size == 2'd1)
                            set_a(ea_reg, get_a(ea_reg, sr[FS]) - 32'd2, sr[FS]);
                        else if (ir[15:12] <= 4'h3 && ir[8:6] == 3'd3 && mem_size == 2'd2)
                            set_a(ea_reg, get_a(ea_reg, sr[FS]) - 32'd4, sr[FS]);
                        else if (ir[15:12] <= 4'h3 && ir[8:6] == 3'd4 && mem_size == 2'd2)
                            set_a(ea_reg, get_a(ea_reg, sr[FS]) + 32'd2, sr[FS]);
                        if ((ret_mwr == S_MOVEM_WR_DONE && movem_predec && mem_size == 2'd2) ||
                            (ir[15:12] <= 4'h3 && ir[8:6] == 3'd4 && mem_size == 2'd2))
                            err_addr <= mem_addr + 32'd2;
                        else
                            err_addr <= mem_addr;
                        err_code    <= (ir & 16'hffe0) | (sr[FS] ? 16'h0005 : 16'h0001);
                        exc_vec     <= 6'd3;
                        exc_grp0    <= 1'b1;
                        exc_pc_save <= (ir[15:12] <= 4'h3 &&
                                        (ir[8:6] == 3'd4 ||
                                         ((ir[8:6] == 3'd7 && ir[11:9] == 3'd1) &&
                                          (ir[5:3] >= 3'd2 && !(ir[5:3] == 3'd7 && ir[2:0] == 3'd4)))))
                                       ? src_end_pc : (pc - 32'd2);
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else if (mem_size == 2'd0) begin
                        mem_wdata <= {24'h0, mem_wdata[7:0]};
                        mem_bwe_q <= 1'b1;
                        state     <= S_MWR_ACK;
                    end else if (mem_size == 2'd1) begin
                        mem_we_q <= 1'b1;
                        state    <= S_MWR_ACK;
                    end else begin
                        // Write upper 16 bits first
                        mem_wdata <= {16'h0, mem_wdata[31:16]};
                        dst_val   <= mem_wdata; // save full 32-bit value
                        mem_we_q  <= 1'b1;
                        state     <= S_MWR_REQ2;
                    end
                end
                S_MWR_ACK: begin
                    state <= ret_mwr;
                end
                S_MWR_REQ2: begin
                    mem_addr  <= mem_addr + 32'd2;
                    mem_wdata <= {16'h0, dst_val[15:0]};
                    mem_we_q  <= 1'b1;
                    state     <= S_MWR_ACK2;
                end
                S_MWR_ACK2: begin
                    state <= ret_mwr;
                end

                // ================= EA EVALUATION =================
                S_EA_START: begin
                    case (ea_mode)
                        3'd0: begin // Dn
                            ea <= {29'd0, ea_reg};
                            if (ea_need_val) begin
                                mem_rdata <= mask_sz(d_reg[ea_reg], sizeb);
                            end
                            state <= ret_ea;
                        end
                        3'd1: begin // An
                            ea <= {29'd0, ea_reg};
                            if (ea_need_val) begin
                                mem_rdata <= mask_sz(get_a(ea_reg, sr[FS]), sizeb);
                            end
                            state <= ret_ea;
                        end
                        3'd2: begin // (An)
                            ea    <= get_a(ea_reg, sr[FS]);
                            state <= ea_need_val ? S_EA_READ : ret_ea;
                        end
                        3'd3: begin // (An)+
                            ea <= get_a(ea_reg, sr[FS]);
                            set_a(ea_reg, get_a(ea_reg, sr[FS]) + ea_step(ea_reg, sizeb), sr[FS]);
                            state <= ea_need_val ? S_EA_READ : ret_ea;
                        end
                        3'd4: begin // -(An)
                            logic [31:0] na;
                            na = get_a(ea_reg, sr[FS]) - ea_step(ea_reg, sizeb);
                            ea <= na;
                            set_a(ea_reg, na, sr[FS]);
                            state <= ea_need_val ? S_EA_READ : ret_ea;
                        end
                        3'd5: begin // (d16, An)
                            mem_addr <= pc;
                            mem_size <= 2'd1;
                            ret_ext  <= S_EA_DISP;
                            state    <= S_EXT_ACK;
                        end
                        3'd6: begin // (d8, An, Xn)
                            mem_addr <= pc;
                            mem_size <= 2'd1;
                            ret_ext  <= S_EA_IDX;
                            state    <= S_EXT_ACK;
                        end
                        default: begin // mode 7
                            case (ea_reg)
                                3'd0: begin // xxx.W
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_EA_ABSW;
                                    state    <= S_EXT_ACK;
                                end
                                3'd1: begin // xxx.L
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_EA_ABSL1;
                                    state    <= S_EXT_ACK;
                                end
                                3'd2: begin // (d16, PC)
                                    ea       <= pc; // base is extension word address
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_EA_DISP;
                                    state    <= S_EXT_ACK;
                                end
                                3'd3: begin // (d8, PC, Xn)
                                    ea       <= pc;
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_EA_IDX;
                                    state    <= S_EXT_ACK;
                                end
                                3'd4: begin // #imm
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_EA_IMM1;
                                    state    <= S_EXT_ACK;
                                end
                                default: begin
                                    exc_vec     <= 6'd4; // illegal
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end
                            endcase
                        end
                    endcase
                end
                S_EA_DISP: begin
                    if (ea_mode == 3'd7) ea <= ea + sext16(ext1);
                    else                 ea <= get_a(ea_reg, sr[FS]) + sext16(ext1);
                    state <= ea_need_val ? S_EA_READ : ret_ea;
                end
                S_EA_IDX: begin
                    logic [31:0] base_v, xn_v;
                    base_v = (ea_mode == 3'd7) ? ea : get_a(ea_reg, sr[FS]);
                    if (ext1[15]) xn_v = get_a(ext1[14:12], sr[FS]);
                    else          xn_v = d_reg[ext1[14:12]];
                    if (!ext1[11]) xn_v = {{16{xn_v[15]}}, xn_v[15:0]};
                    xn_v  = xn_v << ext1[10:9]; // MC68020 index scale *1/*2/*4/*8
                    ea    <= base_v + {{24{ext1[7]}}, ext1[7:0]} + xn_v;
                    state <= ea_need_val ? S_EA_READ : ret_ea;
                end
                S_EA_ABSW: begin
                    ea    <= sext16(ext1);
                    state <= ea_need_val ? S_EA_READ : ret_ea;
                end
                S_EA_ABSL1: begin
                    ext2     <= ext1;
                    mem_addr <= pc;
                    mem_size <= 2'd1;
                    ret_ext  <= S_EA_ABSL2;
                    state    <= S_EXT_ACK;
                end
                S_EA_ABSL2: begin
                    ea    <= {ext2, ext1};
                    state <= ea_need_val ? S_EA_READ : ret_ea;
                end
                S_EA_IMM1: begin
                    if (sizeb == 2'd0) begin
                        mem_rdata <= {24'h0, ext1[7:0]};
                        state     <= ret_ea;
                    end else if (sizeb == 2'd1) begin
                        mem_rdata <= {16'h0, ext1};
                        state     <= ret_ea;
                    end else begin
                        ext2     <= ext1;
                        mem_addr <= pc;
                        mem_size <= 2'd1;
                        ret_ext  <= S_EA_IMM2;
                        state    <= S_EXT_ACK;
                    end
                end
                S_EA_IMM2: begin
                    mem_rdata <= {ext2, ext1};
                    state     <= ret_ea;
                end
                S_EA_READ: begin
                    mem_addr <= ea;
                    mem_size <= sizeb;
                    ret_mrd  <= S_EA_READ_DONE;
                    state    <= S_MRD_REQ;
                end
                S_EA_READ_DONE: begin
                    state <= ret_ea;
                end

                // ================= DECODE =================
                S_DECODE: begin
                    case (ir[15:12])
                        // -------- 0x1, 0x2, 0x3: MOVE / MOVEA --------
                        4'h1, 4'h2, 4'h3: begin
                            sizeb       <= move_sz_fn(ir[13:12]);
                            ea_mode     <= ir[5:3];
                            ea_reg      <= ir[2:0];
                            ea_is_dst   <= 1'b0;
                            ea_need_val <= 1'b1;
                            ret_ea      <= S_MOVE_DST;
                            state       <= S_EA_START;
                        end

                        // -------- 0x7: MOVEQ --------
                        4'h7: begin
                            if (!ir[8]) begin
                                logic [31:0] qv;
                                qv = sext8(ir[7:0]);
                                d_reg[ir[11:9]] <= qv;
                                sr              <= nzvc_move(sr, qv, 2'd2);
                                state           <= S_FINISH;
                            end else begin
                                exc_vec     <= 6'd4;
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= op_pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end
                        end

                        // -------- 0x6: Bcc / BRA / BSR (.B / .W / .L on MC68020) --------
                        4'h6: begin
                            cc_code <= ir[11:8];
                            if (ir[7:0] == 8'hff) begin
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_BCC_L_HI;
                                state    <= S_EXT_ACK;
                            end else if (ir[7:0] == 8'h00) begin
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_BCC_EXT;
                                state    <= S_EXT_ACK;
                            end else begin
                                logic [31:0] target;
                                target = op_pc + 32'd2 + sext8(ir[7:0]);
                                if (ir[11:8] == 4'h1) begin // BSR
                                    logic [31:0] sp;
                                    sp = get_a(3'd7, sr[FS]) - 32'd4;
                                    set_a(3'd7, sp, sr[FS]);
                                    mem_addr  <= sp;
                                    mem_size  <= 2'd2;
                                    mem_wdata <= pc;
                                    if (target[0]) begin
                                        err_addr    <= target;
                                        err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                                        exc_vec     <= 6'd3;
                                        exc_grp0    <= 1'b1;
                                        exc_pc_save <= target - 32'd4;
                                        exc_sr_save <= sr;
                                        ret_mwr     <= S_EXC_START;
                                    end else begin
                                        pc      <= target;
                                        ret_mwr <= S_FINISH;
                                    end
                                    state <= S_MWR_REQ;
                                end else if (cond_true(ir[11:8], sr)) begin
                                    if (target[0]) begin
                                        err_addr    <= target;
                                        err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                                        exc_vec     <= 6'd3;
                                        exc_grp0    <= 1'b1;
                                        exc_pc_save <= target - 32'd4;
                                        exc_sr_save <= sr;
                                        state       <= S_EXC_START;
                                    end else begin
                                        pc    <= target;
                                        state <= S_FINISH;
                                    end
                                end else begin
                                    state <= S_FINISH;
                                end
                            end
                        end

                        // -------- 0x5: ADDQ / SUBQ / Scc / DBcc --------
                        4'h5: begin
                            if (ir[7:6] == 2'b11) begin
                                cc_code <= ir[11:8];
                                if (ir[5:3] == 3'd1) begin // DBcc
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_DBCC_EXT;
                                    state    <= S_EXT_ACK;
                                end else begin // Scc
                                    sizeb       <= 2'd0;
                                    ea_mode     <= ir[5:3];
                                    ea_reg      <= ir[2:0];
                                    ea_is_dst   <= 1'b1;
                                    ea_need_val <= 1'b0;
                                    src_val     <= cond_true(ir[11:8], sr) ? 32'h0000_00ff : 32'h0000_0000;
                                    ret_ea      <= S_MOVE_WRITE;
                                    state       <= S_EA_START;
                                end
                            end else begin // ADDQ / SUBQ
                                logic [31:0] qv;
                                qv = (ir[11:9] == 3'd0) ? 32'd8 : {29'd0, ir[11:9]};
                                sizeb       <= ir[7:6];
                                alu_op      <= ir[8] ? ALU_SUB : ALU_ADD;
                                src_val     <= qv;
                                if (ir[5:3] == 3'd1) begin // An: always 32-bit, no flags
                                    logic [31:0] av;
                                    av = get_a(ir[2:0], sr[FS]);
                                    set_a(ir[2:0], ir[8] ? (av - qv) : (av + qv), sr[FS]);
                                    state <= S_FINISH;
                                end else begin
                                    ea_mode     <= ir[5:3];
                                    ea_reg      <= ir[2:0];
                                    ea_is_dst   <= 1'b1;
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_IMMI_EXEC;
                                    state       <= S_EA_START;
                                end
                            end
                        end

                        // -------- 0xD: ADD / ADDA / ADDX --------
                        4'hd: begin
                            if (ir[7:6] == 2'b11) begin // ADDA
                                sizeb       <= ir[8] ? 2'd2 : 2'd1;
                                alu_op      <= ALU_ADD;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[8] && (ir[5:4] == 2'b00)) begin // ADDX
                                sizeb  <= ir[7:6];
                                alu_op <= ALU_ADDX;
                                if (!ir[3]) begin // Dn, Dn
                                    logic [47:0] ares;
                                    ares = run_alu(ALU_ADDX, ir[7:6], d_reg[ir[11:9]], d_reg[ir[2:0]], sr);
                                    d_reg[ir[11:9]] <= merge_sz(d_reg[ir[11:9]], ares[31:0], ir[7:6]);
                                    sr              <= ares[47:32];
                                    state           <= S_FINISH;
                                end else begin // -(Ay), -(Ax)
                                    ea_mode     <= 3'd4;
                                    ea_reg      <= ir[2:0];
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_ALU_DST;
                                    state       <= S_EA_START;
                                end
                            end else begin // ADD
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_ADD;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= ir[8];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end
                        end

                        // -------- 0x9: SUB / SUBA / SUBX --------
                        4'h9: begin
                            if (ir[7:6] == 2'b11) begin // SUBA
                                sizeb       <= ir[8] ? 2'd2 : 2'd1;
                                alu_op      <= ALU_SUB;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[8] && (ir[5:4] == 2'b00)) begin // SUBX
                                sizeb  <= ir[7:6];
                                alu_op <= ALU_SUBX;
                                if (!ir[3]) begin // Dn, Dn
                                    logic [47:0] ares;
                                    ares = run_alu(ALU_SUBX, ir[7:6], d_reg[ir[11:9]], d_reg[ir[2:0]], sr);
                                    d_reg[ir[11:9]] <= merge_sz(d_reg[ir[11:9]], ares[31:0], ir[7:6]);
                                    sr              <= ares[47:32];
                                    state           <= S_FINISH;
                                end else begin
                                    ea_mode     <= 3'd4;
                                    ea_reg      <= ir[2:0];
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_ALU_DST;
                                    state       <= S_EA_START;
                                end
                            end else begin // SUB
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_SUB;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= ir[8];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end
                        end

                        // -------- 0xB: CMP / CMPA / CMPM / EOR --------
                        4'hb: begin
                            if (ir[7:6] == 2'b11) begin // CMPA
                                sizeb       <= ir[8] ? 2'd2 : 2'd1;
                                alu_op      <= ALU_CMP;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[8] && (ir[5:3] == 3'd1)) begin // CMPM
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_CMP;
                                ea_mode     <= 3'd3;
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_DST;
                                state       <= S_EA_START;
                            end else if (ir[8]) begin // EOR
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_EOR;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end else begin // CMP
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_CMP;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end
                        end

                        // -------- 0xC: AND / MULU / MULS / ABCD / EXG --------
                        4'hc: begin
                            if (ir[7:6] == 2'b11) begin // MULU / MULS
                                sizeb       <= 2'd1;
                                alu_op      <= ir[8] ? ALU_MULS : ALU_MULU;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[8] && (ir[7:3] == 5'b01000 || ir[7:3] == 5'b01001 || ir[7:3] == 5'b10001)) begin // EXG
                                logic [31:0] vx, vy;
                                if (ir[7:3] == 5'b01000) begin // Dx, Dy
                                    vx = d_reg[ir[11:9]]; vy = d_reg[ir[2:0]];
                                    d_reg[ir[11:9]] <= vy; d_reg[ir[2:0]] <= vx;
                                end else if (ir[7:3] == 5'b01001) begin // Ax, Ay
                                    vx = get_a(ir[11:9], sr[FS]); vy = get_a(ir[2:0], sr[FS]);
                                    set_a(ir[11:9], vy, sr[FS]); set_a(ir[2:0], vx, sr[FS]);
                                end else begin // Dx, Ay
                                    vx = d_reg[ir[11:9]]; vy = get_a(ir[2:0], sr[FS]);
                                    d_reg[ir[11:9]] <= vy; set_a(ir[2:0], vx, sr[FS]);
                                end
                                state <= S_FINISH;
                            end else if (ir[8] && (ir[5:4] == 2'b00)) begin // ABCD
                                sizeb  <= 2'd0;
                                alu_op <= 4'd0; // 0=ABCD
                                if (!ir[3]) begin
                                    logic [47:0] bres;
                                    bres = run_bcd(1'b0, d_reg[ir[11:9]][7:0], d_reg[ir[2:0]][7:0], sr);
                                    d_reg[ir[11:9]] <= {d_reg[ir[11:9]][31:8], bres[7:0]};
                                    sr              <= bres[47:32];
                                    state           <= S_FINISH;
                                end else begin
                                    ea_mode     <= 3'd4;
                                    ea_reg      <= ir[2:0];
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_BCD_STEP;
                                    state       <= S_EA_START;
                                end
                            end else begin // AND
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_AND;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= ir[8];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end
                        end

                        // -------- 0x8: OR / DIVU / DIVS / SBCD --------
                        4'h8: begin
                            if (ir[7:6] == 2'b11) begin // DIVU / DIVS
                                sizeb       <= 2'd1;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                alu_op      <= 4'd15; // marker for DIV
                                state       <= S_EA_START;
                            end else if (ir[8] && (ir[5:4] == 2'b00)) begin // SBCD
                                sizeb  <= 2'd0;
                                alu_op <= 4'd1; // 1=SBCD
                                if (!ir[3]) begin
                                    logic [47:0] bres;
                                    bres = run_bcd(1'b1, d_reg[ir[11:9]][7:0], d_reg[ir[2:0]][7:0], sr);
                                    d_reg[ir[11:9]] <= {d_reg[ir[11:9]][31:8], bres[7:0]};
                                    sr              <= bres[47:32];
                                    state           <= S_FINISH;
                                end else begin
                                    ea_mode     <= 3'd4;
                                    ea_reg      <= ir[2:0];
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_BCD_STEP;
                                    state       <= S_EA_START;
                                end
                            end else begin // OR
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_OR;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= ir[8];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_ALU_EXEC;
                                state       <= S_EA_START;
                            end
                        end

                        // -------- 0xE: Shifts / Rotates --------
                        4'he: begin
                            if (ir[7:6] == 2'b11) begin // memory shift (word, count=1)
                                sizeb       <= 2'd1;
                                shift_mem   <= 1'b1;
                                shift_type  <= {1'b0, ir[10:9]};
                                shift_left  <= ir[8];
                                shift_cnt   <= 32'd1;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SHIFT_EXEC;
                                state       <= S_EA_START;
                            end else begin // register shift
                                logic [31:0] cnt;
                                if (ir[5]) cnt = d_reg[ir[11:9]] & 32'd63;
                                else       cnt = (ir[11:9] == 3'd0) ? 32'd8 : {29'd0, ir[11:9]};
                                sizeb       <= ir[7:6];
                                shift_mem   <= 1'b0;
                                shift_type  <= {1'b0, ir[4:3]};
                                shift_left  <= ir[8];
                                shift_cnt   <= cnt;
                                dst_val     <= mask_sz(d_reg[ir[2:0]], ir[7:6]);
                                res_sr      <= sr;
                                if (cnt == 32'd0) begin
                                    logic [15:0] nsr;
                                    nsr = nzvc_move(sr, d_reg[ir[2:0]], ir[7:6]);
                                    if (ir[4:3] == 2'd2) nsr[FC] = sr[FX]; // ROX count==0: C=X
                                    sr    <= nsr;
                                    state <= S_FINISH;
                                end else if (ir[4:3] == 2'd0 && !ir[8] &&
                                             cnt > ((ir[7:6] == 2'd0) ? 32'd8 : (ir[7:6] == 2'd1) ? 32'd16 : 32'd32)) begin
                                    // ASR with count > width: fill with sign bit; X=0, C=0, V=0
                                    logic        msb;
                                    logic [31:0] fv;
                                    logic [15:0] nsr;
                                    msb = sign_bit(d_reg[ir[2:0]], ir[7:6]);
                                    fv  = msb ? 32'hffff_ffff : 32'h0000_0000;
                                    nsr = sr;
                                    nsr[FN] = msb;
                                    nsr[FZ] = ~msb;
                                    nsr[FV] = 1'b0;
                                    nsr[FC] = 1'b0;
                                    nsr[FX] = 1'b0;
                                    d_reg[ir[2:0]] <= merge_sz(d_reg[ir[2:0]], fv, ir[7:6]);
                                    sr             <= nsr;
                                    state          <= S_FINISH;
                                end else begin
                                    res_sr[FV] <= 1'b0; // cleared before ASL loop
                                    state      <= S_SHIFT_EXEC;
                                end
                            end
                        end

                        // -------- 0x0: Immediates, Bit ops, MOVEP, MOVES --------
                        4'h0: begin
                            if (ir[11:8] == 4'he && ir[7:6] != 2'b11) begin // MOVES (MC68010, privileged)
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    sizeb    <= ir[7:6];
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_MOVES_EXT;
                                    state    <= S_EXT_ACK;
                                end
                            end else if (ir[8] && (ir[5:3] == 3'd1)) begin // MOVEP
                                sizeb    <= ir[6] ? 2'd2 : 2'd1;
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_MOVEP_EXT;
                                state    <= S_EXT_ACK;
                            end else if (ir[8]) begin // dynamic bit op (Dn)
                                sizeb       <= (ir[5:3] == 3'd0) ? 2'd2 : 2'd0;
                                src_val     <= d_reg[ir[11:9]];
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_BIT_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[11:8] == 4'h8) begin // static bit op (#imm)
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_BIT_EA;
                                state    <= S_EXT_ACK;
                            end else begin // ORI / ANDI / SUBI / ADDI / EORI / CMPI
                                case (ir[11:8])
                                    4'h0: alu_op <= ALU_OR;
                                    4'h2: alu_op <= ALU_AND;
                                    4'h4: alu_op <= ALU_SUB;
                                    4'h6: alu_op <= ALU_ADD;
                                    4'ha: alu_op <= ALU_EOR;
                                    4'hc: alu_op <= ALU_CMP;
                                    default: alu_op <= ALU_OR;
                                endcase
                                if ((ir[11:8] == 4'h0 || ir[11:8] == 4'h2 || ir[11:8] == 4'ha) &&
                                    (ir[7:0] == 8'h3c || ir[7:0] == 8'h7c)) begin
                                    // to CCR / to SR
                                    if (ir[6] && !sr[FS]) begin
                                        exc_vec     <= 6'd8; // privilege violation
                                        exc_grp0    <= 1'b0;
                                        exc_pc_save <= op_pc;
                                        exc_sr_save <= sr;
                                        state       <= S_EXC_START;
                                    end else begin
                                        mem_addr <= pc;
                                        mem_size <= 2'd1;
                                        ret_ext  <= S_IMM_SR_DONE;
                                        state    <= S_EXT_ACK;
                                    end
                                end else begin
                                    sizeb       <= ir[7:6];
                                    ea_mode     <= 3'd7;
                                    ea_reg      <= 3'd4; // #imm
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_IMMI_DST;
                                    state       <= S_EA_START;
                                end
                            end
                        end

                        // -------- 0x4: Miscellaneous --------
                        4'h4: begin
                            // EXTB.L (must precede LEA since ir[8:6] == 3'b111)
                            if (ir[15:3] == 13'b0100_1001_1100_0) begin
                                logic [31:0] ev;
                                ev = sext8(d_reg[ir[2:0]][7:0]);
                                d_reg[ir[2:0]] <= ev;
                                sr             <= nzvc_move(sr, ev, 2'd2);
                                state          <= S_FINISH;
                            // LEA
                            end else if (ir[8:6] == 3'b111) begin
                                sizeb       <= 2'd2;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b0;
                                ret_ea      <= S_LEA_EA;
                                state       <= S_EA_START;
                            // CHK
                            end else if (ir[8:6] == 3'b110) begin
                                sizeb       <= 2'd1;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_CHK_EXEC;
                                state       <= S_EA_START;
                            // NOP, RESET, STOP, RTE, RTS, TRAPV, RTR
                            end else if (ir[15:4] == 12'h4e4) begin // TRAP #v
                                exc_vec     <= {2'd2, ir[3:0]}; // 32 + v
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end else if (ir[15:3] == 13'b0100_1110_0101_0) begin // LINK
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_LINK_EXT;
                                state    <= S_EXT_ACK;
                            end else if (ir[15:3] == 13'b0100_1110_0101_1) begin // UNLK
                                logic [31:0] fp;
                                fp = get_a(ir[2:0], sr[FS]);
                                mem_addr <= fp;
                                mem_size <= 2'd2;
                                set_a(3'd7, fp + 32'd4, sr[FS]);
                                ret_mrd  <= S_UNLK_POP;
                                state    <= S_MRD_REQ;
                            end else if (ir[15:4] == 12'h4e6) begin // MOVE USP
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    if (ir[3]) set_a(ir[2:0], usp, sr[FS]);
                                    else       usp <= get_a(ir[2:0], sr[FS]);
                                    state <= S_FINISH;
                                end
                            end else if (ir == 16'h4e70) begin // RESET
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    state <= S_FINISH;
                                end
                            end else if (ir == 16'h4e71) begin // NOP
                                state <= S_FINISH;
                            end else if (ir == 16'h4e73) begin // RTE
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    mem_addr <= ssp;
                                    mem_size <= 2'd1;
                                    ssp      <= ssp + 32'd2;
                                    ret_mrd  <= S_RTE_SR;
                                    state    <= S_MRD_REQ;
                                end
                            end else if (ir == 16'h4e74) begin // RTD #d16 (MC68010)
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_RTD_EXT;
                                state    <= S_EXT_ACK;
                            end else if (ir == 16'h4e7a || ir == 16'h4e7b) begin // MOVEC (MC68010, privileged)
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_MOVEC_EXT;
                                    state    <= S_EXT_ACK;
                                end
                            end else if (ir == 16'h4e75) begin // RTS
                                logic [31:0] sp;
                                sp = get_a(3'd7, sr[FS]);
                                mem_addr <= sp;
                                mem_size <= 2'd2;
                                set_a(3'd7, sp + 32'd4, sr[FS]);
                                ret_mrd  <= S_RTS_POP;
                                state    <= S_MRD_REQ;
                            end else if (ir == 16'h4e76) begin // TRAPV
                                if (sr[FV]) begin
                                    exc_vec     <= 6'd7;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    state <= S_FINISH;
                                end
                            end else if (ir == 16'h4e77) begin // RTR
                                logic [31:0] sp;
                                sp = get_a(3'd7, sr[FS]);
                                mem_addr <= sp;
                                mem_size <= 2'd1;
                                set_a(3'd7, sp + 32'd2, sr[FS]);
                                ret_mrd  <= S_RTR_SR;
                                state    <= S_MRD_REQ;
                            end else if (ir[15:6] == 10'b0100_1110_10) begin // JSR
                                sizeb       <= 2'd2;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b0;
                                ret_ea      <= S_JSR_PUSH;
                                state       <= S_EA_START;
                            end else if (ir[15:6] == 10'b0100_1110_11) begin // JMP
                                sizeb       <= 2'd2;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b0;
                                ret_ea      <= S_JMP_EA;
                                state       <= S_EA_START;
                            end else if (ir[15:3] == 13'b0100_1000_0100_0) begin // SWAP
                                logic [31:0] sv;
                                sv = {d_reg[ir[2:0]][15:0], d_reg[ir[2:0]][31:16]};
                                d_reg[ir[2:0]] <= sv;
                                sr             <= nzvc_move(sr, sv, 2'd2);
                                state          <= S_FINISH;
                            end else if (ir[15:3] == 13'b0100_1000_0100_1) begin // BKPT #0..7 (MC68010 -> illegal)
                                exc_vec     <= 6'd4;
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= op_pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end else if (ir[15:6] == 10'b0100_1000_01) begin // PEA
                                sizeb       <= 2'd2;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b0;
                                ret_ea      <= S_PEA_EA;
                                state       <= S_EA_START;
                            end else if (ir[15:3] == 13'b0100_1000_1000_0) begin // EXT.W
                                logic [31:0] ev;
                                ev = {d_reg[ir[2:0]][31:16], {8{d_reg[ir[2:0]][7]}}, d_reg[ir[2:0]][7:0]};
                                d_reg[ir[2:0]] <= ev;
                                sr             <= nzvc_move(sr, ev, 2'd1);
                                state          <= S_FINISH;
                            end else if (ir[15:3] == 13'b0100_1000_0000_1) begin // LINK.L An, #d32 (MC68020)
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_LINKL_HI;
                                state    <= S_EXT_ACK;
                            end else if (ir[15:7] == 9'b0100_1100_0) begin // MULU.L/MULS.L/DIVU.L/DIVS.L (MC68020)
                                mem_addr <= pc;
                                mem_size <= 2'd1;
                                ret_ext  <= S_MULDIVL_EXT;
                                state    <= S_EXT_ACK;
                            end else if (ir[15:3] == 13'b0100_1000_1100_0) begin // EXT.L
                                logic [31:0] ev;
                                ev = sext16(d_reg[ir[2:0]][15:0]);
                                d_reg[ir[2:0]] <= ev;
                                sr             <= nzvc_move(sr, ev, 2'd2);
                                state          <= S_FINISH;
                            end else if (ir[15:6] == 10'b0100_0000_11) begin // MOVE from SR (PRIVILEGED on MC68010)
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    sizeb       <= 2'd1;
                                    src_val     <= {16'h0, sr};
                                    ea_mode     <= ir[5:3];
                                    ea_reg      <= ir[2:0];
                                    ea_is_dst   <= 1'b1;
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_MOVE_WRITE;
                                    state       <= S_EA_START;
                                end
                            end else if (ir[15:6] == 10'b0100_0010_11) begin // MOVE from CCR (MC68010, unprivileged)
                                sizeb       <= 2'd1;
                                src_val     <= {24'h0, sr[7:0]};
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b0;
                                ret_ea      <= S_MOVE_WRITE;
                                state       <= S_EA_START;
                            end else if (ir[15:6] == 10'b0100_0100_11) begin // MOVE to CCR
                                sizeb       <= 2'd1;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SGL_EXEC;
                                alu_op      <= 4'd13; // marker: to CCR
                                state       <= S_EA_START;
                            end else if (ir[15:6] == 10'b0100_0110_11) begin // MOVE to SR
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8;
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    sizeb       <= 2'd1;
                                    ea_mode     <= ir[5:3];
                                    ea_reg      <= ir[2:0];
                                    ea_need_val <= 1'b1;
                                    ret_ea      <= S_SGL_EXEC;
                                    alu_op      <= 4'd14; // marker: to SR
                                    state       <= S_EA_START;
                                end
                            end else if (ir[15:6] == 10'b0100_1010_11) begin // TAS
                                sizeb       <= 2'd0;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                alu_op      <= 4'd15; // marker: TAS
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[15:6] == 10'b0100_1000_00) begin // NBCD
                                sizeb       <= 2'd0;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                alu_op      <= 4'd12; // marker: NBCD
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[15:8] == 8'h42) begin // CLR
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_CLR;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[15:8] == 8'h44) begin // NEG
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_NEG;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[15:8] == 8'h40) begin // NEGX
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_NEGX;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[15:8] == 8'h46) begin // NOT
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_NOT;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b1;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if (ir[15:8] == 8'h4a) begin // TST
                                sizeb       <= ir[7:6];
                                alu_op      <= ALU_TST;
                                ea_mode     <= ir[5:3];
                                ea_reg      <= ir[2:0];
                                ea_is_dst   <= 1'b0;
                                ea_need_val <= 1'b1;
                                ret_ea      <= S_SGL_EXEC;
                                state       <= S_EA_START;
                            end else if ((ir & 16'hfb80) == 16'h4880) begin // MOVEM
                                sizeb        <= ir[6] ? 2'd2 : 2'd1;
                                movem_toreg  <= ir[10];
                                movem_predec <= (!ir[10]) && (ir[5:3] == 3'd4);
                                mem_addr     <= pc;
                                mem_size     <= 2'd1;
                                ret_ext      <= S_MOVEM_EXT;
                                state        <= S_EXT_ACK;
                            end else begin
                                exc_vec     <= 6'd4; // ILLEGAL
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= op_pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end
                        end

                        // -------- 0xA / 0xF: Line A / Line F traps --------
                        4'ha: begin
                            exc_vec     <= 6'd10;
                            exc_grp0    <= 1'b0;
                            exc_pc_save <= op_pc;
                            exc_sr_save <= sr;
                            state       <= S_EXC_START;
                        end
                        4'hf: begin
                            if (ir[11:8] == 4'h4) begin // MC68040 CINVL/CINVP/CINVA / CPUSHL/CPUSHP/CPUSHA
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8; // privilege violation
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    if (ir[7]) icache_inv_cnt <= icache_inv_cnt + 8'd1;
                                    if (ir[6]) begin
                                        dcache_inv_cnt <= dcache_inv_cnt + 8'd1;
                                        if (ir[5]) dcache_push_cnt <= dcache_push_cnt + 8'd1;
                                    end
                                    state <= S_FINISH;
                                end
                            end else if (ir[11:8] == 4'h5 && ir[7:5] == 3'b000) begin // MC68040/68060 PFLUSH*
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8; // privilege violation
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    atc_flush_cnt <= atc_flush_cnt + 8'd1;
                                    state         <= S_FINISH;
                                end
                            end else if (ir[11:8] == 4'h5 && (ir[7:3] == 5'b11001 || ir[7:3] == 5'b10001)) begin // MC68060 PLPAR/PLPAW (An)
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8; // privilege violation
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    plpa_cnt <= plpa_cnt + 8'd1; // identity translation in flat model
                                    state    <= S_FINISH;
                                end
                            end else if (ir == 16'hf800) begin // MC68060 LPSTOP #imm16
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8; // privilege violation
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_LPSTOP_EXT;
                                    state    <= S_EXT_ACK;
                                end
                            end else if (ir[11:8] == 4'h6 && ir[7:3] <= 5'b00100) begin // MC68040/68060 MOVE16
                                m16_cnt <= 3'd0;
                                if (ir[7:3] == 5'b00100) begin // (Ax)+, (Ay)+
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_M16_EXT;
                                    state    <= S_EXT_ACK;
                                end else begin // absolute 32-bit address operand
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_M16_HI;
                                    state    <= S_EXT_ACK;
                                end
                            end else if (ir[11:6] == 6'b000_000) begin // MC68030 PMMU (PMOVE / PFLUSHA)
                                if (!sr[FS]) begin
                                    exc_vec     <= 6'd8; // privilege violation
                                    exc_grp0    <= 1'b0;
                                    exc_pc_save <= op_pc;
                                    exc_sr_save <= sr;
                                    state       <= S_EXC_START;
                                end else begin
                                    mem_addr <= pc;
                                    mem_size <= 2'd1;
                                    ret_ext  <= S_PMMU_EXT;
                                    state    <= S_EXT_ACK;
                                end
                            end else begin
                                exc_vec     <= 6'd11; // Line-F trap
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= op_pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end
                        end

                        default: begin
                            exc_vec     <= 6'd4;
                            exc_grp0    <= 1'b0;
                            exc_pc_save <= op_pc;
                            exc_sr_save <= sr;
                            state       <= S_EXC_START;
                        end
                    endcase
                end

                // ================= MOVE / MOVEA =================
                S_MOVE_DST: begin
                    src_val     <= mem_rdata;
                    src_ea      <= ea;
                    src_end_pc  <= pc;
                    ea_mode     <= ir[8:6];
                    ea_reg      <= ir[11:9];
                    ea_is_dst   <= 1'b1;
                    ea_need_val <= 1'b0;
                    if (ir[8:6] == 3'd1) begin // MOVEA: no flags, sext16 for .W
                        set_a(ir[11:9], (sizeb == 2'd1) ? sext16(mem_rdata[15:0]) : mem_rdata, sr[FS]);
                        state <= S_FINISH;
                    end else begin
                        sr    <= nzvc_move(sr, mem_rdata, sizeb);
                        ret_ea <= S_MOVE_WRITE;
                        state  <= S_EA_START;
                    end
                end
                S_MOVE_WRITE: begin
                    dst_ea <= ea;
                    if (ea_mode == 3'd0) begin
                        d_reg[ea_reg] <= merge_sz(d_reg[ea_reg], src_val, sizeb);
                        state         <= S_FINISH;
                    end else if (ea_mode == 3'd1) begin
                        set_a(ea_reg, (sizeb == 2'd1) ? sext16(src_val[15:0]) : src_val, sr[FS]);
                        state <= S_FINISH;
                    end else begin
                        mem_addr  <= ea;
                        mem_size  <= sizeb;
                        mem_wdata <= mask_sz(src_val, sizeb);
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end
                end

                // ================= ALU (ADD/SUB/CMP/AND/OR/EOR/MUL/DIV/ADDA/SUBA/CMPA) =================
                S_ALU_DST: begin
                    // Used by ADDX/SUBX -(Ay), -(Ax) and CMPM (Ay)+, (Ax)+
                    src_val     <= mem_rdata;
                    ea_mode     <= (alu_op == ALU_CMP) ? 3'd3 : 3'd4;
                    ea_reg      <= ir[11:9];
                    ea_need_val <= 1'b1;
                    ret_ea      <= S_IMMI_EXEC;
                    state       <= S_EA_START;
                end
                S_ALU_EXEC: begin
                    logic [47:0] ares;
                    if ((ir[15:12] == 4'hd || ir[15:12] == 4'h9 || ir[15:12] == 4'hb) && ir[7:6] == 2'b11) begin
                        // ADDA / SUBA / CMPA
                        logic [31:0] sv, av;
                        sv = (ir[8]) ? mem_rdata : sext16(mem_rdata[15:0]);
                        av = get_a(ir[11:9], sr[FS]);
                        if (ir[15:12] == 4'hb) begin // CMPA sets flags (32-bit)
                            ares = run_alu(ALU_CMP, 2'd2, av, sv, sr);
                            sr   <= ares[47:32];
                        end else begin
                            set_a(ir[11:9], (ir[15:12] == 4'hd) ? (av + sv) : (av - sv), sr[FS]);
                        end
                        state <= S_FINISH;
                    end else if (alu_op == ALU_MULU) begin
                        logic [31:0] prod;
                        prod = {16'h0, d_reg[ir[11:9]][15:0]} * {16'h0, mem_rdata[15:0]};
                        d_reg[ir[11:9]] <= prod;
                        sr              <= nzvc_move(sr, prod, 2'd2);
                        state           <= S_FINISH;
                    end else if (alu_op == ALU_MULS) begin
                        logic signed [31:0] sprod;
                        sprod = $signed(d_reg[ir[11:9]][15:0]) * $signed(mem_rdata[15:0]);
                        d_reg[ir[11:9]] <= sprod;
                        sr              <= nzvc_move(sr, sprod, 2'd2);
                        state           <= S_FINISH;
                    end else if (alu_op == 4'd15) begin // DIVU / DIVS
                        logic [31:0] dvd, dvr;
                        dvd = d_reg[ir[11:9]];
                        dvr = {16'h0, mem_rdata[15:0]};
                        if (dvr[15:0] == 16'h0) begin
                            exc_vec     <= 6'd5; // divide by zero
                            exc_grp0    <= 1'b0;
                            exc_pc_save <= (!ir[8]) ? op_pc : pc;
                            exc_sr_save <= sr & 16'hfff0;
                            sr          <= sr & 16'hfff0;
                            state       <= S_EXC_START;
                        end else begin // iterative restoring DIVU / DIVS
                            logic [31:0] ad, av;
                            if (!ir[8]) begin // DIVU
                                ad          = dvd;
                                av          = dvr;
                                div_signed  <= 1'b0;
                                div_dvd_neg <= 1'b0;
                                div_dvr_neg <= 1'b0;
                            end else begin // DIVS
                                ad          = dvd[31] ? (32'd0 - dvd) : dvd;
                                av          = mem_rdata[15] ? (32'd0 - {16'h0, mem_rdata[15:0]}) : {16'h0, mem_rdata[15:0]};
                                div_signed  <= 1'b1;
                                div_dvd_neg <= dvd[31];
                                div_dvr_neg <= mem_rdata[15];
                            end
                            // Wait: handle mem_rdata = 16'h8000 (-32768) cleanly with 17-bit compare in loop
                            div_rem_q <= {32'd0, ad};
                            div_dvr   <= av[15:0];
                            div_cnt   <= 6'd32;
                            state     <= S_DIV_LOOP;
                        end
                    end else if (!ea_is_dst) begin // EA -> Dn
                        ares = run_alu(alu_op, sizeb, d_reg[ir[11:9]], mem_rdata, sr);
                        sr   <= ares[47:32];
                        if (alu_op != ALU_CMP)
                            d_reg[ir[11:9]] <= merge_sz(d_reg[ir[11:9]], ares[31:0], sizeb);
                        state <= S_FINISH;
                    end else begin // Dn -> EA
                        ares = run_alu(alu_op, sizeb, mem_rdata, d_reg[ir[11:9]], sr);
                        sr   <= ares[47:32];
                        if (ea_mode == 3'd0) begin
                            d_reg[ea_reg] <= merge_sz(d_reg[ea_reg], ares[31:0], sizeb);
                            state         <= S_FINISH;
                        end else begin
                            mem_addr  <= ea;
                            mem_size  <= sizeb;
                            mem_wdata <= mask_sz(ares[31:0], sizeb);
                            ret_mwr   <= S_FINISH;
                            state     <= S_MWR_REQ;
                        end
                    end
                end

                // ================= IMMEDIATE ALU (ADDI/SUBI/CMPI/ANDI/ORI/EORI/ADDQ/SUBQ/ADDX/SUBX/CMPM) =================
                S_IMMI_DST: begin
                    src_val     <= mem_rdata;
                    ea_mode     <= ir[5:3];
                    ea_reg      <= ir[2:0];
                    ea_is_dst   <= (alu_op != ALU_CMP);
                    ea_need_val <= 1'b1;
                    ret_ea      <= S_IMMI_EXEC;
                    state       <= S_EA_START;
                end
                S_IMMI_EXEC: begin
                    logic [47:0] ares;
                    ares = run_alu(alu_op, sizeb, mem_rdata, src_val, sr);
                    sr   <= ares[47:32];
                    if (alu_op == ALU_CMP) begin
                        state <= S_FINISH;
                    end else if (ea_mode == 3'd0) begin
                        d_reg[ea_reg] <= merge_sz(d_reg[ea_reg], ares[31:0], sizeb);
                        state         <= S_FINISH;
                    end else begin
                        mem_addr  <= ea;
                        mem_size  <= sizeb;
                        mem_wdata <= mask_sz(ares[31:0], sizeb);
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end
                end
                S_IMM_SR_DONE: begin
                    logic [15:0] v, nsr;
                    v = ir[6] ? ext1 : {8'h0, ext1[7:0]};
                    case (ir[11:8])
                        4'h0: nsr = sr | v;
                        4'h2: nsr = ir[6] ? (sr & v) : ((sr & 16'hff00) | (sr & v));
                        default: nsr = sr ^ v;
                    endcase
                    sr    <= ir[6] ? (nsr & SR_MASK) : ((sr & 16'hff00) | (nsr & 16'h001f));
                    state <= S_FINISH;
                end

                // ================= SINGLE-OPERAND (CLR/NOT/NEG/NEGX/TST/TAS/NBCD/MOVE to CCR/SR) =================
                S_SGL_EXEC: begin
                    if (ir[15:6] == 10'b0100_0100_11) begin // MOVE to CCR
                        sr    <= (sr & 16'hff00) | (mem_rdata[15:0] & 16'h001f);
                        state <= S_FINISH;
                    end else if (ir[15:6] == 10'b0100_0110_11) begin // MOVE to SR
                        sr    <= mem_rdata[15:0] & SR_MASK;
                        state <= S_FINISH;
                    end else if (ir[15:6] == 10'b0100_1010_11) begin // TAS
                        sr <= nzvc_move(sr, mem_rdata, 2'd0);
                        if (ea_mode == 3'd0) begin
                            d_reg[ea_reg] <= {d_reg[ea_reg][31:8], mem_rdata[7:0] | 8'h80};
                            state         <= S_FINISH;
                        end else begin
                            mem_addr  <= ea;
                            mem_size  <= 2'd0;
                            mem_wdata <= {24'h0, mem_rdata[7:0] | 8'h80};
                            ret_mwr   <= S_FINISH;
                            state     <= S_MWR_REQ;
                        end
                    end else if (ir[15:6] == 10'b0100_1000_00) begin // NBCD
                        logic [47:0] bres;
                        bres = run_bcd(1'b1, 8'h00, mem_rdata[7:0], sr);
                        sr   <= bres[47:32];
                        if (ea_mode == 3'd0) begin
                            d_reg[ea_reg] <= {d_reg[ea_reg][31:8], bres[7:0]};
                            state         <= S_FINISH;
                        end else begin
                            mem_addr  <= ea;
                            mem_size  <= 2'd0;
                            mem_wdata <= {24'h0, bres[7:0]};
                            ret_mwr   <= S_FINISH;
                            state     <= S_MWR_REQ;
                        end
                    end else begin
                        logic [47:0] ares;
                        ares = run_alu(alu_op, sizeb, mem_rdata, 32'd0, sr);
                        sr   <= ares[47:32];
                        if (alu_op == ALU_TST) begin
                            state <= S_FINISH;
                        end else if (ea_mode == 3'd0) begin
                            d_reg[ea_reg] <= merge_sz(d_reg[ea_reg], ares[31:0], sizeb);
                            state         <= S_FINISH;
                        end else begin
                            mem_addr  <= ea;
                            mem_size  <= sizeb;
                            mem_wdata <= mask_sz(ares[31:0], sizeb);
                            ret_mwr   <= S_FINISH;
                            state     <= S_MWR_REQ;
                        end
                    end
                end

                // ================= BIT OPS (BTST/BCHG/BCLR/BSET) =================
                S_BIT_EA: begin
                    src_val     <= {24'h0, ext1[7:0]};
                    sizeb       <= (ir[5:3] == 3'd0) ? 2'd2 : 2'd0;
                    ea_mode     <= ir[5:3];
                    ea_reg      <= ir[2:0];
                    ea_is_dst   <= (ir[7:6] != 2'b00);
                    ea_need_val <= 1'b1;
                    ret_ea      <= S_BIT_EXEC;
                    state       <= S_EA_START;
                end
                S_BIT_EXEC: begin
                    logic [4:0]  bnum;
                    logic [31:0] bitm, nv;
                    bnum   = (ea_mode == 3'd0) ? src_val[4:0] : {2'b00, src_val[2:0]};
                    bitm   = 32'd1 << bnum;
                    sr[FZ] <= ((mem_rdata & bitm) == 32'd0);
                    case (ir[7:6])
                        2'b01: nv = mem_rdata ^ bitm;  // BCHG
                        2'b10: nv = mem_rdata & ~bitm; // BCLR
                        2'b11: nv = mem_rdata | bitm;  // BSET
                        default: nv = mem_rdata;       // BTST
                    endcase
                    if (ir[7:6] == 2'b00) begin
                        state <= S_FINISH;
                    end else if (ea_mode == 3'd0) begin
                        d_reg[ea_reg] <= nv;
                        state         <= S_FINISH;
                    end else begin
                        mem_addr  <= ea;
                        mem_size  <= 2'd0;
                        mem_wdata <= {24'h0, nv[7:0]};
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end
                end

                // ================= SHIFTS / ROTATES =================
                S_SHIFT_EXEC: begin
                    if (shift_mem && shift_cnt == 32'd1) begin
                        // First entry for memory shift: seed dst_val/res_sr
                        logic [47:0] sh;
                        sh = shift_one(mem_rdata, 2'd1, shift_type[2:0], shift_left, sr & 16'hfffd);
                        sr        <= sh[47:32];
                        mem_addr  <= ea;
                        mem_size  <= 2'd1;
                        mem_wdata <= {16'h0, sh[15:0]};
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end else if (shift_cnt != 32'd0) begin
                        logic [47:0] sh;
                        sh = shift_one(dst_val, sizeb, shift_type[2:0], shift_left, res_sr);
                        dst_val   <= sh[31:0];
                        res_sr    <= sh[47:32];
                        shift_cnt <= shift_cnt - 32'd1;
                        if (shift_cnt == 32'd1) begin
                            d_reg[ir[2:0]] <= merge_sz(d_reg[ir[2:0]], sh[31:0], sizeb);
                            sr             <= sh[47:32];
                            state          <= S_FINISH;
                        end
                    end else begin
                        state <= S_FINISH;
                    end
                end

                // ================= BCD (predecrement) =================
                S_BCD_STEP: begin
                    src_val     <= mem_rdata;
                    ea_mode     <= 3'd4;
                    ea_reg      <= ir[11:9];
                    ea_need_val <= 1'b1;
                    ret_ea      <= S_IMMI_EXEC; // handle below? Use dedicated inline!
                    // Actually handle ABCD/SBCD writeback cleanly:
                    if (alu_op == 4'd0 || alu_op == 4'd1) begin
                        ret_ea <= S_ALU_WB;
                    end
                    state <= S_EA_START;
                end
                S_ALU_WB: begin
                    logic [47:0] bres;
                    bres      = run_bcd(alu_op[0], mem_rdata[7:0], src_val[7:0], sr);
                    sr        <= bres[47:32];
                    mem_addr  <= ea;
                    mem_size  <= 2'd0;
                    mem_wdata <= {24'h0, bres[7:0]};
                    ret_mwr   <= S_FINISH;
                    state     <= S_MWR_REQ;
                end

                // ================= ITERATIVE DIVIDER (DIVU / DIVS) =================
                S_DIV_LOOP: begin
                    logic [63:0] sh;
                    logic [31:0] dvr32;
                    logic        qbit;
                    sh    = {div_rem_q[62:0], 1'b0};
                    dvr32 = (div_signed && div_dvr_neg && div_dvr == 16'h0000) ? 32'd0 :
                            (div_signed && div_dvr == 16'h8000) ? 32'h0000_8000 : {16'h0, div_dvr};
                    if (sh[63:32] >= dvr32) begin
                        sh[63:32] = sh[63:32] - dvr32;
                        qbit      = 1'b1;
                    end else begin
                        qbit = 1'b0;
                    end
                    sh[0] = qbit;
                    if (div_cnt == 6'd1) begin
                        if (!div_signed) begin
                            if (sh[31:16] != 16'h0000) begin
                                sr[FV] <= 1'b1;
                                sr[FC] <= 1'b0;
                            end else begin
                                d_reg[ir[11:9]] <= {sh[47:32], sh[15:0]};
                                sr              <= nzvc_move(sr, {16'h0, sh[15:0]}, 2'd1);
                            end
                        end else begin
                            logic qneg;
                            logic [31:0] qmag, rmag, qout, rout;
                            logic ovf;
                            qneg = div_dvd_neg ^ div_dvr_neg;
                            qmag = sh[31:0];
                            rmag = sh[63:32];
                            ovf  = qneg ? (qmag > 32'h0000_8000) : (qmag > 32'h0000_7fff);
                            if (ovf) begin
                                sr[FV] <= 1'b1;
                                sr[FC] <= 1'b0;
                            end else begin
                                qout = qneg ? (32'd0 - qmag) : qmag;
                                rout = div_dvd_neg ? (32'd0 - rmag) : rmag;
                                d_reg[ir[11:9]] <= {rout[15:0], qout[15:0]};
                                sr              <= nzvc_move(sr, {16'h0, qout[15:0]}, 2'd1);
                            end
                        end
                        state <= S_FINISH;
                    end else begin
                        div_rem_q <= sh;
                        div_cnt   <= div_cnt - 6'd1;
                    end
                end

                // ================= FLOW =================
                S_BCC_EXT: begin
                    logic [31:0] target;
                    target = op_pc + 32'd2 + sext16(ext1);
                    if (cc_code == 4'h1) begin // BSR.W
                        logic [31:0] sp;
                        sp = get_a(3'd7, sr[FS]) - 32'd4;
                        set_a(3'd7, sp, sr[FS]);
                        mem_addr  <= sp;
                        mem_size  <= 2'd2;
                        mem_wdata <= pc;
                        if (target[0]) begin
                            err_addr    <= target;
                            err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                            exc_vec     <= 6'd3;
                            exc_grp0    <= 1'b1;
                            exc_pc_save <= target - 32'd4;
                            exc_sr_save <= sr;
                            ret_mwr     <= S_EXC_START;
                        end else begin
                            pc      <= target;
                            ret_mwr <= S_FINISH;
                        end
                        state <= S_MWR_REQ;
                    end else if (cond_true(cc_code, sr)) begin
                        if (target[0]) begin
                            err_addr    <= target;
                            err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                            exc_vec     <= 6'd3;
                            exc_grp0    <= 1'b1;
                            exc_pc_save <= target - 32'd4;
                            exc_sr_save <= sr;
                            state       <= S_EXC_START;
                        end else begin
                            pc    <= target;
                            state <= S_FINISH;
                        end
                    end else begin
                        state <= S_FINISH;
                    end
                end
                S_DBCC_EXT: begin
                    if (!cond_true(cc_code, sr)) begin
                        logic [15:0] cnt;
                        logic [31:0] target;
                        cnt    = d_reg[ir[2:0]][15:0] - 16'd1;
                        target = op_pc + 32'd2 + sext16(ext1);
                        d_reg[ir[2:0]] <= {d_reg[ir[2:0]][31:16], cnt};
                        if (cnt != 16'hffff) begin
                            if (target[0]) begin
                                err_addr    <= target;
                                err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                                exc_vec     <= 6'd3;
                                exc_grp0    <= 1'b1;
                                exc_pc_save <= target - 32'd4;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end else begin
                                pc    <= target;
                                state <= S_FINISH;
                            end
                        end else begin
                            state <= S_FINISH;
                        end
                    end else begin
                        state <= S_FINISH;
                    end
                end
                S_JMP_EA: begin
                    if (ea[0]) begin
                        err_addr    <= ea;
                        err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                        exc_vec     <= 6'd3;
                        exc_grp0    <= 1'b1;
                        exc_pc_save <= ea - 32'd4;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else begin
                        pc    <= ea;
                        state <= S_FINISH;
                    end
                end
                S_JSR_PUSH: begin
                    if (ea[0]) begin
                        err_addr    <= ea;
                        err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                        exc_vec     <= 6'd3;
                        exc_grp0    <= 1'b1;
                        exc_pc_save <= ea - 32'd4;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else begin
                        logic [31:0] sp;
                        sp = get_a(3'd7, sr[FS]) - 32'd4;
                        set_a(3'd7, sp, sr[FS]);
                        mem_addr  <= sp;
                        mem_size  <= 2'd2;
                        mem_wdata <= pc;
                        pc        <= ea;
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end
                end
                S_RTS_POP: begin
                    if (mem_rdata[0]) begin
                        err_addr    <= mem_rdata;
                        err_code    <= (ir & 16'hffe0) | 16'h001a | (sr[FS] ? 16'h0004 : 16'h0000);
                        exc_vec     <= 6'd3;
                        exc_grp0    <= 1'b1;
                        exc_pc_save <= mem_rdata - 32'd4;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else begin
                        pc    <= mem_rdata;
                        state <= S_FINISH;
                    end
                end
                S_RTR_SR: begin
                    logic [31:0] sp;
                    sr <= (sr & 16'hff00) | (mem_rdata[15:0] & 16'h001f);
                    sp = get_a(3'd7, sr[FS]);
                    mem_addr <= sp;
                    mem_size <= 2'd2;
                    set_a(3'd7, sp + 32'd4, sr[FS]);
                    ret_mrd  <= S_RTS_POP;
                    state    <= S_MRD_REQ;
                end
                S_RTE_SR: begin
                    exc_sr_save <= mem_rdata[15:0] & SR_MASK;
                    mem_addr    <= ssp;
                    mem_size    <= 2'd2;
                    ssp         <= ssp + 32'd4;
                    ret_mrd     <= S_RTE_PC;
                    state       <= S_MRD_REQ;
                end
                S_RTE_PC: begin
                    rte_pc_save <= mem_rdata;
                    mem_addr    <= ssp;
                    mem_size    <= 2'd1;
                    ssp         <= ssp + 32'd2;
                    ret_mrd     <= S_RTE_FMT;
                    state       <= S_MRD_REQ;
                end
                S_RTE_FMT: begin
                    if (mem_rdata[15:12] != 4'h0) begin
                        // Format Error (vector 14) — restore SSP to pre-RTE frame
                        ssp         <= ssp - 32'd8;
                        exc_vec     <= 6'd14;
                        exc_grp0    <= 1'b0;
                        exc_pc_save <= op_pc;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else if (rte_pc_save[0]) begin
                        err_addr    <= rte_pc_save;
                        err_code    <= (ir & 16'hffe0) | 16'h001a | (exc_sr_save[FS] ? 16'h0004 : 16'h0000);
                        exc_vec     <= 6'd3;
                        exc_grp0    <= 1'b1;
                        exc_pc_save <= rte_pc_save - 32'd4;
                        sr          <= exc_sr_save;
                        state       <= S_EXC_START;
                    end else begin
                        sr    <= exc_sr_save;
                        pc    <= rte_pc_save;
                        state <= S_FINISH;
                    end
                end
                // ================= MC68010/68020: MOVEC / RTD / MOVES =================
                S_MOVEC_EXT: begin
                    logic [31:0] rv;
                    logic [2:0]  rn;
                    rn = ext1[14:12];
                    rv = ext1[15] ? get_a(rn, sr[FS]) : d_reg[rn];
                    if (!ir[0]) begin // Rc -> Rn
                        case (ext1[11:0])
                            12'h000: begin
                                if (ext1[15]) set_a(rn, {29'd0, sfc}, sr[FS]);
                                else          d_reg[rn] <= {29'd0, sfc};
                                state <= S_FINISH;
                            end
                            12'h001: begin
                                if (ext1[15]) set_a(rn, {29'd0, dfc}, sr[FS]);
                                else          d_reg[rn] <= {29'd0, dfc};
                                state <= S_FINISH;
                            end
                            12'h002: begin
                                if (ext1[15]) set_a(rn, cacr, sr[FS]);
                                else          d_reg[rn] <= cacr;
                                state <= S_FINISH;
                            end
                            12'h003: begin
                                if (ext1[15]) set_a(rn, mmu_tc, sr[FS]);
                                else          d_reg[rn] <= mmu_tc;
                                state <= S_FINISH;
                            end
                            12'h004: begin
                                if (ext1[15]) set_a(rn, itt0, sr[FS]);
                                else          d_reg[rn] <= itt0;
                                state <= S_FINISH;
                            end
                            12'h005: begin
                                if (ext1[15]) set_a(rn, itt1, sr[FS]);
                                else          d_reg[rn] <= itt1;
                                state <= S_FINISH;
                            end
                            12'h006: begin
                                if (ext1[15]) set_a(rn, dtt0, sr[FS]);
                                else          d_reg[rn] <= dtt0;
                                state <= S_FINISH;
                            end
                            12'h007: begin
                                if (ext1[15]) set_a(rn, dtt1, sr[FS]);
                                else          d_reg[rn] <= dtt1;
                                state <= S_FINISH;
                            end
                            12'h008: begin // MC68060 BUSCR
                                if (ext1[15]) set_a(rn, buscr, sr[FS]);
                                else          d_reg[rn] <= buscr;
                                state <= S_FINISH;
                            end
                            12'h800: begin
                                if (ext1[15]) set_a(rn, usp, sr[FS]);
                                else          d_reg[rn] <= usp;
                                state <= S_FINISH;
                            end
                            12'h801: begin
                                if (ext1[15]) set_a(rn, vbr, sr[FS]);
                                else          d_reg[rn] <= vbr;
                                state <= S_FINISH;
                            end
                            12'h806: begin
                                if (ext1[15]) set_a(rn, urp, sr[FS]);
                                else          d_reg[rn] <= urp;
                                state <= S_FINISH;
                            end
                            12'h807: begin
                                if (ext1[15]) set_a(rn, srp40, sr[FS]);
                                else          d_reg[rn] <= srp40;
                                state <= S_FINISH;
                            end
                            12'h808: begin // MC68060 PCR
                                if (ext1[15]) set_a(rn, pcr, sr[FS]);
                                else          d_reg[rn] <= pcr;
                                state <= S_FINISH;
                            end
                            default: begin
                                exc_vec     <= 6'd4;
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= op_pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end
                        endcase
                    end else begin // Rn -> Rc
                        case (ext1[11:0])
                            12'h000: begin sfc     <= rv[2:0]; state <= S_FINISH; end
                            12'h001: begin dfc     <= rv[2:0]; state <= S_FINISH; end
                            12'h002: begin cacr    <= rv;      state <= S_FINISH; end
                            12'h003: begin mmu_tc  <= rv;      state <= S_FINISH; end
                            12'h004: begin itt0    <= rv;      state <= S_FINISH; end
                            12'h005: begin itt1    <= rv;      state <= S_FINISH; end
                            12'h006: begin dtt0    <= rv;      state <= S_FINISH; end
                            12'h007: begin dtt1    <= rv;      state <= S_FINISH; end
                            12'h008: begin buscr   <= rv;      state <= S_FINISH; end
                            12'h800: begin usp     <= rv;      state <= S_FINISH; end
                            12'h801: begin vbr     <= rv;      state <= S_FINISH; end
                            12'h806: begin urp     <= rv;      state <= S_FINISH; end
                            12'h807: begin srp40   <= rv;      state <= S_FINISH; end
                            12'h808: begin pcr     <= {pcr[31:8], rv[7:0] & 8'h83}; state <= S_FINISH; end
                            default: begin
                                exc_vec     <= 6'd4;
                                exc_grp0    <= 1'b0;
                                exc_pc_save <= op_pc;
                                exc_sr_save <= sr;
                                state       <= S_EXC_START;
                            end
                        endcase
                    end
                end
                S_RTD_EXT: begin
                    logic [31:0] sp;
                    sp = get_a(3'd7, sr[FS]);
                    mem_addr <= sp;
                    mem_size <= 2'd2;
                    set_a(3'd7, sp + 32'd4 + sext16(ext1), sr[FS]);
                    ret_mrd  <= S_RTS_POP;
                    state    <= S_MRD_REQ;
                end
                S_MOVES_EXT: begin
                    moves_ext    <= ext1;
                    moves_active <= 1'b1;
                    fc_q         <= ext1[11] ? dfc : sfc;
                    ea_mode      <= ir[5:3];
                    ea_reg       <= ir[2:0];
                    ea_is_dst    <= ext1[11];
                    ea_need_val  <= ~ext1[11];
                    ret_ea       <= S_MOVES_EXEC;
                    state        <= S_EA_START;
                end
                S_MOVES_EXEC: begin
                    logic [2:0] rn;
                    logic [31:0] rv;
                    rn = moves_ext[14:12];
                    if (moves_ext[11]) begin // Rn -> EA (using DFC)
                        rv = moves_ext[15] ? get_a(rn, sr[FS]) : d_reg[rn];
                        mem_addr  <= ea;
                        mem_size  <= sizeb;
                        mem_wdata <= mask_sz(rv, sizeb);
                        fc_q      <= dfc;
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end else begin // EA -> Rn (using SFC)
                        if (moves_ext[15]) begin
                            set_a(rn, (sizeb == 2'd0) ? sext8(mem_rdata[7:0]) :
                                      (sizeb == 2'd1) ? sext16(mem_rdata[15:0]) : mem_rdata, sr[FS]);
                        end else begin
                            d_reg[rn] <= merge_sz(d_reg[rn], mem_rdata, sizeb);
                        end
                        state <= S_FINISH;
                    end
                end
                // ================= MC68020: Bcc.L / LINK.L / MULU.L / MULS.L / DIVU.L / DIVS.L =================
                S_BCC_L_HI: begin
                    ext2     <= ext1;
                    mem_addr <= pc;
                    mem_size <= 2'd1;
                    ret_ext  <= S_BCC_L_LO;
                    state    <= S_EXT_ACK;
                end
                S_BCC_L_LO: begin
                    logic [31:0] target;
                    target = op_pc + 32'd2 + {ext2, ext1};
                    if (cc_code == 4'h1) begin // BSR.L
                        logic [31:0] sp;
                        sp = get_a(3'd7, sr[FS]) - 32'd4;
                        set_a(3'd7, sp, sr[FS]);
                        mem_addr  <= sp;
                        mem_size  <= 2'd2;
                        mem_wdata <= pc;
                        pc        <= target;
                        ret_mwr   <= S_FINISH;
                        state     <= S_MWR_REQ;
                    end else if (cond_true(cc_code, sr)) begin
                        pc    <= target;
                        state <= S_FINISH;
                    end else begin
                        state <= S_FINISH;
                    end
                end
                S_LINKL_HI: begin
                    ext2     <= ext1;
                    mem_addr <= pc;
                    mem_size <= 2'd1;
                    ret_ext  <= S_LINKL_LO;
                    state    <= S_EXT_ACK;
                end
                S_LINKL_LO: begin
                    logic [31:0] sp;
                    sp = get_a(3'd7, sr[FS]) - 32'd4;
                    set_a(3'd7, sp, sr[FS]);
                    mem_addr  <= sp;
                    mem_size  <= 2'd2;
                    mem_wdata <= (ir[2:0] == 3'd7) ? sp : get_a(ir[2:0], sr[FS]);
                    ret_mwr   <= S_LINKL_PUSH;
                    state     <= S_MWR_REQ;
                end
                S_LINKL_PUSH: begin
                    logic [31:0] sp;
                    sp = get_a(3'd7, sr[FS]);
                    set_a(ir[2:0], sp, sr[FS]);
                    set_a(3'd7, sp + {ext2, ext1}, sr[FS]);
                    state <= S_FINISH;
                end
                S_MULDIVL_EXT: begin
                    muldivl_ext <= ext1;
                    sizeb       <= 2'd2;
                    ea_mode     <= ir[5:3];
                    ea_reg      <= ir[2:0];
                    ea_need_val <= 1'b1;
                    ret_ea      <= S_MULDIVL_EXEC;
                    state       <= S_EA_START;
                end
                S_MULDIVL_EXEC: begin
                    logic [2:0] dl, dh;
                    dl = muldivl_ext[14:12];
                    dh = muldivl_ext[2:0];
                    if (!ir[6]) begin // MULU.L / MULS.L
                        if (!muldivl_ext[11]) begin // unsigned
                            logic [63:0] prod;
                            prod = {32'd0, d_reg[dl]} * {32'd0, mem_rdata};
                            d_reg[dl] <= prod[31:0];
                            if (muldivl_ext[10]) begin
                                d_reg[dh] <= prod[63:32];
                                sr[FN] <= prod[63];
                                sr[FZ] <= (prod == 64'd0);
                                sr[FV] <= 1'b0;
                                sr[FC] <= 1'b0;
                            end else begin
                                sr[FN] <= prod[31];
                                sr[FZ] <= (prod[31:0] == 32'd0);
                                sr[FV] <= (prod[63:32] != 32'd0);
                                sr[FC] <= 1'b0;
                            end
                        end else begin // signed
                            logic signed [63:0] sprod;
                            sprod = $signed({{32{d_reg[dl][31]}}, d_reg[dl]}) *
                                    $signed({{32{mem_rdata[31]}}, mem_rdata});
                            d_reg[dl] <= sprod[31:0];
                            if (muldivl_ext[10]) begin
                                d_reg[dh] <= sprod[63:32];
                                sr[FN] <= sprod[63];
                                sr[FZ] <= (sprod == 64'sd0);
                                sr[FV] <= 1'b0;
                                sr[FC] <= 1'b0;
                            end else begin
                                sr[FN] <= sprod[31];
                                sr[FZ] <= (sprod[31:0] == 32'd0);
                                sr[FV] <= (sprod[63:32] != {32{sprod[31]}});
                                sr[FC] <= 1'b0;
                            end
                        end
                        state <= S_FINISH;
                    end else begin // DIVU.L / DIVS.L (iterative 64-cycle restoring divider)
                        if (mem_rdata == 32'd0) begin
                            exc_vec     <= 6'd5; // divide by zero
                            exc_grp0    <= 1'b0;
                            exc_pc_save <= op_pc;
                            exc_sr_save <= sr & 16'hfff0;
                            sr          <= sr & 16'hfff0;
                            state       <= S_EXC_START;
                        end else begin
                            logic [63:0] dvd64, ad64;
                            logic [31:0] av32;
                            dvd64 = muldivl_ext[10] ? {d_reg[dh], d_reg[dl]} :
                                    (muldivl_ext[11] ? {{32{d_reg[dl][31]}}, d_reg[dl]} : {32'd0, d_reg[dl]});
                            if (!muldivl_ext[11]) begin
                                ad64         = dvd64;
                                av32         = mem_rdata;
                                div32_signed <= 1'b0;
                                div32_qneg   <= 1'b0;
                                div32_rneg   <= 1'b0;
                            end else begin
                                ad64         = dvd64[63] ? (64'd0 - dvd64) : dvd64;
                                av32         = mem_rdata[31] ? (32'd0 - mem_rdata) : mem_rdata;
                                div32_signed <= 1'b1;
                                div32_qneg   <= dvd64[63] ^ mem_rdata[31];
                                div32_rneg   <= dvd64[63];
                            end
                            div32_rem <= {64'd0, ad64};
                            div32_dvr <= {32'd0, av32};
                            div32_64  <= muldivl_ext[10];
                            div32_cnt <= 7'd64;
                            state     <= S_DIV32_LOOP;
                        end
                    end
                end
                S_DIV32_LOOP: begin
                    logic [127:0] sh;
                    logic         qbit;
                    sh = {div32_rem[126:0], 1'b0};
                    if (sh[127:64] >= div32_dvr) begin
                        sh[127:64] = sh[127:64] - div32_dvr;
                        qbit       = 1'b1;
                    end else begin
                        qbit = 1'b0;
                    end
                    sh[0] = qbit;
                    if (div32_cnt == 7'd1) begin
                        logic [2:0] dl, dh;
                        logic [63:0] qmag, rmag;
                        logic [31:0] qout, rout;
                        logic ovf;
                        dl   = muldivl_ext[14:12];
                        dh   = muldivl_ext[2:0];
                        qmag = sh[63:0];
                        rmag = sh[127:64];
                        if (!div32_signed) ovf = (qmag[63:32] != 32'd0);
                        else               ovf = div32_qneg ? (qmag > 64'h0000_0000_8000_0000)
                                                            : (qmag > 64'h0000_0000_7fff_ffff);
                        if (ovf) begin
                            sr[FV] <= 1'b1;
                            sr[FC] <= 1'b0;
                        end else begin
                            qout = div32_qneg ? (32'd0 - qmag[31:0]) : qmag[31:0];
                            rout = div32_rneg ? (32'd0 - rmag[31:0]) : rmag[31:0];
                            d_reg[dl] <= qout;
                            if (muldivl_ext[10] || dh != dl) d_reg[dh] <= rout;
                            sr[FN] <= qout[31];
                            sr[FZ] <= (qout == 32'd0);
                            sr[FV] <= 1'b0;
                            sr[FC] <= 1'b0;
                        end
                        state <= S_FINISH;
                    end else begin
                        div32_rem <= sh;
                        div32_cnt <= div32_cnt - 7'd1;
                    end
                end
                // ================= MC68030 PMMU: PMOVE / PFLUSHA =================
                S_PMMU_EXT: begin
                    pmmu_ext <= ext1;
                    if (ext1 == 16'h2400) begin // PFLUSHA
                        atc_flush_cnt <= atc_flush_cnt + 8'd1;
                        state         <= S_FINISH;
                    end else if (ext1[15:13] == 3'b011) begin // MMUSR (16-bit)
                        sizeb       <= 2'd1;
                        ea_mode     <= ir[5:3];
                        ea_reg      <= ir[2:0];
                        ea_is_dst   <= ext1[9];
                        ea_need_val <= ~ext1[9];
                        ret_ea      <= S_PMMU_EXEC;
                        state       <= S_EA_START;
                    end else if (ext1[15:13] == 3'b010 || ext1[15:13] == 3'b000) begin // TC/SRP/CRP/TT0/TT1
                        sizeb       <= 2'd2;
                        ea_mode     <= ir[5:3];
                        ea_reg      <= ir[2:0];
                        ea_is_dst   <= ext1[9];
                        ea_need_val <= ~ext1[9];
                        ret_ea      <= S_PMMU_EXEC;
                        state       <= S_EA_START;
                    end else begin
                        exc_vec     <= 6'd11; // Line-F trap
                        exc_grp0    <= 1'b0;
                        exc_pc_save <= op_pc;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end
                end
                S_PMMU_EXEC: begin
                    if (pmmu_ext[15:13] == 3'b011) begin // MMUSR (16-bit)
                        if (pmmu_ext[9]) begin // MMUSR -> EA
                            mem_addr  <= ea;
                            mem_size  <= 2'd1;
                            mem_wdata <= {16'd0, mmu_sr};
                            ret_mwr   <= S_FINISH;
                            state     <= S_MWR_REQ;
                        end else begin // EA -> MMUSR
                            mmu_sr <= mem_rdata[15:0];
                            state  <= S_FINISH;
                        end
                    end else if (pmmu_ext[15:13] == 3'b010 &&
                                 (pmmu_ext[12:10] == 3'b010 || pmmu_ext[12:10] == 3'b011)) begin
                        // 64-bit SRP (010) / CRP (011)
                        if (pmmu_ext[9]) begin // reg -> EA (write high 32, then low 32)
                            logic [63:0] pv;
                            pv = (pmmu_ext[12:10] == 3'b010) ? mmu_srp : mmu_crp;
                            mem_addr  <= ea;
                            mem_size  <= 2'd2;
                            mem_wdata <= pv[63:32];
                            pmmu_hi   <= pv[31:0];
                            ret_mwr   <= S_PMMU_WR2;
                            state     <= S_MWR_REQ;
                        end else begin // EA -> reg (high 32 already in mem_rdata, read low 32)
                            pmmu_hi  <= mem_rdata;
                            mem_addr <= ea + 32'd4;
                            mem_size <= 2'd2;
                            ret_mrd  <= S_PMMU_RD2;
                            state    <= S_MRD_REQ;
                        end
                    end else begin
                        // 32-bit TC / TT0 / TT1
                        if (pmmu_ext[9]) begin // reg -> EA
                            logic [31:0] rv;
                            if (pmmu_ext[15:13] == 3'b010) rv = mmu_tc;
                            else if (pmmu_ext[12:10] == 3'b010) rv = mmu_tt0;
                            else rv = mmu_tt1;
                            mem_addr  <= ea;
                            mem_size  <= 2'd2;
                            mem_wdata <= rv;
                            ret_mwr   <= S_FINISH;
                            state     <= S_MWR_REQ;
                        end else begin // EA -> reg
                            if (pmmu_ext[15:13] == 3'b010)      mmu_tc  <= mem_rdata;
                            else if (pmmu_ext[12:10] == 3'b010) mmu_tt0 <= mem_rdata;
                            else                                mmu_tt1 <= mem_rdata;
                            state <= S_FINISH;
                        end
                    end
                end
                S_PMMU_RD2: begin
                    if (pmmu_ext[12:10] == 3'b010) mmu_srp <= {pmmu_hi, mem_rdata};
                    else                           mmu_crp <= {pmmu_hi, mem_rdata};
                    state <= S_FINISH;
                end
                S_PMMU_WR2: begin
                    mem_addr  <= ea + 32'd4;
                    mem_size  <= 2'd2;
                    mem_wdata <= pmmu_hi;
                    ret_mwr   <= S_FINISH;
                    state     <= S_MWR_REQ;
                end
                // ================= MC68040 MOVE16 (16-byte block move) =================
                S_M16_EXT: begin
                    m16_src <= get_a(ir[2:0], sr[FS]);
                    m16_dst <= get_a(ext1[14:12], sr[FS]);
                    m16_ay  <= ext1[14:12];
                    m16_cnt <= 3'd0;
                    state   <= S_M16_RD;
                end
                S_M16_HI: begin
                    ext2     <= ext1;
                    mem_addr <= pc;
                    mem_size <= 2'd1;
                    ret_ext  <= S_M16_LO;
                    state    <= S_EXT_ACK;
                end
                S_M16_LO: begin
                    logic [31:0] abs_a, reg_a;
                    abs_a = {ext2, ext1};
                    reg_a = get_a(ir[2:0], sr[FS]);
                    if (ir[3]) begin // abs -> (Ay)[+]
                        m16_src <= abs_a;
                        m16_dst <= reg_a;
                    end else begin   // (Ax)[+] -> abs
                        m16_src <= reg_a;
                        m16_dst <= abs_a;
                    end
                    m16_cnt <= 3'd0;
                    state   <= S_M16_RD;
                end
                S_M16_RD: begin
                    mem_addr <= m16_src + {27'd0, m16_cnt, 2'b00};
                    mem_size <= 2'd2;
                    ret_mrd  <= S_M16_WR;
                    state    <= S_MRD_REQ;
                end
                S_M16_WR: begin
                    mem_addr  <= m16_dst + {27'd0, m16_cnt, 2'b00};
                    mem_size  <= 2'd2;
                    mem_wdata <= mem_rdata;
                    if (m16_cnt == 3'd3) begin
                        if (ir[7:3] == 5'b00100) begin
                            set_a(ir[2:0], m16_src + 32'd16, sr[FS]);
                            set_a(m16_ay,  m16_dst + 32'd16, sr[FS]);
                        end else if (ir[7:3] == 5'b00000) begin
                            set_a(ir[2:0], m16_src + 32'd16, sr[FS]);
                        end else if (ir[7:3] == 5'b00001) begin
                            set_a(ir[2:0], m16_dst + 32'd16, sr[FS]);
                        end
                        ret_mwr <= S_FINISH;
                    end else begin
                        m16_cnt <= m16_cnt + 3'd1;
                        ret_mwr <= S_M16_RD;
                    end
                    state <= S_MWR_REQ;
                end
                S_LPSTOP_EXT: begin
                    if (ext1 == 16'h01c0) begin
                        mem_addr <= pc;
                        mem_size <= 2'd1;
                        ret_ext  <= S_LPSTOP_IMM;
                        state    <= S_EXT_ACK;
                    end else begin
                        exc_vec     <= 6'd4; // illegal instruction
                        exc_grp0    <= 1'b0;
                        exc_pc_save <= op_pc;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end
                end
                S_LPSTOP_IMM: begin
                    sr       <= ext1 & SR_MASK & 16'hefff; // M bit always 0 on MC68060
                    lpstop_q <= 1'b1;
                    state    <= S_FINISH;
                end
                S_LEA_EA: begin
                    set_a(ir[11:9], ea, sr[FS]);
                    state <= S_FINISH;
                end
                S_PEA_EA: begin
                    logic [31:0] sp;
                    sp = get_a(3'd7, sr[FS]) - 32'd4;
                    set_a(3'd7, sp, sr[FS]);
                    mem_addr  <= sp;
                    mem_size  <= 2'd2;
                    mem_wdata <= ea;
                    ret_mwr   <= S_FINISH;
                    state     <= S_MWR_REQ;
                end
                S_LINK_EXT: begin
                    logic [31:0] sp;
                    sp = get_a(3'd7, sr[FS]) - 32'd4;
                    set_a(3'd7, sp, sr[FS]);
                    mem_addr  <= sp;
                    mem_size  <= 2'd2;
                    mem_wdata <= (ir[2:0] == 3'd7) ? sp : get_a(ir[2:0], sr[FS]);
                    ret_mwr   <= S_LINK_PUSH;
                    state     <= S_MWR_REQ;
                end
                S_LINK_PUSH: begin
                    logic [31:0] sp;
                    sp = get_a(3'd7, sr[FS]);
                    set_a(ir[2:0], sp, sr[FS]);
                    set_a(3'd7, sp + sext16(ext1), sr[FS]);
                    state <= S_FINISH;
                end
                S_UNLK_POP: begin
                    set_a(ir[2:0], mem_rdata, sr[FS]);
                    state <= S_FINISH;
                end

                // ================= CHK =================
                S_CHK_EXEC: begin
                    logic signed [15:0] dv, bv;
                    dv = $signed(d_reg[ir[11:9]][15:0]);
                    bv = $signed(mem_rdata[15:0]);
                    if (dv < 16'sd0) begin
                        logic [15:0] nsr;
                        nsr = (sr & 16'hfff0) | 16'h0008; // N=1, Z=0, V=0, C=0
                        sr          <= nsr;
                        exc_vec     <= 6'd6;
                        exc_grp0    <= 1'b0;
                        exc_pc_save <= pc;
                        exc_sr_save <= nsr;
                        state       <= S_EXC_START;
                    end else if (dv > bv) begin
                        logic [15:0] nsr;
                        nsr = sr & 16'hfff0; // N=0, Z=0, V=0, C=0
                        sr          <= nsr;
                        exc_vec     <= 6'd6;
                        exc_grp0    <= 1'b0;
                        exc_pc_save <= pc;
                        exc_sr_save <= nsr;
                        state       <= S_EXC_START;
                    end else begin
                        sr[FZ] <= (dv == 16'sd0);
                        sr[FV] <= 1'b0;
                        sr[FC] <= 1'b0;
                        state  <= S_FINISH;
                    end
                end

                // ================= MOVEM =================
                S_MOVEM_EXT: begin
                    movem_mask  <= ext1;
                    movem_idx   <= 5'd0;
                    ea_mode     <= (ir[5:3] == 3'd3 || ir[5:3] == 3'd4) ? 3'd2 : ir[5:3];
                    ea_reg      <= ir[2:0];
                    ea_need_val <= 1'b0;
                    ret_ea      <= S_MOVEM_EA;
                    state       <= S_EA_START;
                end
                S_MOVEM_EA: begin
                    movem_ptr <= ea;
                    state     <= S_MOVEM_LOOP;
                end
                S_MOVEM_LOOP: begin
                    if (movem_idx == 5'd16) begin
                        if (ir[5:3] == 3'd3 && movem_toreg)  set_a(ir[2:0], movem_ptr, sr[FS]);
                        if (ir[5:3] == 3'd4 && !movem_toreg) set_a(ir[2:0], movem_ptr, sr[FS]);
                        state <= S_FINISH;
                    end else if (movem_mask[movem_idx[3:0]]) begin
                        logic [3:0]  ri;
                        logic [31:0] step, addr;
                        ri   = movem_predec ? (4'd15 - movem_idx[3:0]) : movem_idx[3:0];
                        step = (sizeb == 2'd2) ? 32'd4 : 32'd2;
                        addr = movem_predec ? (movem_ptr - step) : movem_ptr;
                        movem_ptr <= movem_predec ? addr : (movem_ptr + step);
                        if (movem_toreg) begin
                            mem_addr <= addr;
                            mem_size <= sizeb;
                            ret_mrd  <= S_MOVEM_RD_DONE;
                            state    <= S_MRD_REQ;
                        end else begin
                            logic [31:0] rv;
                            rv = ri[3] ? get_a(ri[2:0], sr[FS]) : d_reg[ri[2:0]];
                            mem_addr  <= addr;
                            mem_size  <= sizeb;
                            mem_wdata <= mask_sz(rv, sizeb);
                            ret_mwr   <= S_MOVEM_WR_DONE;
                            state     <= S_MWR_REQ;
                        end
                    end else begin
                        movem_idx <= movem_idx + 5'd1;
                    end
                end
                S_MOVEM_RD_DONE: begin
                    logic [3:0]  ri;
                    logic [31:0] rv;
                    ri = movem_idx[3:0];
                    rv = (sizeb == 2'd1) ? sext16(mem_rdata[15:0]) : mem_rdata;
                    if (ri[3]) set_a(ri[2:0], rv, sr[FS]);
                    else       d_reg[ri[2:0]] <= rv;
                    movem_idx <= movem_idx + 5'd1;
                    state     <= S_MOVEM_LOOP;
                end
                S_MOVEM_WR_DONE: begin
                    movem_idx <= movem_idx + 5'd1;
                    state     <= S_MOVEM_LOOP;
                end

                // ================= MOVEP =================
                S_MOVEP_EXT: begin
                    movep_addr <= get_a(ir[2:0], sr[FS]) + sext16(ext1);
                    movep_cnt  <= 3'd0;
                    movep_data <= ir[7] ? d_reg[ir[11:9]] : 32'd0;
                    state      <= S_MOVEP_STEP;
                end
                S_MOVEP_STEP: begin
                    logic [2:0] nbytes;
                    nbytes = (sizeb == 2'd2) ? 3'd4 : 3'd2;
                    if (movep_cnt == nbytes) begin
                        if (!ir[7]) begin // mem -> reg
                            if (sizeb == 2'd1)
                                d_reg[ir[11:9]] <= {d_reg[ir[11:9]][31:16], movep_data[15:0]};
                            else
                                d_reg[ir[11:9]] <= movep_data;
                        end
                        state <= S_FINISH;
                    end else if (ir[7]) begin // reg -> mem
                        logic [7:0] by;
                        if (sizeb == 2'd1)
                            by = movep_cnt[0] ? movep_data[7:0] : movep_data[15:8];
                        else begin
                            case (movep_cnt[1:0])
                                2'd0: by = movep_data[31:24];
                                2'd1: by = movep_data[23:16];
                                2'd2: by = movep_data[15:8];
                                default: by = movep_data[7:0];
                            endcase
                        end
                        mem_addr   <= movep_addr + {28'd0, movep_cnt, 1'b0};
                        mem_size   <= 2'd0;
                        mem_wdata  <= {24'h0, by};
                        movep_cnt  <= movep_cnt + 3'd1;
                        ret_mwr    <= S_MOVEP_STEP;
                        state      <= S_MWR_REQ;
                    end else begin // mem -> reg
                        mem_addr  <= movep_addr + {28'd0, movep_cnt, 1'b0};
                        mem_size  <= 2'd0;
                        ret_mrd   <= S_MOVEP_CAP;
                        movep_cnt <= movep_cnt + 3'd1;
                        state     <= S_MRD_REQ;
                    end
                end
                S_MOVEP_CAP: begin
                    movep_data <= {movep_data[23:0], mem_rdata[7:0]};
                    state      <= S_MOVEP_STEP;
                end

                // ================= EXCEPTIONS (MC68010 Format $0 + VBR) =================
                S_EXC_START: begin
                    moves_active <= 1'b0;
                    exc_step     <= 3'd0;
                    exc_vec_addr <= vbr + {24'd0, exc_vec, 2'b00};
                    sr[FS]       <= 1'b1;
                    sr[FT]       <= 1'b0;
                    trace_pend   <= 1'b0;
                    state        <= S_EXC_PUSH;
                end
                S_EXC_PUSH: begin
                    // MC68010 Group 1/2 Format $0 frame: push Format/Vector word, PC (long), SR (word)
                    if (!exc_grp0) begin
                        if (exc_step == 3'd0) begin
                            ssp       <= ssp - 32'd2;
                            mem_addr  <= ssp - 32'd2;
                            mem_size  <= 2'd1;
                            mem_wdata <= {16'h0, 4'h0, 4'h0, exc_vec, 2'b00};
                            exc_step  <= 3'd1;
                            ret_mwr   <= S_EXC_PUSH;
                            state     <= S_MWR_REQ;
                        end else if (exc_step == 3'd1) begin
                            ssp       <= ssp - 32'd4;
                            mem_addr  <= ssp - 32'd4;
                            mem_size  <= 2'd2;
                            mem_wdata <= exc_pc_save;
                            exc_step  <= 3'd2;
                            ret_mwr   <= S_EXC_PUSH;
                            state     <= S_MWR_REQ;
                        end else if (exc_step == 3'd2) begin
                            ssp       <= ssp - 32'd2;
                            mem_addr  <= ssp - 32'd2;
                            mem_size  <= 2'd1;
                            mem_wdata <= {16'h0, exc_sr_save};
                            exc_step  <= 3'd3;
                            ret_mwr   <= S_EXC_VEC_RD;
                            state     <= S_MWR_REQ;
                        end
                    end else begin
                        case (exc_step)
                            3'd0: begin
                                ssp <= ssp - 32'd4; mem_addr <= ssp - 32'd4;
                                mem_size <= 2'd2; mem_wdata <= exc_pc_save;
                                exc_step <= 3'd1; ret_mwr <= S_EXC_PUSH; state <= S_MWR_REQ;
                            end
                            3'd1: begin
                                ssp <= ssp - 32'd2; mem_addr <= ssp - 32'd2;
                                mem_size <= 2'd1; mem_wdata <= {16'h0, exc_sr_save};
                                exc_step <= 3'd2; ret_mwr <= S_EXC_PUSH; state <= S_MWR_REQ;
                            end
                            3'd2: begin
                                ssp <= ssp - 32'd2; mem_addr <= ssp - 32'd2;
                                mem_size <= 2'd1; mem_wdata <= {16'h0, ir};
                                exc_step <= 3'd3; ret_mwr <= S_EXC_PUSH; state <= S_MWR_REQ;
                            end
                            3'd3: begin
                                ssp <= ssp - 32'd4; mem_addr <= ssp - 32'd4;
                                mem_size <= 2'd2; mem_wdata <= err_addr;
                                exc_step <= 3'd4; ret_mwr <= S_EXC_PUSH; state <= S_MWR_REQ;
                            end
                            default: begin
                                ssp <= ssp - 32'd2; mem_addr <= ssp - 32'd2;
                                mem_size <= 2'd1; mem_wdata <= {16'h0, err_code};
                                ret_mwr <= S_EXC_VEC_RD; state <= S_MWR_REQ;
                            end
                        endcase
                    end
                end
                S_EXC_VEC_RD: begin
                    mem_addr <= exc_vec_addr;
                    mem_size <= 2'd2;
                    ret_mrd  <= S_EXC_FINISH;
                    state    <= S_MRD_REQ;
                end
                S_EXC_FINISH: begin
                    pc     <= mem_rdata;
                    done_o <= 1'b1;
                    state  <= S_DONE;
                end

                // ================= FINISH / RETIRE =================
                S_FINISH: begin
                    moves_active <= 1'b0;
                    if (trace_pend) begin
                        trace_pend  <= 1'b0;
                        exc_vec     <= 6'd9; // trace vector
                        exc_grp0    <= 1'b0;
                        exc_pc_save <= pc;
                        exc_sr_save <= sr;
                        state       <= S_EXC_START;
                    end else begin
                        done_o <= 1'b1;
                        state  <= S_DONE;
                    end
                end
                S_DONE: begin
                    state <= S_FETCH0;
                end

                default: begin
                    done_o <= 1'b1;
                    state  <= S_DONE;
                end
            endcase
        end
    end
endmodule
