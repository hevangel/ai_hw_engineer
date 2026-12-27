// IBM System/360 Model 20 (2020) 16-bit CPU Core
// Reference: IBM System/360 Model 20 Functional Characteristics (A26-5847)
//
// Authentic Model 20 architectural subset:
//   - Eight 16-bit general-purpose registers: R8..R15 (R0 = 0 in base/index)
//   - 16-bit byte addressing (up to 32 KiB core storage; 4K/8K/12K/16K/32K)
//   - 32-bit PSW: [31:24] mask, [23:20] state (bit 21 = Wait), [19:18] ILC,
//                 [17:16] CC, [15:0] 16-bit instruction address
//   - Signature Model 20 instructions: BAS/BASR (Branch and Store), 16-bit
//     halfword arithmetic (LH/STH/AH/SH/CH/LR/AR/SR/CR/NR/OR/XR), SI byte
//     ops (MVI/CLI/NI/OI/XI/TM/LPSW), SS character ops (MVC/CLC/NC/OC/XC),
//     SVC, and integrated I/O (XIO/SIO-style byte transfer for 2560 MFCM
//     and 2203 printer).

`timescale 1ns/1ps

module ibm_s360_m20_cpu #(
    parameter int unsigned MEM_BYTES = 16384
) (
    input  logic        clk,
    input  logic        rst_n,

    // Operator control
    input  logic        sys_reset,
    input  logic        run_en,

    // Byte memory interface (1-cycle synchronous read/write)
    output logic        mem_req,
    output logic        mem_we,
    output logic [15:0] mem_addr,
    output logic [7:0]  mem_wdata,
    input  logic [7:0]  mem_rdata,
    input  logic        mem_ack,

    // Integrated I/O interface (2560 MFCM / 2203 Printer)
    output logic        io_req,
    output logic        io_we,
    output logic [7:0]  io_dev,
    output logic [7:0]  io_wdata,
    input  logic [7:0]  io_rdata,
    input  logic        io_ack,
    input  logic        io_busy,

    // Observability
    output logic [31:0] psw_out,
    output logic        wait_state,
    output logic        prog_check,
    output logic [31:0] insn_count,
    output logic [15:0] gpr_r8,
    output logic [15:0] gpr_r9,
    output logic [15:0] gpr_r10,
    output logic [15:0] gpr_r11,
    output logic [15:0] gpr_r12,
    output logic [15:0] gpr_r13,
    output logic [15:0] gpr_r14,
    output logic [15:0] gpr_r15
);

    // -------------------------------------------------------------------------
    // Architectural state
    // -------------------------------------------------------------------------
    logic [15:0] gpr [0:7]; // R8..R15 -> gpr[0..7]
    logic [7:0]  psw_mask_q;
    logic [3:0]  psw_state_q; // bit 1 = Wait, bit 0 = Problem
    logic [1:0]  psw_ilc_q;
    logic [1:0]  psw_cc_q;
    logic [15:0] psw_ia_q;

    logic        prog_check_q;
    logic [31:0] insn_count_q;

    assign psw_out    = {psw_mask_q, psw_state_q, psw_ilc_q, psw_cc_q, psw_ia_q};
    assign wait_state = psw_state_q[1];
    assign prog_check = prog_check_q;
    assign insn_count = insn_count_q;

    assign gpr_r8  = gpr[0];
    assign gpr_r9  = gpr[1];
    assign gpr_r10 = gpr[2];
    assign gpr_r11 = gpr[3];
    assign gpr_r12 = gpr[4];
    assign gpr_r13 = gpr[5];
    assign gpr_r14 = gpr[6];
    assign gpr_r15 = gpr[7];

    // -------------------------------------------------------------------------
    // Instruction buffer & decode helpers
    // -------------------------------------------------------------------------
    logic [7:0]  ibuf [0:5];
    logic [2:0]  fetch_idx_q;
    logic [2:0]  fetch_len_q;

    wire [7:0]  op_w  = ibuf[0];
    wire [3:0]  f1_w  = ibuf[1][7:4];
    wire [3:0]  f2_w  = ibuf[1][3:0];
    wire [7:0]  i2_w  = ibuf[1];
    wire [3:0]  b1_w  = ibuf[2][7:4];
    wire [11:0] d1_w  = {ibuf[2][3:0], ibuf[3]};
    wire [3:0]  b2_w  = ibuf[4][7:4];
    wire [11:0] d2_w  = {ibuf[4][3:0], ibuf[5]};

    function automatic logic [1:0] ilc_from_op(input logic [1:0] op_hi);
        case (op_hi)
            2'b00: ilc_from_op = 2'd1; // 2-byte RR
            2'b01: ilc_from_op = 2'd2; // 4-byte RX
            2'b10: ilc_from_op = 2'd2; // 4-byte SI/RS
            2'b11: ilc_from_op = 2'd3; // 6-byte SS
        endcase
    endfunction

    function automatic logic [2:0] bytes_from_op(input logic [1:0] op_hi);
        case (op_hi)
            2'b00: bytes_from_op = 3'd2;
            2'b01: bytes_from_op = 3'd4;
            2'b10: bytes_from_op = 3'd4;
            2'b11: bytes_from_op = 3'd6;
        endcase
    endfunction

    function automatic logic [15:0] reg_read(input logic [3:0] r);
        if (r[3]) reg_read = gpr[r[2:0]];
        else      reg_read = 16'h0000;
    endfunction

    function automatic logic reg_valid_or_zero(input logic [3:0] r);
        reg_valid_or_zero = (r == 4'd0) || r[3];
    endfunction

    function automatic logic [15:0] calc_ea(
        input logic [3:0]  b,
        input logic [3:0]  x,
        input logic [11:0] d
    );
        logic [15:0] bv, xv;
        bv = (b == 4'd0) ? 16'h0000 : reg_read(b);
        xv = (x == 4'd0) ? 16'h0000 : reg_read(x);
        calc_ea = bv + xv + {4'h0, d};
    endfunction

    function automatic logic cc_matches(input logic [3:0] mask, input logic [1:0] cc);
        case (cc)
            2'd0: cc_matches = mask[3];
            2'd1: cc_matches = mask[2];
            2'd2: cc_matches = mask[1];
            2'd3: cc_matches = mask[0];
        endcase
    endfunction

    function automatic logic [1:0] cc_signed16(input logic [15:0] val, input logic ovf);
        if (ovf)             cc_signed16 = 2'd3;
        else if (val == 0)   cc_signed16 = 2'd0;
        else if (val[15])    cc_signed16 = 2'd1;
        else                 cc_signed16 = 2'd2;
    endfunction

    function automatic logic [1:0] cmp_signed16(input logic [15:0] a, input logic [15:0] b);
        if (a == b)                              cmp_signed16 = 2'd0;
        else if ($signed(a) < $signed(b))        cmp_signed16 = 2'd1;
        else                                     cmp_signed16 = 2'd2;
    endfunction

    // -------------------------------------------------------------------------
    // FSM states
    // -------------------------------------------------------------------------
    typedef enum logic [4:0] {
        S_IDLE,
        S_FETCH,
        S_DECODE,
        S_MEM_RD0,
        S_MEM_RD1,
        S_MEM_WR0,
        S_MEM_WR1,
        S_LPSW_RD,
        S_SS_RD2,
        S_SS_RD1,
        S_SS_WR1,
        S_IO_XFER,
        S_SVC_WR,
        S_SVC_RD,
        S_HALT_ERR
    } state_t;

    state_t state_q;

    logic [15:0] ea1_q, ea2_q;
    logic [15:0] op_val_q;
    logic [15:0] next_ia_q;
    logic [7:0]  ss_rem_q;
    logic [7:0]  ss_b2_q;
    logic [1:0]  ss_cc_q;
    logic        ss_nz_q;
    logic [1:0]  psw_idx_q;
    logic [31:0] psw_tmp_q;

    // -------------------------------------------------------------------------
    // Combinational memory & I/O outputs
    // -------------------------------------------------------------------------
    always_comb begin
        mem_req   = 1'b0;
        mem_we    = 1'b0;
        mem_addr  = 16'h0000;
        mem_wdata = 8'h00;

        io_req    = 1'b0;
        io_we     = 1'b0;
        io_dev    = 8'h00;
        io_wdata  = 8'h00;

        case (state_q)
            S_FETCH: begin
                mem_req  = !mem_ack;
                mem_addr = psw_ia_q + {13'd0, fetch_idx_q};
            end
            S_MEM_RD0: begin
                mem_req  = !mem_ack;
                mem_addr = ea1_q;
            end
            S_MEM_RD1: begin
                mem_req  = !mem_ack;
                mem_addr = ea1_q + 16'd1;
            end
            S_MEM_WR0: begin
                mem_req   = !mem_ack;
                mem_we    = !mem_ack;
                mem_addr  = ea1_q;
                mem_wdata = op_val_q[15:8];
            end
            S_MEM_WR1: begin
                mem_req   = !mem_ack;
                mem_we    = !mem_ack;
                mem_addr  = ea1_q + 16'd1;
                mem_wdata = op_val_q[7:0];
            end
            S_LPSW_RD: begin
                mem_req  = !mem_ack;
                mem_addr = ea1_q + {14'd0, psw_idx_q};
            end
            S_SS_RD2: begin
                mem_req  = !mem_ack;
                mem_addr = ea2_q;
            end
            S_SS_RD1: begin
                mem_req  = !mem_ack;
                mem_addr = ea1_q;
            end
            S_SS_WR1: begin
                mem_req   = !mem_ack;
                mem_we    = !mem_ack;
                mem_addr  = ea1_q;
                mem_wdata = ss_b2_q;
            end
            S_IO_XFER: begin
                io_req   = !io_ack;
                io_we    = !io_ack && (op_w == 8'h9C);
                io_dev   = ea1_q[7:0];
                io_wdata = i2_w;
            end
            S_SVC_WR: begin
                mem_req   = !mem_ack;
                mem_we    = !mem_ack;
                mem_addr  = 16'h0010 + {14'd0, psw_idx_q};
                case (psw_idx_q)
                    2'd0: mem_wdata = psw_tmp_q[31:24];
                    2'd1: mem_wdata = psw_tmp_q[23:16];
                    2'd2: mem_wdata = psw_tmp_q[15:8];
                    2'd3: mem_wdata = psw_tmp_q[7:0];
                endcase
            end
            S_SVC_RD: begin
                mem_req  = !mem_ack;
                mem_addr = 16'h0020 + {14'd0, psw_idx_q};
            end
            default: ;
        endcase
    end

    // -------------------------------------------------------------------------
    // Sequential execution engine
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n || sys_reset) begin
            for (int i = 0; i < 8; i++) gpr[i] <= 16'h0000;
            psw_mask_q   <= 8'h00;
            psw_state_q  <= 4'h0;
            psw_ilc_q    <= 2'd0;
            psw_cc_q     <= 2'd0;
            psw_ia_q     <= 16'h0000;
            prog_check_q <= 1'b0;
            insn_count_q <= 32'd0;
            fetch_idx_q  <= 3'd0;
            fetch_len_q  <= 3'd2;
            ea1_q        <= 16'h0000;
            ea2_q        <= 16'h0000;
            op_val_q     <= 16'h0000;
            next_ia_q    <= 16'h0000;
            ss_rem_q     <= 8'd0;
            ss_b2_q      <= 8'd0;
            ss_cc_q      <= 2'd0;
            ss_nz_q      <= 1'b0;
            psw_idx_q    <= 2'd0;
            psw_tmp_q    <= 32'h0;
            state_q      <= S_IDLE;
        end else begin
            case (state_q)
                S_IDLE: begin
                    if (run_en && !psw_state_q[1] && !prog_check_q) begin
                        fetch_idx_q <= 3'd0;
                        fetch_len_q <= 3'd2;
                        state_q     <= S_FETCH;
                    end
                end

                S_FETCH: begin
                    if (mem_ack) begin
                        ibuf[fetch_idx_q] <= mem_rdata;
                        if (fetch_idx_q == 3'd0) begin
                            fetch_len_q <= bytes_from_op(mem_rdata[7:6]);
                            fetch_idx_q <= 3'd1;
                        end else if (fetch_idx_q + 3'd1 < fetch_len_q) begin
                            fetch_idx_q <= fetch_idx_q + 3'd1;
                        end else begin
                            psw_ilc_q <= ilc_from_op(ibuf[0][7:6]);
                            next_ia_q <= psw_ia_q + {13'd0, fetch_len_q};
                            state_q   <= S_DECODE;
                        end
                    end
                end

                S_DECODE: begin
                    logic [15:0] a16, b16, res16;
                    logic        ovf;

                    // Default advance PC and count instruction when completing in DECODE
                    case (op_w)
                        // ---- RR (2-byte) ----
                        8'h07: begin // BCR M1,R2
                            if (!reg_valid_or_zero(f2_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                if (f2_w != 4'd0 && cc_matches(f1_w, psw_cc_q))
                                    psw_ia_q <= reg_read(f2_w);
                                else
                                    psw_ia_q <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                        end

                        8'h0A: begin // SVC I
                            psw_tmp_q <= {i2_w, psw_state_q, psw_ilc_q, psw_cc_q, next_ia_q};
                            psw_idx_q <= 2'd0;
                            state_q   <= S_SVC_WR;
                        end

                        8'h0D: begin // BASR R1,R2 (Model 20 Branch and Store Register)
                            if (!f1_w[3] || !reg_valid_or_zero(f2_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                logic [15:0] tgt;
                                tgt = reg_read(f2_w);
                                gpr[f1_w[2:0]] <= next_ia_q;
                                if (f2_w != 4'd0) psw_ia_q <= tgt;
                                else              psw_ia_q <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                        end

                        8'h18: begin // LR R1,R2
                            if (!f1_w[3] || !f2_w[3]) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                gpr[f1_w[2:0]] <= reg_read(f2_w);
                                psw_ia_q       <= next_ia_q;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                        end

                        8'h1A: begin // AR R1,R2 (16-bit signed add)
                            if (!f1_w[3] || !f2_w[3]) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                a16   = reg_read(f1_w);
                                b16   = reg_read(f2_w);
                                res16 = a16 + b16;
                                ovf   = (a16[15] == b16[15]) && (res16[15] != a16[15]);
                                gpr[f1_w[2:0]] <= res16;
                                psw_cc_q       <= cc_signed16(res16, ovf);
                                psw_ia_q       <= next_ia_q;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                        end

                        8'h1B: begin // SR R1,R2 (16-bit signed subtract)
                            if (!f1_w[3] || !f2_w[3]) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                a16   = reg_read(f1_w);
                                b16   = reg_read(f2_w);
                                res16 = a16 - b16;
                                ovf   = (a16[15] != b16[15]) && (res16[15] != a16[15]);
                                gpr[f1_w[2:0]] <= res16;
                                psw_cc_q       <= cc_signed16(res16, ovf);
                                psw_ia_q       <= next_ia_q;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                        end

                        8'h19: begin // CR R1,R2
                            if (!f1_w[3] || !f2_w[3]) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                psw_cc_q     <= cmp_signed16(reg_read(f1_w), reg_read(f2_w));
                                psw_ia_q     <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                        end

                        8'h14, 8'h16, 8'h17: begin // NR / OR / XR
                            if (!f1_w[3] || !f2_w[3]) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                a16 = reg_read(f1_w);
                                b16 = reg_read(f2_w);
                                case (op_w)
                                    8'h14: res16 = a16 & b16;
                                    8'h16: res16 = a16 | b16;
                                    default: res16 = a16 ^ b16;
                                endcase
                                gpr[f1_w[2:0]] <= res16;
                                psw_cc_q       <= (res16 == 16'h0000) ? 2'd0 : 2'd1;
                                psw_ia_q       <= next_ia_q;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                        end

                        // ---- RX (4-byte) ----
                        8'h41: begin // LA R1,D2(X2,B2)
                            if (!f1_w[3] || !reg_valid_or_zero(f2_w) || !reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                gpr[f1_w[2:0]] <= calc_ea(b1_w, f2_w, d1_w);
                                psw_ia_q       <= next_ia_q;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                        end

                        8'h47: begin // BC M1,D2(X2,B2)
                            if (!reg_valid_or_zero(f2_w) || !reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                if (cc_matches(f1_w, psw_cc_q))
                                    psw_ia_q <= calc_ea(b1_w, f2_w, d1_w);
                                else
                                    psw_ia_q <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                        end

                        8'h4D: begin // BAS R1,D2(X2,B2) (Model 20 Branch and Store)
                            if (!f1_w[3] || !reg_valid_or_zero(f2_w) || !reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                logic [15:0] tgt;
                                tgt = calc_ea(b1_w, f2_w, d1_w);
                                gpr[f1_w[2:0]] <= next_ia_q;
                                psw_ia_q       <= tgt;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                        end

                        8'h40: begin // STH R1,D2(X2,B2)
                            if (!f1_w[3] || !reg_valid_or_zero(f2_w) || !reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q    <= calc_ea(b1_w, f2_w, d1_w);
                                op_val_q <= reg_read(f1_w);
                                state_q  <= S_MEM_WR0;
                            end
                        end

                        8'h42: begin // STC R1,D2(X2,B2)
                            if (!f1_w[3] || !reg_valid_or_zero(f2_w) || !reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                a16      = reg_read(f1_w);
                                ea1_q    <= calc_ea(b1_w, f2_w, d1_w);
                                op_val_q <= {a16[7:0], 8'h00};
                                state_q  <= S_MEM_WR0;
                            end
                        end

                        8'h43, 8'h48, 8'h49, 8'h4A, 8'h4B: begin // IC, LH, CH, AH, SH
                            if (!f1_w[3] || !reg_valid_or_zero(f2_w) || !reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q   <= calc_ea(b1_w, f2_w, d1_w);
                                state_q <= S_MEM_RD0;
                            end
                        end

                        // ---- SI (4-byte) ----
                        8'h82: begin // LPSW D1(B1)
                            if (!reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q     <= calc_ea(b1_w, 4'd0, d1_w);
                                psw_idx_q <= 2'd0;
                                state_q   <= S_LPSW_RD;
                            end
                        end

                        8'h92: begin // MVI D1(B1),I2
                            if (!reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q    <= calc_ea(b1_w, 4'd0, d1_w);
                                op_val_q <= {i2_w, 8'h00};
                                state_q  <= S_MEM_WR0;
                            end
                        end

                        8'h91, 8'h94, 8'h95, 8'h96, 8'h97: begin // TM, NI, CLI, OI, XI
                            if (!reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q   <= calc_ea(b1_w, 4'd0, d1_w);
                                state_q <= S_MEM_RD0;
                            end
                        end

                        8'h9C, 8'h9D: begin // Integrated Model 20 I/O (Write/Read byte)
                            if (!reg_valid_or_zero(b1_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q   <= calc_ea(b1_w, 4'd0, d1_w);
                                state_q <= S_IO_XFER;
                            end
                        end

                        // ---- SS (6-byte) ----
                        8'hD2, 8'hD4, 8'hD5, 8'hD6, 8'hD7: begin // MVC, NC, CLC, OC, XC
                            if (!reg_valid_or_zero(b1_w) || !reg_valid_or_zero(b2_w)) begin
                                prog_check_q <= 1'b1;
                                state_q      <= S_HALT_ERR;
                            end else begin
                                ea1_q    <= calc_ea(b1_w, 4'd0, d1_w);
                                ea2_q    <= calc_ea(b2_w, 4'd0, d2_w);
                                ss_rem_q <= i2_w;
                                ss_cc_q  <= 2'd0;
                                ss_nz_q  <= 1'b0;
                                state_q  <= S_SS_RD2;
                            end
                        end

                        default: begin
                            prog_check_q <= 1'b1;
                            state_q      <= S_HALT_ERR;
                        end
                    endcase
                end

                S_MEM_RD0: begin
                    if (mem_ack) begin
                        case (op_w)
                            8'h43: begin // IC
                                gpr[f1_w[2:0]] <= {gpr[f1_w[2:0]][15:8], mem_rdata};
                                psw_ia_q       <= next_ia_q;
                                insn_count_q   <= insn_count_q + 32'd1;
                                state_q        <= S_IDLE;
                            end
                            8'h91: begin // TM
                                logic [7:0] masked;
                                masked = mem_rdata & i2_w;
                                if (i2_w == 8'h00 || masked == 8'h00)
                                    psw_cc_q <= 2'd0;
                                else if (masked == i2_w)
                                    psw_cc_q <= 2'd3;
                                else
                                    psw_cc_q <= 2'd1;
                                psw_ia_q     <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                            8'h95: begin // CLI
                                if (mem_rdata == i2_w)      psw_cc_q <= 2'd0;
                                else if (mem_rdata < i2_w)  psw_cc_q <= 2'd1;
                                else                        psw_cc_q <= 2'd2;
                                psw_ia_q     <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                            8'h94, 8'h96, 8'h97: begin // NI, OI, XI
                                logic [7:0] res8;
                                case (op_w)
                                    8'h94:   res8 = mem_rdata & i2_w;
                                    8'h96:   res8 = mem_rdata | i2_w;
                                    default: res8 = mem_rdata ^ i2_w;
                                endcase
                                op_val_q <= {res8, 8'h00};
                                psw_cc_q <= (res8 == 8'h00) ? 2'd0 : 2'd1;
                                state_q  <= S_MEM_WR0;
                            end
                            default: begin // 16-bit halfword ops: LH, CH, AH, SH
                                op_val_q[15:8] <= mem_rdata;
                                state_q        <= S_MEM_RD1;
                            end
                        endcase
                    end
                end

                S_MEM_RD1: begin
                    if (mem_ack) begin
                        logic [15:0] hw, a16, res16;
                        logic        ovf;
                        hw  = {op_val_q[15:8], mem_rdata};
                        a16 = reg_read(f1_w);
                        case (op_w)
                            8'h48: begin // LH
                                gpr[f1_w[2:0]] <= hw;
                            end
                            8'h49: begin // CH
                                psw_cc_q <= cmp_signed16(a16, hw);
                            end
                            8'h4A: begin // AH
                                res16 = a16 + hw;
                                ovf   = (a16[15] == hw[15]) && (res16[15] != a16[15]);
                                gpr[f1_w[2:0]] <= res16;
                                psw_cc_q       <= cc_signed16(res16, ovf);
                            end
                            8'h4B: begin // SH
                                res16 = a16 - hw;
                                ovf   = (a16[15] != hw[15]) && (res16[15] != a16[15]);
                                gpr[f1_w[2:0]] <= res16;
                                psw_cc_q       <= cc_signed16(res16, ovf);
                            end
                            default: ;
                        endcase
                        psw_ia_q     <= next_ia_q;
                        insn_count_q <= insn_count_q + 32'd1;
                        state_q      <= S_IDLE;
                    end
                end

                S_MEM_WR0: begin
                    if (mem_ack) begin
                        if (op_w == 8'h40) begin // STH writes 2 bytes
                            state_q <= S_MEM_WR1;
                        end else begin           // STC, MVI, NI, OI, XI write 1 byte
                            psw_ia_q     <= next_ia_q;
                            insn_count_q <= insn_count_q + 32'd1;
                            state_q      <= S_IDLE;
                        end
                    end
                end

                S_MEM_WR1: begin
                    if (mem_ack) begin
                        psw_ia_q     <= next_ia_q;
                        insn_count_q <= insn_count_q + 32'd1;
                        state_q      <= S_IDLE;
                    end
                end

                S_LPSW_RD: begin
                    if (mem_ack) begin
                        case (psw_idx_q)
                            2'd0: begin psw_tmp_q[31:24] <= mem_rdata; psw_idx_q <= 2'd1; end
                            2'd1: begin psw_tmp_q[23:16] <= mem_rdata; psw_idx_q <= 2'd2; end
                            2'd2: begin psw_tmp_q[15:8]  <= mem_rdata; psw_idx_q <= 2'd3; end
                            2'd3: begin
                                psw_mask_q   <= psw_tmp_q[31:24];
                                psw_state_q  <= psw_tmp_q[23:20];
                                psw_ilc_q    <= psw_tmp_q[19:18];
                                psw_cc_q     <= psw_tmp_q[17:16];
                                psw_ia_q     <= {psw_tmp_q[15:8], mem_rdata};
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                        endcase
                    end
                end

                S_SS_RD2: begin
                    if (mem_ack) begin
                        ss_b2_q <= mem_rdata;
                        if (op_w == 8'hD2) begin // MVC
                            state_q <= S_SS_WR1;
                        end else begin           // CLC, NC, OC, XC
                            state_q <= S_SS_RD1;
                        end
                    end
                end

                S_SS_RD1: begin
                    if (mem_ack) begin
                        if (op_w == 8'hD5) begin // CLC
                            if (mem_rdata != ss_b2_q) begin
                                psw_cc_q     <= (mem_rdata < ss_b2_q) ? 2'd1 : 2'd2;
                                psw_ia_q     <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end else if (ss_rem_q == 8'd0) begin
                                psw_cc_q     <= 2'd0;
                                psw_ia_q     <= next_ia_q;
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end else begin
                                ea1_q    <= ea1_q + 16'd1;
                                ea2_q    <= ea2_q + 16'd1;
                                ss_rem_q <= ss_rem_q - 8'd1;
                                state_q  <= S_SS_RD2;
                            end
                        end else begin // NC, OC, XC
                            logic [7:0] res8;
                            case (op_w)
                                8'hD4:   res8 = mem_rdata & ss_b2_q;
                                8'hD6:   res8 = mem_rdata | ss_b2_q;
                                default: res8 = mem_rdata ^ ss_b2_q;
                            endcase
                            ss_b2_q <= res8;
                            if (res8 != 8'h00) ss_nz_q <= 1'b1;
                            state_q <= S_SS_WR1;
                        end
                    end
                end

                S_SS_WR1: begin
                    if (mem_ack) begin
                        if (ss_rem_q == 8'd0) begin
                            if (op_w != 8'hD2) psw_cc_q <= ss_nz_q ? 2'd1 : 2'd0;
                            psw_ia_q     <= next_ia_q;
                            insn_count_q <= insn_count_q + 32'd1;
                            state_q      <= S_IDLE;
                        end else begin
                            ea1_q    <= ea1_q + 16'd1;
                            ea2_q    <= ea2_q + 16'd1;
                            ss_rem_q <= ss_rem_q - 8'd1;
                            state_q  <= S_SS_RD2;
                        end
                    end
                end

                S_IO_XFER: begin
                    if (io_ack) begin
                        if (op_w == 8'h9D) begin // Read byte into low byte of R8
                            gpr[0] <= {gpr[0][15:8], io_rdata};
                        end
                        psw_cc_q     <= io_busy ? 2'd2 : 2'd0;
                        psw_ia_q     <= next_ia_q;
                        insn_count_q <= insn_count_q + 32'd1;
                        state_q      <= S_IDLE;
                    end
                end

                S_SVC_WR: begin
                    if (mem_ack) begin
                        if (psw_idx_q == 2'd3) begin
                            psw_idx_q <= 2'd0;
                            state_q   <= S_SVC_RD;
                        end else begin
                            psw_idx_q <= psw_idx_q + 2'd1;
                        end
                    end
                end

                S_SVC_RD: begin
                    if (mem_ack) begin
                        case (psw_idx_q)
                            2'd0: begin psw_tmp_q[31:24] <= mem_rdata; psw_idx_q <= 2'd1; end
                            2'd1: begin psw_tmp_q[23:16] <= mem_rdata; psw_idx_q <= 2'd2; end
                            2'd2: begin psw_tmp_q[15:8]  <= mem_rdata; psw_idx_q <= 2'd3; end
                            2'd3: begin
                                psw_mask_q   <= psw_tmp_q[31:24];
                                psw_state_q  <= psw_tmp_q[23:20];
                                psw_ilc_q    <= psw_tmp_q[19:18];
                                psw_cc_q     <= psw_tmp_q[17:16];
                                psw_ia_q     <= {psw_tmp_q[15:8], mem_rdata};
                                insn_count_q <= insn_count_q + 32'd1;
                                state_q      <= S_IDLE;
                            end
                        endcase
                    end
                end

                S_HALT_ERR: begin
                    // Stay halted on program check until sys_reset
                end

                default: state_q <= S_IDLE;
            endcase
        end
    end

    // Suppress unused parameter warning if MEM_BYTES is only for documentation/external RAM sizing
    logic _unused_ok;
    assign _unused_ok = &{1'b0, (MEM_BYTES != 0), ss_cc_q};

endmodule
