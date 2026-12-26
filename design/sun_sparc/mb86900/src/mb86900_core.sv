// Fujitsu MB86900 — SPARC V7 Integer Unit (architectural core)
// Implements full SPARC V7 integer ISA with NWINDOWS=7 (120 general registers),
// big-endian synchronous transaction bus with ASI output, delay-slot/annul control,
// traps, and external interrupts (irl[3:0]).
//
// ASSUMPTION-01: Synchronous trap while ET==0 enters sticky error_mode until reset.
// ASSUMPTION-02: Multi-cycle synchronous request/ready bus (no 4-stage pipeline hazard modeling).
// ASSUMPTION-03: LDD/STD issue two 32-bit transfers; SWAP/LDSTUB hold bus_lock across read+write.
// ASSUMPTION-04: WRPSR with new CWP >= NWINDOWS raises illegal_instruction (tt = 0x02).
// ASSUMPTION-05: Ticc trap number is (rs1 + (i ? signext(imm7) : rs2)) & 7'h7F.

module mb86900_core #(
    parameter int NWINDOWS = 7
) (
    input  logic        clk,
    input  logic        rst_n,

    // Synchronous big-endian memory / ASI transaction bus
    output logic        bus_req,
    output logic        bus_we,
    output logic        bus_lock,
    output logic [7:0]  bus_asi,
    output logic [31:0] bus_addr,
    output logic [31:0] bus_wdata,
    output logic [3:0]  bus_be,
    input  logic        bus_ready,
    input  logic [31:0] bus_rdata,
    input  logic        bus_err,

    // External interrupt request level (active high, 0 = none, 1..15 = level)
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
    output logic [31:0] dbg_y
);
`include "mb86900_defs.svh"

    localparam int NUM_REGS = 8 + NWINDOWS * 16;
    localparam int REG_IDX_W = $clog2(NUM_REGS);

    typedef enum logic [3:0] {
        S_FETCH,
        S_EXEC,
        S_MEM_RD,
        S_MEM_WR,
        S_MEM2_RD,
        S_MEM2_WR
    } state_t;

    state_t state;

    // Architectural registers
    logic [31:0] pc, npc;
    logic [31:0] inst_reg;
    logic        annul;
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

    // Register file (8 globals + NWINDOWS * 16 windowed registers)
    logic [31:0] regfile [0:NUM_REGS-1];

    // Memory operation latches
    logic [31:0] mem_addr_r;
    logic [7:0]  mem_asi_r;
    logic [31:0] mem_wdata_r;
    logic [3:0]  mem_be_r;
    logic [4:0]  mem_rd_r;
    logic [5:0]  mem_op3_r;
    logic        mem_lock_r;
    logic [31:0] mem_rd_hi_r;
    logic [31:0] mem_st_lo_r;

    // PSR / WIM / TBR assembly
    logic [31:0] psr_val, wim_val, tbr_val;
    assign psr_val = {MB86900_IMPL, MB86900_VER, icc, 6'b0, ec, ef, pil, s_mode, ps_mode, et, cwp};
    assign wim_val = {{(32-NWINDOWS){1'b0}}, wim};
    assign tbr_val = {tba, tbr_tt, 4'b0000};

    assign error_mode = error_r;
    assign dbg_psr    = psr_val;
    assign dbg_wim    = wim_val;
    assign dbg_tbr    = tbr_val;
    assign dbg_y      = y_reg;

    // Register index mapping helper
    function automatic logic [REG_IDX_W-1:0] map_reg(input logic [4:0] r, input logic [4:0] cur_cwp);
        integer idx;
        integer next_cwp;
        begin
            if (r < 5'd8) begin
                idx = {27'd0, r};
            end else if (r < 5'd24) begin
                // o0..o7 (8..15) and l0..l7 (16..23) belong to current window
                idx = 8 + ({27'd0, cur_cwp} * 16) + ({27'd0, r} - 8);
            end else begin
                // i0..i7 (24..31) alias to o0..o7 of (CWP + 1) mod NWINDOWS
                next_cwp = ({27'd0, cur_cwp} == NWINDOWS - 1) ? 0 : ({27'd0, cur_cwp} + 1);
                idx = 8 + (next_cwp * 16) + ({27'd0, r} - 24);
            end
            map_reg = idx[REG_IDX_W-1:0];
        end
    endfunction

    function automatic logic [31:0] read_reg(input logic [4:0] r, input logic [4:0] cur_cwp);
        begin
            if (r == 5'd0)
                read_reg = 32'd0;
            else
                read_reg = regfile[map_reg(r, cur_cwp)];
        end
    endfunction

    function automatic logic [4:0] cwp_dec(input logic [4:0] cur);
        begin
            cwp_dec = (cur == 5'd0) ? (NWINDOWS[4:0] - 5'd1) : (cur - 5'd1);
        end
    endfunction

    function automatic logic [4:0] cwp_inc(input logic [4:0] cur);
        begin
            cwp_inc = (cur == (NWINDOWS[4:0] - 5'd1)) ? 5'd0 : (cur + 5'd1);
        end
    endfunction

    // Decoded fields from inst_reg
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
    logic [31:0] rs1_val, rs2_val, op2_val;
    logic [31:0] eff_addr;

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

    assign rs1_val   = read_reg(rs1, cwp);
    assign rs2_val   = read_reg(rs2, cwp);
    assign op2_val   = i_bit ? simm13 : rs2_val;
    assign eff_addr  = rs1_val + op2_val;

    // ALU instance
    logic [31:0] alu_result, alu_y_out;
    logic [3:0]  alu_icc_out;
    logic        alu_wr_icc, alu_wr_y, alu_tag_ovf, alu_valid;

    mb86900_alu u_alu (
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

    // Interrupt pending check
    logic irq_pending;
    assign irq_pending = et && ((irl == 4'hF) || (irl > pil));

    // Combinational bus outputs
    always_comb begin
        bus_req   = 1'b0;
        bus_we    = 1'b0;
        bus_lock  = 1'b0;
        bus_asi   = s_mode ? ASI_SUPER_DATA : ASI_USER_DATA;
        bus_addr  = 32'd0;
        bus_wdata = 32'd0;
        bus_be    = 4'b1111;

        if (!error_r) begin
            case (state)
                S_FETCH: begin
                    if (!irq_pending && !annul) begin
                        bus_req  = 1'b1;
                        bus_we   = 1'b0;
                        bus_asi  = s_mode ? ASI_SUPER_INST : ASI_USER_INST;
                        bus_addr = pc;
                        bus_be   = 4'b1111;
                    end
                end
                S_MEM_RD: begin
                    bus_req  = 1'b1;
                    bus_we   = 1'b0;
                    bus_lock = mem_lock_r;
                    bus_asi  = mem_asi_r;
                    bus_addr = {mem_addr_r[31:2], 2'b00};
                    bus_be   = mem_be_r;
                end
                S_MEM_WR: begin
                    bus_req   = 1'b1;
                    bus_we    = 1'b1;
                    bus_lock  = mem_lock_r;
                    bus_asi   = mem_asi_r;
                    bus_addr  = {mem_addr_r[31:2], 2'b00};
                    bus_wdata = mem_wdata_r;
                    bus_be    = mem_be_r;
                end
                S_MEM2_RD: begin
                    bus_req  = 1'b1;
                    bus_we   = 1'b0;
                    bus_asi  = mem_asi_r;
                    bus_addr = {mem_addr_r[31:2], 2'b00} + 32'd4;
                    bus_be   = 4'b1111;
                end
                S_MEM2_WR: begin
                    bus_req   = 1'b1;
                    bus_we    = 1'b1;
                    bus_asi   = mem_asi_r;
                    bus_addr  = {mem_addr_r[31:2], 2'b00} + 32'd4;
                    bus_wdata = mem_st_lo_r;
                    bus_be    = 4'b1111;
                end
                default: ;
            endcase
        end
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

    // Trap entry task
    task automatic take_trap(input logic [7:0] tt_in, input logic is_irq);
        logic [4:0]  new_cwp;
        logic [31:0] vector;
        begin
            retire_trap <= 1'b1;
            retire_tt   <= tt_in;
            if (!et) begin
                error_r <= 1'b1;
                state   <= S_FETCH;
            end else begin
                new_cwp = cwp_dec(cwp);
                et      <= 1'b0;
                ps_mode <= s_mode;
                s_mode  <= 1'b1;
                cwp     <= new_cwp;
                // Save PC -> %l1 (%r17), nPC -> %l2 (%r18) of new window
                regfile[map_reg(5'd17, new_cwp)] <= pc;
                regfile[map_reg(5'd18, new_cwp)] <= npc;
                tbr_tt  <= tt_in;
                vector   = {tba, tt_in, 4'b0000};
                pc      <= vector;
                npc     <= vector + 32'd4;
                annul   <= 1'b0;
                state   <= S_FETCH;
                if (is_irq) begin
                    retire_valid <= 1'b1;
                    retire_pc    <= pc;
                    retire_inst  <= 32'd0;
                end
            end
        end
    endtask

    // Helper: write register (ignoring %r0)
    task automatic write_reg(input logic [4:0] r, input logic [4:0] cur_cwp, input logic [31:0] val);
        begin
            if (r != 5'd0)
                regfile[map_reg(r, cur_cwp)] <= val;
        end
    endtask

    integer k;

    // Temporary locals for S_EXEC
    logic [4:0]  tmp_cwp;
    logic [31:0] tmp_target;
    logic [31:0] tmp_rd_val;
    logic [31:0] tmp_wr_val;
    logic [3:0]  tmp_be;
    logic [7:0]  tmp_asi;
    logic [31:0] tmp_wdata;
    logic [6:0]  ticc_num;
    logic        is_alt;
    logic        cond_taken;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_FETCH;
            pc           <= 32'h0000_0000;
            npc          <= 32'h0000_0004;
            inst_reg     <= 32'd0;
            annul        <= 1'b0;
            y_reg        <= 32'd0;
            icc          <= 4'd0;
            ec           <= 1'b0;
            ef           <= 1'b0;
            pil          <= 4'd0;
            s_mode       <= 1'b1;
            ps_mode      <= 1'b0;
            et           <= 1'b0;
            cwp          <= 5'd0;
            wim          <= '0;
            tba          <= 20'd0;
            tbr_tt       <= 8'd0;
            error_r      <= 1'b0;
            mem_addr_r   <= 32'd0;
            mem_asi_r    <= 8'd0;
            mem_wdata_r  <= 32'd0;
            mem_be_r     <= 4'd0;
            mem_rd_r     <= 5'd0;
            mem_op3_r    <= 6'd0;
            mem_lock_r   <= 1'b0;
            mem_rd_hi_r  <= 32'd0;
            mem_st_lo_r  <= 32'd0;
            retire_valid <= 1'b0;
            retire_pc    <= 32'd0;
            retire_inst  <= 32'd0;
            retire_trap  <= 1'b0;
            retire_tt    <= 8'd0;
            for (k = 0; k < NUM_REGS; k = k + 1)
                regfile[k] = 32'd0;
        end else begin
            retire_valid <= 1'b0;
            retire_trap  <= 1'b0;
            retire_tt    <= 8'd0;

            if (!error_r) begin
                case (state)
                    S_FETCH: begin
                        if (irq_pending) begin
                            take_trap(8'h10 | {4'b0, irl}, 1'b1);
                        end else if (annul) begin
                            annul <= 1'b0;
                            pc    <= npc;
                            npc   <= npc + 32'd4;
                        end else if (bus_ready) begin
                            if (bus_err) begin
                                take_trap(TT_INST_ACCESS_EX, 1'b1);
                            end else begin
                                inst_reg <= bus_rdata;
                                state    <= S_EXEC;
                            end
                        end
                    end

                    S_EXEC: begin
                        retire_valid <= 1'b1;
                        retire_pc    <= pc;
                        retire_inst  <= inst_reg;

                        case (op)
                            // Format 1: CALL
                            OP_CALL: begin
                                write_reg(5'd15, cwp, pc);
                                pc    <= npc;
                                npc   <= pc + {disp30, 2'b00};
                                state <= S_FETCH;
                            end

                            // Format 2: UNIMP / Bicc / SETHI / FBfcc / CBccc
                            OP_FMT2: begin
                                case (op2)
                                    OP2_SETHI: begin
                                        write_reg(rd, cwp, {imm22, 10'd0});
                                        pc    <= npc;
                                        npc   <= npc + 32'd4;
                                        state <= S_FETCH;
                                    end

                                    OP2_BICC: begin
                                        cond_taken = eval_icc(cond, icc);
                                        if (cond_taken) begin
                                            pc    <= npc;
                                            npc   <= pc + {{8{imm22[21]}}, imm22, 2'b00};
                                            annul <= (cond == 4'b1000) && a_bit; // BA,a annuls delay slot
                                        end else begin
                                            pc    <= npc;
                                            npc   <= npc + 32'd4;
                                            annul <= a_bit; // Bicc,a not taken (and BN,a) annuls delay slot
                                        end
                                        state <= S_FETCH;
                                    end

                                    OP2_FBFCC: take_trap(TT_FP_DISABLED, 1'b0);
                                    OP2_CBCCC: take_trap(TT_CP_DISABLED, 1'b0);
                                    default:   take_trap(TT_ILLEGAL_INST, 1'b0);
                                endcase
                            end

                            // Format 3: ALU / Control / Special Registers
                            OP_ALU: begin
                                if (alu_valid) begin
                                    if (alu_tag_ovf) begin
                                        take_trap(TT_TAG_OVERFLOW, 1'b0);
                                    end else begin
                                        write_reg(rd, cwp, alu_result);
                                        if (alu_wr_icc) icc <= alu_icc_out;
                                        if (alu_wr_y)   y_reg <= alu_y_out;
                                        pc    <= npc;
                                        npc   <= npc + 32'd4;
                                        state <= S_FETCH;
                                    end
                                end else begin
                                    case (op3)
                                        OP3_RDY: begin
                                            write_reg(rd, cwp, y_reg);
                                            pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                        end
                                        OP3_WRY: begin
                                            y_reg <= rs1_val ^ op2_val;
                                            pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                        end
                                        OP3_RDPSR: begin
                                            if (!s_mode) take_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                write_reg(rd, cwp, psr_val);
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_WRPSR: begin
                                            tmp_wr_val = rs1_val ^ op2_val;
                                            if (!s_mode)
                                                take_trap(TT_PRIV_INST, 1'b0);
                                            else if ({27'd0, tmp_wr_val[4:0]} >= NWINDOWS)
                                                take_trap(TT_ILLEGAL_INST, 1'b0);
                                            else begin
                                                icc     <= tmp_wr_val[23:20];
                                                ec      <= tmp_wr_val[13];
                                                ef      <= tmp_wr_val[12];
                                                pil     <= tmp_wr_val[11:8];
                                                s_mode  <= tmp_wr_val[7];
                                                ps_mode <= tmp_wr_val[6];
                                                et      <= tmp_wr_val[5];
                                                cwp     <= tmp_wr_val[4:0];
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_RDWIM: begin
                                            if (!s_mode) take_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                write_reg(rd, cwp, wim_val);
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_WRWIM: begin
                                            tmp_wr_val = rs1_val ^ op2_val;
                                            if (!s_mode) take_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                wim <= tmp_wr_val[NWINDOWS-1:0];
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_RDTBR: begin
                                            if (!s_mode) take_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                write_reg(rd, cwp, tbr_val);
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_WRTBR: begin
                                            tmp_wr_val = rs1_val ^ op2_val;
                                            if (!s_mode) take_trap(TT_PRIV_INST, 1'b0);
                                            else begin
                                                tba <= tmp_wr_val[31:12];
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_SAVE: begin
                                            tmp_cwp = cwp_dec(cwp);
                                            if (wim[tmp_cwp[$clog2(NWINDOWS)-1:0]]) begin
                                                take_trap(TT_WIN_OVERFLOW, 1'b0);
                                            end else begin
                                                tmp_rd_val = rs1_val + op2_val;
                                                cwp <= tmp_cwp;
                                                write_reg(rd, tmp_cwp, tmp_rd_val);
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_RESTORE: begin
                                            tmp_cwp = cwp_inc(cwp);
                                            if (wim[tmp_cwp[$clog2(NWINDOWS)-1:0]]) begin
                                                take_trap(TT_WIN_UNDERFLOW, 1'b0);
                                            end else begin
                                                tmp_rd_val = rs1_val + op2_val;
                                                cwp <= tmp_cwp;
                                                write_reg(rd, tmp_cwp, tmp_rd_val);
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_JMPL: begin
                                            tmp_target = rs1_val + op2_val;
                                            if (tmp_target[1:0] != 2'b00) begin
                                                take_trap(TT_MEM_ALIGN, 1'b0);
                                            end else begin
                                                write_reg(rd, cwp, pc);
                                                pc    <= npc;
                                                npc   <= tmp_target;
                                                state <= S_FETCH;
                                            end
                                        end
                                        OP3_RETT: begin
                                            tmp_target = rs1_val + op2_val;
                                            tmp_cwp    = cwp_inc(cwp);
                                            if (et) begin
                                                if (!s_mode) take_trap(TT_PRIV_INST, 1'b0);
                                                else         take_trap(TT_ILLEGAL_INST, 1'b0);
                                            end else if (!s_mode) begin
                                                take_trap(TT_PRIV_INST, 1'b0);
                                            end else if (wim[tmp_cwp[$clog2(NWINDOWS)-1:0]]) begin
                                                take_trap(TT_WIN_UNDERFLOW, 1'b0);
                                            end else if (tmp_target[1:0] != 2'b00) begin
                                                take_trap(TT_MEM_ALIGN, 1'b0);
                                            end else begin
                                                cwp    <= tmp_cwp;
                                                s_mode <= ps_mode;
                                                et     <= 1'b1;
                                                pc     <= npc;
                                                npc    <= tmp_target;
                                                state  <= S_FETCH;
                                            end
                                        end
                                        OP3_TICC: begin
                                            if (eval_icc(cond, icc)) begin
                                                ticc_num = (rs1_val[6:0] + (i_bit ? inst_reg[6:0] : rs2_val[6:0])) & 7'h7F;
                                                take_trap(8'h80 | {1'b0, ticc_num}, 1'b0);
                                            end else begin
                                                pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                            end
                                        end
                                        OP3_IFLUSH: begin
                                            pc <= npc; npc <= npc + 32'd4; state <= S_FETCH;
                                        end
                                        OP3_FPOP1, OP3_FPOP2: take_trap(TT_FP_DISABLED, 1'b0);
                                        OP3_CPOP1, OP3_CPOP2: take_trap(TT_CP_DISABLED, 1'b0);
                                        default:              take_trap(TT_ILLEGAL_INST, 1'b0);
                                    endcase
                                end
                            end

                            // Format 3: Load / Store / Atomic
                            OP_LDST: begin
                                is_alt = op3[4];
                                tmp_asi = is_alt ? asi_field : (s_mode ? ASI_SUPER_DATA : ASI_USER_DATA);
                                if (is_alt && i_bit) begin
                                    take_trap(TT_ILLEGAL_INST, 1'b0);
                                end else if (is_alt && !s_mode) begin
                                    take_trap(TT_PRIV_INST, 1'b0);
                                end else begin
                                    mem_addr_r  <= eff_addr;
                                    mem_asi_r   <= tmp_asi;
                                    mem_rd_r    <= rd;
                                    mem_op3_r   <= op3;
                                    mem_lock_r  <= 1'b0;
                                    tmp_rd_val   = read_reg(rd, cwp);

                                    case (op3)
                                        // Word loads
                                        OP3_LD, OP3_LDA: begin
                                            if (eff_addr[1:0] != 2'b00) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r <= 4'b1111;
                                                state    <= S_MEM_RD;
                                            end
                                        end
                                        // Byte loads
                                        OP3_LDUB, OP3_LDUBA, OP3_LDSB, OP3_LDSBA: begin
                                            case (eff_addr[1:0])
                                                2'b00: tmp_be = 4'b1000;
                                                2'b01: tmp_be = 4'b0100;
                                                2'b10: tmp_be = 4'b0010;
                                                2'b11: tmp_be = 4'b0001;
                                            endcase
                                            mem_be_r <= tmp_be;
                                            state    <= S_MEM_RD;
                                        end
                                        // Halfword loads
                                        OP3_LDUH, OP3_LDUHA, OP3_LDSH, OP3_LDSHA: begin
                                            if (eff_addr[0] != 1'b0) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r <= eff_addr[1] ? 4'b0011 : 4'b1100;
                                                state    <= S_MEM_RD;
                                            end
                                        end
                                        // Doubleword load
                                        OP3_LDD, OP3_LDDA: begin
                                            if (rd[0] != 1'b0)          take_trap(TT_ILLEGAL_INST, 1'b0);
                                            else if (eff_addr[2:0] != 3'b000) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r <= 4'b1111;
                                                state    <= S_MEM_RD;
                                            end
                                        end
                                        // Word store
                                        OP3_ST, OP3_STA: begin
                                            if (eff_addr[1:0] != 2'b00) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r    <= 4'b1111;
                                                mem_wdata_r <= tmp_rd_val;
                                                state       <= S_MEM_WR;
                                            end
                                        end
                                        // Byte store
                                        OP3_STB, OP3_STBA: begin
                                            case (eff_addr[1:0])
                                                2'b00: begin tmp_be = 4'b1000; tmp_wdata = {tmp_rd_val[7:0], 24'd0}; end
                                                2'b01: begin tmp_be = 4'b0100; tmp_wdata = {8'd0, tmp_rd_val[7:0], 16'd0}; end
                                                2'b10: begin tmp_be = 4'b0010; tmp_wdata = {16'd0, tmp_rd_val[7:0], 8'd0}; end
                                                2'b11: begin tmp_be = 4'b0001; tmp_wdata = {24'd0, tmp_rd_val[7:0]}; end
                                            endcase
                                            mem_be_r    <= tmp_be;
                                            mem_wdata_r <= tmp_wdata;
                                            state       <= S_MEM_WR;
                                        end
                                        // Halfword store
                                        OP3_STH, OP3_STHA: begin
                                            if (eff_addr[0] != 1'b0) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r    <= eff_addr[1] ? 4'b0011 : 4'b1100;
                                                mem_wdata_r <= eff_addr[1] ? {16'd0, tmp_rd_val[15:0]} : {tmp_rd_val[15:0], 16'd0};
                                                state       <= S_MEM_WR;
                                            end
                                        end
                                        // Doubleword store
                                        OP3_STD, OP3_STDA: begin
                                            if (rd[0] != 1'b0)          take_trap(TT_ILLEGAL_INST, 1'b0);
                                            else if (eff_addr[2:0] != 3'b000) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r    <= 4'b1111;
                                                mem_wdata_r <= read_reg(rd, cwp);
                                                mem_st_lo_r <= read_reg(rd | 5'd1, cwp);
                                                state       <= S_MEM_WR;
                                            end
                                        end
                                        // Atomic LDSTUB (read byte, write 0xFF)
                                        OP3_LDSTUB, OP3_LDSTUBA: begin
                                            case (eff_addr[1:0])
                                                2'b00: begin tmp_be = 4'b1000; tmp_wdata = 32'hFF00_0000; end
                                                2'b01: begin tmp_be = 4'b0100; tmp_wdata = 32'h00FF_0000; end
                                                2'b10: begin tmp_be = 4'b0010; tmp_wdata = 32'h0000_FF00; end
                                                2'b11: begin tmp_be = 4'b0001; tmp_wdata = 32'h0000_00FF; end
                                            endcase
                                            mem_be_r    <= tmp_be;
                                            mem_wdata_r <= tmp_wdata;
                                            mem_lock_r  <= 1'b1;
                                            state       <= S_MEM_RD;
                                        end
                                        // Atomic SWAP (read word, write old rd)
                                        OP3_SWAP, OP3_SWAPA: begin
                                            if (eff_addr[1:0] != 2'b00) take_trap(TT_MEM_ALIGN, 1'b0);
                                            else begin
                                                mem_be_r    <= 4'b1111;
                                                mem_wdata_r <= tmp_rd_val;
                                                mem_lock_r  <= 1'b1;
                                                state       <= S_MEM_RD;
                                            end
                                        end
                                        OP3_LDF, OP3_LDFSR, OP3_LDDF, OP3_STF, OP3_STFSR, OP3_STDF:
                                            take_trap(TT_FP_DISABLED, 1'b0);
                                        OP3_LDC, OP3_LDCSR, OP3_LDDC, OP3_STC, OP3_STCSR, OP3_STDC:
                                            take_trap(TT_CP_DISABLED, 1'b0);
                                        default:
                                            take_trap(TT_ILLEGAL_INST, 1'b0);
                                    endcase
                                end
                            end

                            default: take_trap(TT_ILLEGAL_INST, 1'b0);
                        endcase
                    end

                    S_MEM_RD: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                mem_lock_r <= 1'b0;
                                take_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else if (mem_op3_r == OP3_LDD || mem_op3_r == OP3_LDDA) begin
                                mem_rd_hi_r <= bus_rdata;
                                state       <= S_MEM2_RD;
                            end else if (mem_op3_r == OP3_LDSTUB || mem_op3_r == OP3_LDSTUBA ||
                                         mem_op3_r == OP3_SWAP   || mem_op3_r == OP3_SWAPA) begin
                                write_reg(mem_rd_r, cwp, extract_load(mem_op3_r, mem_addr_r[1:0], bus_rdata));
                                state <= S_MEM_WR;
                            end else begin
                                write_reg(mem_rd_r, cwp, extract_load(mem_op3_r, mem_addr_r[1:0], bus_rdata));
                                pc    <= npc;
                                npc   <= npc + 32'd4;
                                state <= S_FETCH;
                            end
                        end
                    end

                    S_MEM2_RD: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                take_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else begin
                                write_reg(mem_rd_r, cwp, mem_rd_hi_r);
                                write_reg(mem_rd_r | 5'd1, cwp, bus_rdata);
                                pc    <= npc;
                                npc   <= npc + 32'd4;
                                state <= S_FETCH;
                            end
                        end
                    end

                    S_MEM_WR: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                mem_lock_r <= 1'b0;
                                take_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else if (mem_op3_r == OP3_STD || mem_op3_r == OP3_STDA) begin
                                state <= S_MEM2_WR;
                            end else begin
                                mem_lock_r <= 1'b0;
                                pc         <= npc;
                                npc        <= npc + 32'd4;
                                state      <= S_FETCH;
                            end
                        end
                    end

                    S_MEM2_WR: begin
                        if (bus_ready) begin
                            if (bus_err) begin
                                take_trap(TT_DATA_ACCESS_EX, 1'b0);
                            end else begin
                                pc    <= npc;
                                npc   <= npc + 32'd4;
                                state <= S_FETCH;
                            end
                        end
                    end

                    default: state <= S_FETCH;
                endcase
            end
        end
    end

endmodule
