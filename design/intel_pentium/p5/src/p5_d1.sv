// One D1 decoder: finds the fields and length of the instruction whose
// opcode is at win[0]. The front end removes prefixes first, one per clock
// as on the P5 (Intel 241428-003 ch. 2). Intel 241430-004 ch. 25 and
// appendix A define the opcode map, ModR/M, SIB, displacement and immediate.
module p5_d1 import p5_pkg::*; (
    input  logic [14:0][7:0] win,
    input  logic [5:0] avail,        // valid bytes in win
    input  logic code32,
    input  logic f_osz, f_asz,       // 66 and 67 prefixes seen
    input  logic [3:0] np,           // prefix bytes already removed
    output logic complete,
    output logic too_long,           // more than 15 bytes
    output logic near_branch,        // looked up in the BTB
    output logic [3:0] len,          // without prefixes
    output logic osz, asz, two, has_modrm, disp_and_imm,
    output logic [7:0] op, modrm, sib,
    output logic [31:0] disp, imm,
    output logic [15:0] imm2
);
    function automatic logic modrm1(input logic [7:0] o);
        modrm1 = (o[7:6] == 2'b00 && o[2] == 1'b0) || o == 8'h62 || o == 8'h63 || o == 8'h69 ||
                 o == 8'h6b || o[7:4] == 4'h8 || o == 8'hc0 || o == 8'hc1 ||
                 (o >= 8'hc4 && o <= 8'hc7) || (o >= 8'hd0 && o <= 8'hd3) ||
                 o[7:3] == 5'b11011 || o == 8'hf6 || o == 8'hf7 || o == 8'hfe || o == 8'hff;
    endfunction
    function automatic logic modrm2(input logic [7:0] o);
        modrm2 = o <= 8'h03 || (o >= 8'h20 && o <= 8'h23) || o[7:4] == 4'h9 ||
                 o == 8'ha3 || o == 8'ha4 || o == 8'ha5 || o == 8'hab || o == 8'hac ||
                 o == 8'had || o == 8'haf || (o >= 8'hb0 && o <= 8'hb7) ||
                 (o >= 8'hba && o <= 8'hbf) || o == 8'hc0 || o == 8'hc1 || o == 8'hc7;
    endfunction
    // Immediate bytes, given the operand size and the ModR/M reg field.
    function automatic logic [2:0] imm1(input logic [7:0] o, input logic [1:0] r21, input logic o32, input logic a32);
        logic [2:0] z;
        z = o32 ? 3'd4 : 3'd2;
        if (o[7:6] == 2'b00 && o[2:1] == 2'b10) imm1 = o[0] ? z : 3'd1;   // ALU A,imm
        else case (o)
            8'h68, 8'h69, 8'h81, 8'ha9, 8'hc7, 8'he8, 8'he9: imm1 = z;
            8'h6a, 8'h6b, 8'h80, 8'h82, 8'h83, 8'ha8, 8'hc0, 8'hc1, 8'hc6,
            8'hcd, 8'hd4, 8'hd5, 8'heb: imm1 = 3'd1;
            8'hc2, 8'hca, 8'hc8: imm1 = 3'd2;
            8'h9a, 8'hea: imm1 = z;
            8'ha0, 8'ha1, 8'ha2, 8'ha3: imm1 = a32 ? 3'd4 : 3'd2;
            8'hf6: imm1 = r21 == 0 ? 3'd1 : 3'd0;
            8'hf7: imm1 = r21 == 0 ? z : 3'd0;
            default: begin
                if (o[7:4] == 4'h7 || (o >= 8'he0 && o <= 8'he7) || o[7:3] == 5'b10110) imm1 = 3'd1;
                else if (o[7:3] == 5'b10111) imm1 = z;
                else imm1 = 3'd0;
            end
        endcase
    endfunction
    function automatic logic [2:0] imm_two(input logic [7:0] o, input logic o32);
        if (o[7:4] == 4'h8) imm_two = o32 ? 3'd4 : 3'd2;
        else if (o == 8'ha4 || o == 8'hac || o == 8'hba) imm_two = 3'd1;
        else imm_two = 3'd0;
    endfunction

    logic has_sib;
    logic [2:0] nd, ni, n2;
    logic [3:0] p;
    always_comb begin
        osz = code32 ^ f_osz;
        asz = code32 ^ f_asz;
        two = win[0] == 8'h0f;
        op = two ? win[1] : win[0];
        p = two ? 4'd2 : 4'd1;
        has_modrm = two ? modrm2(op) : modrm1(op);
        modrm = has_modrm ? win[p] : 8'h00;
        has_sib = has_modrm && asz && modrm[7:6] != 3 && modrm[2:0] == 4;
        sib = has_sib ? win[p + 4'd1] : 8'h00;
        nd = 0;
        if (has_modrm) begin
            if (modrm[7:6] == 1) nd = 1;
            else if (asz && (modrm[7:6] == 2 || (modrm[7:6] == 0 &&
                     (modrm[2:0] == 5 || (has_sib && sib[2:0] == 5))))) nd = 4;
            else if (!asz && (modrm[7:6] == 2 || (modrm[7:6] == 0 && modrm[2:0] == 6))) nd = 2;
        end
        ni = two ? imm_two(op, osz) : imm1(op, modrm[5:4], osz, asz);
        n2 = two ? 3'd0 : (op == 8'h9a || op == 8'hea) ? 3'd2 : op == 8'hc8 ? 3'd1 : 3'd0;
        p = p + {3'b0, has_modrm} + {3'b0, has_sib};
        disp = 0;
        for (int i = 0; i < 4; i++) if (3'(i) < nd) disp[8*i +: 8] = win[p + 4'(i)];
        p = p + {1'b0, nd};
        imm = 0;
        for (int i = 0; i < 4; i++) if (3'(i) < ni) imm[8*i +: 8] = win[p + 4'(i)];
        p = p + {1'b0, ni};
        imm2 = 0;
        for (int i = 0; i < 2; i++) if (3'(i) < n2) imm2[8*i +: 8] = win[p + 4'(i)];
        len = p + {1'b0, n2};
        disp_and_imm = nd != 0 && ni != 0;
        too_long = {1'b0, np} + {1'b0, len} > 5'd15 && avail >= 6'd16 - {2'b0, np};
        complete = avail >= {2'b0, len} && {1'b0, np} + {1'b0, len} <= 5'd15;
        near_branch = two ? op[7:4] == 4'h8 :
            op[7:4] == 4'h7 || op[7:2] == 6'b111000 || op == 8'he8 || op == 8'he9 || op == 8'heb ||
            op == 8'hc2 || op == 8'hc3 || (op == 8'hff && (modrm[5:3] == 2 || modrm[5:3] == 4));
    end
endmodule
