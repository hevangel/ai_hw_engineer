// Reference for tb_fetch: length and fields in one step, as the core did it before
// the stages IFU2 and ID0 were separated.
module p6_predec_ref
    import p6_pkg::*;
(
    input  logic [14:0][7:0] b,
    input  logic             d32,                // default size of the code segment
    output insn_t            x,                  // without addresses and prediction
    output logic [4:0]       len
);
    logic [3:0] p;                               // prefixes
    logic       segv;
    logic       m, im8, imz;
    logic [1:0] mod;
    logic [2:0] dsz, isz;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [119:0] o, r, t, u;                    // from the opcode, ModR/M, displacement, immediate
    logic [7:0] mr, sib;
    /* verilator lint_on UNUSEDSIGNAL */
    logic       bp;                              // the base is a stack register
    function automatic opnd_t reg_(input logic [2:0] n, input logic a32);
        return '{v: 1'b1, r: {2'b0, n}, sz: a32 ? 2'd2 : 2'd1, hi: 1'b0};
    endfunction
    always_comb begin
        logic done, moffs, f6;
        x = '0; p = 0; done = 0; segv = 0; x.os = d32; x.as = d32;
        for (int i = 0; i < 14; i++) if (!done) begin
            case (b[i])
                8'h26: begin x.seg = 0; segv = 1; end
                8'h2e: begin x.seg = 1; segv = 1; end
                8'h36: begin x.seg = 2; segv = 1; end
                8'h3e: begin x.seg = 3; segv = 1; end
                8'h64: begin x.seg = 4; segv = 1; end
                8'h65: begin x.seg = 5; segv = 1; end
                8'h66: x.os = !d32;
                8'h67: x.as = !d32;
                8'hf0: x.lock = 1;
                8'hf2: x.rep = 2;
                8'hf3: x.rep = 3;
                default: done = 1;
            endcase
            if (!done) p = p + 4'd1;
        end
        o = b >> {p, 3'b0};
        x.tb = o[7:0] == 8'h0f;
        x.op = x.tb ? o[15:8] : o[7:0];
        r = x.tb ? o >> 16 : o >> 8;
        mr = r[7:0]; mod = mr[7:6]; x.mod_bits = mod; x.rg = mr[5:3]; x.rm = mr[2:0]; sib = r[15:8];

        // ModR/M and immediates by opcode (V2 appendix A)
        m = 0; im8 = 0; imz = 0; moffs = 0;
        f6 = x.op[7:1] == 7'h7b && x.rg[2:1] == 0;
        if (!x.tb) begin
            if (x.op < 8'h40) begin m = !x.op[2]; im8 = x.op[2:0] == 4; imz = x.op[2:0] == 5; end
            else case (x.op) inside
                8'h62, 8'h63: m = 1;
                8'h68: imz = 1;
                8'h69: begin m = 1; imz = 1; end
                8'h6a: im8 = 1;
                8'h6b: begin m = 1; im8 = 1; end
                [8'h70:8'h7f]: im8 = 1;
                8'h80, 8'h82, 8'h83: begin m = 1; im8 = 1; end
                8'h81: begin m = 1; imz = 1; end
                [8'h84:8'h8f]: m = 1;
                8'h9a, 8'hea: imz = 1;
                [8'ha0:8'ha3]: moffs = 1;
                8'ha8: im8 = 1;
                8'ha9: imz = 1;
                [8'hb0:8'hb7]: im8 = 1;
                [8'hb8:8'hbf]: imz = 1;
                8'hc0, 8'hc1, 8'hc6: begin m = 1; im8 = 1; end
                8'hc4, 8'hc5, [8'hd0:8'hd3], [8'hd8:8'hdf], 8'hfe, 8'hff: m = 1;
                8'hc7: begin m = 1; imz = 1; end
                8'hcd, 8'hd4, 8'hd5, [8'he0:8'he7], 8'heb: im8 = 1;
                8'he8, 8'he9: imz = 1;
                8'hf6: begin m = 1; im8 = f6; end
                8'hf7: begin m = 1; imz = f6; end
                default: ;
            endcase
        end else case (x.op) inside
            [8'h00:8'h03], 8'h0d, [8'h10:8'h2f], [8'h40:8'h6f], [8'h74:8'h76], [8'h78:8'h7f], [8'h90:8'h9f], 8'ha3, 8'ha5, 8'hab, [8'had:8'hb9],
                [8'hbb:8'hc7], [8'hd0:8'hff]: m = 1;
            [8'h70:8'h73], 8'ha4, 8'hac, 8'hba: begin m = 1; im8 = 1; end
            [8'h80:8'h8f]: imz = 1;
            default: ;
        endcase

        // Address
        x.mem = (m && mod != 3) || moffs; dsz = 0; bp = 0; t = m ? r >> 8 : r;
        if (moffs) dsz = x.as ? 3'd4 : 3'd2;
        else if (x.mem && x.as) begin
            dsz = mod == 1 ? 3'd1 : mod == 2 ? 3'd4 : 3'd0;
            if (x.rm == 4) begin
                t = r >> 16; x.sc = sib[7:6];
                if (sib[5:3] != 4) x.idx = reg_(sib[5:3], 1);
                if (sib[2:0] == 5 && mod == 0) dsz = 4;
                else begin x.base = reg_(sib[2:0], 1); bp = sib[2:1] == 2; end
            end else if (x.rm == 5 && mod == 0) dsz = 4;
            else begin x.base = reg_(x.rm, 1); bp = x.rm == 5; end
        end else if (x.mem) begin
            dsz = mod == 1 ? 3'd1 : mod == 2 ? 3'd2 : 3'd0;
            case (x.rm)
                0: begin x.base = reg_(3, 0); x.idx = reg_(6, 0); end
                1: begin x.base = reg_(3, 0); x.idx = reg_(7, 0); end
                2: begin x.base = reg_(5, 0); x.idx = reg_(6, 0); bp = 1; end
                3: begin x.base = reg_(5, 0); x.idx = reg_(7, 0); bp = 1; end
                4: x.base = reg_(6, 0);
                5: x.base = reg_(7, 0);
                6: if (mod == 0) dsz = 2; else begin x.base = reg_(5, 0); bp = 1; end
                default: x.base = reg_(3, 0);
            endcase
        end
        if (!segv) x.seg = bp ? 3'd2 : 3'd3;
        x.disp = dsz == 1 ? {{24{t[7]}}, t[7:0]} : dsz == 2 ? {16'b0, t[15:0]} : dsz == 4 ? t[31:0] : 32'b0;
        u = t >> {dsz, 3'b0};
        isz = im8 ? 3'd1 : imz ? (x.os ? 3'd4 : 3'd2) : 3'd0;
        x.imm = im8 ? {{24{u[7]}}, u[7:0]} : x.os ? u[31:0] : {{16{u[15]}}, u[15:0]};
        x.imm2 = u[23:16];
        if (!x.tb) case (x.op)
            8'hc2, 8'hca: begin isz = 2; x.imm = {16'b0, u[15:0]}; end
            8'hc8: begin isz = 3; x.imm = {16'b0, u[15:0]}; end
            8'h9a, 8'hea: begin isz = x.os ? 3'd6 : 3'd4; x.disp = {16'b0, x.os ? u[47:32] : u[31:16]}; end
            default: ;
        endcase
        len = {1'b0, p} + 5'd1 + 5'(x.tb) + 5'(m) + 5'(x.mem && m && x.as && x.rm == 4) + 5'(dsz) + 5'(isz);
        x.len = len[3:0]; x.bad = len > 15;
        x.v = 1;
    end
endmodule
