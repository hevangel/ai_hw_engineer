// System state and the sequences that change it: exception and interrupt
// delivery through interrupt, trap and task gates, task switches, IRET, MOV CR, LGDT, LIDT, LTR,
// INVLPG, CLI and STI, segment register loads, far jumps, calls and returns, the
// x87 environment and state (FNSTENV, FLDENV, FNSAVE, FRSTOR)
// (V3 chapters 2 to 6). The last group also works without CR0.PE, and so do
// POPF and, with a 16-bit code segment (real mode), interrupts through the
// vector table and IRET (V3 chapter 17).
//
// A state machine and not microcode (ASSUMPTION P21). It starts when the
// oldest micro-op reports an exception or is a system instruction. By then
// everything younger is cancelled; it waits for the stores, works on memory
// through the MMU and the data cache, changes the state at the end and says
// where fetching goes on. Nothing is changed if a check fails.
//
// Hardware interrupts: INTR with its vector, taken between instructions while
// IF is set, and NMI. `hold` makes retirement stop at the next instruction
// boundary, and `take` says it has. HLT waits here for one.
// The acknowledge starts once. If the vector is delayed, wait for it
// without resampling the request or counting a second interrupt.
//
// Hardware task switches use the same ordered memory interface as gates.
module p6_sys
    import p6_pkg::*;
#(parameter bit POWER_ON = 0, parameter int L2_KB = DEFAULT_L2_KB) (
    output mtrr_t mtrr,
    output logic cache_disabled, apic_en, pmi,
    output logic [35:12] apic_page,
    input  logic bus_error,
    input  logic [35:3] bus_error_pa,
    input  logic [5:0] bus_error_type,
    output logic berr, binit,
    input  logic mc_valid, mc_uc, mc_pcc,
    input  logic [2:0] mc_bank,
    input  logic [35:0] mc_addr,
    input  logic [15:0] mc_code,
    input  logic          clk, rst_n,
    input  sys_t          rst_sys,               // state after reset
    output sys_t          sys,
    // A port access remains stable until accepted, after all older stores.
    output logic          io_v, io_write,
    output logic [15:0]   io_port,
    output logic [1:0]    io_size,               // log2(bytes)
    output logic [31:0]   io_wdata,
    input  logic          io_ready,
    input  logic [31:0]   io_rdata,
    // Interrupts
    input  logic          intr,
    input  logic [7:0]    intr_vec,
    input  logic          nmi,
    input  logic          intr_ready,
    output logic          inta, inta_wait,
    output logic          hold,                  // stop at the next instruction boundary
    input  logic [31:0]   head_eip, branch_target,
    input  logic          branch_taken,
    input  logic [3:0]    data_match,
    output logic [3:0][31:0] dr,
    output logic [15:0]   data_ctrl,
    output logic [3:0]    data_enabled,
    input  logic          take,                  // ... it has; `eip` is the instruction not started
    input  logic          rep_more,              // between REP iterations
    input  logic          retired,               // an instruction has retired
    output logic          shadow,                // one instruction runs before interrupts count again
    output logic          halted_if0,            // HLT with interrupts off: NMI or #MC can wake it
    // The oldest micro-op
    input  logic          fault,
