// DEC CVAX 78034 (DC341 / DC580 CVAX-60) Top-Level 32-Bit CMOS VAX Microprocessor
// Integrates:
//   - dec_78034_decode (1-byte & 0xFD 2-byte decoder + CVAX string ops + SCB 0xC8 trap)
//   - dec_78034_ifetch (12-byte prefetch buffer)
//   - dec_78034_alu    (byte/word/long/quad integer, logical, shift, bitfield ALU)
//   - dec_78034_mmu    (512-byte 2-level P0/P1/S0 MMU + 28-entry TB)
//   - dec_78034_cache  (1 KB 2-way set-associative physical write-through I/D cache)
//   - dec_78134        (CFPA 78134 F/D/G floating-point & int mul/div coprocessor)

module dec_78034 (
    input  logic        clk,
    input  logic        rst_n,

    // Synchronous DAL memory bus (30-bit physical address space, 1 GB)
    output logic        dal_req,
    output logic        dal_wr,
    output logic        dal_lock,
    output logic [29:0] dal_addr,
    output logic [31:0] dal_wdata,
    output logic [3:0]  dal_be,
    input  logic        dal_ack,
    input  logic [31:0] dal_rdata,
    input  logic        dal_err,

    // External hardware interrupt interface
    input  logic        irq_valid,
    input  logic [4:0]  irq_level,
    input  logic [9:0]  irq_vec,
    output logic        irq_ack,

    // Reset start PC and observability / commit trace
    input  logic [31:0] start_pc,
    input  logic [31:0] start_sp,
    input  logic [31:0] start_psl,
    output logic        halted,
    output logic [7:0]  halt_code,
    output logic        commit_valid,
    output logic [31:0] commit_pc,
    output logic [15:0] commit_opcode,
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_psl,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_r4,
    output logic [31:0] dbg_r5,
    output logic [31:0] dbg_r6,
    output logic [31:0] dbg_r7,
    output logic [31:0] dbg_r8,
    output logic [31:0] dbg_r9,
    output logic [31:0] dbg_r10,
    output logic [31:0] dbg_r11,
    output logic [31:0] dbg_ap,
    output logic [31:0] dbg_fp,
    output logic [31:0] dbg_sp,
    output logic [31:0] cache_hits,
    output logic [31:0] cache_misses
);
    import dec_cvax_pkg::*;

    // Programmer-visible registers & IPRs
    logic [31:0] gpr      [0:15];
    logic [31:0] gpr_snap [0:14];
    logic [31:0] pc_snap;
    logic [31:0] psl;

    logic [31:0] ipr_ksp, ipr_esp, ipr_ssp, ipr_usp, ipr_isp;
    logic [31:0] ipr_p0br, ipr_p1br, ipr_sbr;
    logic [21:0] ipr_p0lr, ipr_p1lr, ipr_slr;
    logic [31:0] ipr_pcbb, ipr_scbb;
    logic [2:0]  ipr_astlvl;
    logic [15:0] ipr_sisr;
    logic [31:0] ipr_iccs;
    logic [7:0]  ipr_cadr;
    logic [31:0] ipr_mser;
    logic        ipr_mapen;

    // Debug outputs
    assign dbg_pc  = gpr[15];
    assign dbg_psl = psl;
    assign dbg_r0  = gpr[0];  assign dbg_r1  = gpr[1];  assign dbg_r2  = gpr[2];  assign dbg_r3  = gpr[3];
    assign dbg_r4  = gpr[4];  assign dbg_r5  = gpr[5];  assign dbg_r6  = gpr[6];  assign dbg_r7  = gpr[7];
    assign dbg_r8  = gpr[8];  assign dbg_r9  = gpr[9];  assign dbg_r10 = gpr[10]; assign dbg_r11 = gpr[11];
    assign dbg_ap  = gpr[12]; assign dbg_fp  = gpr[13]; assign dbg_sp  = gpr[14];

    // Helper: save/load stack pointer matching {IS, CURMOD}
    function automatic logic [31:0] get_stk(
        input logic [2:0] sel,
        input logic [31:0] ksp, input logic [31:0] esp, input logic [31:0] ssp,
        input logic [31:0] usp, input logic [31:0] isp
    );
        if (sel[2]) get_stk = isp;
        else case (sel[1:0])
            2'd0:    get_stk = ksp;
            2'd1:    get_stk = esp;
            2'd2:    get_stk = ssp;
            default: get_stk = usp;
        endcase
    endfunction

    // Decoder
    logic      dec_is_fd;
    logic [7:0] dec_op;
    dec_info_t dec_info;
    dec_78034_decode u_decode (
        .is_fd  (dec_is_fd),
        .opcode (dec_op),
        .info   (dec_info)
    );

    // Instruction prefetch buffer
    logic        if_flush;
    logic [31:0] if_flush_va;
    logic        if_pop_en;
    logic [2:0]  if_pop_len;
    logic [31:0] if_peek_data;
    logic [3:0]  if_avail;
    logic [31:0] if_head_va;
    logic        if_fault_pending;
    logic        if_fault_acv;
    logic [2:0]  if_fault_param;
    logic [31:0] if_fault_va;
    logic        if_req_valid;
    logic [31:0] if_req_va;
    logic        if_req_ready;
    logic        if_resp_valid;
    logic [31:0] if_resp_data;
    logic [2:0]  if_resp_nbytes;
    logic        if_resp_fault;
    logic        if_resp_acv;
    logic [2:0]  if_resp_param;

    dec_78034_ifetch u_ifetch (
        .clk               (clk),
        .rst_n             (rst_n),
        .flush             (if_flush),
        .flush_va          (if_flush_va),
        .pop_en            (if_pop_en),
        .pop_len           (if_pop_len),
        .peek_data         (if_peek_data),
        .avail_bytes       (if_avail),
        .head_va           (if_head_va),
        .fault_pending     (if_fault_pending),
        .fault_is_acv      (if_fault_acv),
        .fault_param       (if_fault_param),
        .fault_va          (if_fault_va),
        .req_valid         (if_req_valid),
        .req_va            (if_req_va),
        .req_ready         (if_req_ready),
        .resp_valid        (if_resp_valid),
        .resp_data         (if_resp_data),
        .resp_nbytes       (if_resp_nbytes),
        .resp_fault        (if_resp_fault),
        .resp_fault_is_acv (if_resp_acv),
        .resp_fault_param  (if_resp_param)
    );

    // ALU
    logic [4:0]  alu_op;
    logic [2:0]  alu_src_dt, alu_dst_dt;
    logic [63:0] alu_a, alu_b, alu_c, alu_res;
    logic [3:0]  alu_cc_out;
    logic        alu_int_ovf, alu_resop;

    dec_78034_alu u_alu (
        .alu_op      (alu_op),
        .src_dt      (alu_src_dt),
        .dst_dt      (alu_dst_dt),
        .op_a        (alu_a),
        .op_b        (alu_b),
        .op_c        (alu_c),
        .cc_in       (psl[3:0]),
        .res         (alu_res),
        .cc_out      (alu_cc_out),
        .int_ovf     (alu_int_ovf),
        .resop_fault (alu_resop)
    );

    // MMU
    logic        mmu_cmd_valid;
    logic [2:0]  mmu_cmd_op;
    logic [31:0] mmu_cmd_va;
    logic [1:0]  mmu_cmd_mode;
    logic        mmu_cmd_wr;
    logic        mmu_cmd_done;
    logic [29:0] mmu_res_pa;
    logic        mmu_res_fault;
    logic        mmu_res_acv;
    logic [2:0]  mmu_res_param;
    logic        mmu_res_tb_hit;
    logic        mmu_mem_req, mmu_mem_wr;
    logic [29:0] mmu_mem_addr;
    logic [31:0] mmu_mem_wdata;
    logic        mmu_mem_ack;

    // Internal CPU-side DAL bus (routed through 1 KB on-chip cache)
    logic        int_dal_req, int_dal_wr, int_dal_lock, int_dal_is_ifetch;
    logic [29:0] int_dal_addr;
    logic [31:0] int_dal_wdata;
    logic [3:0]  int_dal_be;
    logic        int_dal_ack;
    logic [31:0] int_dal_rdata;
    logic        int_dal_err;

    dec_78034_mmu u_mmu (
        .clk        (clk),
        .rst_n      (rst_n),
        .mapen      (ipr_mapen),
        .p0br       (ipr_p0br),
        .p0lr       (ipr_p0lr),
        .p1br       (ipr_p1br),
        .p1lr       (ipr_p1lr),
        .sbr        (ipr_sbr),
        .slr        (ipr_slr),
        .cmd_valid  (mmu_cmd_valid),
        .cmd_op     (mmu_cmd_op),
        .cmd_va     (mmu_cmd_va),
        .cmd_mode   (mmu_cmd_mode),
        .cmd_wr     (mmu_cmd_wr),
        .cmd_done   (mmu_cmd_done),
        .res_pa     (mmu_res_pa),
        .res_fault  (mmu_res_fault),
        .res_is_acv (mmu_res_acv),
        .res_param  (mmu_res_param),
        .res_tb_hit (mmu_res_tb_hit),
        .mem_req    (mmu_mem_req),
        .mem_wr     (mmu_mem_wr),
        .mem_addr   (mmu_mem_addr),
        .mem_wdata  (mmu_mem_wdata),
        .mem_ack    (mmu_mem_ack),
        .mem_rdata  (int_dal_rdata),
        .mem_err    (int_dal_err)
    );

    // Coupled MicroVAX 78132 (DC337) FPU coprocessor
    logic        fpu_cmd_valid, fpu_cmd_ready, fpu_resp_valid;
    logic [5:0]  fpu_cmd_op;
    logic [1:0]  fpu_cmd_fmt;
    logic [63:0] fpu_op_a, fpu_op_b;
    logic [31:0] fpu_op_c;
    logic [63:0] fpu_res_lo;
    logic [31:0] fpu_res_hi;
    logic [3:0]  fpu_cc, fpu_trap;

    dec_78134 u_fpu (
        .clk        (clk),
        .rst_n      (rst_n),
        .cmd_valid  (fpu_cmd_valid),
        .cmd_ready  (fpu_cmd_ready),
        .cmd_op     (fpu_cmd_op),
        .cmd_fmt    (fpu_cmd_fmt),
        .op_a       (fpu_op_a),
        .op_b       (fpu_op_b),
        .op_c       (fpu_op_c),
        .fu_en      (psl[PSL_FU]),
        .iv_en      (psl[PSL_IV]),
        .resp_valid (fpu_resp_valid),
        .res_lo     (fpu_res_lo),
        .res_hi     (fpu_res_hi),
        .cc_nzvc    (fpu_cc),
        .trap_code  (fpu_trap)
    );

    // Main FSM States
    typedef enum logic [5:0] {
        S_INIT          = 6'd0,
        S_CHECK_IRQ     = 6'd1,
        S_FETCH_OP      = 6'd2,
        S_FETCH_OP2     = 6'd3,
        S_DECODE        = 6'd4,
        S_SPEC_MODE     = 6'd5,
        S_SPEC_DISP     = 6'd6,
        S_SPEC_DEFER    = 6'd7,
        S_SPEC_IMM      = 6'd8,
        S_SPEC_RD       = 6'd9,
        S_SPEC_NEXT     = 6'd10,
        S_EXEC          = 6'd11,
        S_FPU_WAIT      = 6'd12,
        S_WB_START      = 6'd13,
        S_WB_NEXT       = 6'd14,
        S_CALL_EXEC     = 6'd15,
        S_RET_EXEC      = 6'd16,
        S_STACKR_EXEC   = 6'd17,
        S_STR_EXEC      = 6'd18,
        S_QUEUE_EXEC    = 6'd19,
        S_POLY_EXEC     = 6'd20,
        S_POLY_WAIT     = 6'd21,
        S_CASE_EXEC     = 6'd22,
        S_LOOP_EXEC     = 6'd23,
        S_SYS_EXEC      = 6'd24,
        S_REI_EXEC      = 6'd25,
        S_CTX_EXEC      = 6'd26,
        S_EXC_START     = 6'd27,
        S_EXC_PUSH      = 6'd28,
        S_EXC_FINISH    = 6'd29,
        S_DONE_INSTR    = 6'd30,
        S_HALTED        = 6'd31,
        // Memory sub-FSM
        S_MEM_XLATE1    = 6'd32,
        S_MEM_XLATE2    = 6'd33,
        S_MEM_BUS       = 6'd34,
        // I-fetch sub-FSM
        S_IF_XLATE      = 6'd35,
        S_IF_BUS        = 6'd36,
        // Probe / TB maintenance wait
        S_MMU_WAIT      = 6'd37
    } cpu_state_e;

    cpu_state_e  state, mem_ret_state, if_ret_state, fpu_ret_state;

    // Decoded instruction latch
    dec_info_t   cur_info;
    logic [15:0] cur_opcode;
    logic        cur_is_fd;
    logic [2:0]  op_idx;

    // Operand storage (up to 6 operands)
    logic [63:0] op_val     [0:5];
    logic [31:0] op_addr    [0:5];
    logic [3:0]  op_reg     [0:5];
    logic        op_is_reg  [0:5];
    logic        op_is_lit  [0:5];

    // Specifier parsing state
    logic [7:0]  spec_byte;
    logic [3:0]  spec_mode;
    logic [3:0]  spec_rn;
    logic        spec_indexed;
    logic [3:0]  spec_idx_reg;
    logic [31:0] spec_ea;
    logic [31:0] spec_disp;
    logic [2:0]  spec_disp_len;
    logic [2:0]  spec_cur_acc;
    logic [2:0]  spec_cur_dt;
    logic [3:0]  spec_cur_bytes;

    // Sub-operation micro-sequencer registers
    logic [3:0]  sub_step;
    logic [31:0] tmp0, tmp1, tmp2, tmp3;
    logic [63:0] tmp_q;
    logic [15:0] mask_r;
    logic [3:0]  reg_idx;
    logic        wb_pending_trap;
    logic [31:0] wb_arith_code;
    logic [3:0]  wb_cc_save;
    logic        wb_is_hi;
    logic [2:0]  wb_dst_idx;
    logic [63:0] wb_data;
    logic [2:0]  wb_dt;
    logic        lock_r;
    logic        trace_trap_pend;
    logic        fpu_pending_trap;

    // Poly / string / queue state
    logic [15:0] poly_deg;
    logic [31:0] poly_tbl;
    logic [63:0] poly_arg;
    logic [63:0] poly_acc;
    logic        poly_phase; // 0=mul, 1=add
    logic        str_fwd;
    logic [15:0] str_rem_src, str_rem_dst;
    logic [7:0]  str_fill;
    logic [31:0] str_src_a, str_dst_a;
    logic [31:0] str_end_src, str_end_dst;
    logic [15:0] str_cmp_len;

    // Exception latch
    logic [9:0]  exc_vec;
    logic [31:0] exc_push_pc;
    logic [31:0] exc_old_psl;
    logic [31:0] exc_param0, exc_param1;
    logic [1:0]  exc_nparams;
    logic        exc_is_fault;
    logic        exc_is_int;
    logic [4:0]  exc_new_ipl;
    logic [1:0]  exc_new_mode;
    logic        exc_new_is;
    logic [3:0]  exc_swi_clr;
    logic        exc_is_chm;
    logic        exc_is_emul;

    // Virtual memory helper regs
    logic        mem_is_phys;
    logic        mem_is_wr;
    logic [31:0] mem_va;
    logic [3:0]  mem_nbytes;
    logic [63:0] mem_wdata64;
    logic [63:0] mem_rdata64;
    logic [1:0]  mem_mode_ov;
    logic [29:0] mem_pa1, mem_pa2;
    logic [3:0]  mem_beat;
    logic [3:0]  mem_bytes_done;
    logic [31:0] mem_bus_addr;
    logic [31:0] mem_bus_wdata;
    logic [3:0]  mem_bus_be;
    logic        mem_fault_flag;
    logic        mem_fault_acv;
    logic [2:0]  mem_fault_param;
    logic [31:0] mem_fault_va;

    // I-fetch bridge regs
    logic [31:0] if_cur_va;
    logic [29:0] if_cur_pa;
    logic [3:0]  swi_best;
    logic        swi_pend;
    logic        hw_irq_pend;
    logic        _unused_top;

    // Priority encoder for SISR [15:1] vs PSL<IPL>
    always_comb begin
        swi_best = 4'd0;
        swi_pend = 1'b0;
        for (int s = 1; s <= 15; s = s + 1) begin
            if (ipr_sisr[s] && ({1'b0, s[3:0]} > psl[PSL_IPL_LO+4:PSL_IPL_LO])) begin
                swi_best = s[3:0];
                swi_pend = 1'b1;
            end
        end
        hw_irq_pend = irq_valid && (irq_level > psl[PSL_IPL_LO+4:PSL_IPL_LO]);
        _unused_top = (|ipr_iccs[31:0]) | (|if_head_va) | (|if_fault_va) | (|alu_resop) | (|mmu_res_tb_hit);
    end

    // Current operand access/dt lookup
    always_comb begin
        case (op_idx)
            3'd0: begin spec_cur_acc = cur_info.acc0; spec_cur_dt = cur_info.dt0; end
            3'd1: begin spec_cur_acc = cur_info.acc1; spec_cur_dt = cur_info.dt1; end
            3'd2: begin spec_cur_acc = cur_info.acc2; spec_cur_dt = cur_info.dt2; end
            3'd3: begin spec_cur_acc = cur_info.acc3; spec_cur_dt = cur_info.dt3; end
            3'd4: begin spec_cur_acc = cur_info.acc4; spec_cur_dt = cur_info.dt4; end
            default: begin spec_cur_acc = cur_info.acc5; spec_cur_dt = cur_info.dt5; end
        endcase
        spec_cur_bytes = dt_bytes(spec_cur_dt);
    end

    // Current word beat computation for S_MEM_BUS
    logic [31:0] cur_mem_va_off;
    logic [29:0] cur_mem_pa;
    logic [2:0]  cur_beat_nbytes;
    logic [31:0] cur_beat_rdata_sh;
    logic [31:0] cur_beat_wdata_sh;
    logic [3:0]  cur_beat_be;
    logic [5:0]  cur_shift_bits;
    logic [3:0]  bytes_left;
    logic [2:0]  align_room;

    always_comb begin
        cur_mem_va_off = mem_va + {28'd0, mem_bytes_done};
        if (mem_is_phys) cur_mem_pa = cur_mem_va_off[29:0];
        else if (cur_mem_va_off[31:9] == mem_va[31:9]) cur_mem_pa = {mem_pa1[29:9], cur_mem_va_off[8:0]};
        else cur_mem_pa = {mem_pa2[29:9], cur_mem_va_off[8:0]};

        bytes_left = mem_nbytes - mem_bytes_done;
        align_room = 3'd4 - {1'b0, cur_mem_va_off[1:0]};
        if ({1'b0, align_room} < bytes_left) cur_beat_nbytes = align_room;
        else                                 cur_beat_nbytes = bytes_left[2:0];

        cur_shift_bits    = {mem_bytes_done[2:0], 3'b000};
        cur_beat_rdata_sh = int_dal_rdata >> {cur_mem_va_off[1:0], 3'b000};
        cur_beat_wdata_sh = (mem_wdata64[31:0] >> cur_shift_bits) << {cur_mem_va_off[1:0], 3'b000};
        if (cur_shift_bits >= 6'd32)
            cur_beat_wdata_sh = (mem_wdata64[63:32] >> (cur_shift_bits - 6'd32)) << {cur_mem_va_off[1:0], 3'b000};

        case (cur_beat_nbytes)
            3'd1:    cur_beat_be = 4'b0001 << cur_mem_va_off[1:0];
            3'd2:    cur_beat_be = 4'b0011 << cur_mem_va_off[1:0];
            3'd3:    cur_beat_be = 4'b0111 << cur_mem_va_off[1:0];
            default: cur_beat_be = 4'b1111;
        endcase
    end

    // Internal DAL Bus arbiter (MMU > data mem > ifetch)
    always_comb begin
        int_dal_req       = 1'b0;
        int_dal_wr        = 1'b0;
        int_dal_lock      = lock_r;
        int_dal_is_ifetch = 1'b0;
        int_dal_addr      = 30'd0;
        int_dal_wdata     = 32'd0;
        int_dal_be        = 4'b1111;
        mmu_mem_ack       = 1'b0;

        if (mmu_mem_req) begin
            int_dal_req   = 1'b1;
            int_dal_wr    = mmu_mem_wr;
            int_dal_lock  = 1'b1; // bypass on-chip cache for PTE table walks
            int_dal_addr  = {mmu_mem_addr[29:2], 2'b00};
            int_dal_wdata = mmu_mem_wdata;
            int_dal_be    = 4'b1111;
            mmu_mem_ack   = int_dal_ack;
        end else if (state == S_MEM_BUS) begin
            int_dal_req   = 1'b1;
            int_dal_wr    = mem_is_wr;
            int_dal_addr  = {cur_mem_pa[29:2], 2'b00};
            int_dal_wdata = cur_beat_wdata_sh;
            int_dal_be    = mem_is_wr ? cur_beat_be : 4'b1111;
        end else if (state == S_IF_BUS) begin
            int_dal_req       = 1'b1;
            int_dal_wr        = 1'b0;
            int_dal_is_ifetch = 1'b1;
            int_dal_addr      = {if_cur_pa[29:2], 2'b00};
            int_dal_be        = 4'b1111;
        end
    end

    dec_78034_cache u_cache (
        .clk           (clk),
        .rst_n         (rst_n),
        .cadr          (ipr_cadr),
        .cpu_req       (int_dal_req),
        .cpu_wr        (int_dal_wr),
        .cpu_lock      (int_dal_lock),
        .cpu_is_ifetch (int_dal_is_ifetch),
        .cpu_addr      (int_dal_addr),
        .cpu_wdata     (int_dal_wdata),
        .cpu_be        (int_dal_be),
        .cpu_ack       (int_dal_ack),
        .cpu_rdata     (int_dal_rdata),
        .cpu_err       (int_dal_err),
        .ext_req       (dal_req),
        .ext_wr        (dal_wr),
        .ext_lock      (dal_lock),
        .ext_addr      (dal_addr),
        .ext_wdata     (dal_wdata),
        .ext_be        (dal_be),
        .ext_ack       (dal_ack),
        .ext_rdata     (dal_rdata),
        .ext_err       (dal_err),
        .hit_count     (cache_hits),
        .miss_count    (cache_misses)
    );

    // Branch condition evaluation
    logic br_cond;
    always_comb begin
        case (cur_info.sub_op[3:0])
            4'd0, 4'd1: br_cond = 1'b1;
            4'd3:  br_cond = !psl[PSL_Z];                                // BNEQ
            4'd4:  br_cond =  psl[PSL_Z];                                // BEQL
            4'd5:  br_cond = !(psl[PSL_N] | psl[PSL_Z]);                 // BGTR
            4'd6:  br_cond =  (psl[PSL_N] | psl[PSL_Z]);                 // BLEQ
            4'd7:  br_cond = !psl[PSL_N];                                // BGEQ
            4'd8:  br_cond =  psl[PSL_N];                                // BLSS
            4'd9:  br_cond = !(psl[PSL_C] | psl[PSL_Z]);                 // BGTRU
            4'd10: br_cond =  (psl[PSL_C] | psl[PSL_Z]);                 // BLEQU
            4'd11: br_cond = !psl[PSL_V];                                // BVC
            4'd12: br_cond =  psl[PSL_V];                                // BVS
            4'd13: br_cond = !psl[PSL_C];                                // BGEQU/BCC
            4'd14: br_cond =  psl[PSL_C];                                // BLSSU/BCS
            default: br_cond = 1'b0;
        endcase
    end

    // Can we start an instruction prefetch in the current state?
    logic allow_ifetch;
    always_comb begin
        allow_ifetch = (state == S_FETCH_OP || state == S_FETCH_OP2 ||
                        state == S_SPEC_MODE || state == S_SPEC_DISP ||
                        state == S_SPEC_IMM) && !if_flush && !mmu_mem_req;
        if_req_ready = allow_ifetch && if_req_valid && !if_pop_en;
    end

    // Helper: signed multiply/divide check for MUL/DIV B/W/L
    logic [31:0] im_a_s, im_b_s;
    always_comb begin
        case (cur_info.dt0)
            DT_B: begin im_a_s = {{24{op_val[0][7]}}, op_val[0][7:0]};   im_b_s = {{24{op_val[1][7]}}, op_val[1][7:0]};   end
            DT_W: begin im_a_s = {{16{op_val[0][15]}}, op_val[0][15:0]}; im_b_s = {{16{op_val[1][15]}}, op_val[1][15:0]}; end
            default: begin im_a_s = op_val[0][31:0]; im_b_s = op_val[1][31:0]; end
        endcase
    end

    // Pure combinational helper wires (never written in always_ff)
    integer      r;
    logic [2:0]  cur_stk_sel;
    logic [31:0] sp_dec4;
    logic [31:0] sp_inc8;
    logic [31:0] spec_dec_val;
    logic [31:0] spec_idx_off;
    logic [31:0] spec_disp_next;
    logic [31:0] spec_disp_sx;
    logic [31:0] spec_disp_base;
    logic [31:0] spec_disp_ea;
    logic [31:0] push_val_w;
    logic [31:0] bf_addr_13;
    logic [31:0] bf_addr_02;
    logic [31:0] bf_addr_01;
    logic [63:0] bf_ins_mask_w;
    logic [63:0] bf_ins_reg_w;
    logic [63:0] bf_ins_mem_w;
    logic        bf_old_reg_w;
    logic        bf_old_mem_w;
    logic [31:0] idx_u_w;
    logic [31:0] loop_next_w;
    logic        loop_ovf_w;
    logic        loop_take_w;
    logic [31:0] acb_sum_w;
    logic        acb_ovf_w;
    logic        acb_take_w;
    logic [3:0]  acb_cc_w;
    logic [31:0] case_sel_w;
    logic [31:0] case_lim_w;
    logic        case_n_w;
    logic [31:0] str_rd_va_w;
    logic [31:0] str_wr_va_w;
    logic [1:0]  probe_mode_w;
    logic [31:0] mfpr_val_w;
    logic [1:0]  chm_mode_w;
    logic        rei_bad_w;
    logic [2:0]  rei_new_stk_w;
    logic [2:0]  exc_new_stk_w;
    logic [31:0] fpu_int_s32_w;
    logic        fpu_sub_ovf_w;
    logic [3:0]  fpu_sub_cc_w;

    always_comb begin
        cur_stk_sel   = {psl[PSL_IS], psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]};
        sp_dec4       = gpr[14] - 32'd4;
        sp_inc8       = gpr[14] + 32'd8;
        spec_idx_off  = spec_indexed ? (gpr[spec_idx_reg] * {28'd0, spec_cur_bytes}) : 32'd0;
        spec_dec_val  = gpr[if_peek_data[3:0]] - {28'd0, spec_cur_bytes};
        spec_disp_next= spec_disp | ({24'd0, if_peek_data[7:0]} << {sub_step[1:0], 3'b000});
        if (spec_disp_len == 3'd1)      spec_disp_sx = {{24{spec_disp_next[7]}},  spec_disp_next[7:0]};
        else if (spec_disp_len == 3'd2) spec_disp_sx = {{16{spec_disp_next[15]}}, spec_disp_next[15:0]};
        else                            spec_disp_sx = spec_disp_next;
        spec_disp_base= spec_disp_sx + ((spec_rn == 4'd15) ? (gpr[15] + 32'd1) : gpr[spec_rn]);
        spec_disp_ea  = spec_disp_base + spec_idx_off;

        push_val_w    = (cur_info.op_class == CLS_PUSHA) ? op_addr[0] : op_val[0][31:0];

        bf_addr_13    = op_addr[3] + {{3{op_val[1][31]}}, op_val[1][31:3]};
        bf_addr_02    = op_addr[2] + {{3{op_val[0][31]}}, op_val[0][31:3]};
        bf_addr_01    = op_addr[1] + {{3{op_val[0][31]}}, op_val[0][31:3]};
        bf_ins_mask_w = ((op_val[2][5:0] == 6'd32) ? 64'hFFFF_FFFF : ((64'd1 << op_val[2][4:0]) - 64'd1))
                        << (op_is_reg[3] ? op_val[1][4:0] : tmp1[4:0]);
        bf_ins_reg_w  = (op_val[3] & ~bf_ins_mask_w) | (({32'd0, op_val[0][31:0]} << op_val[1][4:0]) & bf_ins_mask_w);
        bf_ins_mem_w  = (mem_rdata64 & ~bf_ins_mask_w) | (({32'd0, op_val[0][31:0]} << tmp1[4:0]) & bf_ins_mask_w);
        bf_old_reg_w  = op_val[1][{1'b0, op_val[0][4:0]}];
        bf_old_mem_w  = mem_rdata64[{3'd0, tmp1[2:0]}];

        idx_u_w       = (op_val[4][31:0] + op_val[0][31:0]) * op_val[3][31:0];

        if (cur_info.sub_op <= 6'd1) begin
            loop_next_w = op_val[1][31:0] + 32'd1;
            loop_ovf_w  = (op_val[1][31:0] == 32'h7FFF_FFFF);
            loop_take_w = (cur_info.sub_op == 6'd0) ?
                          ($signed(loop_next_w) < $signed(op_val[0][31:0])) :
                          ($signed(loop_next_w) <= $signed(op_val[0][31:0]));
        end else begin
            loop_next_w = op_val[0][31:0] - 32'd1;
            loop_ovf_w  = (op_val[0][31:0] == 32'h8000_0000);
            loop_take_w = (cur_info.sub_op == 6'd2) ?
                          ($signed(loop_next_w) >= 32'sd0) :
                          ($signed(loop_next_w) >  32'sd0);
        end

        acb_sum_w = op_val[2][31:0] + op_val[1][31:0];
        case (cur_info.dt0)
            DT_B: begin
                acb_ovf_w  = (op_val[2][7] == op_val[1][7]) && (acb_sum_w[7] != op_val[2][7]);
                acb_take_w = op_val[1][7] ? ($signed(acb_sum_w[7:0]) >= $signed(op_val[0][7:0]))
                                          : ($signed(acb_sum_w[7:0]) <= $signed(op_val[0][7:0]));
                acb_cc_w   = {acb_sum_w[7], (acb_sum_w[7:0] == 8'd0), acb_ovf_w, psl[PSL_C]};
            end
            DT_W: begin
                acb_ovf_w  = (op_val[2][15] == op_val[1][15]) && (acb_sum_w[15] != op_val[2][15]);
                acb_take_w = op_val[1][15] ? ($signed(acb_sum_w[15:0]) >= $signed(op_val[0][15:0]))
                                           : ($signed(acb_sum_w[15:0]) <= $signed(op_val[0][15:0]));
                acb_cc_w   = {acb_sum_w[15], (acb_sum_w[15:0] == 16'd0), acb_ovf_w, psl[PSL_C]};
            end
            default: begin
                acb_ovf_w  = (op_val[2][31] == op_val[1][31]) && (acb_sum_w[31] != op_val[2][31]);
                acb_take_w = op_val[1][31] ? ($signed(acb_sum_w) >= $signed(op_val[0][31:0]))
                                           : ($signed(acb_sum_w) <= $signed(op_val[0][31:0]));
                acb_cc_w   = {acb_sum_w[31], (acb_sum_w == 32'd0), acb_ovf_w, psl[PSL_C]};
            end
        endcase

        case (cur_info.dt0)
            DT_B:    begin case_sel_w = {24'd0, op_val[0][7:0] - op_val[1][7:0]};   case_lim_w = {24'd0, op_val[2][7:0]};   end
            DT_W:    begin case_sel_w = {16'd0, op_val[0][15:0] - op_val[1][15:0]}; case_lim_w = {16'd0, op_val[2][15:0]};  end
            default: begin case_sel_w = op_val[0][31:0] - op_val[1][31:0];          case_lim_w = op_val[2][31:0];          end
        endcase
        case (cur_info.dt0)
            DT_B:    case_n_w = ($signed(case_sel_w[7:0])  < $signed(case_lim_w[7:0]));
            DT_W:    case_n_w = ($signed(case_sel_w[15:0]) < $signed(case_lim_w[15:0]));
            default: case_n_w = ($signed(case_sel_w)       < $signed(case_lim_w));
        endcase

        str_rd_va_w  = str_fwd ? str_src_a : (str_src_a + {16'd0, str_rem_dst} - 32'd1);
        str_wr_va_w  = str_fwd ? str_dst_a : (str_dst_a + {16'd0, str_rem_dst} - 32'd1);

        probe_mode_w = (op_val[0][1:0] > psl[PSL_PRVMOD_LO+1:PSL_PRVMOD_LO]) ? op_val[0][1:0] : psl[PSL_PRVMOD_LO+1:PSL_PRVMOD_LO];

        case (op_val[0][7:0])
            IPR_KSP:    mfpr_val_w = (cur_stk_sel == 3'd0) ? gpr[14] : ipr_ksp;
            IPR_ESP:    mfpr_val_w = (cur_stk_sel == 3'd1) ? gpr[14] : ipr_esp;
            IPR_SSP:    mfpr_val_w = (cur_stk_sel == 3'd2) ? gpr[14] : ipr_ssp;
            IPR_USP:    mfpr_val_w = (cur_stk_sel == 3'd3) ? gpr[14] : ipr_usp;
            IPR_ISP:    mfpr_val_w = (cur_stk_sel[2])      ? gpr[14] : ipr_isp;
            IPR_P0BR:   mfpr_val_w = ipr_p0br;
            IPR_P0LR:   mfpr_val_w = {10'd0, ipr_p0lr};
            IPR_P1BR:   mfpr_val_w = ipr_p1br;
            IPR_P1LR:   mfpr_val_w = {10'd0, ipr_p1lr};
            IPR_SBR:    mfpr_val_w = ipr_sbr;
            IPR_SLR:    mfpr_val_w = {10'd0, ipr_slr};
            IPR_PCBB:   mfpr_val_w = ipr_pcbb;
            IPR_SCBB:   mfpr_val_w = ipr_scbb;
            IPR_IPL:    mfpr_val_w = {27'd0, psl[PSL_IPL_LO+4:PSL_IPL_LO]};
            IPR_ASTLVL: mfpr_val_w = {29'd0, ipr_astlvl};
            IPR_SISR:   mfpr_val_w = {16'd0, ipr_sisr};
            IPR_ICCS:   mfpr_val_w = ipr_iccs;
            IPR_CADR:   mfpr_val_w = {24'd0, ipr_cadr};
            IPR_MSER:   mfpr_val_w = ipr_mser;
            IPR_MAPEN:  mfpr_val_w = {31'd0, ipr_mapen};
            IPR_SID:    mfpr_val_w = CVAX_SID;
            default:    mfpr_val_w = 32'd0;
        endcase

        chm_mode_w    = cur_info.sub_op[1:0] - 2'd2;
        rei_bad_w     = mem_rdata64[32+PSL_CM] ||
                        (mem_rdata64[32+PSL_CURMOD_LO+1:32+PSL_CURMOD_LO] < psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]) ||
                        (mem_rdata64[32+PSL_IS] && (psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO] != MODE_K || mem_rdata64[32+PSL_CURMOD_LO+1:32+PSL_CURMOD_LO] != MODE_K)) ||
                        (mem_rdata64[32+PSL_CURMOD_LO+1:32+PSL_CURMOD_LO] != MODE_K && mem_rdata64[32+PSL_IPL_LO+4:32+PSL_IPL_LO] != 5'd0) ||
                        (mem_rdata64[32+PSL_IPL_LO+4:32+PSL_IPL_LO] > psl[PSL_IPL_LO+4:PSL_IPL_LO]);
        rei_new_stk_w = {mem_rdata64[32+PSL_IS], mem_rdata64[32+PSL_CURMOD_LO+1:32+PSL_CURMOD_LO]};
        exc_new_stk_w = {(exc_new_is | mem_rdata64[0]), exc_new_mode};

        fpu_int_s32_w = fpu_res_lo[31:0];
        if (wb_dt == DT_B) begin
            fpu_sub_ovf_w = ($signed(fpu_int_s32_w) > 32'sd127) || ($signed(fpu_int_s32_w) < -32'sd128);
            fpu_sub_cc_w  = {fpu_int_s32_w[7], (fpu_int_s32_w[7:0] == 8'd0), fpu_sub_ovf_w, 1'b0};
        end else if (wb_dt == DT_W) begin
            fpu_sub_ovf_w = ($signed(fpu_int_s32_w) > 32'sd32767) || ($signed(fpu_int_s32_w) < -32'sd32768);
            fpu_sub_cc_w  = {fpu_int_s32_w[15], (fpu_int_s32_w[15:0] == 16'd0), fpu_sub_ovf_w, 1'b0};
        end else begin
            fpu_sub_ovf_w = 1'b0;
            fpu_sub_cc_w  = fpu_cc;
        end
    end

    // Unused bus signal sink
    logic _unused_bus;
    assign _unused_bus = (|mem_bus_addr) | (|mem_bus_wdata) | (|mem_bus_be) | (|mem_beat) |
                         (|wb_cc_save) | wb_is_hi | fpu_pending_trap | poly_phase |
                         (|str_cmp_len) | exc_is_int | exc_is_emul | cur_is_fd |
                         (|spec_byte) | (|mem_rdata64[63:32]) | (|op_val[0][63:32]) |
                         (|op_val[1][63:32]) | (|op_val[2][63:32]) | (|op_val[3][63:32]) |
                         (|op_val[4][63:32]) | (|op_val[5][63:32]) | (|if_peek_data[31:16]) |
                         (|if_avail) | (|tmp1[31:5]) | (|cur_info.sub_op[5:4]) | (|cur_info.dt1) | (|cur_info.dt2) |
                         (|mmu_mem_addr[1:0]) | cur_info.valid | cur_info.is_emulated | cur_info.privileged |
                         (|mem_pa1[8:0]) | (|mem_pa2[8:0]) | (|if_cur_va[31:2]) | (|if_cur_pa[1:0]) |
                         (|cur_mem_pa[1:0]);

    // Main sequential CPU FSM
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state            <= S_INIT;
            mem_ret_state    <= S_CHECK_IRQ;
            if_ret_state     <= S_FETCH_OP;
            fpu_ret_state    <= S_DONE_INSTR;
            halted           <= 1'b0;
            halt_code        <= 8'd0;
            commit_valid     <= 1'b0;
            commit_pc        <= 32'd0;
            commit_opcode    <= 16'd0;
            irq_ack          <= 1'b0;
            if_flush         <= 1'b0;
            if_flush_va      <= 32'd0;
            if_pop_en        <= 1'b0;
            if_pop_len       <= 3'd0;
            if_resp_valid    <= 1'b0;
            if_resp_data     <= 32'd0;
            if_resp_nbytes   <= 3'd0;
            if_resp_fault    <= 1'b0;
            if_resp_acv      <= 1'b0;
            if_resp_param    <= 3'd0;
            mmu_cmd_valid    <= 1'b0;
            mmu_cmd_op       <= 3'd0;
            mmu_cmd_va       <= 32'd0;
            mmu_cmd_mode     <= 2'd0;
            mmu_cmd_wr       <= 1'b0;
            fpu_cmd_valid    <= 1'b0;
            fpu_cmd_op       <= 6'd0;
            fpu_cmd_fmt      <= 2'd0;
            fpu_op_a         <= 64'd0;
            fpu_op_b         <= 64'd0;
            fpu_op_c         <= 32'd0;
            dec_is_fd        <= 1'b0;
            dec_op           <= 8'd0;
            cur_info         <= '0;
            cur_opcode       <= 16'd0;
            cur_is_fd        <= 1'b0;
            op_idx           <= 3'd0;
            spec_byte        <= 8'd0;
            spec_mode        <= 4'd0;
            spec_rn          <= 4'd0;
            spec_indexed     <= 1'b0;
            spec_idx_reg     <= 4'd0;
            spec_ea          <= 32'd0;
            spec_disp        <= 32'd0;
            spec_disp_len    <= 3'd0;
            sub_step         <= 4'd0;
            tmp0             <= 32'd0;
            tmp1             <= 32'd0;
            tmp2             <= 32'd0;
            tmp3             <= 32'd0;
            tmp_q            <= 64'd0;
            mask_r           <= 16'd0;
            reg_idx          <= 4'd0;
            wb_pending_trap  <= 1'b0;
            wb_arith_code    <= 32'd0;
            wb_cc_save       <= 4'd0;
            wb_is_hi         <= 1'b0;
            wb_dst_idx       <= 3'd0;
            wb_data          <= 64'd0;
            wb_dt            <= DT_L;
            lock_r           <= 1'b0;
            trace_trap_pend  <= 1'b0;
            fpu_pending_trap <= 1'b0;
            poly_deg         <= 16'd0;
            poly_tbl         <= 32'd0;
            poly_arg         <= 64'd0;
            poly_acc         <= 64'd0;
            poly_phase       <= 1'b0;
            str_fwd          <= 1'b1;
            str_rem_src      <= 16'd0;
            str_rem_dst      <= 16'd0;
            str_fill         <= 8'd0;
            str_src_a        <= 32'd0;
            str_dst_a        <= 32'd0;
            str_end_src      <= 32'd0;
            str_end_dst      <= 32'd0;
            str_cmp_len      <= 16'd0;
            exc_vec          <= 10'd0;
            exc_push_pc      <= 32'd0;
            exc_old_psl      <= 32'd0;
            exc_param0       <= 32'd0;
            exc_param1       <= 32'd0;
            exc_nparams      <= 2'd0;
            exc_is_fault     <= 1'b0;
            exc_is_int       <= 1'b0;
            exc_new_ipl      <= 5'd0;
            exc_new_mode     <= 2'd0;
            exc_new_is       <= 1'b0;
            exc_swi_clr      <= 4'd0;
            exc_is_chm       <= 1'b0;
            exc_is_emul      <= 1'b0;
            mem_is_phys      <= 1'b0;
            mem_is_wr        <= 1'b0;
            mem_va           <= 32'd0;
            mem_nbytes       <= 4'd0;
            mem_wdata64      <= 64'd0;
            mem_rdata64      <= 64'd0;
            mem_mode_ov      <= 2'd0;
            mem_pa1          <= 30'd0;
            mem_pa2          <= 30'd0;
            mem_beat         <= 4'd0;
            mem_bytes_done   <= 4'd0;
            mem_bus_addr     <= 32'd0;
            mem_bus_wdata    <= 32'd0;
            mem_bus_be       <= 4'd0;
            mem_fault_flag   <= 1'b0;
            mem_fault_acv    <= 1'b0;
            mem_fault_param  <= 3'd0;
            mem_fault_va     <= 32'd0;
            if_cur_va        <= 32'd0;
            if_cur_pa        <= 30'd0;
            psl              <= 32'h041F_0000;
            ipr_ksp          <= 32'd0;
            ipr_esp          <= 32'd0;
            ipr_ssp          <= 32'd0;
            ipr_usp          <= 32'd0;
            ipr_isp          <= 32'd0;
            ipr_p0br         <= 32'd0;
            ipr_p1br         <= 32'd0;
            ipr_sbr          <= 32'd0;
            ipr_p0lr         <= 22'd0;
            ipr_p1lr         <= 22'd0;
            ipr_slr          <= 22'd0;
            ipr_pcbb         <= 32'd0;
            ipr_scbb         <= 32'd0;
            ipr_astlvl       <= 3'd4;
            ipr_sisr         <= 16'd0;
            ipr_iccs         <= 32'd0;
            ipr_cadr         <= 8'd0;
            ipr_mser         <= 32'd0;
            ipr_mapen        <= 1'b0;
            pc_snap          <= 32'd0;
            for (r = 0; r < 16; r = r + 1) gpr[r] <= 32'd0;
            for (r = 0; r < 15; r = r + 1) gpr_snap[r] <= 32'd0;
            for (r = 0; r < 6; r = r + 1) begin
                op_val[r]    <= 64'd0;
                op_addr[r]   <= 32'd0;
                op_reg[r]    <= 4'd0;
                op_is_reg[r] <= 1'b0;
                op_is_lit[r] <= 1'b0;
            end
            alu_op     <= ALU_NOP;
            alu_src_dt <= DT_L;
            alu_dst_dt <= DT_L;
            alu_a      <= 64'd0;
            alu_b      <= 64'd0;
            alu_c      <= 64'd0;
        end else begin
            // One-cycle pulses
            commit_valid  <= 1'b0;
            irq_ack       <= 1'b0;
            if_flush      <= 1'b0;
            if_pop_en     <= 1'b0;
            if_resp_valid <= 1'b0;
            mmu_cmd_valid <= 1'b0;
            fpu_cmd_valid <= 1'b0;

            // Background ifetch request acceptance when allowed
            if (if_req_ready && state != S_IF_XLATE && state != S_IF_BUS &&
                state != S_MEM_XLATE1 && state != S_MEM_XLATE2 && state != S_MEM_BUS &&
                state != S_MMU_WAIT) begin
                if_cur_va     <= if_req_va;
                mmu_cmd_valid <= 1'b1;
                mmu_cmd_op    <= 3'd0;
                mmu_cmd_va    <= if_req_va;
                mmu_cmd_mode  <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                mmu_cmd_wr    <= 1'b0;
                if_ret_state  <= state;
                state         <= S_IF_XLATE;
            end else begin
                case (state)
                    // --------------------------------------------------------
                    // Reset initialization
                    // --------------------------------------------------------
                    S_INIT: begin
                        gpr[15]     <= start_pc;
                        gpr[14]     <= start_sp;
                        psl         <= start_psl;
                        if (start_psl[PSL_IS]) ipr_isp <= start_sp;
                        else case (start_psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO])
                            2'd0: ipr_ksp <= start_sp;
                            2'd1: ipr_esp <= start_sp;
                            2'd2: ipr_ssp <= start_sp;
                            default: ipr_usp <= start_sp;
                        endcase
                        if_flush    <= 1'b1;
                        if_flush_va <= start_pc;
                        state       <= S_CHECK_IRQ;
                    end

                    // --------------------------------------------------------
                    // Check pending trace, hardware, and software interrupts
                    // --------------------------------------------------------
                    S_CHECK_IRQ: begin
                        lock_r <= 1'b0;
                        if (trace_trap_pend) begin
                            trace_trap_pend <= 1'b0;
                            exc_vec      <= SCB_TRACE;
                            exc_push_pc  <= gpr[15];
                            exc_old_psl  <= psl;
                            exc_nparams  <= 2'd0;
                            exc_is_fault <= 1'b1;
                            exc_is_int   <= 1'b0;
                            exc_new_mode <= MODE_K;
                            exc_new_is   <= psl[PSL_IS];
                            exc_new_ipl  <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr  <= 4'd0;
                            exc_is_chm   <= 1'b0;
                            exc_is_emul  <= 1'b0;
                            state        <= S_EXC_START;
                        end else if (hw_irq_pend) begin
                            irq_ack      <= 1'b1;
                            exc_vec      <= irq_vec;
                            exc_push_pc  <= gpr[15];
                            exc_old_psl  <= psl;
                            exc_nparams  <= 2'd0;
                            exc_is_fault <= 1'b0;
                            exc_is_int   <= 1'b1;
                            exc_new_mode <= MODE_K;
                            exc_new_is   <= 1'b1;
                            exc_new_ipl  <= irq_level;
                            exc_swi_clr  <= 4'd0;
                            exc_is_chm   <= 1'b0;
                            exc_is_emul  <= 1'b0;
                            state        <= S_EXC_START;
                        end else if (swi_pend) begin
                            exc_vec      <= SCB_SWI_BASE + {4'd0, swi_best, 2'b00};
                            exc_push_pc  <= gpr[15];
                            exc_old_psl  <= psl;
                            exc_nparams  <= 2'd0;
                            exc_is_fault <= 1'b0;
                            exc_is_int   <= 1'b1;
                            exc_new_mode <= MODE_K;
                            exc_new_is   <= 1'b1;
                            exc_new_ipl  <= {1'b0, swi_best};
                            exc_swi_clr  <= swi_best;
                            exc_is_chm   <= 1'b0;
                            exc_is_emul  <= 1'b0;
                            state        <= S_EXC_START;
                        end else begin
                            // Snapshot architectural state at instruction boundary for fault rollback
                            for (r = 0; r < 15; r = r + 1) gpr_snap[r] <= gpr[r];
                            pc_snap         <= gpr[15];
                            trace_trap_pend <= psl[PSL_T];
                            wb_pending_trap <= 1'b0;
                            wb_arith_code   <= 32'd0;
                            fpu_pending_trap<= 1'b0;
                            state           <= S_FETCH_OP;
                        end
                    end

                    // --------------------------------------------------------
                    // I-fetch virtual translation & aligned word fetch
                    // --------------------------------------------------------
                    S_IF_XLATE: begin
                        if (mmu_cmd_done) begin
                            if (mmu_res_fault) begin
                                if_resp_valid  <= 1'b1;
                                if_resp_fault  <= 1'b1;
                                if_resp_acv    <= mmu_res_acv;
                                if_resp_param  <= mmu_res_param;
                                if_resp_nbytes <= 3'd0;
                                state          <= if_ret_state;
                            end else begin
                                if_cur_pa <= mmu_res_pa;
                                state     <= S_IF_BUS;
                            end
                        end
                    end

                    S_IF_BUS: begin
                        if (int_dal_ack) begin
                            if_resp_valid  <= 1'b1;
                            if_resp_fault  <= 1'b0;
                            if_resp_data   <= int_dal_rdata >> {if_cur_va[1:0], 3'b000};
                            if_resp_nbytes <= 3'd4 - {1'b0, if_cur_va[1:0]};
                            state          <= if_ret_state;
                        end
                    end

                    // --------------------------------------------------------
                    // Data memory virtual translate (page 1 & optional page 2) + word beats
                    // --------------------------------------------------------
                    S_MEM_XLATE1: begin
                        if (mmu_cmd_done) begin
                            if (mmu_res_fault) begin
                                mem_fault_flag  <= 1'b1;
                                mem_fault_acv   <= mmu_res_acv;
                                mem_fault_param <= mmu_res_param;
                                mem_fault_va    <= mem_va;
                                state           <= mem_ret_state;
                            end else begin
                                mem_pa1 <= mmu_res_pa;
                                // Check if access crosses a 512-byte page boundary
                                if (((mem_va + {28'd0, mem_nbytes} - 32'd1) & 32'hFFFF_FE00) != (mem_va & 32'hFFFF_FE00)) begin
                                    mmu_cmd_valid <= 1'b1;
                                    mmu_cmd_op    <= 3'd0;
                                    mmu_cmd_va    <= (mem_va + {28'd0, mem_nbytes} - 32'd1);
                                    mmu_cmd_mode  <= mem_mode_ov;
                                    mmu_cmd_wr    <= mem_is_wr;
                                    state         <= S_MEM_XLATE2;
                                end else begin
                                    mem_bytes_done <= 4'd0;
                                    mem_rdata64    <= 64'd0;
                                    mem_fault_flag <= 1'b0;
                                    state          <= S_MEM_BUS;
                                end
                            end
                        end
                    end

                    S_MEM_XLATE2: begin
                        if (mmu_cmd_done) begin
                            if (mmu_res_fault) begin
                                mem_fault_flag  <= 1'b1;
                                mem_fault_acv   <= mmu_res_acv;
                                mem_fault_param <= mmu_res_param;
                                mem_fault_va    <= (mem_va + {28'd0, mem_nbytes} - 32'd1);
                                state           <= mem_ret_state;
                            end else begin
                                mem_pa2        <= mmu_res_pa;
                                mem_bytes_done <= 4'd0;
                                mem_rdata64    <= 64'd0;
                                mem_fault_flag <= 1'b0;
                                state          <= S_MEM_BUS;
                            end
                        end
                    end

                    S_MEM_BUS: begin
                        if (int_dal_ack) begin
                            if (!mem_is_wr) begin
                                case (cur_beat_nbytes)
                                    3'd1: mem_rdata64 <= mem_rdata64 | ({56'd0, cur_beat_rdata_sh[7:0]} << {mem_bytes_done[2:0], 3'b000});
                                    3'd2: mem_rdata64 <= mem_rdata64 | ({48'd0, cur_beat_rdata_sh[15:0]} << {mem_bytes_done[2:0], 3'b000});
                                    3'd3: mem_rdata64 <= mem_rdata64 | ({40'd0, cur_beat_rdata_sh[23:0]} << {mem_bytes_done[2:0], 3'b000});
                                    default: mem_rdata64 <= mem_rdata64 | ({32'd0, cur_beat_rdata_sh[31:0]} << {mem_bytes_done[2:0], 3'b000});
                                endcase
                            end
                            if ((mem_bytes_done + {1'b0, cur_beat_nbytes}) >= mem_nbytes) begin
                                state <= mem_ret_state;
                            end else begin
                                mem_bytes_done <= mem_bytes_done + {1'b0, cur_beat_nbytes};
                            end
                        end
                    end

                    S_MMU_WAIT: begin
                        if (mmu_cmd_done) begin
                            if (cur_info.sub_op == 6'd7 || cur_info.sub_op == 6'd8) begin
                                // PROBER / PROBEW: Z=1 if inaccessible, Z=0 if accessible; N=0, V=0, C preserved
                                psl[3:0] <= {1'b0, mmu_res_fault, 1'b0, psl[PSL_C]};
                            end else if (tmp0[7:0] == IPR_TBCHK) begin
                                psl[PSL_V] <= mmu_res_tb_hit;
                            end
                            state <= S_DONE_INSTR;
                        end
                    end

                    // --------------------------------------------------------
                    // Fetch & decode opcode
                    // --------------------------------------------------------
                    S_FETCH_OP: begin
                        if (if_fault_pending) begin
                            exc_vec      <= if_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc  <= pc_snap;
                            exc_old_psl  <= psl;
                            exc_param0   <= {29'd0, if_fault_param};
                            exc_param1   <= if_fault_va;
                            exc_nparams  <= 2'd2;
                            exc_is_fault <= 1'b1;
                            exc_is_int   <= 1'b0;
                            exc_new_mode <= MODE_K;
                            exc_new_is   <= psl[PSL_IS];
                            exc_new_ipl  <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr  <= 4'd0;
                            exc_is_chm   <= 1'b0;
                            exc_is_emul  <= 1'b0;
                            state        <= S_EXC_START;
                        end else if (!if_pop_en && if_avail >= 4'd1) begin
                            if_pop_en <= 1'b1;
                            if_pop_len<= 3'd1;
                            gpr[15]   <= gpr[15] + 32'd1;
                            if (if_peek_data[7:0] == 8'hFD) begin
                                cur_is_fd <= 1'b1;
                                state     <= S_FETCH_OP2;
                            end else begin
                                cur_is_fd  <= 1'b0;
                                dec_is_fd  <= 1'b0;
                                dec_op     <= if_peek_data[7:0];
                                cur_opcode <= {8'd0, if_peek_data[7:0]};
                                state      <= S_DECODE;
                            end
                        end
                    end

                    S_FETCH_OP2: begin
                        if (if_fault_pending) begin
                            exc_vec      <= if_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc  <= pc_snap;
                            exc_old_psl  <= psl;
                            exc_param0   <= {29'd0, if_fault_param};
                            exc_param1   <= if_fault_va;
                            exc_nparams  <= 2'd2;
                            exc_is_fault <= 1'b1;
                            exc_is_int   <= 1'b0;
                            exc_new_mode <= MODE_K;
                            exc_new_is   <= psl[PSL_IS];
                            exc_new_ipl  <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr  <= 4'd0;
                            exc_is_chm   <= 1'b0;
                            exc_is_emul  <= 1'b0;
                            state        <= S_EXC_START;
                        end else if (!if_pop_en && if_avail >= 4'd1) begin
                            if_pop_en  <= 1'b1;
                            if_pop_len <= 3'd1;
                            gpr[15]    <= gpr[15] + 32'd1;
                            dec_is_fd  <= 1'b1;
                            dec_op     <= if_peek_data[7:0];
                            cur_opcode <= {8'hFD, if_peek_data[7:0]};
                            state      <= S_DECODE;
                        end
                    end

                    S_DECODE: begin
                        cur_info <= dec_info;
                        op_idx   <= 3'd0;
                        spec_indexed <= 1'b0;
                        if (!dec_info.valid || dec_info.op_class == CLS_RESERVED) begin
                            exc_vec <= SCB_PRIVINST;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl; exc_nparams <= 2'd0;
                            exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= MODE_K;
                            exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            state <= S_EXC_START;
                        end else if (dec_info.is_emulated) begin
                            // MicroVAX SCB 0xC8 Emulated Instruction trap (A-CPU-6)
                            exc_vec <= SCB_EMUL;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {16'd0, cur_opcode};
                            exc_param1 <= pc_snap;
                            exc_nparams <= 2'd2;
                            exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b1;
                            state <= S_EXC_START;
                        end else if (dec_info.privileged && (psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO] != MODE_K)) begin
                            exc_vec <= SCB_PRIVINST;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl; exc_nparams <= 2'd0;
                            exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= MODE_K;
                            exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            state <= S_EXC_START;
                        end else if (dec_info.num_ops == 3'd0) begin
                            state <= S_EXEC;
                        end else begin
                            state <= S_SPEC_MODE;
                        end
                    end

                    // --------------------------------------------------------
                    // Specifier Evaluation (all 21 VAX addressing modes)
                    // --------------------------------------------------------
                    S_SPEC_MODE: begin
                        if (if_fault_pending) begin
                            exc_vec <= if_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {29'd0, if_fault_param}; exc_param1 <= if_fault_va;
                            exc_nparams <= 2'd2; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                            exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                            exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            state <= S_EXC_START;
                        end else if (spec_cur_acc == ACC_BB) begin
                            if (!if_pop_en && if_avail >= 4'd1) begin
                                if_pop_en  <= 1'b1;
                                if_pop_len <= 3'd1;
                                gpr[15]    <= gpr[15] + 32'd1;
                                op_val[op_idx] <= {32'd0, gpr[15] + 32'd1 + {{24{if_peek_data[7]}}, if_peek_data[7:0]}};
                                op_is_reg[op_idx] <= 1'b0;
                                op_is_lit[op_idx] <= 1'b0;
                                state <= S_SPEC_NEXT;
                            end
                        end else if (spec_cur_acc == ACC_BW) begin
                            if (!if_pop_en && if_avail >= 4'd2) begin
                                if_pop_en  <= 1'b1;
                                if_pop_len <= 3'd2;
                                gpr[15]    <= gpr[15] + 32'd2;
                                op_val[op_idx] <= {32'd0, gpr[15] + 32'd2 + {{16{if_peek_data[15]}}, if_peek_data[15:0]}};
                                op_is_reg[op_idx] <= 1'b0;
                                op_is_lit[op_idx] <= 1'b0;
                                state <= S_SPEC_NEXT;
                            end
                        end else if (!if_pop_en && if_avail >= 4'd1) begin
                            if_pop_en  <= 1'b1;
                            if_pop_len <= 3'd1;
                            gpr[15]    <= gpr[15] + 32'd1;
                            spec_byte  <= if_peek_data[7:0];
                            spec_mode  <= if_peek_data[7:4];
                            spec_rn    <= if_peek_data[3:0];

                            case (if_peek_data[7:4])
                                4'h0, 4'h1, 4'h2, 4'h3: begin // Short literal
                                    if (spec_indexed || spec_cur_acc == ACC_W || spec_cur_acc == ACC_M ||
                                        spec_cur_acc == ACC_A || spec_cur_acc == ACC_V) begin
                                        exc_vec <= SCB_RESADDR;
                                        exc_push_pc <= pc_snap; exc_old_psl <= psl; exc_nparams <= 2'd0;
                                        exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= MODE_K;
                                        exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                        exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                        state <= S_EXC_START;
                                    end else begin
                                        if (spec_cur_dt == DT_F || spec_cur_dt == DT_D || spec_cur_dt == DT_G)
                                            op_val[op_idx] <= fp_short_lit(if_peek_data[5:0], spec_cur_dt);
                                        else
                                            op_val[op_idx] <= {58'd0, if_peek_data[5:0]};
                                        op_is_reg[op_idx] <= 1'b0;
                                        op_is_lit[op_idx] <= 1'b1;
                                        state <= S_SPEC_NEXT;
                                    end
                                end
                                4'h4: begin // Indexed [Rx]
                                    if (spec_indexed || if_peek_data[3:0] == 4'd15) begin
                                        exc_vec <= SCB_RESADDR;
                                        exc_push_pc <= pc_snap; exc_old_psl <= psl; exc_nparams <= 2'd0;
                                        exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= MODE_K;
                                        exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                        exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                        state <= S_EXC_START;
                                    end else begin
                                        spec_indexed <= 1'b1;
                                        spec_idx_reg <= if_peek_data[3:0];
                                        // Stay in S_SPEC_MODE to decode base operand
                                    end
                                end
                                4'h5: begin // Register Rn
                                    if (spec_indexed || spec_cur_acc == ACC_A) begin
                                        exc_vec <= SCB_RESADDR;
                                        exc_push_pc <= pc_snap; exc_old_psl <= psl; exc_nparams <= 2'd0;
                                        exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= MODE_K;
                                        exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                        exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                        state <= S_EXC_START;
                                    end else begin
                                        op_is_reg[op_idx] <= 1'b1;
                                        op_is_lit[op_idx] <= 1'b0;
                                        op_reg[op_idx]    <= if_peek_data[3:0];
                                        if (spec_cur_bytes == 4'd8 || spec_cur_acc == ACC_V) begin
                                            op_val[op_idx] <= {gpr[(if_peek_data[3:0] + 4'd1) & 4'hF], gpr[if_peek_data[3:0]]};
                                        end else begin
                                            op_val[op_idx] <= {32'd0, gpr[if_peek_data[3:0]]};
                                        end
                                        state <= S_SPEC_NEXT;
                                    end
                                end
                                4'h6: begin // Register deferred (Rn)
                                    spec_ea <= gpr[if_peek_data[3:0]] + spec_idx_off;
                                    spec_indexed <= 1'b0;
                                    state <= S_SPEC_RD;
                                end
                                4'h7: begin // Autodecrement -(Rn)
                                    gpr[if_peek_data[3:0]] <= spec_dec_val;
                                    spec_ea <= spec_dec_val + spec_idx_off;
                                    spec_indexed <= 1'b0;
                                    state <= S_SPEC_RD;
                                end
                                4'h8: begin // Autoincrement (Rn)+ / Immediate #imm (PC)+
                                    if (if_peek_data[3:0] == 4'd15) begin
                                        if (spec_indexed || spec_cur_acc == ACC_W || spec_cur_acc == ACC_M) begin
                                            exc_vec <= SCB_RESADDR;
                                            exc_push_pc <= pc_snap; exc_old_psl <= psl; exc_nparams <= 2'd0;
                                            exc_is_fault <= 1'b1; exc_is_int <= 1'b0; exc_new_mode <= MODE_K;
                                            exc_new_is <= psl[PSL_IS]; exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                            state <= S_EXC_START;
                                        end else begin
                                            sub_step <= 4'd0;
                                            tmp_q    <= 64'd0;
                                            state    <= S_SPEC_IMM;
                                        end
                                    end else begin
                                        spec_ea <= gpr[if_peek_data[3:0]] + (spec_indexed ? (gpr[spec_idx_reg] * {28'd0, spec_cur_bytes}) : 32'd0);
                                        gpr[if_peek_data[3:0]] <= gpr[if_peek_data[3:0]] + {28'd0, spec_cur_bytes};
                                        spec_indexed <= 1'b0;
                                        state <= S_SPEC_RD;
                                    end
                                end
                                4'h9: begin // Autoincrement deferred @(Rn)+ / Absolute @#addr
                                    if (if_peek_data[3:0] == 4'd15) begin
                                        spec_disp_len <= 3'd4;
                                        spec_disp     <= 32'd0;
                                        sub_step      <= 4'd0;
                                        state         <= S_SPEC_DISP;
                                    end else begin
                                        mem_is_phys   <= 1'b0;
                                        mem_is_wr     <= 1'b0;
                                        mem_va        <= gpr[if_peek_data[3:0]];
                                        mem_nbytes    <= 4'd4;
                                        mem_mode_ov   <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        gpr[if_peek_data[3:0]] <= gpr[if_peek_data[3:0]] + 32'd4;
                                        mmu_cmd_valid <= 1'b1;
                                        mmu_cmd_op    <= 3'd0;
                                        mmu_cmd_va    <= gpr[if_peek_data[3:0]];
                                        mmu_cmd_mode  <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        mmu_cmd_wr    <= 1'b0;
                                        mem_ret_state <= S_SPEC_DEFER;
                                        state         <= S_MEM_XLATE1;
                                    end
                                end
                                4'hA, 4'hB: begin spec_disp_len <= 3'd1; spec_disp <= 32'd0; sub_step <= 4'd0; state <= S_SPEC_DISP; end
                                4'hC, 4'hD: begin spec_disp_len <= 3'd2; spec_disp <= 32'd0; sub_step <= 4'd0; state <= S_SPEC_DISP; end
                                default:    begin spec_disp_len <= 3'd4; spec_disp <= 32'd0; sub_step <= 4'd0; state <= S_SPEC_DISP; end
                            endcase
                        end
                    end

                    S_SPEC_IMM: begin
                        if (if_fault_pending) begin
                            exc_vec <= if_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {29'd0, if_fault_param}; exc_param1 <= if_fault_va;
                            exc_nparams <= 2'd2; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                            exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                            exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            state <= S_EXC_START;
                        end else if (!if_pop_en && if_avail >= 4'd1) begin
                            if_pop_en  <= 1'b1;
                            if_pop_len <= 3'd1;
                            gpr[15]    <= gpr[15] + 32'd1;
                            if (spec_cur_acc == ACC_A || spec_cur_acc == ACC_V) begin
                                // Immediate address is PC before the bytes (rare); use snapshot
                                op_addr[op_idx] <= (sub_step == 4'd0) ? gpr[15] : op_addr[op_idx];
                            end
                            tmp_q <= tmp_q | ({56'd0, if_peek_data[7:0]} << {sub_step[2:0], 3'b000});
                            if ((sub_step + 4'd1) >= spec_cur_bytes) begin
                                op_val[op_idx]    <= tmp_q | ({56'd0, if_peek_data[7:0]} << {sub_step[2:0], 3'b000});
                                op_is_reg[op_idx] <= 1'b0;
                                op_is_lit[op_idx] <= 1'b1;
                                state <= S_SPEC_NEXT;
                            end else begin
                                sub_step <= sub_step + 4'd1;
                            end
                        end
                    end

                    S_SPEC_DISP: begin
                        if (if_fault_pending) begin
                            exc_vec <= if_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {29'd0, if_fault_param}; exc_param1 <= if_fault_va;
                            exc_nparams <= 2'd2; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                            exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                            exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            state <= S_EXC_START;
                        end else if (!if_pop_en && if_avail >= 4'd1) begin
                            if_pop_en  <= 1'b1;
                            if_pop_len <= 3'd1;
                            gpr[15]    <= gpr[15] + 32'd1;
                            spec_disp <= spec_disp_next;
                            if ((sub_step[2:0] + 3'd1) >= spec_disp_len) begin
                                if (spec_mode == 4'h9) begin
                                    spec_ea <= spec_disp_next + spec_idx_off;
                                    spec_indexed <= 1'b0;
                                    state <= S_SPEC_RD;
                                end else begin
                                    if (spec_mode[0]) begin
                                        mem_is_phys   <= 1'b0;
                                        mem_is_wr     <= 1'b0;
                                        mem_va        <= spec_disp_base;
                                        mem_nbytes    <= 4'd4;
                                        mem_mode_ov   <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        mmu_cmd_valid <= 1'b1;
                                        mmu_cmd_op    <= 3'd0;
                                        mmu_cmd_va    <= spec_disp_base;
                                        mmu_cmd_mode  <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        mmu_cmd_wr    <= 1'b0;
                                        mem_ret_state <= S_SPEC_DEFER;
                                        state         <= S_MEM_XLATE1;
                                    end else begin
                                        spec_ea <= spec_disp_ea;
                                        spec_indexed <= 1'b0;
                                        state <= S_SPEC_RD;
                                    end
                                end
                            end else begin
                                sub_step <= sub_step + 4'd1;
                            end
                        end
                    end

                    S_SPEC_DEFER: begin
                        if (mem_fault_flag) begin
                            exc_vec <= mem_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {29'd0, mem_fault_param}; exc_param1 <= mem_fault_va;
                            exc_nparams <= 2'd2; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                            exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                            exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            state <= S_EXC_START;
                        end else begin
                            spec_ea <= mem_rdata64[31:0] + (spec_indexed ? (gpr[spec_idx_reg] * {28'd0, spec_cur_bytes}) : 32'd0);
                            spec_indexed <= 1'b0;
                            state <= S_SPEC_RD;
                        end
                    end

                    S_SPEC_RD: begin
                        op_addr[op_idx]   <= spec_ea;
                        op_is_reg[op_idx] <= 1'b0;
                        op_is_lit[op_idx] <= 1'b0;
                        if (spec_cur_acc == ACC_A || spec_cur_acc == ACC_W || spec_cur_acc == ACC_V) begin
                            op_val[op_idx] <= {32'd0, spec_ea};
                            state <= S_SPEC_NEXT;
                        end else begin
                            // ACC_R or ACC_M: read operand from memory
                            mem_is_phys   <= 1'b0;
                            mem_is_wr     <= 1'b0;
                            mem_va        <= spec_ea;
                            mem_nbytes    <= spec_cur_bytes;
                            mem_mode_ov   <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1;
                            mmu_cmd_op    <= 3'd0;
                            mmu_cmd_va    <= spec_ea;
                            mmu_cmd_mode  <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_wr    <= 1'b0;
                            mem_ret_state <= S_SPEC_NEXT;
                            state         <= S_MEM_XLATE1;
                        end
                    end

                    S_SPEC_NEXT: begin
                        if (mem_fault_flag && (spec_cur_acc == ACC_R || spec_cur_acc == ACC_M) && !op_is_reg[op_idx] && !op_is_lit[op_idx]) begin
                            exc_vec <= mem_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {29'd0, mem_fault_param}; exc_param1 <= mem_fault_va;
                            exc_nparams <= 2'd2; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                            exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                            exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            mem_fault_flag <= 1'b0;
                            state <= S_EXC_START;
                        end else begin
                            if ((spec_cur_acc == ACC_R || spec_cur_acc == ACC_M) && !op_is_reg[op_idx] && !op_is_lit[op_idx]) begin
                                op_val[op_idx] <= mem_rdata64;
                            end
                            mem_fault_flag <= 1'b0;
                            if ((op_idx + 3'd1) >= cur_info.num_ops) begin
                                sub_step <= 4'd0;
                                state    <= S_EXEC;
                            end else begin
                                op_idx <= op_idx + 3'd1;
                                state  <= S_SPEC_MODE;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // Execution dispatch
                    // --------------------------------------------------------
                    S_EXEC: begin
                        case (cur_info.op_class)
                            // ---- 1-op, 2-op, 3-op ALU ----
                            CLS_ALU1: begin
                                alu_op     <= cur_info.sub_op[4:0];
                                alu_src_dt <= cur_info.dt0;
                                alu_dst_dt <= cur_info.dt0;
                                alu_a      <= op_val[0];
                                alu_b      <= op_val[0];
                                state      <= S_WB_START;
                                sub_step   <= 4'd0;
                                wb_dst_idx <= 3'd0;
                                wb_dt      <= cur_info.dt0;
                            end

                            CLS_ALU2: begin
                                alu_op     <= cur_info.sub_op[4:0];
                                alu_src_dt <= cur_info.dt0;
                                alu_dst_dt <= cur_info.dt1;
                                // For CMP, swap so ALU computes op0 - op1
                                if (cur_info.sub_op[4:0] == ALU_CMP) begin
                                    alu_a <= op_val[1];
                                    alu_b <= op_val[0];
                                end else begin
                                    alu_a <= op_val[0];
                                    alu_b <= op_val[1];
                                end
                                state      <= S_WB_START;
                                sub_step   <= 4'd0;
                                wb_dst_idx <= 3'd1;
                                wb_dt      <= cur_info.dt1;
                            end

                            ALU_CLS3: begin
                                alu_op     <= cur_info.sub_op[4:0];
                                alu_src_dt <= cur_info.dt0;
                                alu_dst_dt <= cur_info.dt2;
                                alu_a      <= op_val[0];
                                alu_b      <= op_val[1];
                                state      <= S_WB_START;
                                sub_step   <= 4'd0;
                                wb_dst_idx <= 3'd2;
                                wb_dt      <= cur_info.dt2;
                            end

                            CLS_MOVQ: begin
                                if (cur_info.sub_op == 6'd1) begin // CLRQ
                                    wb_data    <= 64'd0;
                                    wb_dst_idx <= 3'd0;
                                    wb_dt      <= DT_Q;
                                    psl[3:0]   <= {1'b0, 1'b1, 1'b0, psl[PSL_C]};
                                end else begin // MOVQ
                                    wb_data    <= op_val[0];
                                    wb_dst_idx <= 3'd1;
                                    wb_dt      <= DT_Q;
                                    psl[3:0]   <= {op_val[0][63], (op_val[0] == 64'd0), 1'b0, psl[PSL_C]};
                                end
                                sub_step <= 4'd1;
                                state    <= S_WB_START;
                            end

                            CLS_MOVA: begin
                                wb_data    <= {32'd0, op_addr[0]};
                                wb_dst_idx <= 3'd1;
                                wb_dt      <= DT_L;
                                psl[3:0]   <= {op_addr[0][31], (op_addr[0] == 32'd0), 1'b0, psl[PSL_C]};
                                sub_step   <= 4'd1;
                                state      <= S_WB_START;
                            end

                            CLS_PUSHA, CLS_PUSHL: begin
                                psl[3:0]  <= {push_val_w[31], (push_val_w == 32'd0), 1'b0, psl[PSL_C]};
                                gpr[14]   <= sp_dec4;
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= sp_dec4;
                                mem_nbytes <= 4'd4; mem_wdata64 <= {32'd0, push_val_w};
                                mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= sp_dec4;
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                mem_ret_state <= S_DONE_INSTR;
                                state <= S_MEM_XLATE1;
                            end

                            // ---- Integer MUL/DIV/EMUL/EDIV via 78132 ----
                            CLS_MUL_I: begin
                                if (fpu_cmd_ready) begin
                                    fpu_cmd_valid <= 1'b1;
                                    fpu_cmd_op    <= 6'd14; // FOP_MULL
                                    fpu_cmd_fmt   <= 2'd0;
                                    fpu_op_a      <= {32'd0, im_a_s};
                                    fpu_op_b      <= {32'd0, cur_info.is_3op ? ((cur_info.dt0==DT_B)?{{24{op_val[1][7]}},op_val[1][7:0]}:(cur_info.dt0==DT_W)?{{16{op_val[1][15]}},op_val[1][15:0]}:op_val[1][31:0]) : im_b_s};
                                    fpu_op_c      <= 32'd0;
                                    wb_dst_idx    <= cur_info.is_3op ? 3'd2 : 3'd1;
                                    wb_dt         <= cur_info.dt0;
                                    fpu_ret_state <= S_WB_START;
                                    sub_step      <= 4'd2;
                                    state         <= S_FPU_WAIT;
                                end
                            end

                            CLS_DIV_I: begin
                                if (fpu_cmd_ready) begin
                                    fpu_cmd_valid <= 1'b1;
                                    fpu_cmd_op    <= 6'd15; // FOP_DIVL
                                    fpu_cmd_fmt   <= 2'd0;
                                    fpu_op_a      <= {32'd0, im_a_s};
                                    fpu_op_b      <= {32'd0, im_b_s};
                                    fpu_op_c      <= 32'd0;
                                    wb_dst_idx    <= cur_info.is_3op ? 3'd2 : 3'd1;
                                    wb_dt         <= cur_info.dt0;
                                    fpu_ret_state <= S_WB_START;
                                    sub_step      <= 4'd2;
                                    state         <= S_FPU_WAIT;
                                end
                            end

                            CLS_EMUL: begin
                                if (fpu_cmd_ready) begin
                                    fpu_cmd_valid <= 1'b1;
                                    fpu_cmd_op    <= 6'd16; // FOP_EMUL
                                    fpu_cmd_fmt   <= 2'd0;
                                    fpu_op_a      <= {32'd0, op_val[0][31:0]};
                                    fpu_op_b      <= {32'd0, op_val[1][31:0]};
                                    fpu_op_c      <= op_val[2][31:0];
                                    wb_dst_idx    <= 3'd3;
                                    wb_dt         <= DT_Q;
                                    fpu_ret_state <= S_WB_START;
                                    sub_step      <= 4'd2;
                                    state         <= S_FPU_WAIT;
                                end
                            end

                            CLS_EDIV: begin
                                if (fpu_cmd_ready) begin
                                    fpu_cmd_valid <= 1'b1;
                                    fpu_cmd_op    <= 6'd17; // FOP_EDIV
                                    fpu_cmd_fmt   <= 2'd0;
                                    fpu_op_a      <= {32'd0, op_val[0][31:0]};
                                    fpu_op_b      <= op_val[1];
                                    fpu_op_c      <= 32'd0;
                                    wb_dst_idx    <= 3'd2;
                                    wb_dt         <= DT_L;
                                    fpu_ret_state <= S_WB_START;
                                    sub_step      <= 4'd3; // write quo to op2 and rem to op3
                                    state         <= S_FPU_WAIT;
                                end
                            end

                            // ---- F/D/G floating-point via 78132 ----
                            CLS_FPU: begin
                                if (fpu_cmd_ready) begin
                                    fpu_cmd_valid <= 1'b1;
                                    fpu_cmd_op    <= cur_info.sub_op;
                                    fpu_cmd_fmt   <= cur_info.fp_fmt;
                                    fpu_op_a      <= op_val[0];
                                    fpu_op_b      <= (cur_info.sub_op == 6'd13) ? op_val[2] : op_val[1]; // EMOD: op2 is muld
                                    fpu_op_c      <= (cur_info.sub_op == 6'd13) ? op_val[1][31:0] :
                                                     (cur_info.sub_op == 6'd9)  ? {30'd0, cur_info.dt0[1:0]} :
                                                     (cur_info.sub_op == 6'd10) ? {30'd0, cur_info.dt1[1:0]} :
                                                     (cur_info.sub_op == 6'd12) ? ((cur_info.dt0==DT_F)?32'd0:(cur_info.dt0==DT_D)?32'd1:32'd2) :
                                                                                   32'd0;
                                    wb_dst_idx    <= (cur_info.sub_op == 6'd13) ? 3'd3 :
                                                     cur_info.is_3op            ? 3'd2 : 3'd1;
                                    wb_dt         <= (cur_info.sub_op == 6'd13) ? DT_L :
                                                     cur_info.is_3op            ? cur_info.dt2 : cur_info.dt1;
                                    sub_step      <= (cur_info.sub_op == 6'd13) ? 4'd3 :
                                                     (cur_info.sub_op == 6'd5 || cur_info.sub_op == 6'd6) ? 4'd4 : 4'd2;
                                    fpu_ret_state <= S_WB_START;
                                    state         <= S_FPU_WAIT;
                                end
                            end

                            // ---- Shifts ----
                            CLS_SHIFT: begin
                                alu_op     <= cur_info.sub_op[4:0];
                                alu_src_dt <= cur_info.dt0;
                                alu_dst_dt <= cur_info.dt2;
                                alu_a      <= op_val[0];
                                alu_b      <= op_val[1];
                                wb_dst_idx <= 3'd2;
                                wb_dt      <= cur_info.dt2;
                                sub_step   <= 4'd0;
                                state      <= S_WB_START;
                            end

                            // ---- Variable-length bit fields ----
                            CLS_BITF: begin
                                // op0=pos (or src for INSV), op1=size (pos for INSV), op2=base_addr (size for INSV), op3=dst (base_addr for INSV)
                                if (cur_info.sub_op[4:0] == ALU_INSV) begin
                                    if (op_val[2][7:0] > 8'd32) begin
                                        exc_vec <= SCB_RESOP; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                        exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                        exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                        exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                        exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                        state <= S_EXC_START;
                                    end else if (op_is_reg[3]) begin
                                        if (op_val[2][5:0] != 6'd0) begin
                                            gpr[op_reg[3]] <= bf_ins_reg_w[31:0];
                                            if (({1'b0, op_val[1][4:0]} + op_val[2][5:0]) > 6'd32)
                                                gpr[(op_reg[3] + 4'd1) & 4'hF] <= bf_ins_reg_w[63:32];
                                        end
                                        state <= S_DONE_INSTR;
                                    end else if (sub_step == 4'd0) begin
                                        tmp0 <= bf_addr_13;
                                        tmp1 <= {29'd0, op_val[1][2:0]};
                                        mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= bf_addr_13;
                                        mem_nbytes <= 4'd5; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= bf_addr_13;
                                        mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                        sub_step <= 4'd1;
                                        mem_ret_state <= S_EXEC;
                                        state <= S_MEM_XLATE1;
                                    end else begin
                                        if (op_val[2][5:0] != 6'd0) begin
                                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= tmp0;
                                            mem_nbytes <= 4'd5; mem_wdata64 <= bf_ins_mem_w;
                                            mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= tmp0;
                                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                            mem_ret_state <= S_DONE_INSTR;
                                            state <= S_MEM_XLATE1;
                                        end else begin
                                            state <= S_DONE_INSTR;
                                        end
                                    end
                                end else begin
                                    // EXTV/EXTZV/CMPV/CMPZV/FFS/FFC
                                    if (op_val[1][7:0] > 8'd32) begin
                                        exc_vec <= SCB_RESOP; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                        exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                        exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                        exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                        exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                        state <= S_EXC_START;
                                    end else if (!op_is_reg[2] && sub_step == 4'd0) begin
                                        tmp0 <= bf_addr_02;
                                        tmp1 <= {29'd0, op_val[0][2:0]};
                                        mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= bf_addr_02;
                                        mem_nbytes <= 4'd5; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= bf_addr_02;
                                        mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                        sub_step <= 4'd1;
                                        mem_ret_state <= S_EXEC;
                                        state <= S_MEM_XLATE1;
                                    end else if (sub_step == 4'd2) begin
                                        // CMPV / CMPZV step 2: compare extracted value tmp2 vs op_val[3]
                                        alu_op     <= ALU_CMP;
                                        alu_src_dt <= DT_L;
                                        alu_dst_dt <= DT_L;
                                        alu_b      <= {32'd0, tmp2};
                                        alu_a      <= op_val[3];
                                        sub_step   <= 4'd5; // flags only
                                        state      <= S_WB_START;
                                    end else begin
                                        if (cur_info.sub_op[4:0] == ALU_CMPV)      alu_op <= ALU_EXTV;
                                        else if (cur_info.sub_op[4:0] == ALU_CMPZV) alu_op <= ALU_EXTZV;
                                        else                                        alu_op <= cur_info.sub_op[4:0];
                                        alu_src_dt <= DT_L;
                                        alu_dst_dt <= DT_L;
                                        alu_a      <= op_is_reg[2] ? op_val[0] : {61'd0, tmp1[2:0]};
                                        alu_b      <= op_val[1];
                                        alu_c      <= op_is_reg[2] ? op_val[2] : mem_rdata64;
                                        if (cur_info.sub_op[4:0] == ALU_CMPV || cur_info.sub_op[4:0] == ALU_CMPZV) begin
                                            sub_step <= 4'd6;
                                            state    <= S_WB_START;
                                        end else begin
                                            wb_dst_idx <= 3'd3;
                                            wb_dt      <= DT_L;
                                            sub_step   <= 4'd0;
                                            state      <= S_WB_START;
                                        end
                                    end
                                end
                            end

                            // ---- Branches ----
                            CLS_BRANCH: begin
                                if (cur_info.sub_op == 6'd2) begin // JMP
                                    gpr[15]     <= op_addr[0];
                                    if_flush    <= 1'b1;
                                    if_flush_va <= op_addr[0];
                                    state       <= S_DONE_INSTR;
                                end else if (cur_info.sub_op <= 6'd14) begin
                                    if (br_cond) begin
                                        gpr[15]     <= op_val[0][31:0];
                                        if_flush    <= 1'b1;
                                        if_flush_va <= op_val[0][31:0];
                                    end
                                    state <= S_DONE_INSTR;
                                end else if (cur_info.sub_op == 6'd15 || cur_info.sub_op == 6'd16) begin
                                    // BLBS / BLBC
                                    if ((cur_info.sub_op == 6'd15 && op_val[0][0]) ||
                                        (cur_info.sub_op == 6'd16 && !op_val[0][0])) begin
                                        gpr[15]     <= op_val[1][31:0];
                                        if_flush    <= 1'b1;
                                        if_flush_va <= op_val[1][31:0];
                                    end
                                    state <= S_DONE_INSTR;
                                end else begin
                                    // BB{S,C}[{S,C,SI,CI}]
                                    if (op_is_reg[1]) begin
                                        if (cur_info.sub_op == 6'd19 || cur_info.sub_op == 6'd20 || cur_info.sub_op == 6'd23)
                                            gpr[op_reg[1]] <= op_val[1][31:0] | (32'd1 << op_val[0][4:0]);
                                        else if (cur_info.sub_op == 6'd21 || cur_info.sub_op == 6'd22 || cur_info.sub_op == 6'd24)
                                            gpr[op_reg[1]] <= op_val[1][31:0] & ~(32'd1 << op_val[0][4:0]);
                                        if (((cur_info.sub_op==6'd17||cur_info.sub_op==6'd19||cur_info.sub_op==6'd21||cur_info.sub_op==6'd23) && bf_old_reg_w) ||
                                            ((cur_info.sub_op==6'd18||cur_info.sub_op==6'd20||cur_info.sub_op==6'd22||cur_info.sub_op==6'd24) && !bf_old_reg_w)) begin
                                            gpr[15]     <= op_val[2][31:0];
                                            if_flush    <= 1'b1;
                                            if_flush_va <= op_val[2][31:0];
                                        end
                                        state <= S_DONE_INSTR;
                                    end else if (sub_step == 4'd0) begin
                                        tmp0 <= bf_addr_01;
                                        tmp1 <= {29'd0, op_val[0][2:0]};
                                        if (cur_info.sub_op >= 6'd23) lock_r <= 1'b1;
                                        mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= bf_addr_01;
                                        mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= bf_addr_01;
                                        mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                        sub_step <= 4'd1;
                                        mem_ret_state <= S_EXEC;
                                        state <= S_MEM_XLATE1;
                                    end else begin
                                        if (((cur_info.sub_op==6'd17||cur_info.sub_op==6'd19||cur_info.sub_op==6'd21||cur_info.sub_op==6'd23) && bf_old_mem_w) ||
                                            ((cur_info.sub_op==6'd18||cur_info.sub_op==6'd20||cur_info.sub_op==6'd22||cur_info.sub_op==6'd24) && !bf_old_mem_w)) begin
                                            gpr[15]     <= op_val[2][31:0];
                                            if_flush    <= 1'b1;
                                            if_flush_va <= op_val[2][31:0];
                                        end
                                        if (cur_info.sub_op >= 6'd19) begin
                                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= tmp0;
                                            mem_nbytes <= 4'd1;
                                            mem_wdata64 <= {56'd0, (cur_info.sub_op==6'd19||cur_info.sub_op==6'd20||cur_info.sub_op==6'd23) ?
                                                            (mem_rdata64[7:0] | (8'd1 << tmp1[2:0])) :
                                                            (mem_rdata64[7:0] & ~(8'd1 << tmp1[2:0]))};
                                            mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= tmp0;
                                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                            mem_ret_state <= S_DONE_INSTR;
                                            state <= S_MEM_XLATE1;
                                        end else begin
                                            state <= S_DONE_INSTR;
                                        end
                                    end
                                end
                            end

                            // ---- Loops (AOB*, SOB*, ACB*) ----
                            CLS_LOOP: state <= S_LOOP_EXEC;

                            // ---- CASE ----
                            CLS_CASE: state <= S_CASE_EXEC;

                            // ---- Subroutines (BSBB/BSBW/JSB/RSB) ----
                            CLS_SUBR: begin
                                if (cur_info.sub_op == 6'd3 && sub_step == 4'd0) begin // RSB
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= gpr[14];
                                    mem_nbytes <= 4'd4; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    gpr[14] <= gpr[14] + 32'd4;
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= gpr[14];
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1;
                                    mem_ret_state <= S_EXEC;
                                    state <= S_MEM_XLATE1;
                                end else if (sub_step == 4'd0) begin
                                    gpr[14] <= sp_dec4;
                                    tmp0 <= (cur_info.sub_op == 6'd2) ? op_addr[0] : op_val[0][31:0];
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= sp_dec4;
                                    mem_nbytes <= 4'd4; mem_wdata64 <= {32'd0, gpr[15]};
                                    mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= sp_dec4;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                    sub_step <= 4'd2;
                                    mem_ret_state <= S_EXEC;
                                    state <= S_MEM_XLATE1;
                                end else if (sub_step == 4'd1) begin
                                    gpr[15]     <= mem_rdata64[31:0];
                                    if_flush    <= 1'b1;
                                    if_flush_va <= mem_rdata64[31:0];
                                    state       <= S_DONE_INSTR;
                                end else begin
                                    gpr[15]     <= tmp0;
                                    if_flush    <= 1'b1;
                                    if_flush_va <= tmp0;
                                    state       <= S_DONE_INSTR;
                                end
                            end

                            // ---- CALLG / CALLS / RET ----
                            CLS_CALL: begin
                                sub_step <= 4'd0;
                                if (cur_info.sub_op == 6'd2) state <= S_RET_EXEC;
                                else                         state <= S_CALL_EXEC;
                            end

                            // ---- PUSHR / POPR ----
                            CLS_STACKR: begin
                                mask_r   <= op_val[0][15:0];
                                reg_idx  <= (cur_info.sub_op == 6'd0) ? 4'd14 : 4'd0;
                                sub_step <= 4'd0;
                                state    <= S_STACKR_EXEC;
                            end

                            // ---- CVAX string instructions (MOVC3/5, CMPC3/5, LOCC, SKPC, SCANC, SPANC) ----
                            CLS_STR: begin
                                case (cur_info.sub_op)
                                    6'd0: begin // MOVC3
                                        str_rem_src <= op_val[0][15:0];
                                        str_rem_dst <= op_val[0][15:0];
                                        str_fill    <= 8'd0;
                                        str_src_a   <= op_addr[1];
                                        str_dst_a   <= op_addr[2];
                                        str_end_src <= op_addr[1] + {16'd0, op_val[0][15:0]};
                                        str_end_dst <= op_addr[2] + {16'd0, op_val[0][15:0]};
                                        str_fwd     <= (op_addr[2] <= op_addr[1]) || (op_addr[2] >= (op_addr[1] + {16'd0, op_val[0][15:0]}));
                                        str_cmp_len <= op_val[0][15:0];
                                        psl[3:0]    <= 4'b0100;
                                    end
                                    6'd1: begin // MOVC5
                                        str_rem_src <= op_val[0][15:0];
                                        str_rem_dst <= op_val[3][15:0];
                                        str_fill    <= op_val[2][7:0];
                                        str_src_a   <= op_addr[1];
                                        str_dst_a   <= op_addr[4];
                                        str_end_src <= op_addr[1] + {16'd0, (op_val[0][15:0] < op_val[3][15:0]) ? op_val[0][15:0] : op_val[3][15:0]};
                                        str_end_dst <= op_addr[4] + {16'd0, op_val[3][15:0]};
                                        str_fwd     <= (op_addr[4] <= op_addr[1]) || (op_addr[4] >= (op_addr[1] + {16'd0, op_val[0][15:0]}));
                                        psl[3:0]    <= {($signed(op_val[0][15:0]) < $signed(op_val[3][15:0])),
                                                        (op_val[0][15:0] == op_val[3][15:0]),
                                                        1'b0,
                                                        (op_val[0][15:0] < op_val[3][15:0])};
                                    end
                                    6'd2: begin // CMPC3: len(op0), a1(op1), a2(op2)
                                        str_rem_src <= op_val[0][15:0];
                                        str_rem_dst <= op_val[0][15:0];
                                        str_fill    <= 8'd0;
                                        str_src_a   <= op_addr[1];
                                        str_dst_a   <= op_addr[2];
                                        str_fwd     <= 1'b1;
                                    end
                                    6'd3: begin // CMPC5: len1(op0), a1(op1), fill(op2), len2(op3), a2(op4)
                                        str_rem_src <= op_val[0][15:0];
                                        str_rem_dst <= op_val[3][15:0];
                                        str_fill    <= op_val[2][7:0];
                                        str_src_a   <= op_addr[1];
                                        str_dst_a   <= op_addr[4];
                                        str_fwd     <= 1'b1;
                                    end
                                    6'd4, 6'd5: begin // LOCC/SKPC: ch(op0), len(op1), addr(op2)
                                        str_fill    <= op_val[0][7:0];
                                        str_rem_src <= op_val[1][15:0];
                                        str_rem_dst <= 16'd0;
                                        str_src_a   <= op_addr[2];
                                        str_fwd     <= 1'b1;
                                    end
                                    default: begin // SCANC/SPANC (6/7): len(op0), addr(op1), tbl(op2), mask(op3)
                                        str_rem_src <= op_val[0][15:0];
                                        str_rem_dst <= 16'd0;
                                        str_src_a   <= op_addr[1];
                                        str_dst_a   <= op_addr[2];
                                        str_fill    <= op_val[3][7:0];
                                        str_fwd     <= 1'b1;
                                    end
                                endcase
                                sub_step <= 4'd0;
                                state    <= S_STR_EXEC;
                            end

                            // ---- Queues ----
                            CLS_QUEUE: begin
                                sub_step <= 4'd0;
                                if (cur_info.sub_op >= 6'd2) lock_r <= 1'b1;
                                state <= S_QUEUE_EXEC;
                            end

                            // ---- POLYF/D/G ----
                            CLS_POLY: begin
                                poly_arg   <= op_val[0];
                                poly_deg   <= op_val[1][15:0];
                                poly_tbl   <= op_addr[2];
                                poly_phase <= 1'b0;
                                sub_step   <= 4'd0;
                                state      <= S_POLY_EXEC;
                            end

                            // ---- INDEX ----
                            CLS_INDEX: begin
                                // op0=sub, op1=low, op2=high, op3=size, op4=indexin, op5=dst
                                if ($signed(op_val[0][31:0]) < $signed(op_val[1][31:0]) ||
                                    $signed(op_val[0][31:0]) > $signed(op_val[2][31:0])) begin
                                    wb_data    <= {32'd0, (op_val[4][31:0] + op_val[0][31:0]) * op_val[3][31:0]};
                                    wb_dst_idx <= 3'd5;
                                    wb_dt      <= DT_L;
                                    psl[3:0]   <= 4'b0010; // V=1 (subscript range)
                                end else begin
                                    wb_data    <= {32'd0, idx_u_w};
                                    wb_dst_idx <= 3'd5;
                                    wb_dt      <= DT_L;
                                    psl[3:0]   <= {idx_u_w[31], (idx_u_w == 32'd0), 1'b0, 1'b0};
                                end
                                sub_step <= 4'd1;
                                state    <= S_WB_START;
                            end

                            // ---- ADAWI ----
                            CLS_ADAWI: begin
                                if (!op_is_reg[1] && op_addr[1][0]) begin
                                    exc_vec <= SCB_RESOP; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                    exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                    exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                    exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                    exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                    state <= S_EXC_START;
                                end else begin
                                    lock_r <= 1'b1;
                                    alu_op <= ALU_ADD; alu_src_dt <= DT_W; alu_dst_dt <= DT_W;
                                    alu_a  <= op_val[0]; alu_b <= op_val[1];
                                    wb_dst_idx <= 3'd1; wb_dt <= DT_W;
                                    sub_step <= 4'd0;
                                    state <= S_WB_START;
                                end
                            end

                            // ---- System / Privileged ----
                            CLS_SYS: begin
                                sub_step <= 4'd0;
                                state    <= S_SYS_EXEC;
                            end

                            default: state <= S_DONE_INSTR;
                        endcase
                    end

                    // --------------------------------------------------------
                    // FPU / integer mul-div completion
                    // --------------------------------------------------------
                    S_FPU_WAIT: begin
                        if (fpu_resp_valid) begin
                            if (fpu_trap == 4'd1) begin // RESOP fault
                                exc_vec <= SCB_RESOP; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                state <= S_EXC_START;
                            end else if (fpu_trap == 4'd2 || fpu_trap == 4'd3 || fpu_trap == 4'd4) begin
                                // FOVF (8), FDIVZ (9), FUVF (10) fault
                                exc_vec <= SCB_ARITH;
                                exc_push_pc <= pc_snap;
                                exc_old_psl <= psl;
                                exc_param0  <= (fpu_trap == 4'd2) ? ARITH_FLT_OVF :
                                               (fpu_trap == 4'd3) ? ARITH_FLT_DIVZ : ARITH_FLT_UVF;
                                exc_nparams <= 2'd1; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                state <= S_EXC_START;
                            end else if (fpu_trap == 4'd6) begin // INT DIVZ trap
                                psl[3:0]        <= fpu_cc;
                                wb_pending_trap <= 1'b1;
                                wb_arith_code   <= ARITH_INT_DIVZ;
                                if (fpu_ret_state == S_WB_START) begin
                                    state <= S_DONE_INSTR;
                                end else begin
                                    state <= fpu_ret_state;
                                end
                            end else begin
                                wb_data  <= (cur_info.op_class == CLS_FPU && cur_info.sub_op == 6'd13) ? {32'd0, fpu_res_hi} : fpu_res_lo;
                                tmp_q    <= fpu_res_lo;
                                tmp0     <= fpu_res_hi;
                                if ((cur_info.op_class == CLS_MUL_I || cur_info.op_class == CLS_DIV_I) && (wb_dt == DT_B || wb_dt == DT_W)) begin
                                    psl[3:0] <= fpu_sub_cc_w;
                                    if (fpu_sub_ovf_w && psl[PSL_IV]) begin
                                        wb_pending_trap <= 1'b1;
                                        wb_arith_code   <= ARITH_INT_OVF;
                                    end
                                end else begin
                                    psl[3:0] <= fpu_cc;
                                    if (fpu_trap == 4'd5) begin
                                        wb_pending_trap <= 1'b1;
                                        wb_arith_code   <= ARITH_INT_OVF;
                                    end
                                end
                                state <= fpu_ret_state;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // Operand Writeback (sub_step: 0=ALU wb, 1=wb_data, 2=FPU wb,
                    //                     3=dual wb (EMOD/EDIV), 4=flags only, 5=CMPV finish, 6=CMPV mid)
                    // --------------------------------------------------------
                    S_WB_START: begin
                        if (sub_step == 4'd4) begin
                            state <= S_DONE_INSTR;
                        end else if (sub_step == 4'd5) begin
                            psl[3:0] <= alu_cc_out;
                            state    <= S_DONE_INSTR;
                        end else if (sub_step == 4'd6) begin
                            tmp2     <= alu_res[31:0];
                            sub_step <= 4'd2;
                            state    <= S_EXEC;
                        end else begin
                            if (sub_step == 4'd0) begin
                                psl[3:0] <= alu_cc_out;
                                if (alu_int_ovf && psl[PSL_IV]) begin
                                    wb_pending_trap <= 1'b1;
                                    wb_arith_code   <= ARITH_INT_OVF;
                                end
                                wb_data <= alu_res;
                                // Skip write for CMP/TST/BIT
                                if (alu_op == ALU_CMP || alu_op == ALU_TST || alu_op == ALU_BIT) begin
                                    state <= S_DONE_INSTR;
                                end else begin
                                    state <= S_WB_NEXT;
                                end
                            end else begin
                                state <= S_WB_NEXT;
                            end
                        end
                    end

                    S_WB_NEXT: begin
                        if (op_is_reg[wb_dst_idx]) begin
                            case (wb_dt)
                                DT_B: gpr[op_reg[wb_dst_idx]] <= {gpr[op_reg[wb_dst_idx]][31:8],  wb_data[7:0]};
                                DT_W: gpr[op_reg[wb_dst_idx]] <= {gpr[op_reg[wb_dst_idx]][31:16], wb_data[15:0]};
                                DT_Q, DT_D, DT_G: begin
                                    gpr[op_reg[wb_dst_idx]]                 <= wb_data[31:0];
                                    gpr[(op_reg[wb_dst_idx] + 4'd1) & 4'hF] <= wb_data[63:32];
                                end
                                default: gpr[op_reg[wb_dst_idx]] <= wb_data[31:0];
                            endcase
                            if (sub_step == 4'd3) begin
                                // Dual writeback second operand: EMOD frac->op4, EDIV rem->op3
                                wb_dst_idx <= (cur_info.op_class == CLS_EDIV) ? 3'd3 : 3'd4;
                                wb_data    <= (cur_info.op_class == CLS_EDIV) ? {32'd0, tmp0} : tmp_q;
                                wb_dt      <= (cur_info.op_class == CLS_EDIV) ? DT_L :
                                              (cur_info.fp_fmt == 2'd0) ? DT_F :
                                              (cur_info.fp_fmt == 2'd1) ? DT_D : DT_G;
                                sub_step   <= 4'd1;
                                state      <= S_WB_NEXT;
                            end else begin
                                state <= S_DONE_INSTR;
                            end
                        end else begin
                            mem_is_phys   <= 1'b0;
                            mem_is_wr     <= 1'b1;
                            mem_va        <= op_addr[wb_dst_idx];
                            mem_nbytes    <= dt_bytes(wb_dt);
                            mem_wdata64   <= wb_data;
                            mem_mode_ov   <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1;
                            mmu_cmd_op    <= 3'd0;
                            mmu_cmd_va    <= op_addr[wb_dst_idx];
                            mmu_cmd_mode  <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_wr    <= 1'b1;
                            if (sub_step == 4'd3) begin
                                wb_dst_idx    <= (cur_info.op_class == CLS_EDIV) ? 3'd3 : 3'd4;
                                wb_data       <= (cur_info.op_class == CLS_EDIV) ? {32'd0, tmp0} : tmp_q;
                                wb_dt         <= (cur_info.op_class == CLS_EDIV) ? DT_L :
                                                 (cur_info.fp_fmt == 2'd0) ? DT_F :
                                                 (cur_info.fp_fmt == 2'd1) ? DT_D : DT_G;
                                sub_step      <= 4'd1;
                                mem_ret_state <= S_WB_NEXT;
                            end else begin
                                mem_ret_state <= S_DONE_INSTR;
                            end
                            state <= S_MEM_XLATE1;
                        end
                    end

                    // --------------------------------------------------------
                    // Loops: AOBLSS, AOBLEQ, SOBGEQ, SOBGTR, ACB{B,W,L,F,D,G}
                    // --------------------------------------------------------
                    S_LOOP_EXEC: begin
                        if (cur_info.sub_op <= 6'd3) begin
                            wb_dst_idx <= (cur_info.sub_op <= 6'd1) ? 3'd1 : 3'd0;
                            psl[3:0]   <= {loop_next_w[31], (loop_next_w == 32'd0), loop_ovf_w, psl[PSL_C]};
                            if (loop_ovf_w && psl[PSL_IV]) begin
                                wb_pending_trap <= 1'b1; wb_arith_code <= ARITH_INT_OVF;
                            end
                            if (loop_take_w) begin
                                gpr[15]     <= (cur_info.sub_op <= 6'd1) ? op_val[2][31:0] : op_val[1][31:0];
                                if_flush    <= 1'b1;
                                if_flush_va <= (cur_info.sub_op <= 6'd1) ? op_val[2][31:0] : op_val[1][31:0];
                            end
                            wb_data  <= {32'd0, loop_next_w};
                            wb_dt    <= DT_L;
                            sub_step <= 4'd1;
                            state    <= S_WB_NEXT;
                        end else if (cur_info.sub_op <= 6'd6) begin
                            psl[3:0] <= acb_cc_w;
                            if (acb_ovf_w && psl[PSL_IV]) begin
                                wb_pending_trap <= 1'b1; wb_arith_code <= ARITH_INT_OVF;
                            end
                            if (acb_take_w) begin
                                gpr[15]     <= op_val[3][31:0];
                                if_flush    <= 1'b1;
                                if_flush_va <= op_val[3][31:0];
                            end
                            wb_dst_idx <= 3'd2;
                            wb_data    <= {32'd0, acb_sum_w};
                            wb_dt      <= cur_info.dt0;
                            sub_step   <= 4'd1;
                            state      <= S_WB_NEXT;
                        end else begin
                            if (sub_step == 4'd0 && fpu_cmd_ready) begin
                                fpu_cmd_valid <= 1'b1; fpu_cmd_op <= 6'd1; fpu_cmd_fmt <= cur_info.fp_fmt;
                                fpu_op_a <= op_val[1]; fpu_op_b <= op_val[2]; fpu_op_c <= 32'd0;
                                sub_step <= 4'd1; fpu_ret_state <= S_LOOP_EXEC; state <= S_FPU_WAIT;
                            end else if (sub_step == 4'd1 && fpu_cmd_ready) begin
                                poly_acc <= wb_data;
                                fpu_cmd_valid <= 1'b1; fpu_cmd_op <= 6'd5; fpu_cmd_fmt <= cur_info.fp_fmt;
                                fpu_op_a <= wb_data; fpu_op_b <= op_val[0]; fpu_op_c <= 32'd0;
                                sub_step <= 4'd2; fpu_ret_state <= S_LOOP_EXEC; state <= S_FPU_WAIT;
                            end else if (sub_step == 4'd2) begin
                                if (op_val[1][15] ? (!psl[PSL_N]) : (psl[PSL_N] | psl[PSL_Z])) begin
                                    gpr[15]     <= op_val[3][31:0];
                                    if_flush    <= 1'b1;
                                    if_flush_va <= op_val[3][31:0];
                                end
                                psl[3:0]   <= {poly_acc[15], (poly_acc == 64'd0), 1'b0, psl[PSL_C]};
                                wb_dst_idx <= 3'd2;
                                wb_data    <= poly_acc;
                                wb_dt      <= cur_info.dt0;
                                sub_step   <= 4'd1;
                                state      <= S_WB_NEXT;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // CASE{B,W,L}
                    // --------------------------------------------------------
                    S_CASE_EXEC: begin
                        if (sub_step == 4'd0) begin
                            psl[3:0] <= {case_n_w, (case_sel_w == case_lim_w), 1'b0, (case_sel_w < case_lim_w)};
                            if (case_sel_w <= case_lim_w) begin
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b0;
                                mem_va <= gpr[15] + {case_sel_w[30:0], 1'b0};
                                mem_nbytes <= 4'd2; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0;
                                mmu_cmd_va <= gpr[15] + {case_sel_w[30:0], 1'b0};
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                sub_step <= 4'd1; mem_ret_state <= S_CASE_EXEC; state <= S_MEM_XLATE1;
                            end else begin
                                gpr[15]     <= gpr[15] + ({case_lim_w[30:0], 1'b0} + 32'd2);
                                if_flush    <= 1'b1;
                                if_flush_va <= gpr[15] + ({case_lim_w[30:0], 1'b0} + 32'd2);
                                state       <= S_DONE_INSTR;
                            end
                        end else begin
                            gpr[15]     <= gpr[15] + {{16{mem_rdata64[15]}}, mem_rdata64[15:0]};
                            if_flush    <= 1'b1;
                            if_flush_va <= gpr[15] + {{16{mem_rdata64[15]}}, mem_rdata64[15:0]};
                            state       <= S_DONE_INSTR;
                        end
                    end

                    // --------------------------------------------------------
                    // CALLG / CALLS (EY-3459E-DP Ch. 3, A-CPU-8)
                    // --------------------------------------------------------
                    S_CALL_EXEC: begin
                        if (sub_step == 4'd0) begin
                            // Read 16-bit entry mask at target procedure address op_addr[1]
                            tmp0 <= op_addr[1];
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= op_addr[1];
                            mem_nbytes <= 4'd2; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= op_addr[1];
                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                            sub_step <= 4'd1; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd1) begin
                            if (mem_rdata64[13:12] != 2'b00) begin
                                exc_vec <= SCB_RESOP; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                state <= S_EXC_START;
                            end else begin
                                mask_r <= mem_rdata64[15:0];
                                tmp1   <= gpr[14];
                                if (cur_info.sub_op == 6'd1) begin
                                    tmp2    <= sp_dec4;
                                    gpr[14] <= sp_dec4;
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= sp_dec4;
                                    mem_nbytes <= 4'd4; mem_wdata64 <= {32'd0, op_val[0][31:0]};
                                    mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= sp_dec4;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                    sub_step <= 4'd2; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                                end else begin
                                    tmp2 <= op_addr[0];
                                    sub_step <= 4'd2;
                                end
                            end
                        end else if (sub_step == 4'd2) begin
                            gpr[14]  <= {gpr[14][31:2], 2'b00};
                            tmp3     <= {30'd0, gpr[14][1:0]};
                            reg_idx  <= 4'd11;
                            sub_step <= 4'd3;
                        end else if (sub_step == 4'd3) begin
                            if (mask_r[reg_idx]) begin
                                gpr[14] <= sp_dec4;
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= sp_dec4;
                                mem_nbytes <= 4'd4; mem_wdata64 <= {32'd0, gpr[reg_idx]};
                                mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= sp_dec4;
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                            end
                            if (reg_idx == 4'd0) sub_step <= 4'd4;
                            else                 reg_idx  <= reg_idx - 4'd1;
                        end else if (sub_step == 4'd4) begin
                            gpr[14] <= sp_dec4;
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= sp_dec4; mem_nbytes <= 4'd4;
                            mem_wdata64 <= {32'd0, gpr[15]};
                            mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= sp_dec4;
                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                            sub_step <= 4'd5; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd5) begin
                            gpr[14] <= sp_dec4;
                            mem_va <= sp_dec4; mem_wdata64 <= {32'd0, gpr[13]};
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= sp_dec4;
                            sub_step <= 4'd6; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd6) begin
                            gpr[14] <= sp_dec4;
                            mem_va <= sp_dec4; mem_wdata64 <= {32'd0, gpr[12]};
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= sp_dec4;
                            sub_step <= 4'd7; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd7) begin
                            gpr[14] <= sp_dec4;
                            mem_va <= sp_dec4;
                            mem_wdata64 <= {32'd0, tmp3[1:0], (cur_info.sub_op == 6'd1), 1'b0, mask_r[11:0], psl[15:4], 4'b0000};
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= sp_dec4;
                            sub_step <= 4'd8; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd8) begin
                            gpr[14] <= sp_dec4;
                            mem_va <= sp_dec4; mem_wdata64 <= 64'd0;
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= sp_dec4;
                            sub_step <= 4'd9; mem_ret_state <= S_CALL_EXEC; state <= S_MEM_XLATE1;
                        end else begin
                            gpr[13] <= gpr[14];
                            gpr[12] <= tmp2;
                            psl[3:0] <= 4'b0000;
                            psl[PSL_IV] <= mask_r[14];
                            psl[PSL_DV] <= mask_r[15];
                            psl[PSL_FU] <= 1'b0;
                            gpr[15]     <= tmp0 + 32'd2;
                            if_flush    <= 1'b1;
                            if_flush_va <= tmp0 + 32'd2;
                            state       <= S_DONE_INSTR;
                        end
                    end

                    // --------------------------------------------------------
                    // RET
                    // --------------------------------------------------------
                    S_RET_EXEC: begin
                        if (sub_step == 4'd0) begin
                            tmp0 <= gpr[13] + 32'd4; // skip cond handler
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= gpr[13] + 32'd4;
                            mem_nbytes <= 4'd4; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= gpr[13] + 32'd4;
                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                            sub_step <= 4'd1; mem_ret_state <= S_RET_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd1) begin
                            tmp1 <= mem_rdata64[31:0]; // {spa, S, 0, mask, 0, psw}
                            tmp0 <= tmp0 + 32'd4;
                            mem_va <= tmp0 + 32'd4; mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + 32'd4;
                            sub_step <= 4'd2; mem_ret_state <= S_RET_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd2) begin
                            gpr[12] <= mem_rdata64[31:0]; // AP
                            tmp0 <= tmp0 + 32'd4;
                            mem_va <= tmp0 + 32'd4; mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + 32'd4;
                            sub_step <= 4'd3; mem_ret_state <= S_RET_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd3) begin
                            gpr[13] <= mem_rdata64[31:0]; // FP
                            tmp0 <= tmp0 + 32'd4;
                            mem_va <= tmp0 + 32'd4; mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + 32'd4;
                            sub_step <= 4'd4; mem_ret_state <= S_RET_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd4) begin
                            tmp2 <= mem_rdata64[31:0]; // return PC
                            tmp0 <= tmp0 + 32'd4;
                            mask_r <= {4'd0, tmp1[27:16]};
                            reg_idx <= 4'd0;
                            sub_step <= 4'd5;
                        end else if (sub_step == 4'd5) begin
                            if (mask_r[reg_idx]) begin
                                mem_va <= tmp0; mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0;
                                sub_step <= 4'd6; mem_ret_state <= S_RET_EXEC; state <= S_MEM_XLATE1;
                            end else if (reg_idx == 4'd11) begin
                                sub_step <= 4'd7;
                            end else begin
                                reg_idx <= reg_idx + 4'd1;
                            end
                        end else if (sub_step == 4'd6) begin
                            gpr[reg_idx] <= mem_rdata64[31:0];
                            tmp0 <= tmp0 + 32'd4;
                            if (reg_idx == 4'd11) sub_step <= 4'd7;
                            else begin reg_idx <= reg_idx + 4'd1; sub_step <= 4'd5; end
                        end else if (sub_step == 4'd7) begin
                            tmp3 <= tmp0 + {30'd0, tmp1[31:30]}; // add SPA
                            if (tmp1[29]) begin // CALLS: read arg count and pop args
                                mem_va <= tmp0 + {30'd0, tmp1[31:30]};
                                mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + {30'd0, tmp1[31:30]};
                                sub_step <= 4'd8; mem_ret_state <= S_RET_EXEC; state <= S_MEM_XLATE1;
                            end else begin
                                gpr[14]     <= tmp0 + {30'd0, tmp1[31:30]};
                                psl[15:0]   <= tmp1[15:0];
                                gpr[15]     <= tmp2;
                                if_flush    <= 1'b1;
                                if_flush_va <= tmp2;
                                state       <= S_DONE_INSTR;
                            end
                        end else begin
                            gpr[14]     <= tmp3 + 32'd4 + {22'd0, mem_rdata64[7:0], 2'b00};
                            psl[15:0]   <= tmp1[15:0];
                            gpr[15]     <= tmp2;
                            if_flush    <= 1'b1;
                            if_flush_va <= tmp2;
                            state       <= S_DONE_INSTR;
                        end
                    end

                    // --------------------------------------------------------
                    // PUSHR / POPR
                    // --------------------------------------------------------
                    S_STACKR_EXEC: begin
                        if (cur_info.sub_op == 6'd0) begin // PUSHR (14 down to 0)
                            if (mask_r[reg_idx]) begin
                                gpr[14] <= sp_dec4;
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= sp_dec4;
                                mem_nbytes <= 4'd4; mem_wdata64 <= {32'd0, gpr[reg_idx]};
                                mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= sp_dec4;
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                mem_ret_state <= S_STACKR_EXEC; state <= S_MEM_XLATE1;
                            end
                            if (reg_idx == 4'd0) state <= S_DONE_INSTR;
                            else                 reg_idx <= reg_idx - 4'd1;
                        end else begin // POPR (0 up to 14)
                            if (sub_step == 4'd0) begin
                                if (mask_r[reg_idx]) begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= gpr[14];
                                    mem_nbytes <= 4'd4; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    gpr[14] <= gpr[14] + 32'd4;
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= gpr[14];
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1; mem_ret_state <= S_STACKR_EXEC; state <= S_MEM_XLATE1;
                                end else if (reg_idx == 4'd14) begin
                                    state <= S_DONE_INSTR;
                                end else begin
                                    reg_idx <= reg_idx + 4'd1;
                                end
                            end else begin
                                gpr[reg_idx] <= mem_rdata64[31:0];
                                sub_step <= 4'd0;
                                if (reg_idx == 4'd14) state <= S_DONE_INSTR;
                                else                  reg_idx <= reg_idx + 4'd1;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // CVAX strings: MOVC3/5, CMPC3/5, LOCC, SKPC, SCANC, SPANC
                    // --------------------------------------------------------
                    S_STR_EXEC: begin
                        if (cur_info.sub_op <= 6'd1) begin // MOVC3 / MOVC5
                            if (str_rem_dst == 16'd0) begin
                                gpr[0] <= {16'd0, str_rem_src};
                                gpr[1] <= str_fwd ? str_src_a : str_end_src;
                                gpr[2] <= 32'd0;
                                gpr[3] <= str_fwd ? str_dst_a : str_end_dst;
                                gpr[4] <= 32'd0;
                                gpr[5] <= 32'd0;
                                state  <= S_DONE_INSTR;
                            end else if (str_rem_src == 16'd0) begin
                                // Fill remaining dst bytes
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= str_dst_a;
                                mem_nbytes <= 4'd1; mem_wdata64 <= {56'd0, str_fill};
                                mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_dst_a;
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                str_dst_a   <= str_dst_a + 32'd1;
                                str_rem_dst <= str_rem_dst - 16'd1;
                                mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                            end else if (sub_step == 4'd0) begin
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_rd_va_w;
                                mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_rd_va_w;
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                sub_step <= 4'd1; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                            end else begin
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= str_wr_va_w;
                                mem_nbytes <= 4'd1; mem_wdata64 <= {56'd0, mem_rdata64[7:0]};
                                mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_wr_va_w;
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b1;
                                if (str_fwd) begin
                                    str_src_a <= str_src_a + 32'd1;
                                    str_dst_a <= str_dst_a + 32'd1;
                                end
                                str_rem_src <= str_rem_src - 16'd1;
                                str_rem_dst <= str_rem_dst - 16'd1;
                                sub_step <= 4'd0; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                            end
                        end else if (cur_info.sub_op <= 6'd3) begin // CMPC3 / CMPC5
                            if (sub_step == 4'd0) begin
                                if (str_rem_src == 16'd0 && str_rem_dst == 16'd0) begin
                                    gpr[0]   <= 32'd0;
                                    gpr[1]   <= str_src_a;
                                    gpr[2]   <= 32'd0;
                                    gpr[3]   <= str_dst_a;
                                    psl[3:0] <= 4'b0100;
                                    state    <= S_DONE_INSTR;
                                end else if (str_rem_src != 16'd0) begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_src_a;
                                    mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_src_a;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                                end else begin
                                    // CMPC5: src1 exhausted, pad b1 with str_fill
                                    tmp0 <= {24'd0, str_fill};
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_dst_a;
                                    mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_dst_a;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd2; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                                end
                            end else if (sub_step == 4'd1) begin
                                tmp0 <= {24'd0, mem_rdata64[7:0]};
                                if (str_rem_dst != 16'd0) begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_dst_a;
                                    mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_dst_a;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd2; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                                end else if (mem_rdata64[7:0] != str_fill) begin
                                    gpr[0]   <= {16'd0, str_rem_src};
                                    gpr[1]   <= str_src_a;
                                    gpr[2]   <= 32'd0;
                                    gpr[3]   <= str_dst_a;
                                    psl[3:0] <= {($signed(mem_rdata64[7:0]) < $signed(str_fill)),
                                                 1'b0, 1'b0,
                                                 (mem_rdata64[7:0] < str_fill)};
                                    state    <= S_DONE_INSTR;
                                end else begin
                                    str_src_a   <= str_src_a + 32'd1;
                                    str_rem_src <= str_rem_src - 16'd1;
                                    sub_step    <= 4'd0;
                                end
                            end else begin
                                if (tmp0[7:0] != mem_rdata64[7:0]) begin
                                    gpr[0]   <= {16'd0, str_rem_src};
                                    gpr[1]   <= str_src_a;
                                    gpr[2]   <= {16'd0, str_rem_dst};
                                    gpr[3]   <= str_dst_a;
                                    psl[3:0] <= {($signed(tmp0[7:0]) < $signed(mem_rdata64[7:0])),
                                                 1'b0, 1'b0,
                                                 (tmp0[7:0] < mem_rdata64[7:0])};
                                    state    <= S_DONE_INSTR;
                                end else begin
                                    if (str_rem_src != 16'd0) begin
                                        str_src_a   <= str_src_a + 32'd1;
                                        str_rem_src <= str_rem_src - 16'd1;
                                    end
                                    if (str_rem_dst != 16'd0) begin
                                        str_dst_a   <= str_dst_a + 32'd1;
                                        str_rem_dst <= str_rem_dst - 16'd1;
                                    end
                                    sub_step <= 4'd0;
                                end
                            end
                        end else if (cur_info.sub_op <= 6'd5) begin // LOCC / SKPC
                            if (sub_step == 4'd0) begin
                                if (str_rem_src == 16'd0) begin
                                    gpr[0]   <= 32'd0;
                                    gpr[1]   <= str_src_a;
                                    psl[3:0] <= 4'b0100;
                                    state    <= S_DONE_INSTR;
                                end else begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_src_a;
                                    mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_src_a;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                                end
                            end else begin
                                if ((cur_info.sub_op == 6'd4) ? (mem_rdata64[7:0] == str_fill)
                                                              : (mem_rdata64[7:0] != str_fill)) begin
                                    gpr[0]   <= {16'd0, str_rem_src};
                                    gpr[1]   <= str_src_a;
                                    psl[3:0] <= 4'b0000;
                                    state    <= S_DONE_INSTR;
                                end else begin
                                    str_src_a   <= str_src_a + 32'd1;
                                    str_rem_src <= str_rem_src - 16'd1;
                                    sub_step    <= 4'd0;
                                end
                            end
                        end else begin // SCANC / SPANC (6 / 7)
                            if (sub_step == 4'd0) begin
                                if (str_rem_src == 16'd0) begin
                                    gpr[0]   <= 32'd0;
                                    gpr[1]   <= str_src_a;
                                    gpr[2]   <= 32'd0;
                                    gpr[3]   <= str_dst_a;
                                    psl[3:0] <= 4'b0100;
                                    state    <= S_DONE_INSTR;
                                end else begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_src_a;
                                    mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_src_a;
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                                end
                            end else if (sub_step == 4'd1) begin
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= str_dst_a + {24'd0, mem_rdata64[7:0]};
                                mem_nbytes <= 4'd1; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= str_dst_a + {24'd0, mem_rdata64[7:0]};
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                sub_step <= 4'd2; mem_ret_state <= S_STR_EXEC; state <= S_MEM_XLATE1;
                            end else begin
                                if ((cur_info.sub_op == 6'd6) ? ((mem_rdata64[7:0] & str_fill) != 8'd0)
                                                              : ((mem_rdata64[7:0] & str_fill) == 8'd0)) begin
                                    gpr[0]   <= {16'd0, str_rem_src};
                                    gpr[1]   <= str_src_a;
                                    gpr[2]   <= 32'd0;
                                    gpr[3]   <= str_dst_a;
                                    psl[3:0] <= 4'b0000;
                                    state    <= S_DONE_INSTR;
                                end else begin
                                    str_src_a   <= str_src_a + 32'd1;
                                    str_rem_src <= str_rem_src - 16'd1;
                                    sub_step    <= 4'd0;
                                end
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // Queues: INSQUE, REMQUE, INSQHI, INSQTI, REMQHI, REMQTI
                    // --------------------------------------------------------
                    S_QUEUE_EXEC: begin
                        if (cur_info.sub_op == 6'd0) begin // INSQUE entry(op_addr[0]), pred(op_addr[1])
                            if (sub_step == 4'd0) begin
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= op_addr[1]; // read pred->flink
                                mem_nbytes <= 4'd4; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= op_addr[1];
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                sub_step <= 4'd1; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                            end else if (sub_step == 4'd1) begin
                                tmp0 <= mem_rdata64[31:0]; // old flink
                                mem_is_wr <= 1'b1; mem_va <= op_addr[0]; mem_wdata64 <= {32'd0, mem_rdata64[31:0]};
                                mmu_cmd_valid <= 1'b1; mmu_cmd_va <= op_addr[0]; mmu_cmd_wr <= 1'b1;
                                sub_step <= 4'd2; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                            end else if (sub_step == 4'd2) begin
                                mem_va <= op_addr[0] + 32'd4; mem_wdata64 <= {32'd0, op_addr[1]};
                                mmu_cmd_valid <= 1'b1; mmu_cmd_va <= op_addr[0] + 32'd4;
                                sub_step <= 4'd3; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                            end else if (sub_step == 4'd3) begin
                                mem_va <= tmp0 + 32'd4; mem_wdata64 <= {32'd0, op_addr[0]};
                                mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + 32'd4;
                                sub_step <= 4'd4; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                            end else if (sub_step == 4'd4) begin
                                mem_va <= op_addr[1]; mem_wdata64 <= {32'd0, op_addr[0]};
                                mmu_cmd_valid <= 1'b1; mmu_cmd_va <= op_addr[1];
                                psl[3:0] <= {1'b0, (tmp0 == op_addr[1]), 1'b0, 1'b0}; // Z=1 if queue was empty
                                sub_step <= 4'd5; mem_ret_state <= S_DONE_INSTR; state <= S_MEM_XLATE1;
                            end
                        end else if (cur_info.sub_op == 6'd1) begin // REMQUE entry(op_addr[0]), addr(op[1])
                            if (sub_step == 4'd0) begin
                                mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= op_addr[0];
                                mem_nbytes <= 4'd8; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= op_addr[0];
                                mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                sub_step <= 4'd1; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                            end else if (sub_step == 4'd1) begin
                                tmp0 <= mem_rdata64[31:0];  // flink
                                tmp1 <= mem_rdata64[63:32]; // blink
                                if (mem_rdata64[31:0] == op_addr[0]) begin
                                    // Empty queue: V=1, write entry addr to dst
                                    psl[3:0] <= 4'b0110;
                                    wb_dst_idx <= 3'd1; wb_data <= {32'd0, op_addr[0]}; wb_dt <= DT_L;
                                    sub_step <= 4'd1; state <= S_WB_NEXT;
                                end else begin
                                    mem_is_wr <= 1'b1; mem_va <= mem_rdata64[63:32]; mem_nbytes <= 4'd4;
                                    mem_wdata64 <= {32'd0, mem_rdata64[31:0]};
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_va <= mem_rdata64[63:32]; mmu_cmd_wr <= 1'b1;
                                    sub_step <= 4'd2; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                end
                            end else if (sub_step == 4'd2) begin
                                mem_va <= tmp0 + 32'd4; mem_wdata64 <= {32'd0, tmp1};
                                mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + 32'd4;
                                sub_step <= 4'd3; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                            end else begin
                                psl[3:0] <= {1'b0, (tmp0 == tmp1), 1'b0, 1'b0}; // Z=1 if now empty
                                wb_dst_idx <= 3'd1; wb_data <= {32'd0, op_addr[0]}; wb_dt <= DT_L;
                                sub_step <= 4'd1; state <= S_WB_NEXT;
                            end
                        end else begin
                            // Self-relative interlocked queues: INSQHI(2), INSQTI(3), REMQHI(4), REMQTI(5)
                            if (cur_info.sub_op == 6'd2 || cur_info.sub_op == 6'd3) begin
                                // INSQHI / INSQTI: op_addr[0]=entry, op_addr[1]=header
                                if (sub_step == 4'd0) begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= op_addr[1];
                                    mem_nbytes <= 4'd8; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= op_addr[1];
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                end else if (sub_step == 4'd1) begin
                                    // head = op_addr[1], old_flink = op_addr[1] + h0, old_blink = op_addr[1] + h1
                                    if (mem_rdata64[0]) begin // locked
                                        psl[3:0] <= 4'b0001; state <= S_DONE_INSTR;
                                    end else begin
                                        tmp0 <= (cur_info.sub_op == 6'd2) ? (op_addr[1] + mem_rdata64[31:0]) : (op_addr[1] + mem_rdata64[63:32]);
                                        tmp1 <= (cur_info.sub_op == 6'd2) ? mem_rdata64[31:0] : mem_rdata64[63:32];
                                        // entry->flink = succ - entry, entry->blink = pred - entry
                                        mem_is_wr <= 1'b1; mem_va <= op_addr[0]; mem_nbytes <= 4'd8;
                                        if (cur_info.sub_op == 6'd2)
                                            mem_wdata64 <= {op_addr[1] - op_addr[0], (op_addr[1] + mem_rdata64[31:0]) - op_addr[0]};
                                        else
                                            mem_wdata64 <= {(op_addr[1] + mem_rdata64[63:32]) - op_addr[0], op_addr[1] - op_addr[0]};
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_va <= op_addr[0]; mmu_cmd_wr <= 1'b1;
                                        sub_step <= 4'd2; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                    end
                                end else if (sub_step == 4'd2) begin
                                    mem_nbytes <= 4'd4;
                                    if (cur_info.sub_op == 6'd2) begin
                                        mem_va <= tmp0 + 32'd4; mem_wdata64 <= {32'd0, op_addr[0] - tmp0};
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0 + 32'd4;
                                    end else begin
                                        mem_va <= tmp0; mem_wdata64 <= {32'd0, op_addr[0] - tmp0};
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp0;
                                    end
                                    sub_step <= 4'd3; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                end else begin
                                    mem_va <= (cur_info.sub_op == 6'd2) ? op_addr[1] : (op_addr[1] + 32'd4);
                                    mem_wdata64 <= {32'd0, op_addr[0] - op_addr[1]};
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_va <= (cur_info.sub_op == 6'd2) ? op_addr[1] : (op_addr[1] + 32'd4);
                                    psl[3:0] <= {1'b0, (tmp1 == 32'd0), 1'b0, 1'b0};
                                    mem_ret_state <= S_DONE_INSTR; state <= S_MEM_XLATE1;
                                end
                            end else begin
                                // REMQHI(4) / REMQTI(5): op_addr[0]=header, op[1]=dst addr
                                if (sub_step == 4'd0) begin
                                    mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= op_addr[0];
                                    mem_nbytes <= 4'd8; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= op_addr[0];
                                    mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                                    sub_step <= 4'd1; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                end else if (sub_step == 4'd1) begin
                                    tmp0 <= (cur_info.sub_op == 6'd4) ? (op_addr[0] + mem_rdata64[31:0]) : (op_addr[0] + mem_rdata64[63:32]);
                                    if (mem_rdata64[0]) begin
                                        psl[3:0] <= 4'b0001; state <= S_DONE_INSTR;
                                    end else if ((cur_info.sub_op == 6'd4 && mem_rdata64[31:0] == 32'd0) ||
                                                 (cur_info.sub_op == 6'd5 && mem_rdata64[63:32] == 32'd0)) begin
                                        psl[3:0] <= 4'b0110; wb_dst_idx <= 3'd1; wb_data <= {32'd0, op_addr[0]}; wb_dt <= DT_L;
                                        sub_step <= 4'd1; state <= S_WB_NEXT;
                                    end else begin
                                        mem_va <= (cur_info.sub_op == 6'd4) ? (op_addr[0] + mem_rdata64[31:0]) : (op_addr[0] + mem_rdata64[63:32]);
                                        mmu_cmd_valid <= 1'b1; mmu_cmd_va <= (cur_info.sub_op == 6'd4) ? (op_addr[0] + mem_rdata64[31:0]) : (op_addr[0] + mem_rdata64[63:32]);
                                        sub_step <= 4'd2; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                    end
                                end else if (sub_step == 4'd2) begin
                                    tmp1 <= (cur_info.sub_op == 6'd4) ? (tmp0 + mem_rdata64[31:0]) : (tmp0 + mem_rdata64[63:32]);
                                    mem_is_wr <= 1'b1; mem_nbytes <= 4'd4;
                                    mem_va <= (cur_info.sub_op == 6'd4) ? op_addr[0] : (op_addr[0] + 32'd4);
                                    mem_wdata64 <= {32'd0, ((cur_info.sub_op == 6'd4) ? (tmp0 + mem_rdata64[31:0]) : (tmp0 + mem_rdata64[63:32])) - op_addr[0]};
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_va <= (cur_info.sub_op == 6'd4) ? op_addr[0] : (op_addr[0] + 32'd4); mmu_cmd_wr <= 1'b1;
                                    sub_step <= 4'd3; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                end else if (sub_step == 4'd3) begin
                                    mem_va <= (cur_info.sub_op == 6'd4) ? (tmp1 + 32'd4) : tmp1;
                                    mem_wdata64 <= {32'd0, op_addr[0] - tmp1};
                                    mmu_cmd_valid <= 1'b1; mmu_cmd_va <= (cur_info.sub_op == 6'd4) ? (tmp1 + 32'd4) : tmp1;
                                    sub_step <= 4'd4; mem_ret_state <= S_QUEUE_EXEC; state <= S_MEM_XLATE1;
                                end else begin
                                    psl[3:0] <= {1'b0, (tmp1 == op_addr[0]), 1'b0, 1'b0};
                                    wb_dst_idx <= 3'd1; wb_data <= {32'd0, tmp0}; wb_dt <= DT_L;
                                    sub_step <= 4'd1; state <= S_WB_NEXT;
                                end
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // POLYF / POLYD / POLYG (Horner loop using 78132, A-FPU-4)
                    // --------------------------------------------------------
                    S_POLY_EXEC: begin
                        if (sub_step == 4'd0) begin
                            // Read leading coeff c[degree]
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= poly_tbl;
                            mem_nbytes <= (cur_info.fp_fmt == 2'd0) ? 4'd4 : 4'd8;
                            mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= poly_tbl;
                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                            sub_step <= 4'd1; mem_ret_state <= S_POLY_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd1) begin
                            poly_acc <= mem_rdata64;
                            poly_tbl <= poly_tbl + ((cur_info.fp_fmt == 2'd0) ? 32'd4 : 32'd8);
                            if (poly_deg == 16'd0) begin
                                gpr[0] <= mem_rdata64[31:0];
                                if (cur_info.fp_fmt != 2'd0) begin gpr[1] <= mem_rdata64[63:32]; gpr[2] <= 32'd0; end
                                else begin gpr[1] <= 32'd0; gpr[2] <= 32'd0; end
                                gpr[3] <= poly_tbl + ((cur_info.fp_fmt == 2'd0) ? 32'd4 : 32'd8);
                                if (cur_info.fp_fmt != 2'd0) begin gpr[4] <= 32'd0; gpr[5] <= 32'd0; end
                                psl[3:0] <= {mem_rdata64[15], (mem_rdata64 == 64'd0), 2'b00};
                                state <= S_DONE_INSTR;
                            end else begin
                                sub_step <= 4'd2;
                            end
                        end else if (sub_step == 4'd2 && fpu_cmd_ready) begin
                            // Multiply acc = acc * arg
                            fpu_cmd_valid <= 1'b1; fpu_cmd_op <= 6'd3; fpu_cmd_fmt <= cur_info.fp_fmt;
                            fpu_op_a <= poly_acc; fpu_op_b <= poly_arg; fpu_op_c <= 32'd0;
                            sub_step <= 4'd3; fpu_ret_state <= S_POLY_EXEC; state <= S_FPU_WAIT;
                        end else if (sub_step == 4'd3) begin
                            poly_acc <= wb_data;
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= poly_tbl;
                            mem_nbytes <= (cur_info.fp_fmt == 2'd0) ? 4'd4 : 4'd8;
                            mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= poly_tbl;
                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                            sub_step <= 4'd4; mem_ret_state <= S_POLY_EXEC; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd4 && fpu_cmd_ready) begin
                            // Add acc = acc + coeff
                            fpu_cmd_valid <= 1'b1; fpu_cmd_op <= 6'd1; fpu_cmd_fmt <= cur_info.fp_fmt;
                            fpu_op_a <= mem_rdata64; fpu_op_b <= poly_acc; fpu_op_c <= 32'd0;
                            sub_step <= 4'd5; fpu_ret_state <= S_POLY_EXEC; state <= S_FPU_WAIT;
                        end else if (sub_step == 4'd5) begin
                            poly_acc <= wb_data;
                            poly_tbl <= poly_tbl + ((cur_info.fp_fmt == 2'd0) ? 32'd4 : 32'd8);
                            poly_deg <= poly_deg - 16'd1;
                            if (poly_deg == 16'd1) begin
                                gpr[0] <= wb_data[31:0];
                                if (cur_info.fp_fmt != 2'd0) begin gpr[1] <= wb_data[63:32]; gpr[2] <= 32'd0; end
                                else begin gpr[1] <= 32'd0; gpr[2] <= 32'd0; end
                                gpr[3] <= poly_tbl + ((cur_info.fp_fmt == 2'd0) ? 32'd4 : 32'd8);
                                if (cur_info.fp_fmt != 2'd0) begin gpr[4] <= 32'd0; gpr[5] <= 32'd0; end
                                state <= S_DONE_INSTR;
                            end else begin
                                sub_step <= 4'd2;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // System / Privileged / Exceptions / IPRs
                    // --------------------------------------------------------
                    S_SYS_EXEC: begin
                        case (cur_info.sub_op)
                            6'd0: begin // HALT (already checked Kernel mode in S_DECODE)
                                halted    <= 1'b1;
                                halt_code <= 8'd0;
                                state     <= S_HALTED;
                            end
                            6'd1: state <= S_DONE_INSTR; // NOP
                            6'd2: begin sub_step <= 4'd0; state <= S_REI_EXEC; end
                            6'd3: begin // BPT
                                exc_vec <= SCB_BPT; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                state <= S_EXC_START;
                            end
                            6'd4: begin // XFC
                                exc_vec <= SCB_XFC; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                state <= S_EXC_START;
                            end
                            6'd5, 6'd6: begin sub_step <= 4'd0; state <= S_CTX_EXEC; end // LDPCTX/SVPCTX
                            6'd7, 6'd8: begin // PROBER / PROBEW
                                mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd1; // PROBE
                                mmu_cmd_va <= op_addr[2]; mmu_cmd_mode <= probe_mode_w;
                                mmu_cmd_wr <= (cur_info.sub_op == 6'd8);
                                state <= S_MMU_WAIT;
                            end
                            6'd9: begin // BISPSW
                                psl[15:0] <= psl[15:0] | op_val[0][15:0];
                                state <= S_DONE_INSTR;
                            end
                            6'd10: begin // BICPSW
                                psl[15:0] <= psl[15:0] & ~op_val[0][15:0];
                                state <= S_DONE_INSTR;
                            end
                            6'd11: begin // MOVPSL
                                wb_dst_idx <= 3'd0; wb_data <= {32'd0, psl}; wb_dt <= DT_L;
                                sub_step <= 4'd1; state <= S_WB_NEXT;
                            end
                            6'd12: begin // MTPR src(op0), procreg(op1)
                                tmp0 <= op_val[1][31:0];
                                case (op_val[1][7:0])
                                    IPR_KSP: begin ipr_ksp <= op_val[0][31:0]; if (cur_stk_sel == 3'd0) gpr[14] <= op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_ESP: begin ipr_esp <= op_val[0][31:0]; if (cur_stk_sel == 3'd1) gpr[14] <= op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_SSP: begin ipr_ssp <= op_val[0][31:0]; if (cur_stk_sel == 3'd2) gpr[14] <= op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_USP: begin ipr_usp <= op_val[0][31:0]; if (cur_stk_sel == 3'd3) gpr[14] <= op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_ISP: begin ipr_isp <= op_val[0][31:0]; if (cur_stk_sel[2])      gpr[14] <= op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_P0BR: begin ipr_p0br <= {op_val[0][31:2], 2'b00}; state <= S_DONE_INSTR; end
                                    IPR_P0LR: begin ipr_p0lr <= op_val[0][21:0]; state <= S_DONE_INSTR; end
                                    IPR_P1BR: begin ipr_p1br <= {op_val[0][31:2], 2'b00}; state <= S_DONE_INSTR; end
                                    IPR_P1LR: begin ipr_p1lr <= op_val[0][21:0]; state <= S_DONE_INSTR; end
                                    IPR_SBR:  begin ipr_sbr  <= {op_val[0][31:2], 2'b00}; state <= S_DONE_INSTR; end
                                    IPR_SLR:  begin ipr_slr  <= op_val[0][21:0]; state <= S_DONE_INSTR; end
                                    IPR_PCBB: begin ipr_pcbb <= {op_val[0][31:2], 2'b00}; state <= S_DONE_INSTR; end
                                    IPR_SCBB: begin ipr_scbb <= {op_val[0][31:9], 9'd0};  state <= S_DONE_INSTR; end
                                    IPR_IPL:  begin psl[PSL_IPL_LO+4:PSL_IPL_LO] <= op_val[0][4:0]; state <= S_DONE_INSTR; end
                                    IPR_ASTLVL: begin ipr_astlvl <= op_val[0][2:0]; state <= S_DONE_INSTR; end
                                    IPR_SIRR: begin
                                        if (op_val[0][3:0] != 4'd0) ipr_sisr[op_val[0][3:0]] <= 1'b1;
                                        state <= S_DONE_INSTR;
                                    end
                                    IPR_SISR: begin ipr_sisr <= op_val[0][15:0] & 16'hFFFE; state <= S_DONE_INSTR; end
                                    IPR_ICCS: begin ipr_iccs <= op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_CADR: begin ipr_cadr <= op_val[0][7:0];  state <= S_DONE_INSTR; end
                                    IPR_MSER: begin ipr_mser <= ipr_mser & ~op_val[0][31:0]; state <= S_DONE_INSTR; end
                                    IPR_MAPEN: begin ipr_mapen <= op_val[0][0]; if_flush <= 1'b1; if_flush_va <= gpr[15]; state <= S_DONE_INSTR; end
                                    IPR_TBIA: begin mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd2; state <= S_MMU_WAIT; end
                                    IPR_TBIS: begin mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd3; mmu_cmd_va <= op_val[0][31:0]; state <= S_MMU_WAIT; end
                                    IPR_TBCHK: begin mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd4; mmu_cmd_va <= op_val[0][31:0]; state <= S_MMU_WAIT; end
                                    default: state <= S_DONE_INSTR;
                                endcase
                            end
                            6'd13: begin // MFPR procreg(op0), dst(op1)
                                psl[3:0] <= {mfpr_val_w[31], (mfpr_val_w == 32'd0), 1'b0, psl[PSL_C]};
                                wb_dst_idx <= 3'd1; wb_data <= {32'd0, mfpr_val_w}; wb_dt <= DT_L;
                                sub_step <= 4'd1; state <= S_WB_NEXT;
                            end
                            6'd14, 6'd15, 6'd16, 6'd17: begin // CHMK/CHME/CHMS/CHMU
                                if (psl[PSL_IS]) begin
                                    halted <= 1'b1; halt_code <= 8'hC1; state <= S_HALTED;
                                end else begin
                                    exc_vec     <= SCB_CHMK + {6'd0, chm_mode_w, 2'b00};
                                    exc_push_pc <= gpr[15];
                                    exc_old_psl <= psl;
                                    exc_param0  <= {{16{op_val[0][15]}}, op_val[0][15:0]};
                                    exc_nparams <= 2'd1;
                                    exc_is_fault <= 1'b0;
                                    exc_is_int   <= 1'b0;
                                    exc_is_chm   <= 1'b1;
                                    exc_is_emul  <= 1'b0;
                                    exc_new_is   <= 1'b0;
                                    exc_new_ipl  <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                    exc_swi_clr  <= 4'd0;
                                    exc_new_mode <= (chm_mode_w < psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]) ?
                                                     chm_mode_w : psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                                    state <= S_EXC_START;
                                end
                            end
                            default: state <= S_DONE_INSTR;
                        endcase
                    end

                    // --------------------------------------------------------
                    // REI (Return from Exception or Interrupt)
                    // --------------------------------------------------------
                    S_REI_EXEC: begin
                        if (sub_step == 4'd0) begin
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b0; mem_va <= gpr[14];
                            mem_nbytes <= 4'd8; mem_mode_ov <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO];
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= gpr[14];
                            mmu_cmd_mode <= psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO]; mmu_cmd_wr <= 1'b0;
                            sub_step <= 4'd1; mem_ret_state <= S_REI_EXEC; state <= S_MEM_XLATE1;
                        end else begin
                            if (rei_bad_w) begin
                                exc_vec <= SCB_RESOP; exc_push_pc <= pc_snap; exc_old_psl <= psl;
                                exc_nparams <= 2'd0; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                                exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                                exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                                state <= S_EXC_START;
                            end else begin
                                if (psl[PSL_IS]) ipr_isp <= sp_inc8;
                                else case (psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO])
                                    2'd0: ipr_ksp <= sp_inc8;
                                    2'd1: ipr_esp <= sp_inc8;
                                    2'd2: ipr_ssp <= sp_inc8;
                                    default: ipr_usp <= sp_inc8;
                                endcase
                                if (rei_new_stk_w == cur_stk_sel) gpr[14] <= sp_inc8;
                                else gpr[14] <= get_stk(rei_new_stk_w, ipr_ksp, ipr_esp, ipr_ssp, ipr_usp, ipr_isp);
                                psl         <= mem_rdata64[63:32];
                                gpr[15]     <= mem_rdata64[31:0];
                                if_flush    <= 1'b1;
                                if_flush_va <= mem_rdata64[31:0];
                                state       <= S_DONE_INSTR;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // LDPCTX / SVPCTX (minimal VAX PCB layout at PCBB)
                    // --------------------------------------------------------
                    S_CTX_EXEC: begin
                        if (cur_info.sub_op == 6'd6) begin // SVPCTX
                            // Save KSP, ESP, SSP, USP (offsets 0..12) to physical PCBB
                            if (sub_step == 4'd0) begin
                                mem_is_phys <= 1'b1; mem_is_wr <= 1'b1; mem_va <= ipr_pcbb; mem_nbytes <= 4'd4;
                                mem_wdata64 <= {32'd0, (cur_stk_sel == 3'd0) ? gpr[14] : ipr_ksp};
                                sub_step <= 4'd1; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0;
                            end else if (sub_step == 4'd1) begin
                                mem_va <= ipr_pcbb + 32'd4; mem_wdata64 <= {32'd0, ipr_esp};
                                sub_step <= 4'd2; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0;
                            end else if (sub_step == 4'd2) begin
                                mem_va <= ipr_pcbb + 32'd8; mem_wdata64 <= {32'd0, ipr_ssp};
                                sub_step <= 4'd3; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0;
                            end else begin
                                mem_va <= ipr_pcbb + 32'd12; mem_wdata64 <= {32'd0, ipr_usp};
                                mem_ret_state <= S_DONE_INSTR; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0;
                            end
                        end else begin // LDPCTX
                            if (sub_step == 4'd0) begin
                                mem_is_phys <= 1'b1; mem_is_wr <= 1'b0; mem_va <= ipr_pcbb; mem_nbytes <= 4'd4;
                                sub_step <= 4'd1; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0; mem_rdata64 <= 64'd0;
                            end else if (sub_step == 4'd1) begin
                                ipr_ksp <= mem_rdata64[31:0];
                                mem_va <= ipr_pcbb + 32'd4;
                                sub_step <= 4'd2; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0; mem_rdata64 <= 64'd0;
                            end else if (sub_step == 4'd2) begin
                                ipr_esp <= mem_rdata64[31:0];
                                mem_va <= ipr_pcbb + 32'd8;
                                sub_step <= 4'd3; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0; mem_rdata64 <= 64'd0;
                            end else if (sub_step == 4'd3) begin
                                ipr_ssp <= mem_rdata64[31:0];
                                mem_va <= ipr_pcbb + 32'd12;
                                sub_step <= 4'd4; mem_ret_state <= S_CTX_EXEC; state <= S_MEM_BUS;
                                mem_bytes_done <= 4'd0; mem_rdata64 <= 64'd0;
                            end else begin
                                ipr_usp <= mem_rdata64[31:0];
                                psl[PSL_IS] <= 1'b0;
                                gpr[14] <= ipr_ksp;
                                state <= S_DONE_INSTR;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // Exception & Interrupt Dispatch (reads SCB physically)
                    // --------------------------------------------------------
                    S_EXC_START: begin
                        if (exc_is_fault) begin
                            // Roll back GPRs modified during aborted specifier evaluation
                            for (r = 0; r < 15; r = r + 1) gpr[r] <= gpr_snap[r];
                        end
                        mem_is_phys    <= 1'b1;
                        mem_is_wr      <= 1'b0;
                        mem_va         <= ipr_scbb + {22'd0, exc_vec};
                        mem_nbytes     <= 4'd4;
                        mem_bytes_done <= 4'd0;
                        mem_rdata64    <= 64'd0;
                        mem_ret_state  <= S_EXC_PUSH;
                        sub_step       <= 4'd0;
                        state          <= S_MEM_BUS;
                    end

                    S_EXC_PUSH: begin
                        if (sub_step == 4'd0) begin
                            tmp0 <= {mem_rdata64[31:2], 2'b00}; // handler PC
                            // Save current stack pointer
                            if (psl[PSL_IS]) ipr_isp <= gpr[14];
                            else case (psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO])
                                2'd0: ipr_ksp <= gpr[14];
                                2'd1: ipr_esp <= gpr[14];
                                2'd2: ipr_ssp <= gpr[14];
                                default: ipr_usp <= gpr[14];
                            endcase
                            // Switch to target stack
                            if (exc_new_stk_w == cur_stk_sel) tmp1 <= gpr[14];
                            else tmp1 <= get_stk(exc_new_stk_w, ipr_ksp, ipr_esp, ipr_ssp, ipr_usp, ipr_isp);
                            if (exc_swi_clr != 4'd0) ipr_sisr[exc_swi_clr] <= 1'b0;
                            psl <= {1'b0, 1'b0, 2'b00, 1'b0, (exc_new_is | mem_rdata64[0]),
                                    exc_new_mode,
                                    exc_is_chm ? psl[PSL_CURMOD_LO+1:PSL_CURMOD_LO] : 2'b00,
                                    1'b0, exc_new_ipl, 8'd0, 8'd0};
                            // Push old PSL
                            sub_step <= 4'd1;
                        end else if (sub_step == 4'd1) begin
                            tmp1 <= tmp1 - 32'd4;
                            mem_is_phys <= 1'b0; mem_is_wr <= 1'b1; mem_va <= tmp1 - 32'd4;
                            mem_nbytes <= 4'd4; mem_wdata64 <= {32'd0, exc_old_psl};
                            mem_mode_ov <= MODE_K;
                            mmu_cmd_valid <= 1'b1; mmu_cmd_op <= 3'd0; mmu_cmd_va <= tmp1 - 32'd4;
                            mmu_cmd_mode <= MODE_K; mmu_cmd_wr <= 1'b1;
                            sub_step <= 4'd2; mem_ret_state <= S_EXC_PUSH; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd2) begin
                            // Push PC
                            tmp1 <= tmp1 - 32'd4;
                            mem_va <= tmp1 - 32'd4; mem_wdata64 <= {32'd0, exc_push_pc};
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp1 - 32'd4;
                            sub_step <= (exc_nparams >= 2'd2) ? 4'd3 : (exc_nparams == 2'd1) ? 4'd4 : 4'd5;
                            mem_ret_state <= S_EXC_PUSH; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd3) begin
                            // Push param1 (e.g. faulting VA or orig_pc)
                            tmp1 <= tmp1 - 32'd4;
                            mem_va <= tmp1 - 32'd4; mem_wdata64 <= {32'd0, exc_param1};
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp1 - 32'd4;
                            sub_step <= 4'd4; mem_ret_state <= S_EXC_PUSH; state <= S_MEM_XLATE1;
                        end else if (sub_step == 4'd4) begin
                            // Push param0 (e.g. fault param / arith code / CHM code / emulated opcode)
                            tmp1 <= tmp1 - 32'd4;
                            mem_va <= tmp1 - 32'd4; mem_wdata64 <= {32'd0, exc_param0};
                            mmu_cmd_valid <= 1'b1; mmu_cmd_va <= tmp1 - 32'd4;
                            sub_step <= 4'd5; mem_ret_state <= S_EXC_PUSH; state <= S_MEM_XLATE1;
                        end else begin
                            gpr[14]     <= tmp1;
                            gpr[15]     <= tmp0;
                            if_flush    <= 1'b1;
                            if_flush_va <= tmp0;
                            state       <= S_CHECK_IRQ;
                        end
                    end

                    // --------------------------------------------------------
                    // Instruction commit & arithmetic trap check
                    // --------------------------------------------------------
                    S_DONE_INSTR: begin
                        lock_r <= 1'b0;
                        if (mem_fault_flag) begin
                            exc_vec <= mem_fault_acv ? SCB_ACV : SCB_TNV;
                            exc_push_pc <= pc_snap; exc_old_psl <= psl;
                            exc_param0 <= {29'd0, mem_fault_param}; exc_param1 <= mem_fault_va;
                            exc_nparams <= 2'd2; exc_is_fault <= 1'b1; exc_is_int <= 1'b0;
                            exc_new_mode <= MODE_K; exc_new_is <= psl[PSL_IS];
                            exc_new_ipl <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                            exc_swi_clr <= 4'd0; exc_is_chm <= 1'b0; exc_is_emul <= 1'b0;
                            mem_fault_flag <= 1'b0;
                            state <= S_EXC_START;
                        end else begin
                            commit_valid  <= 1'b1;
                            commit_pc     <= pc_snap;
                            commit_opcode <= cur_opcode;
                            if (wb_pending_trap) begin
                                wb_pending_trap <= 1'b0;
                                exc_vec      <= SCB_ARITH;
                                exc_push_pc  <= gpr[15];
                                exc_old_psl  <= psl;
                                exc_param0   <= wb_arith_code;
                                exc_nparams  <= 2'd1;
                                exc_is_fault <= 1'b0;
                                exc_is_int   <= 1'b0;
                                exc_new_mode <= MODE_K;
                                exc_new_is   <= psl[PSL_IS];
                                exc_new_ipl  <= psl[PSL_IPL_LO+4:PSL_IPL_LO];
                                exc_swi_clr  <= 4'd0;
                                exc_is_chm   <= 1'b0;
                                exc_is_emul  <= 1'b0;
                                state        <= S_EXC_START;
                            end else begin
                                state <= S_CHECK_IRQ;
                            end
                        end
                    end

                    S_HALTED: begin
                        halted <= 1'b1;
                    end

                    default: state <= S_CHECK_IRQ;
                endcase
            end
        end
    end

endmodule
