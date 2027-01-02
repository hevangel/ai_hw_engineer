// TI TMS390Z50 (SuperSPARC / Viking) — SPARC V8 Integer Unit + Viking SRMMU
// Architectural M1 model (SuperSPARC 3.x STP1020PGA default):
//   - PSR.impl = 4'h4 (TI), PSR.ver = PSR_VER (default 4'h0), NWINDOWS = 8 (136 regs)
//   - Full SPARC V8 IU (iterative 32-cycle UMUL/SMUL, 64-cycle UDIV/SDIV, STBAR, FLUSH, RDASR/WRASR)
//   - Integrated Viking SRMMU: 36-bit physical address bus (bus_addr[35:0]), 65,536 contexts,
//     MCR[31:24]=8'h01, MCR.MBM/MCR.BM Boot Mode, 3-level table walk (16 MB/256 KB/4 KB),
//     R/M updates, SFSR clear-on-read + OW, MCR.NF data no-fault, ASI 0x03/0x04/0x20..0x2F
//   - Viking control/debug ASIs: 0x36/0x37 (cache flash clear), 0x38 (BP regs, LDA/STA/LDDA/STDA),
//     0x39 (DCDR stub), 0x49..0x4B (counter BP regs), 0x4C (Breakpoint Action register)
//
// ASSUMPTION-01: Synchronous trap while ET==0 enters sticky error_mode until reset.
// ASSUMPTION-02: Single-issue multi-cycle synchronous request/ready bus (no 3-wide superscalar timing).
// ASSUMPTION-03: LDD/STD issue two 32-bit transfers; SWAP/LDSTUB translate with is_write=1 then hold bus_lock.
// ASSUMPTION-04: WRPSR with new CWP >= NWINDOWS raises TT_ILLEGAL_INST (8'h02).
// ASSUMPTION-05: Ticc trap number is (rs1 + (i ? imm7 : rs2)) & 7'h7F.
// ASSUMPTION-06: No hardware TLB, L1 cache arrays, or MXCC L2; ASI 0x03 flush and 0x36/0x37 are no-ops; 0x39 reads 0.
// ASSUMPTION-07: ASI 0x38 32-bit LDA/STA accesses bits [31:0]; 64-bit LDDA/STDA accesses full 36-bit regs big-endian.
// ASSUMPTION-08: MCR.MBM defaults to MBUS_MODE=1 and MCR.BM defaults to BOOT_MODE_RESET=0; both writable via ASI 0x04.
// ASSUMPTION-09: Breakpoint regs (ASI 0x38, 0x49..0x4C) store values and clear bp_stat on read without live trap injection.

