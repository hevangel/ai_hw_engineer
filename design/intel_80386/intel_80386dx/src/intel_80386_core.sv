// Intel 80386 execution core (shared by the 386DX and 386SX profiles).
//
// Scope: real-address mode, protected mode (descriptors, privilege levels,
// call/interrupt/trap/task gates, IDT delivery with stack switching,
// hardware task switching, IOPL and the I/O permission bitmap), two-level
// paging with a 32-entry TLB, virtual-8086 mode, the debug facilities
// (breakpoints, single step), LOADALL, and the native 386-387 coprocessor
// interface (I/O cycles at 800000F8h/800000FCh with PEREQ, BUSY#, ERROR#).
//
// The core drives a transaction port, not the 386 pins: each request moves
// one to four bytes at an arbitrary physical byte address and completes when
// ack_i is high at a rising edge. Paged accesses that cross a 4 KB page are
// split into two requests. The chip tops add a 16-byte prefetch queue
// (intel_80386_pfq) and the DX/SX bus units (intel_80386dx_bus,
// intel_80386sx_bus) to split requests into their native 32- and 16-bit cycles.
//
// ASSUMPTION: A1. The core fetches instruction bytes one per transaction from
// CS:EIP until the decoded length is reached; the chip tops' prefetch queue
// (Q1-Q4) answers them from code doublewords read ahead.
// ASSUMPTION: A2. Clock counts differ from the original microcode.
`define C_SIZE(s) ((s) == 2'd0 ? 3'd1 : (s) == 2'd1 ? 3'd2 : 3'd4)
// Untranslated access (I/O space, or real-mode IVT reads).
`define C_MEM(LIN,SZ,WE,WD,IO,NEXT) begin \
  mem_addr <= (LIN); mem_size <= (SZ); mem_we <= (WE); mem_wdata <= (WD); \
  mem_io <= (IO); mem_fetch <= 1'b0; mem_rmw <= 1'b0; mem_sys <= 1'b0; mem_split <= 1'b0; \
  mem_part <= 1'b0; ret_state <= state; ret_step <= 6'(NEXT); state <= S_MEM; end
