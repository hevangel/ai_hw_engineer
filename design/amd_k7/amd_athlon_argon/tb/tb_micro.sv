// Stands for the microcode of step 7 in the benches: multiplications, INVLPG, MOV CR3. Everything else of the vector path is an
// invalid opcode.
//
// The last two give a value in register 8 and then stop with X_NM or X_LONG, behind the instruction: the bench does the rest.
module tb_micro
    import k7_pkg::*;
(
    input  mop_t [2:0] dec,
    input  info_t      info,
    output mop_t [2:0] line,
    output info_t      path
);
    always_comb begin
        logic [2:0] x, rm;
        logic       one, mem;
        line = dec;
        x = info.modrm[5:3]; rm = info.modrm[2:0];
        mem = info.modrm[7:6] != 2'b11;
        one = info.opc[7:1] == 7'h7b;
        if (info.vec) begin
            line[1] = '0; line[2] = '0;
            line[0].nop = 1'b0; line[0].bi = 1'b0; line[0].dv = 1'b0; line[0].fw = '0; line[0].fr = '0;
            if ((info.opc == 8'haf || info.opc inside {8'h69, 8'h6b} || (one && x[2:1] == 2'b10)) &&
                    (!mem || dec[0].sz == 2'd2)) begin
                line[0].op = one && !x[0] ? I_MUL : I_IMUL;
                line[0].av = 1'b1; line[0].a = one ? R_AX : 5'(x); line[0].ah = 1'b0;
                line[0].bv = !mem; line[0].mb = mem; line[0].ld = mem;
                line[1].v = 1'b1; line[1].op = I_MULR; line[1].sz = dec[0].sz; line[1].fw = '1;
                if (one) begin
                    line[0].dv = 1'b1; line[0].d = R_AX;
                    line[1].dv = dec[0].sz != 2'd0; line[1].d = R_DX; line[1].cc = 4'd1;
                    if (dec[0].sz == 2'd1) begin line[0].basev = 1'b1; line[0].base = R_DX; end
                end else begin
                    line[1].dv = 1'b1; line[1].d = 5'(x); line[1].cc = 4'd0;
                    if (dec[0].sz == 2'd1) begin line[0].basev = 1'b1; line[0].base = 5'(x); end
                    if (info.opc != 8'haf) begin
                        line[0].bi = 1'b1; line[0].bv = 1'b0; line[0].mb = 1'b0; line[0].ma = mem;
                        line[0].a = 5'(rm); line[0].av = !mem;
                    end
                end
            end else if (info.opc == 8'h01 && x == 3'd7 && mem) begin           // INVLPG
                line[0].exc = X_NONE; line[0].op = I_LEA; line[0].agu = 1'b1; line[0].ld = 1'b0; line[0].st = 1'b0;
                line[0].dv = 1'b1; line[0].d = 5'd8; line[0].av = 1'b0; line[0].bv = 1'b0; line[0].ma = 1'b0; line[0].mb = 1'b0;
                line[1].v = 1'b1; line[1].exc = X_NM;
            end else if (info.opc == 8'h22 && x == 3'd3 && !mem) begin          // MOV CR3
                line[0] = '0; line[0].v = 1'b1; line[0].op = I_MOV; line[0].sz = 2'd2; line[0].dv = 1'b1; line[0].d = 5'd8;
                line[0].bv = 1'b1; line[0].b = 5'(rm);
                line[1].v = 1'b1; line[1].exc = X_LONG;
            end else line[0].exc = X_UD;
        end
    end

    // All places have the address of the instruction. An exception behind it has the next one
    always_comb begin
        path = info;
        if (info.vec) for (int k = 1; k < 3; k++) begin
            path.eip[k] = info.eip[0]; path.len[k] = info.len[0]; path.cl[k] = info.cl[0];
            if (line[k].exc != X_NONE) path.eip[k] = info.eip[0] + 32'(info.len[0]);
        end
    end
endmodule
