// P5 core: dual-issue pipeline and microcoded sequencer. Real and protected mode
// with 16-bit and 32-bit code, data and stack segments. Intel 241430-004
// chapters 11-14, 16, 17, 20, 22, 25 and 26 define the architecture. Simple
// instructions execute in the U and V pipes; every other instruction runs in
// the U pipe as a microcoded sequence of memory, I/O and register steps. The memory
// access order follows the instruction pseudocode and, where Intel leaves it
// open, the QEMU/Unicorn 2.1.4 reference model (ASSUMPTION, see spec.md).
// Unsupported operations stop precisely before the first transfer when
// possible; the stop is sticky and is reported on `unsupported`.
// Byte counts and offsets mix 3, 6 and 32-bit operands; zero extension is intended.
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off BLKSEQ */
// Descriptor and selector temporaries use only some of their bits.
/* verilator lint_off UNUSEDSIGNAL */
module p5_core import p5_pkg::*; #(
    // The replay oracle counts retired instructions instead of clocks.
    parameter bit TSC_RETIRE = 0,
    // x87 results as Unicorn computes them (p5_fpu REF), for the replays.
    parameter bit FP_REF = 0,
    // CPUID reports a local APIC (90 MHz and later parts)
    parameter bit HAS_APIC = 0
) (
    input logic clk, rst_n,
    // interrupt and mode pins, Intel 241428-003 ch. 5
    input logic nmi, smi_n, init, flush_n, a20m_n, ignne_n,
    output logic ferr_n, smiact_n, shutdown,
    // machine check: a cycle ended with BUSCHK# or a parity error
    input logic mc_set,
    input logic [31:0] mc_addr,
    input logic [3:0] mc_type,           // LOCK, M/IO#, D/C#, W/R#
    // branch trace: target of the special cycle, taken-branch indication
    output logic [31:0] bt_target,
    output logic bt_code32, ibt,
    // performance monitoring: events of the caches and the bus, PM pins
    input perf_ext_t perf_ext,
    output logic [1:0] pm,
    input logic intr,
    input logic [7:0] intr_vector,
    output logic halted, intr_ack,
    // INTR vector: valid with intr when the system supplies it directly, or
    // later, from the interrupt acknowledge cycles of p5_biu
    input logic intr_vector_valid,
    output logic inta_req,
    // verification only: issue no pairs, so that a bench can place an
    // interrupt between any two instructions
    input logic dbg_single,
    // code cache bus client and coherence
    output logic c_req,
    output logic [31:3] c_addr,
    output logic c_cacheable, c_pcd, c_pwt,
    input logic c_done, c_line_valid,
    input logic [255:0] c_line,
    input logic [3:0] cinv,
    input logic [3:0][31:5] cinv_addr,
    output logic csnoop_hit,
    // data cache pipe ports
    output logic [1:0][31:0] p_addr,
    output logic [1:0] p_wt, p_use, p_we,
    output logic [1:0][1:0] p_size,
    output logic [1:0][31:0] p_wdata,
    output logic [31:0] p_whi,           // bytes 4 to 7 of an x87 access in U
    input  logic [31:0] p_rhi,
    input logic [1:0] p_hit, p_wr_ok,
    input logic [1:0][31:0] p_rdata,
    // cache flush instructions and special bus cycles
    output logic cache_off,              // no new line fills
    output logic cache_flush_req, cache_flush_wb,
    input logic cache_flush_done,
    output logic sp_req,
    output logic [7:0] sp_be_n,
    input logic sp_done,
    output logic lock_hold,
    output logic io_valid, io_write,
    output logic [15:0] port,
    output logic [31:0] io_out,
    output logic [2:0] io_size,
    input logic io_ready,
    input logic [31:0] io_in,
    output logic mem_clean, mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_qword,
    // mem_walk marks page-table cycles; mem_split marks the byte cycles of
    // a paged access that crosses a page (index and total size alongside).
    output logic mem_walk, mem_split, mem_pcd, mem_pwt,
    output logic [2:0] mem_split_index,
    output logic [3:0] mem_split_bytes,
    output logic [31:0] mem_addr,
    output logic [63:0] mem_out,
    input logic mem_ready,
    input logic [63:0] mem_in,
    output logic [15:0] ds, es, ss,
    output logic [31:0] cr0, gdtr_base, idtr_base,
    output logic [31:0] ldtr_base, fs_base, gs_base,
    output logic [15:0] ldtr, ldtr_limit,
    output logic [15:0] gdtr_limit, idtr_limit,
    // retire: one instruction (microcode or U pipe); retire2: its V partner
    output logic retire, retire2, unsupported,
    output logic [31:0] pc, next_pc,
    output logic [15:0] cs, ip, flags,
    output logic [127:0] gpr, gpr_hi,
    output logic [7:0] op,
    output logic [31:0] eip_out, eflags_out,
    output logic code32_out
);
    localparam logic [2:0] ES = 0, CS = 1, SS = 2, DS = 3, FS = 4, GS = 5;
    localparam logic [31:0] RESET_CR0 = 32'h60000010;

    // ------------------------------------------------------------------
    // Execution state and signals shared by the units below
    typedef enum logic [3:0] {IDLE, EXEC, DESC, DIVIDE, FIN, HALT, STOP, IOCHK, TASK, INTA,
                              EVT, SHUT, SMMIN, SMMOUT} state_t;
    state_t state;
    logic m_valid, m_write, m_lock, m_sup, m_probe, m_desc, mmu_lock, lock_exec;
    logic [1:0] m_size;
    logic [31:0] m_addr, m_rd, m_rd_hi, m_last;
    logic [63:0] m_data;
    logic mm_done, mm_fault;
    logic [63:0] mm_rdata;
    logic [31:0] mm_fault_lin;
    logic [2:0] mm_fault_code;
    logic tlb_flush, tlb_flush_page;
    logic [31:0] tlb_flush_addr;
    logic code_xreq, code_xok, code_xfault, fetch_fault;
    logic [19:0] code_xvpn, code_xppn;
    logic [2:0] code_xfault_code, fetch_fault_code;
    logic code_xpcd, code_xpwt;
    logic ex_flag, ex_push;             // delivering an exception; push an error code
    logic xf;                           // fault before the instruction was fully decoded
    logic xf_started;                   // ... with at least its first byte fetched

    // Architectural state
    logic [7:0][31:0] R;              // packed: one register file vector
    logic [31:0] eflags, eip;
    // Packed arrays indexed ES, CS, SS, DS, FS, GS.
    logic [5:0][15:0] sel;
    logic [5:0][31:0] sbase, slimit;
    logic [5:0][7:0] sacc;          // access byte; 0 marks an unusable null segment
    logic [5:0] sbig;               // D/B bit
    logic [31:0] cr2, cr3, cr4;
    // Test register 12 (MSR 0Eh): bit 0 no branch prediction, 1 branch trace
    // messages, 2 single issue, 3 no line fills.
    logic [3:0] tr12;
    logic [31:0] mca;                   // MSR 0: machine check address
    logic [4:0] mct;                    // MSR 1: LOCK, M/IO#, D/C#, W/R#, CHK
    logic smm;                          // system management mode
    logic [31:0] smbase;

    // External events, latched on their active edge and taken at instruction
    // boundaries in the order FLUSH#, SMI#, INIT, debug trap, machine check,
    // NMI, INTR (Intel 241428-003 sec. 3.4, 241430-004 table 14-2 and ch. 20).
    logic nmi_q, smi_q, init_q, flush_q;
    logic nmi_pend, smi_pend, init_pend, flush_pend, mc_pend;
    logic nmi_block, nmi_saved;         // NMI masked until IRET; its value before SMM
    logic was_halt, inhibit, inhibit_ss;
    logic boundary, ev_flush, ev_smi, ev_init, ev_dbg, ev_mc, ev_nmi, event_now;
    typedef enum logic [1:0] {EV_FLUSH, EV_SHUT, EV_TRACE} evt_t;
    evt_t evt;
    state_t evt_ret;                    // state to continue in

    // Debug conditions of the executing instruction
    logic tf0;                          // TF before the instruction
    logic db_step, db_task, db_trap;    // traps due at the next boundary
    logic [3:0] db_hit, db_new;
    logic [3:0] db_seen;
    assign db_new = db_hit & ~db_seen;
    logic tswitched;                    // the instruction switched tasks
    assign boundary = rst_n && state == IDLE;
    assign ev_flush = boundary && flush_pend;
    assign ev_smi = boundary && !ev_flush && smi_pend && !smm && !inhibit;
    assign ev_init = boundary && !ev_flush && !ev_smi && init_pend && !smm;
    assign ev_dbg = boundary && !ev_flush && !ev_smi && !ev_init && !inhibit_ss && (db_step || db_task || db_trap);
    assign ev_mc = boundary && !ev_flush && !ev_smi && !ev_init && !ev_dbg && mc_pend;
    assign ev_nmi = boundary && !ev_flush && !ev_smi && !ev_init && !ev_dbg && !ev_mc && nmi_pend &&
                    !nmi_block && !inhibit;
    assign event_now = ev_flush || ev_smi || ev_init || ev_dbg || ev_mc || ev_nmi;
    // An event that ends HLT, a repeated string instruction or an FPU freeze.
    logic wake;
    assign wake = flush_pend || (smi_pend && !smm) || (init_pend && !smm) || db_step || db_task || db_trap ||
                  mc_pend || (nmi_pend && !nmi_block);
    logic [7:0][31:0] dr;
    logic [15:0] ldtr_limit_r;
    logic pe;
    assign pe = cr0[0];

    logic code32;
    assign code32 = pe && sbig[CS];
    assign code32_out = code32;

    // ------------------------------------------------------------------
    // Fetch and decode
    // The packet the sequencer executes is the U pipe's EX packet.
    logic redirect, ucode_redirect, fast_redirect, fast_kill;
    logic [31:0] redirect_target, fast_target, fetch_pc, qpc;
    packet_t u1, v1, u2, v2, ux, vx;
    uop_t uu1, uv1, uu2, uv2, uux, uvx;
    logic d_valid, d_too_long, d_osz, d_asz, d_segv, d_rep, d_repne, d_lock, d_two;
    logic d_has_modrm;
    logic [31:0] d_pc, d_disp, d_imm;
    logic [7:0] d_first, d_op, d_modrm, d_sib;
    logic [3:0] d_len;
    logic [2:0] d_seg;
    logic [15:0] d_imm2;
    assign d_valid = ux.valid;
    assign d_too_long = ux.too_long;
    assign d_osz = ux.osz;
    assign d_asz = ux.asz;
    assign d_segv = ux.segv;
    assign d_rep = ux.rep;
    assign d_repne = ux.repne;
    assign d_lock = ux.lock;
    assign d_two = ux.two;
    assign d_has_modrm = ux.has_modrm;
    assign d_pc = ux.pc;
    assign d_disp = ux.disp;
    assign d_imm = ux.imm;
    assign d_first = ux.first;
    assign d_op = ux.op;
    assign d_modrm = ux.modrm;
    assign d_sib = ux.sib;
    assign d_len = ux.len;
    assign d_seg = ux.seg;
    assign d_imm2 = ux.imm2;

    // ---- PF: code cache and prefetch queue
    logic [21:0][7:0] win;
    logic [6:0] wcount;
    logic [4:0] consume;
    logic take;
    logic [31:0] take_target;
    logic code_line;
    assign cache_off = cr0[30] || tr12[3];
    p5_prefetch prefetch (
        .clk, .rst_n, .redirect, .target(redirect_target), .take, .take_target, .consume,
        .win, .count(wcount), .qpc, .fetch_pc, .fetch_fault,
        .xlate_req(code_xreq), .xlate_vpn(code_xvpn), .xlate_ok(code_xok), .xlate_fault(code_xfault),
        .xlate_pcd(code_xpcd), .xlate_pwt(code_xpwt), .xlate_ppn(code_xppn),
        .flush(tlb_flush || tlb_flush_page), .cache_off, .inv_all(cache_flush_done),
        .inv(cinv), .inv_addr(cinv_addr), .snoop_hit(csnoop_hit),
        .line_read(code_line),
        .c_req, .c_addr, .c_cacheable, .c_pcd, .c_pwt, .c_done, .c_line_valid, .c_line
    );

    // ---- D1: strip one prefix per clock, or decode one or two instructions
    typedef struct packed {
        logic [3:0] n;
        logic osz, asz, segv, rep, repne, lock;
        logic [2:0] seg;
        logic [7:0] first;
        logic [31:0] pc;
    } prefix_t;
    prefix_t px;
    logic [31:0] pnext_u, pnext_v;
    logic is_prefix, v_prefix, strip, d1_go, d1_stuck, pair, d2_ready;
    logic u1_done, u1_long, u1_nb, u1_both, v1_done, v1_long, v1_nb, v1_both;
    logic [3:0] u1_len, v1_len;
    logic [5:0] uavail, vavail;
    logic [14:0][7:0] vwin;
    logic btb_taken;
    logic [31:0] btb_target;
    function automatic logic prefix_byte(input logic [7:0] b);
        prefix_byte = b == 8'h66 || b == 8'h67 || b == 8'hf0 || b == 8'hf2 || b == 8'hf3 || b == 8'h26 ||
                      b == 8'h2e || b == 8'h36 || b == 8'h3e || b == 8'h64 || b == 8'h65;
    endfunction
    assign uavail = wcount > 7'd22 ? 6'd22 : wcount[5:0];
    assign vavail = uavail > {2'b0, u1_len} ? uavail - {2'b0, u1_len} : 6'd0;
    assign vwin = 120'(win >> {u1_len, 3'b000});
    assign is_prefix = uavail != 0 && prefix_byte(win[0]);
    assign v_prefix = prefix_byte(vwin[0]);
    p5_d1 dec_u (.win(win[14:0]), .avail(uavail), .code32, .f_osz(px.osz), .f_asz(px.asz), .np(px.n),
        .complete(u1_done), .too_long(u1_long), .near_branch(u1_nb), .len(u1_len), .osz(u1.osz), .asz(u1.asz),
        .two(u1.two), .has_modrm(u1.has_modrm), .disp_and_imm(u1_both), .op(u1.op), .modrm(u1.modrm), .sib(u1.sib),
        .disp(u1.disp), .imm(u1.imm), .imm2(u1.imm2));
    p5_d1 dec_v (.win(vwin), .avail(vavail), .code32, .f_osz(1'b0), .f_asz(1'b0), .np(4'd0),
        .complete(v1_done), .too_long(v1_long), .near_branch(v1_nb), .len(v1_len), .osz(v1.osz), .asz(v1.asz),
        .two(v1.two), .has_modrm(v1.has_modrm), .disp_and_imm(v1_both), .op(v1.op), .modrm(v1.modrm), .sib(v1.sib),
        .disp(v1.disp), .imm(v1.imm), .imm2(v1.imm2));
    p5_uop cu (.d(u1), .u(uu1));
    p5_uop cv (.d(v1), .u(uv1));
    always_comb begin
        strip = is_prefix && px.n != 15 && !fast_kill && !redirect;
        u1.too_long = u1_long || (is_prefix && px.n == 15);
        u1.valid = !strip && (u1_done || u1.too_long);
        u1.first = px.n != 0 ? px.first : win[0];
        u1.pc = px.n != 0 ? px.pc : qpc;
        u1.len = px.n + u1_len;
        u1.prefixed = px.n != 0;
        u1.segv = px.segv; u1.seg = px.seg; u1.rep = px.rep; u1.repne = px.repne; u1.lock = px.lock;
        v1.too_long = 0;
        v1.valid = v1_done && !v_prefix;
        v1.first = vwin[0];
        v1.pc = qpc + {28'b0, u1_len};
        v1.len = v1_len;
        v1.prefixed = 0;
        u1.pnext = 0; v1.pnext = 0;      // set at D2, after the BTB
        v1.segv = 0; v1.seg = 3; v1.rep = 0; v1.repne = 0; v1.lock = 0;
        // Pairing, Intel 241428-003 ch. 2: both simple, no register written by
        // U read or written by V, neither with displacement and immediate.
        // x87 instructions pair only as one of the set F with FXCH (sec. 3.6.2).
        pair = u1.valid && v1.valid && !u1.too_long && u1_len <= 7 && ((uu1.pu && uv1.pv) || (uu1.fset && uv1.fxch)) && !u1_both && !v1_both &&
               (uu1.wr & (uv1.rd | uv1.wr)) == 0 &&
               !((uu1.push || uu1.pop) && (uv1.rd[4] || uv1.wr[4])) &&
               !((uv1.push || uv1.pop) && uu1.wr[4]) && !tr12[2];
        d1_stuck = !u1.valid && !strip;
        d1_go = u1.valid && d2_ready && !fast_kill && !redirect;
    end
    always_comb begin
        take = d1_go && btb_taken && !tr12[0] && !u1.too_long && (u1_nb || (pair && v1_nb));
        take_target = btb_target;
        pnext_u = take && u1_nb ? btb_target : u1.pc + {28'b0, u1.len};
        pnext_v = take ? btb_target : v1.pc + {28'b0, v1.len};
        consume = strip ? 5'd1 : d1_go && !u1.too_long ? {1'b0, u1_len} + (pair ? {1'b0, v1_len} : 5'd0) : 5'd0;
    end
    logic btb_upd, btb_upd_taken, btb_clear;
    logic [31:0] btb_upd_pc, btb_upd_target;
    p5_btb btb (.clk, .rst_n, .clear(btb_clear), .pc(u1_nb ? u1.pc : v1.pc), .taken(btb_taken), .target(btb_target),
        .upd(btb_upd), .upd_taken(btb_upd_taken), .upd_pc(btb_upd_pc), .upd_target(btb_upd_target));

    // ---- D2: addresses. EX computes nothing here; see the pipe section.
    typedef struct packed {
        logic ok;                       // segment, code limit and line checks passed
        logic [31:0] off, lin;
    } addr_t;
    addr_t uq, vq, ua2, va2;
    logic d2_go, long_seen;
    logic fast_u, fast_v, u_can, v_can;
    logic [31:0] ueip, veip, fl_u, fl_v;
    logic [7:0][31:0] R_u, R_v;
    logic [1:0] pipe_ok, pipe_pcd, pipe_pwt;
    logic [1:0][31:0] pipe_phys;
    assign d2_ready = !long_seen && (!u2.valid || d2_go);
    always_ff @(posedge clk) begin
        if (!rst_n || redirect || fast_kill) begin
            px <= '0;
            px.seg <= 3;
            u2.valid <= 0;
            v2.valid <= 0;
            ux.valid <= 0;
            vx.valid <= 0;
            long_seen <= 0;
        end else begin
            if (strip) begin
                px.n <= px.n + 4'd1;
                if (px.n == 0) begin px.first <= win[0]; px.pc <= qpc; end
                case (win[0])
                    8'h66: px.osz <= 1;
                    8'h67: px.asz <= 1;
                    8'hf0: px.lock <= 1;
                    8'hf2: begin px.repne <= 1; px.rep <= 0; end
                    8'hf3: begin px.rep <= 1; px.repne <= 0; end
                    8'h26: begin px.seg <= 0; px.segv <= 1; end
                    8'h2e: begin px.seg <= 1; px.segv <= 1; end
                    8'h36: begin px.seg <= 2; px.segv <= 1; end
                    8'h3e: begin px.seg <= 3; px.segv <= 1; end
                    8'h64: begin px.seg <= 4; px.segv <= 1; end
                    default: begin px.seg <= 5; px.segv <= 1; end
                endcase
            end
            if (d1_go) begin
                px <= '0;
                px.seg <= 3;
                u2 <= u1; uu2 <= uu1;
                v2 <= v1; uv2 <= uv1;
                u2.pnext <= pnext_u;
                v2.pnext <= pnext_v;
                v2.valid <= pair;
                long_seen <= u1.too_long;        // nothing decodes past a too long instruction
            end else if (d2_go) begin
                u2.valid <= 0;
                v2.valid <= 0;
            end
            if (retire && vx.valid && !retire2) begin
                // The partner did not issue: it becomes the U instruction.
                ux <= vx; uux <= uvx; uq <= vq;
                vx.valid <= 0;
            end else if (d2_go) begin
                ux <= u2; uux <= uu2; uq <= ua2;
                vx <= v2; uvx <= uv2; vq <= va2;
            end else if (retire) begin
                ux.valid <= 0;
                vx.valid <= 0;
            end
        end
    end
    // Current privilege level, Intel 241430-004 ch. 12: 0 in real mode, 3
    // in virtual-8086 mode, otherwise set by the CS load (normally CS.RPL).
    // It is a separate register because it stays 0 between setting CR0.PE
    // and the first far jump, whatever the real-mode CS value.
    logic [1:0] cpl, iopl, cpl_r, snap_cpl;
    logic vm;
    assign vm = pe && eflags[17];
    assign cpl = !pe ? 2'd0 : vm ? 2'd3 : cpl_r;
    assign iopl = eflags[13:12];

    // A20M# masks physical address bit 20 before the caches and the bus.
    logic [1:0][31:0] pipe_pa;
    logic [31:0] mmu_addr;
    logic [19:0] mmu_ppn;
    logic perf_tlb_d, perf_tlb_c;
    always_comb begin
        pipe_phys = pipe_pa;
        mem_addr = mmu_addr;
        code_xppn = mmu_ppn;
        if (!a20m_n) begin
            pipe_phys[0][20] = 0;
            pipe_phys[1][20] = 0;
            mem_addr[20] = 0;
            code_xppn[8] = 0;
        end
    end
    // Alignment check, Intel 241430-004 sec. 14.9.16: CR0.AM, EFLAGS.AC and
    // CPL 3; accesses that default to privilege level 0 are exempt. Each
    // access of an instruction must be a multiple of its own size.
    logic ac_on, ac_bad;
    assign ac_on = cr0[18] && eflags[18] && cpl == 3;
    assign ac_bad = ac_on && m_valid && !m_sup && !m_probe && state == EXEC &&
                    (m_addr[2:0] & 3'((4'd1 << m_size) - 4'd1)) != 0;
    logic mmu_pg;
    assign mmu_pg = cr0[31] && pe;
    p5_mmu mmu (
        .clk, .rst_n, .pg(mmu_pg), .wp(cr0[16]), .pse(cr4[4]), .cr3,
        .flush_all(tlb_flush), .flush_page(tlb_flush_page), .flush_addr(tlb_flush_addr),
        .req(m_valid && !ac_bad), .req_write(m_write), .req_user(cpl == 3 && !m_sup), .req_probe(m_probe),
        .req_lock(m_lock || lock_exec), .req_desc(m_desc), .lock_open(mmu_lock), .req_size(m_size), .req_lin(m_addr), .req_data(m_data), .req_last(m_last),
        .done(mm_done), .fault(mm_fault), .rdata(mm_rdata), .fault_lin(mm_fault_lin),
        .fault_code(mm_fault_code),
        .code_req(code_xreq), .code_user(cpl == 3), .code_allow(state == IDLE && !redirect && !d_valid && !u2.valid && d1_stuck && !intr_ack && !event_now),
        .code_vpn(code_xvpn), .code_ok(code_xok), .code_fault(code_xfault), .code_ppn(mmu_ppn),
        .code_fault_code(code_xfault_code), .code_pcd(code_xpcd), .code_pwt(code_xpwt),
        .pipe_lin({vq.lin, uq.lin}), .pipe_user(cpl == 3), .pipe_write({uvx.mwr, uux.mwr}),
        .pipe_use(p_use & {2{mmu_pg}}), .pipe_ok, .pipe_pcd, .pipe_pwt, .pipe_phys(pipe_pa), .mem_pcd, .mem_pwt,
        .mem_valid, .mem_write, .mem_word, .mem_dword, .mem_qword, .mem_clean, .mem_lock, .mem_walk, .mem_split,
        .mem_split_index, .mem_split_bytes, .mem_addr(mmu_addr), .mem_out, .mem_ready, .mem_in,
        .miss_data(perf_tlb_d), .miss_code(perf_tlb_c)
    );

    logic [1:0] mod;
    logic [2:0] rf, rm;
    assign mod = d_modrm[7:6];
    assign rf = d_modrm[5:3];
    assign rm = d_modrm[2:0];
    logic memop;
    assign memop = d_has_modrm && mod != 3;

    // ------------------------------------------------------------------
    // Register helpers
    function automatic logic [31:0] rget(input logic [1:0] sz, input logic [2:0] i);
        if (sz == 0) rget = {24'b0, i[2] ? R[{1'b0, i[1:0]}][15:8] : R[{1'b0, i[1:0]}][7:0]};
        else if (sz == 1) rget = {16'b0, R[i][15:0]};
        else rget = R[i];
    endfunction
    function automatic logic [31:0] szmask(input logic [1:0] sz);
        szmask = sz == 0 ? 32'hff : sz == 1 ? 32'hffff : 32'hffffffff;
    endfunction
    function automatic logic [31:0] sx8(input logic [7:0] v);
        sx8 = {{24{v[7]}}, v};
    endfunction
    function automatic logic [31:0] sx16(input logic [15:0] v);
        sx16 = {{16{v[15]}}, v};
    endfunction

    // ------------------------------------------------------------------
    // Effective address. Intel 241430-004 tables 25-2 and 25-3.
    logic [31:0] ea_off, esp_hack;
    logic [2:0] ea_seg;
    logic [7:0][31:0] ea_regs;
    always_comb begin
        ea_regs = R;
        ea_regs[4] = R[4] + esp_hack;
    end
    p5_agu agu (.d(ux), .r(ea_regs), .off(ea_off), .seg(ea_seg));

    // Segment access check. Intel 241430-004 ch. 11. QEMU does not check
    // segment limits, so a violation here is reported as a stop.
    function automatic logic seg_ok(input logic [2:0] s, input logic [31:0] off, input logic [6:0] bytes,
                                    input logic wr);
        logic [32:0] last;
        logic [7:0] a;
        logic ok;
        a = sacc[s];
        last = {1'b0, off} + {26'b0, bytes} - 33'd1;
        ok = 1;
        if (pe) begin
            if (a == 0) ok = 0;
            else if (a[3]) ok = !wr && a[1];                    // code: readable, never writable
            else if (wr && !a[1]) ok = 0;                        // read-only data
            if (a != 0 && !a[3] && a[2])                         // expand-down data
                ok = ok && off > slimit[s] && last <= (sbig[s] ? 33'hffffffff : 33'hffff);
            else ok = ok && last <= {1'b0, slimit[s]};
        end else ok = last <= {1'b0, slimit[s]};
        seg_ok = ok;
    endfunction

    // ------------------------------------------------------------------
    // Execution sequencer
    logic [1:0] ik;
    logic [15:0] io_cport;
    logic [2:0] io_cbytes;
    logic [6:0] k;                      // step within the instruction
    logic [31:0] t0, t1, t2, tres;      // temporaries
    logic [15:0] t3;                    // caller CS for far calls
    logic [31:0] tfl;                   // flags staged by a step
    logic [31:0] n_eip;
    logic smc;                          // a store hit the bytes after the instruction
    logic in_int;                       // executing an interrupt entry
    logic hw_int;                       // entry came from INTR at HLT
    logic [7:0] vec;

    // Memory and I/O request registers. Requests carry linear addresses
    // to p5_mmu, which translates them and drives the data bus.
    logic io_req, io_wr, io_last;
    logic [2:0] io_sz;
    logic [15:0] io_port;
    logic [31:0] io_data;
    logic ins_ok;                      // INS destination already probed
    logic io_ok;                       // I/O permission already checked for this access
    logic [63:0] tsc;                  // time-stamp counter
    logic msr_we;                      // WRMSR commits (ECX valid)
    logic [31:0] cesr;
    logic [1:0][39:0] ctr;
    always_ff @(posedge clk)
        if (!rst_n) tsc <= 0;
        else if (msr_we && R[1] == 32'h10) tsc <= {R[2], R[0]};
        else if (!TSC_RETIRE) tsc <= tsc + 64'd1;
        else tsc <= tsc + {62'b0, {1'b0, retire} + {1'b0, retire2}};
    always_ff @(posedge clk)
        if (code_xfault) fetch_fault_code <= code_xfault_code;
    assign io_valid = io_req;
    assign io_write = io_wr;
    assign port = io_port;
    assign io_out = io_data;
    assign io_size = io_sz;

    // Descriptor loader
    typedef enum logic [2:0] {K_DATA, K_STACK, K_CODE, K_LDT, K_PROBE, K_RET, K_RSTACK, K_TSS} dkind_t;
    logic [1:0] dcpl;                  // K_RSTACK: privilege level being returned to
    logic [1:0] ocpl;                  // CPL at the start of a far return
    // Task register: selector and the cached descriptor (type as loaded).
    logic [15:0] tr_sel;
    logic [31:0] tr_base, tr_limit;
    logic [3:0] tr_type;
    dkind_t dkind;
    logic [15:0] dsel;
    logic [2:0] dseg;
    logic [2:0] dk;
    logic [31:0] dlo, dhi, daddr;

    // Task switch (QEMU switch_tss_ra): source 0 JMP, 1 CALL, 2 IRET
    logic [5:0] tk, tk_next;
    logic [4:0] ti;
    logic [1:0] ts_src;
    logic [15:0] ts_sel;
    logic [31:0] ts_lo, ts_hi, ts_base, ts_limit, ts_next, ts_rd, ts_dlo;
    logic [3:0] ts_type;
    logic [7:0] ts_v1;
    logic [31:0] n_cr3, n_teip, n_efl;
    logic [7:0][31:0] n_r;
    logic [5:0][15:0] n_s;
    logic [15:0] n_ldt;
    logic n_trap;
    logic [5:0] gi;                     // call gate: item being pushed
    logic g32;                          // 32-bit call gate
    logic [31:0] goff;
    assign g32 = ts_hi[11];
    assign goff = g32 ? {ts_hi[31:16], ts_lo[15:0]} : {16'b0, ts_lo[15:0]};

    // Divider
    logic [63:0] div_rem;
    logic [31:0] div_q, div_d;
    logic [5:0] div_n;
    logic div_signed, div_neg_q, div_neg_r;

    // Instruction class
    typedef enum logic [5:0] {
        C_NONE, C_RM, C_ALUA, C_INCR, C_MOVRI, C_MOFFS, C_XCHGA, C_PUSHR, C_POPR, C_PUSHI,
        C_PUSHSEG, C_POPSEG, C_PUSHA, C_POPA, C_PUSHF, C_POPF, C_ENTER, C_LEAVE, C_JCC,
        C_JMP, C_CALL, C_RET, C_JMPFAR, C_CALLFAR, C_RETF, C_IRET, C_INT, C_LOOP, C_STR,
        C_FLAG, C_CONV, C_XLAT, C_NOP, C_HLT, C_IO, C_MOVSEG, C_LXS, C_SYS, C_BCD, C_INTR,
        C_FPU, C_WAIT, C_UD, C_BOUND, C_CX8, C_CACHE
    } cls_t;
    cls_t cls;
    // C_RM sub-kinds
    typedef enum logic [4:0] {
        R_ALU, R_GRP1, R_TEST, R_TESTI, R_NOT, R_NEG, R_MUL, R_INCDEC, R_SHIFT, R_SHD, R_BT,
        R_BTI, R_BSF, R_IMUL2, R_IMUL3, R_MOVST, R_MOVLD, R_MOVI, R_MOVX, R_LEA, R_XCHG,
        R_SETCC, R_MOVSR, R_PUSHM, R_POPM, R_JMPM, R_CALLM, R_FARM, R_CMPXCHG, R_XADD, R_ARPL
    } rkind_t;
    rkind_t rk;
    logic [1:0] osz;                   // 1 word, 2 dword
    logic [1:0] sz;                    // operand size of the current instruction
    logic [2:0] nb;                    // operand bytes
    logic [4:0] aluop;
    logic rm_read, rm_write, supported;

    assign osz = d_osz ? 2'd2 : 2'd1;
    logic privileged;
    always_comb begin
        privileged = 0;
        if (!d_two) privileged = d_op == 8'hf4;                                 // HLT
        else case (d_op)
            8'h00: privileged = rf == 2 || rf == 3;                             // LLDT, LTR
            8'h01: privileged = rf == 2 || rf == 3 || rf == 6 || rf == 7;       // LGDT, LIDT, LMSW, INVLPG
            8'h06, 8'h08, 8'h09, 8'h20, 8'h21, 8'h22, 8'h23, 8'h30, 8'h32: privileged = 1;
            default: ;
        endcase
    end

    // LOCK: Intel 241430-004 ch. 25 (LOCK) lists the lockable forms, all with
    // a memory destination; any other use is #UD.
    logic lock_ud, illegal;
    always_comb begin
        lock_ud = d_lock && !(memop && ((cls == C_RM && rm_write &&
            (rk == R_ALU || rk == R_GRP1 || rk == R_INCDEC || rk == R_NOT || rk == R_NEG || rk == R_XCHG ||
             rk == R_BT || rk == R_BTI || rk == R_CMPXCHG || rk == R_XADD)) || cls == C_CX8));
        // Encodings the P5 does not define, and the descriptor instructions
        // outside protected mode (LLDT, LTR, SLDT, STR, LAR, LSL), are #UD.
        illegal = !supported || cls == C_NONE || lock_ud ||
                  ((!pe || vm) && cls == C_RM && rk == R_ARPL) ||
                  ((!pe || vm) && d_two && (d_op == 8'h00 || d_op == 8'h02 || d_op == 8'h03));
    end

    // Condition codes, Intel 241430-004 appendix B.
    function automatic logic cond(input logic [3:0] c, input logic [31:0] f);
        logic t;
        case (c[3:1])
            0: t = f[11];
            1: t = f[0];
            2: t = f[6];
            3: t = f[0] | f[6];
            4: t = f[7];
            5: t = f[2];
            6: t = f[7] ^ f[11];
            default: t = (f[7] ^ f[11]) | f[6];
        endcase
        cond = c[0] ? !t : t;
    endfunction

    // Classification of the decoded instruction.
    always_comb begin
        logic [7:0] o;
        o = d_op;
        cls = C_NONE;
        rk = R_ALU;
        sz = osz;
        aluop = 0;
        rm_read = 0;
        rm_write = 0;
        supported = 1;
        if (!d_two) begin
            if (o[7:6] == 0 && o[2] == 0 && o != 8'h0f) begin
                cls = C_RM; rk = R_ALU; sz = o[0] ? osz : 2'd0; aluop = {2'b0, o[5:3]};
                rm_read = 1; rm_write = !o[1] && o[5:3] != 7;
            end else if (o[7:6] == 0 && o[2:1] == 2'b10) begin
                cls = C_ALUA; sz = o[0] ? osz : 2'd0; aluop = {2'b0, o[5:3]};
            end else case (o)
                8'h06, 8'h0e, 8'h16, 8'h1e: cls = C_PUSHSEG;
                8'h07, 8'h17, 8'h1f: cls = C_POPSEG;
                8'h27, 8'h2f, 8'h37, 8'h3f, 8'hd4, 8'hd5: cls = C_BCD;
                8'h60: cls = C_PUSHA;
                8'h62: cls = C_BOUND;
                8'h63: begin cls = C_RM; rk = R_ARPL; sz = 1; rm_read = 1; rm_write = 1; end
                8'h61: cls = C_POPA;
                8'h68, 8'h6a: cls = C_PUSHI;
                8'h69, 8'h6b: begin cls = C_RM; rk = R_IMUL3; rm_read = 1; end
                8'h6c, 8'h6d, 8'h6e, 8'h6f, 8'ha4, 8'ha5, 8'ha6, 8'ha7,
                8'haa, 8'hab, 8'hac, 8'had, 8'hae, 8'haf: begin cls = C_STR; sz = o[0] ? osz : 2'd0; end
                8'h80, 8'h81, 8'h82, 8'h83: begin
                    cls = C_RM; rk = R_GRP1; sz = o[0] ? osz : 2'd0; aluop = {2'b0, rf};
                    rm_read = 1; rm_write = rf != 7;
                end
                8'h84, 8'h85: begin cls = C_RM; rk = R_TEST; sz = o[0] ? osz : 2'd0; aluop = 12; rm_read = 1; end
                8'h86, 8'h87: begin cls = C_RM; rk = R_XCHG; sz = o[0] ? osz : 2'd0; rm_read = 1; rm_write = 1; end
                8'h88, 8'h89: begin cls = C_RM; rk = R_MOVST; sz = o[0] ? osz : 2'd0; rm_write = 1; end
                8'h8a, 8'h8b: begin cls = C_RM; rk = R_MOVLD; sz = o[0] ? osz : 2'd0; rm_read = 1; end
                8'h8c: begin cls = C_RM; rk = R_MOVSR; sz = memop ? 2'd1 : osz; rm_write = 1;
                             supported = rf < 6; end
                8'h8d: begin cls = C_RM; rk = R_LEA; supported = memop; end
                8'h8e: begin cls = C_MOVSEG; sz = 1; supported = rf < 6 && rf != CS; end
                8'h8f: begin cls = C_RM; rk = R_POPM; rm_write = 1; supported = rf == 0; end
                8'h90: cls = C_NOP;
                8'h9b: cls = C_WAIT;
                8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97: cls = C_XCHGA;
                8'h98, 8'h99: cls = C_CONV;
                8'h9a: cls = C_CALLFAR;
                8'h9c: cls = C_PUSHF;
                8'h9d: cls = C_POPF;
                8'h9e, 8'h9f, 8'hf5, 8'hf8, 8'hf9, 8'hfa, 8'hfb, 8'hfc, 8'hfd: cls = C_FLAG;
                8'ha0, 8'ha1, 8'ha2, 8'ha3: begin cls = C_MOFFS; sz = o[0] ? osz : 2'd0; end
                8'ha8, 8'ha9: begin cls = C_ALUA; sz = o[0] ? osz : 2'd0; aluop = 12; end
                8'hc0, 8'hc1, 8'hd0, 8'hd1, 8'hd2, 8'hd3: begin
                    cls = C_RM; rk = R_SHIFT; sz = o[0] ? osz : 2'd0;
                    aluop = 5'd16 + {2'b0, rf == 6 ? 3'd4 : rf}; rm_read = 1; rm_write = 1;
                end
                8'hc2, 8'hc3: cls = C_RET;
                8'hc4, 8'hc5: begin cls = C_LXS; supported = memop; end
                8'hc6, 8'hc7: begin cls = C_RM; rk = R_MOVI; sz = o[0] ? osz : 2'd0; rm_write = 1; supported = rf == 0; end
                8'hc8: cls = C_ENTER;
                8'hc9: cls = C_LEAVE;
                8'hca, 8'hcb: cls = C_RETF;
                8'hcc, 8'hcd, 8'hce: cls = C_INT;
                8'hcf: cls = C_IRET;
                8'hd7: cls = C_XLAT;
                8'hd6: cls = C_FLAG;                                              // SALC
                8'hd8, 8'hd9, 8'hda, 8'hdb, 8'hdc, 8'hdd, 8'hde, 8'hdf: cls = C_FPU;
                8'he0, 8'he1, 8'he2, 8'he3: cls = C_LOOP;
                8'he4, 8'he5, 8'he6, 8'he7, 8'hec, 8'hed, 8'hee, 8'hef: begin cls = C_IO; sz = o[0] ? osz : 2'd0; end
                8'he8: cls = C_CALL;
                8'he9, 8'heb: cls = C_JMP;
                8'hea: cls = C_JMPFAR;
                8'hf4: cls = C_HLT;
                8'hf6, 8'hf7: begin
                    cls = C_RM; sz = o[0] ? osz : 2'd0; rm_read = 1;
                    case (rf)
                        0, 1: begin rk = R_TESTI; aluop = 12; end
                        2: begin rk = R_NOT; aluop = 11; rm_write = 1; end
                        3: begin rk = R_NEG; aluop = 10; rm_write = 1; end
                        default: rk = R_MUL;
                    endcase
                end
                8'hfe, 8'hff: begin
                    cls = C_RM; sz = o[0] ? osz : 2'd0;
                    case (rf)
                        0, 1: begin rk = R_INCDEC; aluop = rf == 0 ? 5'd8 : 5'd9; rm_read = 1; rm_write = 1; end
                        2: begin rk = R_CALLM; rm_read = 1; supported = o[0]; end
                        3: begin rk = R_FARM; supported = o[0] && memop; end
                        4: begin rk = R_JMPM; rm_read = 1; supported = o[0]; end
                        5: begin rk = R_FARM; supported = o[0] && memop; end
                        6: begin rk = R_PUSHM; rm_read = 1; supported = o[0]; end
                        default: supported = 0;
                    endcase
                end
                default: begin
                    if (o[7:4] == 4'h4) cls = C_INCR;
                    else if (o[7:4] == 4'h5) cls = o[3] ? C_POPR : C_PUSHR;
                    else if (o[7:4] == 4'h7) cls = C_JCC;
                    else if (o[7:4] == 4'hb) begin cls = C_MOVRI; sz = o[3] ? osz : 2'd0; end
                    else supported = 0;
                end
            endcase
        end else begin
            case (o)
                8'h00: begin cls = C_SYS; supported = rf <= 5; end
                8'h01: begin cls = C_SYS; supported = rf != 5 && (memop || rf == 4 || rf == 6); end
                8'h08, 8'h09: cls = C_CACHE;                                    // INVD, WBINVD
                8'h0b: cls = C_UD;                                              // UD2
                8'h30, 8'h31, 8'h32: cls = C_SYS;                               // WRMSR, RDTSC, RDMSR
                8'hb0, 8'hb1: begin cls = C_RM; rk = R_CMPXCHG; sz = o[0] ? osz : 2'd0; aluop = 7; rm_read = 1; rm_write = 1; end
                8'hc0, 8'hc1: begin cls = C_RM; rk = R_XADD; sz = o[0] ? osz : 2'd0; aluop = 0; rm_read = 1; rm_write = 1; end
                8'hc7: cls = C_CX8;
                8'h21, 8'h23: begin cls = C_SYS; supported = mod == 3 && !(cr4[3] && rf[2:1] == 2'b10); end
                8'h02, 8'h03: begin cls = C_SYS; end
                8'h06, 8'ha2: cls = C_SYS;
                8'haa: begin cls = C_SYS; supported = smm; end                 // RSM
                8'h20, 8'h22: begin cls = C_SYS; supported = mod == 3 && rf != 1 && rf <= 4; end
                8'ha0, 8'ha8: cls = C_PUSHSEG;
                8'ha1, 8'ha9: cls = C_POPSEG;
                8'ha3, 8'hab, 8'hb3, 8'hbb: begin
                    cls = C_RM; rk = R_BT; aluop = o == 8'ha3 ? 5'd26 : o == 8'hab ? 5'd27 : o == 8'hb3 ? 5'd28 : 5'd29;
                    rm_read = 1; rm_write = o != 8'ha3;
                end
                8'hba: begin
                    cls = C_RM; rk = R_BTI; aluop = 5'd22 + {2'b0, rf}; rm_read = 1; rm_write = rf != 4;
                    supported = rf >= 4;
                end
                8'ha4, 8'ha5, 8'hac, 8'had: begin
                    cls = C_RM; rk = R_SHD; aluop = o[3] ? 5'd25 : 5'd24; rm_read = 1; rm_write = 1;
                end
                8'haf: begin cls = C_RM; rk = R_IMUL2; rm_read = 1; end
                8'hb2, 8'hb4, 8'hb5: begin cls = C_LXS; supported = memop; end
                8'hb6, 8'hb7, 8'hbe, 8'hbf: begin cls = C_RM; rk = R_MOVX; sz = o[0] ? 2'd1 : 2'd0; rm_read = 1; end
                8'hbc, 8'hbd: begin cls = C_RM; rk = R_BSF; aluop = o[0] ? 5'd31 : 5'd30; rm_read = 1; end
                8'hc8, 8'hc9, 8'hca, 8'hcb, 8'hcc, 8'hcd, 8'hce, 8'hcf: cls = C_CONV;
                default: begin
                    if (o[7:4] == 4'h8) cls = C_JCC;
                    else if (o[7:4] == 4'h9) begin cls = C_RM; rk = R_SETCC; sz = 0; rm_write = 1; end
                    else supported = 0;
                end
            endcase
        end
        nb = sz == 0 ? 3'd1 : sz == 1 ? 3'd2 : 3'd4;
        // REP and REPNE are ignored by non-string instructions.
    end

    // ------------------------------------------------------------------
    // ALU, shared by all steps. Inputs are selected per class.
    logic [4:0] a_op, a_count;
    logic [1:0] a_size;
    logic [31:0] a_a, a_b, a_res, a_flags;
    logic a_writes;
    p5_x86_alu alu (.op(a_op), .size(a_size), .a(a_a), .b(a_b), .count(a_count),
                    .flags_in(eflags), .result(a_res), .flags_out(a_flags), .writes(a_writes));

    // Operand values available at the compute step
    logic [31:0] rmval, regval, immval;
    assign rmval = memop ? (m_rd & szmask(sz)) : rget(sz, rm);
    assign regval = rget(sz, rf);
    always_comb begin
        if (d_op == 8'h83 || d_op == 8'h6b || (d_op == 8'h6a && !d_two)) immval = sx8(d_imm[7:0]);
        else if (sz == 1 && d_op != 8'h6a) immval = {16'b0, d_imm[15:0]};
        else immval = d_imm;
    end

    always_comb begin
        a_op = aluop;
        a_size = sz;
        a_a = rmval;
        a_b = regval;
        a_count = 1;
        case (cls)
            C_RM: case (rk)
                R_ALU: begin a_a = d_op[1] ? regval : rmval; a_b = d_op[1] ? rmval : regval; end
                R_GRP1, R_TESTI: a_b = (d_op == 8'h83) ? sx8(d_imm[7:0]) & szmask(sz) : d_imm & szmask(sz);
                R_SHIFT: a_count = d_op == 8'hd0 || d_op == 8'hd1 ? 5'd1 :
                                   d_op == 8'hd2 || d_op == 8'hd3 ? R[1][4:0] : d_imm[4:0];
                R_SHD: begin a_b = regval; a_count = d_op[0] ? R[1][4:0] : d_imm[4:0]; end
                R_BT: a_b = regval;
                R_BTI: begin a_b = d_imm; a_op = 5'd26 + {3'b0, rf[1:0]}; end
                R_BSF: begin a_a = regval; a_b = rmval; end
                R_INCDEC: a_b = 1;
                R_CMPXCHG: begin a_a = rget(sz, 0); a_b = rmval; end
                default: ;
            endcase
            C_ALUA: begin a_a = rget(sz, 0); a_b = d_imm & szmask(sz); end
            C_INCR: begin a_op = d_op[3] ? 5'd9 : 5'd8; a_a = rget(osz, d_op[2:0]); a_size = osz; end
            C_STR: begin a_op = 7; a_a = t0; a_b = t1; end
            default: ;
        endcase
    end

    // Multiplication (combinational)
    logic [63:0] mul_u, mul_s;
    logic [31:0] mul_a, mul_b;
    always_comb begin
        mul_a = rk == R_IMUL2 ? regval : rk == R_IMUL3 ? rmval : rget(sz, 0);
        mul_b = rk == R_IMUL2 ? rmval : rk == R_IMUL3 ? immval : rmval;
        mul_u = {32'b0, mul_a & szmask(sz)} * {32'b0, mul_b & szmask(sz)};
        if (sz == 0) mul_s = 64'($signed({{56{mul_a[7]}}, mul_a[7:0]}) * $signed({{56{mul_b[7]}}, mul_b[7:0]}));
        else if (sz == 1) mul_s = 64'($signed({{48{mul_a[15]}}, mul_a[15:0]}) * $signed({{48{mul_b[15]}}, mul_b[15:0]}));
        else mul_s = 64'($signed({{32{mul_a[31]}}, mul_a}) * $signed({{32{mul_b[31]}}, mul_b}));
    end

    // String unit
    logic [31:0] si_v, di_v, cx_v, step_v;
    logic [2:0] str_seg;
    assign si_v = d_asz ? R[6] : {16'b0, R[6][15:0]};
    assign di_v = d_asz ? R[7] : {16'b0, R[7][15:0]};
    assign cx_v = d_asz ? R[1] : {16'b0, R[1][15:0]};
    assign step_v = eflags[10] ? -{29'b0, nb} : {29'b0, nb};
    assign str_seg = d_segv ? d_seg : 3'(DS);

    // Stack
    logic ss32;
    logic [31:0] esp_v;
    assign ss32 = pe && sbig[SS];
    assign esp_v = ss32 ? R[4] : {16'b0, R[4][15:0]};
    function automatic logic [31:0] soff(input logic [31:0] o);
        soff = ss32 ? o : {16'b0, o[15:0]};
    endfunction
    function automatic logic [31:0] new_esp(input logic [31:0] delta);
        logic [31:0] v;
        v = R[4] + delta;
        new_esp = ss32 ? v : {R[4][31:16], v[15:0]};
    endfunction

    logic [31:0] seq_eip;
    logic cur32;                       // code size of the executing instruction
    assign seq_eip = cur32 ? eip + {28'b0, d_len} : {16'b0, eip[15:0] + {12'b0, d_len}};
    function automatic logic [31:0] branch(input logic [31:0] rel);
        logic [31:0] t;
        t = seq_eip + rel;
        branch = d_osz ? t : {16'b0, t[15:0]};
    endfunction

    // ------------------------------------------------------------------
    // x87 unit (p5_fpu). The core runs the memory transfers of each
    // ESC instruction in the order of QEMU's translate.c and helpers:
    // loads, then the operation, then stores, then the pop or FNINIT.
    logic fgo, ffin, fenv_wr, fst_wr, fpu_done, fpu_ud, fpu_unsup;
    logic [2:0] fenv_widx, fst_widx, fi;
    logic [15:0] fpu_fsw, fpu_fcw;
    logic [31:0] fenv_wdata;
    logic fpu_nostore, fpu_idle;
    logic x_wait, x_ok, x_pair, x_fire, x_xch;
    logic [63:0] x_store;
    logic [79:0] fmval, fst_wdata, fpu_sval, fpu_st_rd;
    logic [63:0] fq;
    logic [31:0] fpu_env_rd, f_ip, f_dp;
    logic [15:0] f_cs, f_ds;
    logic [7:0][79:0] fpu_st;
    logic [7:0] fpu_empty;
    logic [5:0] fop;
    assign fop = {d_op[2:0], rf};
    p5_fpu #(.REF(FP_REF)) fpu (
        .nostore(fpu_nostore), .env_real(!pe || vm), .env_32(d_osz),
        .clk, .rst_n, .go(fgo), .opc({d_op[2:0], d_modrm}), .memop, .mval(fmval), .done(fpu_done),
        .ud(fpu_ud), .unsup(fpu_unsup), .sval(fpu_sval), .fin(ffin),
        .fip_in(f_ip), .fdp_in(f_dp), .fcs_in(f_cs), .fds_in(f_ds),
        .env_rd_idx(fenv_wr ? fenv_widx : 3'(k - 7'd51)), .env_rd(fpu_env_rd),
        .st_idx(fst_wr ? fst_widx : fi), .st_rd(fpu_st_rd),
        .env_wr(fenv_wr), .env_wdata(fenv_wdata), .st_wr(fst_wr), .st_wdata(fst_wdata),
        .fsw(fpu_fsw), .fcw_out(fpu_fcw), .st_out(fpu_st), .empty_out(fpu_empty),
        .x_opc({ux.op[2:0], ux.modrm}), .x_memop(ux.modrm[7:6] != 3), .x_mem({p_rhi, p_rdata[0]}),
        .x_wait, .x_ok, .x_pair, .x_store, .x_fire, .x_xch, .x_xi(vx.modrm[2:0]),
        .x_ip(eip), .x_xip(ueip), .x_dp(uq.off), .x_cs(sel[CS]), .x_ds(sel[ea_seg]), .idle(fpu_idle)
    );
    // Memory plan of an ESC instruction with a memory operand. Sizes in
    // bytes; 10 is an m80 operand (qword then word), 11 packed BCD (bytes).
    localparam logic [2:0] FE_NONE = 0, FE_LDENV = 1, FE_STENV = 2, FE_RSTOR = 3, FE_SAVE = 4;
    logic [3:0] f_ld, f_st;
    logic [2:0] f_env;
    logic [6:0] f_bytes;
    always_comb begin
        f_ld = 0; f_st = 0; f_env = FE_NONE;
        if (!fop[3]) f_ld = fop[5:4] == 2 ? 4'd8 : fop[5:4] == 3 ? 4'd2 : 4'd4;
        else case (fop)
            6'h08, 6'h18: f_ld = 4;
            6'h28, 6'h3d: f_ld = 8;
            6'h38, 6'h0d: f_ld = 2;
            6'h1d: f_ld = 10;
            6'h3c: f_ld = 11;
            6'h0a, 6'h0b, 6'h1a, 6'h1b, 6'h19: f_st = 4;
            6'h2a, 6'h2b, 6'h29, 6'h3f: f_st = 8;
            6'h3a, 6'h3b, 6'h39, 6'h0f, 6'h2f: f_st = 2;
            6'h1f: f_st = 10;
            6'h3e: f_st = 11;
            6'h0c: f_env = FE_LDENV;
            6'h0e: f_env = FE_STENV;
            6'h2c: f_env = FE_RSTOR;
            6'h2e: f_env = FE_SAVE;
            default: ;
        endcase
        if (f_env == FE_LDENV || f_env == FE_STENV) f_bytes = d_osz ? 7'd28 : 7'd14;
        else if (f_env != FE_NONE) f_bytes = d_osz ? 7'd108 : 7'd94;
        else f_bytes = 7'(f_ld >= 10 || f_st >= 10 ? 4'd10 : f_ld | f_st);
    end

    // Outputs
    always_comb begin
        for (int i = 0; i < 8; i++) begin
            gpr[i*16 +: 16] = R[i][15:0];
            gpr_hi[i*16 +: 16] = R[i][31:16];
        end
    end
    assign cs = sel[CS];
    assign ds = sel[DS];
    assign es = sel[ES];
    assign ss = sel[SS];
    assign ip = eip[15:0];
    assign eip_out = eip;
    assign eflags_out = eflags;
    assign flags = eflags[15:0];
    assign fs_base = sbase[FS];
    assign gs_base = sbase[GS];
    assign ldtr_limit = ldtr_limit_r;
    assign pc = xf ? sbase[CS] + eip : d_pc;
    assign op = xf ? (xf_started ? d_first : 8'h00) : d_first;
    assign next_pc = sbase[CS] + (fast_u ? ueip : n_eip);
    // INTR is sampled at HLT, at instruction boundaries and between REP
    // iterations. STI, MOV SS and POP SS inhibit it for one instruction
    // (Intel 241430-004 ch. 14 and 25).
    assign intr_ack = rst_n && ((state == HALT && !wake) || (state == IDLE && !inhibit)) && !event_now && eflags[9] && intr;
    assign inta_req = state == INTA;
    logic retire_u;                     // microcoded retirement
    assign retire_u = rst_n && ((state == FIN && !hw_int) || (state == EXEC && io_req && io_ready && io_last));
    assign retire = retire_u || fast_u;
    assign retire2 = fast_v;
    assign unsupported = state == STOP;
    assign shutdown = state == SHUT;
    assign smiact_n = !smm;
    assign ferr_n = !fpu_fsw[7];
    logic far;                          // CS may have changed: decode again
    assign far = cls == C_JMPFAR || cls == C_CALLFAR || cls == C_RETF || cls == C_IRET || cls == C_INT ||
                 (cls == C_RM && rk == R_FARM);
    assign ucode_redirect = (retire_u && (next_pc != ux.pnext || smc || ex_flag || far)) || (state == FIN && hw_int);
    assign redirect = ucode_redirect || fast_redirect;
    assign redirect_target = fast_redirect ? fast_target : next_pc;

    // ------------------------------------------------------------------
    // Main sequencer
    task automatic mreq(input logic w, input logic [1:0] s, input logic [31:0] a, input logic [31:0] v);
        m_valid <= 1;
        m_write <= w;
        m_size <= s;
        m_addr <= a;
        m_data <= v & szmask(s);
        m_sup <= 0;
        m_probe <= 0;
        m_desc <= 0;
    endtask
    // Access byte of the descriptor at a: set A or change B in a locked read-modify-write.
    task automatic mreq_d(input logic [31:0] a, input logic [7:0] v);
        mreq(1, 0, a + 32'd5, {24'b0, v});
        m_sup <= 1;
        m_desc <= 1;
    endtask
    // Far-transfer stack access without a stack switch: at the current privilege level (241430-004 sec. 12.8.3).
    task automatic mreq_f(input logic w, input logic [1:0] s, input logic [31:0] a, input logic [31:0] v);
        mreq(w, s, a, v);
    endtask
    // Implicit supervisor access: descriptor tables, the TSS, interrupt
    // frames and, as in QEMU's helpers, far-transfer stack accesses.
    task automatic mreq_k(input logic w, input logic [1:0] s, input logic [31:0] a, input logic [31:0] v);
        mreq(w, s, a, v);
        m_sup <= 1;
    endtask
    // Check that linear bytes a..last are writable (or readable) without a transfer.
    task automatic mprobe(input logic w, input logic sup, input logic [31:0] a, input logic [31:0] last);
        m_valid <= 1;
        m_write <= w;
        m_size <= 0;
        m_addr <= a;
        m_last <= last;
        m_data <= 0;
        m_sup <= sup;
        m_probe <= 1;
        m_desc <= 0;
    endtask
    task automatic mreq8(input logic w, input logic [31:0] a, input logic [63:0] v);
        mreq(w, 2'd3, a, v[31:0]);
        m_data <= v;
    endtask
    // Complete an ESC instruction: pop/FNINIT and the FIP/FDP updates in
    // p5_fpu, FNSTSW AX, then retire.
    task automatic fpu_end(input logic [31:0] off);
        ffin <= 1;
        f_ip <= eip;
        f_cs <= sel[CS];
        f_dp <= off;
        f_ds <= sel[ea_seg];
        if (!memop && fop == 6'h3c) R[0][15:0] <= fpu_fsw;
        finish(seq_eip);
    endtask
    task automatic iorq(input logic w, input logic [1:0] s, input logic [15:0] p, input logic [31:0] v, input logic last);
        io_req <= 1;
        io_wr <= w;
        io_sz <= s == 0 ? 3'd1 : s == 1 ? 3'd2 : 3'd4;
        io_port <= p;
        io_data <= v & szmask(s);
        io_last <= last;
    endtask
    task automatic rset(input logic [1:0] s, input logic [2:0] i, input logic [31:0] v);
        if (s == 0) begin
            if (i[2]) R[{1'b0, i[1:0]}][15:8] <= v[7:0];
            else R[{1'b0, i[1:0]}][7:0] <= v[7:0];
        end else if (s == 1) R[i][15:0] <= v[15:0];
        else R[i] <= v;
    endtask
    task automatic finish(input logic [31:0] target);
        n_eip <= target;
        state <= FIN;
    endtask
    task automatic halt_stop;
        state <= STOP;
    endtask
    // I/O permission bitmap check, Intel 241430-004 ch. 15 and QEMU check_io:
    // a 32-bit TSS (type 9 as loaded) of at least 104 bytes; the bitmap offset
    // at TSS+66h; both bitmap bytes within the limit; all bits of the
    // accessed ports clear. Otherwise #GP(0).
    task automatic io_check(input logic [15:0] p, input logic [2:0] b);
        io_cport <= p;
        io_cbytes <= b;
        ik <= 0;
        state <= IOCHK;
    endtask
    // Start a descriptor load; real mode loads complete at once.
    task automatic load_seg(input dkind_t kind, input logic [2:0] s, input logic [15:0] selector);
        dkind <= kind;
        dseg <= s;
        dsel <= selector;
        dk <= 0;
        state <= DESC;
    endtask
    // ------------------------------------------------------------------
    // U and V pipes. D2 forms addresses; EX reads the data cache, runs the
    // ALUs and commits. Load-op instructions take 2 and load-op-store
    // instructions 3 EX clocks (Intel 241430-004 appendix F). An instruction
    // that needs more than cache hits (a miss, a TLB walk, a line crossing, a
    // fault) is left to the sequencer, which starts it from the beginning:
    // nothing has been committed.
    logic [31:0] esp_d2, udelta;
    logic [7:0][31:0] regs_d2;
    logic [31:0] uoff2, voff2;
    logic [2:0] useg2, vseg2;
    function automatic logic [31:0] esp_delta(input uop_t u);
        esp_delta = u.push ? -{29'b0, u.size, 1'b0} : u.pop ? {29'b0, u.size, 1'b0} : 32'd0;
    endfunction
    function automatic logic [31:0] add_esp(input logic [31:0] e, input logic [31:0] delta);
        logic [31:0] v;
        v = e + delta;
        add_esp = ss32 ? v : {e[31:16], v[15:0]};
    endfunction
    always_comb begin
        // The stack engine forwards the ESP of pushes and pops leaving EX;
        // any other write of an address register costs a clock (AGI).
        esp_d2 = R[4];
        if (fast_u) esp_d2 = add_esp(esp_d2, esp_delta(uux));
        if (fast_v) esp_d2 = add_esp(esp_d2, esp_delta(uvx));
        regs_d2 = R;
        regs_d2[4] = esp_d2;
        udelta = esp_delta(uu2);
    end
    p5_agu agu_u (.d(u2), .r(regs_d2), .off(uoff2), .seg(useg2));
    p5_agu agu_v (.d(v2), .r(regs_d2), .off(voff2), .seg(vseg2));
    function automatic addr_t address(input packet_t d, input uop_t u, input logic [31:0] ea,
                                      input logic [2:0] eseg, input logic [31:0] esp);
        logic [31:0] o, ip_last;
        logic [2:0] g;
        logic [3:0] n;
        n = 4'd1 << u.size;
        o = ea;
        g = eseg;
        if (u.push || u.pop) begin
            o = u.push ? esp - {28'b0, n} : esp;
            if (!ss32) o[31:16] = 0;
            g = 3'(SS);
        end else if (!d.has_modrm) begin           // MOV AL/AX/EAX with an absolute offset
            o = d.asz ? d.imm : {16'b0, d.imm[15:0]};
            g = d.segv ? d.seg : 3'(DS);
        end
        address.off = o;
        address.lin = sbase[g] + o;
        ip_last = d.pc - sbase[CS] + {28'b0, d.len} - 32'd1;
        address.ok = !(ip_last > slimit[CS]);
        if (u.mrd || u.mwr)
            address.ok = address.ok && seg_ok(g, o, {3'b0, n}, u.mwr) &&
                         {1'b0, address.lin[4:0]} + {2'b0, n} <= 6'd32 &&
                         !(ac_on && (address.lin[2:0] & 3'(n - 4'd1)) != 0);
    endfunction
    assign ua2 = address(u2, uu2, uoff2, useg2, esp_d2);
    assign va2 = address(v2, uv2, voff2, vseg2, add_esp(esp_d2, udelta));
    logic agi, d2_slot;
    logic [7:0] ex_wr, d2_ard;
    always_comb begin
        ex_wr = (fast_u ? uux.wr : 8'h0) | (fast_v ? uvx.wr : 8'h0);
        d2_ard = uu2.ard | (v2.valid ? uv2.ard : 8'h0);
        if (uu2.push || uu2.pop || (v2.valid && (uv2.push || uv2.pop))) d2_ard[4] = 1;
        agi = (ex_wr & d2_ard) != 0;
        d2_slot = (state == IDLE && !ux.valid && !intr_ack && !event_now && !fast_redirect) ||
                  (fast_u && (!vx.valid || fast_v)) || (state == FIN && retire_u && !vx.valid);
        d2_go = u2.valid && d2_slot && !agi && !redirect && !fast_kill;
    end

    // EX operands
    logic [1:0][4:0] bank_first, bank_last;
    logic bank_conflict, no_pipes, fp_nm, ex_hold, fp_pair;
    logic [1:0] fx, fx_last;
    logic [31:0] ub, vb, ualu, valu, uld, vld, ufl, vfl, useq, vseq, utgt, vtgt;
    logic [31:0] next_u, next_v;
    assign next_u = sbase[CS] + ueip;
    assign next_v = sbase[CS] + veip;
    logic ujump, vjump, unused_uw, unused_vw, usmc, vsmc;
    function automatic logic [31:0] merge_reg(input logic [31:0] old, input logic [1:0] s, input logic high,
                                              input logic [31:0] v);
        merge_reg = s == 0 ? (high ? {old[31:16], v[7:0], old[7:0]} : {old[31:8], v[7:0]}) :
                    s == 1 ? {old[31:16], v[15:0]} : v;
    endfunction
    function automatic logic [7:0][31:0] write_reg(input logic [7:0][31:0] r, input uop_t u, input packet_t d,
                                                   input logic [31:0] v, input logic [31:0] esp);
        logic [1:0] s;
        logic [2:0] i;
        write_reg = r;
        if (u.push || u.pop) write_reg[4] = add_esp(esp, esp_delta(u));
        s = u.movx ? (d.osz ? 2'd2 : 2'd1) : u.size;
        i = s == 0 ? {1'b0, u.dreg[1:0]} : u.dreg;
        if (u.dwr) write_reg[i] = merge_reg(r[i], s, u.dreg[2], v);
    endfunction
    function automatic logic [31:0] operand_b(input packet_t d, input uop_t u, input logic [31:0] ld,
                                              input logic [31:0] off, input logic [31:0] fl);
        logic [31:0] v;
        v = u.mrd ? ld : rget(u.size, d.modrm[2:0]);
        if (u.setcc) operand_b = {31'b0, cond(d.op[3:0], fl)};
        else if (u.b == B_REG) operand_b = rget(u.size, u.breg);
        else if (u.b == B_IMM) operand_b = u.imm;
        else if (u.b == B_LEA) operand_b = off;
        else if (u.movx && u.size == 0) operand_b = {{24{u.sx && v[7]}}, v[7:0]};
        else if (u.movx) operand_b = {{16{u.sx && v[15]}}, v[15:0]};
        else operand_b = v;
    endfunction
    function automatic logic [31:0] seq_of(input logic [31:0] e, input logic [3:0] l);
        seq_of = code32 ? e + {28'b0, l} : {16'b0, e[15:0] + {12'b0, l}};
    endfunction
    function automatic logic [31:0] target_of(input packet_t d, input logic [31:0] sq);
        logic [31:0] rel, t;
        rel = !d.two && (d.op == 8'heb || d.op[7:4] == 4'h7) ? sx8(d.imm[7:0]) : d.osz ? d.imm : sx16(d.imm[15:0]);
        t = sq + rel;
        target_of = d.osz ? t : {16'b0, t[15:0]};
    endfunction
    // A store at a..a+7 that touches instruction bytes already fetched. The
    // instructions behind it are fetched again (the P5 compares linear
    // addresses of prefetched code with stores the same way).
    function automatic logic near_bytes(input logic [31:0] a, input logic [31:0] base, input logic [31:0] n);
        near_bytes = a - base < n || base - a < 32'd8;
    endfunction
    function automatic logic hits_pipe(input logic [31:0] a, input logic with_v);
        hits_pipe = (with_v && vx.valid && near_bytes(a, vx.pc, {28'b0, vx.len})) ||
                    (u2.valid && near_bytes(a, u2.pc, {28'b0, u2.len})) ||
                    (v2.valid && near_bytes(a, v2.pc, {28'b0, v2.len})) ||
                    (px.n != 0 && near_bytes(a, px.pc, {28'b0, px.n})) ||
                    near_bytes(a, qpc, fetch_pc - qpc);
    endfunction
    p5_x86_alu alu_u (.op(uux.alu), .size(uux.movx ? osz : uux.size),
        .a(uux.a_rm && uux.mrd ? uld : rget(uux.size, uux.dreg)), .b(ub), .count(uux.cnt),
        .flags_in(eflags), .result(ualu), .flags_out(ufl), .writes(unused_uw));
    p5_x86_alu alu_v (.op(uvx.alu), .size(uvx.size),
        .a(uvx.a_rm && uvx.mrd ? vld : rget(uvx.size, uvx.dreg)), .b(vb), .count(uvx.cnt),
        .flags_in(fl_u), .result(valu), .flags_out(vfl), .writes(unused_vw));
    always_comb begin
        uld = p_rdata[0] & szmask(uux.size);
        vld = p_rdata[1] & szmask(uvx.size);
        ub = operand_b(ux, uux, uld, uq.off, eflags);
        vb = operand_b(vx, uvx, vld, vq.off, eflags);
        useq = seq_of(eip, ux.len);
        utgt = target_of(ux, useq);
    end
    assign fl_u = uux.fl ? ufl : eflags;
    assign fl_v = uvx.fl ? vfl : fl_u;
    always_comb begin
        ujump = uux.br == BR_JMP || uux.br == BR_CALL || (uux.br == BR_JCC && cond(ux.op[3:0], eflags));
        ueip = ujump ? utgt : useq;
        vseq = seq_of(ueip, vx.len);
        vtgt = target_of(vx, vseq);
        vjump = uvx.br == BR_JMP || uvx.br == BR_CALL || (uvx.br == BR_JCC && cond(vx.op[3:0], fl_u));
        veip = vjump ? vtgt : vseq;
    end
    always_comb begin
        R_u = write_reg(R, uux, ux, uux.fp ? {16'b0, fpu_fsw} : ualu, R[4]);   // FNSTSW AX
        R_v = write_reg(R_u, uvx, vx, valu, R_u[4]);

        // Data cache: eight 4-byte banks; V waits for U on a shared bank.
        for (int i = 0; i < 2; i++) begin
            logic [31:0] l;
            logic [1:0] z;
            l = i == 0 ? uq.lin : vq.lin;
            z = i == 0 ? uux.size : uvx.size;
            bank_first[i] = {2'b0, l[4:2]};
            bank_last[i] = 5'((l[4:0] + (5'd1 << z) - 5'd1) >> 2);
        end
        bank_conflict = (uux.mrd || uux.mwr) && (uvx.mrd || uvx.mwr) &&
                        (bank_first[0] <= bank_last[1] && bank_first[1] <= bank_last[0]);
        p_addr = pipe_phys;
        p_wt = pipe_pwt;
        p_size[0] = uux.size;
        p_size[1] = uvx.size;
        p_wdata[0] = uux.fp ? x_store[31:0] : uux.br == BR_CALL ? useq : ualu;
        p_whi = x_store[63:32];
        p_wdata[1] = uvx.br == BR_CALL ? vseq : valu;

    end
    always_comb begin
        // Breakpoints, single stepping and branch traces run one
        // instruction at a time in the sequencer.
        no_pipes = state != IDLE || eflags[8] || eflags[16] || dr[7][7:0] != 0 || tr12[1] || intr_ack || event_now ||
                   fast_redirect;
        usmc = uux.mwr && hits_pipe(uq.lin, 1'b1);
        vsmc = uvx.mwr && hits_pipe(vq.lin, 1'b0);
        // An x87 instruction waits in E for the FPU; #NM is left to the
        // microcode. An integer instruction directly behind an FP pair waits one
        // clock (Intel 241428-003 sec. 3.6.2).
        fp_nm = uux.fp && (cr0[2] || cr0[3]);
        ex_hold = ux.valid && uux.fast && uq.ok && !no_pipes && !fp_nm && (uux.fp ? x_wait : fp_pair);
        u_can = ux.valid && uux.fast && uq.ok && !no_pipes && !(ujump && utgt > slimit[CS]) &&
                !ex_hold && !fp_nm && (!uux.fp || x_ok) &&
                (!(uux.mrd || uux.mwr) || (pipe_ok[0] && p_hit[0] && (!uux.mwr || p_wr_ok[0])));
        v_can = u_can && vx.valid && uvx.fast && vq.ok && !dbg_single && !usmc && !bank_conflict && (!uvx.fp || x_pair) &&
                next_u == ux.pnext && !(vjump && vtgt > slimit[CS]) &&
                (!(uvx.mrd || uvx.mwr) || (pipe_ok[1] && p_hit[1] && (!uvx.mwr || p_wr_ok[1])));
        fx_last = v_can && uvx.clocks > uux.clocks ? uvx.clocks : uux.clocks;
        fast_u = u_can && fx >= fx_last;
        fast_v = fast_u && v_can;
        x_fire = fast_u && uux.fp;
        x_xch = fast_v && uvx.fxch;
        p_use = {fast_v && (uvx.mrd || uvx.mwr), fast_u && (uux.mrd || uux.mwr)};
        p_we = {fast_v && uvx.mwr, fast_u && uux.mwr};
        fast_kill = fast_u && (fast_v ? next_v != vx.pnext || usmc || vsmc : usmc || next_u != ux.pnext);
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            fx <= 0;
            fp_pair <= 0;
            fast_redirect <= 0;
            fast_target <= 0;
        end else begin
            fx <= u_can && !fast_u ? fx + 2'd1 : 2'd0;
            fp_pair <= x_xch;
            // A mispredicted branch is detected in EX and steers PF from WB.
            fast_redirect <= fast_kill;
            fast_target <= fast_v ? next_v : next_u;
        end
    end

    // Branch history: near control transfers update the BTB as they retire.
    logic ucode_near;
    assign ucode_near = cls == C_JCC || cls == C_JMP || cls == C_CALL || cls == C_RET || cls == C_LOOP ||
                        (cls == C_RM && (rk == R_JMPM || rk == R_CALLM));
    always_comb begin
        btb_upd_pc = fast_v ? vx.pc : ux.pc;
        btb_upd_target = fast_v ? next_v : next_pc;
        btb_upd = fast_u ? (fast_v ? uvx.br != BR_NONE : uux.br != BR_NONE) :
                  retire_u && !in_int && !ex_flag && ucode_near;
        btb_upd_taken = btb_upd_target != btb_upd_pc + {28'b0, fast_v ? vx.len : ux.len};
    end

    // Performance events, Intel 241430-004 table 26-4. ASSUMPTION: accesses of
    // microcoded instructions count when they complete; a taken branch or BTB
    // hit counts once per branch; FLOPs count x87 arithmetic instructions.
    logic [41:0][1:0] pev;
    logic [1:0] use_rd, use_wr;
    logic seq_acc;
    always_comb begin
        use_rd = {p_use[1] && uvx.mrd, p_use[0] && uux.mrd};
        use_wr = p_we;
        seq_acc = m_valid && mm_done && !mm_fault && !m_probe;
        pev = '0;
        pev[0] = {1'b0, use_rd[0]} + {1'b0, use_rd[1]} + {1'b0, seq_acc && !m_write};
        pev[1] = {1'b0, use_wr[0]} + {1'b0, use_wr[1]} + {1'b0, seq_acc && m_write};
        pev[40] = pev[0] + pev[1];
        pev[2] = {1'b0, perf_tlb_d};
        pev[3] = {1'b0, perf_ext.rd_miss};
        pev[4] = {1'b0, perf_ext.wr_miss};
        pev[41] = {1'b0, perf_ext.rd_miss || perf_ext.wr_miss};
        pev[5] = {1'b0, use_wr[0]} + {1'b0, use_wr[1]};
        pev[6] = {1'b0, perf_ext.write_back};
        pev[7] = {1'b0, perf_ext.snoop};
        pev[8] = {1'b0, perf_ext.snoop_hit};
        pev[9] = {1'b0, p_use == 2'b11};
        pev[10] = {1'b0, u_can && vx.valid && uvx.fast && bank_conflict && fx == 0};
        pev[11] = {1'b0, seq_acc && (m_addr[2:0] & 3'((4'd1 << m_size) - 4'd1)) != 0};
        pev[12] = {1'b0, code_line};
        pev[13] = {1'b0, perf_tlb_c};
        pev[14] = {1'b0, perf_ext.code_miss};
        pev[15] = {1'b0, state == DESC && m_valid == 0 && dk > 2} + {1'b0, state == DESC && (!pe || vm)};
        pev[18] = {1'b0, btb_upd || (retire_u && far)};
        pev[19] = {1'b0, take};
        pev[20] = {1'b0, btb_upd && btb_upd_taken};
        pev[21] = {1'b0, redirect};
        pev[22] = {1'b0, retire} + {1'b0, retire2};
        pev[23] = {1'b0, retire2};
        pev[24] = {1'b0, perf_ext.bus_busy};
        pev[26] = {1'b0, m_valid && !m_write && !mm_done};
        pev[27] = {1'b0, m_valid && m_write && !mm_done};
        pev[28] = {1'b0, perf_ext.locked_cycle};
        pev[29] = {1'b0, perf_ext.io_cycle};
        pev[30] = {1'b0, perf_ext.nc_read};
        pev[31] = {1'b0, u2.valid && d2_slot && agi};
        pev[34] = {1'b0, ((ffin && cls == C_FPU) || x_fire) && (!d_op[0] || fop[5:3] == 3'd4 || fop[5:3] == 3'd6)};
        for (int i = 0; i < 4; i++) pev[35 + i] = {1'b0, db_new[i]};
        pev[39] = {1'b0, ev_nmi || intr_ack};
    end
    p5_perf perf (.clk, .rst_n, .cpl, .ev(pev), .we(msr_we && R[1][1:0] != 0), .waddr(R[1][1:0]),
                  .wdata({R[2][7:0], R[0]}), .cesr, .ctr, .pm);

    // Taken-branch indication (IBT) and branch trace messages, ch. 13.
    assign ibt = fast_u ? next_pc != ux.pc + {28'b0, ux.len} || (fast_v && next_v != vx.pc + {28'b0, vx.len}) :
                 state == FIN && (in_int || ex_flag || next_pc != ux.pc + {28'b0, ux.len});

    // LOCK# spans the read and write of a locked instruction.
    // mmu_lock spans that of an A, D or B update.
    assign lock_hold = lock_exec || mmu_lock;
    assign lock_exec = state == EXEC && !in_int && (d_lock || (cls == C_RM && rk == R_XCHG && memop));

    // ------------------------------------------------------------------
    // Exceptions. Intel 241430-004 ch. 14: a fault restores the state at
    // the start of the instruction (REP string instructions keep finished
    // iterations) and enters the handler with EIP at the instruction.
    // Protected-mode entry state
    logic [1:0] i_cpl;
    logic i_outer;
    logic [15:0] i_ss;
    logic [31:0] i_esp, i_slo, i_shi, i_saddr;
    logic [3:0] pj;
    logic [5:0] si;                     // slot of the SMRAM state save map
    logic [31:0] s_cr0, s_eip, s_smbase;
    logic s_halt;
    logic [31:0] ex_err;
    logic [7:0][31:0] snap_R;
    logic [31:0] snap_fl;
    logic [5:0][15:0] snap_sel;
    logic [5:0][31:0] snap_base, snap_limit;
    logic [5:0][7:0] snap_acc;
    logic [5:0] snap_big;
    function automatic logic contributory(input logic [7:0] v);
        contributory = v == 0 || (v >= 10 && v <= 13);
    endfunction
    task automatic take_snapshot;
        snap_cpl <= cpl_r;
        snap_R <= R;
        snap_fl <= eflags;
        snap_sel <= sel;
        snap_base <= sbase;
        snap_limit <= slimit;
        snap_acc <= sacc;
        snap_big <= sbig;
    endtask
    task automatic raise(input logic [7:0] v, input logic [31:0] err);
        logic [7:0] nv;
        logic [31:0] ne;
        nv = v;
        ne = err;
        cache_flush_req <= 0;
        sp_req <= 0;
        // In IDLE nothing has changed yet and the snapshot is being taken.
        if (state != IDLE) begin
            cpl_r <= snap_cpl;
            R <= snap_R;
            eflags <= snap_fl;
            sel <= snap_sel;
            sbase <= snap_base;
            slimit <= snap_limit;
            sacc <= snap_acc;
            sbig <= snap_big;
        end
        m_valid <= 0;
        m_lock <= 0;
        m_sup <= 0;
        m_probe <= 0;
        io_req <= 0;
        // A fault while delivering an exception: Intel 241430-004 table 14-3.
        db_hit <= 0;
        db_trap <= 0;
        if (state == TASK && in_int && (hw_int || ex_flag) && v != 14) ne[0] = 1;     // EXT
        if (in_int && ex_flag && vec == 8) begin                    // shutdown
            evt <= EV_SHUT;
            evt_ret <= SHUT;
            state <= EVT;
        end else begin
            if (v == 1) dr[7][13] <= 0;                             // GD
            if (in_int && ex_flag && ((contributory(vec) && contributory(v)) ||
                                      (vec == 14 && (contributory(v) || v == 14)))) begin
                nv = 8;
                ne = 0;
            end
            vec <= nv;
            ex_err <= ne;
            ex_push <= pe && (nv == 8 || (nv >= 10 && nv <= 14) || nv == 17);
            ex_flag <= 1;
            in_int <= 1;
            k <= 0;
            state <= EXEC;
        end
    endtask
    // Breakpoints of the debug registers that match an access of n bytes,
    // Intel 241430-004 sec. 17.2. kind: 0 code, 1 write, 2 I/O, 3 read.
    function automatic logic [3:0] bp_match(input logic [31:0] a, input logic [2:0] n, input logic [1:0] kind);
        for (int i = 0; i < 4; i++) begin
            logic [1:0] t, l;
            logic [31:0] lo, hi;
            t = dr[7][16 + 4*i +: 2];
            l = dr[7][18 + 4*i +: 2];
            lo = dr[i] & ~{30'b0, l == 3, l[0]};
            hi = lo | {30'b0, l == 3, l[0]};
            bp_match[i] = a <= hi && a + {29'b0, n} - 32'd1 >= lo &&
                          (kind == 0 ? t == 0 : kind == 1 ? t[0] : kind == 2 ? t == 2 && cr4[3] : t == 3);
        end
    endfunction
    logic [3:0] bp_on;                  // enabled by L or G
    assign bp_on = {dr[7][7] | dr[7][6], dr[7][5] | dr[7][4], dr[7][3] | dr[7][2], dr[7][1] | dr[7][0]};
    task automatic data_bp(input logic [31:0] a, input logic [3:0] n, input logic [1:0] kind);
        logic [3:0] m;
        m = bp_match(a, n[3] ? 3'd4 : n[2:0], kind) | (n[3] ? bp_match(a + 32'd4, 3'd4, kind) : 4'd0);
        db_hit <= db_hit | m;
        if ((m & bp_on) != 0) db_trap <= 1;
    endtask
    // Virtual interrupts (CR4.VME, sec. "Virtual-8086 mode extensions"): below
    // IOPL 3 the flag image of the 8086 program shows VIF as IF and IOPL 3.
    logic vme_on;
    assign vme_on = vm && cr4[0] && iopl != 3;
    function automatic logic [31:0] virt_fl(input logic [31:0] f);
        virt_fl = f;
        if (vme_on) begin
            virt_fl[9] = f[19];
            virt_fl[13:12] = 2'b11;
        end
    endfunction
    // MSRs of the P5: machine check address and type, TR12, TSC, CESR, CTR0-1.
    logic msr_ok;
    assign msr_ok = R[1] <= 32'h1 || R[1] == 32'h0e || (R[1] >= 32'h10 && R[1] <= 32'h13);
    // Real-mode style segment for virtual-8086 mode.
    task automatic vm_seg(input logic [2:0] i, input logic [15:0] v);
        sel[i] <= v;
        sbase[i] <= {12'b0, v, 4'b0};
        slimit[i] <= 32'hffff;
        sacc[i] <= 8'hf3;
        sbig[i] <= 0;
    endtask
    task automatic null_seg(input logic [2:0] i);
        sel[i] <= 0;
        sbase[i] <= 0;
        slimit[i] <= 0;
        sacc[i] <= 0;
        sbig[i] <= 0;
    endtask
    // CR0 or CR4 values the processor refuses.
    function automatic logic bad_cr0(input logic [31:0] v);
        bad_cr0 = (v[31] && !v[0]) || (v[29] && !v[30]);
    endfunction
    function automatic logic bad_cr4(input logic [31:0] v);
        bad_cr4 = (v & ~32'h5f) != 0;
    endfunction
    // An unmasked x87 error is pending and must be reported before this
    // instruction: #MF with CR0.NE, otherwise wait for an interrupt unless
    // IGNNE# is active (Intel 241428-003, FERR# and IGNNE#).
    logic fp_hold, fp_wait;
    assign fp_wait = cls == C_WAIT || !((memop && (fop == 6'h0e || fop == 6'h0f || fop == 6'h2e || fop == 6'h2f)) ||
                                        (!memop && ((fop == 6'h1c && rm <= 4) || fop == 6'h3c)));
    assign fp_hold = fpu_fsw[7] && fp_wait && (cr0[5] || ignne_n);
    task automatic fp_error;
        if (cr0[5]) raise(8'd16, 32'd0);
        else if (wake || (intr && eflags[9])) state <= IDLE;
    endtask

    // SMRAM state save map, Intel 241430-004 table 20-1; index 27 and up are
    // the registers it saves in reserved locations.
    logic [15:0] smm_off;
    logic [31:0] smm_val;
    logic [2:0] smm_seg;
    logic [5:0] smm_h;
    always_comb begin
        smm_h = si - 6'd27;
        smm_seg = 3'(smm_h / 6'd3);
        smm_val = 0;
        if (si < 22) smm_off = 16'hfffc - {8'b0, si, 2'b0};
        else case (si)
            22: smm_off = 16'hff94;
            23: smm_off = 16'hff88;
            24: smm_off = 16'hff00;
            25: smm_off = 16'hfefc;
            26: smm_off = 16'hfef8;
            default: smm_off = 16'hff84 - {8'b0, smm_h, 2'b0};
        endcase
        case (si)
            0: smm_val = s_cr0;
            1: smm_val = cr3;
            2: smm_val = eflags;
            3: smm_val = eip;
            4: smm_val = R[7];
            5: smm_val = R[6];
            6: smm_val = R[5];
            7: smm_val = R[4];
            8: smm_val = R[3];
            9: smm_val = R[2];
            10: smm_val = R[1];
            11: smm_val = R[0];
            12: smm_val = dr[6];
            13: smm_val = dr[7];
            14: smm_val = {16'b0, tr_sel};
            15: smm_val = {16'b0, ldtr};
            16: smm_val = {16'b0, sel[GS]};
            17: smm_val = {16'b0, sel[FS]};
            18: smm_val = {16'b0, sel[DS]};
            19: smm_val = {16'b0, sel[SS]};
            20: smm_val = {16'b0, sel[CS]};
            21: smm_val = {16'b0, sel[ES]};
            22: smm_val = idtr_base;
            23: smm_val = gdtr_base;
            24: smm_val = {15'b0, was_halt, 16'b0};
            25: smm_val = 32'h00020000;            // SMBASE relocation, no I/O restart
            26: smm_val = smbase;
            45: smm_val = ldtr_base;
            46: smm_val = {16'b0, ldtr_limit_r};
            47: smm_val = tr_base;
            48: smm_val = tr_limit;
            49: smm_val = {26'b0, cpl_r, tr_type};
            50: smm_val = {idtr_limit, gdtr_limit};
            51: smm_val = cr2;
            52: smm_val = cr4;
            default: case (smm_h % 6'd3)
                0: smm_val = sbase[smm_seg];
                1: smm_val = slimit[smm_seg];
                default: smm_val = {23'b0, sbig[smm_seg], sacc[smm_seg]};
            endcase
        endcase
    end

    task automatic tread(input logic [1:0] s, input logic [31:0] a, input logic [5:0] nxt);
        mreq_k(0, s, a, 0);
        tk_next <= nxt;
    endtask
    task automatic twrite(input logic [1:0] s, input logic [31:0] a, input logic [31:0] v, input logic [5:0] nxt);
        mreq_k(1, s, a, v);
        tk_next <= nxt;
    endtask
    // Near and far transfers fault at the branch when the target lies past
    // the CS limit (Intel 241430-004 ch. 25: JMP, CALL, RET, Jcc, IRET).
    task automatic branch_to(input logic [31:0] target);
        if (target > slimit[CS]) raise(8'd13, 32'd0);
        else finish(target);
    endtask
    task automatic raise_pf;
        cr2 <= mm_fault_lin;
        raise(8'd14, {29'b0, mm_fault_code});
    endtask
    // Segment-check failures: #SS for the stack segment, #GP otherwise.
    task automatic raise_seg(input logic [2:0] s);
        raise(s == SS ? 8'd12 : 8'd13, 32'd0);
    endtask

    logic [31:0] desc_base, desc_limit;
    assign desc_base = {dhi[31:24], dhi[7:0], dlo[31:16]};
    assign desc_limit = dhi[23] ? {dhi[19:16], dlo[15:0], 12'hfff} : {12'b0, dhi[19:16], dlo[15:0]};

    // Selectors reach 64 KiB of an LDT, so a larger limit saturates.
    function automatic logic [15:0] ldt_limit(input logic [31:0] hi, input logic [31:0] lo);
        if (hi[19:16] != 0 || (hi[23] && lo[15:4] != 0)) ldt_limit = 16'hffff;
        else ldt_limit = hi[23] ? {lo[3:0], 12'hfff} : lo[15:0];
    endfunction

    task automatic arch_reset(input logic full);
        for (int i = 0; i < 8; i++) R[i] <= 0;
        R[2] <= 32'h00000517;          // Intel 241430-004 table 4-2: EDX holds the signature
        eflags <= 32'h2;
        eip <= 32'hfff0;
        for (int i = 0; i < 6; i++) begin
            sel[i] <= 0;
            sbase[i] <= 0;
            slimit[i] <= 32'hffff;
            sacc[i] <= 8'h93;
            sbig[i] <= 0;
        end
        sel[CS] <= 16'hf000;
        sbase[CS] <= 32'hffff0000;
        sacc[CS] <= 8'h9b;
        // INIT leaves the caches, CR0.CD and NW, the model-specific registers,
        // SMBASE and the FPU alone (Intel 241430-004 table 16-1).
        cr0 <= full ? RESET_CR0 : {1'b0, cr0[30:29], 29'h10};
        cr2 <= 0; cr3 <= 0; cr4 <= 0;
        for (int i = 0; i < 8; i++) dr[i] <= 0;
        dr[6] <= 32'hffff0ff0;
        dr[7] <= 32'h00000400;
        gdtr_base <= 0; gdtr_limit <= 16'hffff;
        idtr_base <= 0; idtr_limit <= 16'hffff;
        ldtr <= 0; ldtr_base <= 0; ldtr_limit_r <= 0;                      // a null LDTR has no descriptors
        tr_sel <= 0; tr_base <= 0; tr_limit <= 32'hffff; tr_type <= 4'h3;
        cpl_r <= 0; snap_cpl <= 0;
        dcpl <= 0;
        ex_flag <= 0; ex_push <= 0; ex_err <= 0;
        xf <= 0; xf_started <= 0;
        m_sup <= 0; m_probe <= 0; m_last <= 0;
        tlb_flush <= 0; tlb_flush_page <= 0; tlb_flush_addr <= 0;
        cache_flush_req <= 0; cache_flush_wb <= 0; sp_req <= 0; sp_be_n <= 8'hff;
        fgo <= 0; ffin <= 0; fenv_wr <= 0; fst_wr <= 0;
        io_ok <= 0; ins_ok <= 0;
        inhibit <= 0;
        state <= IDLE;
        k <= 0;
        m_valid <= 0; m_lock <= 0; m_desc <= 0; m_write <= 0; m_size <= 0; m_addr <= 0; m_data <= 0;
        io_req <= 0; io_wr <= 0; io_last <= 0; io_sz <= 1; io_port <= 0; io_data <= 0;
        halted <= 0;
        in_int <= 0;
        hw_int <= 0;
        smc <= 0;
        n_eip <= 32'hfff0;
        nmi_block <= 0; was_halt <= 0; inhibit_ss <= 0;
        tf0 <= 0; db_step <= 0; db_task <= 0; db_trap <= 0; db_hit <= 0; tswitched <= 0;
        n_trap <= 0; gi <= 0; pj <= 0; ti <= 0;
    endtask

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            arch_reset(1'b1);
            tr12 <= 0; mca <= 0; mct <= 0; mc_pend <= 0;
            smm <= 0; smbase <= 32'h30000; si <= 0; s_cr0 <= 0; s_eip <= 0; s_smbase <= 0; s_halt <= 0; nmi_saved <= 0;
            nmi_q <= 1; smi_q <= 0; init_q <= 1; flush_q <= 0;
            nmi_pend <= 0; smi_pend <= 0; init_pend <= 0; flush_pend <= 0;
            evt <= EV_FLUSH; evt_ret <= IDLE; bt_target <= 0; bt_code32 <= 0;
            msr_we <= 0; btb_clear <= 0; db_seen <= 0;
        end else begin
            logic stop_now;
            stop_now = 0;
            tlb_flush <= 0;
            tlb_flush_page <= 0;
            fgo <= 0;
            ffin <= 0;
            fenv_wr <= 0;
            fst_wr <= 0;
            msr_we <= 0;
            btb_clear <= 0;
            case (state)
            IDLE: begin
                tf0 <= eflags[8];
                tswitched <= 0;
                was_halt <= 0;
                smc <= 0;
                k <= 0;
                in_int <= 0;
                ex_flag <= 0;
                ex_push <= 0;
                xf <= 0;
                io_ok <= 0;
                ins_ok <= 0;
                cur32 <= code32;
                take_snapshot();
                if (ev_flush) begin
                    // FLUSH#: write back and invalidate both caches, then the
                    // flush acknowledge special cycle.
                    flush_pend <= 0;
                    evt <= EV_FLUSH;
                    evt_ret <= was_halt ? HALT : IDLE;
                    state <= EVT;
                end else if (ev_smi) begin
                    // SMI#: paging and protection go off, then the state save.
                    smi_pend <= 0;
                    smm <= 1;
                    s_cr0 <= cr0;
                    cr0 <= cr0 & ~32'h8000000d;
                    tlb_flush <= 1;
                    nmi_saved <= nmi_block;
                    nmi_block <= 1;
                    was_halt <= was_halt;
                    si <= 0;
                    state <= SMMIN;
                end else if (ev_init) begin
                    init_pend <= 0;
                    arch_reset(1'b0);
                    tlb_flush <= 1;
                    btb_clear <= 1;
                    in_int <= 1;
                    hw_int <= 1;
                    state <= FIN;
                end else if (ev_dbg) begin
                    // Debug trap on the previous instruction or task switch.
                    raise(8'd1, 32'd0);
                    dr[6] <= dr[6] | {16'b0, db_task, db_step, 10'b0, db_hit};
                    db_step <= 0;
                    db_task <= 0;
                    hw_int <= 1;
                end else if (ev_mc) begin
                    mc_pend <= 0;
                    raise(8'd18, 32'd0);
                    hw_int <= 1;
                end else if (ev_nmi) begin
                    nmi_pend <= 0;
                    nmi_block <= 1;
                    vec <= 8'd2;
                    in_int <= 1;
                    hw_int <= 1;
                    state <= EXEC;
                end else if (intr_ack) begin
                    vec <= intr_vector;
                    in_int <= 1;
                    hw_int <= 1;
                    state <= intr_vector_valid ? EXEC : INTA;
                end else if (fast_u) begin
                    R <= fast_v ? R_v : R_u;
                    eflags <= fast_v ? fl_v : fl_u;
                    eip <= fast_v ? veip : ueip;
                    inhibit <= 0;
                    inhibit_ss <= 0;
                end else if (u_can || ex_hold) ;                 // multi-clock pipe instruction, or E held
                else if (d_valid && !eflags[16] && !inhibit_ss && (bp_match(d_pc, 3'd1, 2'd0) & bp_on) != 0) begin
                    // Instruction breakpoint: a fault before anything else.
                    raise(8'd1, 32'd0);
                    dr[6] <= dr[6] | {28'b0, bp_match(d_pc, 3'd1, 2'd0)};
                end else if (d_valid && d_too_long) begin
                    xf <= 1;
                    xf_started <= 1;
                    raise(8'd13, 32'd0);                       // more than 15 bytes
                end else if (d_valid) begin
                    if (illegal) raise(8'd6, 32'd0);
                    // Instructions that need CPL 0 (Intel 241430-004 ch. 12), IOPL-sensitive
                    // CLI/STI, and in virtual-8086 mode PUSHF/POPF/INT n/IRET below IOPL 3.
                    else if (pe && (cpl != 0 || vm) && privileged) raise(8'd13, 32'd0);
                    // CR4.VME and CR4.PVI give them a virtual interrupt flag instead.
                    else if (pe && !vm && (d_op == 8'hfa || d_op == 8'hfb) && !d_two && cpl > iopl &&
                             !(cpl == 3 && cr4[1] && !(d_op == 8'hfb && eflags[20]))) raise(8'd13, 32'd0);
                    else if (vm && iopl != 3 && !d_two && (d_op == 8'hfa || d_op == 8'hfb || d_op == 8'h9c ||
                             d_op == 8'h9d || d_op == 8'hcd || d_op == 8'hcf) &&
                             !(cr4[0] && !(d_op == 8'hfb && eflags[20]) &&
                               !(d_osz && (d_op == 8'h9c || d_op == 8'h9d || d_op == 8'hcf)))) raise(8'd13, 32'd0);
                    // Intel 241430-004 ch. 11: every instruction byte lies within the CS limit.
                    else if ({1'b0, eip} + {29'b0, d_len} - 33'd1 > {1'b0, slimit[CS]}) raise(8'd13, 32'd0);
                    else state <= EXEC;
                end else if (fetch_fault && !u2.valid && d1_stuck && !fast_redirect) begin
                    // #PF on an instruction fetch, CR2 = the byte the decoder needs.
                    // Like an external interrupt, the entry does not retire: its
                    // transfers belong to the handler's first instruction, as in
                    // the reference (tb/oracle.py defers fetch faults).
                    // A byte past the CS limit is #GP before any translation.
                    if (pe && !vm && fetch_pc - sbase[CS] > slimit[CS]) raise(8'd13, 32'd0);
                    else begin
                        cr2 <= fetch_pc;
                        raise(8'd14, {29'b0, fetch_fault_code});
                    end
                    hw_int <= 1;
                end
            end
            EVT: case (evt)
                // Work between instructions that ends with a special bus cycle.
                EV_FLUSH: if (k == 0) begin
                    cache_flush_wb <= 1;
                    cache_flush_req <= !cache_flush_done;
                    if (cache_flush_done) k <= 1;
                end else if (sp_done) begin sp_req <= 0; k <= 0; state <= evt_ret; end
                else begin sp_req <= 1; sp_be_n <= 8'hef; end
                default: if (sp_done) begin sp_req <= 0; state <= evt_ret; end
                else begin sp_req <= 1; sp_be_n <= evt == EV_SHUT ? 8'hfe : 8'hdf; end
            endcase
            // Shutdown: only RESET, INIT, NMI, SMI# and FLUSH# are recognized.
            SHUT: begin
                k <= 0;
                if (flush_pend) begin
                    flush_pend <= 0;
                    evt <= EV_FLUSH;
                    evt_ret <= SHUT;
                    state <= EVT;
                end else if ((smi_pend && !smm) || (init_pend && !smm) || (nmi_pend && !nmi_block)) state <= IDLE;
            end
            SMMIN: begin
                if (m_valid) begin
                    if (mm_done) begin
                        m_valid <= 0;
                        m_sup <= 0;
                        si <= si + 6'd1;
                    end
                end else if (si <= 52) mreq_k(1, 2, smbase + {16'b0, smm_off}, smm_val);
                else begin
                    // Intel 241430-004 table 20-2
                    eflags <= 32'h2;
                    for (int i = 0; i < 6; i++) begin
                        sel[i] <= 0; sbase[i] <= 0; slimit[i] <= 32'hffffffff; sacc[i] <= 8'h93; sbig[i] <= 0;
                    end
                    sel[CS] <= smbase[19:4];
                    sbase[CS] <= smbase;
                    sacc[CS] <= 8'h9b;
                    cpl_r <= 0;
                    dr[7] <= 32'h400;
                    was_halt <= 0;
                    n_eip <= 32'h8000;
                    in_int <= 1;
                    hw_int <= 1;
                    state <= FIN;
                end
            end
            SMMOUT: begin
                // RSM: read the map back. An SMBASE that is not 32 KiB aligned
                // or an illegal CR0 or CR4 image is shutdown.
                if (m_valid) begin
                    if (mm_done) begin
                        logic [31:0] v;
                        v = mm_rdata[31:0];
                        m_valid <= 0;
                        m_sup <= 0;
                        si <= si + 6'd1;
                        case (si)
                            0: s_cr0 <= v;
                            1: cr3 <= v;
                            2: eflags <= v | 32'h2;
                            3: s_eip <= v;
                            4: R[7] <= v;
                            5: R[6] <= v;
                            6: R[5] <= v;
                            7: R[4] <= v;
                            8: R[3] <= v;
                            9: R[2] <= v;
                            10: R[1] <= v;
                            11: R[0] <= v;
                            12: dr[6] <= v;
                            13: dr[7] <= v;
                            14: tr_sel <= v[15:0];
                            15: ldtr <= v[15:0];
                            16: sel[GS] <= v[15:0];
                            17: sel[FS] <= v[15:0];
                            18: sel[DS] <= v[15:0];
                            19: sel[SS] <= v[15:0];
                            20: sel[CS] <= v[15:0];
                            21: sel[ES] <= v[15:0];
                            22: idtr_base <= v;
                            23: gdtr_base <= v;
                            24: s_halt <= v[16];
                            25: ;
                            26: s_smbase <= v;
                            45: ldtr_base <= v;
                            46: ldtr_limit_r <= v[15:0];
                            47: tr_base <= v;
                            48: tr_limit <= v;
                            49: begin cpl_r <= v[5:4]; tr_type <= v[3:0]; end
                            50: begin idtr_limit <= v[31:16]; gdtr_limit <= v[15:0]; end
                            51: cr2 <= v;
                            52: cr4 <= v;
                            default: case (smm_h % 6'd3)
                                0: sbase[smm_seg] <= v;
                                1: slimit[smm_seg] <= v;
                                default: begin sbig[smm_seg] <= v[8]; sacc[smm_seg] <= v[7:0]; end
                            endcase
                        endcase
                    end
                end else if (si <= 52) mreq_k(0, 2, smbase + {16'b0, smm_off}, 0);
                else if (bad_cr0(s_cr0) || bad_cr4(cr4) || s_smbase[14:0] != 0) begin
                    evt <= EV_SHUT;
                    evt_ret <= SHUT;
                    state <= EVT;
                end else begin
                    cr0 <= s_cr0;
                    smbase <= s_smbase;
                    smm <= 0;
                    nmi_block <= nmi_saved;
                    tlb_flush <= 1;
                    smc <= 1;
                    // Restarting HLT executes it again.
                    finish(s_halt ? s_eip - 32'd1 : s_eip);
                end
            end
            HALT: begin
                if (wake) begin
                    halted <= 0;
                    was_halt <= 1;
                    state <= IDLE;
                end else if (intr_ack) begin
                    halted <= 0;
                    vec <= intr_vector;
                    in_int <= 1;
                    hw_int <= 1;
                    k <= 0;
                    state <= intr_vector_valid ? EXEC : INTA;
                end
            end
            INTA: if (intr_vector_valid) begin
                vec <= intr_vector;
                state <= EXEC;
            end
            FIN: begin
                eip <= n_eip;
                inhibit <= !in_int && ((cls == C_FLAG && d_op == 8'hfb) || (cls == C_MOVSEG && rf == SS) ||
                                       (cls == C_POPSEG && !d_two && d_op[5:3] == SS));
                inhibit_ss <= !in_int && ((cls == C_MOVSEG && rf == SS) || (cls == C_POPSEG && !d_two && d_op[5:3] == SS));
                if (!in_int) begin
                    if (cls == C_IRET) nmi_block <= 0;
                    // RF ends with the instruction, except IRET, RSM and task switches.
                    if (cls != C_IRET && !tswitched && !(cls == C_SYS && d_op == 8'haa)) eflags[16] <= 0;
                end else if (smm && !hw_int && !ex_flag) nmi_block <= 0;   // INT n in the SMI handler
                if (tr12[1] && ibt) begin
                    evt <= EV_TRACE;
                    evt_ret <= cls == C_HLT && !in_int ? HALT : IDLE;
                    bt_target <= next_pc;
                    bt_code32 <= code32;
                    state <= EVT;
                end else state <= cls == C_HLT && !in_int ? HALT : IDLE;
                if (cls == C_HLT && !in_int) halted <= 1;
                in_int <= 0;
                hw_int <= 0;
                ex_flag <= 0;
                ex_push <= 0;
                xf <= 0;
                k <= 0;
            end
            STOP: ;
            IOCHK: begin
                if (m_valid) begin
                    if (mm_done && mm_fault) raise_pf();
                    else if (mm_done) begin
                        m_valid <= 0;
                        m_sup <= 0;
                        m_rd <= mm_rdata[31:0];
                        ik <= ik + 1'b1;
                    end
                end else case (ik)
                    0: begin
                        if (tr_type != 4'h9 || tr_limit < 32'd103) raise(8'd13, 32'd0);
                        else mreq_k(0, 1, tr_base + 32'h66, 0);
                    end
                    1: begin
                        logic [31:0] o;
                        o = {16'b0, m_rd[15:0]} + {19'b0, io_cport[15:3]};
                        tres <= o;
                        if (o + 32'd1 > tr_limit) raise(8'd13, 32'd0);
                        else mreq_k(0, 1, tr_base + o, 0);
                    end
                    default: begin
                        logic [15:0] bits;
                        bits = m_rd[15:0] >> io_cport[2:0];
                        if ((bits & ((16'd1 << io_cbytes) - 16'd1)) != 0) raise(8'd13, 32'd0);
                        else begin
                            io_ok <= 1;
                            state <= EXEC;
                        end
                    end
                endcase
            end
            TASK: begin
                // Intel 241430-004 ch. 13 task switch, in the transfer order and with
                // the checks of QEMU's switch_tss_ra (target/i386/seg_helper.c).
                if (m_valid) begin
                    if (mm_done && mm_fault) raise_pf();
                    else if (mm_done) begin
                        m_valid <= 0;
                        m_sup <= 0;
                        ts_rd <= mm_rdata[31:0];
                        tk <= tk_next;
                    end
                end else begin
                    logic [31:0] dbase, dlim, gaddr;
                    logic [15:0] terr;
                    logic t32;
                    logic [2:0] segi;
                    dbase = {ts_hi[31:24], ts_hi[7:0], ts_lo[31:16]};
                    dlim = ts_hi[23] ? {ts_hi[19:16], ts_lo[15:0], 12'hfff} : {12'b0, ts_hi[19:16], ts_lo[15:0]};
                    terr = {ts_sel[15:2], 2'b00};
                    t32 = ts_type[3];
                    case (ti)
                        0: segi = CS;
                        1: segi = SS;
                        2: segi = ES;
                        3: segi = DS;
                        4: segi = FS;
                        default: segi = GS;
                    endcase
                    case (tk)
                        // IRET: back link, then its descriptor (must be a busy TSS)
                        40: tread(1, tr_base, 41);
                        41: begin
                            logic [15:0] b;
                            b = ts_rd[15:0];
                            ts_sel <= b;
                            if (b[2] || {16'b0, b[15:3], 3'b111} > {16'b0, gdtr_limit}) raise(8'd10, {16'b0, b[15:2], 2'b00});
                            else tread(2, gdtr_base + {16'b0, b[15:3], 3'b0}, 42);
                        end
                        42: begin ts_lo <= ts_rd; tread(2, gdtr_base + {16'b0, ts_sel[15:3], 3'b100}, 43); end
                        43: begin
                            ts_hi <= ts_rd;
                            if ((ts_rd[12:8] & 5'h17) != 5'h03) raise(8'd10, {16'b0, terr});
                            else tk <= 2;
                        end
                        0: begin
                            if (ts_hi[11:8] == 4'h5) begin
                                // task gate: the TSS selector and its descriptor
                                logic [15:0] b;
                                b = ts_lo[31:16];
                                if (!ts_hi[15]) raise(8'd11, {16'b0, terr});
                                else if (b[2]) raise(8'd10, {16'b0, b[15:2], 2'b00});
                                else if ({16'b0, b[15:3], 3'b111} > {16'b0, gdtr_limit}) raise(8'd13, {16'b0, b[15:2], 2'b00});
                                else begin
                                    ts_sel <= b;
                                    tread(2, gdtr_base + {16'b0, b[15:3], 3'b0}, 50);
                                end
                            end else tk <= 2;
                        end
                        50: begin ts_lo <= ts_rd; tread(2, gdtr_base + {16'b0, ts_sel[15:3], 3'b100}, 51); end
                        51: begin
                            ts_hi <= ts_rd;
                            if (ts_rd[12] || ts_rd[10:8] != 3'b001) raise(8'd13, {16'b0, terr});
                            else tk <= 2;
                        end
                        2: begin
                            logic [3:0] ty;
                            ty = ts_hi[11:8];
                            if (!ts_hi[15]) raise(8'd11, {16'b0, terr});
                            else if (ts_sel[2] || dlim < (ty[3] ? 32'd103 : 32'd43)) raise(8'd10, {16'b0, terr});
                            else begin
                                ts_base <= dbase;
                                ts_limit <= dlim;
                                ts_type <= ty & ~4'h2;
                                ti <= 0;
                                tread(ty[3] ? 2'd2 : 2'd1, dbase + (ty[3] ? 32'h1c : 32'h0e), 3);
                            end
                        end
                        3: begin
                            // New TSS image: 32-bit CR3 EIP EFLAGS regs segs LDT trap; 16-bit EIP FLAGS regs segs LDT
                            logic [4:0] last;
                            logic [4:0] nx;
                            logic [31:0] na;
                            logic [1:0] nsz;
                            last = t32 ? 5'd18 : 5'd14;
                            if (t32) begin
                                if (ti == 0) n_cr3 <= ts_rd;
                                else if (ti == 1) n_teip <= ts_rd;
                                else if (ti == 2) n_efl <= ts_rd;
                                else if (ti <= 10) n_r[ti - 5'd3] <= ts_rd;
                                else if (ti <= 16) n_s[ti - 5'd11] <= ts_rd[15:0];
                                else if (ti == 17) n_ldt <= ts_rd[15:0];
                                else n_trap <= ts_rd[0];
                            end else begin
                                if (ti == 0) n_teip <= {16'b0, ts_rd[15:0]};
                                else if (ti == 1) n_efl <= {16'b0, ts_rd[15:0]};
                                else if (ti <= 9) n_r[ti - 5'd2] <= {16'hffff, ts_rd[15:0]};
                                else if (ti <= 13) n_s[ti - 5'd10] <= ts_rd[15:0];
                                else begin n_ldt <= ts_rd[15:0]; n_trap <= 0; end
                                if (ti == 0) begin n_s[FS] <= 0; n_s[GS] <= 0; end
                            end
                            nx = ti + 5'd1;
                            if (t32) begin
                                if (nx <= 2) begin na = 32'h1c + 32'd4 * nx; nsz = 2; end
                                else if (nx <= 10) begin na = 32'h28 + 32'd4 * (nx - 5'd3); nsz = 2; end
                                else if (nx <= 16) begin na = 32'h48 + 32'd4 * (nx - 5'd11); nsz = 1; end
                                else if (nx == 17) begin na = 32'h60; nsz = 1; end
                                else begin na = 32'h64; nsz = 2; end
                            end else begin
                                if (nx <= 1) begin na = 32'h0e + 32'd2 * nx; nsz = 1; end
                                else if (nx <= 9) begin na = 32'h12 + 32'd2 * (nx - 5'd2); nsz = 1; end
                                else if (nx <= 13) begin na = 32'h22 + 32'd2 * (nx - 5'd10); nsz = 1; end
                                else begin na = 32'h2a; nsz = 1; end
                            end
                            if (ti == last) tk <= 4;
                            else begin
                                ti <= nx;
                                tread(nsz, ts_base + na, 3);
                            end
                        end
                        // Probe the old TSS's first and last bytes (QEMU's dummy accesses)
                        4: tread(0, tr_base, 5);
                        5: begin ts_v1 <= ts_rd[7:0]; tread(0, tr_base + (tr_type[3] ? 32'd103 : 32'd43), 6); end
                        6: begin ts_dlo <= ts_rd; twrite(0, tr_base, {24'b0, ts_v1}, 7); end
                        7: twrite(0, tr_base + (tr_type[3] ? 32'd103 : 32'd43), {24'b0, ts_dlo[7:0]}, 8);
                        8: begin
                            if (ts_src != 1) tread(2, gdtr_base + {16'b0, tr_sel[15:3], 3'b100}, 9);
                            else tk <= 10;
                        end
                        9: begin mreq_d(gdtr_base + {16'b0, tr_sel[15:3], 3'b0}, ts_rd[15:8] & ~8'h02); tk_next <= 10; end
                        10: begin
                            // Save the outgoing state in the outgoing TSS's own format. (QEMU 5.0 uses
                            // the new type, and 4-byte steps for 16-bit selectors; both are its bugs.)
                            ti <= 0;
                            twrite(tr_type[3] ? 2'd2 : 2'd1, tr_base + (tr_type[3] ? 32'h20 : 32'h0e), ts_next, 11);
                        end
                        11: begin
                            logic [4:0] last, nx;
                            logic [31:0] na, nv;
                            logic [1:0] nsz;
                            last = tr_type[3] ? 5'd15 : 5'd13;
                            nx = ti + 5'd1;
                            if (tr_type[3]) begin
                                if (nx == 1) begin na = 32'h24; nv = ts_src == 2 ? eflags & ~32'h4000 : eflags; nsz = 2; end
                                else if (nx <= 9) begin na = 32'h28 + 32'd4 * (nx - 5'd2); nv = R[nx - 5'd2]; nsz = 2; end
                                else begin na = 32'h48 + 32'd4 * (nx - 5'd10); nv = {16'b0, sel[nx - 5'd10]}; nsz = 1; end
                            end else begin
                                if (nx == 1) begin na = 32'h10; nv = ts_src == 2 ? eflags & ~32'h4000 : eflags; nsz = 1; end
                                else if (nx <= 9) begin na = 32'h12 + 32'd2 * (nx - 5'd2); nv = R[nx - 5'd2]; nsz = 1; end
                                else begin na = 32'h22 + 32'd2 * (nx - 5'd10); nv = {16'b0, sel[nx - 5'd10]}; nsz = 1; end
                            end
                            if (ti == last) tk <= 12;
                            else begin
                                ti <= nx;
                                twrite(nsz, tr_base + na, nv, 11);
                            end
                        end
                        12: begin
                            if (ts_src == 1) begin
                                n_efl[14] <= 1;
                                twrite(1, ts_base, {16'b0, tr_sel}, 13);
                            end else tk <= 13;
                        end
                        13: begin
                            if (ts_src != 2) tread(2, gdtr_base + {16'b0, ts_sel[15:3], 3'b100}, 14);
                            else tk <= 15;
                        end
                        14: begin mreq_d(gdtr_base + {16'b0, ts_sel[15:3], 3'b0}, ts_rd[15:8] | 8'h02); tk_next <= 15; end
                        15: begin
                            // Commit the new task; later faults are in its context.
                            logic [31:0] upd;
                            upd = 32'h003f7fd5;              // TF IF IOPL NT RF VM AC VIF VIP ID, OSZAPC, DF
                            if (!t32) upd = upd & 32'h0000ffff;
                            cr0[3] <= 1;
                            tr_sel <= ts_sel;
                            tr_base <= ts_base;
                            tr_limit <= ts_limit;
                            tr_type <= ts_type;
                            if (t32 && cr0[31]) begin cr3 <= n_cr3; tlb_flush <= 1; end
                            eip <= n_teip;
                            // A 16-bit TSS has no VM flag and clears it.
                            eflags <= (eflags & ~upd & ~32'h20000) | (n_efl & upd) | 32'h2;
                            R <= n_r;
                            for (int i = 0; i < 6; i++) begin
                                sel[i] <= n_s[i];
                                sbase[i] <= 0; slimit[i] <= 0; sacc[i] <= 0; sbig[i] <= 0;
                            end
                            ldtr <= n_ldt & ~16'h4;
                            ldtr_base <= 0;
                            ldtr_limit_r <= 0;
                            smc <= 1;
                            if (t32 && n_efl[17])
                                for (int i = 0; i < 6; i++) vm_seg(3'(i), n_s[i]);
                            tswitched <= 1;
                            tf0 <= 0;
                            tk <= 23;
                        end
                        // Faults from here on belong to the new task: snapshot it first,
                        // and again after every validated segment.
                        23: begin take_snapshot(); tk <= 16; end
                        24: begin take_snapshot(); tk <= 19; end
                        16: begin
                            if (n_ldt[2]) raise(8'd10, {16'b0, n_ldt[15:2], 2'b00});
                            else if (n_ldt[15:2] != 0) begin
                                if ({16'b0, n_ldt[15:3], 3'b111} > {16'b0, gdtr_limit}) raise(8'd10, {16'b0, n_ldt[15:2], 2'b00});
                                else tread(2, gdtr_base + {16'b0, n_ldt[15:3], 3'b0}, 17);
                            end else begin ti <= 0; tk <= 19; end
                        end
                        17: begin ts_dlo <= ts_rd; tread(2, gdtr_base + {16'b0, n_ldt[15:3], 3'b100}, 18); end
                        18: begin
                            if (ts_rd[12] || ts_rd[11:8] != 4'h2 || !ts_rd[15]) raise(8'd10, {16'b0, n_ldt[15:2], 2'b00});
                            else begin
                                ldtr_base <= {ts_rd[31:24], ts_rd[7:0], ts_dlo[31:16]};
                                ldtr_limit_r <= ldt_limit(ts_rd, ts_dlo);
                                ti <= 0;
                                tk <= 19;
                            end
                        end
                        19: begin
                            // tss_load_seg: CS, SS, ES, DS, FS, GS. 
                            logic [15:0] sv;
                            logic [31:0] tbl;
                            logic [15:0] tlim;
                            sv = n_s[segi];
                            tbl = sv[2] ? ldtr_base : gdtr_base;
                            tlim = sv[2] ? ldtr_limit_r : gdtr_limit;
                            if (ti == 6 || vm) tk <= 22;
                            else if (sv[15:2] == 0) begin
                                if (segi == CS || segi == SS) raise(8'd10, 32'd0);
                                else ti <= ti + 1'b1;
                            end else if ({16'b0, sv[15:3], 3'b111} > {16'b0, tlim}) raise(8'd10, {16'b0, sv[15:2], 2'b00});
                            else tread(2, tbl + {16'b0, sv[15:3], 3'b0}, 20);
                        end
                        20: begin
                            logic [15:0] sv;
                            sv = n_s[segi];
                            ts_dlo <= ts_rd;
                            tread(2, (sv[2] ? ldtr_base : gdtr_base) + {16'b0, sv[15:3], 3'b100}, 21);
                        end
                        21: begin
                            logic [15:0] sv;
                            logic [31:0] e2;
                            logic [1:0] dp, rp, ncpl;
                            logic bad;
                            sv = n_s[segi];
                            e2 = ts_rd;
                            dp = e2[14:13];
                            rp = sv[1:0];
                            ncpl = n_s[CS][1:0];
                            bad = !e2[12];
                            if (segi == CS) bad = bad || !e2[11] || (e2[10] ? dp > rp : dp != rp);
                            else if (segi == SS) bad = bad || e2[11] || !e2[9] || dp != ncpl || dp != rp;
                            else bad = bad || (e2[11] && !e2[9]) || (e2[11:8] < 4'd12 && (dp < ncpl || dp < rp));
                            if (bad) raise(8'd10, {16'b0, sv[15:2], 2'b00});
                            else if (!e2[15]) raise(segi == SS ? 8'd12 : 8'd11, {16'b0, sv[15:2], 2'b00});
                            else begin
                                sbase[segi] <= {e2[31:24], e2[7:0], ts_dlo[31:16]};
                                slimit[segi] <= e2[23] ? {e2[19:16], ts_dlo[15:0], 12'hfff} : {12'b0, e2[19:16], ts_dlo[15:0]};
                                sacc[segi] <= e2[15:8];
                                sbig[segi] <= e2[22];
                                if (segi == CS) cpl_r <= rp;
                                ti <= ti + 1'b1;
                                tk <= 24;
                            end
                        end
                        22: begin
                            if (n_teip > slimit[CS]) raise(8'd13, 32'd0);
                            else begin
                                if ((dr[7][7:0] & 8'h55) != 0) dr[7] <= dr[7] & ~32'h55;
                                if (n_trap) db_task <= 1;             // T bit: trap before the first instruction
                                if (in_int && ex_push) tk <= 25;
                                else finish(n_teip);
                            end
                        end
                        // Exception through a task gate: the error code goes on the new stack.
                        25: begin
                            logic [31:0] o;
                            o = soff(esp_v - (tr_type[3] ? 32'd4 : 32'd2));
                            if (!seg_ok(SS, o, tr_type[3] ? 7'd4 : 7'd2, 1)) raise(8'd12, 32'd0);
                            else twrite(tr_type[3] ? 2'd2 : 2'd1, sbase[SS] + o, ex_err, 26);
                        end
                        26: begin
                            R[4] <= new_esp(tr_type[3] ? -32'd4 : -32'd2);
                            finish(n_teip);
                        end
                        // Call gate, Intel 241430-004 sec. 12.5 and CALL/JMP in ch. 25.
                        // ts_lo/ts_hi hold the gate, dlo/dhi the target code descriptor.
                        28: begin
                            logic [15:0] b;
                            b = ts_lo[31:16];
                            if (b[15:2] == 0) raise(8'd13, 32'd0);
                            else if ({16'b0, b[15:3], 3'b111} > {16'b0, b[2] ? ldtr_limit_r : gdtr_limit})
                                raise(8'd13, {16'b0, b[15:2], 2'b00});
                            else tread(2, (b[2] ? ldtr_base : gdtr_base) + {16'b0, b[15:3], 3'b0}, 29);
                        end
                        29: begin
                            dlo <= ts_rd;
                            tread(2, (ts_lo[18] ? ldtr_base : gdtr_base) + {16'b0, ts_lo[31:19], 3'b100}, 30);
                        end
                        30: begin dhi <= ts_rd; tk <= 31; end
                        31: begin
                            logic [7:0] a;
                            logic [31:0] ce, eo;
                            a = dhi[15:8];
                            ce = {16'b0, ts_lo[31:18], 2'b00};
                            eo = tr_type[3] ? 32'd4 + 32'd8 * a[6:5] : 32'd2 + 32'd4 * a[6:5];
                            i_cpl <= cpl;
                            ti <= 0;
                            if (!a[4] || !a[3] || a[6:5] > cpl || (ts_src == 0 && !a[2] && a[6:5] != cpl)) raise(8'd13, ce);
                            else if (!a[7]) raise(8'd11, ce);
                            else if (ts_src == 0) tk <= 48;
                            else if (!a[2] && a[6:5] < cpl) begin
                                i_cpl <= a[6:5];
                                if (eo + (tr_type[3] ? 32'd5 : 32'd3) > tr_limit) raise(8'd10, {16'b0, tr_sel[15:2], 2'b00});
                                else tread(tr_type[3] ? 2'd2 : 2'd1, tr_base + eo, 32);
                            end else tk <= 44;
                        end
                        32: begin
                            i_esp <= tr_type[3] ? ts_rd : {16'b0, ts_rd[15:0]};
                            tread(1, tr_base + (tr_type[3] ? 32'd8 + 32'd8 * i_cpl : 32'd4 + 32'd4 * i_cpl), 33);
                        end
                        33: begin
                            logic [15:0] b;
                            b = ts_rd[15:0];
                            i_ss <= b;
                            if (b[15:2] == 0 || b[1:0] != i_cpl ||
                                {16'b0, b[15:3], 3'b111} > {16'b0, b[2] ? ldtr_limit_r : gdtr_limit})
                                raise(8'd10, {16'b0, b[15:2], 2'b00});
                            else tread(2, (b[2] ? ldtr_base : gdtr_base) + {16'b0, b[15:3], 3'b0}, 34);
                        end
                        34: begin
                            i_slo <= ts_rd;
                            tread(2, (i_ss[2] ? ldtr_base : gdtr_base) + {16'b0, i_ss[15:3], 3'b100}, 35);
                        end
                        35: begin
                            logic [7:0] a;
                            a = ts_rd[15:8];
                            i_shi <= ts_rd;
                            if (!a[4] || a[3] || !a[1] || a[6:5] != i_cpl) raise(8'd10, {16'b0, i_ss[15:2], 2'b00});
                            else if (!a[7]) raise(8'd12, {16'b0, i_ss[15:2], 2'b00});
                            else tk <= 36;
                        end
                        36, 37, 38, 39: begin
                            // New stack: SS, ESP, the gate's parameters, CS, EIP.
                            logic [31:0] w, mask, base, lim, top, low, o;
                            logic [6:0] room;
                            logic [4:0] np;
                            logic down;
                            w = g32 ? 32'd4 : 32'd2;
                            np = ts_hi[4:0];
                            base = {i_shi[31:24], i_shi[7:0], i_slo[31:16]};
                            lim = i_shi[23] ? {i_shi[19:16], i_slo[15:0], 12'hfff} : {12'b0, i_shi[19:16], i_slo[15:0]};
                            mask = i_shi[22] ? 32'hffffffff : 32'h0000ffff;
                            down = i_shi[10];
                            top = i_esp & mask;
                            room = {2'b0, np} + 7'd4;
                            low = (top - w * room) & mask;
                            o = (top - w * ({2'b0, gi} + 32'd1)) & mask;
                            if (tk == 36) begin
                                gi <= 0;
                                // Every byte pushed lies within the new stack segment.
                                if (goff > desc_limit) raise(8'd13, 32'd0);
                                else if (down ? low <= lim : (low + w - 1 > lim || ((top - 32'd1) & mask) > lim))
                                    raise(8'd12, {16'b0, i_ss[15:2], 2'b00});
                                else tk <= 37;
                            end else if (tk == 38) begin
                                gi <= gi + 6'd1;
                                twrite(g32 ? 2'd2 : 2'd1, base + o, ts_rd, 37);
                            end else if (tk == 37) begin
                                if (gi == 6'(room)) tk <= 39;
                                else if (gi >= 2 && gi < {1'b0, np} + 6'd2) begin
                                    tread(g32 ? 2'd2 : 2'd1, sbase[SS] + soff(R[4] + w * (32'(np) + 32'd1 - {26'b0, gi})), 38);
                                    m_sup <= 0;                        // the caller's stack
                                end
                                else begin
                                    gi <= gi + 6'd1;
                                    twrite(g32 ? 2'd2 : 2'd1, base + o,
                                           gi == 0 ? {16'b0, sel[SS]} : gi == 1 ? R[4] :
                                           gi == {1'b0, np} + 6'd2 ? {16'b0, sel[CS]} : ts_next, 37);
                                end
                            end else begin
                                sel[SS] <= i_ss;
                                sbase[SS] <= base;
                                slimit[SS] <= lim;
                                sacc[SS] <= i_shi[15:8];
                                sbig[SS] <= i_shi[22];
                                R[4] <= i_shi[22] ? low : {R[4][31:16], low[15:0]};
                                tk <= 48;
                            end
                        end
                        // Same privilege: CS and EIP on the current stack
                        44: begin
                            logic [31:0] w;
                            w = g32 ? 32'd4 : 32'd2;
                            if (goff > desc_limit) raise(8'd13, 32'd0);
                            else if (!seg_ok(SS, soff(esp_v - 2 * w), {w[5:0], 1'b0}, 1)) raise(8'd12, 32'd0);
                            else begin twrite(g32 ? 2'd2 : 2'd1, sbase[SS] + soff(esp_v - w), {16'b0, sel[CS]}, 45); m_sup <= 0; end
                        end
                        45: begin twrite(g32 ? 2'd2 : 2'd1, sbase[SS] + soff(esp_v - (g32 ? 32'd8 : 32'd4)), ts_next, 46); m_sup <= 0; end
                        46: begin R[4] <= new_esp(g32 ? -32'd8 : -32'd4); tk <= 48; end
                        48: begin
                            if (goff > desc_limit) raise(8'd13, 32'd0);
                            else begin
                                sel[CS] <= {ts_lo[31:18], i_cpl};
                                cpl_r <= i_cpl;
                                sbase[CS] <= desc_base;
                                slimit[CS] <= desc_limit;
                                sacc[CS] <= dhi[15:8];
                                sbig[CS] <= dhi[22];
                                finish(goff);
                            end
                        end
                        default: halt_stop();
                    endcase
                end
            end
            DIVIDE: begin
                // Restoring division, one quotient bit per cycle.
                logic [63:0] trial;
                trial = div_rem - ({32'b0, div_d} << div_n);
                if (!trial[63]) begin
                    div_rem <= trial;
                    div_q[div_n[4:0]] <= 1;
                end
                if (div_n == 0) begin
                    state <= EXEC;
                    k <= 2;
                end else div_n <= div_n - 1'b1;
            end
            DESC: begin
                // Intel 241430-004 ch. 12 and the MOV/POP/LDS, JMP/CALL, RET/IRET,
                // LLDT and LTR pseudo-code; check order follows QEMU's helpers.
                if (m_valid) begin
                    if (mm_done && mm_fault) raise_pf();
                    else if (mm_done) begin
                        m_valid <= 0;
                        m_sup <= 0;
                        if (dk == 0) dlo <= mm_rdata[31:0];
                        else if (dk == 1) dhi <= mm_rdata[31:0];
                        dk <= dk + 1'b1;
                    end
                end else begin
                    logic [31:0] tb;
                    logic [15:0] tl;
                    logic [15:0] err;
                    tb = dsel[2] ? ldtr_base : gdtr_base;
                    tl = dsel[2] ? ldtr_limit_r : gdtr_limit;
                    err = {dsel[15:2], 2'b00};
                    if (!pe || vm) begin
                        // Real and virtual-8086 mode: the selector sets the base.
                        if (dkind == K_CODE || dkind == K_RET) begin
                            sel[CS] <= dsel;
                            sbase[CS] <= {12'b0, dsel, 4'b0};
                            cpl_r <= vm ? 2'd3 : 2'd0;
                        end else begin
                            sel[dseg] <= dsel;
                            sbase[dseg] <= {12'b0, dsel, 4'b0};
                        end
                        state <= EXEC;
                    end else case (dk)
                        0: begin
                            if (dsel[15:2] == 0) begin
                                case (dkind)
                                    K_DATA: begin
                                        // A null selector makes the segment unusable.
                                        sel[dseg] <= dsel;
                                        sbase[dseg] <= 0;
                                        slimit[dseg] <= 0;
                                        sacc[dseg] <= 0;
                                        sbig[dseg] <= 0;
                                        state <= EXEC;
                                    end
                                    K_PROBE: begin dlo <= 0; dhi <= 0; state <= EXEC; end
                                    default: raise(8'd13, 32'd0);
                                endcase
                            end else if (((dkind == K_LDT || dkind == K_TSS) && dsel[2]) ||
                                         {16'b0, dsel[15:3], 3'b111} > {16'b0, tl}) begin
                                if (dkind == K_PROBE) begin dlo <= 0; dhi <= 0; state <= EXEC; end
                                else raise(8'd13, {16'b0, err});
                            end else begin
                                daddr <= tb + {16'b0, dsel[15:3], 3'b0};
                                mreq_k(0, 2, tb + {16'b0, dsel[15:3], 3'b0}, 0);
                            end
                        end
                        1: mreq_k(0, 2, daddr + 32'd4, 0);
                        2: begin
                            logic [7:0] a;
                            logic [1:0] dpl, rpl;
                            a = dhi[15:8];
                            dpl = a[6:5];
                            rpl = dsel[1:0];
                            case (dkind)
                                K_DATA: begin
                                    if (!a[4] || (a[3] && !a[1]) ||
                                        ((!a[3] || !a[2]) && (dpl < cpl || dpl < rpl))) raise(8'd13, {16'b0, err});
                                    else if (!a[7]) raise(8'd11, {16'b0, err});
                                    else if (!a[0]) begin
                                        dhi <= dhi | 32'h100;
                                        mreq_d(daddr, dhi[15:8] | 8'h01);
                                    end else dk <= 3;
                                end
                                K_STACK, K_RSTACK: begin
                                    logic [1:0] want;
                                    want = dkind == K_RSTACK ? dcpl : cpl;
                                    if (!a[4] || a[3] || !a[1] || rpl != want || dpl != want) raise(8'd13, {16'b0, err});
                                    else if (!a[7]) raise(8'd12, {16'b0, err});
                                    else if (!a[0] && dkind == K_STACK) begin
                                        dhi <= dhi | 32'h100;
                                        mreq_d(daddr, dhi[15:8] | 8'h01);
                                    end else dk <= 3;
                                end
                                K_CODE: begin
                                    // ASSUMPTION: like the reference, far JMP/CALL and RET leave Accessed.
                                    if (!a[4]) begin
                                        // QEMU helper_ljmp/lcall_protected: TSS (1, 9) and task gate (5)
                                        // switch tasks; 4 and 12 are call gates.
                                        if (a[3:0] == 4'h1 || a[3:0] == 4'h9 || a[3:0] == 4'h5) begin
                                            if (dpl < cpl || dpl < rpl) raise(8'd13, {16'b0, err});
                                            else begin
                                                ts_sel <= dsel;
                                                ts_lo <= dlo;
                                                ts_hi <= dhi;
                                                ts_src <= (cls == C_CALLFAR || (cls == C_RM && rf == 3)) ? 2'd1 : 2'd0;
                                                ts_next <= seq_eip;
                                                tk <= 0;
                                                state <= TASK;
                                            end
                                        end else if (a[3:0] == 4'h4 || a[3:0] == 4'hc) begin
                                            if (dpl < cpl || dpl < rpl) raise(8'd13, {16'b0, err});
                                            else if (!a[7]) raise(8'd11, {16'b0, err});
                                            else begin
                                                ts_sel <= dsel;
                                                ts_lo <= dlo;
                                                ts_hi <= dhi;
                                                ts_src <= (cls == C_CALLFAR || (cls == C_RM && rf == 3)) ? 2'd1 : 2'd0;
                                                ts_next <= seq_eip;
                                                tk <= 28;
                                                state <= TASK;
                                            end
                                        end
                                        else raise(8'd13, {16'b0, err});
                                    end
                                    else if (!a[3] || (a[2] ? dpl > cpl : (rpl > cpl || dpl != cpl))) raise(8'd13, {16'b0, err});
                                    else if (!a[7]) raise(8'd11, {16'b0, err});
                                    else dk <= 3;
                                end
                                K_RET: begin
                                    if (!a[4] || !a[3] || rpl < cpl || (a[2] ? dpl > rpl : dpl != rpl)) raise(8'd13, {16'b0, err});
                                    else if (!a[7]) raise(8'd11, {16'b0, err});
                                    else dk <= 3;
                                end
                                K_LDT: begin
                                    if (a[4:0] != 5'h02) raise(8'd13, {16'b0, err});
                                    else if (!a[7]) raise(8'd11, {16'b0, err});
                                    else dk <= 3;
                                end
                                K_TSS: begin
                                    if (a[4] || (a[3:0] != 4'h1 && a[3:0] != 4'h9)) raise(8'd13, {16'b0, err});
                                    else if (!a[7]) raise(8'd11, {16'b0, err});
                                    else begin
                                        // Load TR from the available descriptor, then mark it busy.
                                        tr_sel <= dsel;
                                        tr_base <= desc_base;
                                        tr_limit <= desc_limit;
                                        tr_type <= a[3:0];
                                        mreq_d(daddr, dhi[15:8] | 8'h02);
                                        dk <= 4;
                                    end
                                end
                                default: dk <= 3;
                            endcase
                        end
                        default: begin
                            logic [7:0] a;
                            a = dhi[15:8];
                            case (dkind)
                                K_CODE: begin
                                    sel[CS] <= {dsel[15:2], cpl};
                                    sbase[CS] <= desc_base;
                                    slimit[CS] <= desc_limit;
                                    sacc[CS] <= a;
                                    sbig[CS] <= dhi[22];
                                end
                                K_RET: begin
                                    sel[CS] <= dsel;
                                    cpl_r <= dsel[1:0];
                                    sbase[CS] <= desc_base;
                                    slimit[CS] <= desc_limit;
                                    sacc[CS] <= a;
                                    sbig[CS] <= dhi[22];
                                end
                                K_DATA, K_STACK, K_RSTACK: begin
                                    sel[dseg] <= dsel;
                                    sbase[dseg] <= desc_base;
                                    slimit[dseg] <= desc_limit;
                                    sacc[dseg] <= a;
                                    sbig[dseg] <= dhi[22];
                                end
                                K_LDT: begin
                                    ldtr <= dsel;
                                    ldtr_base <= desc_base;
                                    ldtr_limit_r <= ldt_limit(dhi, dlo);
                                end
                                default: ;
                            endcase
                            state <= EXEC;
                        end
                    endcase
                end
            end
            EXEC: begin
                if (m_valid) begin
                    if (ac_bad) raise(8'd17, 32'd0);
                    else if (mm_done && mm_fault) raise_pf();
                    else if (mm_done) begin
                        m_valid <= 0;
                        m_lock <= 0;
                        m_sup <= 0;
                        m_probe <= 0;
                        m_rd <= mm_rdata[31:0];
                        m_rd_hi <= mm_rdata[63:32];
                        if (!m_probe && !in_int) data_bp(m_addr, 4'd1 << m_size, m_write ? 2'd1 : 2'd3);
                        if (m_write && !m_probe && hits_pipe(m_addr, 1'b1)) smc <= 1;
                        k <= k + 1'b1;
                    end
                end else if (io_req) begin
                    if (io_ready) begin
                        io_req <= 0;
                        if (!io_wr) t2 <= io_in;
                        k <= k + 1'b1;
                        if (io_last) begin
                            // IN/OUT retire with the transfer.
                            if (!io_wr) rset(sz, 0, io_in);
                            eip <= seq_eip;
                            n_eip <= seq_eip;
                            state <= IDLE;
                            inhibit <= 0;
                            inhibit_ss <= 0;
                            eflags[16] <= 0;
                        end
                    end
                end else begin
                    // ---------------------------------------------------
                    if (in_int) begin
                        // Interrupt delivery from INTR at HLT or INT n.
                        logic [31:0] ret;
                        ret = (hw_int || ex_flag) ? eip : seq_eip;
                        if (!pe) case (k)
                            0: begin
                                if ({22'b0, vec, 2'b11} > {16'b0, idtr_limit}) raise(8'd13, 32'd0);
                                else if (!seg_ok(SS, soff(esp_v - 32'd2), 2, 1) || !seg_ok(SS, soff(esp_v - 32'd6), 2, 1)) raise_seg(SS);
                                else mreq(1, 1, sbase[SS] + soff(esp_v - 32'd2), eflags);
                            end
                            1: mreq(1, 1, sbase[SS] + soff(esp_v - 32'd4), {16'b0, sel[CS]});
                            2: mreq(1, 1, sbase[SS] + soff(esp_v - 32'd6), ret);
                            3: mreq(0, 1, idtr_base + {22'b0, vec, 2'b00}, 0);
                            4: begin t0 <= m_rd; mreq(0, 1, idtr_base + {22'b0, vec, 2'b10}, 0); end
                            5: begin
                                R[4] <= new_esp(-32'd6);
                                eflags <= eflags & ~32'h40300;
                                sel[CS] <= m_rd[15:0];
                                sbase[CS] <= {12'b0, m_rd[15:0], 4'b0};
                                finish({16'b0, t0[15:0]});
                            end
                            default: ;
                        endcase else begin
                            // Intel 241430-004 ch. 14 and the INT pseudo-code (pp. 25-173..177),
                            // in the transfer order of the reference entry model (tb/oracle.py,
                            // protected_interrupt_entry): gate, target descriptor, then for an
                            // inner level the TSS stack pointer, SS and its descriptor, the
                            // frame (after a page probe of the whole frame) and Accessed bits.
                            logic sw, ext;
                            logic gate32;
                            logic [31:0] fbase, flimit, fmask, fsp, off, fv;
                            logic [7:0] facc;
                            logic fbig;
                            logic [2:0] w;
                            logic [3:0] n, fx0;
                            logic fit;
                            sw = !hw_int && !ex_flag;
                            ext = !sw;                         // error code bit 0: external event
                            gate32 = t1[11];
                            w = gate32 ? 3'd4 : 3'd2;
                            // Leaving virtual-8086 mode also saves GS, FS, DS and ES.
                            n = (vm ? 4'd4 : 4'd0) + (i_outer ? 4'd2 : 4'd0) + 4'd3 + (ex_push ? 4'd1 : 4'd0);
                            fbase = i_outer ? {i_shi[31:24], i_shi[7:0], i_slo[31:16]} : sbase[SS];
                            flimit = i_outer ? (i_shi[23] ? {i_shi[19:16], i_slo[15:0], 12'hfff} : {12'b0, i_shi[19:16], i_slo[15:0]}) : slimit[SS];
                            facc = i_outer ? i_shi[15:8] : sacc[SS];
                            fbig = i_outer ? i_shi[22] : sbig[SS];
                            fmask = fbig ? 32'hffffffff : 32'h0000ffff;
                            fsp = (i_outer ? i_esp : R[4]) & fmask;
                            fit = 1;
                            for (int j = 0; j < 10; j++)
                                if (j < n) begin
                                    off = (fsp - w * (j + 1)) & fmask;
                                    if (facc[2] && !facc[3]) fit = fit && off > flimit && off + w - 1 <= fmask;
                                    else fit = fit && off + w - 1 <= flimit;
                                end
                            off = (fsp - w * (pj + 1)) & fmask;
                            fx0 = pj + (vm ? 4'd0 : i_outer ? 4'd4 : 4'd6);
                            case (fx0)
                                0: fv = {16'b0, sel[GS]};
                                1: fv = {16'b0, sel[FS]};
                                2: fv = {16'b0, sel[DS]};
                                3: fv = {16'b0, sel[ES]};
                                4: fv = {16'b0, sel[SS]};
                                5: fv = R[4];
                                6: fv = eflags;
                                7: fv = {16'b0, sel[CS]};
                                8: fv = ret;
                                default: fv = ex_err;
                            endcase
                            case (k)
                            0: begin
                                pj <= 0;
                                if ({21'b0, vec, 3'b111} > {16'b0, idtr_limit}) raise(8'd13, {21'b0, vec, 2'b01, ext});
                                else mreq_k(0, 2, idtr_base + {21'b0, vec, 3'b0}, 0);
                            end
                            1: begin t0 <= m_rd; mreq_k(0, 2, idtr_base + {21'b0, vec, 3'b100}, 0); end
                            2: begin
                                logic [15:0] ts;
                                logic [31:0] tb;
                                logic [15:0] tl;
                                t1 <= m_rd;
                                ts = t0[31:16];
                                tb = ts[2] ? ldtr_base : gdtr_base;
                                tl = ts[2] ? ldtr_limit_r : gdtr_limit;
                                if (m_rd[12:8] == 5'h05 && !(sw && m_rd[14:13] < cpl) && m_rd[15]) begin
                                    // Task gate: a nested task, like CALL
                                    ts_lo <= t0;
                                    ts_hi <= m_rd;
                                    ts_sel <= t0[31:16];
                                    ts_src <= 1;
                                    ts_next <= ret;
                                    tk <= 0;
                                    state <= TASK;
                                end else if (m_rd[12:8] != 5'h05 && (m_rd[12] || m_rd[10:9] != 2'b11)) raise(8'd13, {21'b0, vec, 2'b01, ext});
                                else if (sw && m_rd[14:13] < cpl) raise(8'd13, {21'b0, vec, 2'b01, ext});
                                else if (!m_rd[15]) raise(8'd11, {21'b0, vec, 2'b01, ext});
                                else if (ts[15:2] == 0) raise(8'd13, {31'b0, ext});
                                else if ({16'b0, ts[15:3], 3'b111} > {16'b0, tl}) raise(8'd13, {16'b0, ts[15:2], 1'b0, ext});
                                else begin
                                    daddr <= tb + {16'b0, ts[15:3], 3'b0};
                                    mreq_k(0, 2, tb + {16'b0, ts[15:3], 3'b0}, 0);
                                end
                            end
                            3: begin dlo <= m_rd; mreq_k(0, 2, daddr + 32'd4, 0); end
                            4: begin
                                logic [7:0] a;
                                logic [1:0] ncpl;
                                logic tss32;
                                logic [31:0] eo, so;
                                a = m_rd[15:8];
                                dhi <= m_rd;
                                ncpl = a[2] ? cpl : a[6:5];
                                tss32 = tr_type[3];
                                eo = tss32 ? 32'd4 + 32'd8 * ncpl : 32'd2 + 32'd4 * ncpl;
                                so = tss32 ? 32'd8 + 32'd8 * ncpl : 32'd4 + 32'd4 * ncpl;
                                i_cpl <= ncpl;
                                if (!a[4] || !a[3] || a[6:5] > cpl || (vm && (a[2] || a[6:5] != 0))) raise(8'd13, {16'b0, t0[31:18], 1'b0, ext});
                                else if (!a[7]) raise(8'd11, {16'b0, t0[31:18], 1'b0, ext});
                                else if (ncpl < cpl) begin
                                    i_outer <= 1;
                                    if (tr_type[2:0] != 3'b001 && tr_type[2:0] != 3'b011) raise(8'd10, {16'b0, tr_sel[15:2], 1'b0, ext});
                                    else if (so + 32'd1 > tr_limit) raise(8'd10, {16'b0, tr_sel[15:2], 1'b0, ext});
                                    else mreq_k(0, tss32 ? 2'd2 : 2'd1, tr_base + eo, 0);
                                end else begin
                                    i_outer <= 0;
                                    k <= 9;
                                end
                            end
                            5: begin
                                logic [31:0] so;
                                so = tr_type[3] ? 32'd8 + 32'd8 * i_cpl : 32'd4 + 32'd4 * i_cpl;
                                i_esp <= tr_type[3] ? m_rd : {16'b0, m_rd[15:0]};
                                mreq_k(0, 1, tr_base + so, 0);
                            end
                            6: begin
                                logic [15:0] ns;
                                logic [31:0] tb;
                                logic [15:0] tl;
                                ns = m_rd[15:0];
                                tb = ns[2] ? ldtr_base : gdtr_base;
                                tl = ns[2] ? ldtr_limit_r : gdtr_limit;
                                i_ss <= ns;
                                if (ns[15:2] == 0 || ns[1:0] != i_cpl || {16'b0, ns[15:3], 3'b111} > {16'b0, tl})
                                    raise(8'd10, {16'b0, ns[15:2], 1'b0, ext});
                                else begin
                                    i_saddr <= tb + {16'b0, ns[15:3], 3'b0};
                                    mreq_k(0, 2, tb + {16'b0, ns[15:3], 3'b0}, 0);
                                end
                            end
                            7: begin i_slo <= m_rd; mreq_k(0, 2, i_saddr + 32'd4, 0); end
                            8: begin
                                logic [7:0] a;
                                a = m_rd[15:8];
                                i_shi <= m_rd;
                                if (!a[4] || a[3] || !a[1] || a[6:5] != i_cpl) raise(8'd10, {16'b0, i_ss[15:2], 1'b0, ext});
                                else if (!a[7]) raise(8'd12, {16'b0, i_ss[15:2], 1'b0, ext});
                                else k <= 9;
                            end
                            9: begin
                                logic [31:0] lo, hi;
                                lo = fbase + ((fsp - w * n) & fmask);
                                hi = fbase + ((fsp - 32'd1) & fmask);
                                if ((gate32 ? {t1[31:16], t0[15:0]} : {16'b0, t0[15:0]}) > desc_limit) raise(8'd13, {31'b0, ext});
                                else if (!fit) raise(8'd12, i_outer ? {16'b0, i_ss[15:2], 1'b0, ext} : {31'b0, ext});
                                else mprobe(1, i_outer, lo, hi);           // every frame page before the first write
                            end
                            10: begin
                                // One frame write per pass: SS, ESP (inner level), EFLAGS, CS, EIP, error code.
                                if (pj < n) begin
                                    mreq(1, gate32 ? 2'd2 : 2'd1, fbase + off, fv);
                                    m_sup <= i_outer;                  // inner stack only
                                    pj <= pj + 1'b1;
                                    k <= 9;                            // returns to 10 when the write completes
                                end else k <= 11;
                            end
                            11: begin
                                if (i_outer && !i_shi[8]) begin
                                    i_shi <= i_shi | 32'h100;
                                    mreq_d(i_saddr, i_shi[15:8] | 8'h01);
                                end else k <= 12;
                            end
                            12: begin
                                if (!dhi[8]) begin
                                    dhi <= dhi | 32'h100;
                                    mreq_d(daddr, dhi[15:8] | 8'h01);
                                end else k <= 13;
                            end
                            default: begin
                                logic [31:0] nsp;
                                nsp = (fsp - w * n) & fmask;
                                if (i_outer) begin
                                    sel[SS] <= i_ss;
                                    sbase[SS] <= fbase;
                                    slimit[SS] <= flimit;
                                    sacc[SS] <= i_shi[15:8] | 8'h01;
                                    sbig[SS] <= fbig;
                                end
                                if (vm) begin null_seg(ES); null_seg(DS); null_seg(FS); null_seg(GS); end
                                R[4] <= fbig ? nsp : {R[4][31:16], nsp[15:0]};
                                // Both gate kinds clear TF, NT, RF and VM; an interrupt gate also clears IF.
                                eflags <= eflags & ~(32'h34100 | (t1[8] ? 32'h0 : 32'h200));
                                sel[CS] <= {t0[31:18], i_cpl};
                                cpl_r <= i_cpl;
                                sbase[CS] <= desc_base;
                                slimit[CS] <= desc_limit;
                                sacc[CS] <= dhi[15:8] | 8'h01;
                                sbig[CS] <= dhi[22];
                                finish(gate32 ? {t1[31:16], t0[15:0]} : {16'b0, t0[15:0]});
                            end
                            endcase
                        end
                    end else
                    // ---------------------------------------------------
                    case (cls)
                    C_RM: begin
                        logic [31:0] lin;
                        logic [31:0] off;
                        off = ea_off;
                        // BT with a register index addresses beyond the operand.
                        if (rk == R_BT && memop)
                            // signed bit index / operand bits, times the operand bytes
                            off = ea_off + (sz == 1 ? {{19{regval[15]}}, regval[15:4], 1'b0} :
                                                      {{3{regval[31]}}, regval[31:5], 2'b00});
                        if (rk == R_POPM) off = ea_off;
                        if (!d_asz) off = {16'b0, off[15:0]};
                        lin = sbase[ea_seg] + off;
                        case (k)
                            0: begin
                                // Precise stops on segment rules before any access.
                                if (rk == R_POPM) begin
                                    if (!seg_ok(SS, esp_v, {1'b0, osz} << 1, 0)) raise_seg(SS);
                                    else mreq(0, osz, sbase[SS] + esp_v, 0);
                                end else if (rk == R_FARM) begin
                                    if (!seg_ok(ea_seg, off, (d_osz ? 3'd4 : 3'd2) + 3'd2, 0)) raise_seg(ea_seg);
                                    else mreq(0, osz, lin, 0);
                                end else if (memop && rm_read && rk != R_LEA) begin
                                    if (!seg_ok(ea_seg, off, (rk == R_MOVX) ? (sz == 0 ? 3'd1 : 3'd2) : nb, rm_write)) raise_seg(ea_seg);
                                    else begin
                                        mreq(0, rk == R_MOVX ? sz : (rk == R_CALLM || rk == R_JMPM || rk == R_PUSHM) ? osz : sz, lin, 0);
                                        m_lock <= rk == R_XCHG;
                                    end
                                end else if (memop && rm_write && !seg_ok(ea_seg, off, nb, 1)) raise_seg(ea_seg);
                                else k <= 1;
                                if (rk == R_POPM) t3 <= 0;
                            end
                            1: begin
                                // Compute.
                                logic [31:0] v;
                                v = memop ? m_rd : rget(sz, rm);
                                case (rk)
                                    R_ALU, R_GRP1, R_TEST, R_TESTI, R_NOT, R_NEG, R_INCDEC, R_SHIFT, R_SHD, R_BT, R_BTI, R_BSF: begin
                                        tres <= a_res;
                                        tfl <= a_flags;
                                        t2 <= {31'b0, a_writes};
                                        // The reference stores memory shifts and rotates even for a zero count.
                                        if (memop && rm_write && (a_writes || rk == R_SHIFT || rk == R_SHD) && !(rk == R_ALU && d_op[1])) begin
                                            mreq(1, sz, lin, a_res);
                                            m_lock <= 0;
                                        end else k <= 2;
                                    end
                                    R_MOVST: begin
                                        if (memop) mreq(1, sz, lin, regval);
                                        else k <= 2;
                                    end
                                    R_CMPXCHG: begin
                                        // QEMU: the destination is always written; EAX gets the old value.
                                        logic [31:0] oldv, newv;
                                        oldv = v & szmask(sz);
                                        newv = oldv == rget(sz, 0) ? regval : oldv;
                                        tres <= newv;
                                        t2 <= oldv;
                                        tfl <= a_flags;
                                        if (memop) mreq(1, sz, lin, newv);
                                        else k <= 2;
                                    end
                                    R_XADD: begin
                                        tres <= a_res;
                                        t2 <= v & szmask(sz);
                                        tfl <= a_flags;
                                        if (memop) mreq(1, sz, lin, a_res);
                                        else k <= 2;
                                    end
                                    R_ARPL: begin
                                        // QEMU: ZF only; the destination is always written.
                                        logic [15:0] d;
                                        d = v[15:0];
                                        if (!pe || vm) raise(8'd6, 32'd0);
                                        else begin
                                            if (d[1:0] < R[rf][1:0]) begin d[1:0] = R[rf][1:0]; t2 <= 1; end
                                            else t2 <= 0;
                                            tres <= {16'b0, d};
                                            if (memop) mreq(1, 1, lin, {16'b0, d});
                                            else k <= 2;
                                        end
                                    end
                                    R_MOVSR: begin
                                        if (memop) mreq(1, 1, lin, {16'b0, sel[rf]});
                                        else k <= 2;
                                    end
                                    R_MOVI: begin
                                        if (memop) mreq(1, sz, lin, d_imm);
                                        else k <= 2;
                                    end
                                    R_SETCC: begin
                                        if (memop) mreq(1, 0, lin, {31'b0, cond(d_op[3:0], eflags)});
                                        else k <= 2;
                                    end
                                    R_XCHG: begin
                                        tres <= v;
                                        if (memop) begin mreq(1, sz, lin, regval); m_lock <= 1; end
                                        else k <= 2;
                                    end
                                    R_PUSHM: begin
                                        if (!seg_ok(SS, soff(esp_v - {29'b0, osz, 1'b0}), {osz, 1'b0}, 1)) raise_seg(SS);
                                        else mreq(1, osz, sbase[SS] + soff(esp_v - {29'b0, osz, 1'b0}), v);
                                    end
                                    R_CALLM: begin
                                        tres <= v;
                                        if (!seg_ok(SS, soff(esp_v - {29'b0, osz, 1'b0}), {osz, 1'b0}, 1)) raise_seg(SS);
                                        else mreq(1, osz, sbase[SS] + soff(esp_v - {29'b0, osz, 1'b0}), seq_eip);
                                    end
                                    R_POPM: begin
                                        // QEMU computes the destination after incrementing ESP.
                                        tres <= m_rd;
                                        if (memop) begin
                                            logic [31:0] o2;
                                            o2 = ea_off;
                                            if (!d_asz) o2 = {16'b0, o2[15:0]};
                                            if (!seg_ok(ea_seg, o2, {osz, 1'b0}, 1)) raise_seg(ea_seg);
                                            else mreq(1, osz, sbase[ea_seg] + o2, m_rd);
                                        end else k <= 2;
                                    end
                                    R_FARM: begin
                                        t0 <= m_rd & szmask(osz);
                                        mreq(0, 1, lin + {29'b0, osz, 1'b0}, 0);
                                    end
                                    R_MUL: begin
                                        // F6/F7 /4 MUL, /5 IMUL, /6 DIV, /7 IDIV
                                        if (rf == 4 || rf == 5) k <= 2;
                                        else begin
                                            logic [63:0] dividend;
                                            logic [31:0] dv;
                                            logic neg_n, neg_d;
                                            dv = v & szmask(sz);
                                            if (sz == 0) dividend = {48'b0, R[0][15:0]};
                                            else if (sz == 1) dividend = {32'b0, R[2][15:0], R[0][15:0]};
                                            else dividend = {R[2], R[0]};
                                            neg_n = 0;
                                            neg_d = 0;
                                            if (rf == 7) begin
                                                if (sz == 0) begin
                                                    neg_n = dividend[15]; neg_d = dv[7];
                                                    if (neg_n) dividend = {48'b0, 16'(-dividend[15:0])};
                                                    if (neg_d) dv = {24'b0, 8'(-dv[7:0])};
                                                end else if (sz == 1) begin
                                                    neg_n = dividend[31]; neg_d = dv[15];
                                                    if (neg_n) dividend = {32'b0, 32'(-dividend[31:0])};
                                                    if (neg_d) dv = {16'b0, 16'(-dv[15:0])};
                                                end else begin
                                                    neg_n = dividend[63]; neg_d = dv[31];
                                                    if (neg_n) dividend = -dividend;
                                                    if (neg_d) dv = -dv;
                                                end
                                            end
                                            // Intel 241430-004 DIV/IDIV: #DE on a zero divisor or a quotient overflow.
                                            if (dv == 0 || (dividend >> (sz == 0 ? 8 : sz == 1 ? 16 : 32)) >= {32'b0, dv})
                                                raise(8'd0, 32'd0);
                                            else begin
                                                div_rem <= dividend;
                                                div_d <= dv;
                                                div_q <= 0;
                                                div_n <= sz == 0 ? 6'd7 : sz == 1 ? 6'd15 : 6'd31;
                                                div_signed <= rf == 7;
                                                div_neg_q <= neg_n ^ neg_d;
                                                div_neg_r <= neg_n;
                                                state <= DIVIDE;
                                            end
                                        end
                                    end
                                    default: k <= 2;
                                endcase
                            end
                            2: begin
                                // Register write-back and flags.
                                logic [31:0] v;
                                v = memop ? m_rd : rget(sz, rm);
                                case (rk)
                                    R_ALU, R_GRP1, R_TEST, R_TESTI, R_NOT, R_NEG, R_INCDEC, R_SHIFT, R_SHD: begin
                                        if (t2[0]) begin
                                            if (rk == R_ALU && d_op[1]) rset(sz, rf, tres);
                                            else if (!memop) rset(sz, rm, tres);
                                        end
                                        eflags <= tfl;
                                    end
                                    R_BT, R_BTI: begin
                                        if (!memop && t2[0]) rset(sz, rm, tres);
                                        eflags <= tfl;
                                    end
                                    R_BSF: begin
                                        if (t2[0]) rset(osz, rf, tres);
                                        eflags <= tfl;
                                    end
                                    R_MOVST: if (!memop) rset(sz, rm, regval);
                                    R_CMPXCHG: begin
                                        rset(sz, 0, t2);
                                        if (!memop) rset(sz, rm, tres);
                                        eflags <= tfl;
                                    end
                                    R_XADD: begin
                                        rset(sz, rf, t2);
                                        if (!memop) rset(sz, rm, tres);
                                        eflags <= tfl;
                                    end
                                    R_ARPL: begin
                                        if (!memop) rset(1, rm, tres);
                                        eflags[6] <= t2[0];
                                    end
                                    R_MOVLD: rset(sz, rf, v);
                                    R_MOVSR: if (!memop) rset(osz, rm, {16'b0, sel[rf]});
                                    R_MOVI: if (!memop) rset(sz, rm, d_imm);
                                    R_MOVX: begin
                                        logic [31:0] e;
                                        if (sz == 0) e = d_op[3] ? sx8(v[7:0]) : {24'b0, v[7:0]};
                                        else e = d_op[3] ? sx16(v[15:0]) : {16'b0, v[15:0]};
                                        rset(osz, rf, e);
                                    end
                                    R_LEA: rset(osz, rf, ea_off);
                                    R_SETCC: if (!memop) rset(0, rm, {31'b0, cond(d_op[3:0], eflags)});
                                    R_XCHG: begin
                                        if (!memop) rset(sz, rm, regval);
                                        rset(sz, rf, tres);
                                    end
                                    R_PUSHM: R[4] <= new_esp(-{29'b0, osz, 1'b0});
                                    R_POPM: begin
                                        R[4] <= new_esp({29'b0, osz, 1'b0});
                                        if (!memop) rset(osz, rm, tres);
                                    end
                                    R_CALLM: begin
                                        R[4] <= new_esp(-{29'b0, osz, 1'b0});
                                        branch_to(tres & szmask(osz));
                                    end
                                    R_JMPM: branch_to(v & szmask(osz));
                                    R_FARM: begin
                                        t1 <= {16'b0, m_rd[15:0]};
                                        k <= 10;
                                    end
                                    R_IMUL2, R_IMUL3: begin
                                        logic of;
                                        of = sz == 1 ? mul_s[31:15] != {17{mul_s[15]}} : mul_s[63:31] != {33{mul_s[31]}};
                                        rset(osz, rf, mul_s[31:0]);
                                        eflags <= {eflags[31:12], of, eflags[10:8], sz == 1 ? mul_s[15] : mul_s[31],
                                                   sz == 1 ? mul_s[15:0] == 0 : mul_s[31:0] == 0, 1'b0, 1'b0, 1'b0,
                                                   ~^mul_s[7:0], 1'b1, of};
                                    end
                                    R_MUL: begin
                                        if (rf == 4 || rf == 5) begin
                                            logic [63:0] p;
                                            logic hi;
                                            p = rf == 4 ? mul_u : mul_s;
                                            if (sz == 0) begin
                                                R[0][15:0] <= p[15:0];
                                                hi = rf == 4 ? p[15:8] != 0 : p[15:7] != {9{p[7]}};
                                            end else if (sz == 1) begin
                                                R[0][15:0] <= p[15:0];
                                                R[2][15:0] <= p[31:16];
                                                hi = rf == 4 ? p[31:16] != 0 : p[31:15] != {17{p[15]}};
                                            end else begin
                                                R[0] <= p[31:0];
                                                R[2] <= p[63:32];
                                                hi = rf == 4 ? p[63:32] != 0 : p[63:31] != {33{p[31]}};
                                            end
                                            // ASSUMPTION: reference flags; SF, ZF and PF from the low result, AF clear.
                                            eflags[0] <= hi;
                                            eflags[11] <= hi;
                                            eflags[4] <= 0;
                                            eflags[2] <= ~^p[7:0];
                                            eflags[6] <= sz == 0 ? p[7:0] == 0 : sz == 1 ? p[15:0] == 0 : p[31:0] == 0;
                                            eflags[7] <= sz == 0 ? p[7] : sz == 1 ? p[15] : p[31];
                                        end else begin
                                            logic [31:0] q, r;
                                            q = div_neg_q ? -div_q : div_q;
                                            r = div_neg_r ? -div_rem[31:0] : div_rem[31:0];
                                            if (div_signed && (sz == 0 ? q[7] != div_neg_q && q[7:0] != 0 :
                                                               sz == 1 ? q[15] != div_neg_q && q[15:0] != 0 :
                                                               q[31] != div_neg_q && q != 0)) stop_now = 1;
                                            if (stop_now) raise(8'd0, 32'd0);
                                            else if (sz == 0) R[0][15:0] <= {r[7:0], q[7:0]};
                                            else if (sz == 1) begin R[0][15:0] <= q[15:0]; R[2][15:0] <= r[15:0]; end
                                            else begin R[0] <= q; R[2] <= r; end
                                        end
                                    end
                                    default: ;
                                endcase
                                if (rk != R_CALLM && rk != R_JMPM && rk != R_FARM && !stop_now) finish(seq_eip);
                            end
                            // Far indirect JMP (FF /5) and CALL (FF /3): t0 offset, t1 selector.
                            10: begin k <= 11; load_seg(K_CODE, CS, t1[15:0]); end
                            11: begin
                                if (t0 > slimit[CS]) raise(8'd13, 32'd0);
                                else if (rf == 5) finish(t0);
                                else begin
                                    // The selector is pushed after the descriptor check.
                                    if (!seg_ok(SS, soff(esp_v - {28'b0, osz, 2'b0}), {osz, 2'b0}, 1)) raise_seg(SS);
                                    else mreq_f(1, osz, sbase[SS] + soff(esp_v - {29'b0, osz, 1'b0}), {16'b0, t3});
                                end
                            end
                            12: mreq_f(1, osz, sbase[SS] + soff(esp_v - {28'b0, osz, 2'b0}), t2);
                            13: begin
                                R[4] <= new_esp(-{28'b0, osz, 2'b0});
                                finish(t0);
                            end
                            default: ;
                        endcase
                    end
                    C_ALUA: begin
                        if (a_writes) rset(sz, 0, a_res);
                        eflags <= a_flags;
                        finish(seq_eip);
                    end
                    C_INCR: begin
                        rset(osz, d_op[2:0], a_res);
                        eflags <= a_flags;
                        finish(seq_eip);
                    end
                    C_MOVRI: begin
                        rset(sz, d_op[2:0], d_imm);
                        finish(seq_eip);
                    end
                    C_MOFFS: begin
                        logic [31:0] o;
                        o = d_asz ? d_imm : {16'b0, d_imm[15:0]};
                        case (k)
                            0: begin
                                if (!seg_ok(str_seg, o, nb, d_op[1])) raise_seg(str_seg);
                                else mreq(d_op[1], sz, sbase[str_seg] + o, rget(sz, 0));
                            end
                            default: begin
                                if (!d_op[1]) rset(sz, 0, m_rd);
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_XCHGA: begin
                        rset(osz, d_op[2:0], rget(osz, 0));
                        rset(osz, 0, rget(osz, d_op[2:0]));
                        finish(seq_eip);
                    end
                    C_PUSHR, C_PUSHI, C_PUSHSEG, C_PUSHF: begin
                        logic [31:0] v;
                        logic [1:0] s;
                        s = osz;
                        if (cls == C_PUSHR) v = R[d_op[2:0]];
                        else if (cls == C_PUSHI) v = d_op == 8'h6a ? sx8(d_imm[7:0]) : d_imm;
                        else if (cls == C_PUSHF) v = virt_fl(eflags) & ~32'h30000;
                        else v = {16'b0, sel[d_two ? (d_op[3] ? 3'(GS) : 3'(FS)) : d_op[5:3]]};
                        case (k)
                            0: begin
                                if (!seg_ok(SS, soff(esp_v - {29'b0, s, 1'b0}), {s, 1'b0}, 1)) raise_seg(SS);
                                else mreq(1, s, sbase[SS] + soff(esp_v - {29'b0, s, 1'b0}), v);
                            end
                            default: begin
                                R[4] <= new_esp(-{29'b0, s, 1'b0});
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_POPR: begin
                        case (k)
                            0: begin
                                if (!seg_ok(SS, esp_v, {osz, 1'b0}, 0)) raise_seg(SS);
                                else mreq(0, osz, sbase[SS] + esp_v, 0);
                            end
                            default: begin
                                if (d_op[2:0] == 4) rset(osz, 4, m_rd);
                                else begin
                                    R[4] <= new_esp({29'b0, osz, 1'b0});
                                    rset(osz, d_op[2:0], m_rd);
                                end
                                if (d_op[2:0] == 4 && osz == 1) R[4][15:0] <= m_rd[15:0];
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_POPF: begin
                        case (k)
                            0: begin
                                if (!seg_ok(SS, esp_v, {osz, 1'b0}, 0)) raise_seg(SS);
                                else mreq(0, osz, sbase[SS] + esp_v, 0);
                            end
                            default: begin
                                // QEMU/Intel POPF: IOPL only at CPL 0, IF only when CPL <= IOPL;
                                // TF, DF, NT, AC, ID and the arithmetic flags always.
                                logic [31:0] mask;
                                mask = vm ? 32'h00244fd5 :
                                       cpl == 0 ? 32'h00247fd5 : cpl <= iopl ? 32'h00244fd5 : 32'h00244dd5;
                                if (osz == 1) mask = mask & 32'hffff;
                                // CR4.VME below IOPL 3: the IF image goes to VIF.
                                if (vme_on && (m_rd[8] || (m_rd[9] && eflags[20]))) raise(8'd13, 32'd0);
                                else begin
                                    if (vme_on) mask[9] = 0;
                                    eflags <= (eflags & ~mask) | (m_rd & mask) | 32'h2;
                                    if (vme_on) eflags[19] <= m_rd[9];
                                    R[4] <= new_esp({29'b0, osz, 1'b0});
                                    finish(seq_eip);
                                end
                            end
                        endcase
                    end
                    C_POPSEG: begin
                        logic [2:0] s;
                        s = d_two ? (d_op[3] ? 3'(GS) : 3'(FS)) : d_op[5:3];
                        case (k)
                            0: begin
                                if (!seg_ok(SS, esp_v, {osz, 1'b0}, 0)) raise_seg(SS);
                                else mreq(0, osz, sbase[SS] + esp_v, 0);
                            end
                            1: begin
                                // The increment uses the stack size before SS is loaded.
                                k <= 2;
                                R[4] <= new_esp({29'b0, osz, 1'b0});
                                load_seg(s == SS ? K_STACK : K_DATA, s, m_rd[15:0]);
                            end
                            default: finish(seq_eip);
                        endcase
                    end
                    C_PUSHA: begin
                        logic [31:0] base_off;
                        base_off = esp_v - {28'b0, osz, 2'b0} * 4;
                        if (k == 0 && !seg_ok(SS, soff(base_off), osz == 2 ? 6'd32 : 6'd16, 1)) raise_seg(SS);
                        else if (k < 8) mreq(1, osz, sbase[SS] + soff(esp_v - {29'b0, osz, 1'b0} * ({25'b0, k} + 32'd1)),
                                             R[k[2:0]]);
                        else begin
                            R[4] <= new_esp(-{28'b0, osz, 2'b0} * 4);
                            finish(seq_eip);
                        end
                    end
                    C_POPA: begin
                        // Reads DI, SI, BP, (skip SP), BX, DX, CX, AX in ascending order.
                        logic [2:0] slot, prev_dest;
                        slot = k[2:0] >= 3 ? k[2:0] + 3'd1 : k[2:0];
                        prev_dest = k[2:0] - 3'd1 < 3 ? 3'd7 - (k[2:0] - 3'd1) : 3'd6 - (k[2:0] - 3'd1);
                        if (k == 0 && !seg_ok(SS, esp_v, osz == 2 ? 6'd32 : 6'd16, 0)) raise_seg(SS);
                        else begin
                            if (k > 0) rset(osz, prev_dest, m_rd);
                            if (k < 7) mreq(0, osz, sbase[SS] + soff(esp_v + {29'b0, osz, 1'b0} * {29'b0, slot}), 0);
                            else begin
                                R[4] <= new_esp({28'b0, osz, 2'b0} * 4);
                                finish(seq_eip);
                            end
                        end
                    end
                    C_ENTER: begin
                        // Nested levels copy frame pointers from the caller's frame,
                        // then push the new frame pointer.
                        logic [31:0] ft, w, bp;
                        logic [4:0] lv;
                        w = {29'b0, osz, 1'b0};
                        ft = esp_v - w;
                        lv = d_imm2[4:0];
                        bp = ss32 ? R[5] : {16'b0, R[5][15:0]};
                        case (k)
                            0: begin
                                ti <= 1;
                                if (!seg_ok(SS, soff(ft), {osz, 1'b0}, 1)) raise_seg(SS);
                                else mreq(1, osz, sbase[SS] + soff(ft), R[5]);
                            end
                            1: if (lv == 0) k <= 4;
                               else if (ti >= lv) k <= 3;
                               else if (!seg_ok(SS, soff(bp - w * ti), {osz, 1'b0}, 0)) raise_seg(SS);
                               else mreq(0, osz, sbase[SS] + soff(bp - w * ti), 0);
                            2: if (!seg_ok(SS, soff(ft - w * ti), {osz, 1'b0}, 1)) raise_seg(SS);
                               else begin
                                   mreq(1, osz, sbase[SS] + soff(ft - w * ti), m_rd);
                                   ti <= ti + 5'd1;
                                   k <= 0;                   // back to 1 when the write completes
                               end
                            3: if (!seg_ok(SS, soff(ft - w * lv), {osz, 1'b0}, 1)) raise_seg(SS);
                               else mreq(1, osz, sbase[SS] + soff(ft - w * lv), ft);
                            default: begin
                                rset(osz, 5, ft);
                                R[4] <= new_esp(-w - w * lv - {16'b0, d_imm[15:0]});
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_LEAVE: begin
                        logic [31:0] bp;
                        bp = ss32 ? R[5] : {16'b0, R[5][15:0]};
                        case (k)
                            0: begin
                                if (!seg_ok(SS, bp, {osz, 1'b0}, 0)) raise_seg(SS);
                                else mreq(0, osz, sbase[SS] + bp, 0);
                            end
                            default: begin
                                if (ss32) R[4] <= R[5] + {29'b0, osz, 1'b0};
                                else R[4][15:0] <= R[5][15:0] + {13'b0, osz, 1'b0};
                                rset(osz, 5, m_rd);
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_JCC: if (cond(d_op[3:0], eflags)) branch_to(branch(d_two ? (d_osz ? d_imm : sx16(d_imm[15:0])) : sx8(d_imm[7:0])));
                           else finish(seq_eip);
                    C_JMP: branch_to(branch(d_op == 8'heb ? sx8(d_imm[7:0]) : d_osz ? d_imm : sx16(d_imm[15:0])));
                    C_CALL: begin
                        case (k)
                            0: begin
                                if (!seg_ok(SS, soff(esp_v - {29'b0, osz, 1'b0}), {osz, 1'b0}, 1)) raise_seg(SS);
                                else mreq(1, osz, sbase[SS] + soff(esp_v - {29'b0, osz, 1'b0}), seq_eip);
                            end
                            default: begin
                                R[4] <= new_esp(-{29'b0, osz, 1'b0});
                                branch_to(branch(d_osz ? d_imm : sx16(d_imm[15:0])));
                            end
                        endcase
                    end
                    C_RET: begin
                        case (k)
                            0: begin
                                if (!seg_ok(SS, esp_v, {osz, 1'b0}, 0)) raise_seg(SS);
                                else mreq(0, osz, sbase[SS] + esp_v, 0);
                            end
                            default: begin
                                R[4] <= new_esp({29'b0, osz, 1'b0} + (d_op[0] ? 32'd0 : {16'b0, d_imm[15:0]}));
                                branch_to(m_rd & szmask(osz));
                            end
                        endcase
                    end
                    C_JMPFAR, C_CALLFAR: begin
                        case (k)
                            0: begin
                                t0 <= d_osz ? d_imm : {16'b0, d_imm[15:0]};
                                k <= 1;
                                load_seg(K_CODE, CS, d_imm2);
                                t3 <= sel[CS];
                                t2 <= seq_eip;
                            end
                            1: begin
                                // QEMU helper_ljmp/lcall_protected: #GP(0) past the new CS limit.
                                if (t0 > slimit[CS]) raise(8'd13, 32'd0);
                                else if (cls == C_JMPFAR) finish(t0);
                                else if (!seg_ok(SS, soff(esp_v - {28'b0, osz, 2'b0}), {osz, 2'b0}, 1)) raise_seg(SS);
                                else mreq_f(1, osz, sbase[SS] + soff(esp_v - {29'b0, osz, 1'b0}), {16'b0, t3});
                            end
                            2: mreq_f(1, osz, sbase[SS] + soff(esp_v - {28'b0, osz, 2'b0}), t2);
                            default: begin
                                R[4] <= new_esp(-{28'b0, osz, 2'b0});
                                finish(t0);
                            end
                        endcase
                    end
                    C_RETF, C_IRET: begin
                        // Intel 241430-004 RET and IRET pseudo-code; the order and the rules
                        // follow QEMU's helper_ret_protected / helper_iret_real, which the
                        // reference runs: pop EIP, CS (and EFLAGS), load CS, and for a
                        // return to an outer level pop ESP and SS, load SS, then null data
                        // segments the new level may not use. Stack pops are supervisor
                        // accesses in protected mode.
                        logic [2:0] n;
                        logic [31:0] add, w2, mask;
                        logic prot;
                        n = cls == C_IRET ? 3'd3 : 3'd2;
                        add = (cls == C_RETF && !d_op[0]) ? {16'b0, d_imm[15:0]} : 32'd0;
                        w2 = {29'b0, osz, 1'b0};
                        prot = pe && !vm;
                        case (k)
                            0: begin
                                ocpl <= cpl;
                                if (cls == C_IRET && prot && eflags[14]) begin
                                    // Task return through the back link (QEMU helper_iret_protected)
                                    ts_src <= 2;
                                    ts_next <= seq_eip;
                                    tk <= 40;
                                    state <= TASK;
                                end else if (!seg_ok(SS, esp_v, {osz, 1'b0} * n, 0)) raise_seg(SS);
                                else mreq(0, osz, sbase[SS] + esp_v, 0);
                            end
                            1: begin
                                t0 <= m_rd & szmask(osz);
                                mreq(0, osz, sbase[SS] + soff(esp_v + w2), 0);
                            end
                            2: begin
                                t1 <= m_rd;
                                if (cls != C_IRET) k <= 3;
                                else mreq(0, osz, sbase[SS] + soff(esp_v + 2 * w2), 0);
                            end
                            3: begin
                                t2 <= m_rd;
                                if (cls == C_IRET && prot && osz == 2 && m_rd[17] && ocpl == 0) begin
                                    // To virtual-8086 mode: ESP, SS, ES, DS, FS and GS follow.
                                    ti <= 0;
                                    if (!seg_ok(SS, esp_v, 7'd36, 0)) raise_seg(SS);
                                    else k <= 20;
                                end else if (vme_on && cls == C_IRET && (m_rd[8] || (m_rd[9] && eflags[20]))) raise(8'd13, 32'd0);
                                else begin
                                    k <= 4;
                                    load_seg(prot ? K_RET : K_CODE, CS, t1[15:0]);
                                end
                            end
                            4: begin
                                if (!prot || t1[1:0] == ocpl) begin
                                    R[4] <= new_esp(w2 * n + add);
                                    k <= 8;
                                end else if (!seg_ok(SS, soff(esp_v + w2 * n + add), {osz, 2'b0}, 0)) raise_seg(SS);
                                else mreq_k(0, osz, sbase[SS] + soff(esp_v + w2 * n + add), 0);
                            end
                            5: begin
                                tres <= m_rd & szmask(osz);
                                mreq_k(0, osz, sbase[SS] + soff(esp_v + w2 * n + add + w2), 0);
                            end
                            6: begin
                                dcpl <= t1[1:0];
                                k <= 7;
                                load_seg(K_RSTACK, SS, m_rd[15:0]);
                            end
                            7: begin
                                // New stack, then data segments the outer level may not use.
                                logic [31:0] sp;
                                sp = tres + add;
                                R[4] <= sbig[SS] ? sp : {R[4][31:16], sp[15:0]};
                                for (int i = 0; i < 6; i++)
                                    if (i == ES || i == DS || i == FS || i == GS)
                                        if (!((i == FS || i == GS) && sel[i][15:2] == 0) &&
                                            (!sacc[i][3] || !sacc[i][2]) && sacc[i][6:5] < t1[1:0]) begin
                                            sel[i] <= 0;
                                            sbase[i] <= 0;
                                            slimit[i] <= 0;
                                            sacc[i] <= 0;
                                            sbig[i] <= 0;
                                        end
                                k <= 8;
                            end
                            20: mreq_k(0, 2, sbase[SS] + soff(esp_v + 32'd12 + 32'd4 * ti), 0);
                            21: begin
                                if (ti == 0) tres <= m_rd;
                                else n_s[ti[2:0] - 3'd1] <= m_rd[15:0];
                                ti <= ti + 5'd1;
                                k <= ti == 5 ? 22 : 20;
                            end
                            22: if (t0 > 32'hffff) raise(8'd13, 32'd0);
                            else begin
                                eflags <= (t2 & 32'h003f7fd5) | 32'h2;
                                R[4] <= tres;
                                vm_seg(CS, t1[15:0]);
                                vm_seg(SS, n_s[0]);
                                vm_seg(ES, n_s[1]);
                                vm_seg(DS, n_s[2]);
                                vm_seg(FS, n_s[3]);
                                vm_seg(GS, n_s[4]);
                                cpl_r <= 3;
                                finish(t0);
                            end
                            default: begin
                                if (cls == C_IRET) begin
                                    if (!prot) mask = vm ? 32'h00254fd5 : 32'h00257fd5;
                                    else mask = 32'h00254dd5 | (ocpl == 0 ? 32'h183000 : 32'h0) |
                                                (ocpl <= iopl ? 32'h200 : 32'h0);
                                    if (osz == 1) mask = mask & 32'hffff;
                                    if (vme_on) mask[9] = 0;
                                    eflags <= (eflags & ~mask) | (t2 & mask) | 32'h2;
                                    if (vme_on) eflags[19] <= t2[9];
                                end
                                branch_to(t0);
                            end
                        endcase
                    end
                    C_INT: begin
                        // INTO traps through vector 4 only with OF set.
                        if (d_op == 8'hce && !eflags[11]) finish(seq_eip);
                        else if (vm && cr4[0] && d_op == 8'hcd && k < 7) case (k)
                            // CR4.VME: a clear bit in the 32-byte map below the I/O map
                            // sends INT n to the 8086 program's own handler.
                            0: if (tr_type != 4'h9 || tr_limit < 32'd103) raise(8'd13, 32'd0);
                               else mreq_k(0, 1, tr_base + 32'h66, 0);
                            1: begin
                                logic [31:0] o;
                                o = {16'b0, m_rd[15:0]} - 32'd32 + {27'b0, d_imm[7:3]};
                                if (o > tr_limit) raise(8'd13, 32'd0);
                                else mreq_k(0, 0, tr_base + o, 0);
                            end
                            2: if (m_rd[d_imm[2:0]]) begin
                                if (iopl != 3) raise(8'd13, 32'd0);
                                else k <= 7;
                            end else mreq(0, 2, {22'b0, d_imm[7:0], 2'b00}, 0);
                            3: begin t0 <= m_rd; mreq(1, 1, sbase[SS] + soff(esp_v - 32'd2), virt_fl(eflags)); end
                            4: mreq(1, 1, sbase[SS] + soff(esp_v - 32'd4), {16'b0, sel[CS]});
                            5: mreq(1, 1, sbase[SS] + soff(esp_v - 32'd6), seq_eip);
                            default: begin
                                R[4] <= new_esp(-32'd6);
                                vm_seg(CS, t0[31:16]);
                                eflags[8] <= 0;
                                if (iopl == 3) eflags[9] <= 0;
                                else eflags[19] <= 0;
                                finish({16'b0, t0[15:0]});
                            end
                        endcase else begin
                            vec <= d_op == 8'hcc ? 8'd3 : d_op == 8'hce ? 8'd4 : d_imm[7:0];
                            in_int <= 1;
                            hw_int <= 0;
                            k <= 0;
                        end
                    end
                    C_UD: raise(8'd6, 32'd0);
                    C_BOUND: begin
                        // QEMU helper_boundl/boundw: both bounds are read, then #BR.
                        logic [31:0] o, lin;
                        o = d_asz ? ea_off : {16'b0, ea_off[15:0]};
                        lin = sbase[ea_seg] + o;
                        case (k)
                            0: begin
                                if (!memop) raise(8'd6, 32'd0);
                                else if (!seg_ok(ea_seg, o, d_osz ? 7'd8 : 7'd4, 0)) raise_seg(ea_seg);
                                else mreq(0, osz, lin, 0);
                            end
                            1: begin t0 <= m_rd; mreq(0, osz, lin + (d_osz ? 32'd4 : 32'd2), 0); end
                            default: begin
                                logic signed [31:0] v, lo, hi;
                                v = d_osz ? R[rf] : sx16(R[rf][15:0]);
                                lo = d_osz ? t0 : sx16(t0[15:0]);
                                hi = d_osz ? m_rd : sx16(m_rd[15:0]);
                                if (v < lo || v > hi) raise(8'd5, 32'd0);
                                else finish(seq_eip);
                            end
                        endcase
                    end
                    C_CX8: begin
                        // CMPXCHG8B m64 (QEMU helper_cmpxchg8b_unlocked: the store always happens)
                        logic [31:0] o, lin;
                        o = d_asz ? ea_off : {16'b0, ea_off[15:0]};
                        lin = sbase[ea_seg] + o;
                        case (k)
                            0: begin
                                if (!memop || rf != 1) raise(8'd6, 32'd0);
                                else if (!seg_ok(ea_seg, o, 7'd8, 1)) raise_seg(ea_seg);
                                else mreq8(0, lin, 0);
                            end
                            1: begin
                                t0 <= m_rd;
                                t1 <= m_rd_hi;
                                if ({m_rd_hi, m_rd} == {R[2], R[0]}) begin t2 <= 1; mreq8(1, lin, {R[1], R[3]}); end
                                else begin t2 <= 0; mreq8(1, lin, {m_rd_hi, m_rd}); end
                            end
                            default: begin
                                if (!t2[0]) begin R[0] <= t0; R[2] <= t1; end
                                eflags[6] <= t2[0];
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_LOOP: begin
                        logic [31:0] c;
                        logic t;
                        c = cx_v - 32'd1;
                        if (d_op == 8'he3) t = cx_v == 0;
                        else begin
                            if (d_asz) R[1] <= c;
                            else R[1][15:0] <= c[15:0];
                            t = (d_asz ? c != 0 : c[15:0] != 0) &&
                                (d_op == 8'he2 || (d_op == 8'he1 && eflags[6]) || (d_op == 8'he0 && !eflags[6]));
                        end
                        if (t) branch_to(branch(sx8(d_imm[7:0])));
                        else finish(seq_eip);
                    end
                    C_STR: begin
                        // k: 0 check/first access, 1 second access, 2 update and loop.
                        logic repeated, srcuse, dstuse;
                        logic [31:0] s_lin, d_lin;
                        repeated = d_rep || d_repne;
                        srcuse = d_op == 8'ha4 || d_op == 8'ha5 || d_op == 8'ha6 || d_op == 8'ha7 ||
                                 d_op == 8'hac || d_op == 8'had || d_op == 8'h6e || d_op == 8'h6f;
                        dstuse = !(d_op == 8'hac || d_op == 8'had || d_op == 8'h6e || d_op == 8'h6f);
                        s_lin = sbase[str_seg] + si_v;
                        d_lin = sbase[ES] + di_v;
                        case (k)
                            0: begin
                                if (repeated && cx_v == 0) finish(seq_eip);
                                else if ((d_op[7:2] == 6'b011011) && pe && (cpl > iopl || vm) && !io_ok)
                                    io_check(R[2][15:0], nb);
                                else if (srcuse && !seg_ok(str_seg, si_v, nb, 0)) raise_seg(str_seg);
                                else if (dstuse && !seg_ok(ES, di_v, nb, d_op != 8'hae && d_op != 8'haf &&
                                                           d_op != 8'ha6 && d_op != 8'ha7)) raise_seg(ES);
                                else case (d_op)
                                    // ASSUMPTION: like the reference, CMPS reads ES:DI first.
                                    8'ha6, 8'ha7: mreq(0, sz, d_lin, 0);
                                    8'ha4, 8'ha5, 8'hac, 8'had, 8'h6e, 8'h6f: mreq(0, sz, s_lin, 0);
                                    8'haa, 8'hab: mreq(1, sz, d_lin, R[0]);
                                    8'hae, 8'haf: mreq(0, sz, d_lin, 0);
                                    // INS: the destination must be writable before the port is read,
                                    // or a page fault would repeat the port read.
                                    default: if (cr0[31] && !ins_ok) begin
                                        mprobe(1, 0, d_lin, d_lin + {29'b0, nb} - 32'd1);
                                        ins_ok <= 1;
                                        k <= 7'd127;          // back to step 0 when the probe ends
                                    end else iorq(0, sz, R[2][15:0], 0, 1'b0);
                                endcase
                            end
                            1: begin
                                case (d_op)
                                    8'ha4, 8'ha5: mreq(1, sz, d_lin, m_rd);
                                    8'ha6, 8'ha7: begin t1 <= m_rd & szmask(sz); mreq(0, sz, s_lin, 0); end
                                    8'h6c, 8'h6d: mreq(1, sz, d_lin, t2);
                                    8'h6e, 8'h6f: iorq(1, sz, R[2][15:0], m_rd, 1'b0);
                                    8'hae, 8'haf: begin t0 <= R[0] & szmask(sz); t1 <= m_rd & szmask(sz); k <= 3; end
                                    8'hac, 8'had: begin rset(sz, 0, m_rd); k <= 3; end
                                    default: k <= 3;            // STOS
                                endcase
                            end
                            2: begin
                                if (d_op == 8'ha6 || d_op == 8'ha7) t0 <= m_rd & szmask(sz);
                                k <= 3;
                            end
                            3: begin
                                logic more;
                                logic [31:0] c;
                                c = cx_v - 32'd1;
                                if (srcuse) begin
                                    if (d_asz) R[6] <= R[6] + step_v;
                                    else R[6][15:0] <= R[6][15:0] + step_v[15:0];
                                end
                                if (dstuse) begin
                                    if (d_asz) R[7] <= R[7] + step_v;
                                    else R[7][15:0] <= R[7][15:0] + step_v[15:0];
                                end
                                if (d_op == 8'ha6 || d_op == 8'ha7 || d_op == 8'hae || d_op == 8'haf) eflags <= a_flags;
                                more = 0;
                                if (repeated) begin
                                    if (d_asz) R[1] <= c;
                                    else R[1][15:0] <= c[15:0];
                                    more = (d_asz ? c != 0 : c[15:0] != 0);
                                    if (d_op == 8'ha6 || d_op == 8'ha7 || d_op == 8'hae || d_op == 8'haf)
                                        more = more && (d_rep ? a_flags[6] : !a_flags[6]);
                                end
                                if (more) k <= 4;
                                else finish(seq_eip);
                            end
                            default: begin               // registers settle before the next iteration
                                k <= 0;
                                io_ok <= 0;
                                ins_ok <= 0;
                                // An interrupt between iterations returns to the REP prefix.
                                if ((intr && eflags[9] && !inhibit) || wake) state <= IDLE;
                                if (tf0) begin db_step <= 1; state <= IDLE; end
                                snap_R <= R;              // a fault keeps the finished iterations
                                snap_fl <= eflags;
                            end
                        endcase
                    end
                    C_FLAG: begin
                        case (d_op)
                            8'h9e: eflags <= {eflags[31:8], R[0][15], R[0][14], 1'b0, R[0][12], 1'b0, R[0][10], 1'b1, R[0][8]};
                            8'h9f: R[0][15:8] <= {eflags[7:6], 1'b0, eflags[4], 1'b0, eflags[2], 1'b1, eflags[0]};
                            8'hf5: eflags[0] <= !eflags[0];
                            8'hf8: eflags[0] <= 0;
                            8'hf9: eflags[0] <= 1;
                            // CLI and STI reach the virtual flag when CR4.VME or CR4.PVI let them run below IOPL.
                            8'hfa: if (pe && cpl > iopl) eflags[19] <= 0; else eflags[9] <= 0;
                            8'hfb: if (pe && cpl > iopl) eflags[19] <= 1; else eflags[9] <= 1;
                            8'hfc: eflags[10] <= 0;
                            8'hd6: R[0][7:0] <= {8{eflags[0]}};
                            default: eflags[10] <= 1;
                        endcase
                        finish(seq_eip);
                    end
                    C_CONV: begin
                        if (d_two) R[d_op[2:0]] <= {R[d_op[2:0]][7:0], R[d_op[2:0]][15:8], R[d_op[2:0]][23:16], R[d_op[2:0]][31:24]};
                        else if (d_op == 8'h98) begin
                            if (d_osz) R[0] <= sx16(R[0][15:0]);
                            else R[0][15:0] <= {{8{R[0][7]}}, R[0][7:0]};
                        end else begin
                            if (d_osz) R[2] <= {32{R[0][31]}};
                            else R[2][15:0] <= {16{R[0][15]}};
                        end
                        finish(seq_eip);
                    end
                    C_XLAT: begin
                        logic [31:0] o;
                        o = d_asz ? R[3] + {24'b0, R[0][7:0]} : {16'b0, R[3][15:0] + {8'b0, R[0][7:0]}};
                        case (k)
                            0: begin
                                if (!seg_ok(str_seg, o, 1, 0)) raise_seg(str_seg);
                                else mreq(0, 0, sbase[str_seg] + o, 0);
                            end
                            default: begin
                                R[0][7:0] <= m_rd[7:0];
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_NOP: finish(seq_eip);
                    // HALT special cycle, then stop (Intel 241428-003 table 6-9).
                    C_HLT: if (sp_done) begin sp_req <= 0; finish(seq_eip); end
                           else begin sp_req <= 1; sp_be_n <= 8'hfb; end
                    C_CACHE: case (k)
                        // Invalidate both caches, writing back first for WBINVD, then
                        // the write-back (WBINVD) and flush special cycles.
                        0: if (cache_flush_done) begin
                            cache_flush_req <= 0;
                            k <= d_op[0] ? 7'd1 : 7'd2;
                        end else begin
                            cache_flush_req <= 1;
                            cache_flush_wb <= d_op[0];
                        end
                        1: if (sp_done) begin sp_req <= 0; k <= 2; end
                           else begin sp_req <= 1; sp_be_n <= 8'hf7; end
                        default: if (sp_done) begin sp_req <= 0; smc <= 1; finish(seq_eip); end
                                 else begin sp_req <= 1; sp_be_n <= 8'hfd; end
                    endcase
                    C_IO: begin
                        logic [15:0] p;
                        p = d_op[3] ? R[2][15:0] : {8'b0, d_imm[7:0]};
                        if (k == 0) begin
                            if (pe && (cpl > iopl || vm) && !io_ok) io_check(p, nb);
                            else begin
                                iorq(d_op[1], sz, p, R[0], 1'b1);
                                n_eip <= seq_eip;
                            end
                        end
                    end
                    C_MOVSEG, C_LXS: begin
                        logic [2:0] s;
                        logic [31:0] o;
                        if (cls == C_MOVSEG) s = rf;
                        else if (d_two) s = d_op == 8'hb2 ? 3'(SS) : d_op == 8'hb4 ? 3'(FS) : 3'(GS);
                        else s = d_op[0] ? 3'(DS) : 3'(ES);
                        o = d_asz ? ea_off : {16'b0, ea_off[15:0]};
                        case (k)
                            0: begin
                                if (cls == C_MOVSEG && !memop) begin
                                    t1 <= R[rm];
                                    k <= 2;
                                end else if (!seg_ok(ea_seg, o, cls == C_LXS ? (d_osz ? 3'd6 : 3'd4) : 3'd2, 0)) raise_seg(ea_seg);
                                else mreq(0, cls == C_LXS ? osz : 2'd1, sbase[ea_seg] + o, 0);
                            end
                            1: begin
                                if (cls == C_LXS) begin
                                    t0 <= m_rd & szmask(osz);
                                    mreq(0, 1, sbase[ea_seg] + o + {29'b0, osz, 1'b0}, 0);
                                end else begin
                                    t1 <= m_rd;
                                    k <= 2;
                                end
                            end
                            2: begin
                                logic [15:0] v;
                                v = (cls == C_LXS || memop) ? m_rd[15:0] : t1[15:0];
                                if (cls == C_MOVSEG && !memop) v = t1[15:0];
                                k <= 3;
                                load_seg(s == SS ? K_STACK : K_DATA, s, v);
                            end
                            default: begin
                                if (cls == C_LXS) rset(osz, rf, t0);
                                finish(seq_eip);
                            end
                        endcase
                    end
                    C_BCD: begin
                        // Intel 241430-004 DAA, DAS, AAA, AAS, AAM and AAD.
                        logic [7:0] al, ah;
                        logic c, a;
                        logic [31:0] f;
                        al = R[0][7:0];
                        ah = R[0][15:8];
                        c = eflags[0];
                        a = eflags[4];
                        f = eflags;
                        case (d_op)
                            8'h27, 8'h2f: begin
                                logic [7:0] old;
                                old = al;
                                if (al[3:0] > 9 || a) begin
                                    al = d_op == 8'h27 ? al + 8'd6 : al - 8'd6;
                                    a = 1;
                                end else a = 0;
                                if (old > 8'h99 || c) begin
                                    al = d_op == 8'h27 ? al + 8'h60 : al - 8'h60;
                                    c = 1;
                                end else c = d_op == 8'h2f && a && old < 8'd6;   // DAS: borrow of AL - 6
                                f[0] = c; f[4] = a; f[6] = al == 0; f[7] = al[7]; f[2] = ~^al;
                                R[0][7:0] <= al;
                            end
                            8'h37, 8'h3f: begin
                                if (al[3:0] > 9 || a) begin
                                    // Intel: AH also takes the carry or borrow out of AL.
                                    ah = d_op == 8'h37 ? ah + 8'd1 + {7'b0, al > 8'hf9} : ah - 8'd1 - {7'b0, al < 8'd6};
                                    al = d_op == 8'h37 ? al + 8'd6 : al - 8'd6;
                                    a = 1; c = 1;
                                end else begin a = 0; c = 0; end
                                f[0] = c; f[4] = a;
                                R[0][15:0] <= {ah, al & 8'h0f};
                            end
                            8'hd4: begin
                                if (d_imm[7:0] == 0) stop_now = 1;
                                else begin
                                    ah = al / d_imm[7:0];
                                    al = al % d_imm[7:0];
                                    f[6] = al == 0; f[7] = al[7]; f[2] = ~^al;
                                    R[0][15:0] <= {ah, al};
                                end
                            end
                            default: begin
                                al = al + ah * d_imm[7:0];
                                f[6] = al == 0; f[7] = al[7]; f[2] = ~^al;
                                R[0][15:0] <= {8'h00, al};
                            end
                        endcase
                        if (stop_now) raise(8'd0, 32'd0);           // AAM 0
                        else begin
                            eflags <= f;
                            finish(seq_eip);
                        end
                    end
                    C_WAIT: begin
                        // QEMU: #NM when CR0.MP and CR0.TS, then helper_fwait (#MF if ES and CR0.NE).
                        if (cr0[1] && cr0[3]) raise(8'd7, 32'd0);
                        else if (!fpu_idle) ;
                        else if (fp_hold) fp_error();
                        else finish(seq_eip);
                    end
                    C_FPU: begin
                        logic [31:0] o, lin, p;
                        o = d_asz ? ea_off : {16'b0, ea_off[15:0]};
                        lin = sbase[ea_seg] + o;
                        // FRSTOR/FNSAVE register image i
                        p = lin + (d_osz ? 32'd28 : 32'd14) + 32'd10 * {29'b0, fi};
                        if (k == 0) begin
                            // ESC with CR0.EM or CR0.TS: #NM before any transfer.
                            if (cr0[2] || cr0[3]) raise(8'd7, 32'd0);
                            // The FPU pipeline and a division in the background finish first.
                            else if (!fpu_idle) ;
                            else if (fpu_ud) raise(8'd6, 32'd0);
                            else if (fpu_unsup) raise(8'd6, 32'd0);           // FCMOV, FCOMI: P6
                            else if (fp_hold) fp_error();
                            else if (!memop) begin
                                fgo <= 1;
                                k <= 50;
                            end else if (!seg_ok(ea_seg, o, f_bytes, f_st != 0 || f_env == FE_STENV || f_env == FE_SAVE))
                                raise_seg(ea_seg);
                            else if (f_env == FE_LDENV || f_env == FE_RSTOR) mreq(0, 1, lin, 0);
                            else if (f_ld == 8 || f_ld == 10) mreq8(0, lin, 0);
                            else if (f_ld == 11) mreq(0, 0, lin + 32'd8, 0);
                            else if (f_ld != 0) mreq(0, f_ld == 4 ? 2'd2 : 2'd1, lin, 0);
                            else begin fgo <= 1; k <= 50; end
                        end else if (k < 50) begin
                            // Loads
                            if (f_ld == 11) begin
                                // FBLD: bytes 8 down to 0, then the sign byte 9
                                if (k <= 9) begin
                                    fmval[8 * (9 - k) +: 8] <= m_rd[7:0];
                                    mreq(0, 0, k == 9 ? lin + 32'd9 : lin + 32'd8 - {25'b0, k}, 0);
                                end else begin
                                    fmval[79:72] <= m_rd[7:0];
                                    fgo <= 1; k <= 50;
                                end
                            end else if (f_ld == 10) begin
                                if (k == 1) begin fq <= {m_rd_hi, m_rd}; mreq(0, 1, lin + 32'd8, 0); end
                                else begin fmval <= {m_rd[15:0], fq}; fgo <= 1; k <= 50; end
                            end else if (f_ld != 0) begin
                                fmval <= {16'b0, m_rd_hi, m_rd};
                                fgo <= 1; k <= 50;
                            end else case (k)
                                // FLDENV/FRSTOR: FCW, FSW, tag word (QEMU do_fldenv), registers
                                1: begin
                                    fenv_wr <= 1; fenv_widx <= 0; fenv_wdata <= m_rd;
                                    mreq(0, 1, lin + (d_osz ? 32'd4 : 32'd2), 0);
                                end
                                2: begin t0 <= m_rd; mreq(0, 1, lin + (d_osz ? 32'd8 : 32'd4), 0); end
                                3: begin fenv_wr <= 1; fenv_widx <= 1; fenv_wdata <= t0; k <= 4; end
                                4: begin
                                    fenv_wr <= 1; fenv_widx <= 2; fenv_wdata <= m_rd;
                                    fi <= 0;
                                    if (!FP_REF) k <= 9;
                                    else if (f_env == FE_RSTOR) k <= 5;
                                    else begin fgo <= 1; k <= 50; end
                                end
                                5: mreq8(0, p, 0);
                                6: begin fq <= {m_rd_hi, m_rd}; mreq(0, 1, p + 32'd8, 0); end
                                7: begin
                                    fst_wr <= 1; fst_widx <= fi; fst_wdata <= {m_rd[15:0], fq};
                                    if (fi == 7) k <= 8;
                                    else begin fi <= fi + 1'b1; k <= 5; end
                                end
                                // Instruction and operand pointers (Unicorn ignores them)
                                9: mreq(0, d_osz ? 2'd2 : 2'd1, lin + (d_osz ? 32'd12 + {27'b0, fi, 2'b0} : 32'd6 + {28'b0, fi, 1'b0}), 0);
                                10: begin
                                    fenv_wr <= 1; fenv_widx <= fi + 3'd3; fenv_wdata <= m_rd;
                                    if (fi != 3) begin fi <= fi + 1'b1; k <= 9; end
                                    else begin
                                        fi <= 0;
                                        if (f_env == FE_RSTOR) k <= 5;
                                        else begin fgo <= 1; k <= 50; end
                                    end
                                end
                                default: begin fgo <= 1; k <= 50; end
                            endcase
                        end else if (k == 50) begin
                            if (fpu_done) begin
                                fi <= 0;
                                if (memop && ((f_st != 0 && !fpu_nostore) || f_env == FE_STENV || f_env == FE_SAVE)) k <= 51;
                                else fpu_end(o);
                            end
                        end else if (f_st == 10) begin
                            if (k == 51) mreq8(1, lin, fpu_sval[63:0]);
                            else if (k == 52) mreq(1, 1, lin + 32'd8, {16'b0, fpu_sval[79:64]});
                            else fpu_end(o);
                        end else if (f_st == 11) begin
                            // FBSTP: sign byte 9, then bytes 0 to 8 (QEMU helper_fbst_ST0)
                            if (k == 51) mreq(1, 0, lin + 32'd9, {24'b0, fpu_sval[79:72]});
                            else if (k <= 60) mreq(1, 0, lin + {25'b0, k} - 32'd52, {24'b0, fpu_sval[8 * (k - 52) +: 8]});
                            else fpu_end(o);
                        end else if (f_st != 0) begin
                            if (k == 51) begin
                                if (f_st == 8) mreq8(1, lin, fpu_sval[63:0]);
                                else mreq(1, f_st == 4 ? 2'd2 : 2'd1, lin, fpu_sval[31:0]);
                            end else fpu_end(o);
                        end else begin
                            // FNSTENV/FNSAVE: seven environment fields, then ST(0..7)
                            if (k <= 57) begin
                                if (d_osz) mreq(1, 2, lin + 32'd4 * {25'b0, k - 7'd51}, fpu_env_rd);
                                else mreq(1, 1, lin + 32'd2 * {25'b0, k - 7'd51}, fpu_env_rd);
                            end else if (f_env == FE_STENV) fpu_end(o);
                            else if (k == 58) mreq8(1, p, fpu_st_rd[63:0]);
                            else if (k == 59) mreq(1, 1, p + 32'd8, {16'b0, fpu_st_rd[79:64]});
                            else if (fi == 7) fpu_end(o);
                            else begin fi <= fi + 1'b1; k <= 58; end
                        end
                    end
                    C_SYS: begin
                        logic [31:0] o, lin;
                        o = d_asz ? ea_off : {16'b0, ea_off[15:0]};
                        lin = sbase[ea_seg] + o;
                        case (d_op)
                            8'h30: begin
                                // WRMSR. The machine check registers are read only.
                                case (R[1])
                                    32'h0e: tr12 <= R[0][3:0];
                                    32'h10, 32'h11, 32'h12, 32'h13: msr_we <= 1;
                                    default: ;
                                endcase
                                if (msr_ok) finish(seq_eip);
                                else raise(8'd13, 32'd0);
                            end
                            8'h32: begin
                                if (!msr_ok) raise(8'd13, 32'd0);
                                else begin
                                    R[2] <= 0;
                                    case (R[1])
                                        32'h00: R[0] <= mca;
                                        32'h01: begin R[0] <= {27'b0, mct}; mct[0] <= 0; end
                                        32'h0e: R[0] <= {28'b0, tr12};
                                        32'h10: begin R[0] <= tsc[31:0]; R[2] <= tsc[63:32]; end
                                        32'h11: R[0] <= cesr;
                                        default: begin
                                            R[0] <= ctr[R[1][0]][31:0];
                                            R[2] <= {24'b0, ctr[R[1][0]][39:32]};
                                        end
                                    endcase
                                    finish(seq_eip);
                                end
                            end
                            8'haa: begin
                                k <= 0;
                                si <= 0;
                                state <= SMMOUT;
                            end
                            8'h31: begin
                                // RDTSC: #GP at CPL > 0 with CR4.TSD. ASSUMPTION (spec.md): the
                                // counter is the number of instructions retired before this one.
                                if (pe && cpl != 0 && cr4[2]) raise(8'd13, 32'd0);
                                else begin
                                    R[0] <= tsc[31:0]; R[2] <= tsc[63:32];
                                    finish(seq_eip);
                                end
                            end
                            8'h00: begin
                                // SLDT, STR, LLDT
                                case (k)
                                    0: begin
                                        if (rf == 2 || rf == 4 || rf == 5) begin
                                            if (memop) begin
                                                if (!seg_ok(ea_seg, o, 2, 0)) raise_seg(ea_seg);
                                                else mreq(0, 1, lin, 0);
                                            end else begin m_rd <= R[rm]; k <= 1; end
                                        end else if (rf == 3) begin
                                            if (memop) begin
                                                if (!seg_ok(ea_seg, o, 2, 0)) raise_seg(ea_seg);
                                                else mreq(0, 1, lin, 0);
                                            end else begin m_rd <= R[rm]; k <= 1; end
                                        end else if (memop) begin
                                            if (!seg_ok(ea_seg, o, 2, 1)) raise_seg(ea_seg);
                                            else mreq(1, 1, lin, {16'b0, rf == 1 ? tr_sel : ldtr});
                                        end else begin
                                            rset(osz, rm, {16'b0, rf == 1 ? tr_sel : ldtr});
                                            k <= 3;
                                        end
                                    end
                                    2: if (rf == 4 || rf == 5) begin
                                        // VERR, VERW
                                        logic [7:0] a;
                                        logic good;
                                        a = dhi[15:8];
                                        good = (dhi | dlo) != 0 && a[4] &&
                                               (rf == 4 ? !a[3] || a[1] : !a[3] && a[1]) &&
                                               ((a[3] && a[2]) || (a[6:5] >= cpl && a[6:5] >= dsel[1:0]));
                                        eflags[6] <= good;
                                        finish(seq_eip);
                                    end else finish(seq_eip);
                                    1: begin
                                        if (rf == 4 || rf == 5) begin
                                            k <= 2;
                                            load_seg(K_PROBE, 0, m_rd[15:0]);
                                        end else if (rf == 3) begin
                                            k <= 3;
                                            load_seg(K_TSS, 0, m_rd[15:0]);
                                        end else if (rf == 2) begin
                                            if (m_rd[15:2] == 0) begin
                                                ldtr <= m_rd[15:0];
                                                ldtr_base <= 0;
                                                ldtr_limit_r <= 0;
                                                k <= 3;
                                            end else begin
                                                k <= 2;
                                                load_seg(K_LDT, 0, m_rd[15:0]);
                                            end
                                        end else finish(seq_eip);
                                    end
                                    default: finish(seq_eip);
                                endcase
                            end
                            8'h01: begin
                                // SGDT, SIDT, LGDT, LIDT, SMSW, LMSW
                                case (k)
                                    0: begin
                                        if (rf == 4 && !memop) begin
                                            rset(osz, rm, cr0);
                                            k <= 3;
                                        end else if (rf == 6 && !memop) begin
                                            cr0[3:0] <= (cr0[3:0] & 4'b0001) | R[rm][3:0];
                                            k <= 3;
                                        end else if (rf == 7) begin
                                            // INVLPG: drop the page's translation; refetch after it.
                                            tlb_flush_page <= 1;
                                            tlb_flush_addr <= lin;
                                            smc <= 1;
                                            k <= 3;
                                        end else if (!seg_ok(ea_seg, o, rf < 4 ? 3'd6 : 3'd2, rf < 2 || rf == 4)) raise_seg(ea_seg);
                                        else case (rf)
                                            0: mreq(1, 1, lin, {16'b0, gdtr_limit});
                                            1: mreq(1, 1, lin, {16'b0, idtr_limit});
                                            2, 3, 6: mreq(0, 1, lin, 0);
                                            default: mreq(1, 1, lin, cr0);
                                        endcase
                                    end
                                    1: begin
                                        t0 <= m_rd;
                                        case (rf)
                                            0: mreq(1, 2, lin + 32'd2, d_osz ? gdtr_base : {8'b0, gdtr_base[23:0]});
                                            1: mreq(1, 2, lin + 32'd2, d_osz ? idtr_base : {8'b0, idtr_base[23:0]});
                                            2, 3: mreq(0, 2, lin + 32'd2, 0);
                                            6: begin cr0[3:0] <= (cr0[3:0] & 4'b0001) | m_rd[3:0]; k <= 3; end
                                            default: k <= 3;
                                        endcase
                                    end
                                    2: begin
                                        if (rf == 2) begin
                                            gdtr_limit <= t0[15:0];
                                            gdtr_base <= d_osz ? m_rd : {8'b0, m_rd[23:0]};
                                        end else if (rf == 3) begin
                                            idtr_limit <= t0[15:0];
                                            idtr_base <= d_osz ? m_rd : {8'b0, m_rd[23:0]};
                                        end
                                        k <= 3;
                                    end
                                    default: finish(seq_eip);
                                endcase
                            end
                            8'h02, 8'h03: begin
                                // LAR and LSL: type and, except for conforming code, privilege checks.
                                case (k)
                                    0: begin
                                        if (memop) begin
                                            if (!seg_ok(ea_seg, o, 2, 0)) raise_seg(ea_seg);
                                            else mreq(0, 1, lin, 0);
                                        end else begin m_rd <= R[rm]; k <= 1; end
                                    end
                                    1: begin k <= 2; load_seg(K_PROBE, 0, m_rd[15:0]); end
                                    default: begin
                                        logic okd;
                                        logic [4:0] t;
                                        t = dhi[12:8];
                                        okd = (dhi | dlo) != 0 && (t[4] || (d_op == 8'h02 ?
                                               (t == 1 || t == 2 || t == 3 || t == 4 || t == 5 || t == 9 || t == 11 || t == 12) :
                                               (t == 1 || t == 2 || t == 3 || t == 9 || t == 11)));
                                        if (t[4:2] != 3'b111 && (dhi[14:13] < cpl || dhi[14:13] < dsel[1:0])) okd = 0;
                                        eflags[6] <= okd;
                                        if (okd) rset(osz, rf, d_op == 8'h02 ? dhi & 32'h00f0ff00 : desc_limit);
                                        finish(seq_eip);
                                    end
                                endcase
                            end
                            8'h06: begin cr0[3] <= 0; finish(seq_eip); end
                            8'h20: begin
                                rset(2, rm, rf == 0 ? cr0 : rf == 2 ? cr2 : rf == 3 ? cr3 : cr4);
                                finish(seq_eip);
                            end
                            8'h22: begin
                                // CR0, CR3 and CR4 writes flush the TLB and refetch (QEMU
                                // cpu_x86_update_cr0/3/4). CR0.ET reads as 1.
                                // #GP(0): PG without PE, NW without CD, reserved CR4 bits (PAE is P6).
                                if ((rf == 0 && bad_cr0(R[rm])) || (rf == 4 && bad_cr4(R[rm]))) raise(8'd13, 32'd0);
                                else begin
                                    if (rf == 0) cr0 <= R[rm] | 32'h10;
                                    else if (rf == 2) cr2 <= R[rm];
                                    else if (rf == 3) cr3 <= R[rm];
                                    else cr4 <= R[rm];
                                    if (rf != 2) begin
                                        tlb_flush <= 1;
                                        smc <= 1;
                                    end
                                    finish(seq_eip);
                                end
                            end
                            // General detect: DR7.GD makes any debug register access a fault.
                            8'h21: if (dr[7][13]) begin raise(8'd1, 32'd0); dr[6][13] <= 1; end
                            else begin
                                rset(2, rm, dr[rf[2] ? {2'b11, rf[0]} : rf]);
                                finish(seq_eip);
                            end
                            8'h23: if (dr[7][13]) begin raise(8'd1, 32'd0); dr[6][13] <= 1; end
                            else begin
                                case (rf[2] ? {2'b11, rf[0]} : rf)
                                    3'd6, 3'd4: dr[6] <= (R[rm] & 32'h0000e00f) | 32'hffff0ff0;
                                    3'd7, 3'd5: dr[7] <= (R[rm] & 32'hffff23ff) | 32'h400;
                                    default: dr[rf] <= R[rm];
                                endcase
                                finish(seq_eip);
                            end
                            default: begin
                                // CPUID leaves 0 and 1, as reported by the reference oracle
                                // (Intel 241430-004 pp. 25-73/74, SX948 D1 signature).
                                if (R[0] == 0) begin
                                    R[0] <= 1; R[3] <= 32'h756e6547; R[1] <= 32'h6c65746e; R[2] <= 32'h49656e69;
                                    finish(seq_eip);
                                end else begin   // leaf 1, also for inputs past the maximum
                                    R[0] <= 32'h517; R[3] <= 0; R[1] <= 0; R[2] <= 32'h1bf | {22'b0, HAS_APIC, 9'b0};
                                    finish(seq_eip);
                                end
                            end
                        endcase
                    end
                    default: halt_stop();
                    endcase
                end
            end
            default: state <= STOP;
            endcase
            // Single step: a trap after an instruction that began with TF set,
            // unless it loaded SS or entered an interrupt handler.
            if (retire_u && tf0 && !in_int && !tswitched &&
                !((cls == C_MOVSEG && rf == SS) || (cls == C_POPSEG && !d_two && d_op[5:3] == SS))) db_step <= 1;
            if (state == EXEC && io_req && io_ready) data_bp({16'b0, io_port}, {1'b0, io_sz}, 2'd2);
            db_seen <= db_hit;
            nmi_q <= nmi; smi_q <= smi_n; init_q <= init; flush_q <= flush_n;
            if (nmi && !nmi_q) nmi_pend <= 1;
            if (!smi_n && smi_q) smi_pend <= 1;
            if (init && !init_q) init_pend <= 1;
            if (!flush_n && flush_q) flush_pend <= 1;
            if (mc_set && !mct[0]) begin
                mca <= mc_addr;
                mct <= {mc_type, 1'b1};
            end
            if (mc_set && cr4[6]) mc_pend <= 1;
            // Far indirect: the return CS:IP is captured before the descriptor phase.
            if (state == EXEC && !in_int && cls == C_RM && rk == R_FARM && k == 0) t3 <= sel[CS];
            if (state == EXEC && !in_int && cls == C_RM && rk == R_FARM && k == 0) t2 <= seq_eip;
        end
    end
    assign esp_hack = (state == EXEC && cls == C_RM && rk == R_POPM && k == 1) ? {29'b0, osz, 1'b0} : 32'd0;
endmodule
/* verilator lint_on WIDTHEXPAND */
/* verilator lint_on UNUSEDSIGNAL */
