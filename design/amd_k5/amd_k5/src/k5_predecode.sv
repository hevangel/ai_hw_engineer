// Predecoder: length, opcode position and ROP count of the x86 instruction
// that starts at byte 0 of `w`. The results become the five predecode bits
// per byte that the instruction cache stores (TRM 18524C sec. 2.1; SDG
// 20007E tables A-7 and A-19): start, end, opcode, and a two-bit map holding
// the number of fastpath ROPs (1-3) or 0 for a microcode instruction.
module k5_predecode (
    input  logic [127:0] w,
    input  logic         d,         // CS.D
    output logic [3:0]   len,       // 1-15
    output logic [3:0]   opos,      // offset of the opcode byte (after 0Fh)
    output logic [1:0]   map,
    output logic         bad        // longer than 15 bytes
);
    logic osz, asz, go, tb;
    logic [4:0] i, n;
    logic [7:0] op, mrm, sib;
    logic hasm, mem, idx;
    logic [2:0] ireg;
    logic [1:0] m;
    always_comb begin
        osz = d; asz = d; go = 1; i = 0;
        for (int k = 0; k < 15; k++) if (go) begin
            case (w[8*k +: 8])
                8'h66: begin osz = !d; i = i + 1; end
                8'h67: begin asz = !d; i = i + 1; end
                8'h26, 8'h2e, 8'h36, 8'h3e, 8'h64, 8'h65, 8'hf0, 8'hf2, 8'hf3: i = i + 1;
                default: go = 0;
            endcase
        end
        op = 8'(w >> {i, 3'b0});
        tb = op == 8'h0f;
        if (tb) begin i = i + 1; op = 8'(w >> {i, 3'b0}); end
        opos = i[3:0];
        mrm = 8'(w >> {i + 5'd1, 3'b0});
        sib = 8'(w >> {i + 5'd2, 3'b0});
        ireg = mrm[5:3];
        if (!tb)
            hasm = (op[7:6] == 0 && !op[2]) || op == 8'h62 || op == 8'h63 || op == 8'h69 || op == 8'h6b ||
                   op[7:4] == 8 || op[7:1] == 7'h60 || op[7:2] == 6'h31 || op[7:2] == 6'h34 ||
                   op[7:3] == 5'h1b || op[7:1] == 7'h7b || op[7:1] == 7'h7f;
        else
            hasm = op[7:2] == 0 || op[7:2] == 6'h08 || op[7:4] == 4'h9 || (op[7:4] == 4'ha && op[2:0] >= 3 && op[2:0] != 6 && !(op[2:0] == 7 && !op[3])) ||
                   (op[7:4] == 4'hb && op != 8'hb8 && op != 8'hb9) || op[7:1] == 7'h60 || op == 8'hc7;
        mem = hasm && mrm[7:6] != 3 && !(tb && op[7:2] == 6'h08);
        idx = mem && (asz ? mrm[2:0] == 4 && sib[5:3] != 4 : !mrm[2]);
        n = i + 5'd1 + 5'(hasm);
        if (mem) begin
            if (asz) begin
                if (mrm[2:0] == 4) n = n + 1;
                if (mrm[7:6] == 1) n = n + 1;
                else if (mrm[7:6] == 2 || mrm[2:0] == 5 || (mrm[2:0] == 4 && sib[2:0] == 5)) n = n + 4;
            end else begin
                if (mrm[7:6] == 1) n = n + 1;
                else if (mrm[7:6] == 2 || mrm[2:0] == 6) n = n + 2;
            end
        end
        // Immediate operands
        if (!tb) begin
            if ((op[7:6] == 0 && op[2:0] == 4) || op == 8'h6a || op == 8'h6b || op[7:4] == 7 || op == 8'h80 || op == 8'h82 ||
                op == 8'h83 || op == 8'ha8 || op[7:3] == 5'h16 || op[7:1] == 7'h60 || op == 8'hc6 || op == 8'hcd ||
                op[7:1] == 7'h6a || op[7:3] == 5'h1c || op == 8'heb || (op == 8'hf6 && ireg[2:1] == 0)) n = n + 1;
            if ((op[7:6] == 0 && op[2:0] == 5) || op == 8'h68 || op == 8'h69 || op == 8'h81 || op == 8'ha9 || op[7:3] == 5'h17 ||
                op == 8'hc7 || op[7:1] == 7'h74 || (op == 8'hf7 && ireg[2:1] == 0)) n = n + (osz ? 5'd4 : 5'd2);
            if (op == 8'hc2 || op == 8'hca) n = n + 2;
            if (op == 8'hc8) n = n + 3;
            if (op == 8'h9a || op == 8'hea) n = n + (osz ? 5'd6 : 5'd4);
            if (op[7:2] == 6'h28) n = n + (asz ? 5'd4 : 5'd2);
        end else begin
            if (op == 8'ha4 || op == 8'hac || op == 8'hba) n = n + 1;
            if (op[7:4] == 8) n = n + (osz ? 5'd4 : 5'd2);
        end
        bad = i > 14 || n > 15;
        len = bad ? 4'd15 : n[3:0];
        // ROPs of the fastpath instructions, from SDG tables 2-1 and 2-3
        m = 0;
        if (!tb) casez (op)
            8'b00???0??: m = !mem ? 2'd1 : (op[1] || op[5:3] == 7) ? 2'd2 : 2'd3;
            8'b00???10?: m = 1;
            8'b0100????: m = 1;
            8'b01010???: m = 2;
            8'b01011???: m = op[2:0] == 4 ? 2'd3 : 2'd2;
            8'h68, 8'h6a: m = 3;
            8'h69, 8'h6b: m = mem ? 2'd3 : 2'd2;
            8'b0111????: m = 1;
            8'b100000??: m = !mem ? 2'd1 : ireg == 7 ? 2'd2 : 2'd3;
            8'b1000010?: m = mem ? 2'd2 : 2'd1;
            8'b1000011?: m = 3;
            8'b1000100?: m = mem && idx ? 2'd2 : 2'd1;
            8'b1000101?: m = 1;
            8'h8d: m = mem ? 2'd1 : 2'd0;
            8'h8f: m = mem || ireg != 0 ? 2'd0 : mrm[2:0] == 4 ? 2'd3 : 2'd2;
            8'h90: m = 1;
            8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97: m = 3;
            8'h98, 8'h99, 8'h9b, 8'h9e, 8'h9f: m = 1;
            8'b101000??: m = 1;
            8'ha8, 8'ha9: m = 1;
            8'b1011????: m = 1;
            8'b1100000?, 8'b110100??: m = mem ? 2'd3 : 2'd1;
            8'hc3: m = 3;
            8'b1100011?: m = ireg != 0 ? 2'd0 : !mem ? 2'd1 : idx ? 2'd3 : 2'd2;
            8'hc9: m = 3;
            8'he2: m = 2;
            8'he3, 8'he9, 8'heb: m = 1;
            8'hf5, 8'hf8, 8'hf9: m = 1;
            8'b1111011?: case (ireg)
                0, 1: m = mem ? 2'd2 : 2'd1;
                2, 3: m = mem ? 2'd3 : 2'd1;
                4, 5: m = mem ? 2'd3 : 2'd2;
                default: m = 0;
            endcase
            8'b1111111?: case (ireg)
                0, 1: m = mem ? 2'd3 : 2'd1;
                4: m = !op[0] ? 2'd0 : mem ? 2'd2 : 2'd1;
                6: m = !op[0] || mem ? 2'd0 : 2'd2;
                default: m = 0;
            endcase
            // x87
            8'hd8: m = mem ? 2'd3 : 2'd2;
            8'hd9: if (mem) m = ireg == 0 ? 2'd3 : 2'd0;
                   else casez (mrm[5:0])
                       6'b000???: m = 2;                              // FLD ST(i)
                       6'b001???, 6'b010000: m = 1;                   // FXCH, FNOP
                       6'b10000?, 6'b10010?: m = 2;                   // FCHS FABS FTST FXAM
                       6'b111010, 6'b111100, 6'b111101: m = 2;        // FSQRT FRNDINT FSCALE
                       default: m = 0;
                   endcase
            8'hda: m = !mem && mrm[5:0] == 6'h29 ? 2'd2 : 2'd0;
            8'hdb: m = mem && ireg == 0 ? 2'd3 : 2'd0;
            8'hdc: m = mem ? 2'd0 : 2'd2;
            8'hdd: m = mem || ireg < 2 || ireg > 5 ? 2'd0 : 2'd2;
            8'hde: m = mem || (ireg == 3 && mrm[2:0] != 1) || ireg == 2 ? 2'd0 : 2'd2;
            8'hdf: m = mem && ireg == 0 ? 2'd3 : 2'd0;
            default: m = 0;
        endcase
        else casez (op)
            8'b1000????: m = 1;
            8'b1001????: m = mem ? 2'd3 : 2'd1;
            8'ha3, 8'hab, 8'hb3, 8'hbb: m = mem ? 2'd0 : 2'd1;
            8'ha4, 8'ha5, 8'hac, 8'had: m = mem ? 2'd0 : 2'd2;
            8'haf: m = mem ? 2'd3 : 2'd2;
            8'hb6, 8'hb7, 8'hbe, 8'hbf, 8'hbc, 8'hbd: m = mem ? 2'd2 : 2'd1;
            8'hba: m = !ireg[2] ? 2'd0 : !mem ? 2'd1 : ireg == 4 ? 2'd2 : 2'd3;
            8'b11001???: m = 1;
            default: m = 0;
        endcase
        // ASSUMPTION A9: the map bits of the other bytes mark them as predecoded.
        map = bad ? 2'd0 : m;
    end
endmodule