module tms390z50_core #(
    parameter int         NWINDOWS        = 8,
    parameter logic [3:0] PSR_VER         = 4'h0,
    parameter bit         MBUS_MODE       = 1'b1,
    parameter bit         BOOT_MODE_RESET = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,

    // Synchronous big-endian 36-bit physical transaction bus
    output logic        bus_req,
    output logic        bus_we,
    output logic        bus_lock,
    output logic [7:0]  bus_asi,
    output logic [35:0] bus_addr,
    output logic [31:0] bus_wdata,
    output logic [3:0]  bus_be,
    input  logic        bus_ready,
    input  logic [31:0] bus_rdata,
    input  logic        bus_err,

    // External interrupt request level (0 = none, 1..15 = level)
    input  logic [3:0]  irl,

    // Status & architectural retire trace outputs
    output logic        error_mode,
    output logic        retire_valid,
    output logic [31:0] retire_pc,
    output logic [31:0] retire_inst,
    output logic        retire_trap,
    output logic [7:0]  retire_tt,
    output logic [31:0] dbg_psr,
    output logic [31:0] dbg_wim,
    output logic [31:0] dbg_tbr,
    output logic [31:0] dbg_y,
    output logic [31:0] dbg_mcr,
    output logic [31:0] dbg_sfsr,
    output logic [31:0] dbg_sfar
);
`include "tms390z50_defs.svh"

    localparam int WIM_IDX_W = $clog2(NWINDOWS);

    typedef enum logic [4:0] {
        S_FETCH,
        S_EXEC,
        S_MULDIV,
        S_MEM_RD,
        S_MEM_WR,
        S_MEM2_RD,
        S_LDD_WB,
        S_MEM2_WR,
        S_INT_STDA,
        S_PTW_L0,
        S_PTW_L1,
        S_PTW_L2,
        S_PTW_L3,
        S_PTW_UPD,
        S_PROBE_L0,
        S_PROBE_L1,
        S_PROBE_L2,
        S_PROBE_L3,
        S_TRAP1,
        S_TRAP2
    } state_t;

    state_t state;

    // Architectural CPU registers
    logic [31:0] pc, npc;
    logic [31:0] inst_reg;
    logic        annul;
    logic        fetch_pa_valid;
    logic [31:0] y_reg;
    logic [3:0]  icc;
    logic        ec, ef;
    logic [3:0]  pil;
    logic        s_mode, ps_mode, et;
    logic [4:0]  cwp;
    logic [NWINDOWS-1:0] wim;
    logic [19:0] tba;
    logic [7:0]  tbr_tt;
    logic        error_r;

    // Viking SRMMU registers
    logic [23:0] mcr_lo;
    logic [31:0] ctpr;
    logic [31:0] ctxr;
    logic [31:0] sfsr;
    logic [31:0] sfar;
    logic [31:0] trcr;

    // Viking breakpoint & action registers (ASI 0x38, 0x49..0x4C)
    logic [35:0] bp_val;
    logic [35:0] bp_mask;
    logic [6:0]  bp_ctl;
    logic [3:0]  bp_stat;
    logic [31:0] bp_ctrv;
    logic [1:0]  bp_ctrc;
    logic [1:0]  bp_ctrs;
    logic [12:0] bp_action;

    // Trap context latches
    logic [31:0] trap_pc_r;
    logic [31:0] trap_npc_r;
    logic [31:0] trap_inst_r;

    // Mul/div control latches
    logic [4:0]  md_rd_r;
    logic        md_is_div_r;
    logic        md_wr_cc_r;

    // Memory operation latches (36-bit physical address)
    logic [35:0] mem_addr_r;
    logic [7:0]  mem_asi_r;
    logic [31:0] mem_wdata_r;
    logic [3:0]  mem_be_r;
    logic [4:0]  mem_rd_r;
    logic [5:0]  mem_op3_r;
    logic        mem_lock_r;
    logic [31:0] mem_rd_hi_r;
    logic [31:0] mem_rd_lo_r;
    logic [31:0] mem_st_lo_r;

    // PTW / Probe latches (36-bit physical addresses)
    logic [31:0] ptw_va_r;
    logic [35:0] ptw_pa_r;
    logic [35:0] ptw_bus_addr_r;
    logic [35:0] ptw_pte_addr_r;
    logic [31:0] ptw_pte_r;
    logic        ptw_is_exec_r;
    logic        ptw_is_write_r;
    logic        ptw_is_super_r;
    logic [3:0]  probe_type_r;

    // Assembled CSR views
    logic [31:0] psr_val, wim_val, tbr_val, mcr_val;
    assign psr_val    = {TMS390Z50_IMPL, PSR_VER, icc, 6'b0, ec, ef, pil, s_mode, ps_mode, et, cwp};
    assign wim_val    = {{(32-NWINDOWS){1'b0}}, wim};
    assign tbr_val    = {tba, tbr_tt, 4'b0000};
    assign mcr_val    = {TMS390Z50_MMU_IMPLVER, mcr_lo};

    assign error_mode = error_r;
    assign dbg_psr    = psr_val;
    assign dbg_wim    = wim_val;
    assign dbg_tbr    = tbr_val;
    assign dbg_y      = y_reg;
    assign dbg_mcr    = mcr_val;
    assign dbg_sfsr   = sfsr;
    assign dbg_sfar   = sfar;

    // CWP helpers
    logic [4:0] dec_cwp, inc_cwp;
    assign dec_cwp = (cwp == 5'd0) ? (NWINDOWS[4:0] - 5'd1) : (cwp - 5'd1);
    assign inc_cwp = (cwp == (NWINDOWS[4:0] - 5'd1)) ? 5'd0 : (cwp + 5'd1);

    // Instruction decode
    logic [1:0]  op;
    logic [4:0]  rd, rs1, rs2;
    logic [2:0]  op2;
    logic [5:0]  op3;
    logic        i_bit, a_bit;
    logic [3:0]  cond;
    logic [21:0] imm22;
    logic [29:0] disp30;
    logic [7:0]  asi_field;
    logic [31:0] simm13;
    logic [31:0] rs1_val, rs2_val, rd_val, op2_val;
    logic [31:0] eff_addr;
    logic [31:0] wr_xor_val;
    logic [6:0]  ticc_num;
    logic        cond_taken;
    logic        is_alt;
    logic        is_muldiv;
    logic        is_atomic_op;
    logic        is_store_op;
    logic        is_std_asi;
    logic        is_bypass_asi;
    logic        is_mmureg_op;
    logic        is_flushprobe_op;
    logic        is_cache_flclear;
    logic        is_bpreg_op;
    logic        is_dcdr_op;
    logic        is_bpctr_op;
    logic        is_action_op;
    logic [7:0]  tmp_asi;
    logic [3:0]  st_be;
    logic [31:0] st_wdata;
    logic [3:0]  ld_be;
    logic [35:0] l0_ptw_addr;
    logic [35:0] no_mmu_fetch_pa;
    logic [31:0] mmu_reg_rdata;
    logic [31:0] bpreg_lo_rdata;
    logic [31:0] bpreg_hi_rdata;
    logic [31:0] viking_asi_rdata;
    logic [31:0] probe_va;

    assign op        = inst_reg[31:30];
    assign rd        = inst_reg[29:25];
    assign op2       = inst_reg[24:22];
    assign op3       = inst_reg[24:19];
    assign rs1       = inst_reg[18:14];
    assign i_bit     = inst_reg[13];
    assign rs2       = inst_reg[4:0];
    assign a_bit     = inst_reg[29];
    assign cond      = inst_reg[28:25];
    assign imm22     = inst_reg[21:0];
    assign disp30    = inst_reg[29:0];
    assign asi_field = inst_reg[12:5];
    assign simm13    = {{19{inst_reg[12]}}, inst_reg[12:0]};

    assign op2_val    = i_bit ? simm13 : rs2_val;
    assign eff_addr   = rs1_val + op2_val;
    assign wr_xor_val = rs1_val ^ op2_val;
    assign ticc_num   = (rs1_val[6:0] + (i_bit ? inst_reg[6:0] : rs2_val[6:0])) & 7'h7F;
    assign cond_taken = eval_icc(cond, icc);

    assign is_alt           = op3[4];
    assign tmp_asi          = is_alt ? asi_field : (s_mode ? ASI_SUPER_DATA : ASI_USER_DATA);
    assign is_std_asi       = (tmp_asi == ASI_USER_INST) || (tmp_asi == ASI_SUPER_INST) ||
                              (tmp_asi == ASI_USER_DATA) || (tmp_asi == ASI_SUPER_DATA);
    assign is_bypass_asi    = (tmp_asi[7:4] == 4'h2);
    assign is_mmureg_op     = is_alt && (asi_field == ASI_M_MMUREGS);
    assign is_flushprobe_op = is_alt && (asi_field == ASI_M_FLUSH_PROBE);
    assign is_cache_flclear = is_alt && ((asi_field == ASI_M_IC_FLCLEAR) || (asi_field == ASI_M_DC_FLCLEAR));
    assign is_bpreg_op      = is_alt && (asi_field == ASI_M_BPREG);
    assign is_dcdr_op       = is_alt && (asi_field == ASI_M_DCDR);
    assign is_bpctr_op      = is_alt && ((asi_field == ASI_M_BPCTRV) || (asi_field == ASI_M_BPCTRC) ||
                                         (asi_field == ASI_M_BPCTRS));
    assign is_action_op     = is_alt && (asi_field == ASI_M_ACTION);
    assign is_muldiv        = (op3 == OP3_UMUL)   || (op3 == OP3_UMULCC) ||
                              (op3 == OP3_SMUL)   || (op3 == OP3_SMULCC) ||
                              (op3 == OP3_UDIV)   || (op3 == OP3_UDIVCC) ||
                              (op3 == OP3_SDIV)   || (op3 == OP3_SDIVCC);
    assign is_atomic_op     = (op3 == OP3_LDSTUB) || (op3 == OP3_LDSTUBA) ||
                              (op3 == OP3_SWAP)   || (op3 == OP3_SWAPA);
    assign is_store_op      = (op3 == OP3_ST)     || (op3 == OP3_STA)     ||
                              (op3 == OP3_STB)    || (op3 == OP3_STBA)    ||
                              (op3 == OP3_STH)    || (op3 == OP3_STHA)    ||
                              (op3 == OP3_STD)    || (op3 == OP3_STDA);

    assign l0_ptw_addr     = {ctpr[31:0], 4'b0000} + {18'd0, ctxr[15:0], 2'b00};
    assign no_mmu_fetch_pa = mcr_lo[VIKING_MCR_BM] ? {8'hFF, pc[27:0]} : {4'h0, pc};
    assign probe_va        = {eff_addr[31:12], 12'd0};

    // Interrupt pending
    logic irq_pending;
    assign irq_pending = et && ((irl == 4'hF) || (irl > pil));

    // Register file instance (3R1W, NWINDOWS=8 -> 136 regs)
    logic        rf_we;
    logic [4:0]  rf_r3;
    logic [4:0]  rf_wcwp;
    logic [4:0]  rf_wreg;
    logic [31:0] rf_wdata;

    assign rf_r3 = (((state == S_MEM_WR) && ((mem_op3_r == OP3_STD) || (mem_op3_r == OP3_STDA))) ||
                    (state == S_INT_STDA))
                   ? (mem_rd_r | 5'd1) : rd;

    tms390z50_regfile #(.NWINDOWS(NWINDOWS)) u_regfile (
        .clk    (clk),
        .r_cwp  (cwp),
        .r1     (rs1),
        .r2     (rs2),
        .r3     (rf_r3),
        .rdata1 (rs1_val),
        .rdata2 (rs2_val),
        .rdata3 (rd_val),
        .we     (rf_we),
        .w_cwp  (rf_wcwp),
        .w_reg  (rf_wreg),
        .wdata  (rf_wdata)
    );

    // Combinational ALU instance
    logic [31:0] alu_result, alu_y_out;
    logic [3:0]  alu_icc_out;
    logic        alu_wr_icc, alu_wr_y, alu_tag_ovf, alu_valid;

    tms390z50_alu u_alu (
        .op3          (op3),
        .op1          (rs1_val),
        .op2          (op2_val),
        .y_in         (y_reg),
        .icc_in       (icc),
        .result       (alu_result),
        .icc_out      (alu_icc_out),
        .wr_icc       (alu_wr_icc),
        .wr_y         (alu_wr_y),
        .y_out        (alu_y_out),
        .tag_overflow (alu_tag_ovf),
        .alu_valid    (alu_valid)
    );

    // Iterative SPARC V8 multiplier / divider instance
    logic        md_start;
    logic        md_busy;
    logic        md_done;
    logic [31:0] md_res_lo, md_res_hi;
    logic        md_div_ovf, md_div_zero;

    tms390z50_muldiv u_muldiv (
        .clk       (clk),
        .rst_n     (rst_n),
        .start     (md_start),
        .is_div    (op3[2]),
        .is_signed (op3[0]),
        .op_a      (rs1_val),
        .op_b      (op2_val),
        .y_in      (y_reg),
        .busy      (md_busy),
        .done      (md_done),
        .res_lo    (md_res_lo),
        .res_hi    (md_res_hi),
        .div_ovf   (md_div_ovf),
        .div_zero  (md_div_zero)
    );

    assign md_start = !error_r && (state == S_EXEC) && (op == OP_ALU) && is_muldiv;

    // Viking SRMMU register read mux (ASI 0x04)
    always_comb begin
        case (eff_addr[12:8])
            5'h00:   mmu_reg_rdata = mcr_val;
            5'h01:   mmu_reg_rdata = ctpr;
            5'h02:   mmu_reg_rdata = ctxr;
            5'h03:   mmu_reg_rdata = sfsr;
            5'h04:   mmu_reg_rdata = sfar;
            5'h10:   mmu_reg_rdata = trcr;
            5'h13:   mmu_reg_rdata = sfsr;
            5'h14:   mmu_reg_rdata = sfar;
            default: mmu_reg_rdata = 32'd0;
        endcase
    end

    // Viking breakpoint register read mux (ASI 0x38)
    always_comb begin
        bpreg_hi_rdata = 32'd0;
        bpreg_lo_rdata = 32'd0;
        case (eff_addr[9:8])
            2'd0: begin
                bpreg_hi_rdata = {28'd0, bp_val[35:32]};
                bpreg_lo_rdata = bp_val[31:0];
            end
            2'd1: begin
                bpreg_hi_rdata = {28'd0, bp_mask[35:32]};
                bpreg_lo_rdata = bp_mask[31:0];
            end
            2'd2: begin
                bpreg_hi_rdata = 32'd0;
                bpreg_lo_rdata = {25'd0, bp_ctl};
            end
            2'd3: begin
                bpreg_hi_rdata = 32'd0;
                bpreg_lo_rdata = {28'd0, bp_stat};
            end
            default: ;
        endcase
    end

    // Viking counter/action register read mux (ASI 0x39, 0x49..0x4C)
    always_comb begin
        case (asi_field)
            ASI_M_DCDR:   viking_asi_rdata = 32'd0;
            ASI_M_BPCTRV: viking_asi_rdata = bp_ctrv;
            ASI_M_BPCTRC: viking_asi_rdata = {30'd0, bp_ctrc};
            ASI_M_BPCTRS: viking_asi_rdata = {30'd0, bp_ctrs};
            ASI_M_ACTION: viking_asi_rdata = {19'd0, bp_action};
            default:      viking_asi_rdata = 32'd0;
        endcase
    end

    // Byte-enable and big-endian write-data decode
    always_comb begin
        ld_be    = 4'b1111;
        st_be    = 4'b1111;
        st_wdata = rd_val;

        case (op3)
            OP3_LDUB, OP3_LDUBA, OP3_LDSB, OP3_LDSBA: begin
                case (eff_addr[1:0])
                    2'b00: ld_be = 4'b1000;
                    2'b01: ld_be = 4'b0100;
                    2'b10: ld_be = 4'b0010;
                    2'b11: ld_be = 4'b0001;
                endcase
            end
            OP3_LDUH, OP3_LDUHA, OP3_LDSH, OP3_LDSHA: begin
                ld_be = eff_addr[1] ? 4'b0011 : 4'b1100;
            end
            OP3_LDSTUB, OP3_LDSTUBA: begin
                case (eff_addr[1:0])
                    2'b00: begin ld_be = 4'b1000; st_be = 4'b1000; st_wdata = 32'hFF00_0000; end
                    2'b01: begin ld_be = 4'b0100; st_be = 4'b0100; st_wdata = 32'h00FF_0000; end
                    2'b10: begin ld_be = 4'b0010; st_be = 4'b0010; st_wdata = 32'h0000_FF00; end
                    2'b11: begin ld_be = 4'b0001; st_be = 4'b0001; st_wdata = 32'h0000_00FF; end
                endcase
            end
            OP3_STB, OP3_STBA: begin
                case (eff_addr[1:0])
                    2'b00: begin st_be = 4'b1000; st_wdata = {rd_val[7:0], 24'd0}; end
                    2'b01: begin st_be = 4'b0100; st_wdata = {8'd0, rd_val[7:0], 16'd0}; end
                    2'b10: begin st_be = 4'b0010; st_wdata = {16'd0, rd_val[7:0], 8'd0}; end
                    2'b11: begin st_be = 4'b0001; st_wdata = {24'd0, rd_val[7:0]}; end
                endcase
            end
            OP3_STH, OP3_STHA: begin
                st_be    = eff_addr[1] ? 4'b0011 : 4'b1100;
                st_wdata = eff_addr[1] ? {16'd0, rd_val[15:0]} : {rd_val[15:0], 16'd0};
            end
            default: begin
                ld_be    = 4'b1111;
                st_be    = 4'b1111;
                st_wdata = rd_val;
            end
        endcase
    end

    // Big-endian load extraction helper
    function automatic logic [31:0] extract_load(
        input logic [5:0]  l_op3,
        input logic [1:0]  addr_lo,
        input logic [31:0] rdata
    );
        logic [7:0]  b;
        logic [15:0] h;
        begin
            case (addr_lo)
                2'b00: b = rdata[31:24];
                2'b01: b = rdata[23:16];
                2'b10: b = rdata[15:8];
                2'b11: b = rdata[7:0];
            endcase
            h = addr_lo[1] ? rdata[15:0] : rdata[31:16];

            case (l_op3)
                OP3_LDUB, OP3_LDUBA, OP3_LDSTUB, OP3_LDSTUBA:
                    extract_load = {24'd0, b};
                OP3_LDSB, OP3_LDSBA:
                    extract_load = {{24{b[7]}}, b};
                OP3_LDUH, OP3_LDUHA:
                    extract_load = {16'd0, h};
                OP3_LDSH, OP3_LDSHA:
                    extract_load = {{16{h[15]}}, h};
                default:
                    extract_load = rdata;
            endcase
        end
    endfunction

    // SRMMU access type and permission fault check
    logic [2:0] ptw_at;
    logic [2:0] ptw_perm_ft;
    logic [1:0] ptw_et;
    assign ptw_at      = {ptw_is_write_r, ptw_is_exec_r, ptw_is_super_r};
    assign ptw_et      = bus_rdata[1:0];
    assign ptw_perm_ft = srmmu_check_perm(ptw_at, bus_rdata[4:2]);

    // Combinational 36-bit physical bus outputs
    always_comb begin
        bus_req   = 1'b0;
        bus_we    = 1'b0;
        bus_lock  = 1'b0;
        bus_asi   = s_mode ? ASI_SUPER_DATA : ASI_USER_DATA;
        bus_addr  = 36'd0;
        bus_wdata = 32'd0;
        bus_be    = 4'b1111;

        if (!error_r) begin
            case (state)
                S_FETCH: begin
                    if (!irq_pending && !annul && (!mcr_lo[VIKING_MCR_ME] || fetch_pa_valid)) begin
                        bus_req  = 1'b1;
                        bus_we   = 1'b0;
                        bus_asi  = s_mode ? ASI_SUPER_INST : ASI_USER_INST;
                        bus_addr = mcr_lo[VIKING_MCR_ME] ? ptw_pa_r : no_mmu_fetch_pa;
                        bus_be   = 4'b1111;
                    end
                end
                S_MEM_RD: begin
                    bus_req  = 1'b1;
                    bus_we   = 1'b0;
                    bus_lock = mem_lock_r;
                    bus_asi  = mem_asi_r;
                    bus_addr = {mem_addr_r[35:2], 2'b00};
                    bus_be   = mem_be_r;
                end
                S_MEM_WR: begin
                    bus_req   = 1'b1;
                    bus_we    = 1'b1;
                    bus_lock  = mem_lock_r;
                    bus_asi   = mem_asi_r;
                    bus_addr  = {mem_addr_r[35:2], 2'b00};
                    bus_wdata = mem_wdata_r;
                    bus_be    = mem_be_r;
                end
                S_MEM2_RD: begin
                    bus_req  = 1'b1;
                    bus_we   = 1'b0;
                    bus_asi  = mem_asi_r;
                    bus_addr = {mem_addr_r[35:2], 2'b00} + 36'd4;
                    bus_be   = 4'b1111;
                end
                S_MEM2_WR: begin
                    bus_req   = 1'b1;
                    bus_we    = 1'b1;
                    bus_asi   = mem_asi_r;
                    bus_addr  = {mem_addr_r[35:2], 2'b00} + 36'd4;
                    bus_wdata = mem_st_lo_r;
                    bus_be    = 4'b1111;
                end
                S_PTW_L0, S_PTW_L1, S_PTW_L2, S_PTW_L3,
                S_PROBE_L0, S_PROBE_L1, S_PROBE_L2, S_PROBE_L3: begin
                    bus_req  = 1'b1;
                    bus_we   = 1'b0;
                    bus_asi  = ASI_M_BYPASS;
                    bus_addr = {ptw_bus_addr_r[35:2], 2'b00};
                    bus_be   = 4'b1111;
                end
                S_PTW_UPD: begin
                    bus_req   = 1'b1;
                    bus_we    = 1'b1;
                    bus_asi   = ASI_M_BYPASS;
                    bus_addr  = {ptw_pte_addr_r[35:2], 2'b00};
                    bus_wdata = {ptw_pte_r[31:7], (ptw_is_write_r | ptw_pte_r[6]), 1'b1, ptw_pte_r[4:0]};
                    bus_be    = 4'b1111;
                end
                default: ;
            endcase
        end
    end

    // Single-write-port combinational decode for tms390z50_regfile
    always_comb begin
        rf_we    = 1'b0;
        rf_wcwp  = cwp;
        rf_wreg  = rd;
        rf_wdata = 32'd0;

        if (!error_r) begin
            case (state)
                S_EXEC: begin
                    case (op)
                        OP_CALL: begin
                            rf_we    = 1'b1;
                            rf_wreg  = 5'd15;
                            rf_wdata = pc;
                        end
                        OP_FMT2: begin
                            if (op2 == OP2_SETHI) begin
                                rf_we    = 1'b1;
                                rf_wreg  = rd;
                                rf_wdata = {imm22, 10'd0};
                            end
                        end
                        OP_ALU: begin
                            if (alu_valid && !alu_tag_ovf) begin
                                rf_we    = 1'b1;
                                rf_wreg  = rd;
                                rf_wdata = alu_result;
                            end else if (!alu_valid) begin
                                case (op3)
                                    OP3_RDASR: begin
                                        if (rs1 == 5'd0) begin
                                            rf_we    = 1'b1;
                                            rf_wreg  = rd;
                                            rf_wdata = y_reg;
                                        end
                                    end
                                    OP3_RDPSR: if (s_mode) begin rf_we = 1'b1; rf_wdata = psr_val; end
                                    OP3_RDWIM: if (s_mode) begin rf_we = 1'b1; rf_wdata = wim_val; end
                                    OP3_RDTBR: if (s_mode) begin rf_we = 1'b1; rf_wdata = tbr_val; end
                                    OP3_SAVE: begin
                                        if (!wim[dec_cwp[WIM_IDX_W-1:0]]) begin
                                            rf_we    = 1'b1;
                                            rf_wcwp  = dec_cwp;
                                            rf_wdata = eff_addr;
                                        end
                                    end
                                    OP3_RESTORE: begin
                                        if (!wim[inc_cwp[WIM_IDX_W-1:0]]) begin
                                            rf_we    = 1'b1;
                                            rf_wcwp  = inc_cwp;
                                            rf_wdata = eff_addr;
                                        end
                                    end
                                    OP3_JMPL: begin
                                        if (eff_addr[1:0] == 2'b00) begin
                                            rf_we    = 1'b1;
                                            rf_wdata = pc;
                                        end
                                    end
                                    default: ;
                                endcase
                            end
                        end
                        OP_LDST: begin
                            if (!i_bit && s_mode) begin
                                if (is_mmureg_op && (op3 == OP3_LDA) && (eff_addr[1:0] == 2'b00)) begin
                                    rf_we    = 1'b1;
                                    rf_wdata = mmu_reg_rdata;
                                end else if (is_bpreg_op && (op3 == OP3_LDA) && (eff_addr[1:0] == 2'b00)) begin
                                    rf_we    = 1'b1;
                                    rf_wdata = bpreg_lo_rdata;
                                end else if (is_bpreg_op && (op3 == OP3_LDDA) &&
                                             (rd[0] == 1'b0) && (eff_addr[2:0] == 3'b000)) begin
                                    rf_we    = 1'b1;
                                    rf_wdata = bpreg_hi_rdata;
                                end else if ((is_dcdr_op || is_bpctr_op || is_action_op) &&
                                             (op3 == OP3_LDA) && (eff_addr[1:0] == 2'b00)) begin
                                    rf_we    = 1'b1;
                                    rf_wdata = viking_asi_rdata;
                                end
                            end
                        end
                        default: ;
                    endcase
                end

                S_MULDIV: begin
                    if (md_done && !md_div_zero) begin
                        rf_we    = 1'b1;
                        rf_wreg  = md_rd_r;
                        rf_wdata = md_res_lo;
                    end
                end

                S_MEM_RD: begin
                    if (bus_ready && !bus_err && (mem_op3_r != OP3_LDD) && (mem_op3_r != OP3_LDDA)) begin
                        rf_we    = 1'b1;
                        rf_wreg  = mem_rd_r;
                        rf_wdata = extract_load(mem_op3_r, mem_addr_r[1:0], bus_rdata);
                    end
                end

                S_MEM2_RD: begin
                    if (bus_ready && !bus_err) begin
                        rf_we    = 1'b1;
                        rf_wreg  = mem_rd_r;
                        rf_wdata = mem_rd_hi_r;
                    end
                end

                S_LDD_WB: begin
                    rf_we    = 1'b1;
                    rf_wreg  = mem_rd_r | 5'd1;
                    rf_wdata = mem_rd_lo_r;
                end

                S_PTW_L0, S_PTW_L1, S_PTW_L2, S_PTW_L3: begin
                    if (bus_ready && mcr_lo[VIKING_MCR_NF] && !ptw_is_exec_r && !ptw_is_write_r) begin
                        if (bus_err || (ptw_et == 2'd0) || (ptw_et == 2'd3) ||
                            ((state == S_PTW_L0) && (ptw_et == 2'd2)) ||
                            ((state == S_PTW_L3) && (ptw_et == 2'd1)) ||
                            ((ptw_et == 2'd2) && (state != S_PTW_L0) && (ptw_perm_ft != SRMMU_FT_NONE))) begin
                            rf_we    = 1'b1;
                            rf_wreg  = mem_rd_r;
                            rf_wdata = 32'd0;
                        end
                    end
                end

                S_PROBE_L0: begin
                    if (bus_ready && (bus_err || (ptw_et != 2'd1) || (probe_type_r == 4'd3))) begin
                        rf_we    = 1'b1;
                        rf_wreg  = mem_rd_r;
                        rf_wdata = (bus_err || (ptw_et == 2'd0) || (ptw_et == 2'd3) ||
                                    ((ptw_et == 2'd2) && (probe_type_r != 4'd3))) ? 32'd0 : bus_rdata;
                    end
                end

                S_PROBE_L1: begin
                    if (bus_ready && (bus_err || (ptw_et != 2'd1) || (probe_type_r == 4'd2))) begin
                        rf_we    = 1'b1;
                        rf_wreg  = mem_rd_r;
                        rf_wdata = (bus_err || (ptw_et == 2'd0) || (ptw_et == 2'd3)) ? 32'd0 : bus_rdata;
                    end
                end

                S_PROBE_L2: begin
                    if (bus_ready && (bus_err || (ptw_et != 2'd1) || (probe_type_r == 4'd1))) begin
                        rf_we    = 1'b1;
                        rf_wreg  = mem_rd_r;
                        rf_wdata = (bus_err || (ptw_et == 2'd0) || (ptw_et == 2'd3)) ? 32'd0 : bus_rdata;
                    end
                end

                S_PROBE_L3: begin
                    if (bus_ready) begin
                        rf_we    = 1'b1;
                        rf_wreg  = mem_rd_r;
                        rf_wdata = (!bus_err && (ptw_et == 2'd2)) ? bus_rdata : 32'd0;
                    end
                end

                S_TRAP1: begin
                    rf_we    = 1'b1;
                    rf_wreg  = 5'd17; // %l1
                    rf_wdata = trap_pc_r;
                end

                S_TRAP2: begin
                    rf_we    = 1'b1;
                    rf_wreg  = 5'd18; // %l2
                    rf_wdata = trap_npc_r;
                end

                default: ;
            endcase
        end
    end

    // Trap entry task
    task automatic enter_trap(input logic [7:0] tt_in, input logic is_irq);
        begin
            trap_pc_r   <= pc;
            trap_npc_r  <= npc;
            trap_inst_r <= is_irq ? 32'd0 : inst_reg;
            if (!et) begin
                error_r      <= 1'b1;
                retire_valid <= 1'b1;
                retire_pc    <= pc;
                retire_inst  <= is_irq ? 32'd0 : inst_reg;
                retire_trap  <= 1'b1;
                retire_tt    <= tt_in;
                state        <= S_FETCH;
            end else begin
                et             <= 1'b0;
                ps_mode        <= s_mode;
                s_mode         <= 1'b1;
                cwp            <= dec_cwp;
                tbr_tt         <= tt_in;
                annul          <= 1'b0;
                fetch_pa_valid <= 1'b0;
                state          <= S_TRAP1;
            end
        end
    endtask

    // Complete normal instruction
    task automatic retire_ok(input logic [31:0] next_pc, input logic [31:0] next_npc, input logic next_annul);
        begin
            retire_valid   <= 1'b1;
            retire_pc      <= pc;
            retire_inst    <= inst_reg;
            retire_trap    <= 1'b0;
            retire_tt      <= 8'd0;
            pc             <= next_pc;
            npc            <= next_npc;
            annul          <= next_annul;
            fetch_pa_valid <= 1'b0;
            state          <= S_FETCH;
        end
    endtask

    // Handle SRMMU page-table walk fault
    task automatic ptw_fault(input logic [1:0] lvl, input logic [2:0] ft);
        begin
            sfsr <= ({22'd0, lvl, ptw_at, ft, 1'b1, (sfsr != 32'd0)}) & VIKING_SFSR_MASK;
            sfar <= ptw_va_r;
            if (mcr_lo[VIKING_MCR_NF] && !ptw_is_exec_r) begin
                if (!ptw_is_write_r && ((mem_op3_r == OP3_LDD) || (mem_op3_r == OP3_LDDA))) begin
                    mem_rd_lo_r <= 32'd0;
                    state       <= S_LDD_WB;
                end else begin
                    retire_ok(npc, npc + 32'd4, 1'b0);
                end
            end else begin
                enter_trap(ptw_is_exec_r ? TT_INST_ACCESS_EX : TT_DATA_ACCESS_EX, ptw_is_exec_r);
            end
        end
    endtask

    // Complete PTW translation (36-bit physical address)
    task automatic ptw_hit(input logic [31:0] pte, input logic [35:0] pte_addr, input logic [35:0] pa);
        begin
            ptw_pa_r       <= pa;
            ptw_pte_r      <= pte;
            ptw_pte_addr_r <= pte_addr;
            if (!ptw_is_exec_r)
                mem_addr_r <= pa;

            if (!pte[5] || (ptw_is_write_r && !pte[6])) begin
                state <= S_PTW_UPD;
            end else if (ptw_is_exec_r) begin
                fetch_pa_valid <= 1'b1;
                state          <= S_FETCH;
            end else if (is_store_op_latched(mem_op3_r)) begin
                state <= S_MEM_WR;
            end else begin
                state <= S_MEM_RD;
            end
        end
    endtask

    function automatic logic is_store_op_latched(input logic [5:0] l_op3);
        begin
            is_store_op_latched = (l_op3 == OP3_ST)  || (l_op3 == OP3_STA)  ||
                                  (l_op3 == OP3_STB) || (l_op3 == OP3_STBA) ||
                                  (l_op3 == OP3_STH) || (l_op3 == OP3_STHA) ||
                                  (l_op3 == OP3_STD) || (l_op3 == OP3_STDA);
        end
    endfunction

    // Main sequential FSM
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_FETCH;
            pc             <= 32'h0000_0000;
            npc            <= 32'h0000_0004;
            inst_reg       <= 32'd0;
            annul          <= 1'b0;
            fetch_pa_valid <= 1'b0;
            y_reg          <= 32'd0;
            icc            <= 4'd0;
            ec             <= 1'b0;
            ef             <= 1'b0;
            pil            <= 4'd0;
            s_mode         <= 1'b1;
            ps_mode        <= 1'b0;
            et             <= 1'b0;
            cwp            <= 5'd0;
            wim            <= '0;
            tba            <= 20'd0;
            tbr_tt         <= 8'd0;
            error_r        <= 1'b0;
            mcr_lo         <= {10'd0, BOOT_MODE_RESET, 1'b0, MBUS_MODE, 11'd0};
            ctpr           <= 32'd0;
            ctxr           <= 32'd0;
            sfsr           <= 32'd0;
            sfar           <= 32'd0;
            trcr           <= 32'd0;
            bp_val         <= 36'd0;
            bp_mask        <= 36'd0;
            bp_ctl         <= 7'd0;
            bp_stat        <= 4'd0;
            bp_ctrv        <= 32'd0;
            bp_ctrc        <= 2'd0;
            bp_ctrs        <= 2'd0;
            bp_action      <= 13'd0;
            trap_pc_r      <= 32'd0;
            trap_npc_r     <= 32'd0;
            trap_inst_r    <= 32'd0;
            md_rd_r        <= 5'd0;
            md_is_div_r    <= 1'b0;
            md_wr_cc_r     <= 1'b0;
            mem_addr_r     <= 36'd0;
            mem_asi_r      <= 8'd0;
            mem_wdata_r    <= 32'd0;
            mem_be_r       <= 4'd0;
            mem_rd_r       <= 5'd0;
            mem_op3_r      <= 6'd0;
            mem_lock_r     <= 1'b0;
            mem_rd_hi_r    <= 32'd0;
            mem_rd_lo_r    <= 32'd0;
            mem_st_lo_r    <= 32'd0;
            ptw_va_r       <= 32'd0;
            ptw_pa_r       <= 36'd0;
            ptw_bus_addr_r <= 36'd0;
            ptw_pte_addr_r <= 36'd0;
            ptw_pte_r      <= 32'd0;
            ptw_is_exec_r  <= 1'b0;
            ptw_is_write_r <= 1'b0;
            ptw_is_super_r <= 1'b0;
            probe_type_r   <= 4'd0;
            retire_valid   <= 1'b0;
            retire_pc      <= 32'd0;
            retire_inst    <= 32'd0;
            retire_trap    <= 1'b0;
            retire_tt      <= 8'd0;
        end else begin
            retire_valid <= 1'b0;
            retire_trap  <= 1'b0;
            retire_tt    <= 8'd0;

            if (!error_r) begin
                case (state)
                    S_FETCH: begin
                        if (irq_pending) begin
                            enter_trap(8'h10 | {4'b0, irl}, 1'b1);
                        end else if (annul) begin
                            annul          <= 1'b0;
                            pc             <= npc;
                            npc            <= npc + 32'd4;
                            fetch_pa_valid <= 1'b0;
                        end else if (mcr_lo[VIKING_MCR_ME] && !fetch_pa_valid) begin
                            ptw_va_r       <= pc;
                            ptw_is_exec_r  <= 1'b1;
                            ptw_is_write_r <= 1'b0;
                            ptw_is_super_r <= s_mode;
                            ptw_bus_addr_r <= l0_ptw_addr;
                            state          <= S_PTW_L0;
                        end else if (bus_ready) begin
                            if (bus_err) begin
                                enter_trap(TT_INST_ACCESS_EX, 1'b1);
                            end else begin
                                inst_reg <= bus_rdata;
                                state    <= S_EXEC;
                            end
                        end
                    end

                    S_EXEC: begin
                        case (op)
                            OP_CALL: begin
                                retire_ok(npc, pc + {disp30, 2'b00}, 1'b0);
                            end

                            OP_FMT2: begin
                                case (op2)
                                    OP2_SETHI: retire_ok(npc, npc + 32'd4, 1'b0);
                                    OP2_BICC: begin
                                        if (cond_taken)
                                            retire_ok(npc, pc + {{8{imm22[21]}}, imm22, 2'b00}, (cond == 4'b1000) && a_bit);
                                        else
                                            retire_ok(npc, npc + 32'd4, a_bit);
                                    end
                                    OP2_FBFCC: enter_trap(TT_FP_DISABLED, 1'b0);
                                    OP2_CBCCC: enter_trap(TT_CP_DISABLED, 1'b0);
                                    default:   enter_trap(TT_ILLEGAL_INST, 1'b0);
                                endcase
                            end

                            OP_ALU: begin
                                if (alu_valid) begin
                                    if (alu_tag_ovf) begin
                                        enter_trap(TT_TAG_OVERFLOW, 1'b0);
                                    end else begin
                                        if (alu_wr_icc) icc   <= alu_icc_out;
                                        if (alu_wr_y)   y_reg <= alu_y_out;
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    end
                                end else if (is_muldiv) begin
                                    md_rd_r     <= rd;
                                    md_is_div_r <= op3[2];
                                    md_wr_cc_r  <= op3[4];
                                    state       <= S_MULDIV;
                                end else begin
                                    case (op3)
                                        OP3_RDASR: begin
                                            if ((rs1 == 5'd0) || (rs1 == 5'd15))
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            else
                                                enter_trap(TT_ILLEGAL_INST, 1'b0);
                                        end
                                        OP3_WRASR: begin
                                            if (rd == 5'd0) begin
                                                y_reg <= wr_xor_val;
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            end else begin
                                                enter_trap(TT_ILLEGAL_INST, 1'b0);
                                            end
                                        end
                                        OP3_RDPSR: begin
                                            if (!s_mode) enter_trap(TT_PRIV_INST, 1'b0);
                                            else         retire_ok(npc, npc + 32'd4, 1'b0);
                                        end
                                        OP3_WRPSR: begin
                                            if (!s_mode)
                                                enter_trap(TT_PRIV_INST, 1'b0);
                                            else if ({27'd0, wr_xor_val[4:0]} >= NWINDOWS)
                                                enter_trap(TT_ILLEGAL_INST, 1'b0);
                                            else begin
                                                icc     <= wr_xor_val[23:20];
                                                ec      <= wr_xor_val[13];
                                                ef      <= wr_xor_val[12];
                                                pil     <= wr_xor_val[11:8];
                                                s_mode  <= wr_xor_val[7];
                                                ps_mode <= wr_xor_val[6];
                                                et      <= wr_xor_val[5];
                                                cwp     <= wr_xor_val[4:0];
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            end
                                        end
                                        OP3_RDWIM: begin
                                            if (!s_mode) enter_trap(TT_PRIV_INST, 1'b0);
                                            else         retire_ok(npc, npc + 32'd4, 1'b0);
                                        end
                                        OP3_WRWIM: begin
                                            if (!s_mode) enter_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                wim <= wr_xor_val[NWINDOWS-1:0];
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            end
                                        end
                                        OP3_RDTBR: begin
                                            if (!s_mode) enter_trap(TT_PRIV_INST, 1'b0);
                                            else         retire_ok(npc, npc + 32'd4, 1'b0);
                                        end
                                        OP3_WRTBR: begin
                                            if (!s_mode) enter_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                tba <= wr_xor_val[31:12];
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            end
                                        end
                                        OP3_SAVE: begin
                                            if (wim[dec_cwp[WIM_IDX_W-1:0]])
                                                enter_trap(TT_WIN_OVERFLOW, 1'b0);
                                            else begin
                                                cwp <= dec_cwp;
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            end
                                        end
                                        OP3_RESTORE: begin
                                            if (wim[inc_cwp[WIM_IDX_W-1:0]])
                                                enter_trap(TT_WIN_UNDERFLOW, 1'b0);
                                            else begin
                                                cwp <= inc_cwp;
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                            end
                                        end
                                        OP3_JMPL: begin
                                            if (eff_addr[1:0] != 2'b00)
                                                enter_trap(TT_MEM_ALIGN, 1'b0);
                                            else
                                                retire_ok(npc, eff_addr, 1'b0);
                                        end
                                        OP3_RETT: begin
                                            if (et) begin
                                                if (!s_mode) enter_trap(TT_PRIV_INST, 1'b0);
                                                else         enter_trap(TT_ILLEGAL_INST, 1'b0);
                                            end else if (!s_mode) begin
                                                enter_trap(TT_PRIV_INST, 1'b0);
                                            end else if (wim[inc_cwp[WIM_IDX_W-1:0]]) begin
                                                enter_trap(TT_WIN_UNDERFLOW, 1'b0);
                                            end else if (eff_addr[1:0] != 2'b00) begin
                                                enter_trap(TT_MEM_ALIGN, 1'b0);
                                            end else begin
                                                cwp    <= inc_cwp;
                                                s_mode <= ps_mode;
                                                et     <= 1'b1;
                                                retire_ok(npc, eff_addr, 1'b0);
                                            end
                                        end
                                        OP3_TICC: begin
                                            if (cond_taken)
                                                enter_trap(8'h80 | {1'b0, ticc_num}, 1'b0);
                                            else
                                                retire_ok(npc, npc + 32'd4, 1'b0);
                                        end
                                        OP3_FLUSH:            retire_ok(npc, npc + 32'd4, 1'b0);
                                        OP3_FPOP1, OP3_FPOP2: enter_trap(TT_FP_DISABLED, 1'b0);
                                        OP3_CPOP1, OP3_CPOP2: enter_trap(TT_CP_DISABLED, 1'b0);
                                        default:              enter_trap(TT_ILLEGAL_INST, 1'b0);
                                    endcase
                                end
                            end

                            OP_LDST: begin
                                if (op3 >= 6'h20 && op3 <= 6'h27) begin
                                    enter_trap(TT_FP_DISABLED, 1'b0);
                                end else if (op3 >= 6'h30 && op3 <= 6'h37) begin
                                    enter_trap(TT_CP_DISABLED, 1'b0);
                                end else if (is_alt && i_bit) begin
                                    enter_trap(TT_ILLEGAL_INST, 1'b0);
                                end else if (is_alt && !s_mode) begin
                                    enter_trap(TT_PRIV_INST, 1'b0);
                                end else if (is_mmureg_op) begin
                                    if (eff_addr[1:0] != 2'b00) begin
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    end else if (op3 == OP3_LDA) begin
                                        if (eff_addr[12:8] == 5'h03)
                                            sfsr <= 32'd0; // SFSR clear-on-read
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    end else if (op3 == OP3_STA) begin
                                        case (eff_addr[12:8])
                                            5'h00: mcr_lo <= rd_val[23:0];
                                            5'h01: ctpr   <= rd_val & VIKING_CTPR_MASK;
                                            5'h02: ctxr   <= rd_val & VIKING_CTXR_MASK;
                                            5'h10: trcr   <= rd_val & VIKING_TRCR_MASK;
                                            5'h13: sfsr   <= rd_val & VIKING_SFSR_MASK;
                                            5'h14: sfar   <= rd_val;
                                            default: ;
                                        endcase
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    end else begin
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                    end
                                end else if (is_flushprobe_op) begin
                                    if (eff_addr[1:0] != 2'b00) begin
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    end else if (op3 == OP3_STA) begin
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    end else if (op3 == OP3_LDA) begin
                                        mem_rd_r       <= rd;
                                        ptw_va_r       <= probe_va;
                                        probe_type_r   <= eff_addr[11:8];
                                        ptw_bus_addr_r <= l0_ptw_addr;
                                        state          <= S_PROBE_L0;
                                    end else begin
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                    end
                                end else if (is_cache_flclear) begin
                                    if (eff_addr[1:0] != 2'b00)
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    else if (op3 == OP3_STA)
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    else
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                end else if (is_bpreg_op) begin
                                    if (op3 == OP3_LDA) begin
                                        if (eff_addr[1:0] != 2'b00)
                                            enter_trap(TT_MEM_ALIGN, 1'b0);
                                        else begin
                                            if (eff_addr[9:8] == 2'd3)
                                                bp_stat <= 4'd0; // clear-on-read
                                            retire_ok(npc, npc + 32'd4, 1'b0);
                                        end
                                    end else if (op3 == OP3_LDDA) begin
                                        if (rd[0] != 1'b0)
                                            enter_trap(TT_ILLEGAL_INST, 1'b0);
                                        else if (eff_addr[2:0] != 3'b000)
                                            enter_trap(TT_MEM_ALIGN, 1'b0);
                                        else begin
                                            mem_rd_r    <= rd;
                                            mem_rd_lo_r <= bpreg_lo_rdata;
                                            if (eff_addr[9:8] == 2'd3)
                                                bp_stat <= 4'd0; // clear-on-read
                                            state <= S_LDD_WB;
                                        end
                                    end else if (op3 == OP3_STA) begin
                                        if (eff_addr[1:0] != 2'b00)
                                            enter_trap(TT_MEM_ALIGN, 1'b0);
                                        else begin
                                            case (eff_addr[9:8])
                                                2'd0: bp_val[31:0]  <= rd_val;
                                                2'd1: bp_mask[31:0] <= rd_val;
                                                2'd2: bp_ctl        <= rd_val[6:0] & VIKING_BP_CTL_MASK;
                                                2'd3: bp_stat       <= rd_val[3:0] & VIKING_BP_STAT_MASK;
                                                default: ;
                                            endcase
                                            retire_ok(npc, npc + 32'd4, 1'b0);
                                        end
                                    end else if (op3 == OP3_STDA) begin
                                        if (rd[0] != 1'b0)
                                            enter_trap(TT_ILLEGAL_INST, 1'b0);
                                        else if (eff_addr[2:0] != 3'b000)
                                            enter_trap(TT_MEM_ALIGN, 1'b0);
                                        else begin
                                            mem_addr_r  <= {4'h0, eff_addr};
                                            mem_rd_r    <= rd;
                                            mem_rd_hi_r <= rd_val;
                                            state       <= S_INT_STDA;
                                        end
                                    end else begin
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                    end
                                end else if (is_dcdr_op || is_bpctr_op || is_action_op) begin
                                    if (eff_addr[1:0] != 2'b00)
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    else if (op3 == OP3_LDA)
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    else if (op3 == OP3_STA) begin
                                        case (asi_field)
                                            ASI_M_BPCTRV: bp_ctrv   <= rd_val;
                                            ASI_M_BPCTRC: bp_ctrc   <= rd_val[1:0];
                                            ASI_M_BPCTRS: bp_ctrs   <= rd_val[1:0];
                                            ASI_M_ACTION: bp_action <= rd_val[12:0] & VIKING_ACTION_MASK;
                                            default: ; // DCDR ignored
                                        endcase
                                        retire_ok(npc, npc + 32'd4, 1'b0);
                                    end else
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                end else if (!is_std_asi && !is_bypass_asi) begin
                                    enter_trap(TT_DATA_ACCESS_EX, 1'b0);
                                end else begin
                                    mem_addr_r  <= is_bypass_asi ? {tmp_asi[3:0], eff_addr} : {4'h0, eff_addr};
                                    mem_asi_r   <= tmp_asi;
                                    mem_rd_r    <= rd;
                                    mem_op3_r   <= op3;
                                    mem_lock_r  <= is_atomic_op;
                                    mem_be_r    <= is_store_op ? st_be : ld_be;
                                    mem_wdata_r <= st_wdata;
                                    if (((op3 == OP3_LDD) || (op3 == OP3_LDDA) ||
                                         (op3 == OP3_STD) || (op3 == OP3_STDA)) && (rd[0] != 1'b0)) begin
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                    end else if (((op3 == OP3_LDD) || (op3 == OP3_LDDA) ||
                                                  (op3 == OP3_STD) || (op3 == OP3_STDA)) && (eff_addr[2:0] != 3'b000)) begin
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    end else if (((op3 == OP3_LD)   || (op3 == OP3_LDA)  ||
                                                  (op3 == OP3_ST)   || (op3 == OP3_STA)  ||
                                                  (op3 == OP3_SWAP) || (op3 == OP3_SWAPA)) && (eff_addr[1:0] != 2'b00)) begin
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    end else if (((op3 == OP3_LDUH) || (op3 == OP3_LDUHA) ||
                                                  (op3 == OP3_LDSH) || (op3 == OP3_LDSHA) ||
                                                  (op3 == OP3_STH)  || (op3 == OP3_STHA)) && (eff_addr[0] != 1'b0)) begin
                                        enter_trap(TT_MEM_ALIGN, 1'b0);
                                    end else if ((op3 != OP3_LD)     && (op3 != OP3_LDA)     &&
                                                 (op3 != OP3_LDUB)   && (op3 != OP3_LDUBA)   &&
                                                 (op3 != OP3_LDSB)   && (op3 != OP3_LDSBA)   &&
                                                 (op3 != OP3_LDUH)   && (op3 != OP3_LDUHA)   &&
                                                 (op3 != OP3_LDSH)   && (op3 != OP3_LDSHA)   &&
                                                 (op3 != OP3_LDD)    && (op3 != OP3_LDDA)    &&
                                                 (op3 != OP3_ST)     && (op3 != OP3_STA)     &&
                                                 (op3 != OP3_STB)    && (op3 != OP3_STBA)    &&
                                                 (op3 != OP3_STH)    && (op3 != OP3_STHA)    &&
                                                 (op3 != OP3_STD)    && (op3 != OP3_STDA)    &&
                                                 (op3 != OP3_LDSTUB) && (op3 != OP3_LDSTUBA) &&
                                                 (op3 != OP3_SWAP)   && (op3 != OP3_SWAPA)) begin
                                        enter_trap(TT_ILLEGAL_INST, 1'b0);
                                    end else begin
                                        if (mcr_lo[VIKING_MCR_ME] && !is_bypass_asi && is_std_asi) begin
                                            ptw_va_r       <= eff_addr;
                                            ptw_is_exec_r  <= (tmp_asi == ASI_USER_INST) || (tmp_asi == ASI_SUPER_INST);
                                            ptw_is_write_r <= is_store_op || is_atomic_op;
                                            ptw_is_super_r <= (tmp_asi == ASI_SUPER_INST) || (tmp_asi == ASI_SUPER_DATA);
                                            ptw_bus_addr_r <= l0_ptw_addr;
                                            state          <= S_PTW_L0;
                                        end else begin
                                            state <= is_store_op ? S_MEM_WR : S_MEM_RD;
                                        end
                                    end
                                end
                            end

                            default: enter_trap(TT_ILLEGAL_INST, 1'b0);
                        endcase
                    end

                    S_INT_STDA: begin
                        case (mem_addr_r[9:8])
                            2'd0: bp_val  <= {mem_rd_hi_r[3:0], rd_val};
                            2'd1: bp_mask <= {mem_rd_hi_r[3:0], rd_val};
                            2'd2: bp_ctl  <= rd_val[6:0] & VIKING_BP_CTL_MASK;
                            2'd3: bp_stat <= rd_val[3:0] & VIKING_BP_STAT_MASK;
                            default: ;
                        endcase
                        retire_ok(npc, npc + 32'd4, 1'b0);
                    end

                    S_MULDIV: begin
                        if (md_done) begin
                            if (md_div_zero) begin
                                enter_trap(TT_DIV_ZERO, 1'b0);
                            end else begin
                                if (!md_is_div_r)
                                    y_reg <= md_res_hi;
                                if (md_wr_cc_r)
                                    icc <= {md_res_lo[31], (md_res_lo == 32'd0), (md_is_div_r ? md_div_ovf : 1'b0), 1'b0};
                                retire_ok(npc, npc + 32'd4, 1'b0);
                            end
                        end
                    end

                    S_MEM_RD: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                mem_lock_r <= 1'b0;
                                enter_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else if ((mem_op3_r == OP3_LDD) || (mem_op3_r == OP3_LDDA)) begin
                                mem_rd_hi_r <= bus_rdata;
                                state       <= S_MEM2_RD;
                            end else if ((mem_op3_r == OP3_LDSTUB) || (mem_op3_r == OP3_LDSTUBA) ||
                                         (mem_op3_r == OP3_SWAP)   || (mem_op3_r == OP3_SWAPA)) begin
                                state <= S_MEM_WR;
                            end else begin
                                retire_ok(npc, npc + 32'd4, 1'b0);
                            end
                        end
                    end

                    S_MEM2_RD: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                enter_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else begin
                                mem_rd_lo_r <= bus_rdata;
                                state       <= S_LDD_WB;
                            end
                        end
                    end

                    S_LDD_WB: begin
                        retire_ok(npc, npc + 32'd4, 1'b0);
                    end

                    S_MEM_WR: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                mem_lock_r <= 1'b0;
                                enter_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else if ((mem_op3_r == OP3_STD) || (mem_op3_r == OP3_STDA)) begin
                                mem_st_lo_r <= rd_val;
                                state       <= S_MEM2_WR;
                            end else begin
                                mem_lock_r <= 1'b0;
                                retire_ok(npc, npc + 32'd4, 1'b0);
                            end
                        end
                    end

                    S_MEM2_WR: begin
                        if (bus_ready) begin
                            if (bus_err)
                                enter_trap(TT_DATA_ACCESS_EX, 1'b0);
                            else
                                retire_ok(npc, npc + 32'd4, 1'b0);
                        end
                    end

                    // Viking SRMMU 36-bit 3-level table walk
                    S_PTW_L0: begin
                        if (bus_ready) begin
                            if (bus_err)
                                ptw_fault(2'd0, SRMMU_FT_TRANS);
                            else if (ptw_et == 2'd0)
                                ptw_fault(2'd0, SRMMU_FT_INVAL);
                            else if (ptw_et != 2'd1)
                                ptw_fault(2'd0, SRMMU_FT_TRANS);
                            else begin
                                ptw_bus_addr_r <= {bus_rdata[31:2], 6'd0} + {26'd0, ptw_va_r[31:24], 2'b00};
                                state          <= S_PTW_L1;
                            end
                        end
                    end

                    S_PTW_L1: begin
                        if (bus_ready) begin
                            if (bus_err)
                                ptw_fault(2'd1, SRMMU_FT_TRANS);
                            else if (ptw_et == 2'd0)
                                ptw_fault(2'd1, SRMMU_FT_INVAL);
                            else if (ptw_et == 2'd3)
                                ptw_fault(2'd1, SRMMU_FT_TRANS);
                            else if (ptw_et == 2'd2) begin
                                if (ptw_perm_ft != SRMMU_FT_NONE)
                                    ptw_fault(2'd1, ptw_perm_ft);
                                else
                                    ptw_hit(bus_rdata, ptw_bus_addr_r, {bus_rdata[31:20], ptw_va_r[23:0]});
                            end else begin
                                ptw_bus_addr_r <= {bus_rdata[31:2], 6'd0} + {28'd0, ptw_va_r[23:18], 2'b00};
                                state          <= S_PTW_L2;
                            end
                        end
                    end

                    S_PTW_L2: begin
                        if (bus_ready) begin
                            if (bus_err)
                                ptw_fault(2'd2, SRMMU_FT_TRANS);
                            else if (ptw_et == 2'd0)
                                ptw_fault(2'd2, SRMMU_FT_INVAL);
                            else if (ptw_et == 2'd3)
                                ptw_fault(2'd2, SRMMU_FT_TRANS);
                            else if (ptw_et == 2'd2) begin
                                if (ptw_perm_ft != SRMMU_FT_NONE)
                                    ptw_fault(2'd2, ptw_perm_ft);
                                else
                                    ptw_hit(bus_rdata, ptw_bus_addr_r, {bus_rdata[31:14], ptw_va_r[17:0]});
                            end else begin
                                ptw_bus_addr_r <= {bus_rdata[31:2], 6'd0} + {28'd0, ptw_va_r[17:12], 2'b00};
                                state          <= S_PTW_L3;
                            end
                        end
                    end

                    S_PTW_L3: begin
                        if (bus_ready) begin
                            if (bus_err)
                                ptw_fault(2'd3, SRMMU_FT_TRANS);
                            else if (ptw_et == 2'd0)
                                ptw_fault(2'd3, SRMMU_FT_INVAL);
                            else if (ptw_et != 2'd2)
                                ptw_fault(2'd3, SRMMU_FT_TRANS);
                            else if (ptw_perm_ft != SRMMU_FT_NONE)
                                ptw_fault(2'd3, ptw_perm_ft);
                            else
                                ptw_hit(bus_rdata, ptw_bus_addr_r, {bus_rdata[31:8], ptw_va_r[11:0]});
                        end
                    end

                    S_PTW_UPD: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                enter_trap(ptw_is_exec_r ? TT_INST_ACCESS_EX : TT_DATA_ACCESS_EX, ptw_is_exec_r);
                            end else if (ptw_is_exec_r) begin
                                fetch_pa_valid <= 1'b1;
                                state          <= S_FETCH;
                            end else if (is_store_op_latched(mem_op3_r)) begin
                                state <= S_MEM_WR;
                            end else begin
                                state <= S_MEM_RD;
                            end
                        end
                    end

                    // Viking SRMMU 36-bit Probe walk (ASI 0x03 LDA)
                    S_PROBE_L0: begin
                        if (bus_ready) begin
                            if (bus_err || (ptw_et != 2'd1) || (probe_type_r == 4'd3))
                                retire_ok(npc, npc + 32'd4, 1'b0);
                            else begin
                                ptw_bus_addr_r <= {bus_rdata[31:2], 6'd0} + {26'd0, ptw_va_r[31:24], 2'b00};
                                state          <= S_PROBE_L1;
                            end
                        end
                    end

                    S_PROBE_L1: begin
                        if (bus_ready) begin
                            if (bus_err || (ptw_et != 2'd1) || (probe_type_r == 4'd2))
                                retire_ok(npc, npc + 32'd4, 1'b0);
                            else begin
                                ptw_bus_addr_r <= {bus_rdata[31:2], 6'd0} + {28'd0, ptw_va_r[23:18], 2'b00};
                                state          <= S_PROBE_L2;
                            end
                        end
                    end

                    S_PROBE_L2: begin
                        if (bus_ready) begin
                            if (bus_err || (ptw_et != 2'd1) || (probe_type_r == 4'd1))
                                retire_ok(npc, npc + 32'd4, 1'b0);
                            else begin
                                ptw_bus_addr_r <= {bus_rdata[31:2], 6'd0} + {28'd0, ptw_va_r[17:12], 2'b00};
                                state          <= S_PROBE_L3;
                            end
                        end
                    end

                    S_PROBE_L3: begin
                        if (bus_ready)
                            retire_ok(npc, npc + 32'd4, 1'b0);
                    end

                    S_TRAP1: begin
                        state <= S_TRAP2;
                    end

                    S_TRAP2: begin
                        pc             <= {tba, tbr_tt, 4'b0000};
                        npc            <= {tba, tbr_tt, 4'b0000} + 32'd4;
                        fetch_pa_valid <= 1'b0;
                        retire_valid   <= 1'b1;
                        retire_pc      <= trap_pc_r;
                        retire_inst    <= trap_inst_r;
                        retire_trap    <= 1'b1;
                        retire_tt      <= tbr_tt;
                        state          <= S_FETCH;
                    end

                    default: state <= S_FETCH;
                endcase
            end
        end
    end

endmodule
