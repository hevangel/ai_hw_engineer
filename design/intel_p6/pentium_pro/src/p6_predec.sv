// Fields of an instruction whose length and boundaries are known (stage ID0).
// Address and prediction come from the fetch unit.
module p6_predec
    import p6_pkg::*;
(
    input  logic [14:0][7:0] b,                  // without the prefixes in `pf`
    /* verilator lint_off UNUSEDSIGNAL */
    input  len_t  i,                             // sizes in effect come with it
    input  pfx_t  pf,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [31:0] la, nla,
    output insn_t x
);
    logic       segv;
    logic [1:0] mod;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [119:0] o, r, t, u;                    // from the opcode, ModR/M, displacement, immediate
    logic [7:0] mr, sib;
    /* verilator lint_on UNUSEDSIGNAL */
    logic       bp;                              // the base is a stack register
    function automatic opnd_t reg_(input logic [2:0] n, input logic a32);
        return '{v: 1'b1, r: {2'b0, n}, sz: a32 ? 2'd2 : 2'd1, hi: 1'b0};
    endfunction
    always_comb begin
        logic [4:0] n;
        x = '0; x.os = i.os; x.as = i.as; x.seg = pf.seg; segv = pf.segv; x.lock = pf.lock; x.rep = pf.rep;
        if (i.p) case (b[0])
            8'h26: begin x.seg = 0; segv = 1; end
            8'h2e: begin x.seg = 1; segv = 1; end
            8'h36: begin x.seg = 2; segv = 1; end
            8'h3e: begin x.seg = 3; segv = 1; end
            8'h64: begin x.seg = 4; segv = 1; end
            8'h65: begin x.seg = 5; segv = 1; end
            8'hf0: x.lock = 1;
            8'hf2: x.rep = 2;
            8'hf3: x.rep = 3;
            default: ;
        endcase
        o = i.p ? b >> 8 : b;
        x.tb = i.tb;
        x.op = x.tb ? o[15:8] : o[7:0];
        r = x.tb ? o >> 16 : o >> 8;
        mr = r[7:0]; mod = mr[7:6]; x.mod_bits = mod; x.rg = mr[5:3]; x.rm = mr[2:0]; sib = r[15:8];

        // Address
        x.mem = (i.m && mod != 3) || i.moffs; bp = 0; t = i.m ? r >> 8 : r;
        if (i.moffs) ;
        else if (x.mem && x.as) begin
            if (x.rm == 4) begin
                t = r >> 16; x.sc = sib[7:6];
                if (sib[5:3] != 4) x.idx = reg_(sib[5:3], 1);
                if (sib[2:0] != 5 || mod != 0) begin x.base = reg_(sib[2:0], 1); bp = sib[2:1] == 2; end
            end else if (x.rm != 5 || mod != 0) begin x.base = reg_(x.rm, 1); bp = x.rm == 5; end
        end else if (x.mem) begin
            case (x.rm)
                0: begin x.base = reg_(3, 0); x.idx = reg_(6, 0); end
                1: begin x.base = reg_(3, 0); x.idx = reg_(7, 0); end
                2: begin x.base = reg_(5, 0); x.idx = reg_(6, 0); bp = 1; end
                3: begin x.base = reg_(5, 0); x.idx = reg_(7, 0); bp = 1; end
                4: x.base = reg_(6, 0);
                5: x.base = reg_(7, 0);
                6: if (mod != 0) begin x.base = reg_(5, 0); bp = 1; end
                default: x.base = reg_(3, 0);
            endcase
        end
        if (!segv) x.seg = bp ? 3'd2 : 3'd3;
        x.disp = i.dsz == 1 ? {{24{t[7]}}, t[7:0]} : i.dsz == 2 ? {16'b0, t[15:0]} : i.dsz == 4 ? t[31:0] : 32'b0;
        u = t >> {i.dsz, 3'b0};
        x.imm = i.im8 ? {{24{u[7]}}, u[7:0]} : x.os ? u[31:0] : {{16{u[15]}}, u[15:0]};
        x.imm2 = u[23:16];
        if (!x.tb) case (x.op)
            8'hc2, 8'hca, 8'hc8: x.imm = {16'b0, u[15:0]};
            8'h9a, 8'hea: x.disp = {16'b0, x.os ? u[47:32] : u[31:16]};
            8'hcb: x.imm = 0;
            default: ;
        endcase
        n = 5'(i.len) + 5'(pf.n);
        x.len = n[3:0]; x.bad = n > 15; x.v = 1; x.la = la; x.nla = nla;
    end
endmodule
