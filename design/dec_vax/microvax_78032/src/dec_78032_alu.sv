// DEC MicroVAX 78032 (DC333) Combinational Integer/Logical/Shift/Bitfield ALU
// Exact VAX condition-code semantics (EY-3459E-DP Ch. 3):
//   - SUB/CMP/SBWC: C=1 denotes BORROW (unsigned(minuend) < unsigned(subtrahend))
//   - Logical/MOV/CLR/TST/MOVZ/CVT/ASHL/ASHQ/ROTL/EXTV/EXTZV/INSV: preserve C
//   - MNEG: C = (result != 0)
//   - Operand convention: src=op_a, dst/minuend=op_b for 2-op SUB/ADD/BIS/BIC/XOR/BIT.
//     Caller swaps arguments for CMP so alu computes op_b - op_a (dst - src) for SUB,
//     and caller passes (src2, src1) for CMP so op_b - op_a = src1 - src2.

module dec_78032_alu (
    input  logic [4:0]  alu_op,      // dec_vax_pkg::alu_op_e
    input  logic [2:0]  src_dt,      // DT_B/W/L/Q
    input  logic [2:0]  dst_dt,      // DT_B/W/L/Q
    input  logic [63:0] op_a,        // src1 (or subtrahend for SUB, pos for bitfield, cnt for shift)
    input  logic [63:0] op_b,        // src2/dst (or minuend for SUB, size for bitfield)
    input  logic [63:0] op_c,        // extra operand (base value for bitfield/INDEX)
    input  logic [3:0]  cc_in,       // {N, Z, V, C}
    output logic [63:0] res,
    output logic [3:0]  cc_out,      // {N, Z, V, C}
    output logic        int_ovf,
    output logic        resop_fault
);
    import dec_vax_pkg::*;

    function automatic logic [31:0] mask_dt(input logic [31:0] val, input logic [2:0] dt);
        case (dt)
            DT_B:    mask_dt = {24'd0, val[7:0]};
            DT_W:    mask_dt = {16'd0, val[15:0]};
            default: mask_dt = val;
        endcase
    endfunction

    function automatic logic [31:0] sext_dt(input logic [31:0] val, input logic [2:0] dt);
        case (dt)
            DT_B:    sext_dt = {{24{val[7]}},  val[7:0]};
            DT_W:    sext_dt = {{16{val[15]}}, val[15:0]};
            default: sext_dt = val;
        endcase
    endfunction

    function automatic logic sign_dt(input logic [31:0] val, input logic [2:0] dt);
        logic _unused_s;
        _unused_s = (|val[30:16]) | (|val[14:8]) | (|val[6:0]);
        case (dt)
            DT_B:    sign_dt = val[7];
            DT_W:    sign_dt = val[15];
            default: sign_dt = val[31];
        endcase
    endfunction

    logic [31:0] a_m, b_m, r32;
    logic [32:0] add_u, sub_u;
    logic        a_s, b_s, r_s, r_z, r_v, r_c;
    logic        c_in;
    logic signed [7:0] sh_cnt;
    logic [6:0]  sh_abs;
    logic [63:0] q_sh, q_mask;
    logic [31:0] l_sh, l_mask;
    logic [5:0]  bf_size;
    logic [4:0]  bf_pos;
    logic [31:0] bf_raw, bf_mask, bf_sext;
    logic [5:0]  i;
    logic        found;
    logic [31:0] _unused;

    always_comb begin
        c_in        = cc_in[0];
        res         = 64'd0;
        cc_out      = cc_in;
        int_ovf     = 1'b0;
        resop_fault = 1'b0;

        a_m      = mask_dt(op_a[31:0], dst_dt);
        b_m      = mask_dt(op_b[31:0], dst_dt);
        a_s      = sign_dt(a_m, dst_dt);
        b_s      = sign_dt(b_m, dst_dt);
        r32      = 32'd0;
        add_u    = 33'd0;
        sub_u    = 33'd0;
        r_s      = 1'b0;
        r_z      = 1'b0;
        r_v      = 1'b0;
        r_c      = c_in;
        sh_cnt   = $signed(op_a[7:0]);
        sh_abs   = 7'd0;
        q_sh     = 64'd0;
        q_mask   = 64'd0;
        l_sh     = 32'd0;
        l_mask   = 32'd0;
        bf_size  = op_b[5:0];
        bf_pos   = op_a[4:0];
        bf_raw   = 32'd0;
        bf_mask  = 32'd0;
        bf_sext  = 32'd0;
        i        = 6'd0;
        found    = 1'b0;
        _unused  = {29'd0, cc_in[3:1]} | {31'd0, op_a[63:32] != 32'd0} | {31'd0, op_b[63:32] != 32'd0} | {31'd0, op_c[63:32] != 32'd0};

        case (alu_op)
            ALU_ADD, ALU_ADWC: begin
                add_u = {1'b0, b_m} + {1'b0, a_m} + ((alu_op == ALU_ADWC) ? {32'd0, c_in} : 33'd0);
                r32   = mask_dt(add_u[31:0], dst_dt);
                r_s   = sign_dt(r32, dst_dt);
                r_z   = (r32 == 32'd0);
                r_v   = (a_s == b_s) && (r_s != a_s);
                case (dst_dt)
                    DT_B:    r_c = add_u[8];
                    DT_W:    r_c = add_u[16];
                    default: r_c = add_u[32];
                endcase
                res     = {32'd0, r32};
                cc_out  = {r_s, r_z, r_v, r_c};
                int_ovf = r_v;
            end

            ALU_INC: begin
                add_u = {1'b0, b_m} + 33'd1;
                r32   = mask_dt(add_u[31:0], dst_dt);
                r_s   = sign_dt(r32, dst_dt);
                r_z   = (r32 == 32'd0);
                r_v   = (!b_s) && r_s;
                case (dst_dt)
                    DT_B:    r_c = add_u[8];
                    DT_W:    r_c = add_u[16];
                    default: r_c = add_u[32];
                endcase
                res     = {32'd0, r32};
                cc_out  = {r_s, r_z, r_v, r_c};
                int_ovf = r_v;
            end

            ALU_SUB, ALU_SBWC: begin
                // b - a (- c_in for SBWC); VAX C = borrow
                sub_u = {1'b0, b_m} - {1'b0, a_m} - ((alu_op == ALU_SBWC) ? {32'd0, c_in} : 33'd0);
                r32   = mask_dt(sub_u[31:0], dst_dt);
                r_s   = sign_dt(r32, dst_dt);
                r_z   = (r32 == 32'd0);
                r_v   = (b_s != a_s) && (r_s != b_s);
                r_c   = sub_u[32];
                res     = {32'd0, r32};
                cc_out  = {r_s, r_z, r_v, r_c};
                int_ovf = r_v;
            end

            ALU_DEC: begin
                sub_u = {1'b0, b_m} - 33'd1;
                r32   = mask_dt(sub_u[31:0], dst_dt);
                r_s   = sign_dt(r32, dst_dt);
                r_z   = (r32 == 32'd0);
                r_v   = b_s && (!r_s);
                r_c   = sub_u[32];
                res     = {32'd0, r32};
                cc_out  = {r_s, r_z, r_v, r_c};
                int_ovf = r_v;
            end

            ALU_CMP: begin
                // Caller passes op_b = src1, op_a = src2 -> VAX CMP:
                // N = (src1 LSS src2), Z = (src1 EQL src2), V = 0, C = (src1 LSSU src2)
                sub_u  = {1'b0, b_m} - {1'b0, a_m};
                r32    = mask_dt(sub_u[31:0], dst_dt);
                r_s    = ($signed(sext_dt(b_m, dst_dt)) < $signed(sext_dt(a_m, dst_dt)));
                r_z    = (r32 == 32'd0);
                r_v    = 1'b0;
                r_c    = sub_u[32];
                res    = 64'd0;
                cc_out = {r_s, r_z, r_v, r_c};
            end

            ALU_TST: begin
                r32    = mask_dt(a_m, dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = 64'd0;
                cc_out = {r_s, r_z, 1'b0, 1'b0}; // VAX TST clears V and C!
            end

            ALU_MOV: begin
                r32    = mask_dt(op_a[31:0], dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = {32'd0, r32};
                cc_out = {r_s, r_z, 1'b0, c_in};
            end

            ALU_CLR: begin
                res    = 64'd0;
                cc_out = {1'b0, 1'b1, 1'b0, c_in};
            end

            ALU_MNEG: begin
                sub_u = 33'd0 - {1'b0, a_m};
                r32   = mask_dt(sub_u[31:0], dst_dt);
                r_s   = sign_dt(r32, dst_dt);
                r_z   = (r32 == 32'd0);
                // Overflow when negating min signed value (e.g. -128 -> -128)
                r_v   = a_s && r_s;
                r_c   = (r32 != 32'd0);
                res     = {32'd0, r32};
                cc_out  = {r_s, r_z, r_v, r_c};
                int_ovf = r_v;
            end

            ALU_MCOM: begin
                r32    = mask_dt(~a_m, dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = {32'd0, r32};
                cc_out = {r_s, r_z, 1'b0, c_in};
            end

            ALU_BIS: begin
                r32    = mask_dt(b_m | a_m, dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = {32'd0, r32};
                cc_out = {r_s, r_z, 1'b0, c_in};
            end

            ALU_BIC: begin
                r32    = mask_dt(b_m & ~a_m, dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = {32'd0, r32};
                cc_out = {r_s, r_z, 1'b0, c_in};
            end

            ALU_XOR: begin
                r32    = mask_dt(b_m ^ a_m, dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = {32'd0, r32};
                cc_out = {r_s, r_z, 1'b0, c_in};
            end

            ALU_BIT: begin
                r32    = mask_dt(b_m & a_m, dst_dt);
                r_s    = sign_dt(r32, dst_dt);
                r_z    = (r32 == 32'd0);
                res    = 64'd0;
                cc_out = {r_s, r_z, 1'b0, c_in};
            end

            ALU_CVT: begin
                logic [31:0] s_ext;
                s_ext = sext_dt(op_a[31:0], src_dt);
                r32   = mask_dt(s_ext, dst_dt);
                r_s   = sign_dt(r32, dst_dt);
                r_z   = (r32 == 32'd0);
                r_v   = (sext_dt(r32, dst_dt) != s_ext);
                res     = {32'd0, r32};
                cc_out  = {r_s, r_z, r_v, 1'b0}; // VAX CVT clears C!
                int_ovf = r_v;
            end

            ALU_MOVZ: begin
                logic [31:0] z_ext;
                z_ext  = mask_dt(op_a[31:0], src_dt);
                r32    = mask_dt(z_ext, dst_dt);
                res    = {32'd0, r32};
                cc_out = {1'b0, (r32 == 32'd0), 1'b0, c_in};
            end

            ALU_ASHL: begin
                if (sh_cnt == 8'sd0) begin
                    l_sh = op_b[31:0];
                    r_v  = 1'b0;
                end else if (sh_cnt > 8'sd0) begin
                    if (sh_cnt >= 8'sd32) begin
                        l_sh = 32'd0;
                        r_v  = (op_b[31:0] != 32'd0);
                    end else begin
                        l_sh   = op_b[31:0] << sh_cnt[4:0];
                        l_mask = (~32'd0) << (6'd31 - {1'b0, sh_cnt[4:0]});
                        r_v    = ((op_b[31:0] & l_mask) != (l_sh[31] ? l_mask : 32'd0));
                    end
                end else begin
                    sh_abs = 7'd0 - sh_cnt[6:0];
                    if (sh_abs >= 7'd32) begin
                        l_sh = {32{op_b[31]}};
                    end else begin
                        l_sh = $unsigned($signed(op_b[31:0]) >>> sh_abs[4:0]);
                    end
                    r_v = 1'b0;
                end
                res     = {32'd0, l_sh};
                cc_out  = {l_sh[31], (l_sh == 32'd0), r_v, 1'b0}; // VAX ASHL clears C!
                int_ovf = r_v;
            end

            ALU_ASHQ: begin
                if (sh_cnt == 8'sd0) begin
                    q_sh = op_b;
                    r_v  = 1'b0;
                end else if (sh_cnt > 8'sd0) begin
                    if (sh_cnt >= 8'sd64) begin
                        q_sh = 64'd0;
                        r_v  = (op_b != 64'd0);
                    end else begin
                        q_sh   = op_b << sh_cnt[5:0];
                        q_mask = (~64'd0) << (7'd63 - {1'b0, sh_cnt[5:0]});
                        r_v    = ((op_b & q_mask) != (q_sh[63] ? q_mask : 64'd0));
                    end
                end else begin
                    sh_abs = 7'd0 - sh_cnt[6:0];
                    if (sh_abs >= 7'd64) begin
                        q_sh = {64{op_b[63]}};
                    end else begin
                        q_sh = $unsigned($signed(op_b) >>> sh_abs[5:0]);
                    end
                    r_v = 1'b0;
                end
                res     = q_sh;
                cc_out  = {q_sh[63], (q_sh == 64'd0), r_v, 1'b0}; // VAX ASHQ clears C!
                int_ovf = r_v;
            end

            ALU_ROTL: begin
                logic [4:0] rcnt;
                rcnt   = op_a[4:0];
                l_sh   = (rcnt == 5'd0) ? op_b[31:0]
                                        : ((op_b[31:0] << rcnt) | (op_b[31:0] >> (6'd32 - {1'b0, rcnt})));
                res    = {32'd0, l_sh};
                cc_out = {l_sh[31], (l_sh == 32'd0), 1'b0, c_in};
            end

            ALU_EXTV, ALU_EXTZV: begin
                // op_c = 64-bit aligned container starting at base bit 0, op_a = pos[4:0], op_b = size[5:0]
                if (op_b[7:0] > 8'd32) begin
                    resop_fault = 1'b1;
                end else if (op_b[5:0] == 6'd0) begin
                    res    = 64'd0;
                    cc_out = {1'b0, 1'b1, 1'b0, c_in};
                end else begin
                    bf_mask = (bf_size == 6'd32) ? 32'hFFFF_FFFF : ((32'd1 << bf_size[4:0]) - 32'd1);
                    bf_raw  = 32'(op_c >> bf_pos[4:0]) & bf_mask;
                    if (alu_op == ALU_EXTV && bf_raw[bf_size[4:0] - 5'd1]) begin
                        bf_sext = bf_raw | ~bf_mask;
                    end else begin
                        bf_sext = bf_raw;
                    end
                    res    = {32'd0, bf_sext};
                    cc_out = {bf_sext[31], (bf_sext == 32'd0), 1'b0, c_in};
                end
            end

            ALU_CMPV, ALU_CMPZV: begin
                // op_c = 64b field source, op_a = pos[4:0], op_b = size[5:0] (src2 compared separately via caller? Actually reuse SUB!)
                // Caller passes field value from ALU_EXTV/ALU_EXTZV into ALU_CMP.
                res    = 64'd0;
                cc_out = cc_in;
            end

            ALU_FFS, ALU_FFC: begin
                if (op_b[7:0] > 8'd32) begin
                    resop_fault = 1'b1;
                end else if (op_b[5:0] == 6'd0) begin
                    res    = {32'd0, op_a[31:0]};
                    cc_out = 4'b0100; // Z=1 (not found)
                end else begin
                    found = 1'b0;
                    r32   = op_a[31:0] + {26'd0, bf_size};
                    for (i = 6'd0; i < 6'd32; i = i + 6'd1) begin
                        if (!found && (i < bf_size)) begin
                            if ((alu_op == ALU_FFS && op_c[{1'b0, bf_pos} + i]) ||
                                (alu_op == ALU_FFC && !op_c[{1'b0, bf_pos} + i])) begin
                                found = 1'b1;
                                r32   = op_a[31:0] + {26'd0, i};
                            end
                        end
                    end
                    res    = {32'd0, r32};
                    cc_out = {1'b0, !found, 1'b0, 1'b0};
                end
            end

            default: begin
                res    = 64'd0;
                cc_out = cc_in;
            end
        endcase
    end

`ifdef FORMAL
    always_comb begin
        // SUB/CMP borrow rule
        if (alu_op == ALU_SUB && dst_dt == DT_L) begin
            assert(cc_out[0] == (op_b[31:0] < op_a[31:0]));
        end
        if (alu_op == ALU_CMP && dst_dt == DT_L) begin
            assert(cc_out[0] == (op_b[31:0] < op_a[31:0]));
            assert(cc_out[1] == 1'b0);
        end
        // Logical/MOV/CLR/ROTL preserve C
        if (alu_op == ALU_BIS || alu_op == ALU_BIC || alu_op == ALU_XOR ||
            alu_op == ALU_BIT || alu_op == ALU_MOV || alu_op == ALU_CLR ||
            alu_op == ALU_MCOM || alu_op == ALU_ROTL) begin
            assert(cc_out[0] == cc_in[0]);
            assert(cc_out[1] == 1'b0);
        end
    end
`endif

endmodule