`ifdef PENTIUM_II
    input  logic [21:0]   mmx_arg,
`endif
    input  logic [7:0]    port_imm,
    input  logic [9:0]    code,                  // vector, V_SOFT | vector, V_SYS | {field, SY_*}
    input  logic [3:0]    f_err,                 // page fault: {RSVD, U, W, P}
    input  logic [31:0]   f_cr2,
    input  logic [31:0]   eip, next,
    input  lreg_t         dst,
    input  logic [1:0]    osz,                   // operand size of a system instruction
    input  logic [2:0]    oseg,                  // segment of a memory operand
    input  logic          fp_ip_we, fp_dp_we,
    input  logic [31:0]   fp_ip, fp_dp,
    input  logic [10:0]   fp_op,
    input  logic [2:0]    fp_seg,
    input  logic          sb_empty, cache_done,
    output logic          cache_req, cache_wb, check_alignment,
    input  logic          df,
    // Registers, only written while nothing is in the engine
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0]   eax, ecx, edx, esi, edi, ebx, ebp,
    input logic bsp, warm,
    output logic init_safe,
    input decode_events_t decoded,
    input logic baclear, resource_stall, partial_stall, branch_miss, taken_miss,
    input logic [1:0] insns, uops, branches,
    input  logic [31:0]   esp, t0, t1,           // t1 holds a selector
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [5:0]    af,
    output logic          reg_we,
    output logic          reg_w16,
    output lreg_t         reg_r,
    output logic [31:0]   reg_d,
    output logic          fl_we,
    output logic [5:0]    fl,
    output logic          df_d,
    // Translation
    output logic          descriptor_lock,
    input  logic          lock_grant,
    output logic          busy,                  // fetching stands still
    output logic          m_v, m_wr, m_sup,
    output logic [31:0]   m_la,
    input  logic          m_hit, m_fault,
    input  logic [35:12]  m_pa,
    input  logic [31:0]   m_cr2,
    input  logic [3:0]    m_err,
    output logic          forget,                // forget walks and reported faults
    output logic          tlb_flush, tlb_flush_all, tlb_inv,
    output logic [31:0]   inv_la,
    // Data cache
    output logic          c_v, c_wr,
    output logic [35:3]   c_pa,
    output logic [7:0]    c_be,
    output logic [63:0]   c_wd,
    input  logic          c_ack,
    input  logic [63:0]   c_rd,
    // Results
    output logic          go,                    // fetch at go_la
    output logic [31:0]   go_la,
    output logic          stop,                  // the core halts
    output logic [31:0]   stop_vector, stop_eip,
    output logic [31:0]   cr2,
    output logic [3:0]    pf_err,
    // x87
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [10:0]   fsw,
    /* verilator lint_on UNUSEDSIGNAL */
    input  fps_t          fps,                   // the x87 register stack
    input  logic          a16,                   // the memory operand has a 16-bit address
    output logic [2:0]    fsel,                  // x87 register
    output logic          fpwe,
    output logic [79:0]   fpd,
    input  logic [79:0]   frd,
    output logic          fsw_we,
    output logic [10:0]   fsw_d,
    output logic          fps_we,                // load TOP and the empty slots
    output logic [2:0]    fps_top,
    output logic [7:0]    fps_empty,
    output logic          fsw_clex, fsw_init,
    // For the test bench: a system instruction has ended (1), an exception or
    // software interrupt has been delivered (2), a hardware interrupt (3)
    output logic [1:0]    ev,
    output logic [7:0]    ev_vec,
    output logic [31:0]   ev_err, ev_eip
);
    typedef enum logic [6:0] {
`ifdef PENTIUM_II
        MM_R, MM_RM, MM_ACCESS, MM_CHECK, MM_COMMIT,
`endif
        IDLE, DRAIN, START, MT, MA, RECHECK, TR_COMMIT,
        GATE, GATEC, CSC, TSSR, TSSC, SSC, ACC1, ACC2, ARG, PUSH, COMMIT,
        POPC, RCS, ROUT, RSS, RACC1, RACC2, RET,
        DTR, LDTR, TRD, CPU_WRITE, DONE, SHUT, HALT, RSSC,
        SEG, SEGD, SEGC, FAR, FARD, FARP, FARC, RINT, RPUSH, RDONE,
        FTAG, FENV, FENVD, FREG, FREGD, FREGH, FEND, VMSP, VMDS, VMGS, VMPUSH, MATH, IO_MAP, IO_BITS, IO_ACCESS, IO_MEM, IO_INDEX, IO_COUNT, VM_MAP, VM_ROUTE,
        T_BACK, T_LOOKUP, T_CHECK, T_READ, T_NEXT, T_SAVE, T_LINK, T_BUSY,
        T_INSTALL, T_REGS, T_LDT, T_LDTC, T_SEG, T_SEGC, T_ADV, T_LIMIT, T_END, QUERY, CACHE_WAIT, BOUNDS, INTA_WAIT
    } st_t;
    st_t st, ret;

    logic [31:0] cr0, cr4;
    logic [15:0] fcw;
    logic [31:0] gdt_base, idt_base, tr_base;
    logic [31:0] ldt_base, ldt_limit;
    logic [31:0] table_offset;
    logic [15:0] gdt_limit, idt_limit;
    logic [31:0] tr_limit;
    logic [15:0] tr_sel, ldt_sel;
    logic [47:0] descriptor_value;
    logic [3:0] descriptor_bytes;
    logic tss32;
    logic [16:0] bitmap_offset;
    logic [15:0] port_mask;
    logic [3:0] io_match;
    logic [5:0][15:0] sel;
    logic [5:0][1:0]  sdpl;                      // of the descriptor in each
    logic [5:0]       sconf;                     // ... conforming code: kept by an outward return
    logic [5:0][31:0] slim;
    logic [5:0][3:0]  sattr;                     // {B, expand-down, writable, readable}
    logic [1:0]  cpl;
    logic        cs32, ss32;
    logic [17:0] eflh;                           // EFLAGS 31-14, 13-12 (IOPL), 9-8 (IF, TF)
    logic [5:0][31:0] base;
    logic [31:0] cr3;
    logic [1:0]  iopl;
    logic        ifl, tf;

    always_comb begin
        sys.cs32 = cs32; sys.ss32 = ss32;
        sys.efl = 32'h2; sys.efl[31:14] = eflh; sys.efl[13:12] = iopl; sys.efl[9] = ifl; sys.efl[8] = tf;
        sys.fcw = fcw; sys.base = base; sys.sel = sel; sys.limit = slim; sys.attr = sattr;
        {sys.ts, sys.em, sys.mp} = cr0[3:1];
        sys.ne = cr0[5]; sys.pe = cr0[0]; sys.pg = cr0[31]; sys.wp = cr0[16];
        sys.vme = cr4[0]; sys.pse = cr4[4]; sys.pae = cr4[5]; sys.pge = cr4[7];
        sys.user = cpl == 3; sys.cr3 = cr3;
    end

    // ------------------------------------------------------------------
    // The request
    logic [9:0]  rcode;
    logic [31:0] reip, rnext;
    lreg_t       rdst;
    logic [2:0]  rseg;
    logic        ra16;
    always_comb begin
        descriptor_bytes = rcode == V_SGDT || rcode == V_SIDT ? 6 : 2;
        case (rcode[2:0])
            1: descriptor_value = {32'd0, ldt_sel};
            2: descriptor_value = {32'd0, tr_sel};
            3: descriptor_value = {16'd0, cr0};
            4: descriptor_value = {gdt_base, gdt_limit};
            default: descriptor_value = {idt_base, idt_limit};
        endcase
    end
    assign table_offset = ra16 ? {16'b0, t0[15:0]} : t0;
    logic        wide;                           // 32-bit operands
    logic [2:0]  tgt;                            // segment register to load
    logic [3:0]  sop;                            // system instruction
    logic [2:0]  sf;                             // ... its field
    assign sop = rcode[3:0];
    assign sf = rcode[6:4];

    logic        swi, dlv, hw;                      // INT n; a delivery is under way
    logic [3:0][31:0] cpu_result, cpu_data;
    logic [1:0] cpu_reg;
    logic cpu_gp, btf, far_transfer, delivered;
    assign delivered = st == DONE && ev[1];
`ifdef PENTIUM_II
    logic [15:0] sep_cs, sep_target;
    logic [31:0] sep_esp, sep_eip;
    logic sep_exit, sep_fault;
    assign sep_fault = !cr0[0] || (sep_cs & 16'hfffc) == 0 || (sep_exit && cpl != 0);
    assign sep_target = (sep_cs & 16'hfffc) + (sep_exit ? 16'd19 : 16'd0);
`endif
    assign far_transfer = st == DONE && ev == 1 && (
`ifdef PENTIUM_II
                          rcode == V_SEP ||
`endif
                          (rcode[9:7] == 3'b010 && sop inside {SY_JMPF, SY_CALLF, SY_RETF, SY_IRET}));
    logic mc_pending, mc_shutdown, mc_take, received_irq;
    assign cache_disabled = cr0[30];
    p6_msr #(.POWER_ON(POWER_ON), .L2_KB(L2_KB)) u_msr (.mtrr, .apic_en, .apic_page, .pmi, .bus_error, .bus_error_pa, .bus_error_type, .berr, .binit, .mc_valid, .mc_uc, .mc_pcc, .mc_bank, .mc_addr, .mc_code, .clk, .mce(cr4[6]),
        .mc_pending, .mc_shutdown, .mc_take, .watchdog_clear(fault || st == SHUT), .rst_n(rst_n || warm), .halted(st == HALT || warm), .execute(st == START && !hw), .op(rcode),
        .eax, .ecx, .edx, .cpl, .tsd(cr4[2]), .pce(cr4[8]), .insns, .uops, .branches,
        .bsp, .decoded, .baclear, .resource_stall, .partial_stall, .branch_miss, .taken_miss, .branch_taken,
        .masked(!ifl), .pending(intr), .received_irq,
        .segment_load(st == SEGC && !(sop == 0 && sf == SX_FSTSWM)),
        .btf, .transfer(branch_taken || delivered || far_transfer),
        .exception(delivered), .debug_trap(delivered && ev_vec == 1),
        .source_ip(branch_taken ? head_eip : ev_eip),
        .target_ip(branch_taken ? branch_target : go_la - base[1]),
`ifdef PENTIUM_II
        .sep_cs, .sep_esp, .sep_eip,
`endif
        .gp(cpu_gp), .result(cpu_result));

    // The event being delivered
    logic [7:0]  vec;
    logic [31:0] err;
    function automatic logic has_err(input logic [7:0] v);
        return v == 8 || (v >= 10 && v <= 14) || v == 17;
    endfunction
    function automatic logic contributory(input logic [7:0] v);
        return v == 0 || (v >= 10 && v <= 13);
    endfunction

    // ------------------------------------------------------------------
    // NMI is taken on its edge, and then not again until an IRET
    logic nmi_q, nmi_pend, nmi_blk, sti_shadow;
    logic nmi_req, intr_req;
    logic task_trap, switching;
    logic [31:0] old_ip;
    logic vm, protected_segments, step_pending, step_before;
    logic virtual_if, int_imm;
    assign virtual_if = cpl == 3 && iopl < 3 && (vm ? cr4[0] : cr4[1]);
    assign vm = cr0[0] && eflh[3];
    assign protected_segments = cr0[0] && !vm;
    logic real_;                                 // real mode: interrupts through the vector table
    assign real_ = !cr0[0] && !cs32;
    assign nmi_req = nmi_pend && !nmi_blk;
    assign intr_req = intr && ifl;
    // Compare the linear address at the ROB head. With execution breakpoints
    // enabled, do not retire a second instruction before checking its address.
    logic [3:0] data_pending, data_partial;
    logic [31:0] dr6, dr7;
    assign data_ctrl = dr7[31:16];
    logic [3:0] execute_enabled, debug_match;
    logic dr_alias_fault;
    assign dr_alias_fault = cr4[3] && rcode[2:1] == 2'b10;
    for (genvar i = 0; i < 4; i++) begin : g_debug
        assign data_enabled[i] = |dr7[i*2 +: 2] && dr7[16+i*4];
        assign execute_enabled[i] = |dr7[i*2 +: 2] && dr7[16+i*4 +: 2] == 0;
        assign debug_match[i] = execute_enabled[i] && !eflh[2] && dr[i] == base[1] + head_eip;
    end
    // CR4.DE enables port breakpoints (DR7 R/W = 10).
    always_comb begin
        logic [15:0] mask, lower;
        for (int i = 0; i < 4; i++) begin
            mask = 16'(dr7[18+4*i +: 2]);
            lower = dr[i][15:0] & ~mask;
            io_match[i] = cr4[3] && |dr7[2*i +: 2] && dr7[16+4*i +: 2] == 2 &&
                          (lower - io_port < (16'd1 << io_size) || io_port - lower <= mask);
        end
    end
    assign hold = (cr0[0] || real_) && st == IDLE && (mc_pending || (!sti_shadow && (task_trap || step_pending || |data_pending || intr_req || nmi_req || |debug_match)));
    assign shadow = sti_shadow || tf || |execute_enabled || |data_enabled;
    logic accept;                                // the interrupt is taken in this clock
    assign accept = (st == IDLE && take) || (st == HALT && (intr_req || nmi_req || mc_pending));
    assign mc_take = accept && mc_pending;
    // Count accepted external interrupts once, even for a level held
    // across many masked clocks. Exclude internal traps and #MC.
    assign received_irq = accept && !mc_pending && !task_trap && !step_pending &&
                          !(|data_pending) && (intr_req || nmi_req);
    assign inta = accept && !mc_pending && !nmi_req && !task_trap && !step_pending && !(|data_pending) && (st == HALT || intr_req);
    assign inta_wait = st == INTA_WAIT;
    assign halted_if0 = st == HALT && !ifl;

    // ------------------------------------------------------------------
    // One access of up to eight bytes, in pieces of one quadword each
    logic [31:0] ma;                             // address
    logic [3:0]  mlen, mdone;
    logic        mwr, msup;
    logic [63:0] mwd, mrd;
    assign io_v = st == IO_ACCESS;
    assign io_size = rcode[1:0] - 1;
    assign io_write = rcode[2];
    logic io_string, io_rep;
    logic [31:0] io_offset, io_count;
    logic [3:0] io_bytes;
    assign io_string = rcode[9:4] == V_STRIO[9:4] && rcode[3];
    assign io_wdata = io_string ? mrd[31:0] : eax;
    assign io_bytes = 4'd1 << io_size;
    assign io_count = ra16 ? {16'b0, ecx[15:0]} : ecx;
    assign io_offset = io_write ? (ra16 ? {16'b0, esi[15:0]} : esi) :
                                  (ra16 ? {16'b0, edi[15:0]} : edi);
    assign bitmap_offset = {1'b0, mrd[15:0]} + {4'b0, io_port[15:3]};
    assign port_mask = (io_size == 0 ? 16'h1 : io_size == 1 ? 16'h3 : 16'hf) << io_port[2:0];
    logic [35:12] mpa;
    logic [31:0] cur;
    logic [3:0]  off, piece;
    logic [63:0] bmask;
    assign cur = ma + 32'(mdone);
    assign off = {1'b0, cur[2:0]};
    assign piece = mlen - mdone < 4'd8 - off ? mlen - mdone : 4'd8 - off;
    always_comb for (int i = 0; i < 8; i++) bmask[8*i +: 8] = {8{4'(i) < piece}};
    // V3 7.1.2.1. If a descriptor may need an accessed or busy bit
    // update, repeat the entire read under exclusive ownership. Use only
    // the second copy for validation, even for an unaligned table.
    logic [63:0] read_word;
    logic recheck_descriptor;
    assign read_word = mrd | (((c_rd >> {off[2:0], 3'b0}) & bmask) << {mdone[2:0], 3'b0});
    assign recheck_descriptor = !descriptor_lock && !mwr && mlen == 8 &&
        (ret inside {TRD, T_CHECK} ||
         (ret == FARD && !read_word[44] && read_word[43:40] inside {4'h1, 4'h9}) ||
         (ret inside {CSC, SSC, ROUT, RACC1, SEGD, FARD, T_SEGC} && read_word[44] && !read_word[40]));
    assign m_v = st == MT;
    assign m_wr = mwr;
    assign m_sup = msup;
    assign m_la = cur;
    assign c_v = st == MA;
    assign c_wr = mwr;
    assign c_pa = {mpa, cur[11:3]};
    assign c_be = 8'((9'd1 << piece) - 9'd1) << off[2:0];
    assign c_wd = (mwd >> {mdone[2:0], 3'b0}) << {off[2:0], 3'b0};

    // ------------------------------------------------------------------
    // The stack: SP with a 16-bit stack segment
    function automatic logic [31:0] spv(input logic [31:0] n);
        return ss32 ? esp + n : {esp[31:16], esp[15:0] + n[15:0]};
    endfunction
    function automatic logic [31:0] stk(input logic [31:0] n);
        logic [31:0] a;
        a = spv(n);
        return base[2] + (ss32 ? a : {16'b0, a[15:0]});
    endfunction
    function automatic logic stack_fault(input logic [31:0] delta, input logic [7:0] count, input logic wr);
        return seg_fault(stk(delta) - base[2], slim[2], sattr[2], wr, count);
    endfunction
    logic [31:0] osize, rimm, frame;
    assign frame = osize + osize + (sop == SY_IRET ? osize : rimm);
    assign osize = wide ? 32'd4 : 32'd2;
    assign rimm = sop == SY_RETF ? {16'b0, t0[15:0]} : 32'd0;

    // ------------------------------------------------------------------
    // Descriptors
    // Not every bit of a descriptor or of EFLAGS is looked at
    /* verilator lint_off UNUSEDSIGNAL */
    logic [63:0] gate, csd, ssd;
    logic [15:0] nsel, nss;                      // selectors to load
    logic [31:0] neip, nesp, nfl;
    logic [1:0]  ncpl;
    logic        inner, outer;                   // the stack changes
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [31:0] dbase(input logic [63:0] d);
        return {d[63:56], d[39:16]};
    endfunction
    function automatic logic [31:0] dlim(input logic [63:0] d);
        return d[55] ? {d[51:48], d[15:0], 12'hfff} : {12'b0, d[51:48], d[15:0]};
    endfunction
    function automatic logic [3:0] dattr(input logic [63:0] d);
        return d[43] ? {d[54], 2'b00, d[41]} : {d[54], d[42], d[41], 1'b1};
    endfunction
    function automatic logic in_table(input logic [15:0] s);
        return {16'b0, s[15:3], 3'b111} <= (s[2] ? ldt_limit : {16'b0, gdt_limit});
    endfunction
    function automatic logic [31:0] descriptor(input logic [15:0] s);
        return (s[2] ? ldt_base : gdt_base) + {16'b0, s[15:3], 3'b0};
    endfunction
    function automatic logic [31:0] sel_err(input logic [15:0] s, input logic ext);
        return {16'b0, s[15:2], 1'b0, ext};
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    logic ext;                                   // the fault comes while delivering an exception
    assign ext = dlv && !swi && !(hw && vec == 1);                    // also set for a hardware interrupt

    // Frame to push, deepest first: SS, ESP, EFLAGS, CS, EIP, error code
    logic [2:0]  pi;                             // next of them
    logic        perr;
    logic [31:0] pword;
    logic [31:0] eflags;
    // V3 6.2-6.4. Buffer the incoming TSS before changing task ownership.
    // Index 0 is CR3, 1..2 are EIP and flags, 3..10 are the integer
    // registers, 11..16 the segment selectors, 17 LDTR and 18 the trap bit.
    typedef enum logic [1:0] {TK_JUMP, TK_CALL, TK_INT, TK_RETURN} task_kind_t;
    task_kind_t task_kind;
    logic [4:0] ti;
    logic [2:0] tsi;
    logic [31:0] incoming [19];
    logic [31:0] new_base, new_limit, saved_value, task_ip, task_flags;
    logic [7:0] tr_access, new_access;
    logic [15:0] task_sel;
    logic new32, task_nested, task_error, task_probe;
    function automatic logic [31:0] task_offset(input logic format32, input logic [4:0] i);
        if (format32) return 32'd28 + (32'(i) << 2);
        return i == 17 ? 32'd42 : 32'd12 + (32'(i) << 1);
    endfunction
    assign task_nested = task_kind == TK_CALL || task_kind == TK_INT;
    assign task_ip = task_kind == TK_INT && !swi ? reip : rnext;
    assign task_flags = incoming[2] | (task_nested ? 32'h4000 : 32'd0);
    assign task_sel = sel[tsi];
    always_comb begin
        case (ti)
            1: saved_value = task_ip;
            2: saved_value = eflags & (task_kind == TK_RETURN ? 32'hffffbfff : 32'hffffffff);
            3: saved_value = eax;
            4: saved_value = ecx;
            5: saved_value = edx;
            6: saved_value = ebx;
            7: saved_value = esp;
            8: saved_value = ebp;
            9: saved_value = esi;
            10: saved_value = edi;
            default: saved_value = {16'd0, sel[3'(ti - 11)]};
        endcase
    end

    logic [15:0] real_flags;
    logic [16:0] redirect_offset;
    assign redirect_offset = {1'b0, mrd[15:0]} - 17'd32 + 17'(vec[7:3]);
    assign real_flags = vm && virtual_if ?
                        {eflags[15:14], 2'b11, eflags[11:10], eflh[5], eflags[8:0]} : eflags[15:0];
    // Gate width selects frame slots. SS.B independently selects SP or ESP.
    // Validate the entire frame before the first push or accessed-bit write.
    logic via_call, via_jump;
    logic [4:0] params;
    logic [7:0] param_bytes, frame_bytes;
    logic [31:0] arg_off;
    assign via_call = !dlv && sop == SY_CALLF;
    assign via_jump = !dlv && sop == SY_JMPF;
    assign param_bytes = inner && via_call ? 8'(gate[36:32]) << (gate[43] ? 2 : 1) : 0;
    assign arg_off = (32'(params) - 1) << (gate[43] ? 2 : 1);
    logic push32;
    logic [31:0] frame_start;
    assign frame_bytes = via_call ? param_bytes + ((inner ? 8'd4 : 8'd2) << (gate[43] ? 2 : 1)) :
                         ((vm ? 8'd9 : inner ? 8'd5 : 8'd3) + 8'(!swi && !hw && has_err(vec))) << (gate[43] ? 2 : 1);
    assign frame_start = ((inner ? nesp : esp) - 32'(frame_bytes)) & (push32 ? 32'hffffffff : 32'hffff);
    logic [1:0] vm_index;
    logic [3:0][15:0] vm_sel;
    logic [15:0] vm_word;
    // GS, FS, DS and ES precede the ordinary ring transition frame.
    always_comb case (vm_index)
        0: vm_word = sel[5];
        1: vm_word = sel[4];
        2: vm_word = sel[3];
        default: vm_word = sel[0];
    endcase
    logic [31:0] push_sp;
    assign push32 = inner ? ssd[54] : ss32;
    assign push_sp = nesp - (gate[43] ? 32'd4 : 32'd2);
    always_comb begin
        eflags = sys.efl;
        {eflags[11], eflags[7], eflags[6], eflags[4], eflags[2], eflags[0]} = af;
        eflags[10] = df;
    end
    always_comb case (pi)
        0: pword = {16'b0, sel[2]};
        1: pword = esp;
        2: if (via_call) pword = mrd[31:0]; else begin pword = eflags; if (!swi && !hw && vec != 8) pword[16] = 1; end   // RF for faults
        3: pword = {16'b0, sel[1]};
        4: pword = swi || via_call ? rnext : reip;
        default: pword = err;
    endcase

    assign busy = st != IDLE;
    assign init_safe = st inside {IDLE, HALT, SHUT};
    assign stop = st == SHUT;
    assign go = st == DONE;
    assign check_alignment = cr0[18] && eflh[4] && cpl == 3;
    assign cache_req = st == CACHE_WAIT;
    assign cache_wb = rcode == V_WBINVD;
    assign stop_eip = reip;

    logic [15:0] sword;
    logic pending;
    assign pending = |(fsw[10:5] & ~fcw[5:0]);
    assign sword = {pending, fsw[2], fps.top, fsw[1], fsw[3], fsw[0], pending, fsw[4], fsw[10:5]};
    // ------------------------------------------------------------------
    // x87 environment (V2: seven words or doublewords) and registers ST0 to ST7.
    // Keep offset and selector in protected mode, linear address in real mode.
    logic [31:0] fip, fdp;
    logic [15:0] fcs, fds;
    logic [10:0] fop;
    logic [6:3][31:0] pointers, loaded;
    always_comb begin
        pointers = 0;
        pointers[3] = fip; pointers[5] = fdp;
        if (cr0[0]) begin
            pointers[4] = {5'b0, fop, fcs}; pointers[6] = {16'b0, fds};
        end else if (wide) begin
            pointers[4] = {4'b0, fip[31:16], 1'b0, fop}; pointers[6] = {4'b0, fdp[31:16], 12'b0};
        end else begin
            pointers[4] = {16'b0, fip[19:16], 1'b0, fop}; pointers[6] = {16'b0, fdp[19:16], 12'b0};
        end
    end
    logic [2:0]  fi;                             // field or register
    logic        fload, fall;                    // FLDENV, FRSTOR; with the registers
    /* verilator lint_off UNUSEDSIGNAL */
    logic [15:0] ftw, ncw, nsw;                  // not every bit of a word is kept
    /* verilator lint_on UNUSEDSIGNAL */
    logic [63:0] flo;
    logic [31:0] fea, fenv, freg;
    logic [7:0] env_bytes;
    assign env_bytes = (wide ? 8'd28 : 8'd14) + (rcode[4] ? 8'd80 : 8'd0);
    assign fea = base[rseg] + (ra16 ? {16'b0, t0[15:0]} : t0);
    assign fenv = fea + (wide ? {27'b0, fi, 2'b0} : {28'b0, fi, 1'b0});
    assign freg = fea + (wide ? 32'd28 : 32'd14) + {29'b0, fi} * 32'd10;
    logic math_done, math_we;
    logic [2:0] math_slot;
    logic [79:0] math_value;
    // ES and B are recomputed from flags and masks.
    /* verilator lint_off UNUSEDSIGNAL */
    logic [15:0] math_status, restore_status;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0][31:0] integer_regs;
    logic [7:0] math_empty;
    p6_math assist (.clk, .rst_n, .start(st == START && !hw && rcode >= V_MATH && rcode < V_HLT),
        .op(rcode[4:0]), .control(fcw), .status(sword), .empty(fps.empty), .rd(frd),
        .slot(math_slot), .write_slot(math_we), .done(math_done), .wr(math_value),
        .new_status(math_status), .new_empty(math_empty));
`ifdef PENTIUM_II
    logic [21:0] mm_arg;
    wire [2:0] mm_r = mm_arg[12:10];
    wire [2:0] mm_rm = mm_arg[9:7];
    logic [63:0] mm_left, mm_right;
    logic [7:0][63:0] mm_inputs;
    always_comb begin
        mm_inputs = '0;
        mm_inputs[mm_r] = mm_left;
        mm_inputs[mm_rm] = mm_right;
    end
    always_ff @(posedge clk) begin
        if (st == MM_R) mm_left <= frd[63:0];
        if (st == MM_RM) mm_right <= frd[63:0];
    end
    logic [2:0] mm_dst;
    logic [3:0] mm_size;
    logic [4:0] mm_fault;
    logic [79:0] mm_data;
    logic [7:0] mm_empty;
    logic [15:0] mm_status;
    logic mm_store, mm_fp, mm_gpr;
    wire mm_unaligned = |(fea[2:0] & (mm_size[2:0] - 3'd1));
    wire mm_cross = {1'b0, fea[11:0]} + 13'(mm_size) > 13'd4096;
    /* verilator lint_off PINCONNECTEMPTY */
    p2_mmx_exec mmx (
        .opcode(mm_arg[21:14]), .modrm({mm_arg[13] ? 2'b00 : 2'b11, mm_r, mm_rm}),
        .imm({1'b0,mm_arg[6:0]}), .mm(mm_inputs), .gpr(integer_regs[mm_rm]),
        .load_data(mrd), .em(cr0[2]), .ts(cr0[3]), .pending_mf(pending && cr0[5]),
        .retire(st == MM_COMMIT), .status(sword), .empty(fps.empty),
        .recognized(), .fault(mm_fault), .mem_bytes(mm_size), .mem_store(mm_store),
        .fp_we(mm_fp), .gpr_we(mm_gpr), .store_we(), .dst(mm_dst),
        .write_data(mm_data), .next_status(mm_status), .next_empty(mm_empty));
    /* verilator lint_on PINCONNECTEMPTY */
`endif
    assign fsel = fps.map[
`ifdef PENTIUM_II
        st == MM_R ? mm_r : st == MM_RM ? mm_rm : st == MM_COMMIT ? mm_dst :
`endif
        st == MATH ? math_slot : st == FTAG ? fi : (fload ? nsw[13:11] : fps.top) + fi];
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [1:0] tag_of(input logic [79:0] x);
    /* verilator lint_on UNUSEDSIGNAL */
        if (x[78:0] == 0) return 2'd1;
        if (x[78:64] == 0 || x[78:64] == 15'h7fff || !x[63]) return 2'd2;
        return 2'd0;
    endfunction
    logic [31:0] fword;                          // field `fi` as it is stored
    assign fword = fi == 0 ? 32'(fcw) : fi == 1 ? 32'(sword) : fi == 2 ? 32'(ftw) : pointers[fi];
    always_ff @(posedge clk) begin
        if (fp_ip_we) begin
            fip <= cr0[0] ? fp_ip : fp_ip + base[1]; fcs <= sel[1]; fop <= fp_op;
        end
        if (fp_dp_we) begin
            fdp <= cr0[0] ? fp_dp : fp_dp + base[fp_seg]; fds <= sel[fp_seg];
        end
        if (st == FEND && fload) begin
            fcs <= loaded[4][15:0]; fds <= loaded[6][15:0];
            fop <= !cr0[0] ? loaded[4][10:0] : wide ? loaded[4][26:16] : 0;
            if (cr0[0]) begin
                fip <= wide ? loaded[3] : 32'(loaded[3][15:0]);
                fdp <= wide ? loaded[5] : 32'(loaded[5][15:0]);
            end else begin
                fip <= {wide ? loaded[4][27:12] : 16'(loaded[4][15:12]), loaded[3][15:0]};
                fdp <= {wide ? loaded[6][27:12] : 16'(loaded[6][15:12]), loaded[5][15:0]};
            end
        end
        if (math_done) begin
            fip <= cr0[0] ? reip : reip + base[1]; fcs <= sel[1]; fop <= {6'b001111, rcode[4:0]};
        end
        if ((!rst_n && !warm) || fsw_init) begin fip <= 0; fdp <= 0; fop <= 0; fcs <= 0; fds <= 0; end
    end
    assign fpwe =
`ifdef PENTIUM_II
        mm_fp ||
`endif
        math_we || (st == FREGH && fload);
    assign fpd =
`ifdef PENTIUM_II
        mm_fp ? mm_data :
`endif
        math_we ? math_value : {mrd[15:0], flo};
    assign fsw_we =
`ifdef PENTIUM_II
        st == MM_COMMIT ||
`endif
        math_done || (st == FEND && fload);
    assign restore_status =
`ifdef PENTIUM_II
        st == MM_COMMIT ? mm_status :
`endif
        math_done ? math_status : nsw;
    assign fsw_d = {restore_status[5:0], restore_status[6], restore_status[9],
                    restore_status[14], restore_status[10], restore_status[8]};
    assign fps_we = fsw_we;
    assign fps_top = restore_status[13:11];
    always_comb for (int i = 0; i < 8; i++) fps_empty[i] =
`ifdef PENTIUM_II
        st == MM_COMMIT ? mm_empty[i] :
`endif
        math_done ? math_empty[i] : ftw[2*i +: 2] == 2'b11;

    // Where things are written
    // V3 4.10. Only conforming code bypasses the visibility test.
    // Presence and the accessed bit do not affect these queries.
    logic query_ok, query_valid, visible_desc;
    assign query_valid = t0[15:2] != 0 && in_table(t0[15:0]);
    assign visible_desc = (&mrd[44:42]) || (cpl <= mrd[46:45] && t0[1:0] <= mrd[46:45]);
    always_comb begin
        query_ok = query_valid && visible_desc;
        case (rcode)
            V_VERR: query_ok &= mrd[44] && (!mrd[43] || mrd[41]);
            V_VERW: query_ok &= mrd[44] && !mrd[43] && mrd[41];
            V_LAR: query_ok &= mrd[44] || mrd[43:40] inside {1, 2, 3, 4, 5, 9, 11, 12};
            default: query_ok &= mrd[44] || mrd[43:40] inside {1, 2, 3, 9, 11};
        endcase
    end
    logic [31:0] bound_index;
    assign integer_regs = {edi, esi, ebp, esp, ebx, edx, ecx, eax};
    assign bound_index = integer_regs[rdst[2:0]];
    logic done_int, done_ret;
    assign done_int = st == COMMIT;
    assign done_ret = st == RET || st == VMGS;
    always_comb begin
        reg_we = 0; reg_w16 = 0; reg_r = 5'd4; reg_d = nesp; fl_we = 0;
        fl = {nfl[11], nfl[7], nfl[6], nfl[4], nfl[2], nfl[0]}; df_d = nfl[10];
        if (done_int || done_ret || st == RDONE) reg_we = 1;
        fsw_clex = 0; fsw_init = 0;
        if (st == FEND && !fload && fall) fsw_init = 1;
        if (st == START && !hw && rcode[9:8] == 2'b01 && sop == 0 && !rcode[7]) begin
            if (sf == SX_FSTSW) begin
                reg_we = 1; reg_w16 = 1; reg_r = 5'd0; reg_d = {16'b0, sword};
            end
            fsw_clex = sf == SX_FNCLEX;
            fsw_init = sf == SX_FNINIT;
        end
        if (done_ret && sop == SY_IRET && !hw) fl_we = 1;
        if (st == SEGC && sop == 0 && sf == SX_POPF) begin
            reg_we = 1; reg_d = spv(osize); fl_we = 1;
            fl = {t0[11], t0[7], t0[6], t0[4], t0[2], t0[0]}; df_d = t0[10];
        end
        if (st == SEGC && sop == SY_POPSR) begin reg_we = 1; reg_d = spv(osize); end
        if (st == SEGC && sop == SY_LSEG) begin reg_we = 1; reg_r = rdst; reg_d = t0; reg_w16 = !wide; end
        if (st == FARC && sop == SY_CALLF) reg_we = 1;
        if (st == T_REGS) begin
            reg_we = 1; reg_r = ti - 3; reg_d = incoming[ti]; fl_we = ti == 3;
        end
        if (st == T_END && task_error) reg_we = 1;
        if (st == IO_INDEX) begin
            reg_we = 1; reg_r = io_write ? 6 : 7; reg_w16 = ra16;
            reg_d = df ? io_offset - 32'(io_bytes) : io_offset + 32'(io_bytes);
        end
        if (st == IO_COUNT) begin
            reg_we = 1; reg_r = 1; reg_w16 = ra16; reg_d = io_count - 1;
        end
        if (io_v && io_ready && !io_write && !io_string) begin
            reg_we = 1; reg_r = 0;
            reg_d = io_size == 0 ? {eax[31:8], io_rdata[7:0]} :
                    io_size == 1 ? {eax[31:16], io_rdata[15:0]} : io_rdata;
        end
        if (st == START && !hw && (rcode == V_SMSW ||
            (protected_segments && (rcode == V_SLDT || rcode == V_STR)))) begin
            reg_we = 1; reg_r = rdst; reg_w16 = !wide; reg_d = descriptor_value[31:0];
        end
        if (st == QUERY) begin
            fl_we = 1; fl = af; fl[3] = query_ok; df_d = df;
            reg_we = query_ok && (rcode == V_LAR || rcode == V_LSL);
            reg_r = rdst; reg_w16 = !wide;
            reg_d = rcode == V_LAR ? mrd[63:32] & 32'h00f0ff00 : dlim(mrd);
        end
`ifdef PENTIUM_II
        if (st == START && !hw && rcode == V_SEP && !sep_fault) begin
            reg_we = 1; reg_d = sep_exit ? ecx : sep_esp;
        end
        if (mm_gpr) begin
            reg_we = 1; reg_r = {2'b0, mm_dst}; reg_d = mm_data[31:0];
        end
`endif
        if (st == CPU_WRITE) begin
            reg_we = 1; reg_r = {3'b0, cpu_reg}; reg_d = cpu_data[cpu_reg];
        end
        if (st == START && !hw && rcode[9:3] == V_FROM_DR[9:3] && !dr7[13] && !dr_alias_fault && cpl == 0) begin
            reg_we = 1; reg_r = rdst;
            reg_d = rcode[2] ? (rcode[0] ? dr7 : dr6) : dr[rcode[1:0]];
        end
        if (st == START && sop == SY_MOVFCR && rcode[9:7] == 3'b010 && cpl == 0 && sf inside {3'd0, 3'd2, 3'd3, 3'd4}) begin
            reg_we = 1; reg_r = rdst;
            reg_d = sf == 0 ? cr0 : sf == 2 ? cr2 : sf == 3 ? cr3 : cr4;
        end
    end

    logic [31:0] gsel;                           // address of a descriptor in the GDT
    assign gsel = descriptor(nsel);
    // V2 CALL and INT: TR selects the stack record format, independently
    // of the gate width and the B bit of the destination stack.
    logic [31:0] stack_record;
    logic [15:0] stack_selector;
    assign stack_record = tss32 ? 4 + {27'b0, ncpl, 3'b0} : 2 + {28'b0, ncpl, 2'b0};
    assign stack_selector = tss32 ? mrd[47:32] : mrd[31:16];

    always_ff @(posedge clk) begin
        // Access memory, then go on at `after`
        `define ACCESS(addr, n, write, data, sup, after) \
            begin ma <= addr; mlen <= n; mwr <= write; mwd <= data; msup <= sup; mdone <= 0; mrd <= '0; ret <= after; st <= MT; end
        // An exception found here: of a system instruction, or during a delivery
        `define RAISE(v, e) \
            begin \
                if (dlv && !swi && !hw && vec == 8) begin st <= SHUT; stop_vector <= 8; end \
                else begin \
                    if (dlv && !swi && !hw && ((contributory(vec) && contributory(v)) || (vec == 14 && (contributory(v) || (v) == 8'd14)))) \
                        begin vec <= 8; err <= 0; end \
                    else begin vec <= v; err <= e; end \
                    swi <= 0; hw <= 0; dlv <= 1; st <= real_ ? RINT : GATE; \
                end \
            end
        // A task switch can touch several descriptors. Keep ownership
        // through the sequence, releasing on delivery restart or exit.
        if (st inside {GATE, RINT, DONE, SHUT, IDLE}) descriptor_lock <= 0;
        nmi_q <= nmi;
        if (nmi && !nmi_q) nmi_pend <= 1;
        // A single instruction may retire over several cycles. Accumulate
        // matches only from committed accesses and drop them on a fault.
        data_partial <= data_partial | data_match;
        if (io_v && io_ready) data_partial <= io_match;
        if (retired || (st == DONE && ev == 1)) begin
            data_pending <= data_partial | data_match;
            data_partial <= 0;
        end
        if (dlv || (st == IDLE && fault && code[9:8] != 2'b01)) data_partial <= 0;
        // The trap belongs to the instruction which started with TF set.
        // Take it at the actual successor, even across a misprediction.
        // Preserve restart suppression across REP iterations. An interrupt
        // here must save RF in its frame. A taken string exit completes
        // the instruction even when EXZ precedes the last micro-op.
        if (retired) begin eflh[2] <= rep_more; sti_shadow <= 0; step_pending <= tf && (!btf || branch_taken); end
        if (st == DONE) switching <= 0;
        if (st == DONE && ev == 1 && !sti_shadow && !switching) step_pending <= step_before && (!btf || far_transfer);
        if (delivered && ev_vec != 1 && btf && step_before) step_pending <= 1;
        if (st == IDLE && (take || fault)) step_before <= tf;
        if (st == DONE && ev == 1 && !switching && rcode != (V_SYS | 10'(SY_IRET)))
            eflh[2] <= io_string && io_rep && go_la == base[1] + reip;
        ev <= 0; forget <= 0; tlb_flush <= 0; tlb_flush_all <= 0; tlb_inv <= 0;
        case (st)
            IDLE: if (take) begin
                err <= 0; rcode <= 10'h3ff;
                reip <= eip; dlv <= 1; swi <= 0; hw <= 1; st <= DRAIN; sti_shadow <= 0;
                if (mc_pending) vec <= 8'd18;
                else if (task_trap) begin
                    vec <= 8'd1; task_trap <= 0; dr6[15] <= 1;
                end else if (step_pending || |data_pending) begin
                    vec <= 8'd1; step_pending <= 0; data_pending <= 0;
                    dr6[3:0] <= data_pending;
                    if (step_pending) dr6[14] <= 1;
                end
                else if (nmi_req) begin vec <= 8'd2; nmi_pend <= 0; nmi_blk <= 1; end
                else if (intr_req) begin
                    if (intr_ready) vec <= intr_vec;
                    else st <= INTA_WAIT;
                end
                // Instruction breakpoints are faults. Use the exception
                // path so RF is set in the saved flags for the retry.
                else begin rcode <= 10'd1; hw <= 0; dr6[3:0] <= debug_match; end
            end else if (fault && (cr0[0] || real_ || (code[9:8] == 2'b01 && code[7:0] != 0))) begin
                sti_shadow <= 0; hw <= 0;
                io_port <= code[3] ? edx[15:0] : {8'b0, port_imm};
                rcode <= code; reip <= eip; rnext <= next; rdst <= dst; wide <= osz == 2; rseg <= oseg; ra16 <= a16; dlv <= 0; swi <= 0; st <= DRAIN;
`ifdef PENTIUM_II
                if (code == V_SEP) sep_exit <= port_imm[0];
                if (code == V_MMX) mm_arg <= mmx_arg;
`endif
                io_rep <= port_imm[0]; int_imm <= port_imm[0];
                if (code[9:4] == V_STRIO[9:4] && code[3]) begin
                    rseg <= code[2] ? port_imm[4:2] : 3'd0;
                    ra16 <= port_imm[1];
                end
                if (code == V_BOUND) begin
                    rdst <= {2'b0, port_imm[6:4]}; wide <= port_imm[3]; rseg <= port_imm[2:0];
                end
                if (code == V_LAR || code == V_LSL) begin
                    rdst <= {2'b0, port_imm[2:0]}; wide <= port_imm[3];
                end
                if (code[9:4] == V_SLDT[9:4] && |code[3:0]) begin
                    rseg <= port_imm[2:0]; wide <= port_imm[3];
                end
                if (code == {2'b0, 8'd14}) begin cr2 <= f_cr2; pf_err <= f_err; end
            end
            DRAIN: if (sb_empty) begin st <= START; forget <= 1; end
            START: if (hw) st <= real_ ? RINT : GATE;
                   else case (rcode[9:8])
                2'b00: begin                     // an exception
                    vec <= rcode[7:0]; dlv <= 1; st <= real_ ? RINT : GATE;
                    err <= rcode[7:0] == 14 ? {28'b0, pf_err} : 32'd0;
                end
                2'b11: if (vm && int_imm && cr4[0] && tss32 && tr_limit >= 103) begin
                           vec <= rcode[7:0]; swi <= 1; err <= 0;
                           `ACCESS(tr_base + 102, 4'd2, 1'b0, 64'd0, 1'b1, VM_MAP)
                       end else if (vm && int_imm && iopl != 3) `RAISE(8'd13, 32'd0)
                       else begin vec <= rcode[7:0]; swi <= 1; dlv <= 1; err <= 0; st <= real_ ? RINT : GATE; end
                2'b10: if (cpl != 0) `RAISE(8'd13, 32'd0) else st <= HALT;
                default: begin                   // system instructions
                    st <= DONE; go_la <= base[1] + rnext; ev <= 1; ev_eip <= reip;
                    if (rcode >= V_MATH) begin ev <= 0; st <= MATH; end
`ifdef PENTIUM_II
                    else if (rcode == V_SEP) begin
                        if (sep_fault) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                        else begin
                            // Fixed flat caches, independent of the GDT and LDT.
                            sel[1] <= sep_target; sel[2] <= sep_target + 16'd8;
                            base[1] <= 0; base[2] <= 0; slim[1] <= '1; slim[2] <= '1;
                            sattr[1] <= 4'b1001; sattr[2] <= 4'b1011;
                            sconf[1] <= 0; sconf[2] <= 0; cs32 <= 1; ss32 <= 1;
                            sdpl[1] <= sep_target[1:0]; sdpl[2] <= sep_target[1:0];
                            cpl <= sep_target[1:0]; go_la <= sep_exit ? edx : sep_eip;
                            if (!sep_exit) begin ifl <= 0; eflh[3] <= 0; end
                        end
                    end
                    else if (rcode == V_MMX) begin ev <= 0; st <= MM_R; end
`endif
                    else if (io_string && io_rep && io_count == 0) ;
                    else if (io_string || (rcode[9:4] == V_IO[9:4] && |rcode[1:0])) begin
                        ev <= 0;
                        if (!cr0[0] || (!vm && cpl <= iopl)) st <= io_string ? IO_MEM : IO_ACCESS;
                        else if (!tss32 || tr_limit < 103) `RAISE(8'd13, 32'd0)
                        else `ACCESS(tr_base + 102, 4'd2, 1'b0, 64'd0, 1'b1, IO_MAP)
                    end
                    else if (rcode[9:4] == V_SLDT[9:4] && |rcode[3:0]) begin
                        if (!protected_segments && rcode[2:0] inside {3'd1, 3'd2}) begin
                            ev <= 0; `RAISE(8'd6, 32'd0)
                        end else if (rcode == V_LMSW) begin
                            if (cpl != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                            else cr0[3:0] <= {t0[3:1], cr0[0] | t0[0]};
                        end else if (rcode[3]) begin
                            ev <= 0;
                            if (seg_fault(table_offset, slim[rseg], sattr[rseg], 1, 8'(descriptor_bytes)))
                                `RAISE(rseg == 2 ? 8'd12 : 8'd13, 32'd0)
                            else `ACCESS(fea, descriptor_bytes, 1'b1, {16'b0, descriptor_value}, cpl != 3, DTR)
                        end
                    end
                    else if (rcode[9:4] == V_FROM_DR[9:4]) begin
                        if (dr_alias_fault) begin ev <= 0; `RAISE(8'd6, 32'd0) end
                        else if (dr7[13]) begin
                            dr7[13] <= 0; dr6[13] <= 1; ev <= 0; `RAISE(8'd1, 32'd0)
                        end else if (cpl != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                        else if (rcode[3]) begin
                            if (!rcode[2]) dr[rcode[1:0]] <= t0;
                            else if (!rcode[0]) dr6 <= (t0 & 32'h0000e00f) | 32'hffff0ff0;
                            else dr7 <= (t0 & 32'hffff23ff) | 32'h400;
                        end
                    end
                    else if (rcode == V_INTO) begin
                        if (af[F_OF]) begin
                            ev <= 0; vec <= 4; swi <= 1; dlv <= 1; err <= 0; st <= real_ ? RINT : GATE;
                        end
                    end else if (rcode == V_BOUND) begin
                        ev <= 0;
                        if (seg_fault(table_offset, slim[rseg], sattr[rseg], 0, wide ? 8'd8 : 8'd4))
                            `RAISE(rseg == 2 ? 8'd12 : 8'd13, 32'd0)
                        else `ACCESS(fea, wide ? 4'd8 : 4'd4, 1'b0, 64'd0, cpl != 3, BOUNDS)
                    end
                    else if (rcode == V_INVD || rcode == V_WBINVD) begin
                        ev <= 0;
                        if (cpl != 0) `RAISE(8'd13, 32'd0)
                        else st <= CACHE_WAIT;
                    end
                    else if (rcode inside {[V_VERR:V_LSL]}) begin
                        ev <= 0;
                        if (!protected_segments) `RAISE(8'd6, 32'd0)
                        else if (!query_valid) st <= QUERY;
                        else `ACCESS(descriptor(t0[15:0]), 4'd8, 1'b0, 64'd0, 1'b1, QUERY)
                    end
                    else if (rcode inside {[V_CPUID:V_RDPMC]}) begin
                        if (cpu_gp) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                        else if (rcode != V_WRMSR) begin
                            cpu_data <= cpu_result; cpu_reg <= 0; ev <= 0; st <= CPU_WRITE;
                        end
                    end else if (sop == 0 && rcode[7]) begin
                        ev <= 0; fi <= 0; fload <= rcode[5]; fall <= rcode[4];
                        if (seg_fault(fea - base[rseg], slim[rseg], sattr[rseg], !rcode[5], env_bytes))
                            `RAISE(rseg == 2 ? 8'd12 : 8'd13, 32'd0)
                        else st <= rcode[5] ? FENV : FTAG;
                    end else if (sop == 0 && sf == SX_POPF) begin
                        ev <= 0;
                        if (vm && virtual_if && (t0[8] || (eflh[6] && t0[9]))) `RAISE(8'd13, 32'd0)
                        else st <= SEGC;
                    end
                    else if (sop == 0 && sf == SX_FLDCW) fcw <= (t0[15:0] & 16'h1f3f) | 16'h0040;
                    else if (sop == 0 && sf == SX_FNINIT) fcw <= 16'h037f;
                    else if (sop == 0 && (sf == SX_FSTSW || sf == SX_FNCLEX)) ;
                    else if (sop == 0 && sf == SX_CLTS) begin
                        if (cpl != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                        else cr0[3] <= 0;
                    end
                    else if (sop == 0 && sf == SX_FSTSWM) begin
                        ev <= 0;
                        if (seg_fault(fea - base[rseg], slim[rseg], sattr[rseg], 1, 8'd2))
                            `RAISE(rseg == 2 ? 8'd12 : 8'd13, 32'd0)
                        else `ACCESS(fea, 4'd2, 1'b1, {48'b0, sword}, cpl != 3, SEGC)
                    end
                    else if (sop == 0) begin st <= SHUT; stop_vector <= 32'h100; ev <= 0; end
                    else if (sop inside {SY_CLI, SY_STI}) begin
                        if (virtual_if) begin
                            if (sop == SY_STI && eflh[6]) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                            else eflh[5] <= sop == SY_STI;
                        end else if (cpl > iopl) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                        else begin ifl <= sop == SY_STI; if (sop == SY_STI && !ifl) sti_shadow <= 1; end
                    end else if (sop inside {[SY_MOVTCR:SY_LTR]} && cpl != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                    else case (sop)
                        SY_IRET: begin
                            ev <= 0; dlv <= 0;
                            if (vm && iopl != 3 && (!cr4[0] || wide)) `RAISE(8'd13, 32'd0)
                            else if (protected_segments && eflags[14]) begin
                                task_kind <= TK_RETURN;
                                if (tr_sel[15:3] == 0) `RAISE(8'd10, 32'd0)
                                else `ACCESS(tr_base, 4'd2, 1'b0, 64'd0, 1'b1, T_BACK)
                            end else if (!cr0[0] && !real_) begin st <= SHUT; stop_vector <= 32'h100; end
                            else if (stack_fault(0, wide ? 8'd12 : 8'd6, 0)) `RAISE(8'd12, 32'd0)
                            else `ACCESS(stk(32'd0), wide ? 4'd8 : 4'd4, 1'b0, 64'b0, cpl != 3, POPC)
                        end
                        SY_RETF: begin
                            ev <= 0;
                            if (stack_fault(0, wide ? 8'd8 : 8'd4, 0)) `RAISE(8'd12, 32'd0)
                            else `ACCESS(stk(32'd0), wide ? 4'd8 : 4'd4, 1'b0, 64'b0, cpl != 3, POPC)
                        end
                        SY_MOVSR, SY_POPSR: begin ev <= 0; tgt <= sf; nsel <= t0[15:0]; st <= SEG; end
                        SY_LSEG: begin ev <= 0; tgt <= sf; nsel <= t1[15:0]; st <= SEG; end
                        SY_JMPF, SY_CALLF: begin ev <= 0; nsel <= t1[15:0]; neip <= wide ? t0 : {16'b0, t0[15:0]}; st <= FAR; end
                        SY_MOVTCR: case (sf)
                            0: if ((t0[31] && !t0[0]) || (t0[29] && !t0[30])) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                               else begin cr0 <= (t0 & 32'he005003f) | 32'h10; tlb_flush_all <= 1; end
                            2: cr2 <= t0;
                            3: begin cr3 <= t0 & 32'hfffff018 | (cr4[5] ? t0 & 32'hfe0 : 32'b0); tlb_flush <= 1; end
                            4: if ((t0 & ~32'h000001ff) != 0) begin ev <= 0; `RAISE(8'd13, 32'd0) end
                               else begin cr4 <= t0; tlb_flush_all <= 1; end
                            default: begin ev <= 0; `RAISE(8'd6, 32'd0) end
                        endcase
                        SY_MOVFCR: if (!(sf inside {3'd0, 3'd2, 3'd3, 3'd4})) begin ev <= 0; `RAISE(8'd6, 32'd0) end
                        SY_INVLPG: begin tlb_inv <= 1; inv_la <= base[sf] + table_offset; end
                        SY_LGDT, SY_LIDT: begin
                            ev <= 0;
                            if (seg_fault(table_offset, slim[sf], sattr[sf], 0, 8'd6)) `RAISE(sf == 2 ? 8'd12 : 8'd13, 32'd0)
                            else `ACCESS(base[sf] + table_offset, 4'd6, 1'b0, 64'b0, cpl != 3, DTR)
                        end
                        SY_LTR: begin
                            ev <= 0; nsel <= t0[15:0];
                            if (sf == 1 && t0[15:2] == 0) begin ldt_sel <= t0[15:0]; ldt_limit <= 0; ev <= 1; end
                            else if (t0[15:2] == 0 || t0[2] || !in_table(t0[15:0])) `RAISE(8'd13, sel_err(t0[15:0], 1'b0))
                            else `ACCESS(gdt_base + {16'b0, t0[15:3], 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, sf == 1 ? LDTR : TRD)
                        end
                        default: begin st <= SHUT; stop_vector <= 32'h100; ev <= 0; end
                    endcase
                end
            endcase

            // EAX, ECX, EDX, EBX for CPUID. Other reads write EDX:EAX.
            // V2, I/O permission bit map. A port can span two permission bytes. The second
            // byte must be within the TSS even for a single-byte access.
            IO_MAP: if (32'(bitmap_offset) + 1 > tr_limit) `RAISE(8'd13, 32'd0)
                    else `ACCESS(tr_base + 32'(bitmap_offset), 4'd2, 1'b0, 64'd0, 1'b1, IO_BITS)
            IO_BITS: if (|(mrd[15:0] & port_mask)) `RAISE(8'd13, 32'd0)
                     else st <= io_string ? IO_MEM : IO_ACCESS;
            IO_MEM: begin
                if (seg_fault(io_offset, slim[rseg], sattr[rseg], !io_write, 8'(io_bytes)))
                    `RAISE(rseg == 2 ? 8'd12 : 8'd13, 32'd0)
                else if (io_write) `ACCESS(base[rseg] + io_offset, io_bytes, 1'b0, 64'd0, cpl != 3, IO_ACCESS)
                else st <= IO_ACCESS;
            end
            IO_ACCESS: if (io_ready) begin
                if (!io_string) begin ev <= 1; st <= DONE; end
                else if (io_write) st <= IO_INDEX;
                else `ACCESS(base[rseg] + io_offset, io_bytes, 1'b1, {32'd0, io_rdata}, cpl != 3, IO_INDEX)
            end
            // Commit the index and counter only after the transfer. Restart
            // the same instruction between iterations for precise interrupts.
            IO_INDEX: if (io_rep) st <= IO_COUNT;
                      else begin ev <= 1; st <= DONE; end
            IO_COUNT: begin
                if (io_count != 1) go_la <= base[1] + reip;
                ev <= 1; st <= DONE;
            end
`ifdef PENTIUM_II
            MM_R: st <= MM_RM;
            MM_RM: st <= MM_ACCESS;
            MM_ACCESS: begin
                if (mm_fault != 0) `RAISE({3'b0,mm_fault}, 32'd0)
                else if (mm_size == 0) st <= MM_COMMIT;
                else if (seg_fault(table_offset, slim[rseg], sattr[rseg], mm_store, 8'(mm_size)))
                    `RAISE(rseg == 2 ? 8'd12 : 8'd13, 32'd0)
                else if ((cr0[31] && mm_cross) || (check_alignment && mm_unaligned)) begin
                    // ASSUMPTION: translations remain stable through the transfer.
                    // Probe both pages before modifying either one. Resolve
                    // translation faults before the alignment check.
                    task_probe <= 1;
                    `ACCESS(fea, mm_size, mm_store, 64'd0, cpl != 3, MM_CHECK)
                end else `ACCESS(fea, mm_size, mm_store, mm_data[63:0], cpl != 3, MM_COMMIT)
            end
            MM_CHECK: begin
                task_probe <= 0;
                if (check_alignment && mm_unaligned) `RAISE(8'd17, 32'd0)
                else `ACCESS(fea, mm_size, mm_store, mm_data[63:0], cpl != 3, MM_COMMIT)
            end
            MM_COMMIT: begin ev <= 1; st <= DONE; end
`endif
            MATH: if (math_done) begin ev <= 1; st <= DONE; end
            BOUNDS: if (wide ? ($signed(bound_index) < $signed(mrd[31:0]) ||
                                 $signed(bound_index) > $signed(mrd[63:32])) :
                                ($signed(bound_index[15:0]) < $signed(mrd[15:0]) ||
                                 $signed(bound_index[15:0]) > $signed(mrd[31:16])))
                        `RAISE(8'd5, 32'd0)
                    else begin ev <= 1; st <= DONE; end
            CACHE_WAIT: if (cache_done) begin ev <= 1; st <= DONE; end
            QUERY: begin ev <= 1; st <= DONE; end
            CPU_WRITE: if (cpu_reg == (rcode == V_CPUID ? 3 : 2)) begin
                ev <= 1; st <= DONE;
            end else cpu_reg <= cpu_reg + (rcode == V_CPUID ? 2'd1 : 2'd2);

            HALT: if (mc_pending || intr_req || nmi_req) begin
                reip <= rnext; dlv <= 1; swi <= 0; hw <= 1; err <= 0; st <= real_ ? RINT : GATE;
                if (mc_pending) vec <= 8'd18;
                else if (task_trap) begin
                    vec <= 8'd1; task_trap <= 0; dr6[15] <= 1;
                end else if (step_pending || |data_pending) begin
                    vec <= 8'd1; step_pending <= 0; data_pending <= 0;
                    dr6[3:0] <= data_pending;
                    if (step_pending) dr6[14] <= 1;
                end
                else if (nmi_req) begin vec <= 8'd2; nmi_pend <= 0; nmi_blk <= 1; end
                else if (intr_ready) vec <= intr_vec;
                else st <= INTA_WAIT;
            end
            INTA_WAIT: if (intr_ready) begin
                vec <= intr_vec;
                st <= DRAIN;
            end

            // --------------------------------------------------------------
            // Memory
            MT: if (m_hit) begin
                if (m_fault) begin
                    task_probe <= 0; cr2 <= m_cr2; pf_err <= m_err; forget <= 1;
                    `RAISE(8'd14, {28'b0, m_err})
                end else if (task_probe) begin
                    // Translate the same pieces as the write pass. Discard
                    // the physical address and never assert c_v here.
                    mdone <= mdone + piece;
                    if (mdone + piece == mlen) st <= ret;
                end else begin mpa <= m_pa; st <= MA; end
            end
            MA: if (c_ack) begin
                mrd <= read_word;
                mdone <= mdone + piece;
                if (mdone + piece != mlen) st <= MT;
                else if (recheck_descriptor) begin descriptor_lock <= 1; st <= RECHECK; end
                else st <= ret;
            end
            RECHECK: if (lock_grant) begin mdone <= 0; mrd <= 0; st <= MT; end

            // --------------------------------------------------------------
            // Delivery: gate, code segment, new stack, frame
            GATE: if ({8'b0, vec, 3'b111} > {3'b0, idt_limit}) `RAISE(8'd13, {21'b0, vec, 1'b0, 1'b1, ext})
                  else `ACCESS(idt_base + {21'b0, vec, 3'b0}, 4'd8, 1'b0, 64'b0, 1'b1, GATEC)
            GATEC: begin
                gate <= mrd; nsel <= mrd[31:16]; neip <= {mrd[43] ? mrd[63:48] : 16'b0, mrd[15:0]}; inner <= 0;
                if (mrd[44] || !(mrd[43:40] inside {4'h5, 4'h6, 4'h7, 4'he, 4'hf})) `RAISE(8'd13, {21'b0, vec, 1'b0, 1'b1, ext})
                else if (swi && mrd[46:45] < cpl) `RAISE(8'd13, {21'b0, vec, 3'b010})
                else if (!mrd[47]) `RAISE(8'd11, {21'b0, vec, 1'b0, 1'b1, ext})
                else if (mrd[43:40] == 4'h5) begin task_kind <= TK_INT; st <= T_LOOKUP; end
                else if (mrd[31:18] == 0) `RAISE(8'd13, {31'b0, ext})
                else if (!in_table(mrd[31:16])) `RAISE(8'd13, sel_err(mrd[31:16], ext))
                else `ACCESS(descriptor(mrd[31:16]), 4'd8, 1'b0, 64'b0, 1'b1, CSC)
            end
            CSC: begin
                csd <= mrd;
                if (!mrd[44] || !mrd[43] || mrd[46:45] > cpl || (vm && (mrd[42] || mrd[46:45] != 0)) ||
                    (via_jump && !mrd[42] && mrd[46:45] != cpl)) `RAISE(8'd13, sel_err(nsel, ext))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, ext))
                else begin
                    ncpl <= mrd[42] ? cpl : mrd[46:45];
                    if (!mrd[42] && mrd[46:45] < cpl) begin inner <= 1; st <= TSSR; end
                    else st <= ACC1;
                end
            end
            TSSR: if (stack_record + (tss32 ? 7 : 4) > tr_limit) `RAISE(8'd10, sel_err(tr_sel, ext))
                  else `ACCESS(tr_base + stack_record, tss32 ? 4'd8 : 4'd4, 1'b0, 64'b0, 1'b1, TSSC)
            TSSC: begin
                nesp <= tss32 ? mrd[31:0] : 32'(mrd[15:0]); nss <= stack_selector;
                if (stack_selector[15:2] == 0) `RAISE(8'd10, {31'b0, ext})
                else if (!in_table(stack_selector) || stack_selector[1:0] != ncpl) `RAISE(8'd10, sel_err(stack_selector, ext))
                else `ACCESS(descriptor(stack_selector), 4'd8, 1'b0, 64'b0, 1'b1, SSC)
            end
            SSC: begin
                ssd <= mrd;
                if (!mrd[44] || mrd[43] || !mrd[41] || mrd[46:45] != ncpl) `RAISE(8'd10, sel_err(nss, ext))
                else if (!mrd[47]) `RAISE(8'd12, sel_err(nss, ext))
                else st <= ACC1;
            end
            // The accessed bits of the descriptors
            ACC1: if (param_bytes != 0 && stack_fault(0, param_bytes, 0)) `RAISE(8'd12, 32'd0)
                  else if (!via_jump && seg_fault(frame_start, inner ? dlim(ssd) : slim[2], inner ? dattr(ssd) : sattr[2], 1, frame_bytes))
                      `RAISE(8'd12, inner ? sel_err(nss, ext) : {31'b0, ext})
                  else if (neip > dlim(csd)) `RAISE(8'd13, 32'd0)
                  else begin
                pi <= inner ? 3'd0 : via_call ? 3'd3 : 3'd2;
                params <= gate[36:32]; vm_index <= 0;
                perr <= dlv && !swi && !hw && has_err(vec);
                if (!inner) nesp <= esp;
                if (!csd[40]) `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, csd[47:41], 1'b1}, 1'b1, ACC2)
                else st <= ACC2;
            end
            ACC2: if (inner && !ssd[40]) begin ssd[40] <= 1; `ACCESS(descriptor(nss) + 32'd5, 4'd1, 1'b1, {56'b0, ssd[47:41], 1'b1}, 1'b1, ACC2) end
                  else st <= vm ? VMPUSH : via_jump ? COMMIT : PUSH;
            VMPUSH: begin
                nesp <= push32 ? push_sp : {nesp[31:16], push_sp[15:0]};
                vm_index <= vm_index + 1;
                `ACCESS(dbase(ssd) + (push32 ? push_sp : {16'b0, push_sp[15:0]}),
                        gate[43] ? 4'd4 : 4'd2, 1'b1, {48'b0, vm_word}, 1'b1, vm_index == 3 ? PUSH : VMPUSH)
            end
            // Copy parameters from the old stack in reverse push order.
            ARG: if (params == 0) begin pi <= 3; st <= PUSH; end
                 else `ACCESS(stk(arg_off), gate[43] ? 4'd4 : 4'd2, 1'b0, 64'b0, cpl != 3, PUSH)
            PUSH: if (pi == 6 || (pi == 5 && !perr)) st <= COMMIT;
                  else begin
                      if (via_call && pi == 2) params <= params - 5'd1;
                      else pi <= pi + 3'd1;
                      nesp <= push32 ? push_sp : {nesp[31:16], push_sp[15:0]};
                      `ACCESS((inner ? dbase(ssd) : base[2]) + (push32 ? push_sp : {16'b0, push_sp[15:0]}), gate[43] ? 4'd4 : 4'd2, 1'b1, {32'b0, pword}, ncpl != 3, via_call && (pi == 1 || pi == 2) ? ARG : PUSH)
                  end
            COMMIT: begin
                sel[1] <= {nsel[15:2], ncpl}; base[1] <= dbase(csd); cs32 <= csd[54]; cpl <= ncpl; sdpl[1] <= csd[46:45]; sconf[1] <= csd[42];
                slim[1] <= dlim(csd); sattr[1] <= dattr(csd);
                if (inner) begin slim[2] <= dlim(ssd); sattr[2] <= dattr(ssd); sel[2] <= nss; base[2] <= dbase(ssd); ss32 <= ssd[54]; sdpl[2] <= ncpl; end
                if (vm) for (int s = 0; s < 6; s++) if (s != 1 && s != 2) begin
                    sel[s] <= 0; base[s] <= 0; slim[s] <= 0; sattr[s] <= 0;
                    sdpl[s] <= 0; sconf[s] <= 0;
                end
                if (dlv) begin
                    tf <= 0; eflh[0] <= 0; eflh[2] <= 0; eflh[3] <= 0;
                    if (!gate[40]) ifl <= 0;
                end
                go_la <= dbase(csd) + neip; st <= DONE; dlv <= 0;
                ev <= !dlv ? 2'd1 : hw ? 2'd3 : 2'd2; ev_vec <= vec; ev_err <= err; ev_eip <= swi ? rnext : reip;
            end

            // --------------------------------------------------------------
            // x87: the tags from the register contents, the environment, the registers
            FTAG: begin
                ftw[{fi, 1'b0} +: 2] <= fps.empty[fi] ? 2'b11 : tag_of(frd);
                fi <= fi + 3'd1;
                if (fi == 7) st <= FENV;
            end
            FENV: `ACCESS(fenv, wide ? 4'd4 : 4'd2, !fload, {32'b0, fword}, cpl != 3, FENVD)
            FENVD: begin
                if (fload && fi >= 3) loaded[fi] <= mrd[31:0];
                if (fload && fi == 0) ncw <= mrd[15:0];
                if (fload && fi == 1) nsw <= mrd[15:0];
                if (fload && fi == 2) ftw <= mrd[15:0];
                fi <= fi + 3'd1;
                if (fi != 6) st <= FENV;
                else begin fi <= 0; st <= fall ? FREG : FEND; end
            end
            // ASSUMPTION P26: a fault in the middle of FRSTOR leaves the registers
            // already read; the environment is only taken over at the end
            FREG: `ACCESS(freg, 4'd8, !fload, frd[63:0], cpl != 3, FREGD)
            FREGD: begin flo <= mrd; `ACCESS(freg + 32'd8, 4'd2, !fload, {48'b0, frd[79:64]}, cpl != 3, FREGH) end
            FREGH: begin fi <= fi + 3'd1; st <= fi == 7 ? FEND : FREG; end
            FEND: begin
                if (fload) fcw <= (ncw & 16'h1f3f) | 16'h0040;
                else if (fall) fcw <= 16'h037f;          // FNSAVE initializes
                else fcw <= fcw | 16'h003f;              // FNSTENV masks every exception
                go_la <= base[1] + rnext; st <= DONE; ev <= 1; ev_eip <= reip;
            end

            // Real mode: offset and segment from the table, three words pushed
            // V3 12.4. The software interrupt bitmap precedes the I/O
            // permission map by 32 bytes. Vector entries for a direct
            // virtual interrupt come from linear zero, independent of IDTR.
            VM_MAP: if (mrd[15:0] < 32 || 32'(redirect_offset) > tr_limit)
                        `RAISE(8'd13, 32'd0)
                    else `ACCESS(tr_base + 32'(redirect_offset), 4'd1, 1'b0, 64'd0, 1'b1, VM_ROUTE)
            VM_ROUTE: if (!mrd[6'(vec[2:0])]) begin
                          dlv <= 1;
                          `ACCESS({22'b0, vec, 2'b0}, 4'd4, 1'b0, 64'd0, 1'b0, RPUSH)
                      end else if (iopl != 3) `RAISE(8'd13, 32'd0)
                      else begin dlv <= 1; st <= GATE; end
            RINT: if ({22'b0, vec, 2'b11} > {16'b0, idt_limit}) begin st <= SHUT; stop_vector <= 32'h100; end
                  else `ACCESS(idt_base + {22'b0, vec, 2'b0}, 4'd4, 1'b0, 64'b0, 1'b0, RPUSH)
            RPUSH: if (stack_fault(32'hfffffffa, 8'd6, 1)) `RAISE(8'd12, 32'd0)
                   else begin
                gate <= mrd; nesp <= spv(32'hfffffffa);
                `ACCESS(stk(32'hfffffffa), 4'd6, 1'b1, {16'b0, real_flags, sel[1], swi ? rnext[15:0] : reip[15:0]}, 1'b0, RDONE)
            end
            RDONE: begin
                sel[1] <= gate[31:16]; base[1] <= {12'b0, gate[31:16], 4'b0};
                tf <= 0; eflh[4] <= 0;
                if (vm && virtual_if) eflh[5] <= 0;
                else ifl <= 0;
                go_la <= {12'b0, gate[31:16], 4'b0} + {16'b0, gate[15:0]}; st <= DONE; dlv <= 0;
                ev <= hw ? 2'd3 : 2'd2; ev_vec <= vec; ev_err <= 0; ev_eip <= swi ? rnext : reip;
            end

            // IRET and RETF
            POPC: begin
                neip <= wide ? mrd[31:0] : {16'b0, mrd[15:0]};
                nsel <= wide ? mrd[47:32] : mrd[31:16];
                if (sop == SY_IRET) `ACCESS(stk(osize + osize), wide ? 4'd4 : 4'd2, 1'b0, 64'b0, cpl != 3, RCS)
                else st <= RCS;
            end
            RCS: begin
                nfl <= mrd[31:0]; ncpl <= protected_segments ? nsel[1:0] : cpl; outer <= protected_segments && nsel[1:0] > cpl;
                if (sop == SY_IRET && vm && virtual_if && eflh[6] && mrd[9]) `RAISE(8'd13, 32'd0)
                else if (!protected_segments && neip > slim[1]) `RAISE(8'd13, 32'd0)
                else if (!protected_segments) begin nesp <= spv(frame); st <= RET; end
                else if (sop == SY_IRET && wide && mrd[17] && cpl == 0) begin
                    if (neip > 32'hffff) `RAISE(8'd13, 32'd0)
                    else if (stack_fault(0, 8'd36, 0)) `RAISE(8'd12, 32'd0)
                    else `ACCESS(stk(12), 4'd8, 1'b0, 64'b0, 1'b1, VMSP)
                end
                else if (nsel[15:2] == 0) `RAISE(8'd13, 32'd0)
                else if (!in_table(nsel) || nsel[1:0] < cpl) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else `ACCESS(gsel, 4'd8, 1'b0, 64'b0, 1'b1, ROUT)
            end
            // Finish reading the complete IRETD frame before changing CPL.
            VMSP: begin
                nesp <= mrd[31:0]; vm_sel[2] <= mrd[47:32]; vm_sel[1] <= nsel;
                `ACCESS(stk(20), 4'd8, 1'b0, 64'b0, 1'b1, VMDS)
            end
            VMDS: begin
                vm_sel[0] <= mrd[15:0]; vm_sel[3] <= mrd[47:32];
                `ACCESS(stk(28), 4'd8, 1'b0, 64'b0, 1'b1, VMGS)
            end
            VMGS: begin
                cpl <= 3; cs32 <= 0; ss32 <= 0; nmi_blk <= 0;
                for (int s = 0; s < 6; s++) begin
                    logic [15:0] selector;
                    selector = s == 5 ? mrd[47:32] : s == 4 ? mrd[15:0] : vm_sel[s%4];
                    sel[s] <= selector; base[s] <= {12'b0, selector, 4'b0};
                    slim[s] <= 32'hffff; sattr[s] <= 4'b0011; sdpl[s] <= 3; sconf[s] <= 0;
                end
                tf <= nfl[8]; ifl <= nfl[9]; iopl <= nfl[13:12]; eflh <= nfl[31:14] & 18'hfd;
                go_la <= {12'b0, nsel, 4'b0} + neip; st <= DONE; ev <= 1; ev_eip <= reip;
            end
            ROUT: begin
                csd <= mrd;
                if (!mrd[44] || !mrd[43] || (mrd[42] ? mrd[46:45] > ncpl : mrd[46:45] != ncpl)) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 1'b0))
                else if (!outer && neip > dlim(mrd)) `RAISE(8'd13, 32'd0)
                else if (outer && stack_fault(frame, wide ? 8'd8 : 8'd4, 0)) `RAISE(8'd12, 32'd0)
                else if (outer) `ACCESS(stk(frame), wide ? 4'd8 : 4'd4, 1'b0, 64'b0, cpl != 3, RSS)
                else begin nesp <= spv(frame); st <= RACC1; end
            end
            RSS: begin
                nesp <= (wide ? mrd[31:0] : {16'b0, mrd[15:0]}) + rimm;
                nss <= wide ? mrd[47:32] : mrd[31:16];
                st <= RSSC;
            end
            RSSC: begin
                if (nss[15:2] == 0) `RAISE(8'd13, 32'd0)
                else if (!in_table(nss) || nss[1:0] != ncpl) `RAISE(8'd13, sel_err(nss, 1'b0))
                else `ACCESS(descriptor(nss), 4'd8, 1'b0, 64'b0, 1'b1, RACC1)
            end
            RACC1: begin
                if (outer && ret == RACC1) begin     // the stack descriptor has just been read
                    ssd <= mrd; ret <= RACC2;
                    if (!mrd[44] || mrd[43] || !mrd[41] || mrd[46:45] != ncpl) `RAISE(8'd13, sel_err(nss, 1'b0))
                    else if (!mrd[47]) `RAISE(sop == SY_IRET ? 8'd11 : 8'd12, sel_err(nss, 1'b0))
                    else if (neip > dlim(csd)) `RAISE(8'd13, 32'd0)
                end else if (!csd[40]) begin
                    csd[40] <= 1; `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, csd[47:41], 1'b1}, 1'b1, RACC2)
                end else st <= RACC2;
            end
            RACC2: if (outer && !ssd[40]) begin ssd[40] <= 1; `ACCESS(descriptor(nss) + 32'd5, 4'd1, 1'b1, {56'b0, ssd[47:41], 1'b1}, 1'b1, RACC2) end
                   else if (outer && !csd[40]) begin csd[40] <= 1; `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, csd[47:41], 1'b1}, 1'b1, RACC2) end
                   else st <= RET;
            RET: begin
                sel[1] <= nsel; base[1] <= protected_segments ? dbase(csd) : {12'b0, nsel, 4'b0}; cpl <= ncpl;
                if (protected_segments) begin cs32 <= csd[54]; sdpl[1] <= csd[46:45]; sconf[1] <= csd[42]; slim[1] <= dlim(csd); sattr[1] <= dattr(csd); end
                if (outer) begin
                    sel[2] <= nss; base[2] <= dbase(ssd); ss32 <= ssd[54]; sdpl[2] <= ncpl; slim[2] <= dlim(ssd); sattr[2] <= dattr(ssd);
                    // Data segments that the outer level may not use become null, with
                    // selector 0 (V2, IRET and RET). ASSUMPTION P23: a register that is
                    // already null counts as data of DPL 0 and gets selector 0 too
                    for (int s = 0; s < 6; s++) if (s != 1 && s != 2 && !sconf[s] && sdpl[s] < ncpl) begin sel[s] <= 0; base[s] <= 0; sdpl[s] <= 0; slim[s] <= 0; sattr[s] <= 0; end
                end
                if (sop == SY_IRET) begin
                    nmi_blk <= 0;
                    // What the level before the return may change
                    tf <= nfl[8]; eflh[0] <= nfl[14]; eflh[2] <= wide && nfl[16]; eflh[4] <= nfl[18]; eflh[7] <= nfl[21];
                    if (cpl <= iopl) ifl <= nfl[9];
                    if (vm && virtual_if) eflh[5] <= nfl[9];
                    if (cpl == 0) begin iopl <= nfl[13:12]; eflh[5] <= nfl[19]; eflh[6] <= nfl[20]; end
                    if (!wide) begin eflh[4] <= eflh[4]; eflh[7] <= eflh[7]; eflh[6] <= eflh[6]; end
                end
                go_la <= (protected_segments ? dbase(csd) : {12'b0, nsel, 4'b0}) + neip; st <= DONE; ev <= 1; ev_eip <= reip;
            end

            // --------------------------------------------------------------
            // Data and stack segment registers. Without CR0.PE the base is the
            // selector times 16; limits stay
            SEG: if (!protected_segments) st <= SEGC;
                 else if (nsel[15:2] == 0) begin if (tgt == 2) `RAISE(8'd13, 32'd0) else st <= SEGC; end
                 else if (!in_table(nsel)) `RAISE(8'd13, sel_err(nsel, 1'b0))
                 else `ACCESS(gsel, 4'd8, 1'b0, 64'b0, 1'b1, SEGD)
            SEGD: begin
                csd <= mrd;
                if (tgt == 2 ? !mrd[44] || mrd[43] || !mrd[41] || nsel[1:0] != cpl || mrd[46:45] != cpl :
                    !mrd[44] || (mrd[43] && !mrd[41]) || (!(mrd[43] && mrd[42]) && (nsel[1:0] > mrd[46:45] || cpl > mrd[46:45])))
                    `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(tgt == 2 ? 8'd12 : 8'd11, sel_err(nsel, 1'b0))
                else if (!mrd[40]) `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, mrd[47:41], 1'b1}, 1'b1, SEGC)
                else st <= SEGC;
            end
            SEGC: if (sop == 0 && sf == SX_FSTSWM) begin go_la <= base[1] + rnext; st <= DONE; ev <= 1; ev_eip <= reip; end
                  else if (sop == 0) begin    // POPF: the flags that the level may change
                tf <= t0[8]; eflh[0] <= t0[14];
                if (wide) begin eflh[4] <= t0[18]; eflh[7] <= t0[21]; end
                if (vm && virtual_if) eflh[5] <= t0[9];
                if (cpl <= iopl) ifl <= t0[9];
                if (cpl == 0) iopl <= t0[13:12];
                go_la <= base[1] + rnext; st <= DONE; ev <= 1; ev_eip <= reip;
            end else begin
                sel[tgt] <= nsel;
                if (!protected_segments) base[tgt] <= {12'b0, nsel, 4'b0};
                else if (nsel[15:2] == 0) begin base[tgt] <= 0; sdpl[tgt] <= 0; sconf[tgt] <= 0; slim[tgt] <= 0; sattr[tgt] <= 0; end
                else begin
                    base[tgt] <= dbase(csd); sdpl[tgt] <= csd[46:45]; sconf[tgt] <= csd[43] && csd[42];
                    slim[tgt] <= dlim(csd); sattr[tgt] <= dattr(csd);
                    if (tgt == 2) ss32 <= csd[54];
                end
                if (tgt == 2) sti_shadow <= 1;     // as after STI
                go_la <= base[1] + rnext; st <= DONE; ev <= 1; ev_eip <= reip;
            end

            // --------------------------------------------------------------
            // Far jump and call, to a code segment
            FAR: if (!protected_segments) st <= FARP;
                 else if (nsel[15:2] == 0) `RAISE(8'd13, 32'd0)
                 else if (!in_table(nsel)) `RAISE(8'd13, sel_err(nsel, 1'b0))
                 else `ACCESS(gsel, 4'd8, 1'b0, 64'b0, 1'b1, FARD)
            FARD: begin
                csd <= mrd;
                if (!mrd[44] && mrd[43:40] inside {4'h4, 4'hc}) begin
                    gate <= mrd; inner <= 0;
                    neip <= {mrd[43] ? mrd[63:48] : 16'b0, mrd[15:0]};
                    if (cpl > mrd[46:45] || nsel[1:0] > mrd[46:45]) `RAISE(8'd13, sel_err(nsel, 0))
                    else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 0))
                    else if (mrd[31:18] == 0) `RAISE(8'd13, 32'd0)
                    else if (!in_table(mrd[31:16])) `RAISE(8'd13, sel_err(mrd[31:16], 0))
                    else begin
                        nsel <= mrd[31:16];
                        `ACCESS(descriptor(mrd[31:16]), 4'd8, 1'b0, 64'b0, 1'b1, CSC)
                    end
                end else if (!mrd[44] && mrd[43:40] inside {4'h1, 4'h5, 4'h9}) begin
                    task_kind <= sop == SY_CALLF ? TK_CALL : TK_JUMP;
                    if (cpl > mrd[46:45] || nsel[1:0] > mrd[46:45]) `RAISE(8'd13, sel_err(nsel, 0))
                    else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 0))
                    else if (mrd[43:40] == 5) begin nsel <= mrd[31:16]; st <= T_LOOKUP; end
                    else st <= T_CHECK;
                end
                else if (!mrd[44]) `RAISE(8'd13, sel_err(nsel, 0))
                else if (!mrd[43] || (mrd[42] ? mrd[46:45] > cpl : nsel[1:0] > cpl || mrd[46:45] != cpl)) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 1'b0))
                else if (sop == SY_CALLF && stack_fault(0 - osize - osize, wide ? 8'd8 : 8'd4, 1)) `RAISE(8'd12, 32'd0)
                else if (neip > dlim(mrd)) `RAISE(8'd13, 32'd0)
                else if (!mrd[40]) `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, mrd[47:41], 1'b1}, 1'b1, FARP)
                else st <= FARP;
            end
            FARP: if (!protected_segments && neip > slim[1]) `RAISE(8'd13, 32'd0)
                  else if (sop == SY_CALLF && stack_fault(0 - osize - osize, wide ? 8'd8 : 8'd4, 1)) `RAISE(8'd12, 32'd0)
                  else if (sop == SY_CALLF) begin
                      nesp <= spv(32'd0 - osize - osize);
                      `ACCESS(stk(32'd0 - osize - osize), wide ? 4'd8 : 4'd4, 1'b1,
                              wide ? {16'b0, sel[1], rnext} : {32'b0, sel[1], rnext[15:0]}, cpl != 3, FARC)
                  end else st <= FARC;
            FARC: begin
                if (protected_segments) begin sel[1] <= {nsel[15:2], cpl}; base[1] <= dbase(csd); cs32 <= csd[54]; sdpl[1] <= csd[46:45]; sconf[1] <= csd[42]; slim[1] <= dlim(csd); sattr[1] <= dattr(csd); end
                else begin sel[1] <= nsel; base[1] <= {12'b0, nsel, 4'b0}; end
                go_la <= (protected_segments ? dbase(csd) : {12'b0, nsel, 4'b0}) + neip; st <= DONE; ev <= 1; ev_eip <= reip;
            end

            // --------------------------------------------------------------
            // Hardware task switching. A gate checks its own DPL before
            // entering here. A direct far transfer checks the TSS DPL.
            T_BACK: begin nsel <= mrd[15:0]; st <= T_LOOKUP; end
            T_LOOKUP: if (nsel[15:3] == 0 || nsel[2] || !in_table(nsel))
                          `RAISE(task_kind == TK_RETURN ? 8'd10 : 8'd13, sel_err(nsel, ext))
                      else `ACCESS(gsel, 4'd8, 1'b0, 64'd0, 1'b1, T_CHECK)
            T_CHECK: begin
                if (nsel[2] || mrd[44] || mrd[42:40] != (task_kind == TK_RETURN ? 3'd3 : 3'd1))
                    `RAISE(task_kind == TK_RETURN ? 8'd10 : 8'd13, sel_err(nsel, ext))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, ext))
                else if (dlim(mrd) < (mrd[43] ? 103 : 43)) `RAISE(8'd10, sel_err(nsel, ext))
                else if (tr_sel[15:3] == 0 || tr_limit < (tss32 ? 103 : 43)) `RAISE(8'd10, sel_err(tr_sel, ext))
                else begin
                    new_base <= dbase(mrd); new_limit <= dlim(mrd); new_access <= mrd[47:40] | 8'h02;
                    new32 <= mrd[43]; ti <= mrd[43] ? 0 : 1;
                    incoming[15] <= 0; incoming[16] <= 0; incoming[18] <= 0;
                    task_error <= task_kind == TK_INT && !hw && !swi && has_err(vec);
                    st <= T_READ;
                end
            end
            T_READ: `ACCESS(new_base + task_offset(new32, ti), new32 && ti < 11 ? 4'd4 : 4'd2, 1'b0, 64'd0, 1'b1, T_NEXT)
            T_NEXT: begin
                incoming[ti] <= !new32 && ti >= 3 && ti <= 10 ? {16'hffff, mrd[15:0]} : mrd[31:0];
                // Check every outgoing write under the old CR3 before
                // changing either TSS or its descriptor. The descriptor
                // lock prevents other agents from changing the mappings.
                if (ti == (new32 ? 18 : 17)) begin
                    task_probe <= cr0[31]; ti <= 1; st <= T_SAVE;
                end
                else begin ti <= !new32 && ti == 14 ? 17 : ti + 1; st <= T_READ; end
            end
            T_SAVE: begin
                ti <= ti + 1;
                `ACCESS(tr_base + task_offset(tss32, ti), tss32 && ti < 11 ? 4'd4 : 4'd2,
                        1'b1, {32'd0, saved_value}, 1'b1, ti == (tss32 ? 16 : 14) ? T_LINK : T_SAVE)
            end
            T_LINK: if (task_nested)
                        `ACCESS(new_base, 4'd2, 1'b1, {48'd0, tr_sel}, 1'b1, T_BUSY)
                    else `ACCESS(descriptor(tr_sel) + 5, 4'd1, 1'b1, {56'd0, tr_access & 8'hfd}, 1'b1, T_BUSY)
            T_BUSY: if (task_kind == TK_RETURN) st <= T_INSTALL;
                    else `ACCESS(gsel + 5, 4'd1, 1'b1, {56'd0, new_access}, 1'b1, T_INSTALL)
            T_INSTALL: if (task_probe) begin
                task_probe <= 0; ti <= 1; st <= T_SAVE;
            end else begin
                // Later selector faults belong to the new task. The
                // descriptor accesses run under its page tables.
                old_ip <= reip; reip <= incoming[1];
                tr_sel <= nsel; tr_base <= new_base; tr_limit <= new_limit;
                tr_access <= new_access; tss32 <= new32; cr0[3] <= 1;
                if (new32 && cr0[31]) begin cr3 <= incoming[0]; tlb_flush <= 1; end
                if (task_kind == TK_RETURN) nmi_blk <= 0;
                dr7[7:0] <= dr7[7:0] & 8'haa;
                eflh <= task_flags[31:14] & 18'hfd; iopl <= task_flags[13:12];
                ifl <= task_flags[9]; tf <= task_flags[8]; nfl <= task_flags;
                cpl <= task_flags[17] ? 3 : incoming[12][1:0];
                ldt_sel <= incoming[17][15:0]; ldt_limit <= 0;
                for (int i = 0; i < 6; i++) sel[i] <= incoming[11+i][15:0];
                ti <= 3; tsi <= 0; st <= T_REGS;
            end
            T_REGS: if (ti == 10) st <= T_LDT; else ti <= ti + 1;
            T_LDT: if (ldt_sel[15:2] == 0) st <= T_SEG;
                   else if (ldt_sel[2] || !in_table(ldt_sel)) `RAISE(8'd10, sel_err(ldt_sel, ext))
                   else `ACCESS(descriptor(ldt_sel), 4'd8, 1'b0, 64'd0, 1'b1, T_LDTC)
            T_LDTC: if (mrd[44:40] != 2 || !mrd[47]) `RAISE(8'd10, sel_err(ldt_sel, ext))
                    else begin ldt_base <= dbase(mrd); ldt_limit <= dlim(mrd); st <= T_SEG; end
            T_SEG: if (vm) begin
                       base[tsi] <= {12'd0, task_sel, 4'd0}; slim[tsi] <= 32'hffff;
                       sattr[tsi] <= 4'b0011; sdpl[tsi] <= 3; sconf[tsi] <= 0;
                       cs32 <= 0; ss32 <= 0; st <= T_ADV;
                   end else if (task_sel[15:2] == 0 && tsi != 1 && tsi != 2) begin
                       base[tsi] <= 0; slim[tsi] <= 0; sattr[tsi] <= 0;
                       sconf[tsi] <= 0; sdpl[tsi] <= 0; st <= T_ADV;
                   end else if (task_sel[15:2] == 0 || !in_table(task_sel))
                       `RAISE(8'd10, sel_err(task_sel, ext))
                   else `ACCESS(descriptor(task_sel), 4'd8, 1'b0, 64'd0, 1'b1, T_SEGC)
            T_SEGC: begin
                if (!mrd[44] ||
                    (tsi == 1 && (!mrd[43] || (mrd[42] ? mrd[46:45] > cpl : mrd[46:45] != cpl))) ||
                    (tsi == 2 && (mrd[43] || !mrd[41] || mrd[46:45] != cpl || task_sel[1:0] != cpl)) ||
                    (tsi != 1 && tsi != 2 && ((mrd[43] && !mrd[41]) ||
                     (!(mrd[43] && mrd[42]) && (task_sel[1:0] > mrd[46:45] || cpl > mrd[46:45])))))
                    `RAISE(8'd10, sel_err(task_sel, ext))
                else if (!mrd[47]) `RAISE(tsi == 2 ? 8'd12 : 8'd11, sel_err(task_sel, ext))
                else begin
                    base[tsi] <= dbase(mrd); slim[tsi] <= dlim(mrd); sattr[tsi] <= dattr(mrd);
                    sdpl[tsi] <= mrd[46:45]; sconf[tsi] <= mrd[43] && mrd[42];
                    if (tsi == 1) cs32 <= mrd[54];
                    if (tsi == 2) ss32 <= mrd[54];
                    if (mrd[40]) st <= T_ADV;
                    else `ACCESS(descriptor(task_sel) + 5, 4'd1, 1'b1, {56'b0, mrd[47:41], 1'b1}, 1'b1, T_ADV)
                end
            end
            T_ADV: if (tsi == 5) st <= T_LIMIT; else begin tsi <= tsi + 1; st <= T_SEG; end
            T_LIMIT: if (incoming[1] > slim[1]) `RAISE(8'd13, 32'd0)
                     else if (!task_error) st <= T_END;
                     else if (stack_fault(new32 ? -32'd4 : -32'd2, new32 ? 8'd4 : 8'd2, 1)) `RAISE(8'd12, 32'd0)
                     else begin
                         nesp <= spv(new32 ? -32'd4 : -32'd2);
                         `ACCESS(stk(new32 ? -32'd4 : -32'd2), new32 ? 4'd4 : 4'd2, 1'b1, {32'd0, err}, cpl != 3, T_END)
                     end
            T_END: begin
                go_la <= base[1] + incoming[1]; st <= DONE; dlv <= 0;
                task_trap <= incoming[18][0]; switching <= 1;
                ev <= task_kind != TK_INT ? 2'd1 : hw ? 2'd3 : 2'd2;
                ev_eip <= task_kind == TK_INT && swi ? rnext : old_ip;
                ev_vec <= vec; ev_err <= err;
            end

            DTR: begin
                if (rcode[9:4] == V_SLDT[9:4]) ; // descriptor store completed
                else if (sop == SY_LGDT) begin gdt_limit <= mrd[15:0]; gdt_base <= wide ? mrd[47:16] : {8'b0, mrd[39:16]}; end
                else begin idt_limit <= mrd[15:0]; idt_base <= wide ? mrd[47:16] : {8'b0, mrd[39:16]}; end
                st <= DONE; ev <= 1; ev_eip <= reip;
            end
            LDTR: begin
                if (mrd[44:40] != 5'd2) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 1'b0))
                else begin
                    ldt_sel <= nsel; ldt_base <= dbase(mrd); ldt_limit <= dlim(mrd);
                    st <= DONE; ev <= 1; ev_eip <= reip;
                end
            end
            TRD: begin
                if (mrd[44] || (mrd[43:40] & 4'b0111) != 4'b0001 || mrd[41]) `RAISE(8'd13, sel_err(nsel, 1'b0))
                else if (!mrd[47]) `RAISE(8'd11, sel_err(nsel, 1'b0))
                else begin
                    // A fault writing the busy bit must leave TR unchanged.
                    csd <= mrd;
                    `ACCESS(gsel + 32'd5, 4'd1, 1'b1, {56'b0, mrd[47:42], 1'b1, mrd[40]}, 1'b1, TR_COMMIT)
                end
            end
            TR_COMMIT: begin
                tr_access <= csd[47:40] | 8'h02; tr_sel <= nsel; tss32 <= csd[43];
                tr_base <= dbase(csd); tr_limit <= dlim(csd);
                st <= DONE; ev <= 1; ev_eip <= reip;
            end
            DONE: begin st <= IDLE; forget <= 1; end
            default: ;
        endcase
        if (mc_shutdown) begin st <= SHUT; stop_vector <= 18; end
        if (!rst_n) begin
            descriptor_lock <= 0; data_pending <= 0; data_partial <= 0;
            dr <= 0; dr6 <= 32'hffff0ff0; dr7 <= 32'h400;
            step_before <= 0; step_pending <= 0; fcw <= warm ? fcw : rst_sys.fcw; st <= IDLE; dlv <= 0; swi <= 0; hw <= 0; nmi_q <= 0; nmi_pend <= 0; nmi_blk <= 0; sti_shadow <= 0; cr2 <= 0; pf_err <= 0;
            cr0 <= warm ? {1'b0, cr0[30:29], 29'h10} : POWER_ON ? 32'h60000010 : {26'b0, rst_sys.ne, 5'h10} | {28'b0, rst_sys.ts, rst_sys.em, rst_sys.mp, rst_sys.pe} | {rst_sys.pg, 14'b0, rst_sys.wp, 16'b0};
            cr4 <= {24'b0, rst_sys.pge, 1'b0, rst_sys.pae, rst_sys.pse, 3'b0, rst_sys.vme};
            cr3 <= rst_sys.cr3; base <= rst_sys.base; cs32 <= rst_sys.cs32; ss32 <= rst_sys.ss32;
            eflh <= rst_sys.efl[31:14]; iopl <= rst_sys.efl[13:12]; ifl <= rst_sys.efl[9]; tf <= rst_sys.efl[8];
            cpl <= rst_sys.user ? 2'd3 : 2'd0;
            sel <= rst_sys.sel; sconf <= '0; slim <= rst_sys.limit; sattr <= rst_sys.attr;
            for (int s = 0; s < 6; s++) sdpl[s] <= rst_sys.sel[s][1:0];
            task_probe <= 0; task_trap <= 0; switching <= 0; tr_access <= 0;
            tr_sel <= 0; ldt_sel <= 0; tss32 <= 0; io_port <= 0;
            ldt_base <= 0; ldt_limit <= 0; gdt_base <= 0; idt_base <= 0; tr_base <= 0; gdt_limit <= POWER_ON ? 16'hffff : 0;
            idt_limit <= POWER_ON ? 16'hffff : rst_sys.cs32 ? 16'h0 : 16'h3ff;
            tr_limit <= POWER_ON ? 32'hffff : 0;
            if (POWER_ON) ldt_limit <= 32'hffff;
        end
        `undef ACCESS
        `undef RAISE
    end
endmodule