// System linear access (descriptor tables, TSS, IDT): supervisor, paged.
`define C_SMEM(LIN,SZ,WE,WD,NEXT) begin \
  mem_addr <= (LIN); mem_size <= (SZ); mem_we <= (WE); mem_wdata <= (WD); \
  mem_io <= 1'b0; mem_fetch <= 1'b0; mem_rmw <= 1'b0; mem_sys <= 1'b1; \
  ret_state <= state; ret_step <= 6'(NEXT); state <= S_XLATE; xstep <= 3'd0; end
`define C_FAULTE(V,E) begin fault_vec <= 8'(V); fault_err <= 16'(E); state <= S_FAULT; end
`define C_FAULT(V) `C_FAULTE(V, 16'd0)
// Faulting fetch bytes are deferred until the decoder consumes them.
`define C_PAGE_FAULT(PRESENT) begin \
  if (mem_fetch) begin \
    if (ipf == 16'b0) begin ipf_lin <= x_lin; ipf_err <= {13'b0, x_user, 1'b0, (PRESENT)}; end \
    ipf[fpos[3:0]] <= 1'b1; fpos <= fpos + 5'd1; mem_fetch <= 1'b0; state <= S_FETCH; \
  end else begin cr2 <= x_lin; `C_FAULTE(14, {13'b0, x_user, x_write, (PRESENT)}) end \
end
// Segmented data access: S_CHK performs the segment checks and adds the
// base once for every call site.
`define C_DMEMX(SEG,OFF,SZ,WE,WD,NEXT,RMW) begin \
  chk_seg <= 3'(SEG); chk_off <= (OFF); mem_size <= (SZ); mem_we <= (WE); \
  mem_wdata <= (WD); mem_io <= 1'b0; mem_fetch <= 1'b0; mem_rmw <= (RMW); mem_sys <= 1'b0; \
  ret_state <= state; ret_step <= 6'(NEXT); state <= S_CHK; end
`define C_DMEM(SEG,OFF,SZ,WE,WD,NEXT) `C_DMEMX(SEG,OFF,SZ,WE,WD,NEXT,1'b0)
// Read of a destination operand that the instruction will write back: the
// segment and page checks are made for write access.
`define C_DMEMW(SEG,OFF,SZ,NEXT) `C_DMEMX(SEG,OFF,SZ,1'b0,32'b0,NEXT,1'b1)
`define C_PUSH(V,SZ,NEXT) begin \
  `C_DMEM(3'd2, stack_off(stack_merge(tsp - 32'(3'(SZ)))), (SZ), 1'b1, (V), (NEXT)) \
  tsp <= stack_merge(tsp - 32'(3'(SZ))); end
`define C_POP(SZ,NEXT) begin \
  `C_DMEM(3'd2, stack_off(tsp), (SZ), 1'b0, 32'b0, (NEXT)) \
  tsp <= stack_merge(tsp + 32'(3'(SZ))); end
`define C_DONE(NEXT_EIP) begin eip <= (NEXT_EIP); state <= S_BOUND; fpos <= 5'd0; \
  ibuf <= '0; ibad <= '0; ipf <= '0; retire_o <= 1'b1; end
`define C_UD `C_FAULT(6)
// End of FLUSH#/STPCLK# service: a halted processor repeats its halt cycle.
`define C_RESUME_HALT begin \
  if (from_halt) begin \
    mem_addr <= 32'd2; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1; \
    mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1; \
    mem_wdata <= 32'b0; ret_state <= S_HALT; ret_step <= 6'd0; state <= S_MEM; \
  end else state <= S_BOUND; end
`define C_SETR(N,SZ,V) begin \
  gpr[ridx((N), (SZ))] <= merge_reg(gpr[ridx((N), (SZ))], rhigh((N), (SZ)), (SZ), (V)); end
`define SET_RM(SZ,V) `C_SETR(rm,SZ,V)
`define RD_RM(N) if (is_mem) `C_DMEM(seg, ea, (N), 1'b0, 32'b0, 5'd1) else step <= 5'd1;
`define RD_RMW(N) if (is_mem) `C_DMEMW(seg, ea, (N), 5'd1) else step <= 5'd1;
// Segment load in real-address or virtual-8086 mode. Real mode changes the
// selector and base and marks the cache as a present read/write data
// segment, keeping limit, DPL and size (230985-001 section 14.1); V86 mode
// also sets limit FFFFh, DPL 3 and 16-bit attributes (section 15.1).
`define C_LOADSEG(S,V) begin sel[S] <= 16'(V); sbase[S] <= {12'b0, 16'(V), 4'b0}; \
  if (vm) begin slimit[S] <= 32'hFFFF; sattr[S] <= 17'h100F3; end \
  else sattr[S] <= {1'b1, sattr[S][15:8], 1'b1, sattr[S][6:5], 1'b1, 4'h3}; end
`define C_JUMP(T) begin if ((T) > slimit[1]) `C_FAULT(13) else `C_DONE(T) end
`define C_TRAP(V) begin int_vec <= 8'(V); int_eip <= next_eip; int_kind <= K_SOFT; \
  int_has_err <= 1'b0; int_err <= 16'b0; dlv_active <= 1'b1; dlv_class <= 2'd0; \
  state <= S_INT; istep <= 6'd0; end
// Call the protected-mode segment-load subroutine for register S.
`define C_SEGLD(S,V,NEXT) begin sg_reg <= 3'(S); sg_sel <= 16'(V); sg_ret_step <= 5'(NEXT); \
  state <= S_SEG; sgstep <= 6'd0; end
// Read the descriptor for selector SL (GDT or LDT) into dlo/dhi.
`define C_DESC(SL,NEXT) begin d_sel <= 16'(SL); d_ret_state <= state; d_ret_step <= 6'(NEXT); \
  state <= S_DESC; dstep <= 6'd0; end

module intel_80386_core #(
    parameter bit I486_PROFILE = 1'b0,
    parameter logic [7:0] I486_STEPPING = 8'h00,
    parameter bit I486_FIXED_ET = 1'b0,
    parameter bit I486_LEGACY_CMPXCHG = 1'b0,
    // Later 486-class additions used by the Am5x86: CPUID, EFLAGS.ID, SMM,
    // SRESET, STPCLK#, FLUSH# sequencing and the TR3-TR5 cache test port.
    parameter bit I486_ENHANCED = 1'b0,
    // CR0 at RESET for the 486 profile; 486-class parts differ here.
    parameter logic [31:0] I486_CR0_RESET = 32'h6000_0000
) (
    input  logic        clk,
    input  logic        rst_n,
    // Transaction port (physical addresses)
    output logic        req_o,
    output logic        we_o,
    output logic        io_o,
    output logic        fetch_o,
    output logic [31:0] addr_o,
    output logic [2:0]  size_o,
    output logic [31:0] wdata_o,
    input  logic        ack_i,
    input  logic [31:0] rdata_i,
    // Interrupts and bus lock
    output logic        inta_o,       // transaction is an interrupt acknowledge
    output logic        special_o,    // transaction is a halt or shutdown special cycle
    output logic        lock_o,       // hold LOCK# across locked bus cycles
    input  logic        intr_i,       // maskable request (level)
    input  logic        nmi_i,        // rising edge requests NMI
    input  logic        rep_stop_i,   // bench: end a REP string iteration early
    // Coprocessor interface (datasheet 231630 section 5.6; spec 2.5):
    // cp_present_i models the ERROR# sample at reset (387 fitted). The
    // 80387 is addressed with I/O cycles at 800000F8h/800000FCh.
    input  logic        cp_present_i,
    input  logic        cp_pereq_i,     // PEREQ
    input  logic        cp_busy_n_i,    // BUSY#
    input  logic        cp_error_n_i,   // ERROR#
    // State load port (SingleStepTests replay). Index order: CR0 CR3 EAX
    // EBX ECX EDX ESI EDI EBP ESP CS DS ES FS GS SS EIP EFLAGS DR6 DR7.
    input  logic        load_i,
    input  logic [4:0]  load_idx_i,
    input  logic [31:0] load_data_i,
    output logic [639:0] state_o,
    // Full architectural state port (trace bench), field numbering in
    // spec section 2.3.
    input  logic        dbg_load_i,
    input  logic [5:0]  dbg_idx_i,
    input  logic [31:0] dbg_data_i,
    output logic [1791:0] dbg_state_o,
    output logic        retire_o,
    output logic        boundary_o,   // pulses when an instruction starts
    output logic        halted_o,
    output logic        shutdown_o,
    // I486_ENHANCED side band. Ignored (outputs zero) in other profiles.
    /* verilator lint_off UNUSEDSIGNAL */
    input  intel_80386_pkg::enhanced_in_t enhanced_i,
    /* verilator lint_on UNUSEDSIGNAL */
    output intel_80386_pkg::enhanced_out_t enhanced_o
);
  typedef enum logic [4:0] {
    S_FETCH, S_DECODE, S_EXEC, S_CHK, S_MEM, S_INT, S_DIV, S_HALT, S_SHUTDOWN,
    S_BOUND, S_XLATE, S_WALK, S_FAULT, S_SEG, S_DESC, S_FAR, S_IOCHK, S_TASK,
    S_SMI, S_RSM, S_FLUSH_ACK, S_STOP_GRANT
  } state_t;
  localparam logic [31:0] CR0_FIXED_BITS = I486_FIXED_ET ? 32'h0000_0010 : 32'b0;
  localparam logic [1:0] K_EXC = 2'd0, K_SOFT = 2'd1, K_EXT = 2'd2, K_NMI = 2'd3;
  state_t state, ret_state, d_ret_state;
  logic [4:0] step, sg_ret_step, io_ret_step;
  logic [5:0] ret_step, istep, sgstep, dstep, fstep, d_ret_step;
  logic [2:0] xstep;

  // Architectural state. Segment index 6 holds a new stack segment and 7 a
  // new code segment while a control transfer is being validated.
  logic [31:0] gpr [0:7];
  logic [15:0] sel [0:7];
  logic [31:0] sbase [0:7];
  logic [31:0] slimit [0:7];
  // Cached attributes: [3:0] type, [4] S, [6:5] DPL, [7] P, [12] AVL,
  // [14] D/B, [15] G, [16] valid.
  logic [16:0] sattr [0:7];
  logic [31:0] eip, eflags, cr0, cr2, cr3, dr6, dr7;
  logic [31:0] dr [0:3];
  logic [31:0] gdt_base, idt_base;
  logic [15:0] gdt_limit, idt_limit;
  logic [15:0] ldt_sel, tr_sel;
  logic [31:0] ldt_base, ldt_limit, tr_base, tr_limit;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [16:0] ldt_attr;   // only the valid bit is used
  /* verilator lint_on UNUSEDSIGNAL */
  logic [16:0] tr_attr;
  logic [31:0] tr6, tr7;
  logic [1:0]  cpl;

  // Fetch window.
  logic [127:0] ibuf;
  logic [15:0] ibad, ipf;
  logic [4:0] fpos;
  logic [31:0] ipf_lin;
  logic [15:0] ipf_err;

  // Transaction registers.
  logic [31:0] mem_addr, mem_wdata, mdata, mem_pa0, mem_pa1;
  logic [2:0] mem_size, mem_n0;
  logic mem_we, mem_io, mem_fetch, mem_rmw, mem_sys, mem_split, mem_part, mem_inta, mem_special;
  logic [2:0] chk_seg;
  logic [31:0] chk_off;
  logic [31:0] mdata_lo;

  // Paging: translation request and TLB.
  logic [31:0] x_lin, x_pa, w_pde, w_pte;
  logic        x_second;
  logic        tlb_v [0:31];
  logic [16:0] tlb_tag [0:31];
  logic [19:0] tlb_ppn [0:31];
  logic        tlb_u [0:31], tlb_w [0:31], tlb_d [0:31];
  logic [1:0]  tlb_cache_ctl [0:31];
  logic [2:0]  tlb_lru [0:7];
  logic [1:0]  x_cache_ctl, part0_cache_ctl, part1_cache_ctl;
  typedef enum logic [3:0] {
    WALK_PDE, WALK_PTE, WALK_CHECK, WALK_FILL,
    WALK_PDE_REREAD, WALK_PDE_UPDATE, WALK_PDE_DONE,
    WALK_PTE_REREAD, WALK_PTE_UPDATE, WALK_PTE_DONE
  } walk_step_t;
  walk_step_t wstep;
  logic w_req, w_we, walk_pte_bus, walk_locked;
  logic [31:0] w_addr, w_wdata;

  // Exception and interrupt delivery.
  logic [7:0] int_vec, fault_vec;
  logic [31:0] int_eip;
  logic [15:0] int_err, fault_err;
  logic int_has_err, ext_flag, dlv_active;
  logic [1:0] int_kind, dlv_class;
  logic nmi_q, nmi_pend, nmi_block, shadow;
  // Debug: breakpoint and single-step events pending for the next
  // instruction boundary (230985-001 chapter 12).
  logic [3:0] db_b;            // DR6 B0-B3 of matched breakpoints
  logic db_hit;                // an enabled data breakpoint matched
  logic db_bs, db_bt;          // single-step trap, task-switch trap
  logic shadow_ss;             // MOV SS / POP SS: no debug trap at this boundary

  // Enhanced 486 state (constant in the other profiles).
  logic smi_q, smi_pend, sreset_q, sreset_pend, flush_q, flush_pend, soft_reset;
  logic in_smm, smiact, from_halt, stop_grant, async_event;
  logic [31:0] smbase, eip_prev;
  logic [6:0] smm_slot;           // doubleword counter, 0 = SMBASE + FFFCh
  // Most recent external I/O access of the current instruction, for the
  // SMRAM I/O trap word and the I/O instruction restart.
  logic io_seen, io_read;
  logic [15:0] io_seen_port;
  logic [31:0] io_esi, io_edi, io_ecx;
  // Values that RSM may use only after the whole image has been read.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [31:0] rsm_cr0, rsm_smbase, rsm_private, rsm_eip_prev;
  logic [31:0] rsm_esi, rsm_edi, rsm_ecx, rsm_restart;
  /* verilator lint_on UNUSEDSIGNAL */

  // Descriptor-read and segment-load subroutines.
  logic [15:0] d_sel, sg_sel;
  logic [31:0] dlo, dhi, d_addr;
  logic [2:0] sg_reg;
  // Control-transfer scratch.
  logic [31:0] g_lo, g_hi, n_eip, n_esp, f_esp0;
  logic [15:0] n_cs, n_ss;
  logic [1:0] n_dpl;
  logic n_inner, f_o32, f_call, f_iret, from_vm;
  logic [31:0] cs_daddr, ss_daddr;
  logic cs_touch, ss_touch;
  logic [4:0] f_count;
  logic [15:0] io_port;
  // Task switch.
  logic [15:0] t_sel;
  logic [1:0] t_kind;          // 0 JMP, 1 CALL, 2 IRET, 3 interrupt/exception
  logic [31:0] t_eip, nt_base, nt_limit, nt_daddr;
  logic [16:0] nt_attr;
  logic [5:0] tstep;
  logic sg_ts, sg_task;
  logic [2:0] io_len;

  // Shared multiplier operands and product.
  logic [31:0] mul_a, mul_b;
  logic mul_sgn;
  logic [1:0] mul_sz;
  logic [63:0] mul_p;

  // Decoder outputs (combinational) and their latched copies.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [3:0] dc_prefix_len;   // kept on the decoder interface for tracing
  /* verilator lint_on UNUSEDSIGNAL */
  logic dc_seg_override, dc_o32, dc_a32, dc_lock, dc_two_byte, dc_has_modrm;
  logic dc_base_valid, dc_index_valid, dc_default_ss, dc_too_long;
  logic [2:0] dc_seg, dc_reg, dc_rm, dc_base, dc_index;
  logic [1:0] dc_rep, dc_mod, dc_scale;
  logic [7:0] dc_opcode;
  logic [31:0] dc_disp, dc_imm1;
  logic [15:0] dc_imm2;
  logic [4:0] dc_length;

  logic o32, a32, lock, is_mem, base_valid, too_long;
  logic [1:0] rep;
  logic [2:0] rg, rm, seg, base_reg;
  logic [8:0] opx;
  logic [7:0] modrm_q;
  // LOADALL (0F 07) table buffer: 51 doublewords read before any commit.
  logic [31:0] la_buf [0:50];
  logic [31:0] imm1, ea, next_eip;
  logic [15:0] imm2;

  // Execution temporaries.
  logic [31:0] t0, t1, t2, tsp, tbp;
  logic [4:0] count;

  // Divider.
  logic div_start, div_done;
  /* verilator lint_off UNUSEDSIGNAL */
  logic div_busy;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [63:0] div_dividend, div_quotient;
  logic [31:0] div_divisor, div_remainder;
  logic div_signed, div_neg_q, div_neg_r;

  // Mode decode.
  logic pe, vm, pm, pg;
  logic [1:0] iopl;
  always_comb begin
    pe = cr0[0];
    vm = eflags[17];
    pm = pe && !vm;
    pg = cr0[31] && cr0[0];
    iopl = eflags[13:12];
  end

  intel_80386_decode #(
      .I486_PROFILE(I486_PROFILE), .I486_LEGACY_CMPXCHG(I486_LEGACY_CMPXCHG)
  ) u_decode (
      .window_i(ibuf), .code32_i(sattr[1][14]),
      .prefix_len_o(dc_prefix_len), .seg_override_o(dc_seg_override), .seg_o(dc_seg),
      .opsize32_o(dc_o32), .addrsize32_o(dc_a32), .lock_o(dc_lock), .rep_o(dc_rep),
      .two_byte_o(dc_two_byte), .opcode_o(dc_opcode), .has_modrm_o(dc_has_modrm),
      .mod_o(dc_mod), .reg_o(dc_reg), .rm_o(dc_rm), .base_valid_o(dc_base_valid),
      .base_o(dc_base), .index_valid_o(dc_index_valid), .index_o(dc_index),
      .scale_o(dc_scale), .disp_o(dc_disp), .default_ss_o(dc_default_ss),
      .imm1_o(dc_imm1), .imm2_o(dc_imm2), .length_o(dc_length), .too_long_o(dc_too_long));

  intel_80386_divider #(.W(32)) u_divider (
      .clk(clk), .rst_n(rst_n), .start_i(div_start), .dividend_i(div_dividend),
      .divisor_i(div_divisor), .busy_o(div_busy), .done_o(div_done),
      .quotient_o(div_quotient), .remainder_o(div_remainder));

  // Bus port: data accesses from S_MEM, page-table accesses from S_WALK.
  logic [31:0] part_addr, part_wdata;
  logic [2:0] part_size;
  always_comb begin
    part_addr = mem_addr;
    part_size = mem_size;
    part_wdata = mem_wdata;
    if (mem_split) begin
      if (!mem_part) begin part_addr = mem_pa0; part_size = mem_n0; end
      else begin
        part_addr = mem_pa1;
        part_size = mem_size - mem_n0;
        part_wdata = mem_wdata >> (8 * mem_n0);
      end
    end else if (mem_part) part_addr = mem_pa0;
  end
  assign req_o = (state == S_MEM) || (state == S_WALK && w_req);
  // A one-byte system write is the access byte of a descriptor. LOCK# covers a
  // second read and the write, and the write changes only A or B
  // (231732-005 sec. 3.5.1, 240440-002 sec. 7.2.6).
  // ASSUMPTION: A25. P and the type are not checked again after the second
  // read; if S changed, the byte just read is written back.
  logic desc_upd, desc_read;
  assign desc_upd = mem_sys && mem_we && mem_size == 3'd1;
  assign we_o = (state == S_WALK) ? w_we : mem_we && !(desc_upd && !desc_read);
  assign io_o = (state == S_WALK) ? 1'b0 : mem_io;
  assign fetch_o = (state == S_WALK) ? 1'b0 : mem_fetch;
  assign inta_o = (state == S_MEM) && mem_inta;
  assign special_o = (state == S_MEM) && mem_special;
  // HRM 3.5.1: LOCK# is asserted for LOCK-prefixed RMW instructions, XCHG
  // with a memory operand, descriptor accessed/busy-bit updates, page-table
  // accessed/dirty updates, and interrupt acknowledge cycles.
  logic locked_exec;
  assign locked_exec = ((lock && lockable()) || (opx[8:1] == 8'b0_1000011 && is_mem)) &&
                       (state == S_EXEC || ((state == S_CHK || state == S_XLATE ||
                         state == S_WALK || state == S_MEM) && ret_state == S_EXEC));
  assign walk_locked = state == S_WALK && (w_we ||
                       wstep == WALK_PDE_REREAD || wstep == WALK_PDE_UPDATE ||
                       wstep == WALK_PTE_REREAD || wstep == WALK_PTE_UPDATE);
  assign walk_pte_bus = state == S_WALK &&
                        (wstep == WALK_PTE || wstep == WALK_PTE_REREAD ||
                         wstep == WALK_PTE_UPDATE);
  assign lock_o = locked_exec || walk_locked ||
                  (state == S_MEM && desc_upd);
  assign addr_o = (state == S_WALK) ? w_addr : part_addr;
  assign size_o = (state == S_WALK) ? 3'd4 : part_size;
  assign wdata_o = (state == S_WALK) ? w_wdata : part_wdata;
  // Coprocessor interface. The 386 keeps the 80387's instruction and data
  // pointers and last opcode (ASSUMPTION A19): in protected mode offsets
  // with selectors, in real and V86 mode linear addresses (80387 PRM figure
  // 2-5). FSTENV/FSAVE images get these fields from here; FLDENV/FRSTOR
  // load them.
  logic [31:0] fp_ip, fp_dp;
  logic [15:0] fp_cs, fp_ds;
  logic [10:0] fp_op;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [127:0] fp_ld;          // pointer fields captured from a loaded image (bits 127:124 reserved)
  /* verilator lint_on UNUSEDSIGNAL */
  logic [6:0] esc_i;            // operand byte offset of the current transfer
  logic esc_busy;               // BUSY# seen active since the opcode was written
  logic esc_mem, esc_ctl, esc_noptr, esc_env;
  logic [127:0] fp_img;
  logic [4:0] fp_base, fp_n;
  logic [31:0] esc_sdata;
  logic [6:0] esc_rem;
  logic [2:0] esc_csz;
  always_comb begin
    esc_mem = modrm_q[7:6] != 2'b11;
    // Control forms: the 386 does not test ERROR# (FNSTCW, FNSTENV, FNSAVE,
    // FNSTSW, FNSTSW AX, FNCLEX, FNINIT).
    esc_ctl = (esc_mem && (opx[2:0] == 3'd1 || opx[2:0] == 3'd5) && modrm_q[5:4] == 2'b11) ||
              (opx[2:0] == 3'd7 && modrm_q == 8'hE0) ||
              (opx[2:0] == 3'd3 && (modrm_q == 8'hE2 || modrm_q == 8'hE3 ||
                 (I486_PROFILE && (modrm_q == 8'hE0 || modrm_q == 8'hE1 || modrm_q == 8'hE4))));
    // Forms that leave the pointers unchanged (the processor-control set).
    esc_noptr = (opx[2:0] == 3'd3 && !esc_mem) || (opx[2:0] == 3'd7 && modrm_q == 8'hE0) ||
                (esc_mem && (opx[2:0] == 3'd1 || opx[2:0] == 3'd5) && modrm_q[5]);
    esc_env = esc_mem && (opx[2:0] == 3'd1 || opx[2:0] == 3'd5) && modrm_q[5] && !modrm_q[3];
    case ({o32, pm})
      2'b00: fp_img = {64'b0, fp_dp[19:16], 12'b0, fp_dp[15:0], fp_ip[19:16], 1'b0, fp_op, fp_ip[15:0]};
      2'b01: fp_img = {64'b0, fp_ds, fp_dp[15:0], fp_cs, fp_ip[15:0]};
      2'b10: fp_img = {4'b0, fp_dp[31:16], 12'b0, 16'hFFFF, fp_dp[15:0],
                       4'b0, fp_ip[31:16], 1'b0, fp_op, 16'hFFFF, fp_ip[15:0]};
      default: fp_img = {16'hFFFF, fp_ds, fp_dp, 5'b0, fp_op, fp_cs, fp_ip};
    endcase
    fp_base = o32 ? 5'd12 : 5'd6;
    fp_n = o32 ? 5'd16 : 5'd8;
    esc_rem = esc_len(opx[2:0], modrm_q, o32) - esc_i;
    esc_csz = esc_rem >= 7'd4 ? 3'd4 : 3'd2;
    for (int k = 0; k < 4; k++) begin
      logic [6:0] off;
      off = esc_i + 7'(k);
      if (esc_env && off >= 7'(fp_base) && off < 7'(fp_base) + 7'(fp_n))
        esc_sdata[8 * k +: 8] = fp_img[8 * (off - 7'(fp_base)) +: 8];
      else esc_sdata[8 * k +: 8] = mdata[8 * k +: 8];
    end
  end
  assign halted_o = (state == S_HALT);
  assign shutdown_o = (state == S_SHUTDOWN);

  always_comb begin
    state_o = '0;
    state_o[0*32 +: 32] = cr0;
    state_o[1*32 +: 32] = cr3;
    state_o[2*32 +: 32] = gpr[0];
    state_o[3*32 +: 32] = gpr[3];
    state_o[4*32 +: 32] = gpr[1];
    state_o[5*32 +: 32] = gpr[2];
    state_o[6*32 +: 32] = gpr[6];
    state_o[7*32 +: 32] = gpr[7];
    state_o[8*32 +: 32] = gpr[5];
    state_o[9*32 +: 32] = gpr[4];
    state_o[10*32 +: 32] = {16'b0, sel[1]};
    state_o[11*32 +: 32] = {16'b0, sel[3]};
    state_o[12*32 +: 32] = {16'b0, sel[0]};
    state_o[13*32 +: 32] = {16'b0, sel[4]};
    state_o[14*32 +: 32] = {16'b0, sel[5]};
    state_o[15*32 +: 32] = {16'b0, sel[2]};
    state_o[16*32 +: 32] = eip;
    state_o[17*32 +: 32] = eflags;
    state_o[18*32 +: 32] = dr6;
    state_o[19*32 +: 32] = dr7;
  end

  integer di;
  always_comb begin
    dbg_state_o = '0;
    for (di = 0; di < 8; di = di + 1) dbg_state_o[di*32 +: 32] = gpr[di];
    dbg_state_o[8*32 +: 32] = eip;
    dbg_state_o[9*32 +: 32] = eflags;
    for (di = 0; di < 6; di = di + 1) begin
      dbg_state_o[(10+di)*32 +: 32] = {16'b0, sel[di]};
      dbg_state_o[(16+di)*32 +: 32] = sbase[di];
      dbg_state_o[(22+di)*32 +: 32] = slimit[di];
      dbg_state_o[(28+di)*32 +: 32] = {15'b0, sattr[di]};
    end
    dbg_state_o[34*32 +: 32] = cr0;
    dbg_state_o[35*32 +: 32] = cr2;
    dbg_state_o[36*32 +: 32] = cr3;
    dbg_state_o[37*32 +: 32] = gdt_base;
    dbg_state_o[38*32 +: 32] = {16'b0, gdt_limit};
    dbg_state_o[39*32 +: 32] = idt_base;
    dbg_state_o[40*32 +: 32] = {16'b0, idt_limit};
    dbg_state_o[41*32 +: 32] = {16'b0, ldt_sel};
    dbg_state_o[42*32 +: 32] = ldt_base;
    dbg_state_o[43*32 +: 32] = ldt_limit;
    dbg_state_o[44*32 +: 32] = {16'b0, tr_sel};
    dbg_state_o[45*32 +: 32] = tr_base;
    dbg_state_o[46*32 +: 32] = tr_limit;
    dbg_state_o[47*32 +: 32] = {15'b0, tr_attr};
    dbg_state_o[48*32 +: 32] = dr6;
    dbg_state_o[49*32 +: 32] = dr7;
    for (di = 0; di < 4; di = di + 1) dbg_state_o[(50+di)*32 +: 32] = dr[di];
    // The i486 transaction top samples the effective {PCD,PWT}.
    if (I486_PROFILE) begin
      if (walk_pte_bus)
        dbg_state_o[54*32 +: 2] = w_pde[4:3];
      else if (state == S_MEM && pg && (mem_split || mem_part))
        dbg_state_o[54*32 +: 2] = mem_split && mem_part ? part1_cache_ctl : part0_cache_ctl;
      else
        dbg_state_o[54*32 +: 2] = cr3[4:3];
    end
    dbg_state_o[55*32 +: 32] = {30'b0, in_smm, shadow};
  end

  // ------------------------------------------------- enhanced 486 side band
  // Events that end a REP string or a coprocessor wait at a restart point.
  assign async_event = I486_ENHANCED &&
                       (flush_pend || sreset_pend || (smi_pend && !in_smm) || enhanced_i.stpclk);
  logic tr_access;
  assign tr_access = I486_ENHANCED && state == S_EXEC && !lock && !too_long &&
                     opx[8:2] == 7'b1_001001 && !opx[0] &&
                     (rg == 3'd3 || rg == 3'd4 || rg == 3'd5) && !(pe && cpl != 2'd0);
  always_comb begin
    enhanced_o = '0;
    if (I486_ENHANCED) begin
      enhanced_o.smiact = smiact;
      enhanced_o.stop_grant = stop_grant;
      enhanced_o.walk = state == S_WALK;
      enhanced_o.tr_valid = tr_access;
      enhanced_o.tr_write = opx[1];
      enhanced_o.tr_index = rg;
      enhanced_o.tr_wdata = gpr[rm];
    end
  end

  // SMRAM state image. Offsets are relative to SMBASE + F000h. The map is
  // AMD 19720C Table 8-5; its reserved doublewords hold the values that 86Box
  // keeps there (previous EIP) and private restart state.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic [31:0] smm_attr(input logic [16:0] a);
    // Descriptor high-doubleword layout; bit 31 keeps the cache valid bit.
    smm_attr = {a[16], 7'b0, a[15], a[14], 1'b0, a[12], 4'b0, a[7:0], 8'b0};
  endfunction
  function automatic logic [16:0] rsm_attr(input logic [31:0] a);
    rsm_attr = {a[31], a[23], a[22], 1'b0, a[20], 4'b0, a[15:8]};
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
  logic [11:0] smm_offset;
  logic [31:0] smm_image;
  assign smm_offset = 12'hFFC - {3'b0, smm_slot, 2'b00};
  always_comb begin
    smm_image = 32'b0;
    if (I486_ENHANCED) case (smm_offset)
      12'hFFC: smm_image = cr0;
      12'hFF8: smm_image = cr3;
      12'hFF4: smm_image = eflags;
      12'hFF0: smm_image = eip;
      12'hFEC: smm_image = gpr[7];
      12'hFE8: smm_image = gpr[6];
      12'hFE4: smm_image = gpr[5];
      12'hFE0: smm_image = gpr[4];
      12'hFDC: smm_image = gpr[3];
      12'hFD8: smm_image = gpr[2];
      12'hFD4: smm_image = gpr[1];
      12'hFD0: smm_image = gpr[0];
      12'hFCC: smm_image = dr6;
      12'hFC8: smm_image = dr7;
      12'hFC4: smm_image = {16'b0, tr_sel};
      12'hFC0: smm_image = {16'b0, ldt_sel};
      12'hFBC: smm_image = {16'b0, sel[5]};
      12'hFB8: smm_image = {16'b0, sel[4]};
      12'hFB4: smm_image = {16'b0, sel[3]};
      12'hFB0: smm_image = {16'b0, sel[2]};
      12'hFAC: smm_image = {16'b0, sel[1]};
      12'hFA8: smm_image = {16'b0, sel[0]};
      12'hFA4: smm_image = smm_attr(tr_attr);
      12'hFA0: smm_image = tr_base;
      12'hF9C: smm_image = tr_limit;
      12'hF94: smm_image = idt_base;
      12'hF90: smm_image = {16'b0, idt_limit};
      12'hF88: smm_image = gdt_base;
      12'hF84: smm_image = {16'b0, gdt_limit};
      12'hF80: smm_image = smm_attr(ldt_attr);
      12'hF7C: smm_image = ldt_base;
      12'hF78: smm_image = ldt_limit;
      12'hF74: smm_image = smm_attr(sattr[5]);
      12'hF70: smm_image = sbase[5];
      12'hF6C: smm_image = slimit[5];
      12'hF68: smm_image = smm_attr(sattr[4]);
      12'hF64: smm_image = sbase[4];
      12'hF60: smm_image = slimit[4];
      12'hF5C: smm_image = smm_attr(sattr[3]);
      12'hF58: smm_image = sbase[3];
      12'hF54: smm_image = slimit[3];
      12'hF50: smm_image = smm_attr(sattr[2]);
      12'hF4C: smm_image = sbase[2];
      12'hF48: smm_image = slimit[2];
      12'hF44: smm_image = smm_attr(sattr[1]);
      12'hF40: smm_image = sbase[1];
      12'hF3C: smm_image = slimit[1];
      12'hF38: smm_image = smm_attr(sattr[0]);
      12'hF34: smm_image = sbase[0];
      12'hF30: smm_image = slimit[0];
      // ASSUMPTION: private use of reserved doublewords (Am5x86 spec A7).
      12'hF28: smm_image = {21'b0, db_b, db_hit, db_bs, db_bt, 1'b0, nmi_block, cpl};
      12'hF2C: smm_image = io_edi;
      12'hF10: smm_image = eip_prev;
      12'hF0C: smm_image = io_esi;
      12'hF08: smm_image = io_ecx;
      12'hF04: smm_image = {io_seen_port, 14'b0, io_seen, io_seen && io_read};
      12'hF00: smm_image = {15'b0, from_halt, 16'b0};
      // ASSUMPTION: Am5x86 spec A4. Two AMD documents disagree on this value.
      12'hEFC: smm_image = 32'h0003_0000;
      12'hEF8: smm_image = smbase;
      12'hEF4: smm_image = cr2;
      12'hEF0: smm_image = dr[0];
      12'hEEC: smm_image = dr[1];
      12'hEE8: smm_image = dr[2];
      12'hEE4: smm_image = dr[3];
      default: smm_image = 32'b0;
    endcase
  end

  // ---------------------------------------------------------------- helpers
  // IDIV r/m8 core loop as measured on the 386EX (spec 3.3, D1): eight
  // shift-and-subtract steps on the dividend magnitude whose partial
  // remainder is 8 bits wide (the bit shifted out is lost). Identical to
  // true division whenever the quotient fits in 8 bits.
  function automatic logic [15:0] idiv8_steps(input logic [15:0] a, input logic [7:0] b);
    logic [7:0] r, q;
    r = a[15:8]; q = a[7:0];
    for (int i = 0; i < 8; i++) begin
      r = {r[6:0], q[7]}; q = {q[6:0], 1'b0};
      if (r >= b) begin r = r - b; q[0] = 1'b1; end
    end
    idiv8_steps = {q, r};
  endfunction

  function automatic logic [31:0] getr(input logic [2:0] n, input logic [1:0] size);
    case (size)
      2'd0: getr = n[2] ? {24'b0, gpr[{1'b0, n[1:0]}][15:8]} : {24'b0, gpr[n][7:0]};
      2'd1: getr = {16'b0, gpr[n][15:0]};
      default: getr = gpr[n];
    endcase
  endfunction

  function automatic logic [2:0] ridx(input logic [2:0] n, input logic [1:0] size);
    ridx = (size == 2'd0) ? {1'b0, n[1:0]} : n;
  endfunction

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic rhigh(input logic [2:0] n, input logic [1:0] size);
    rhigh = (size == 2'd0) && n[2];
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  function automatic logic [31:0] merge_reg(input logic [31:0] old, input logic high,
                                            input logic [1:0] size, input logic [31:0] v);
    case (size)
      2'd0: merge_reg = high ? {old[31:16], v[7:0], old[7:0]} : {old[31:8], v[7:0]};
      2'd1: merge_reg = {old[31:16], v[15:0]};
      default: merge_reg = v;
    endcase
  endfunction

  // Segment access check (230985-001 sections 6.3.1, 6.3.2): null segment,
  // type (write to code or read-only data, read of execute-only code) and
  // limit, with expand-down data segments valid above the limit.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic seg_bad(input logic [2:0] s, input logic [31:0] off,
                                   input logic [2:0] nbytes, input logic wr);
    logic [32:0] last;
    logic [16:0] a;
    logic bad;
    a = sattr[s];
    last = {1'b0, off} + {30'b0, nbytes} - 33'd1;
    if (!a[16] || !a[4]) bad = 1'b1;
    else if (a[3]) bad = wr || !a[1] || last > {1'b0, slimit[s]};
    else if (a[2]) bad = (wr && !a[1]) || off <= slimit[s] ||
                         last > (a[14] ? 33'h0_FFFF_FFFF : 33'h0_0000_FFFF);
    else bad = (wr && !a[1]) || last > {1'b0, slimit[s]};
    seg_bad = bad;
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  function automatic logic [31:0] stack_off(input logic [31:0] v);
    stack_off = sattr[2][14] ? v : {16'b0, v[15:0]};
  endfunction

  function automatic logic [31:0] stack_merge(input logic [31:0] v);
    stack_merge = sattr[2][14] ? v : {gpr[4][31:16], v[15:0]};
  endfunction

  function automatic logic [31:0] addr_mask(input logic [31:0] v);
    addr_mask = a32 ? v : {16'b0, v[15:0]};
  endfunction

  // Merge flag bits selected by mask.
  function automatic logic [31:0] fmerge(input logic [31:0] mask, input logic [31:0] f);
    fmerge = (eflags & ~mask) | (f & mask);
  endfunction

  function automatic logic [31:0] scaled(input logic [31:0] v, input logic [1:0] s);
    scaled = v << s;
  endfunction

  // Descriptor fields (230985-001 figure 5-3). Each helper uses only its
  // field's bits.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic [31:0] desc_base(input logic [31:0] lo, input logic [31:0] hi);
    desc_base = {hi[31:24], hi[7:0], lo[31:16]};
  endfunction
  function automatic logic [31:0] desc_limit(input logic [31:0] lo, input logic [31:0] hi);
    desc_limit = hi[23] ? {hi[19:16], lo[15:0], 12'hFFF} : {12'b0, hi[19:16], lo[15:0]};
  endfunction
  function automatic logic [16:0] desc_attr(input logic [31:0] hi);
    desc_attr = {1'b1, hi[23], hi[22], 1'b0, hi[20], 4'b0, hi[15:8]};
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  // Exception classes for the double-fault rule (230985-001 table 9-3):
  // 0 benign, 1 contributory, 2 page fault, 3 double fault.
  function automatic logic [1:0] exc_class(input logic [7:0] v);
    case (v)
      8'd0, 8'd10, 8'd11, 8'd12, 8'd13: exc_class = 2'd1;
      8'd14: exc_class = 2'd2;
      8'd8: exc_class = 2'd3;
      default: exc_class = 2'd0;
    endcase
  endfunction
  function automatic logic exc_has_err(input logic [7:0] v);
    exc_has_err = (v == 8'd8) || (v >= 8'd10 && v <= 8'd14) || (v == 8'd17);
  endfunction

  // Effective-address offset of the current decoder outputs. Evaluated at
  // DECODE with the register values that the instruction observes.
  function automatic logic [31:0] decode_ea();
    logic [31:0] v;
    logic sib_no_index;
    v = dc_disp;
    // A SIB byte without an index (index field 100b) and a nonzero scale
    // scales the base register; observed on the pinned 386EX captures and
    // noted by their README (Intel 230985-001 lists these rows without
    // comment).
    sib_no_index = dc_a32 && dc_has_modrm && dc_mod != 2'b11 && dc_rm == 3'd4 && !dc_index_valid;
    if (dc_base_valid) v = v + scaled(gpr[dc_base], sib_no_index ? dc_scale : 2'd0);
    if (dc_index_valid) v = v + scaled(gpr[dc_index], dc_a32 ? dc_scale : 2'd0);
    decode_ea = dc_a32 ? v : {16'b0, v[15:0]};
  endfunction

  // Operand size code of the current instruction.
  logic [1:0] osz;
  logic [2:0] nbytes;
  always_comb begin
    osz = o32 ? 2'd2 : 2'd1;
    nbytes = o32 ? 3'd4 : 3'd2;
  end

  // r/m operand after step 0 has read it. getr() is inlined because Yosys
  // cannot elaborate a function that calls a state-reading function.
  function automatic logic [31:0] rm_value(input logic [1:0] size);
    if (is_mem) rm_value = mdata & intel_80386_pkg::size_mask(size);
    else case (size)
      2'd0: rm_value = rm[2] ? {24'b0, gpr[{1'b0, rm[1:0]}][15:8]} : {24'b0, gpr[rm][7:0]};
      2'd1: rm_value = {16'b0, gpr[rm][15:0]};
      default: rm_value = gpr[rm];
    endcase
  endfunction

  // Signed product helpers.
  function automatic logic [63:0] mul_signed(input logic [31:0] a, input logic [31:0] b,
                                             input logic [1:0] size);
    logic [31:0] ea_, eb_;
    logic signed [63:0] sa, sb;
    ea_ = intel_80386_pkg::sign_extend(a, size);
    eb_ = intel_80386_pkg::sign_extend(b, size);
    sa = $signed({{32{ea_[31]}}, ea_});
    sb = $signed({{32{eb_[31]}}, eb_});
    mul_signed = 64'(sa * sb);
  endfunction

  always_comb mul_p = mul_sgn ? mul_signed(mul_a, mul_b, mul_sz)
                             : {32'b0, mul_a & intel_80386_pkg::size_mask(mul_sz)} *
                               {32'b0, mul_b & intel_80386_pkg::size_mask(mul_sz)};

  // 386 retains its original direct-map model. Intel 240440-002 §§4.5.5
  // and 5.8 define a four-way i486 TLB with the cache's replacement tree.
  logic [4:0] tlb_idx, tlb_fill_idx;
  logic [16:0] x_tag;
  logic tlb_hit, tlb_match, x_user, x_write, x_check_write, x_unaligned;
  logic [2:0] x_align;
  logic [1:0] walked_access;
  logic pte_fault, pte_needs_update;
  logic [1:0] tlb_victim;

  always_comb begin
    x_tag = I486_PROFILE ? x_lin[31:15] : {2'b00, x_lin[31:17]};
    tlb_idx = x_lin[16:12];
    tlb_victim = tlb_lru[x_lin[14:12]][0] ? {1'b1, tlb_lru[x_lin[14:12]][2]} :
                                            {1'b0, tlb_lru[x_lin[14:12]][1]};
    for (int way = 3; way >= 0; way--) begin
      if (!tlb_v[{2'(way), x_lin[14:12]}])
        tlb_victim = 2'(way);
    end

    tlb_match = tlb_v[tlb_idx] && tlb_tag[tlb_idx] == x_tag;
    if (I486_PROFILE) begin
      tlb_match = 1'b0;
      for (int way = 0; way < 4; way++) begin
        if (tlb_v[{2'(way), x_lin[14:12]}] && tlb_tag[{2'(way), x_lin[14:12]}] == x_tag) begin
          tlb_match = 1'b1;
          tlb_idx = {2'(way), x_lin[14:12]};
        end
      end
    end
    // Refresh the matching way on a permission or dirty-bit miss.
    tlb_fill_idx = I486_PROFILE && !tlb_match ? {tlb_victim, x_lin[14:12]} : tlb_idx;

    x_user = !mem_sys && cpl == 2'd3;
    x_write = mem_we || mem_rmw;
    x_check_write = x_write && (x_user || (I486_PROFILE && cr0[16]));
    walked_access = w_pde[2:1] & w_pte[2:1];
    pte_fault = !w_pte[0] || (x_user && !walked_access[1]) ||
                (x_check_write && !walked_access[0]);
    tlb_hit = tlb_match && (!x_user || tlb_u[tlb_idx]) &&
              (!x_check_write || tlb_w[tlb_idx]) && (!x_write || tlb_d[tlb_idx]);

    // Check the unsplit linear address after segment checks and page walks.
    // An ESC operand is checked once, with the probe of its first byte: 8 and
    // 10 byte formats need an 8-byte boundary, and a save area is an array of
    // words or dwords (i486 PRM table 9-6).
    case (esc_len(opx[2:0], modrm_q, o32))
      7'd2: x_align = 3'd1;
      7'd4: x_align = 3'd3;
      7'd8, 7'd10: x_align = 3'd7;
      default: x_align = o32 ? 3'd3 : 3'd1;
    endcase
    if (!(ret_state == S_EXEC && opx[8:3] == 6'b0_11011))
      x_align = mem_size == 3'd4 ? 3'd3 : mem_size == 3'd2 ? 3'd1 : 3'd0;
    else if (ret_step != 6'd1) x_align = 3'd0;
    x_unaligned = I486_PROFILE && cr0[18] && eflags[18] && x_user && !mem_fetch &&
                  (mem_addr[2:0] & x_align) != 3'd0;
    pte_needs_update = !w_pte[5] || (x_write && !x_unaligned && !w_pte[6]);
  end

  task automatic touch_tlb(input logic [4:0] entry);
    if (I486_PROFILE) begin
      tlb_lru[entry[2:0]][0] <= !entry[4];
      if (entry[4])
        tlb_lru[entry[2:0]][2] <= !entry[3];
      else
        tlb_lru[entry[2:0]][1] <= !entry[3];
    end
  endtask

  task automatic invalidate_all_tlb();
    for (int entry = 0; entry < 32; entry++)
      tlb_v[entry] <= 1'b0;
    for (int set_index = 0; set_index < 8; set_index++)
      tlb_lru[set_index] <= '0;
  endtask

  // ---------------------------------------------------------------- engine
  // Blocking scratch values used inside the sequential process.
  logic [2:0] xs;
  logic [31:0] xv, xa, xb, xc, xsi, xdi, xcnt, xdelta, xbit;
  logic [63:0] xw;
  logic [7:0] xcount;
  logic [1:0] xop;
  logic xcont, xneg_a, xneg_b, xbig;
  logic [7:0] xq8, xr8;
  logic [1:0] sz;
  logic [2:0] src_index, dst_index;
  logic [31:0] lhs, rhs, res, fl;
  integer lk;
  logic [63:0] alu_out;
  logic [95:0] sh_out;
  logic [63:0] product;
  logic [31:0] lin_fetch;
  logic [31:0] fetch_off;
  logic [15:0] need;
  logic [4:0] fb;
  logic [1:0] xdpl;

  always_comb begin
    fetch_off = eip + {27'b0, fpos};
    lin_fetch = sbase[1] + fetch_off;
  end

  // The sequential process uses blocking assignments only for the scratch
  // values declared above (sz, xa, alu_out, ...), which are recomputed
  // before every use within a cycle and never carry state between cycles.
  /* verilator lint_off BLKSEQ */
  always_ff @(posedge clk) begin
    retire_o <= 1'b0;
    if (!cp_busy_n_i) esc_busy <= 1'b1;
    boundary_o <= 1'b0;
    div_start <= 1'b0;
    // AMD 19751C section 5.5.2: inputs other than snoops and resets are not
    // sampled in the Stop Grant state.
    if (!stop_grant) begin
      nmi_q <= nmi_i;
      if (nmi_i && !nmi_q) nmi_pend <= 1'b1;
    end
    if (I486_ENHANCED) begin
      sreset_q <= enhanced_i.sreset;
      if (enhanced_i.sreset && !sreset_q) sreset_pend <= 1'b1;
      if (!stop_grant) begin
        smi_q <= enhanced_i.smi;
        flush_q <= enhanced_i.flush;
        if (enhanced_i.smi && !smi_q) smi_pend <= 1'b1;
        if (enhanced_i.flush && !flush_q) flush_pend <= 1'b1;
      end
    end
    if (!rst_n || soft_reset) begin
      // ASSUMPTION: Am5x86 spec A9, for SRESET inside SMM.
      // SRESET (section 6) keeps the x87 pointers, CR0.CD/NW, SMBASE, the
      // SMM state and requests that arrived but were not yet served.
      if (!rst_n) begin
        fp_ip <= 32'b0; fp_dp <= 32'b0; fp_cs <= 16'b0; fp_ds <= 16'b0; fp_op <= 11'b0;
        smi_q <= 1'b0; smi_pend <= 1'b0; flush_q <= 1'b0; flush_pend <= 1'b0;
        sreset_q <= 1'b0; sreset_pend <= 1'b0;
        in_smm <= 1'b0; smiact <= 1'b0; smbase <= 32'h0003_0000;
      end
      soft_reset <= 1'b0; from_halt <= 1'b0; stop_grant <= 1'b0; smm_slot <= 7'd0;
      io_seen <= 1'b0; io_read <= 1'b0; io_seen_port <= 16'b0; eip_prev <= 32'b0;
      io_esi <= 32'b0; io_edi <= 32'b0; io_ecx <= 32'b0;
      rsm_cr0 <= 32'b0; rsm_smbase <= 32'b0; rsm_private <= 32'b0; rsm_eip_prev <= 32'b0;
      rsm_esi <= 32'b0; rsm_edi <= 32'b0; rsm_ecx <= 32'b0; rsm_restart <= 32'b0;
      fp_ld <= 128'b0; esc_i <= 7'd0; esc_busy <= 1'b0;
      // ASSUMPTION: A6. Reset values follow the 386 DX datasheet reset
      // table: CS=F000h with base FFFF0000h, EIP=FFF0h, EFLAGS=2, CR0 with
      // PE/MP/EM/TS/PG clear. DX holds the component identifier 0303h.
      for (lk = 0; lk < 8; lk = lk + 1) gpr[lk] <= 32'b0;
      gpr[2] <= I486_ENHANCED ? enhanced_i.id :
                I486_PROFILE ? {24'h000004, I486_STEPPING} : 32'h0000_0303;
      for (lk = 0; lk < 8; lk = lk + 1) begin
        sel[lk] <= 16'b0; sbase[lk] <= 32'b0; slimit[lk] <= 32'h0000_FFFF; sattr[lk] <= 17'h10093;
      end
      sel[1] <= 16'hF000;
      sbase[1] <= 32'hFFFF_0000;
      sattr[1] <= 17'h10093;   // real-mode CS cache: writable data type
      eip <= 32'h0000_FFF0;
      eflags <= 32'h0000_0002;
      // PRM 10.1: CR0.ET (bit 4) is set at reset when an 80387 is present.
      cr0 <= I486_ENHANCED && rst_n ? ({1'b0, cr0[30:29], 29'b0} | CR0_FIXED_BITS) :
             I486_PROFILE ? (I486_CR0_RESET | CR0_FIXED_BITS)
                          : {27'b0, cp_present_i, 4'b0};
      cr2 <= 32'b0; cr3 <= 32'b0; dr6 <= 32'hFFFF_0FF0; dr7 <= 32'h0000_0400;
      for (lk = 0; lk < 4; lk = lk + 1) dr[lk] <= 32'b0;
      tr6 <= 32'b0; tr7 <= 32'b0;
      gdt_base <= 32'b0; gdt_limit <= 16'hFFFF;
      idt_base <= 32'b0; idt_limit <= 16'h03FF;
      ldt_sel <= 16'b0; ldt_base <= 32'b0; ldt_limit <= 32'hFFFF; ldt_attr <= 17'h00082;
      tr_sel <= 16'b0; tr_base <= 32'b0; tr_limit <= 32'hFFFF; tr_attr <= 17'h0008B;
      cpl <= 2'd0;
      state <= S_BOUND;
      ret_state <= S_FETCH; d_ret_state <= S_FETCH;
      step <= 5'd0; ret_step <= 6'd0; istep <= 6'd0; sgstep <= 6'd0; dstep <= 6'd0;
      fstep <= 6'd0; d_ret_step <= 6'd0; sg_ret_step <= 5'd0; io_ret_step <= 5'd0; xstep <= 3'd0;
      fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0; ipf_lin <= 32'b0; ipf_err <= 16'b0;
      mem_addr <= 32'b0; mem_size <= 3'd1; mem_we <= 1'b0; mem_wdata <= 32'b0;
      mem_io <= 1'b0; mem_fetch <= 1'b0; mem_rmw <= 1'b0; mem_sys <= 1'b0; mdata <= 32'b0;
      mem_inta <= 1'b0; mem_special <= 1'b0;
      mem_split <= 1'b0; mem_part <= 1'b0; mem_pa0 <= 32'b0; mem_pa1 <= 32'b0; mem_n0 <= 3'd0;
      mdata_lo <= 32'b0;
      x_lin <= 32'b0; x_pa <= 32'b0; x_second <= 1'b0; w_pde <= 32'b0; w_pte <= 32'b0;
      x_cache_ctl <= '0; part0_cache_ctl <= '0; part1_cache_ctl <= '0;
      desc_read <= 1'b0;
      wstep <= WALK_PDE; w_req <= 1'b0; w_we <= 1'b0; w_addr <= 32'b0; w_wdata <= 32'b0;
      invalidate_all_tlb();
      chk_seg <= 3'd0; chk_off <= 32'b0;
      mul_a <= 32'b0; mul_b <= 32'b0; mul_sgn <= 1'b0; mul_sz <= 2'd0;
      t0 <= 32'b0; t1 <= 32'b0; t2 <= 32'b0; tsp <= 32'b0; tbp <= 32'b0;
      int_vec <= 8'b0; int_eip <= 32'b0; int_err <= 16'b0; int_has_err <= 1'b0; int_kind <= K_EXC;
      fault_vec <= 8'b0; fault_err <= 16'b0; ext_flag <= 1'b0; dlv_active <= 1'b0; dlv_class <= 2'd0;
      nmi_q <= 1'b0; nmi_pend <= 1'b0; nmi_block <= 1'b0; shadow <= 1'b0;
      db_b <= 4'b0; db_hit <= 1'b0; db_bs <= 1'b0; db_bt <= 1'b0; shadow_ss <= 1'b0;
      count <= 5'b0;
      d_sel <= 16'b0; sg_sel <= 16'b0; dlo <= 32'b0; dhi <= 32'b0; d_addr <= 32'b0; sg_reg <= 3'd0;
      g_lo <= 32'b0; g_hi <= 32'b0; n_eip <= 32'b0; n_esp <= 32'b0; f_esp0 <= 32'b0;
      n_cs <= 16'b0; n_ss <= 16'b0; n_dpl <= 2'd0; n_inner <= 1'b0; f_o32 <= 1'b0; f_call <= 1'b0; f_iret <= 1'b0;
      from_vm <= 1'b0; cs_daddr <= 32'b0; ss_daddr <= 32'b0; cs_touch <= 1'b0; ss_touch <= 1'b0;
      t_sel <= 16'b0; t_kind <= 2'd0; t_eip <= 32'b0; nt_base <= 32'b0; nt_limit <= 32'b0;
      nt_daddr <= 32'b0; nt_attr <= 17'b0; tstep <= 6'd0; sg_ts <= 1'b0; sg_task <= 1'b0;
      f_count <= 5'd0; io_port <= 16'b0; io_len <= 3'd0;
      div_signed <= 1'b0; div_neg_q <= 1'b0; div_neg_r <= 1'b0;
      div_dividend <= 64'b0; div_divisor <= 32'b1;
      o32 <= 1'b0; a32 <= 1'b0; lock <= 1'b0; is_mem <= 1'b0; rep <= 2'd0; too_long <= 1'b0;
      rg <= 3'd0; rm <= 3'd0; seg <= 3'd3;
      base_valid <= 1'b0; base_reg <= 3'd0;
      opx <= 9'd0; modrm_q <= 8'd0; imm1 <= 32'b0; imm2 <= 16'b0; ea <= 32'b0;
      next_eip <= 32'b0;
    end else if (load_i) begin
      case (load_idx_i)
        5'd0: cr0 <= load_data_i;
        5'd1: cr3 <= load_data_i;
        5'd2: gpr[0] <= load_data_i;
        5'd3: gpr[3] <= load_data_i;
        5'd4: gpr[1] <= load_data_i;
        5'd5: gpr[2] <= load_data_i;
        5'd6: gpr[6] <= load_data_i;
        5'd7: gpr[7] <= load_data_i;
        5'd8: gpr[5] <= load_data_i;
        5'd9: gpr[4] <= load_data_i;
        5'd10: begin sel[1] <= load_data_i[15:0]; sbase[1] <= {12'b0, load_data_i[15:0], 4'b0}; end
        5'd11: begin sel[3] <= load_data_i[15:0]; sbase[3] <= {12'b0, load_data_i[15:0], 4'b0}; end
        5'd12: begin sel[0] <= load_data_i[15:0]; sbase[0] <= {12'b0, load_data_i[15:0], 4'b0}; end
        5'd13: begin sel[4] <= load_data_i[15:0]; sbase[4] <= {12'b0, load_data_i[15:0], 4'b0}; end
        5'd14: begin sel[5] <= load_data_i[15:0]; sbase[5] <= {12'b0, load_data_i[15:0], 4'b0}; end
        5'd15: begin sel[2] <= load_data_i[15:0]; sbase[2] <= {12'b0, load_data_i[15:0], 4'b0}; end
        5'd16: eip <= load_data_i;
        5'd17: eflags <= load_data_i;
        5'd18: dr6 <= load_data_i;
        5'd19: dr7 <= load_data_i;
        default: ;
      endcase
      state <= S_FETCH;
      fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
    end else if (dbg_load_i) begin
      case (dbg_idx_i)
        6'd0, 6'd1, 6'd2, 6'd3, 6'd4, 6'd5, 6'd6, 6'd7: gpr[dbg_idx_i[2:0]] <= dbg_data_i;
        6'd8: eip <= dbg_data_i;
        6'd9: eflags <= dbg_data_i;
        6'd10, 6'd11, 6'd12, 6'd13, 6'd14, 6'd15: begin
          sel[3'(dbg_idx_i - 6'd10)] <= dbg_data_i[15:0];
          if (dbg_idx_i == 6'd11) cpl <= dbg_data_i[1:0];
        end
        6'd16, 6'd17, 6'd18, 6'd19, 6'd20, 6'd21: sbase[3'(dbg_idx_i - 6'd16)] <= dbg_data_i;
        6'd22, 6'd23, 6'd24, 6'd25, 6'd26, 6'd27: slimit[3'(dbg_idx_i - 6'd22)] <= dbg_data_i;
        6'd28, 6'd29, 6'd30, 6'd31, 6'd32, 6'd33: sattr[3'(dbg_idx_i - 6'd28)] <= dbg_data_i[16:0];
        6'd34: begin cr0 <= dbg_data_i; invalidate_all_tlb(); end
        6'd35: cr2 <= dbg_data_i;
        6'd36: begin cr3 <= dbg_data_i; invalidate_all_tlb(); end
        6'd37: gdt_base <= dbg_data_i;
        6'd38: gdt_limit <= dbg_data_i[15:0];
        6'd39: idt_base <= dbg_data_i;
        6'd40: idt_limit <= dbg_data_i[15:0];
        6'd41: ldt_sel <= dbg_data_i[15:0];
        6'd42: ldt_base <= dbg_data_i;
        6'd43: ldt_limit <= dbg_data_i;
        6'd44: tr_sel <= dbg_data_i[15:0];
        6'd45: tr_base <= dbg_data_i;
        6'd46: tr_limit <= dbg_data_i;
        6'd47: tr_attr <= dbg_data_i[16:0];
        6'd48: dr6 <= dbg_data_i;
        6'd49: dr7 <= dbg_data_i;
        6'd50, 6'd51, 6'd52, 6'd53: dr[2'(dbg_idx_i - 6'd50)] <= dbg_data_i;
        6'd55: shadow <= dbg_data_i[0];
        6'd56: cpl <= dbg_data_i[1:0];
        default: ;
      endcase
      state <= S_FETCH;
      fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
      dlv_active <= 1'b0;
    end else begin
      case (state)
        // ------------------------------------------------- instruction boundary
        // Interrupts are recognised here, after the instruction (or the event
        // delivery) that preceded it. MOV SS, POP SS and STI that sets IF
        // inhibit INTR and NMI for one instruction (230985-001 section 9.8.3).
        S_BOUND: begin
          dlv_active <= 1'b0;
          ext_flag <= 1'b0;
          shadow <= 1'b0;
          shadow_ss <= 1'b0;
          from_halt <= 1'b0;
          io_seen <= 1'b0;
          // Code breakpoints for the instruction about to start (faults,
          // suppressed by RF), with the traps left by the previous one.
          xc = {27'b0, dbg_match(sbase[1] + eip, 3'd1, 2'b00, 2'b00)};
          if (eflags[16]) xc = 32'b0;
          // AMD 19751C section 4.10.3 priorities: FLUSH#, SRESET, SMI#, then
          // the debug events and interrupts of the base core, then STPCLK#.
          if (I486_ENHANCED && flush_pend) begin
            // The first acknowledge carries the cache write-back request.
            flush_pend <= 1'b0;
            shadow <= shadow; shadow_ss <= shadow_ss; from_halt <= from_halt;
            io_seen <= io_seen;
            mem_addr <= 32'd7; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
            mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
            mem_wdata <= 32'b0; ret_state <= S_FLUSH_ACK; ret_step <= 6'd0; state <= S_MEM;
          end else if (I486_ENHANCED && sreset_pend) begin
            sreset_pend <= 1'b0;
            soft_reset <= 1'b1;
          // ASSUMPTION: Am5x86 spec A5. SMI# and STPCLK# respect the STI and
          // MOV SS shadow.
          end else if (I486_ENHANCED && smi_pend && !in_smm && !shadow) begin
            smi_pend <= 1'b0;
            smiact <= 1'b1;
            from_halt <= from_halt; io_seen <= io_seen;
            smm_slot <= 7'd0;
            step <= 5'd0;
            state <= S_SMI;
          end else if (!shadow_ss && (db_hit || db_bs || db_bt || xc[4])) begin
            dr6 <= (dr6 & 32'hFFFF_6FF0) | {16'b0, db_bt, db_bs, 10'b0, db_b | xc[3:0]};
            dr7[13] <= 1'b0;
            db_b <= 4'b0; db_hit <= 1'b0; db_bs <= 1'b0; db_bt <= 1'b0;
            int_vec <= 8'd1; int_eip <= eip; int_kind <= K_EXC; int_has_err <= 1'b0;
            int_err <= 16'b0; ext_flag <= 1'b1; dlv_active <= 1'b1; dlv_class <= 2'd0;
            tsp <= gpr[4];
            state <= S_INT; istep <= 6'd0;
          end else if (nmi_pend && !nmi_block && !shadow) begin
            if (!shadow_ss) begin db_b <= 4'b0; db_hit <= 1'b0; end
            nmi_pend <= 1'b0;
            nmi_block <= 1'b1;
            int_vec <= 8'd2; int_eip <= eip; int_kind <= K_NMI; int_has_err <= 1'b0;
            int_err <= 16'b0; ext_flag <= 1'b1; dlv_active <= 1'b1; dlv_class <= 2'd0;
            state <= S_INT; istep <= 6'd0;
          end else if (intr_i && eflags[intel_80386_pkg::FLAG_IF] && !shadow) begin
            if (!shadow_ss) begin db_b <= 4'b0; db_hit <= 1'b0; end
            // Interrupt acknowledge: the vector is read in an INTA cycle.
            int_eip <= eip; int_kind <= K_EXT; int_has_err <= 1'b0;
            int_err <= 16'b0; ext_flag <= 1'b1; dlv_active <= 1'b1; dlv_class <= 2'd0;
            mem_addr <= 32'b0; mem_size <= 3'd1; mem_we <= 1'b0; mem_io <= 1'b1;
            mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_inta <= 1'b1;
            ret_state <= S_INT; ret_step <= 6'd50; state <= S_MEM;
          end else if (I486_ENHANCED && enhanced_i.stpclk && !shadow) begin
            // Stop Grant special cycle: byte enable 2 at address 10h.
            from_halt <= from_halt;
            mem_addr <= 32'h12; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
            mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
            mem_wdata <= 32'b0; ret_state <= S_STOP_GRANT; ret_step <= 6'd0; state <= S_MEM;
          end else if (I486_ENHANCED && from_halt) begin
            // The waking interrupt was withdrawn, or FLUSH#/STPCLK# has been
            // served: return to the halt state.
            state <= S_HALT;
          end else begin
            if (!shadow_ss) begin db_b <= 4'b0; db_hit <= 1'b0; end
            // TF at the start of an instruction schedules a single-step
            // trap after it (PRM 12.3.1.4).
            if (eflags[intel_80386_pkg::FLAG_TF]) db_bs <= 1'b1;
            // RF suppresses instruction breakpoints for one instruction
            // (PRM 12.3.1.1); it is cleared as that instruction's fetch
            // begins.
            eflags[16] <= 1'b0;
            boundary_o <= 1'b1;
            state <= S_FETCH;
          end
        end

        // ------------------------------------------------------------ fetch
        // Bytes beyond the CS limit are marked in ibad and bytes whose page
        // translation faults in ipf; either raises its fault only if the
        // instruction uses the byte.
        S_FETCH: begin
          if (fpos != 5'd0 && (fpos >= dc_length || fpos == 5'd16)) begin
            state <= S_DECODE;
          end else if (fetch_off > slimit[1] || fetch_off < eip) begin
            ibad[fpos[3:0]] <= 1'b1;
            fpos <= fpos + 5'd1;
          end else begin
            mem_addr <= lin_fetch; mem_size <= 3'd1; mem_we <= 1'b0; mem_io <= 1'b0;
            mem_fetch <= 1'b1; mem_rmw <= 1'b0; mem_sys <= 1'b0;
            ret_state <= S_FETCH; ret_step <= 6'd0;
            state <= S_XLATE; xstep <= 3'd0;
          end
        end

        S_CHK: begin
          if (seg_bad(chk_seg, chk_off, mem_size, mem_we || mem_rmw)) begin
            if (chk_seg == 3'd6) `C_FAULTE(12, {sel[6][15:2], 2'b00})
            else if (chk_seg == 3'd2) `C_FAULT(12)
            else `C_FAULT(13)
          end else begin
            mem_addr <= sbase[chk_seg] + chk_off;
            // Data breakpoints: RW = 11 matches reads and writes, 01 writes
            // (read-modify-write operands count as writes). The trap is
            // taken at the next instruction boundary.
            xc = {27'b0, dbg_match(sbase[chk_seg] + chk_off, mem_size, 2'b11,
                                   (mem_we || mem_rmw) ? 2'b01 : 2'b11)};
            db_b <= db_b | xc[3:0];
            if (xc[4]) db_hit <= 1'b1;
            // Pushes onto a new inner-level stack are supervisor accesses.
            if (chk_seg == 3'd6) mem_sys <= 1'b1;
            state <= S_XLATE;
            xstep <= 3'd0;
          end
        end

        // ------------------------------------------------- page translation
        // Translates mem_addr (and, for an access that crosses a page, the
        // first byte of the second page). 230985-001 chapter 5.2.
        S_XLATE: begin
          if (!pg) begin
            mem_split <= 1'b0; mem_part <= 1'b0;
            if (x_unaligned) `C_FAULT(17)
            else state <= S_MEM;
          end else case (xstep)
            3'd0: begin
              x_lin <= mem_addr;
              x_second <= 1'b0;
              mem_split <= ({1'b0, mem_addr[11:0]} + {10'b0, mem_size}) > 13'h1000;
              mem_n0 <= 3'(13'h1000 - {1'b0, mem_addr[11:0]});
              xstep <= 3'd1;
            end
            3'd1: begin
              if (tlb_hit) begin
                xstep <= 3'd2;
                x_pa <= {tlb_ppn[tlb_idx], x_lin[11:0]};
                x_cache_ctl <= tlb_cache_ctl[tlb_idx];
                touch_tlb(tlb_idx);
              end else begin
                state <= S_WALK; wstep <= WALK_PDE;
              end
            end
            default: begin
              if (!x_second) begin
                mem_pa0 <= x_pa;
                part0_cache_ctl <= x_cache_ctl;
                if (mem_split) begin
                  x_second <= 1'b1;
                  x_lin <= {x_lin[31:12] + 20'd1, 12'b0};
                  xstep <= 3'd1;
                end else begin
                  mem_part <= 1'b1;
                  if (x_unaligned) `C_FAULT(17)
                  else state <= S_MEM;
                end
              end else begin
                mem_pa1 <= x_pa;
                part1_cache_ctl <= x_cache_ctl;
                mem_part <= 1'b0;
                if (x_unaligned) `C_FAULT(17)
                else state <= S_MEM;
              end
            end
          endcase
        end

        // Intel 240440-002 §4.5.5, 231732-005 §3.5.1. Acquire LOCK before
        // rereading an entry whose A/D bits need updating. Use the value
        // obtained under LOCK for the update and the resulting translation.
        S_WALK: begin
          if (w_req) begin
            if (ack_i) begin
              w_req <= 1'b0;
              case (wstep)
                WALK_PDE, WALK_PDE_REREAD: w_pde <= rdata_i;
                WALK_PTE, WALK_PTE_REREAD: w_pte <= rdata_i;
                default: ;
              endcase
              wstep <= walk_step_t'(wstep + 4'd1);
            end
          end else case (wstep)
            WALK_PDE, WALK_PDE_REREAD: begin
              w_addr <= {cr3[31:12], x_lin[31:22], 2'b00};
              w_we <= 1'b0; w_req <= 1'b1;
            end
            WALK_PTE: begin
              if (!w_pde[0]) `C_PAGE_FAULT(1'b0)
              else if (I486_PROFILE && !w_pde[5]) wstep <= WALK_PDE_REREAD;
              else begin
                w_addr <= {w_pde[31:12], x_lin[21:12], 2'b00};
                w_we <= 1'b0; w_req <= 1'b1;
              end
            end
            WALK_CHECK: begin
              if (pte_fault) `C_PAGE_FAULT(w_pte[0])
              // The 386 sets A in the PDE only once the PTE is known to be good.
              else if (!w_pde[5]) wstep <= WALK_PDE_REREAD;
              else wstep <= pte_needs_update ? WALK_PTE_REREAD : WALK_FILL;
            end
            WALK_PDE_UPDATE: begin
              if (!w_pde[0]) `C_PAGE_FAULT(1'b0)
              else if (w_pde[5]) wstep <= WALK_PTE;
              else begin
                w_wdata <= w_pde | 32'h20;
                w_pde[5] <= 1'b1;
                w_we <= 1'b1; w_req <= 1'b1;
              end
            end
            WALK_PDE_DONE: begin w_we <= 1'b0; wstep <= WALK_PTE; end
            WALK_PTE_REREAD: begin
              w_addr <= {w_pde[31:12], x_lin[21:12], 2'b00};
              w_we <= 1'b0; w_req <= 1'b1;
            end
            WALK_PTE_UPDATE: begin
              if (pte_fault) `C_PAGE_FAULT(w_pte[0])
              else if (pte_needs_update) begin
                w_addr <= {w_pde[31:12], x_lin[21:12], 2'b00}; w_we <= 1'b1;
                w_wdata <= w_pte | 32'h20 | (x_write && !x_unaligned ? 32'h40 : 32'h0); w_req <= 1'b1;
              end else wstep <= WALK_FILL;
            end
            WALK_PTE_DONE: begin w_we <= 1'b0; wstep <= WALK_FILL; end
            default: begin
              tlb_v[tlb_fill_idx] <= 1'b1;
              tlb_tag[tlb_fill_idx] <= x_tag;
              tlb_ppn[tlb_fill_idx] <= w_pte[31:12];
              tlb_u[tlb_fill_idx] <= walked_access[1];
              tlb_w[tlb_fill_idx] <= walked_access[0];
              tlb_d[tlb_fill_idx] <= w_pte[6] || (x_write && !x_unaligned);
              tlb_cache_ctl[tlb_fill_idx] <= w_pte[4:3];
              touch_tlb(tlb_fill_idx);
              x_cache_ctl <= w_pte[4:3];
              x_pa <= {w_pte[31:12], x_lin[11:0]};
              state <= S_XLATE;
              xstep <= 3'd2;
            end
          endcase
        end

        S_MEM: begin
          if (ack_i) begin
            if (I486_ENHANCED && mem_io && !mem_inta && !mem_special && !mem_addr[31]) begin
              io_seen <= 1'b1; io_read <= !mem_we; io_seen_port <= mem_addr[15:0];
              io_esi <= gpr[6]; io_edi <= gpr[7]; io_ecx <= gpr[1];
            end
            desc_read <= desc_upd && !desc_read;
            if (desc_upd && !desc_read) begin
              if (rdata_i[4] != mem_wdata[4]) mem_wdata[7:0] <= rdata_i[7:0];
              else if (rdata_i[4]) mem_wdata[7:0] <= rdata_i[7:0] | 8'h01;
              else mem_wdata[7:0] <= {rdata_i[7:2], mem_wdata[1], rdata_i[0]};
            end else if (mem_split && !mem_part) begin
              mdata_lo <= rdata_i;
              mem_part <= 1'b1;
            end else begin
              if (mem_fetch) begin
                ibuf[8*fpos[3:0] +: 8] <= rdata_i[7:0];
                fpos <= fpos + 5'd1;
                mem_fetch <= 1'b0;
              end else begin
                xv = mem_split ? ((rdata_i << (8 * mem_n0)) |
                                  (mdata_lo & ~(32'hFFFF_FFFF << (8 * mem_n0)))) : rdata_i;
                mdata <= xv & intel_80386_pkg::size_mask(mem_size == 3'd1 ? 2'd0 :
                                                         mem_size == 3'd2 ? 2'd1 : 2'd2);
              end
              mem_split <= 1'b0; mem_part <= 1'b0; mem_inta <= 1'b0; mem_special <= 1'b0;
              state <= ret_state;
              case (ret_state)
                S_INT: istep <= ret_step;
                S_SEG: sgstep <= ret_step;
                S_DESC: dstep <= ret_step;
                S_FAR: fstep <= ret_step;
                S_TASK: tstep <= ret_step;
                S_IOCHK: step <= ret_step[4:0];
                default: step <= ret_step[4:0];
              endcase
            end
          end
        end

        // ----------------------------------------------------------- decode
        S_DECODE: begin
          eip_prev <= eip;
          o32 <= dc_o32; a32 <= dc_a32; lock <= dc_lock; rep <= dc_rep;
          rg <= dc_reg; rm <= dc_rm;
          is_mem <= dc_has_modrm && dc_mod != 2'b11;
          base_valid <= dc_base_valid;
          base_reg <= dc_base;
          seg <= dc_seg_override ? dc_seg : (dc_default_ss ? 3'd2 : 3'd3);
          opx <= {dc_two_byte, dc_opcode};
          modrm_q <= {dc_mod, dc_reg, dc_rm};
          imm1 <= dc_imm1; imm2 <= dc_imm2;
          ea <= decode_ea();
          next_eip <= eip + {27'b0, dc_length};
          tsp <= gpr[4];
          step <= 5'd0;
          // An instruction longer than 15 bytes raises #GP(0), except that an
          // invalid LOCK prefix raises #UD first (pinned captures 67 66 69,
          // 67 66 81 /7, 67 66 C7 with 16- and 17-byte LOCK forms).
          too_long <= dc_too_long || dc_length > 5'd15;
          need = (dc_too_long || dc_length > 5'd15) ? 16'hFFFF : ((16'd1 << dc_length) - 16'd1);
          fb = 5'd16;
          for (lk = 15; lk >= 0; lk = lk - 1) if (need[lk] && (ibad[lk] || ipf[lk])) fb = 5'(lk);
          if (fb != 5'd16 && ipf[fb[3:0]] && !ibad[fb[3:0]]) begin
            cr2 <= ipf_lin;
            `C_FAULTE(14, ipf_err)
          end
          else if (!dc_lock && (dc_too_long || dc_length > 5'd15)) `C_FAULT(13)
          else if (fb != 5'd16) `C_FAULT(13)
          else state <= S_EXEC;
        end

        S_DIV: begin
          if (div_done) begin
            state <= S_EXEC;
            step <= 5'd2;
          end
        end

        // ----------------------------------------------- fault arbitration
        // Applies the double-fault rule of 230985-001 section 9.8.8: a
        // contributory exception during the delivery of a contributory one,
        // or a contributory or page fault during a page-fault delivery,
        // becomes #DF(0); any exception during #DF delivery shuts down.
        S_FAULT: begin
          io_seen <= 1'b0;
          // A fault while a task switch loads segments ends that sequence.
          sg_ts <= 1'b0; sg_task <= 1'b0;
          if (dlv_active && dlv_class == 2'd3) begin
            // Shutdown special cycle (byte address 0, datasheet 231630
            // table 5-2), then the shutdown state.
            mem_addr <= 32'd0; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
            mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
            mem_wdata <= 32'b0; ret_state <= S_SHUTDOWN; ret_step <= 6'd0; state <= S_MEM;
          end else begin
            if (dlv_active && ((dlv_class == 2'd1 && exc_class(fault_vec) == 2'd1) ||
                               (dlv_class == 2'd2 && exc_class(fault_vec) != 2'd0))) begin
              int_vec <= 8'd8; int_err <= 16'b0; int_has_err <= 1'b1; dlv_class <= 2'd3;
            end else begin
              int_vec <= fault_vec;
              int_err <= (fault_vec == 8'd14 || fault_vec == 8'd17) ? fault_err : {fault_err[15:1], fault_err[0] | ext_flag};
              int_has_err <= exc_has_err(fault_vec);
              dlv_class <= exc_class(fault_vec);
            end
            // Faults return to the faulting instruction with RF set in the
            // pushed EFLAGS image (230985-001 section 12.3.1.1).
            if (fault_vec == 8'd0 || (fault_vec >= 8'd5 && fault_vec <= 8'd7) ||
                (fault_vec >= 8'd10 && fault_vec <= 8'd14) || fault_vec == 8'd16 || fault_vec == 8'd17)
              eflags[16] <= 1'b1;
            int_eip <= eip;
            int_kind <= K_EXC;
            ext_flag <= 1'b1;
            dlv_active <= 1'b1;
            state <= S_INT;
            istep <= 6'd0;
            tsp <= gpr[4];
            fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
          end
        end

`include "intel_80386_core_pm.svh"

        S_HALT: begin
          if ((nmi_pend && !nmi_block) || (intr_i && eflags[intel_80386_pkg::FLAG_IF]) ||
              async_event) begin
            from_halt <= I486_ENHANCED;
            state <= S_BOUND;
          end
        end
        // HRM 3.1.8: processor remains in shutdown until NMI or RESET.
        S_SHUTDOWN: begin
          if (nmi_pend && !nmi_block) begin
            db_hit <= 1'b0; db_bs <= 1'b0; db_bt <= 1'b0;
            state <= S_BOUND;
          end else if (I486_ENHANCED && sreset_pend) begin
            state <= S_BOUND;
          end
        end

        // ---------------------------------------------- enhanced 486 events
        S_FLUSH_ACK: begin
          // Second flush acknowledge; the cache is invalidated behind it.
          if (step == 5'd0) begin
            mem_addr <= 32'd5; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
            mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
            mem_wdata <= 32'b0; ret_state <= S_FLUSH_ACK; ret_step <= 6'd1; state <= S_MEM;
          end else `C_RESUME_HALT
        end
        S_STOP_GRANT: begin
          stop_grant <= 1'b1;
          if (sreset_pend || (stop_grant && !enhanced_i.stpclk)) begin
            stop_grant <= 1'b0;
            if (sreset_pend) state <= S_BOUND;
            else `C_RESUME_HALT
          end
        end
        // SMI entry (AMD 19751C section 7.4): store the state image downward
        // from SMBASE + FFFCh, then start the handler.
        S_SMI: begin
          if (step == 5'd0) begin
            `C_MEM(smbase + {20'h0000F, smm_offset}, 3'd4, 1'b1, smm_image, 1'b0, 5'd1)
          end else if (smm_slot != 7'd70) begin
            smm_slot <= smm_slot + 7'd1;
            step <= 5'd0;
          end else begin
            for (lk = 0; lk < 6; lk = lk + 1) begin
              sel[lk] <= 16'b0; sbase[lk] <= 32'b0; slimit[lk] <= 32'hFFFF_FFFF;
              sattr[lk] <= 17'h10093;
            end
            sel[1] <= 16'h3000;
            sbase[1] <= smbase;
            eip <= 32'h0000_8000;
            eflags <= 32'h0000_0002;
            cr0 <= cr0 & ~32'h8000_000D;
            dr7 <= 32'h0000_0400;
            cpl <= 2'd0;
            db_b <= 4'b0; db_hit <= 1'b0; db_bs <= 1'b0; db_bt <= 1'b0;
            nmi_block <= 1'b1;
            in_smm <= 1'b1;
            from_halt <= 1'b0;
            io_seen <= 1'b0;
            invalidate_all_tlb();
            fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
            state <= S_BOUND;
          end
        end
        // RSM: read the image back. The checks of section 7.4 come before
        // CR0, CPL and EIP are committed.
        S_RSM: begin
          if (step == 5'd0) begin
            `C_MEM(smbase + {20'h0000F, smm_offset}, 3'd4, 1'b0, 32'b0, 1'b0, 5'd1)
          end else if (step == 5'd1) begin
            case (smm_offset)
              12'hFFC: rsm_cr0 <= mdata;
              12'hFF8: cr3 <= mdata;
              12'hFF4: eflags <= (mdata & 32'h0027_7FD5) | 32'h2;
              12'hFF0: n_eip <= mdata;
              12'hFEC: gpr[7] <= mdata;
              12'hFE8: gpr[6] <= mdata;
              12'hFE4: gpr[5] <= mdata;
              12'hFE0: gpr[4] <= mdata;
              12'hFDC: gpr[3] <= mdata;
              12'hFD8: gpr[2] <= mdata;
              12'hFD4: gpr[1] <= mdata;
              12'hFD0: gpr[0] <= mdata;
              12'hFCC: dr6 <= mdata;
              12'hFC8: dr7 <= mdata | 32'h400;
              12'hFC4: tr_sel <= mdata[15:0];
              12'hFC0: ldt_sel <= mdata[15:0];
              12'hFBC: sel[5] <= mdata[15:0];
              12'hFB8: sel[4] <= mdata[15:0];
              12'hFB4: sel[3] <= mdata[15:0];
              12'hFB0: sel[2] <= mdata[15:0];
              12'hFAC: sel[1] <= mdata[15:0];
              12'hFA8: sel[0] <= mdata[15:0];
              12'hFA4: tr_attr <= rsm_attr(mdata);
              12'hFA0: tr_base <= mdata;
              12'hF9C: tr_limit <= mdata;
              12'hF94: idt_base <= mdata;
              12'hF90: idt_limit <= mdata[15:0];
              12'hF88: gdt_base <= mdata;
              12'hF84: gdt_limit <= mdata[15:0];
              12'hF80: ldt_attr <= rsm_attr(mdata);
              12'hF7C: ldt_base <= mdata;
              12'hF78: ldt_limit <= mdata;
              12'hF74: sattr[5] <= rsm_attr(mdata);
              12'hF70: sbase[5] <= mdata;
              12'hF6C: slimit[5] <= mdata;
              12'hF68: sattr[4] <= rsm_attr(mdata);
              12'hF64: sbase[4] <= mdata;
              12'hF60: slimit[4] <= mdata;
              12'hF5C: sattr[3] <= rsm_attr(mdata);
              12'hF58: sbase[3] <= mdata;
              12'hF54: slimit[3] <= mdata;
              12'hF50: sattr[2] <= rsm_attr(mdata);
              12'hF4C: sbase[2] <= mdata;
              12'hF48: slimit[2] <= mdata;
              12'hF44: sattr[1] <= rsm_attr(mdata);
              12'hF40: sbase[1] <= mdata;
              12'hF3C: slimit[1] <= mdata;
              12'hF38: sattr[0] <= rsm_attr(mdata);
              12'hF34: sbase[0] <= mdata;
              12'hF30: slimit[0] <= mdata;
              12'hF2C: rsm_edi <= mdata;
              12'hF28: rsm_private <= mdata;
              12'hF10: rsm_eip_prev <= mdata;
              12'hF0C: rsm_esi <= mdata;
              12'hF08: rsm_ecx <= mdata;
              12'hF00: rsm_restart <= mdata;
              12'hEF8: rsm_smbase <= mdata;
              12'hEF4: cr2 <= mdata;
              12'hEF0: dr[0] <= mdata;
              12'hEEC: dr[1] <= mdata;
              12'hEE8: dr[2] <= mdata;
              12'hEE4: dr[3] <= mdata;
              default: ;
            endcase
            if (smm_slot == 7'd70) step <= 5'd2;
            else begin smm_slot <= smm_slot + 7'd1; step <= 5'd0; end
          end else begin
            in_smm <= 1'b0;
            smiact <= 1'b0;
            invalidate_all_tlb();
            fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
            if (rsm_smbase[14:0] != 15'b0 || (rsm_cr0[31] && !rsm_cr0[0]) ||
                (rsm_cr0[29] && !rsm_cr0[30])) begin
              mem_addr <= 32'd0; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
              mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
              mem_wdata <= 32'b0; ret_state <= S_SHUTDOWN; ret_step <= 6'd0; state <= S_MEM;
              nmi_block <= 1'b0;
            end else begin
              smbase <= rsm_smbase;
              cr0 <= (rsm_cr0 & 32'hE005_002F) | CR0_FIXED_BITS;
              cpl <= rsm_private[1:0];
              nmi_block <= rsm_private[2];
              {db_b, db_hit, db_bs, db_bt} <= rsm_private[10:4];
              // Section 7.7.3: HALT restart executes the HLT again. Section
              // 7.7.4: I/O restart undoes the last string iteration.
              if (rsm_restart[7:0] == 8'hFF) begin
                eip <= rsm_eip_prev;
                gpr[6] <= rsm_esi; gpr[7] <= rsm_edi; gpr[1] <= rsm_ecx;
              end else eip <= rsm_restart[16] ? rsm_eip_prev : n_eip;
              retire_o <= 1'b1;
              state <= S_BOUND;
            end
          end
        end

        // ---------------------------------------------------------- execute
        S_EXEC: begin
          if (lock && !lockable()) `C_UD
          else if (too_long) `C_FAULT(13)
          else begin
          casez (opx)
            // ALU r/m,reg / reg,r/m / acc,imm (00-3F, low three bits 0..5)
            9'b0_00???0??, 9'b0_00???10?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin
                if (opx[2] == 1'b0 && is_mem && !opx[1] && opx[5:3] != 3'd7) `C_DMEMW(seg, ea, `C_SIZE(sz), 5'd1)
                else if (opx[2] == 1'b0 && is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b0, 32'b0, 5'd1)
                else step <= 5'd1;
              end else if (step == 5'd1) begin
                if (opx[2]) begin lhs = getr(3'd0, sz); rhs = imm1; end
                else if (opx[1]) begin lhs = getr(rg, sz); rhs = rm_value(sz); end
                else begin lhs = rm_value(sz); rhs = getr(rg, sz); end
                alu_out = intel_80386_pkg::alu({1'b0, opx[5:3]}, sz, lhs, rhs,
                                               eflags[intel_80386_pkg::FLAG_CF]);
                res = alu_out[31:0]; fl = alu_out[63:32];
                t0 <= res;
                if (opx[5:3] == 3'd7) begin
                  eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, fl);
                  `C_DONE(next_eip)
                end else if (opx[2] || opx[1] || !is_mem) begin
                  if (opx[2]) `C_SETR(3'd0, sz, res)
                  else if (opx[1]) `C_SETR(rg, sz, res)
                  else `SET_RM(sz, res)
                  eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, fl);
                  `C_DONE(next_eip)
                end else begin
                  t1 <= fl;
                  `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, res, 5'd2)
                end
              end else begin
                eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, t1);
                `C_DONE(next_eip)
              end
            end

            // Group 1: ALU r/m, imm (80, 81, 82, 83)
            9'b0_100000??: begin
              sz = opx[0] ? osz : 2'd0;
              rhs = (opx[1:0] == 2'b11) ? intel_80386_pkg::sign_extend(imm1, 2'd0) : imm1;
              if (step == 5'd0) begin
                if (is_mem && rg != 3'd7) `C_DMEMW(seg, ea, `C_SIZE(sz), 5'd1)
                else if (is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b0, 32'b0, 5'd1)
                else step <= 5'd1;
              end else if (step == 5'd1) begin
                alu_out = intel_80386_pkg::alu({1'b0, rg}, sz, rm_value(sz), rhs,
                                               eflags[intel_80386_pkg::FLAG_CF]);
                if (rg == 3'd7) begin
                  eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                  `C_DONE(next_eip)
                end else if (!is_mem) begin
                  `SET_RM(sz, alu_out[31:0])
                  eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                  `C_DONE(next_eip)
                end else begin
                  t1 <= alu_out[63:32];
                  `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, alu_out[31:0], 5'd2)
                end
              end else begin
                eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, t1);
                `C_DONE(next_eip)
              end
            end

            // INC/DEC r16/r32 (40-4F)
            9'b0_0100????: begin
              alu_out = intel_80386_pkg::alu(opx[3] ? intel_80386_pkg::ALU_DEC : intel_80386_pkg::ALU_INC,
                                             osz, gpr[opx[2:0]], 32'b0, eflags[intel_80386_pkg::FLAG_CF]);
              `C_SETR(opx[2:0], osz, alu_out[31:0])
              eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
              `C_DONE(next_eip)
            end

            // PUSH r (50-57): PUSH SP stores the value before the decrement.
            9'b0_01010???: begin
              if (step == 5'd0) `C_PUSH(getr(opx[2:0], osz), nbytes, 5'd1)
              else begin gpr[4] <= tsp; `C_DONE(next_eip) end
            end

            // POP r (58-5F)
            9'b0_01011???: begin
              if (step == 5'd0) `C_POP(nbytes, 5'd1)
              else begin
                gpr[4] <= tsp;
                `C_SETR(opx[2:0], osz, mdata)
                `C_DONE(next_eip)
              end
            end

            // PUSH ES/CS/SS/DS (06 0E 16 1E), PUSH FS/GS (0F A0, 0F A8)
            // ASSUMPTION: A4. A 32-bit push decrements ESP by 4 and writes only
            // the 16-bit selector, leaving the upper word of the slot
            // unchanged (as the Bochs trace oracle and later Intel processors).
            9'b0_000??110, 9'b1_10100000, 9'b1_10101000: begin
              if (step == 5'd0) begin
                xs = opx[8] ? (opx[3] ? 3'd5 : 3'd4) : {1'b0, opx[4:3]};
                `C_DMEM(3'd2, stack_off(stack_merge(tsp - 32'(nbytes))), 3'd2, 1'b1, {16'b0, sel[xs]}, 5'd1)
                tsp <= stack_merge(tsp - 32'(nbytes));
              end else begin gpr[4] <= tsp; `C_DONE(next_eip) end
            end

            // POP ES/SS/DS (07 17 1F), POP FS/GS (0F A1, 0F A9)
            9'b0_000??111, 9'b1_10100001, 9'b1_10101001: begin
              xs = opx[8] ? (opx[3] ? 3'd5 : 3'd4) : {1'b0, opx[4:3]};
              // A 32-bit POP Sreg reads only the selector word and releases
              // four bytes (pinned captures 66 07/17/1F, 66 0F A1/A9).
              if (!opx[8] && opx[4:3] == 2'd1) `C_UD
              else if (step == 5'd0) begin
                `C_DMEM(3'd2, stack_off(tsp), 3'd2, 1'b0, 32'b0, 5'd1)
                tsp <= stack_merge(tsp + 32'(nbytes));
              end
              else if (step == 5'd1 && pm) `C_SEGLD(xs, mdata[15:0], 2)
              else begin
                gpr[4] <= tsp;
                if (!pm) `C_LOADSEG(xs, mdata[15:0])
                if (xs == 3'd2) begin shadow <= 1'b1; shadow_ss <= 1'b1; end
                `C_DONE(next_eip)
              end
            end

            // PUSHA (60): AX CX DX BX original-SP BP SI DI. The 386 writes the
            // frame from its lowest address up (DI first); a stack fault
            // part-way leaves the lower slots written (pinned capture 66 60).
            9'b0_01100000: begin
              if (step == 5'd0) begin
                t0 <= gpr[4];
                tsp <= stack_merge(gpr[4] - {26'b0, nbytes, 3'b000});
                step <= 5'd1;
              end else if (step <= 5'd8) begin
                xs = 3'd7 - (step[2:0] - 3'd1);
                xv = (xs == 3'd4) ? t0 : gpr[xs];
                `C_DMEM(3'd2, stack_off(stack_merge(tsp + ({27'b0, step - 5'd1} << (o32 ? 2 : 1)))), nbytes, 1'b1,
                        xv & intel_80386_pkg::size_mask(osz), step + 5'd1)
              end else begin gpr[4] <= tsp; `C_DONE(next_eip) end
            end

            // POPA (61): DI SI BP (skip) BX DX CX AX. Each register is written
            // as it is popped, so a stack fault part-way leaves the earlier
            // registers loaded (pinned capture 61 #681); ESP commits at the end.
            // With a 16-bit stack, POPAD loads ESP[31:16] from the skipped
            // ESP image (pinned capture 66 61).
            9'b0_01100001: begin
              if (step >= 5'd2 && step <= 5'd9) begin
                xs = 3'd7 - (step[2:0] - 3'd2);
                if (xs != 3'd4) `C_SETR(xs, osz, mdata)
                else t0 <= mdata;
              end
              if (step == 5'd0) step <= 5'd1;
              else if (step <= 5'd8) `C_POP(nbytes, step + 5'd1)
              else begin
                gpr[4] <= (o32 && !sattr[2][14]) ? {t0[31:16], tsp[15:0]} : tsp;
                `C_DONE(next_eip)
              end
            end

            // BOUND r, m (62)
            9'b0_01100010: begin
              if (!is_mem) `C_UD
              else if (step == 5'd0) `C_DMEM(seg, ea, nbytes, 1'b0, 32'b0, 5'd1)
              else if (step == 5'd1) begin
                t0 <= mdata;
                `C_DMEM(seg, addr_mask(ea + 32'(nbytes)), nbytes, 1'b0, 32'b0, 5'd2)
              end else begin
                xa = intel_80386_pkg::sign_extend(getr(rg, osz), osz);
                xb = intel_80386_pkg::sign_extend(t0, osz);
                xc = intel_80386_pkg::sign_extend(mdata, osz);
                if ($signed(xa) < $signed(xb) || $signed(xa) > $signed(xc)) `C_FAULT(5)
                else `C_DONE(next_eip)
              end
            end

            // PUSH imm (68), PUSH imm8 (6A)
            9'b0_01101000, 9'b0_01101010: begin
              if (step == 5'd0)
                `C_PUSH((opx[1] ? intel_80386_pkg::sign_extend(imm1, 2'd0) : imm1) &
                        intel_80386_pkg::size_mask(osz), nbytes, 5'd1)
              else begin gpr[4] <= tsp; `C_DONE(next_eip) end
            end

            // IMUL r, r/m, imm (69, 6B); IMUL r, r/m (0F AF)
            9'b0_01101001, 9'b0_01101011, 9'b1_10101111: begin
              if (step == 5'd0) begin `RD_RM(nbytes) end
              else if (step == 5'd1) begin
                mul_a <= rm_value(osz);
                mul_b <= opx[8] ? getr(rg, osz) : opx[1] ? intel_80386_pkg::sign_extend(imm1, 2'd0) : imm1;
                mul_sgn <= 1'b1;
                mul_sz <= osz;
                step <= 5'd2;
              end else begin
                product = mul_p;
                xv = product[31:0] & intel_80386_pkg::size_mask(osz);
                fl = intel_80386_pkg::result_flags(xv, osz);
                fl[intel_80386_pkg::FLAG_CF] = {{32{intel_80386_pkg::sign_bit(xv, osz)}},
                                                intel_80386_pkg::sign_extend(xv, osz)} != product;
                fl[intel_80386_pkg::FLAG_OF] = fl[intel_80386_pkg::FLAG_CF];
                `C_SETR(rg, osz, xv)
                eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, fl);
                `C_DONE(next_eip)
              end
            end

            // Jcc rel8 (70-7F), Jcc rel16/32 (0F 80-8F)
            9'b0_0111????, 9'b1_1000????: begin
              xv = opx[8] ? (o32 ? imm1 : intel_80386_pkg::sign_extend(imm1, 2'd1))
                          : intel_80386_pkg::sign_extend(imm1, 2'd0);
              if (intel_80386_pkg::condition(opx[3:0], eflags)) `C_JUMP(ip_mask(next_eip + xv))
              else `C_DONE(next_eip)
            end

            // TEST r/m, r (84, 85)
            9'b0_1000010?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin `RD_RM(`C_SIZE(sz)) end
              else begin
                alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_AND, sz, rm_value(sz), getr(rg, sz), 1'b0);
                eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                `C_DONE(next_eip)
              end
            end

            // XCHG r/m, r (86, 87)
            9'b0_1000011?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin `RD_RMW(`C_SIZE(sz)) end
              else if (step == 5'd1) begin
                t0 <= rm_value(sz);
                if (is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, getr(rg, sz), 5'd2)
                else begin `SET_RM(sz, getr(rg, sz)) step <= 5'd2; end
              end else begin
                `C_SETR(rg, sz, t0)
                `C_DONE(next_eip)
              end
            end

            // MOV r/m, r (88, 89)
            9'b0_1000100?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin
                if (is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, getr(rg, sz), 5'd1)
                else begin `SET_RM(sz, getr(rg, sz)) `C_DONE(next_eip) end
              end else `C_DONE(next_eip)
            end

            // MOV r, r/m (8A, 8B)
            9'b0_1000101?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin `RD_RM(`C_SIZE(sz)) end
              else begin `C_SETR(rg, sz, rm_value(sz)) `C_DONE(next_eip) end
            end

            // MOV r/m, Sreg (8C)
            9'b0_10001100: begin
              if (rg > 3'd5) `C_UD
              else if (step == 5'd0) begin
                if (is_mem) `C_DMEM(seg, ea, 3'd2, 1'b1, {16'b0, sel[rg]}, 5'd1)
                else begin
                  // ASSUMPTION: A7. A 32-bit register destination receives the
                  // zero-extended selector.
                  `SET_RM(osz, {16'b0, sel[rg]})
                  `C_DONE(next_eip)
                end
              end else `C_DONE(next_eip)
            end

            // LEA (8D)
            9'b0_10001101: begin
              if (!is_mem) `C_UD
              else begin `C_SETR(rg, osz, ea) `C_DONE(next_eip) end
            end

            // MOV Sreg, r/m16 (8E): MOV CS is invalid on the 386.
            9'b0_10001110: begin
              if (rg == 3'd1 || rg > 3'd5) `C_UD
              else if (step == 5'd0) begin `RD_RM(3'd2) end
              else if (step == 5'd1 && pm) `C_SEGLD(rg, rm_value(2'd1), 2)
              else begin
                if (!pm) `C_LOADSEG(rg, rm_value(2'd1))
                if (rg == 3'd2) begin shadow <= 1'b1; shadow_ss <= 1'b1; end
                `C_DONE(next_eip)
              end
            end

            // POP r/m (8F /0): an ESP base addresses with the incremented ESP.
            9'b0_10001111: begin
              if (rg != 3'd0) `C_UD
              else if (step == 5'd0) `C_POP(nbytes, 5'd1)
              else if (step == 5'd1) begin
                if (is_mem) begin
                  xv = (a32 && base_valid && base_reg == 3'd4) ? addr_mask(ea + 32'(nbytes)) : ea;
                  `C_DMEM(seg, xv, nbytes, 1'b1, mdata, 5'd2)
                end else begin
                  gpr[4] <= tsp;
                  `SET_RM(osz, mdata)
                  `C_DONE(next_eip)
                end
              end else begin gpr[4] <= tsp; `C_DONE(next_eip) end
            end

            // XCHG eAX, r (90-97)
            9'b0_10010???: begin
              if (step == 5'd0) begin
                t0 <= getr(opx[2:0], osz);
                `C_SETR(opx[2:0], osz, getr(3'd0, osz))
                step <= 5'd1;
              end else begin `C_SETR(3'd0, osz, t0) `C_DONE(next_eip) end
            end

            // CBW/CWDE (98), CWD/CDQ (99)
            9'b0_10011000: begin
              `C_SETR(3'd0, osz, intel_80386_pkg::sign_extend(gpr[0], o32 ? 2'd1 : 2'd0))
              `C_DONE(next_eip)
            end
            9'b0_10011001: begin
              `C_SETR(3'd2, osz, {32{intel_80386_pkg::sign_bit(gpr[0], osz)}})
              `C_DONE(next_eip)
            end

            // CALL ptr16:16/32 (9A)
            9'b0_10011010: begin
              if (step == 5'd0 && pm) begin
                n_cs <= imm2; n_eip <= o32 ? imm1 : {16'b0, imm1[15:0]}; f_o32 <= o32;
                f_call <= 1'b1; f_iret <= 1'b0; n_inner <= 1'b0; state <= S_FAR; fstep <= 6'd0;
              end
              else if (step == 5'd0) `C_PUSH({16'b0, sel[1]}, nbytes, 5'd1)
              else if (step == 5'd1) `C_PUSH(next_eip & intel_80386_pkg::size_mask(osz), nbytes, 5'd2)
              else begin
                xv = o32 ? imm1 : {16'b0, imm1[15:0]};
                if (xv > slimit[1]) `C_FAULT(13)
                else begin
                  gpr[4] <= tsp;
                  `C_LOADSEG(3'd1, imm2)
                  `C_DONE(xv)
                end
              end
            end

            // WAIT (9B): #NM when MP and TS are both set; with a
            // coprocessor fitted, waits while BUSY# is low (interruptible by
            // enabled INTR or unmasked NMI, ASSUMPTION A23), then ERROR# low
            // raises #MF (16).
            9'b0_10011011: begin
              if (cr0[1] && cr0[3]) `C_FAULT(7)
              else if (!cp_present_i) `C_DONE(next_eip)
              else if (!cp_busy_n_i || (I486_PROFILE && !cr0[5] && !cp_error_n_i)) begin
                if ((nmi_pend && !nmi_block) || (intr_i && eflags[intel_80386_pkg::FLAG_IF]) || async_event) begin
                  fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
                  state <= S_BOUND;
                end else step <= 5'd0;
              end else if (!cp_error_n_i) `C_FAULT(16)
              else `C_DONE(next_eip)
            end

            // PUSHF (9C): the image has VM and RF clear.
            9'b0_10011100: begin
              if (step == 5'd0 && vm && iopl != 2'd3) `C_FAULT(13)
              else if (step == 5'd0) `C_PUSH(o32 ? (eflags & (I486_ENHANCED ? 32'h0024_7FD7 : I486_PROFILE ? 32'h0004_7FD7 : 32'h0000_7FD7)) : {16'b0, eflags[15:0]}, nbytes, 5'd1)
              else begin gpr[4] <= tsp; `C_DONE(next_eip) end
            end

            // POPF (9D)
            9'b0_10011101: begin
              if (step == 5'd0 && vm && iopl != 2'd3) `C_FAULT(13)
              else if (step == 5'd0) `C_POP(nbytes, 5'd1)
              else begin
                gpr[4] <= tsp;
                eflags <= pe ? popf_flags(mdata, o32) : popped_flags(mdata, o32);
                `C_DONE(next_eip)
              end
            end

            // SAHF (9E), LAHF (9F)
            9'b0_10011110: begin
              eflags <= {eflags[31:8], (gpr[0][15:8] & 8'hD5) | 8'h02};
              `C_DONE(next_eip)
            end
            9'b0_10011111: begin
              gpr[0] <= {gpr[0][31:16], eflags[7:0], gpr[0][7:0]};
              `C_DONE(next_eip)
            end

            // MOV AL/eAX, moffs (A0, A1); MOV moffs, AL/eAX (A2, A3)
            9'b0_101000??: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin
                if (opx[1]) `C_DMEM(seg, addr_mask(imm1), `C_SIZE(sz), 1'b1, getr(3'd0, sz), 5'd1)
                else `C_DMEM(seg, addr_mask(imm1), `C_SIZE(sz), 1'b0, 32'b0, 5'd1)
              end else begin
                if (!opx[1]) `C_SETR(3'd0, sz, mdata)
                `C_DONE(next_eip)
              end
            end

            // TEST AL/eAX, imm (A8, A9)
            9'b0_1010100?: begin
              sz = opx[0] ? osz : 2'd0;
              alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_AND, sz, gpr[0], imm1, 1'b0);
              eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
              `C_DONE(next_eip)
            end

            // String instructions: MOVS CMPS STOS LODS SCAS INS OUTS
            9'b0_1010010?, 9'b0_1010011?, 9'b0_1010101?, 9'b0_1010110?, 9'b0_1010111?,
            9'b0_0110110?, 9'b0_0110111?: begin
              sz = opx[0] ? osz : 2'd0;
              xsi = a32 ? gpr[6] : {16'b0, gpr[6][15:0]};
              xdi = a32 ? gpr[7] : {16'b0, gpr[7][15:0]};
              xcnt = a32 ? gpr[1] : {16'b0, gpr[1][15:0]};
              xdelta = {29'b0, `C_SIZE(sz)};
              if (eflags[intel_80386_pkg::FLAG_DF]) xdelta = 32'd0 - xdelta;
              if (step == 5'd0 && (opx[7:1] == 7'b0110110 || opx[7:1] == 7'b0110111) &&
                  pe && (vm || cpl > iopl) && !(rep != 2'd0 && xcnt == 32'b0)) begin
                io_port <= gpr[2][15:0]; io_len <= `C_SIZE(sz);
                io_ret_step <= 5'd3; state <= S_IOCHK; step <= 5'd0;
              end else if (step == 5'd0 || step == 5'd3) begin
                if (rep != 2'd0 && xcnt == 32'b0) `C_DONE(next_eip)
                else case (opx[7:0])
                  8'hAA, 8'hAB: `C_DMEM(3'd0, xdi, `C_SIZE(sz), 1'b1, getr(3'd0, sz), 5'd2)
                  8'hAE, 8'hAF: `C_DMEM(3'd0, xdi, `C_SIZE(sz), 1'b0, 32'b0, 5'd2)
                  8'hAC, 8'hAD: `C_DMEM(seg, xsi, `C_SIZE(sz), 1'b0, 32'b0, 5'd2)
                  8'h6C, 8'h6D: `C_MEM({16'b0, gpr[2][15:0]}, `C_SIZE(sz), 1'b0, 32'b0, 1'b1, 5'd1)
                  default: `C_DMEM(seg, xsi, `C_SIZE(sz), 1'b0, 32'b0, 5'd1)
                endcase
              end else if (step == 5'd1) begin
                t0 <= mdata;
                case (opx[7:0])
                  8'hA6, 8'hA7: `C_DMEM(3'd0, xdi, `C_SIZE(sz), 1'b0, 32'b0, 5'd2)
                  8'h6E, 8'h6F: `C_MEM({16'b0, gpr[2][15:0]}, `C_SIZE(sz), 1'b1, mdata, 1'b1, 5'd2)
                  default: `C_DMEM(3'd0, xdi, `C_SIZE(sz), 1'b1, mdata, 5'd2)
                endcase
              end else begin
                fl = eflags;
                xcont = 1'b1;
                case (opx[7:0])
                  8'hA6, 8'hA7: begin
                    alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_SUB, sz, t0, mdata, 1'b0);
                    fl = fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                    xcont = (rep == 2'd3) ? fl[intel_80386_pkg::FLAG_ZF] : !fl[intel_80386_pkg::FLAG_ZF];
                  end
                  8'hAE, 8'hAF: begin
                    alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_SUB, sz, gpr[0], mdata, 1'b0);
                    fl = fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                    xcont = (rep == 2'd3) ? fl[intel_80386_pkg::FLAG_ZF] : !fl[intel_80386_pkg::FLAG_ZF];
                  end
                  8'hAC, 8'hAD: `C_SETR(3'd0, sz, mdata)
                  default: ;
                endcase
                eflags <= fl;
                if (uses_si(opx[7:0])) gpr[6] <= a32 ? xsi + xdelta : {gpr[6][31:16], 16'(xsi + xdelta)};
                if (uses_di(opx[7:0])) gpr[7] <= a32 ? xdi + xdelta : {gpr[7][31:16], 16'(xdi + xdelta)};
                if (rep != 2'd0) begin
                  gpr[1] <= a32 ? xcnt - 32'd1 : {gpr[1][31:16], 16'(xcnt - 32'd1)};
                  if (xcont && (xcnt - 32'd1) != 32'b0 &&
                      (a32 || (xcnt[15:0] - 16'd1) != 16'b0)) begin
                    // Interrupted between iterations: restart the
                    // instruction. Interrupts and data-breakpoint traps set
                    // RF in the EFLAGS image so an instruction breakpoint on
                    // the REP does not retrigger (PRM 12.3.1.1); a pending
                    // single-step trap (db_bs) alone does not.
                    if (rep_stop_i || (intr_i && eflags[intel_80386_pkg::FLAG_IF]) ||
                        (nmi_pend && !nmi_block) || async_event || db_hit || db_bs) begin
                      if (rep_stop_i || (intr_i && eflags[intel_80386_pkg::FLAG_IF]) ||
                          (nmi_pend && !nmi_block) || async_event || db_hit)
                        eflags[16] <= 1'b1;
                      `C_DONE(eip)
                    end
                    else step <= 5'd0;
                  end
                  else `C_DONE(next_eip)
                end else `C_DONE(next_eip)
              end
            end

            // MOV r8, imm8 (B0-B7); MOV r, imm (B8-BF)
            9'b0_10110???: begin `C_SETR(opx[2:0], 2'd0, imm1) `C_DONE(next_eip) end
            9'b0_10111???: begin `C_SETR(opx[2:0], osz, imm1) `C_DONE(next_eip) end

            // Shift group 2 (C0, C1, D0-D3)
            9'b0_1100000?, 9'b0_110100??: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin `RD_RMW(`C_SIZE(sz)) end
              else if (step == 5'd1) begin
                xcount = opx[4] ? (opx[1] ? gpr[1][7:0] : 8'd1) : imm1[7:0];
                sh_out = intel_80386_pkg::shift(rg, sz, rm_value(sz), xcount, eflags);
                t1 <= (eflags & ~sh_out[95:64]) | (sh_out[63:32] & sh_out[95:64]);
                if (is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, sh_out[31:0], 5'd2)
                else begin
                  `SET_RM(sz, sh_out[31:0])
                  eflags <= (eflags & ~sh_out[95:64]) | (sh_out[63:32] & sh_out[95:64]);
                  `C_DONE(next_eip)
                end
              end else begin eflags <= t1; `C_DONE(next_eip) end
            end

            // RET near (C2 imm16, C3)
            9'b0_1100001?: begin
              if (step == 5'd0) `C_POP(nbytes, 5'd1)
              else begin
                xv = o32 ? mdata : {16'b0, mdata[15:0]};
                if (xv > slimit[1]) `C_FAULT(13)
                else begin
                  gpr[4] <= stack_merge(tsp + (opx[0] ? 32'b0 : {16'b0, imm1[15:0]}));
                  `C_DONE(xv)
                end
              end
            end

            // LES (C4), LDS (C5), LSS (0F B2), LFS (0F B4), LGS (0F B5)
            9'b0_1100010?, 9'b1_10110010, 9'b1_1011010?: begin
              xs = opx[8] ? (opx[2] ? (opx[0] ? 3'd5 : 3'd4) : 3'd2) : (opx[0] ? 3'd3 : 3'd0);
              if (!is_mem) `C_UD
              else if (step == 5'd0) `C_DMEM(seg, ea, nbytes, 1'b0, 32'b0, 5'd1)
              else if (step == 5'd1) begin
                t0 <= mdata;
                `C_DMEM(seg, addr_mask(ea + 32'(nbytes)), 3'd2, 1'b0, 32'b0, 5'd2)
              end else if (step == 5'd2 && pm) `C_SEGLD(xs, mdata[15:0], 3)
              else begin
                `C_SETR(rg, osz, t0)
                if (!pm) `C_LOADSEG(xs, mdata[15:0])
                `C_DONE(next_eip)
              end
            end

            // MOV r/m, imm (C6 /0, C7 /0)
            9'b0_1100011?: begin
              sz = opx[0] ? osz : 2'd0;
              if (rg != 3'd0) `C_UD
              else if (step == 5'd0) begin
                if (is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, imm1, 5'd1)
                else begin `SET_RM(sz, imm1) `C_DONE(next_eip) end
              end else `C_DONE(next_eip)
            end

            // ENTER imm16, imm8 (C8)
            9'b0_11001000: begin
              if (step == 5'd0) begin
                count <= imm2[4:0];
                tbp <= gpr[5];
                `C_PUSH(getr(3'd5, osz), nbytes, 5'd1)
              end else if (step == 5'd1) begin
                t0 <= tsp;
                if (count == 5'd0) step <= 5'd4;
                else if (count == 5'd1) step <= 5'd3;
                else step <= 5'd2;
              end else if (step == 5'd2) begin
                xv = stack_merge_bp(tbp - 32'(nbytes));
                tbp <= xv;
                count <= count - 5'd1;
                `C_DMEM(3'd2, stack_off(xv), nbytes, 1'b0, 32'b0, 5'd5)
              end else if (step == 5'd5) begin
                `C_PUSH(mdata, nbytes, ((count == 5'd1) ? 6'd3 : 6'd2))
              end else if (step == 5'd3) begin
                `C_PUSH(t0 & intel_80386_pkg::size_mask(osz), nbytes, 5'd4)
              end else begin
                `C_SETR(3'd5, osz, t0)
                gpr[4] <= stack_merge(tsp - {16'b0, imm1[15:0]});
                `C_DONE(next_eip)
              end
            end

            // LEAVE (C9)
            9'b0_11001001: begin
              if (step == 5'd0) begin tsp <= stack_merge(gpr[5]); step <= 5'd1; end
              else if (step == 5'd1) `C_POP(nbytes, 5'd2)
              else begin
                `C_SETR(3'd5, osz, mdata)
                gpr[4] <= tsp;
                `C_DONE(next_eip)
              end
            end

            // RETF (CA imm16, CB)
            9'b0_1100101?: begin
              if (step == 5'd0) `C_POP(nbytes, 5'd1)
              else if (step == 5'd1) begin t0 <= mdata; `C_POP(nbytes, 5'd2) end
              else if (pm) begin
                n_cs <= mdata[15:0]; n_eip <= o32 ? t0 : {16'b0, t0[15:0]}; f_o32 <= o32;
                f_call <= 1'b0; f_iret <= 1'b0; state <= S_FAR; fstep <= 6'd10;
              end else begin
                xv = o32 ? t0 : {16'b0, t0[15:0]};
                if (xv > slimit[1]) `C_FAULT(13)
                else begin
                  gpr[4] <= stack_merge(tsp + (opx[0] ? 32'b0 : {16'b0, imm1[15:0]}));
                  `C_LOADSEG(3'd1, mdata[15:0])
                  `C_DONE(xv)
                end
              end
            end

            // INT3 (CC), INT imm8 (CD), INTO (CE), ICEBP (F1)
            9'b0_11001100: `C_TRAP(3)
            9'b0_11001101: begin
              if (vm && iopl != 2'd3) `C_FAULT(13)
              else `C_TRAP(imm1[7:0])
            end
            9'b0_11001110: begin
              if (eflags[intel_80386_pkg::FLAG_OF]) `C_TRAP(4)
              else `C_DONE(next_eip)
            end
            9'b0_11110001: `C_TRAP(1)

            // IRET (CF)
            9'b0_11001111: begin
              if (step == 5'd0 && vm && iopl != 2'd3) `C_FAULT(13)
              // IRET with NT set returns to the task in the back link.
              else if (step == 5'd0 && pm && eflags[14]) begin
                t_kind <= 2'd2; t_eip <= next_eip; state <= S_TASK; tstep <= 6'd0;
              end
              else if (step == 5'd0) `C_POP(nbytes, 5'd1)
              else if (step == 5'd1) begin t0 <= mdata; `C_POP(nbytes, 5'd2) end
              else if (step == 5'd2) begin t1 <= mdata; `C_POP(nbytes, 5'd3) end
              else if (pm) begin
                t2 <= mdata;
                n_cs <= t1[15:0]; n_eip <= o32 ? t0 : {16'b0, t0[15:0]}; f_o32 <= o32;
                f_call <= 1'b0; f_iret <= 1'b1; state <= S_FAR;
                fstep <= (o32 && mdata[17] && cpl == 2'd0) ? 6'd20 : 6'd10;
              end else begin
                xv = o32 ? t0 : {16'b0, t0[15:0]};
                if (xv > slimit[1]) `C_FAULT(13)
                else begin
                  gpr[4] <= tsp;
                  `C_LOADSEG(3'd1, t1[15:0])
                  eflags <= vm ? popf_flags(mdata, o32) : popped_flags(mdata, o32);
                  nmi_block <= 1'b0;
                  `C_DONE(xv)
                end
              end
            end

            // AAM (D4), AAD (D5)
            9'b0_11010100: begin
              if (imm1[7:0] == 8'b0) begin
                // AAM 0 as measured (spec 3.3, D2): SF/ZF/PF from AL >> 1,
                // OF/AF/CF cleared, then #DE.
                xv = {25'b0, gpr[0][7:1]};
                fl = intel_80386_pkg::result_flags(xv, 2'd0);
                eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, fl);
                `C_FAULT(0)
              end else if (step == 5'd0) begin
                div_dividend <= {56'b0, gpr[0][7:0]};
                div_divisor <= {24'b0, imm1[7:0]};
                div_start <= 1'b1;
                state <= S_DIV;
              end else begin
                xv = {24'b0, div_remainder[7:0]};
                gpr[0] <= {gpr[0][31:16], div_quotient[7:0], xv[7:0]};
                fl = intel_80386_pkg::result_flags(xv, 2'd0);
                eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, fl);
                `C_DONE(next_eip)
              end
            end
            9'b0_11010101: begin
              xv = {24'b0, 8'(gpr[0][15:8] * imm1[7:0])};
              alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_ADD, 2'd0, {24'b0, gpr[0][7:0]}, xv, 1'b0);
              gpr[0] <= {gpr[0][31:16], 8'b0, alu_out[7:0]};
              eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
              `C_DONE(next_eip)
            end

            // SALC (D6, undocumented): AL = CF ? FFh : 00h
            9'b0_11010110: begin
              gpr[0] <= {gpr[0][31:8], {8{eflags[intel_80386_pkg::FLAG_CF]}}};
              `C_DONE(next_eip)
            end

            // XLAT (D7)
            9'b0_11010111: begin
              if (step == 5'd0)
                `C_DMEM(seg, addr_mask(gpr[3] + {24'b0, gpr[0][7:0]}), 3'd1, 1'b0, 32'b0, 5'd1)
              else begin gpr[0] <= {gpr[0][31:8], mdata[7:0]}; `C_DONE(next_eip) end
            end

            // ESC (D8-DF). EM or TS raises #NM. With a coprocessor fitted
            // the 386 waits while BUSY# is low; ERROR# low then raises
            // #MF (16) except for the control forms. The operand's first and
            // last bytes are probed for segment and page faults (with write
            // checks for stores), so a fault is taken before the 80387
            // starts. The opcode word goes to 800000F8h; operands move one
            // doubleword at a time through 800000FCh as PEREQ requests:
            // memory read then I/O write for loads, I/O read then memory
            // write for stores. FNSTSW AX reads the status port. The 386
            // then records the pointers (A19).
            // ASSUMPTION: A8. A 386 without a coprocessor completes ESC
            // without an operand transfer. With EM and TS clear, the
            // early 486SX accepts FPU detection forms with an all-ones
            // status/control word. Other unmodeled SX escapes take #NM.
            9'b0_11011???: begin
              xb = {25'b0, esc_len(opx[2:0], modrm_q, o32)};
              case (step)
                5'd0: begin
                  if (cr0[2] || cr0[3]) `C_FAULT(7)
                  else if (cp_present_i) step <= 5'd6;
                  else if (!I486_PROFILE || (opx[2:0] == 3'd3 && modrm_q == 8'he3))
                    `C_DONE(next_eip)
                  else if (opx[2:0] == 3'd7 && modrm_q == 8'he0) begin
                    gpr[0][15:0] <= 16'hffff;
                    `C_DONE(next_eip)
                  end else if (is_mem && (opx[2:0] == 3'd1 || opx[2:0] == 3'd5) &&
                               modrm_q[5:3] == 3'd7)
                    `C_DMEM(seg, ea, 3'd2, 1'b1, 32'h0000_ffff, 5'd2)
                  else `C_FAULT(7)
                end
                5'd2: `C_DONE(next_eip)
                5'd6: begin
                  if (!cp_busy_n_i || (I486_PROFILE && !esc_ctl && !cr0[5] && !cp_error_n_i)) begin
                    if ((nmi_pend && !nmi_block) || (intr_i && eflags[intel_80386_pkg::FLAG_IF]) || async_event) begin
                      fpos <= 5'd0; ibuf <= '0; ibad <= '0; ipf <= '0;
                      state <= S_BOUND;
                    end else step <= 5'd6;
                  end else if (!esc_ctl && !cp_error_n_i) `C_FAULT(16)
                  else if (is_mem && xb != 32'b0)
                    `C_DMEMX(seg, ea, 3'd1, 1'b0, 32'b0, 5'd1, esc_store(opx[2:0], modrm_q))
                  else step <= 5'd7;
                end
                5'd1: `C_DMEMX(seg, addr_mask(ea + xb - 32'd1), 3'd1, 1'b0, 32'b0, 5'd7,
                               esc_store(opx[2:0], modrm_q))
                5'd7: begin
                  esc_i <= 7'd0; esc_busy <= 1'b0;
                  if (opx[2:0] == 3'd7 && modrm_q == 8'hE0)
                    `C_MEM(32'h800000F8, 3'd2, 1'b0, 32'b0, 1'b1, 5'd8)
                  else
                    `C_MEM(32'h800000F8, 3'd4, 1'b1, {14'b0, pm, o32, 5'b11011, opx[2:0], modrm_q},
                           1'b1, 5'd9)
                end
                5'd8: begin
                  gpr[0] <= {gpr[0][31:16], mdata[15:0]};
                  `C_DONE(next_eip)
                end
                5'd9: begin
                  if (!is_mem || xb == 32'b0) step <= 5'd12;
                  else step <= esc_store(opx[2:0], modrm_q) ? 5'd10 : 5'd11;
                end
                // The coprocessor has accepted the opcode, so the instruction
                // must finish: a store may already have popped the stack, and
                // BUSY# stays low until the operand is taken. Interrupts wait.
                // A store blocked by an unmasked exception has no operand:
                // BUSY# goes inactive without PEREQ and memory is unchanged.
                5'd10: if (cp_pereq_i) `C_MEM(32'h800000FC, 3'd4, 1'b0, 32'b0, 1'b1, 5'd15)
                       else if (esc_busy && cp_busy_n_i) step <= 5'd12;
                5'd15: `C_DMEM(seg, addr_mask(ea + {25'b0, esc_i}), esc_csz, 1'b1, esc_sdata, 5'd14)
                5'd11: if (cp_pereq_i) `C_DMEM(seg, addr_mask(ea + {25'b0, esc_i}), esc_csz, 1'b0, 32'b0, 5'd13)
                5'd13: begin
                  for (int k = 0; k < 4; k++)
                    if (esc_env && 7'(esc_i + 7'(k)) >= 7'(fp_base) && 7'(esc_i + 7'(k)) < 7'(fp_base) + 7'(fp_n))
                      fp_ld[8 * (esc_i + 7'(k) - 7'(fp_base)) +: 8] <= mdata[8 * k +: 8];
                  `C_MEM(32'h800000FC, 3'd4, 1'b1, mdata, 1'b1, 5'd14)
                end
                5'd14: begin
                  if (esc_i + 7'(esc_csz) >= xb[6:0]) step <= 5'd12;
                  else begin
                    esc_i <= esc_i + 7'd4;
                    step <= esc_store(opx[2:0], modrm_q) ? 5'd10 : 5'd11;
                  end
                end
                default: begin
                  // Pointer bookkeeping (A19).
                  if ((opx[2:0] == 3'd3 && modrm_q == 8'hE3) ||
                      (esc_mem && opx[2:0] == 3'd5 && modrm_q[5:3] == 3'd6)) begin
                    fp_ip <= 32'b0; fp_dp <= 32'b0; fp_cs <= 16'b0; fp_ds <= 16'b0; fp_op <= 11'b0;
                  end else if (esc_env && !modrm_q[4]) begin
                    case ({o32, pm})
                      2'b00: begin
                        fp_ip <= {12'b0, fp_ld[31:28], fp_ld[15:0]}; fp_op <= fp_ld[26:16];
                        fp_dp <= {12'b0, fp_ld[63:60], fp_ld[47:32]};
                      end
                      2'b01: begin
                        fp_ip <= {16'b0, fp_ld[15:0]}; fp_cs <= fp_ld[31:16];
                        fp_dp <= {16'b0, fp_ld[47:32]}; fp_ds <= fp_ld[63:48];
                      end
                      2'b10: begin
                        fp_ip <= {fp_ld[59:44], fp_ld[15:0]}; fp_op <= fp_ld[42:32];
                        fp_dp <= {fp_ld[123:108], fp_ld[79:64]};
                      end
                      default: begin
                        fp_ip <= fp_ld[31:0]; fp_cs <= fp_ld[47:32]; fp_op <= fp_ld[58:48];
                        fp_dp <= fp_ld[95:64]; fp_ds <= fp_ld[111:96];
                      end
                    endcase
                  end else if (!esc_noptr) begin
                    fp_ip <= pm ? eip : sbase[1] + eip;
                    fp_cs <= sel[1];
                    fp_op <= {opx[2:0], modrm_q};
                    if (esc_mem) begin
                      fp_dp <= pm ? ea : sbase[seg] + ea;
                      fp_ds <= sel[seg];
                    end
                  end
                  `C_DONE(next_eip)
                end
              endcase
            end

            // LOOPNE (E0), LOOPE (E1), LOOP (E2), JCXZ/JECXZ (E3)
            9'b0_111000??: begin
              xcnt = a32 ? gpr[1] : {16'b0, gpr[1][15:0]};
              xv = ip_mask(next_eip + intel_80386_pkg::sign_extend(imm1, 2'd0));
              if (opx[1:0] == 2'd3) begin
                if (xcnt == 32'b0) `C_JUMP(xv)
                else `C_DONE(next_eip)
              end else begin
                xa = addr_mask(xcnt - 32'd1);
                xcont = (xa != 32'b0) && (opx[1] ||
                        (opx[0] ? eflags[intel_80386_pkg::FLAG_ZF] : !eflags[intel_80386_pkg::FLAG_ZF]));
                if (xcont && xv > slimit[1]) `C_FAULT(13)
                else begin
                  gpr[1] <= a32 ? xa : {gpr[1][31:16], xa[15:0]};
                  `C_DONE(xcont ? xv : next_eip)
                end
              end
            end

            // IN AL/eAX, imm8 (E4, E5); IN AL/eAX, DX (EC, ED)
            9'b0_1110010?, 9'b0_1110110?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0 && pe && (vm || cpl > iopl)) begin
                io_port <= opx[3] ? gpr[2][15:0] : {8'b0, imm1[7:0]}; io_len <= `C_SIZE(sz);
                io_ret_step <= 5'd2; state <= S_IOCHK; step <= 5'd0;
              end
              else if (step == 5'd0 || step == 5'd2)
                `C_MEM(opx[3] ? {16'b0, gpr[2][15:0]} : {24'b0, imm1[7:0]}, `C_SIZE(sz), 1'b0, 32'b0, 1'b1, 5'd1)
              else begin `C_SETR(3'd0, sz, mdata) `C_DONE(next_eip) end
            end

            // OUT imm8, AL/eAX (E6, E7); OUT DX, AL/eAX (EE, EF)
            9'b0_1110011?, 9'b0_1110111?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0 && pe && (vm || cpl > iopl)) begin
                io_port <= opx[3] ? gpr[2][15:0] : {8'b0, imm1[7:0]}; io_len <= `C_SIZE(sz);
                io_ret_step <= 5'd2; state <= S_IOCHK; step <= 5'd0;
              end
              else if (step == 5'd0 || step == 5'd2)
                `C_MEM(opx[3] ? {16'b0, gpr[2][15:0]} : {24'b0, imm1[7:0]}, `C_SIZE(sz), 1'b1,
                       getr(3'd0, sz), 1'b1, 5'd1)
              else `C_DONE(next_eip)
            end

            // CALL rel16/32 (E8)
            9'b0_11101000: begin
              xv = ip_mask(next_eip + (o32 ? imm1 : intel_80386_pkg::sign_extend(imm1, 2'd1)));
              if (step == 5'd0) begin
                if (xv > slimit[1]) `C_FAULT(13)
                else `C_PUSH(next_eip & intel_80386_pkg::size_mask(osz), nbytes, 5'd1)
              end else begin gpr[4] <= tsp; `C_DONE(xv) end
            end

            // JMP rel16/32 (E9), JMP rel8 (EB)
            9'b0_11101001: `C_JUMP(ip_mask(next_eip + (o32 ? imm1 : intel_80386_pkg::sign_extend(imm1, 2'd1))))
            9'b0_11101011: `C_JUMP(ip_mask(next_eip + intel_80386_pkg::sign_extend(imm1, 2'd0)))

            // JMP ptr16:16/32 (EA)
            9'b0_11101010: begin
              xv = o32 ? imm1 : {16'b0, imm1[15:0]};
              if (pm) begin
                n_cs <= imm2; n_eip <= xv; f_o32 <= o32;
                f_call <= 1'b0; f_iret <= 1'b0; n_inner <= 1'b0; state <= S_FAR; fstep <= 6'd0;
              end
              else if (xv > slimit[1]) `C_FAULT(13)
              else begin `C_LOADSEG(3'd1, imm2) `C_DONE(xv) end
            end

            // HLT (F4)
            9'b0_11110100: if (pe && cpl != 2'd0) `C_FAULT(13) else begin
              // Halt special cycle (byte address 2), then halt.
              eip <= next_eip;
              retire_o <= 1'b1;
              mem_addr <= 32'd2; mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
              mem_fetch <= 1'b0; mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
              mem_wdata <= 32'b0; ret_state <= S_HALT; ret_step <= 6'd0; state <= S_MEM;
            end

            // CMC CLC STC CLI STI CLD STD (F5, F8-FD)
            9'b0_11110101: begin eflags[0] <= !eflags[0]; `C_DONE(next_eip) end
            9'b0_1111100?: begin eflags[0] <= opx[0]; `C_DONE(next_eip) end
            9'b0_1111101?: begin
              if (pe && (vm ? iopl != 2'd3 : cpl > iopl)) `C_FAULT(13)
              else begin
                eflags[9] <= opx[0];
                if (opx[0] && !eflags[9]) shadow <= 1'b1;
                `C_DONE(next_eip)
              end
            end
            9'b0_1111110?: begin eflags[10] <= opx[0]; `C_DONE(next_eip) end

            // Group 3 (F6, F7): TEST NOT NEG MUL IMUL DIV IDIV
            9'b0_1111011?: begin
              sz = opx[0] ? osz : 2'd0;
              if (step == 5'd0) begin
                if (rg == 3'd2 || rg == 3'd3) begin `RD_RMW(`C_SIZE(sz)) end
                else begin `RD_RM(`C_SIZE(sz)) end
              end
              else if (step == 5'd1) begin
                xa = rm_value(sz);
                case (rg)
                  3'd0, 3'd1: begin
                    alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_AND, sz, xa, imm1, 1'b0);
                    eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                    `C_DONE(next_eip)
                  end
                  3'd2, 3'd3: begin
                    if (rg == 3'd2) begin
                      xv = ~xa & intel_80386_pkg::size_mask(sz);
                      t1 <= eflags;
                    end else begin
                      alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_NEG, sz, xa, 32'b0, 1'b0);
                      xv = alu_out[31:0];
                      t1 <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                    end
                    if (is_mem) `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, xv, 5'd3)
                    else begin
                      `SET_RM(sz, xv)
                      if (rg == 3'd3) eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                      `C_DONE(next_eip)
                    end
                  end
                  3'd4, 3'd5: begin
                    mul_a <= getr(3'd0, sz);
                    mul_b <= xa;
                    mul_sgn <= (rg == 3'd5);
                    mul_sz <= sz;
                    step <= 5'd4;
                  end
                  default: begin
                    // DIV / IDIV: start the iterative divider on magnitudes.

                    case (sz)
                      2'd0: xw = {48'b0, gpr[0][15:0]};
                      2'd1: xw = {32'b0, gpr[2][15:0], gpr[0][15:0]};
                      default: xw = {gpr[2], gpr[0]};
                    endcase
                    xneg_a = (rg == 3'd7) && (sz == 2'd0 ? xw[15] : sz == 2'd1 ? xw[31] : xw[63]);
                    xneg_b = (rg == 3'd7) && intel_80386_pkg::sign_bit(xa, sz);
                    if (xa == 32'b0) `C_FAULT(0)
                    else begin
                      if (xneg_a) begin
                        case (sz)
                          2'd0: xw = {48'b0, 16'(16'd0 - xw[15:0])};
                          2'd1: xw = {32'b0, 32'(32'd0 - xw[31:0])};
                          default: xw = 64'd0 - xw;
                        endcase
                      end
                      div_dividend <= xw;
                      div_divisor <= xneg_b ? ((32'd0 - xa) & intel_80386_pkg::size_mask(sz)) : xa;
                      div_neg_q <= xneg_a ^ xneg_b;
                      div_neg_r <= xneg_a;
                      div_signed <= (rg == 3'd7);
                      div_start <= 1'b1;
                      state <= S_DIV;
                    end
                  end
                endcase
              end else if (step == 5'd4) begin
                    product = mul_p;
                    case (sz)
                      2'd0: begin
                        gpr[0] <= {gpr[0][31:16], product[15:0]};
                        xcont = (rg == 3'd4) ? (product[15:8] != 8'b0)
                                             : (product[15:0] != {{8{product[7]}}, product[7:0]});
                        xv = {24'b0, product[7:0]};
                      end
                      2'd1: begin
                        gpr[0] <= {gpr[0][31:16], product[15:0]};
                        gpr[2] <= {gpr[2][31:16], product[31:16]};
                        xcont = (rg == 3'd4) ? (product[31:16] != 16'b0)
                                             : (product[31:0] != {{16{product[15]}}, product[15:0]});
                        xv = {16'b0, product[15:0]};
                      end
                      default: begin
                        gpr[0] <= product[31:0];
                        gpr[2] <= product[63:32];
                        xcont = (rg == 3'd4) ? (product[63:32] != 32'b0)
                                             : (product != {{32{product[31]}}, product[31:0]});
                        xv = product[31:0];
                      end
                    endcase
                    fl = intel_80386_pkg::result_flags(xv, sz);
                    fl[intel_80386_pkg::FLAG_CF] = xcont;
                    fl[intel_80386_pkg::FLAG_OF] = xcont;
                    eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, fl);
                    `C_DONE(next_eip)
              end else if (step == 5'd2) begin
                // Divider finished: apply the size-specific overflow rule.
                xw = div_quotient;
                xbig = 1'b0;
                if (div_signed) begin
                  case (sz)
                    // IDIV r/m8 as measured (spec 3.3, D1): an 8-step
                    // division whose partial remainder keeps 8 bits.
                    2'd0: begin
                      {xq8, xr8} = idiv8_steps(div_dividend[15:0], div_divisor[7:0]);
                      xw = {56'b0, xq8};
                      xbig = div_dividend[15] || (div_neg_q ? (xq8 > 8'h80) : (xq8 > 8'h7F));
                    end
                    2'd1: xbig = div_neg_q ? (xw > 64'h8000) : (xw > 64'h7FFF);
                    default: xbig = div_neg_q ? (xw > 64'h8000_0000) : (xw > 64'h7FFF_FFFF);
                  endcase
                end else begin
                  case (sz)
                    2'd0: xbig = xw > 64'hFF;
                    2'd1: xbig = xw > 64'hFFFF;
                    default: xbig = xw > 64'hFFFF_FFFF;
                  endcase
                end
                xa = div_neg_q ? (32'd0 - xw[31:0]) : xw[31:0];
                xb = div_neg_r ? (32'd0 - div_remainder) : div_remainder;
                if (div_signed && sz == 2'd0) xb = div_neg_r ? (32'd0 - {24'b0, xr8}) : {24'b0, xr8};
                if (xbig) `C_FAULT(0)
                else begin
                  case (sz)
                    2'd0: gpr[0] <= {gpr[0][31:16], xb[7:0], xa[7:0]};
                    2'd1: begin
                      gpr[0] <= {gpr[0][31:16], xa[15:0]};
                      gpr[2] <= {gpr[2][31:16], xb[15:0]};
                    end
                    default: begin gpr[0] <= xa; gpr[2] <= xb; end
                  endcase
                  `C_DONE(next_eip)
                end
              end else begin
                eflags <= t1;
                `C_DONE(next_eip)
              end
            end

            // Group 4/5 (FE, FF)
            9'b0_1111111?: begin
              sz = opx[0] ? osz : 2'd0;
              if ((!opx[0] && rg > 3'd1) || rg == 3'd7 ||
                  (!is_mem && (rg == 3'd3 || rg == 3'd5))) `C_UD
              else if (step == 5'd0) begin
                if (rg == 3'd3 || rg == 3'd5) `C_DMEM(seg, ea, nbytes, 1'b0, 32'b0, 5'd1)
                else if (rg <= 3'd1) begin `RD_RMW(`C_SIZE(sz)) end
                else begin `RD_RM(`C_SIZE(sz)) end
              end else if (step == 5'd1) begin
                xa = rm_value(sz);
                case (rg)
                  3'd0, 3'd1: begin
                    alu_out = intel_80386_pkg::alu(rg[0] ? intel_80386_pkg::ALU_DEC : intel_80386_pkg::ALU_INC,
                                                   sz, xa, 32'b0, eflags[intel_80386_pkg::FLAG_CF]);
                    if (is_mem) begin
                      t1 <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                      `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, alu_out[31:0], 5'd4)
                    end else begin
                      `SET_RM(sz, alu_out[31:0])
                      eflags <= fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                      `C_DONE(next_eip)
                    end
                  end
                  3'd2: begin
                    xv = o32 ? xa : {16'b0, xa[15:0]};
                    t0 <= xv;
                    if (xv > slimit[1]) `C_FAULT(13)
                    else `C_PUSH(next_eip & intel_80386_pkg::size_mask(osz), nbytes, 5'd5)
                  end
                  3'd4: `C_JUMP(o32 ? xa : {16'b0, xa[15:0]})
                  3'd6: `C_PUSH(xa, nbytes, 5'd6)
                  default: begin
                    // CALLF / JMPF m16:16/32: read the selector next.
                    t0 <= o32 ? mdata : {16'b0, mdata[15:0]};
                    `C_DMEM(seg, addr_mask(ea + 32'(nbytes)), 3'd2, 1'b0, 32'b0, 5'd2)
                  end
                endcase
              end else if (step == 5'd2) begin
                t1 <= mdata;
                if (pm) begin
                  n_cs <= mdata[15:0]; n_eip <= t0; f_o32 <= o32;
                  f_call <= (rg == 3'd3); f_iret <= 1'b0; n_inner <= 1'b0; state <= S_FAR; fstep <= 6'd0;
                end
                else if (t0 > slimit[1]) `C_FAULT(13)
                else if (rg == 3'd5) begin `C_LOADSEG(3'd1, mdata[15:0]) `C_DONE(t0) end
                else `C_PUSH({16'b0, sel[1]}, nbytes, 5'd3)
              end else if (step == 5'd3) begin
                `C_PUSH(next_eip & intel_80386_pkg::size_mask(osz), nbytes, 5'd7)
              end else if (step == 5'd7) begin
                gpr[4] <= tsp;
                `C_LOADSEG(3'd1, t1[15:0])
                `C_DONE(t0)
              end else if (step == 5'd4) begin
                eflags <= t1;
                `C_DONE(next_eip)
              end else if (step == 5'd5) begin
                gpr[4] <= tsp;
                `C_DONE(t0)
              end else begin
                gpr[4] <= tsp;
                `C_DONE(next_eip)
              end
            end

            // 0F 01 group: SGDT SIDT LGDT LIDT SMSW LMSW
            9'b1_00000001: begin
              if (rg == 3'd7 && I486_PROFILE && is_mem) begin
                if (pe && cpl != 2'd0) `C_FAULT(13)
                else begin
                  xv = sbase[seg] + ea;
                  for (int way = 0; way < 4; way++)
                    if (tlb_tag[{2'(way), xv[14:12]}] == xv[31:15])
                      tlb_v[{2'(way), xv[14:12]}] <= 1'b0;
                  `C_DONE(next_eip)
                end
              end else if ((rg <= 3'd3 && !is_mem) || rg == 3'd5 || rg == 3'd7) `C_UD
              else if ((rg == 3'd2 || rg == 3'd3 || rg == 3'd6) && pe && cpl != 2'd0) `C_FAULT(13)
              else case (rg)
                3'd0, 3'd1: begin
                  if (step == 5'd0)
                    `C_DMEM(seg, ea, 3'd2, 1'b1, {16'b0, rg[0] ? idt_limit : gdt_limit}, 5'd1)
                  else if (step == 5'd1)
                    // ASSUMPTION: A9. A 16-bit SGDT/SIDT stores the high base
                    // byte as zero.
                    `C_DMEM(seg, addr_mask(ea + 32'd2), 3'd4, 1'b1,
                            (rg[0] ? idt_base : gdt_base) & (o32 ? 32'hFFFF_FFFF : 32'h00FF_FFFF), 5'd2)
                  else `C_DONE(next_eip)
                end
                3'd2, 3'd3: begin
                  if (step == 5'd0) `C_DMEM(seg, ea, 3'd2, 1'b0, 32'b0, 5'd1)
                  else if (step == 5'd1) begin
                    t0 <= mdata;
                    `C_DMEM(seg, addr_mask(ea + 32'd2), 3'd4, 1'b0, 32'b0, 5'd2)
                  end else begin
                    xv = o32 ? mdata : {8'b0, mdata[23:0]};
                    if (rg[0]) begin idt_limit <= t0[15:0]; idt_base <= xv; end
                    else begin gdt_limit <= t0[15:0]; gdt_base <= xv; end
                    `C_DONE(next_eip)
                  end
                end
                3'd4: begin
                  if (step == 5'd0) begin
                    if (is_mem) `C_DMEM(seg, ea, 3'd2, 1'b1, cr0, 5'd1)
                    else begin `SET_RM(osz, cr0) `C_DONE(next_eip) end
                  end else `C_DONE(next_eip)
                end
                default: begin
                  // LMSW loads PE MP EM TS; it cannot clear PE.
                  if (step == 5'd0) begin `RD_RM(3'd2) end
                  else begin
                    xv = rm_value(2'd1);
                    cr0[3:0] <= xv[3:0] | {3'b0, cr0[0]};
                    `C_DONE(next_eip)
                  end
                end
              endcase
            end

            // i486 additions from Intel 240440-002, §§5.7, 7.2.11 and 10.1.
            9'b1_0000100?: begin
              if (!I486_PROFILE) `C_UD
              else if (pe && cpl != 2'd0) `C_FAULT(13)
              else if (step == 5'd0 || (opx[0] && step == 5'd1)) begin
                // Byte lanes select Write Back (3) and Flush (1).
                mem_addr <= (opx[0] && step == 5'd0) ? 32'd3 : 32'd1;
                mem_size <= 3'd1; mem_we <= 1'b1; mem_io <= 1'b1;
                mem_wdata <= 32'b0; mem_fetch <= 1'b0;
                mem_split <= 1'b0; mem_part <= 1'b0; mem_special <= 1'b1;
                ret_state <= S_EXEC; ret_step <= {1'b0, step} + 6'd1; state <= S_MEM;
              end else `C_DONE(next_eip)
            end

            9'b1_10100010: begin // CPUID, AMD 19751C section 9
              if (!I486_ENHANCED) `C_UD
              else begin
                gpr[0] <= 32'b0; gpr[1] <= 32'b0; gpr[2] <= 32'b0; gpr[3] <= 32'b0;
                if (gpr[0] == 32'd0) begin
                  gpr[0] <= 32'd1;
                  gpr[3] <= 32'h6874_7541;   // "Auth"
                  gpr[2] <= 32'h6974_6E65;   // "enti"
                  gpr[1] <= 32'h444D_4163;   // "cAMD"
                end else if (gpr[0] == 32'd1) begin
                  gpr[0] <= enhanced_i.id;
                  gpr[2] <= 32'd1;           // FPU on chip
                end
                `C_DONE(next_eip)
              end
            end

            9'b1_10101010: begin // RSM, AMD 19751C section 7.4
              if (!I486_ENHANCED || !in_smm) `C_UD
              else begin
                smm_slot <= 7'd0;
                step <= 5'd0;
                state <= S_RSM;
              end
            end

            9'b1_11001???: begin // BSWAP r32
              if (!I486_PROFILE) `C_UD
              else begin
                // ASSUMPTION: The undefined 16-bit operand form uses the 32-bit result.
                xv = gpr[opx[2:0]];
                gpr[opx[2:0]] <= {xv[7:0], xv[15:8], xv[23:16], xv[31:24]};
                `C_DONE(next_eip)
              end
            end

            9'b1_1100000?: begin // XADD r/m, reg
              sz = opx[0] ? osz : 2'd0;
              if (!I486_PROFILE) `C_UD
              else if (step == 5'd0) begin
                `RD_RMW(`C_SIZE(sz))
              end else if (step == 5'd1) begin
                xa = rm_value(sz);
                xb = getr(rg, sz);
                alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_ADD, sz, xa, xb, 1'b0);
                fl = fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                if (is_mem) begin
                  t0 <= xa;
                  t1 <= fl;
                  `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1, alu_out[31:0], 5'd2)
                end else begin
                  // Merge both writes when AL/AH (or identical operands) share a register.
                  src_index = ridx(rg, sz);
                  dst_index = ridx(rm, sz);
                  xv = merge_reg(gpr[src_index], rhigh(rg, sz), sz, xa);
                  if (src_index != dst_index)
                    gpr[src_index] <= xv;
                  gpr[dst_index] <= merge_reg(src_index == dst_index ? xv : gpr[dst_index],
                                             rhigh(rm, sz), sz, alu_out[31:0]);
                  eflags <= fl;
                  `C_DONE(next_eip)
                end
              end else begin
                `C_SETR(rg, sz, t0)
                eflags <= t1;
                `C_DONE(next_eip)
              end
            end

            // CMPXCHG r/m, reg. In the A-step encoding (A6/A7) bit 4
            // is clear; in the revised encoding (B0/B1) it is set.
            9'b1_1010011?, 9'b1_1011000?: begin
              sz = opx[0] ? osz : 2'd0;
              if (!I486_PROFILE || opx[4] == I486_LEGACY_CMPXCHG) `C_UD
              else if (step == 5'd0) begin
                `RD_RMW(`C_SIZE(sz))
              end else if (step == 5'd1) begin
                xa = rm_value(sz);
                alu_out = intel_80386_pkg::alu(intel_80386_pkg::ALU_SUB, sz, getr(3'd0, sz), xa, 1'b0);
                fl = fmerge(intel_80386_pkg::STATUS_FLAGS, alu_out[63:32]);
                if (is_mem) begin
                  // The write cycle occurs even when comparison fails.
                  t0 <= xa;
                  t1 <= fl;
                  `C_DMEM(seg, ea, `C_SIZE(sz), 1'b1,
                          fl[intel_80386_pkg::FLAG_ZF] ? getr(rg, sz) : xa, 5'd2)
                end else begin
                  if (fl[intel_80386_pkg::FLAG_ZF]) begin `SET_RM(sz, getr(rg, sz)) end
                  else begin `C_SETR(3'd0, sz, xa) end
                  eflags <= fl;
                  `C_DONE(next_eip)
                end
              end else begin
                if (!t1[intel_80386_pkg::FLAG_ZF]) begin `C_SETR(3'd0, sz, t0) end
                eflags <= t1;
                `C_DONE(next_eip)
              end
            end

            // CLTS (0F 06)
            9'b1_00000110: begin
              if (pe && cpl != 2'd0) `C_FAULT(13)
              else begin cr0[3] <= 1'b0; `C_DONE(next_eip) end
            end

            // MOV r32, CRn (0F 20) / r32, DRn (21) / CRn, r32 (22) / DRn, r32 (23):
            // opcode bit 1 is the direction, bit 0 selects the debug registers.
            9'b1_001000??: begin
              if (pe && cpl != 2'd0) `C_FAULT(13)
              // DR7.GD: any MOV to or from a debug register raises #DB
              // (fault) with DR6.BD; GD is cleared on entry.
              else if (I486_PROFILE && opx[7:0] == 8'h22 && rg == 3'd0 &&
                       ((!gpr[rm][30] && gpr[rm][29]) || (gpr[rm][31] && !gpr[rm][0])))
                `C_FAULT(13)
              else if (opx[0] && dr7[13]) begin
                dr6 <= (dr6 & 32'hFFFF_6FF0) | 32'h0000_2000;
                dr7[13] <= 1'b0;
                `C_FAULT(1)
              end
              else if (opx[1] == 1'b0) begin
                case ({opx[0], rg})
                  4'b0_000: gpr[rm] <= cr0;
                  4'b0_010: gpr[rm] <= cr2;
                  4'b0_011: gpr[rm] <= cr3;
                  4'b1_000: gpr[rm] <= dr[0];
                  4'b1_001: gpr[rm] <= dr[1];
                  4'b1_010: gpr[rm] <= dr[2];
                  4'b1_011: gpr[rm] <= dr[3];
                  4'b1_100, 4'b1_110: gpr[rm] <= dr6;
                  4'b1_101, 4'b1_111: gpr[rm] <= dr7;
                  default: gpr[rm] <= 32'b0;
                endcase
                `C_DONE(next_eip)
              end else begin
                case ({opx[0], rg})
                  4'b0_000: begin
                    cr0 <= gpr[rm] | CR0_FIXED_BITS;
                    invalidate_all_tlb();
                    // Clearing PE: CPL 0, and the CS cache becomes a present
                    // read/write segment as after any real-mode load (the
                    // trace oracle's real-mode CS model).
                    if (!gpr[rm][0]) begin
                      cpl <= 2'd0;
                      sattr[1] <= {1'b1, sattr[1][15:8], 1'b1, sattr[1][6:5], 1'b1, 4'h3};
                    end
                  end
                  4'b0_010: cr2 <= gpr[rm];
                  4'b0_011: begin
                    cr3 <= gpr[rm];
                    invalidate_all_tlb();
                  end
                  4'b1_000: dr[0] <= gpr[rm];
                  4'b1_001: dr[1] <= gpr[rm];
                  4'b1_010: dr[2] <= gpr[rm];
                  4'b1_011: dr[3] <= gpr[rm];
                  // DR4/DR5 alias DR6/DR7. DR6 bits 31-16 and 11-4 are
                  // reserved and keep their value; DR7 bit 10 reads as one
                  // (230985-001 chapter 12; reset value FFFF0FF0h matches
                  // the 386EX captures).
                  4'b1_100, 4'b1_110: dr6 <= (dr6 & 32'hFFFF_0FF0) | (gpr[rm] & 32'h0000_F00F);
                  4'b1_101, 4'b1_111: dr7 <= gpr[rm] | 32'h0000_0400;
                  default: ;
                endcase
                `C_DONE(next_eip)
              end
            end

            // MOV r32, TR6/TR7 (0F 24) / MOV TR6/TR7, r32 (0F 26): CPL-0
            // register storage only; TLB test commands are not modelled (A12).
            9'b1_001001?0: begin
              if (pe && cpl != 2'd0) `C_FAULT(13)
              else if (tr_access) begin
                // Cache test registers live with the cache array.
                if (enhanced_i.tr_ack) begin
                  if (!opx[1]) gpr[rm] <= enhanced_i.tr_rdata;
                  `C_DONE(next_eip)
                end
              end
              else if (rg != 3'd6 && rg != 3'd7) `C_UD
              else if (opx[1] == 1'b0) begin
                gpr[rm] <= rg[0] ? tr7 : tr6;
                `C_DONE(next_eip)
              end else begin
                if (rg[0]) tr7 <= gpr[rm];
                else tr6 <= gpr[rm];
                `C_DONE(next_eip)
              end
            end

            // SETcc r/m8 (0F 90-9F)
            9'b1_1001????: begin
              xv = {31'b0, intel_80386_pkg::condition(opx[3:0], eflags)};
              if (step == 5'd0) begin
                if (is_mem) `C_DMEM(seg, ea, 3'd1, 1'b1, xv, 5'd1)
                else begin `SET_RM(2'd0, xv) `C_DONE(next_eip) end
              end else `C_DONE(next_eip)
            end

            // BT/BTS/BTR/BTC r/m, r (0F A3 AB B3 BB) and r/m, imm8 (0F BA /4-7)
            9'b1_10100011, 9'b1_10101011, 9'b1_10110011, 9'b1_10111011, 9'b1_10111010: begin
              xbit = (opx[7:0] == 8'hBA) ? imm1 : getr(rg, osz);
              xop = (opx[7:0] == 8'hBA) ? rg[1:0] : opx[4:3];
              if (opx[7:0] == 8'hBA && !rg[2]) `C_UD
              else if (step == 5'd0) begin
                if (is_mem) begin
                  xv = ea;
                  if (opx[7:0] != 8'hBA)
                    xv = addr_mask(ea + (o32 ? {xbit[31] ? 3'b111 : 3'b000, xbit[31:5], 2'b00}
                                             : {{16{xbit[15]}}, xbit[15] ? 3'b111 : 3'b000, xbit[15:4], 1'b0}));
                  t2 <= xv;
                  if (xop != 2'd0) `C_DMEMW(seg, xv, nbytes, 5'd1)
                  else `C_DMEM(seg, xv, nbytes, 1'b0, 32'b0, 5'd1)
                end else step <= 5'd1;
              end else if (step == 5'd1) begin
                xa = rm_value(osz);
                xb = 32'd1 << (o32 ? xbit[4:0] : {1'b0, xbit[3:0]});
                fl = eflags;
                fl[intel_80386_pkg::FLAG_CF] = (xa & xb) != 32'b0;
                case (xop)
                  2'd1: xv = xa | xb;
                  2'd2: xv = xa & ~xb;
                  2'd3: xv = xa ^ xb;
                  default: xv = xa;
                endcase
                if (xop == 2'd0) begin eflags <= fl; `C_DONE(next_eip) end
                else if (is_mem) begin t1 <= fl; `C_DMEM(seg, t2, nbytes, 1'b1, xv, 5'd2) end
                else begin `SET_RM(osz, xv) eflags <= fl; `C_DONE(next_eip) end
              end else begin eflags <= t1; `C_DONE(next_eip) end
            end

            // SHLD (0F A4 imm8, A5 CL), SHRD (0F AC imm8, AD CL)
            9'b1_1010?10?: begin
              if (step == 5'd0) begin `RD_RMW(nbytes) end
              else if (step == 5'd1) begin
                xcount = opx[0] ? gpr[1][7:0] : imm1[7:0];
                sh_out = intel_80386_pkg::double_shift(!opx[3], osz, rm_value(osz), getr(rg, osz),
                                                       xcount, eflags);
                t1 <= (eflags & ~sh_out[95:64]) | (sh_out[63:32] & sh_out[95:64]);
                if (is_mem) `C_DMEM(seg, ea, nbytes, 1'b1, sh_out[31:0], 5'd2)
                else begin
                  `SET_RM(osz, sh_out[31:0])
                  eflags <= (eflags & ~sh_out[95:64]) | (sh_out[63:32] & sh_out[95:64]);
                  `C_DONE(next_eip)
                end
              end else begin eflags <= t1; `C_DONE(next_eip) end
            end

            // MOVZX (0F B6, B7), MOVSX (0F BE, BF)
            9'b1_1011?11?: begin
              sz = opx[0] ? 2'd1 : 2'd0;
              if (step == 5'd0) begin `RD_RM(`C_SIZE(sz)) end
              else begin
                xv = opx[3] ? intel_80386_pkg::sign_extend(rm_value(sz), sz) : rm_value(sz);
                `C_SETR(rg, osz, xv)
                `C_DONE(next_eip)
              end
            end

            // BSF (0F BC), BSR (0F BD)
            9'b1_1011110?: begin
              if (step == 5'd0) begin `RD_RM(nbytes) end
              else begin
                xa = rm_value(osz);
                fl = eflags;
                fl[intel_80386_pkg::FLAG_ZF] = (xa == 32'b0);
                if (xa != 32'b0) begin
                  xv = 32'b0;
                  for (lk = 31; lk >= 0; lk = lk - 1)
                    if (!opx[0] && xa[lk]) xv = 32'(lk);
                  for (lk = 0; lk < 32; lk = lk + 1)
                    if (opx[0] && xa[lk]) xv = 32'(lk);
                  `C_SETR(rg, osz, xv)
                end
                eflags <= fl;
                `C_DONE(next_eip)
              end
            end

            // LOADALL (0F 07, undocumented 386 form): loads every register
            // and descriptor cache from the 204-byte table at ES:EDI. The
            // layout follows the ArduinoX86 firmware that loads physical
            // 386EX state for the SingleStepTests captures (Loadall386 in
            // include/registers.h, revision e3eff752): CR0 EFLAGS EIP EDI ESI
            // EBP ESP EBX EDX ECX EAX DR6 DR7, selectors TR LDTR GS FS DS SS
            // CS ES (dword slots), then caches {access, base, limit} for
            // TSS IDT GDT LDT GS FS DS SS CS ES; access holds the AR byte in
            // bits 15:8, D/B in bit 22 and G in bit 23.
            // ASSUMPTION: A17. LOADALL is a CPL-0 instruction (#GP(0) at
            // CPL > 0, #UD in V86 mode); CPL becomes the DPL of the loaded SS
            // cache in protected mode. No trace oracle implements it.
            9'b1_00000111: begin
              if (vm || I486_ENHANCED) `C_UD
              else if (pe && cpl != 2'd0) `C_FAULT(13)
              else if (step == 5'd0) begin count <= 5'd0; t0 <= 32'd0; step <= 5'd1; end
              else if (step == 5'd1) begin
                `C_DMEM(3'd0, gpr[7] + t0, 3'd4, 1'b0, 32'b0, 5'd2)
              end else if (step == 5'd2) begin
                la_buf[t0[7:2]] <= mdata;
                t0 <= t0 + 32'd4;
                step <= (t0 == 32'd200) ? 5'd3 : 5'd1;
              end else begin
                cr0 <= la_buf[0]; eflags <= (la_buf[1] & 32'h0003_7FD7) | 32'h2;
                gpr[7] <= la_buf[3]; gpr[6] <= la_buf[4]; gpr[5] <= la_buf[5]; gpr[4] <= la_buf[6];
                gpr[3] <= la_buf[7]; gpr[2] <= la_buf[8]; gpr[1] <= la_buf[9]; gpr[0] <= la_buf[10];
                dr6 <= la_buf[11]; dr7 <= la_buf[12];
                tr_sel <= la_buf[13][15:0]; ldt_sel <= la_buf[14][15:0];
                sel[5] <= la_buf[15][15:0]; sel[4] <= la_buf[16][15:0]; sel[3] <= la_buf[17][15:0];
                sel[2] <= la_buf[18][15:0]; sel[1] <= la_buf[19][15:0]; sel[0] <= la_buf[20][15:0];
                tr_attr <= la_attr(la_buf[21]); tr_base <= la_buf[22]; tr_limit <= la_buf[23];
                idt_base <= la_buf[25]; idt_limit <= la_buf[26][15:0];
                gdt_base <= la_buf[28]; gdt_limit <= la_buf[29][15:0];
                ldt_attr <= la_attr(la_buf[30]); ldt_base <= la_buf[31]; ldt_limit <= la_buf[32];
                // GS FS DS SS CS ES caches at doublewords 33, 36, ... 48.
                sattr[5] <= la_attr(la_buf[33]); sbase[5] <= la_buf[34]; slimit[5] <= la_buf[35];
                sattr[4] <= la_attr(la_buf[36]); sbase[4] <= la_buf[37]; slimit[4] <= la_buf[38];
                sattr[3] <= la_attr(la_buf[39]); sbase[3] <= la_buf[40]; slimit[3] <= la_buf[41];
                sattr[2] <= la_attr(la_buf[42]); sbase[2] <= la_buf[43]; slimit[2] <= la_buf[44];
                sattr[1] <= la_attr(la_buf[45]); sbase[1] <= la_buf[46]; slimit[1] <= la_buf[47];
                sattr[0] <= la_attr(la_buf[48]); sbase[0] <= la_buf[49]; slimit[0] <= la_buf[50];
                cpl <= !la_buf[0][0] ? 2'd0 : la_buf[1][17] ? 2'd3 : la_buf[42][14:13];
                invalidate_all_tlb();
                `C_DONE(la_buf[2])
              end
            end

            // 0F 00 group: SLDT STR LLDT LTR VERR VERW (PRM chapter 17);
            // #UD in real-address and virtual-8086 mode.
            9'b1_00000000: begin
              if (!pm || rg > 3'd5) `C_UD
              else if ((rg == 3'd2 || rg == 3'd3) && cpl != 2'd0) `C_FAULT(13)
              else if (rg <= 3'd1) begin
                xv = {16'b0, rg[0] ? tr_sel : ldt_sel};
                if (step == 5'd0) begin
                  if (is_mem) `C_DMEM(seg, ea, 3'd2, 1'b1, xv, 5'd1)
                  else begin `SET_RM(osz, xv) `C_DONE(next_eip) end
                end else `C_DONE(next_eip)
              end else if (step == 5'd0) begin `RD_RM(3'd2) end
              else if (step == 5'd1) begin
                xv = rm_value(2'd1);
                t0 <= xv;
                if (rg == 3'd2 && xv[15:2] == 14'b0) begin
                  ldt_sel <= xv[15:0]; ldt_attr[16] <= 1'b0; `C_DONE(next_eip)
                end else if (rg == 3'd3 && xv[15:2] == 14'b0) `C_FAULT(13)
                else if (rg <= 3'd3 && xv[2]) `C_FAULTE(13, {xv[15:2], 2'b00})
                else if (rg <= 3'd3 && sel_oob(xv[15:0])) `C_FAULTE(13, {xv[15:2], 2'b00})
                else if (rg >= 3'd4 && (xv[15:2] == 14'b0 || sel_oob(xv[15:0]))) begin
                  eflags[intel_80386_pkg::FLAG_ZF] <= 1'b0; `C_DONE(next_eip)
                end else `C_DESC(xv[15:0], 2)
              end else if (step == 5'd2) begin
                xdpl = dhi[14:13];
                case (rg)
                  3'd2: begin
                    if (dhi[12] || dhi[11:8] != 4'h2) `C_FAULTE(13, {t0[15:2], 2'b00})
                    else if (!dhi[15]) `C_FAULTE(11, {t0[15:2], 2'b00})
                    else begin
                      ldt_sel <= t0[15:0]; ldt_base <= desc_base(dlo, dhi);
                      ldt_limit <= desc_limit(dlo, dhi); ldt_attr <= desc_attr(dhi);
                      `C_DONE(next_eip)
                    end
                  end
                  3'd3: begin
                    if (dhi[12] || (dhi[11:8] != 4'h1 && dhi[11:8] != 4'h9)) `C_FAULTE(13, {t0[15:2], 2'b00})
                    else if (!dhi[15]) `C_FAULTE(11, {t0[15:2], 2'b00})
                    else `C_SMEM(d_addr + 32'd5, 3'd1, 1'b1, {24'b0, dhi[15:10], 1'b1, dhi[8]}, 3)
                  end
                  default: begin
                    // VERR / VERW
                    if (rg == 3'd4)
                      xcont = dhi[12] && (!dhi[11] || dhi[9]) &&
                              ((dhi[11] && dhi[10]) || (xdpl >= cpl && xdpl >= t0[1:0]));
                    else
                      xcont = dhi[12] && !dhi[11] && dhi[9] && xdpl >= cpl && xdpl >= t0[1:0];
                    eflags[intel_80386_pkg::FLAG_ZF] <= xcont;
                    `C_DONE(next_eip)
                  end
                endcase
              end else begin
                // LTR: the descriptor is now marked busy.
                tr_sel <= t0[15:0]; tr_base <= desc_base(dlo, dhi);
                tr_limit <= desc_limit(dlo, dhi); tr_attr <= desc_attr(dhi) | 17'h2;
                `C_DONE(next_eip)
              end
            end

            // LAR (0F 02), LSL (0F 03): ZF reports whether the descriptor is
            // visible at the current privilege level (PRM chapter 17).
            9'b1_0000001?: begin
              if (!pm) `C_UD
              else if (step == 5'd0) begin `RD_RM(3'd2) end
              else if (step == 5'd1) begin
                xv = rm_value(2'd1);
                t0 <= xv;
                if (xv[15:2] == 14'b0 || sel_oob(xv[15:0])) begin
                  eflags[intel_80386_pkg::FLAG_ZF] <= 1'b0; `C_DONE(next_eip)
                end else `C_DESC(xv[15:0], 2)
              end else begin
                xdpl = dhi[14:13];
                if (dhi[12]) xcont = (dhi[11] && dhi[10]) || (xdpl >= cpl && xdpl >= t0[1:0]);
                else begin
                  case (dhi[11:8])
                    4'h1, 4'h2, 4'h3, 4'h9, 4'hB: xcont = 1'b1;
                    4'h4, 4'h5, 4'hC: xcont = !opx[0];
                    default: xcont = 1'b0;
                  endcase
                  xcont = xcont && xdpl >= cpl && xdpl >= t0[1:0];
                end
                eflags[intel_80386_pkg::FLAG_ZF] <= xcont;
                if (xcont) begin
                  if (opx[0]) `C_SETR(rg, osz, desc_limit(dlo, dhi))
                  else `C_SETR(rg, osz, dhi & 32'h00FF_FF00)
                end
                `C_DONE(next_eip)
              end
            end

            // ARPL r/m16, r16 (63): protected mode only.
            9'b0_01100011: begin
              if (!pm) `C_UD
              else if (step == 5'd0) begin `RD_RMW(3'd2) end
              else if (step == 5'd1) begin
                xa = rm_value(2'd1);
                xb = getr(rg, 2'd1);
                if (xa[1:0] < xb[1:0]) begin
                  eflags[intel_80386_pkg::FLAG_ZF] <= 1'b1;
                  xv = {xa[31:2], xb[1:0]};
                  if (is_mem) `C_DMEM(seg, ea, 3'd2, 1'b1, xv, 5'd2)
                  else begin `SET_RM(2'd1, xv) `C_DONE(next_eip) end
                end else begin
                  eflags[intel_80386_pkg::FLAG_ZF] <= 1'b0;
                  `C_DONE(next_eip)
                end
              end else `C_DONE(next_eip)
            end

            // Decimal adjust: DAA (27), DAS (2F), AAA (37), AAS (3F)
            9'b0_00100111, 9'b0_00101111, 9'b0_00110111, 9'b0_00111111: begin
              fl = eflags;
              xa = {24'b0, gpr[0][7:0]};
              xcont = (xa[3:0] > 4'd9) || eflags[intel_80386_pkg::FLAG_AF];
              case (opx[4:3])
                2'b00: begin // DAA
                  xv = xa;
                  fl[intel_80386_pkg::FLAG_CF] = 1'b0;
                  if (xcont) begin
                    xv = xa + 32'd6;
                    fl[intel_80386_pkg::FLAG_CF] = eflags[intel_80386_pkg::FLAG_CF] | xv[8];
                    fl[intel_80386_pkg::FLAG_AF] = 1'b1;
                  end else fl[intel_80386_pkg::FLAG_AF] = 1'b0;
                  if (xa > 32'h99 || eflags[intel_80386_pkg::FLAG_CF]) begin
                    xv = xv + 32'h60;
                    fl[intel_80386_pkg::FLAG_CF] = 1'b1;
                  end else fl[intel_80386_pkg::FLAG_CF] = 1'b0;
                  fl = (fl & ~32'h0000_00C4) | intel_80386_pkg::result_flags(xv & 32'hFF, 2'd0);
                  gpr[0] <= {gpr[0][31:8], xv[7:0]};
                end
                2'b01: begin // DAS
                  xv = xa;
                  if (xcont) begin
                    xv = xa - 32'd6;
                    fl[intel_80386_pkg::FLAG_CF] = eflags[intel_80386_pkg::FLAG_CF] | xv[8];
                    fl[intel_80386_pkg::FLAG_AF] = 1'b1;
                  end else fl[intel_80386_pkg::FLAG_AF] = 1'b0;
                  if (xa > 32'h99 || eflags[intel_80386_pkg::FLAG_CF]) begin
                    xv = xv - 32'h60;
                    fl[intel_80386_pkg::FLAG_CF] = 1'b1;
                  end
                  fl = (fl & ~32'h0000_00C4) | intel_80386_pkg::result_flags(xv & 32'hFF, 2'd0);
                  gpr[0] <= {gpr[0][31:8], xv[7:0]};
                end
                default: begin // AAA / AAS
                  xv = {16'b0, gpr[0][15:0]};
                  if (xcont) begin
                    xv = opx[3] ? xv - 32'h0106 : xv + 32'h0106;
                    fl[intel_80386_pkg::FLAG_AF] = 1'b1;
                    fl[intel_80386_pkg::FLAG_CF] = 1'b1;
                  end else begin
                    fl[intel_80386_pkg::FLAG_AF] = 1'b0;
                    fl[intel_80386_pkg::FLAG_CF] = 1'b0;
                  end
                  fl = (fl & ~32'h0000_00C4) | intel_80386_pkg::result_flags(xv & 32'h0F, 2'd0);
                  gpr[0] <= {gpr[0][31:16], xv[15:8], 4'b0, xv[3:0]};
                end
              endcase
              eflags <= fl;
              `C_DONE(next_eip)
            end

            default: `C_UD
          endcase
          end
        end

        default: state <= S_SHUTDOWN;
      endcase
    end
  end

  /* verilator lint_on BLKSEQ */

  // LOCK is accepted only on the read-modify-write forms that the 386
  // manual lists, with a memory destination; anything else raises #UD.
  // ASSUMPTION: A10. A register destination under LOCK raises #UD.
  function automatic logic lockable();
    logic ok;
    casez (opx)
      9'b0_00???00?: ok = (opx[5:3] != 3'd7);
      9'b0_100000??: ok = (rg != 3'd7);
      9'b0_1000011?: ok = 1'b1;
      9'b0_1111011?: ok = (rg == 3'd2 || rg == 3'd3);
      9'b0_1111111?: ok = (rg == 3'd0 || rg == 3'd1);
      9'b1_10101011, 9'b1_10110011, 9'b1_10111011: ok = 1'b1;
      9'b1_10111010: ok = (rg >= 3'd5);
      9'b1_1010011?: ok = I486_PROFILE && I486_LEGACY_CMPXCHG;
      9'b1_1011000?: ok = I486_PROFILE && !I486_LEGACY_CMPXCHG;
      9'b1_1100000?: ok = I486_PROFILE;
      default: ok = 1'b0;
    endcase
    lockable = ok && is_mem;
  endfunction

  function automatic logic [31:0] ip_mask(input logic [31:0] v);
    ip_mask = o32 ? v : {16'b0, v[15:0]};
  endfunction

  function automatic logic [31:0] stack_merge_bp(input logic [31:0] v);
    stack_merge_bp = sattr[2][14] ? v : {gpr[5][31:16], v[15:0]};
  endfunction

  // FLAGS image loaded by POPF/IRET in real-address mode: IOPL and NT are
  // writable; bit 1 reads as one, bits 3, 5 and 15 as zero; a 32-bit pop
  // keeps VM and loads RF.
  function automatic logic [31:0] popped_flags(input logic [31:0] v, input logic wide);
    logic [31:0] mask;
    mask = I486_ENHANCED ? 32'h0025_7FD5 : I486_PROFILE ? 32'h0005_7FD5 : 32'h0001_7FD5;
    if (wide) popped_flags = (v & mask) | (eflags & 32'hFFFE_0000 & ~mask) | 32'h2;
    else popped_flags = {eflags[31:16], (v[15:0] & 16'h7FD5) | 16'h0002};
  endfunction

  // POPF in protected and virtual-8086 mode (PRM chapter 17, POPF): IOPL
  // changes only at CPL 0, IF only when CPL <= IOPL; VM is unaffected and
  // RF is cleared.
  function automatic logic [31:0] popf_flags(input logic [31:0] v, input logic wide);
    logic [31:0] m;
    m = 32'h0000_4DD5 | (wide ? 32'h0001_0000 : 32'h0);
    if (I486_PROFILE && wide) m = m | 32'h0004_0000;
    if (I486_ENHANCED && wide) m = m | 32'h0020_0000;
    if (vm) m = m | 32'h200;
    else begin
      if (cpl == 2'd0) m = m | 32'h3000;
      if (cpl <= iopl) m = m | 32'h200;
    end
    popf_flags = (eflags & ~m) | (v & m & ~32'h0001_0000) | 32'h2;
  endfunction

  // EFLAGS written by IRET to protected mode, with the privilege rules of
  // the CPL before the return (PRM chapter 17, IRET).
  function automatic logic [31:0] iret_flags(input logic [31:0] v, input logic wide,
                                             input logic [1:0] c);
    logic [31:0] m;
    m = 32'h0000_4DD5 | (wide ? 32'h0001_0000 : 32'h0);
    if (I486_PROFILE && wide) m = m | 32'h0004_0000;
    if (I486_ENHANCED && wide) m = m | 32'h0020_0000;
    if (c == 2'd0) m = m | 32'h3000;
    if (c <= iopl) m = m | 32'h200;
    iret_flags = (eflags & ~m) | (v & m) | 32'h2;
  endfunction

  /* verilator lint_off UNUSEDSIGNAL */
  // Selector beyond its descriptor table (or an LDT selector without an
  // LDT).
  function automatic logic sel_oob(input logic [15:0] s);
    if (s[2]) sel_oob = !ldt_attr[16] || {16'b0, s[15:3], 3'b111} > ldt_limit;
    else sel_oob = {s[15:3], 3'b111} > gdt_limit;
  endfunction

  function automatic logic [31:0] sel_addr(input logic [15:0] s);
    sel_addr = (s[2] ? ldt_base : gdt_base) + {16'b0, s[15:3], 3'b000};
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  // Offset of ESPn (SPn for a 286 TSS) in the current TSS (PRM 7.2).
  function automatic logic [31:0] tss_esp_off(input logic [1:0] d);
    tss_esp_off = tr_attr[3] ? (32'd4 + {27'b0, d, 3'b000}) : (32'd2 + {28'b0, d, 2'b00});
  endfunction

  function automatic logic tss_bad(input logic [1:0] d);
    logic [31:0] o;
    o = tr_attr[3] ? (32'd4 + {27'b0, d, 3'b000}) : (32'd2 + {28'b0, d, 2'b00});
    tss_bad = tr_attr[3] ? (o + 32'd7 > tr_limit) : (o + 32'd3 > tr_limit);
  endfunction

  // LOADALL access-rights doubleword to the cache attribute format.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic [16:0] la_attr(input logic [31:0] a);
    la_attr = {a[15], a[23], a[22], 1'b0, a[20], 4'b0, a[15:8]};
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  // Debug-register comparison (Bochs-compatible rule, PRM 12.2): returns
  // {enabled hit, B3-B0}. A breakpoint matches when its R/W field equals opa
  // or opb and the accessed bytes overlap its aligned 1, 2 or 4-byte range;
  // B bits are reported for every matching breakpoint, the hit only for
  // enabled ones (L or G set).
  function automatic logic [4:0] dbg_match(input logic [31:0] la, input logic [2:0] n,
                                           input logic [1:0] opa, input logic [1:0] opb);
    logic [4:0] r;
    logic [31:0] msk, st, en, lst;
    integer k;
    r = 5'b0;
    lst = la + {29'b0, n} - 32'd1;
    for (k = 0; k < 4; k = k + 1) begin
      case (dr7[18 + 4 * k +: 2])
        2'd0: msk = 32'd0;
        2'd1: msk = 32'd1;
        2'd2: msk = 32'd7;
        default: msk = 32'd3;
      endcase
      st = dr[k] & ~msk;
      en = st | msk;
      if ((dr7[16 + 4 * k +: 2] == opa || dr7[16 + 4 * k +: 2] == opb) && la <= en && lst >= st) begin
        r[k] = 1'b1;
        if (dr7[2 * k +: 2] != 2'b00) r[4] = 1'b1;
      end
    end
    dbg_match = r;
  endfunction

  /* verilator lint_off UNUSEDSIGNAL */
  // Memory operand length of an ESC instruction (230985-001 and the 80387
  // PRM operand formats); 0 for register forms and reserved encodings.
  function automatic logic [6:0] esc_len(input logic [2:0] op, input logic [7:0] md,
                                         input logic wide);
    logic [6:0] n;
    n = 7'd0;
    if (md[7:6] != 2'b11) case (op)
      3'd0: n = 7'd4;
      3'd4: n = 7'd8;
      3'd2: n = 7'd4;
      3'd6: n = 7'd2;
      3'd1: case (md[5:3])
        3'd0, 3'd2, 3'd3: n = 7'd4;
        3'd4, 3'd6: n = wide ? 7'd28 : 7'd14;
        3'd5, 3'd7: n = 7'd2;
        default: n = 7'd0;
      endcase
      3'd5: case (md[5:3])
        3'd0, 3'd2, 3'd3: n = 7'd8;
        3'd4, 3'd6: n = wide ? 7'd108 : 7'd94;
        3'd7: n = 7'd2;
        default: n = 7'd0;
      endcase
      3'd3: case (md[5:3])
        3'd0, 3'd2, 3'd3: n = 7'd4;
        3'd5, 3'd7: n = 7'd10;
        default: n = 7'd0;
      endcase
      default: case (md[5:3])     // DF
        3'd0, 3'd2, 3'd3: n = 7'd2;
        3'd4, 3'd6: n = 7'd10;
        3'd5, 3'd7: n = 7'd8;
        default: n = 7'd0;
      endcase
    endcase
    esc_len = n;
  endfunction

  // ESC forms that write memory (stores, FSTENV, FSAVE, FSTCW, FSTSW).
  function automatic logic esc_store(input logic [2:0] op, input logic [7:0] md);
    logic w;
    w = 1'b0;
    if (md[7:6] != 2'b11) case (op)
      3'd1: w = md[5:3] == 3'd2 || md[5:3] == 3'd3 || md[5:3] == 3'd6 || md[5:3] == 3'd7;
      3'd5, 3'd3: w = md[5:3] == 3'd2 || md[5:3] == 3'd3 || md[5:3] == 3'd6 || md[5:3] == 3'd7;
      3'd7: w = md[5:3] == 3'd2 || md[5:3] == 3'd3 || md[5:3] == 3'd6 || md[5:3] == 3'd7;
      default: w = 1'b0;
    endcase
    esc_store = w;
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic uses_si(input logic [7:0] op);
    uses_si = (op[7:2] == 6'b101001) || (op[7:1] == 7'b1010110) || (op[7:1] == 7'b0110111);
  endfunction

  function automatic logic uses_di(input logic [7:0] op);
    uses_di = (op[7:2] == 6'b101001) || (op[7:1] == 7'b1010101) || (op[7:1] == 7'b1010111) ||
              (op[7:1] == 7'b0110110);
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
