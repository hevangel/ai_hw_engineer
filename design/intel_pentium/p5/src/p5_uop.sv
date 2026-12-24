// Pipe controls of one decoded instruction. An instruction with `fast` clear
// runs in the microcoded sequencer of p5_core. The pairing classes follow
// Intel 241428-003 ch. 2 and 241430-004 appendix F: UV and PU instructions
// may start a pair, UV and PV instructions may complete one.
// The addresses and other fields of the packet are not needed here.
/* verilator lint_off UNUSEDSIGNAL */
module p5_uop import p5_pkg::*; (
    input  packet_t d,
    output uop_t u
);
/* verilator lint_on UNUSEDSIGNAL */
    logic [1:0] mod, osz, bs;
    logic [2:0] rf, rm;
    logic memop, bad;
    logic [7:0] o, addr_regs, rm_mask;
    function automatic logic [7:0] rmask(input logic [2:0] r, input logic [1:0] s);
        rmask = 8'd1 << (s == 0 ? {1'b0, r[1:0]} : r);
    endfunction
    assign {mod, rf, rm} = d.modrm;
    assign memop = d.has_modrm && mod != 3;
    assign osz = d.osz ? 2'd2 : 2'd1;
    assign o = d.op;
    assign bs = o[0] ? osz : 2'd0;

    always_comb begin
        addr_regs = 0;
        if (memop) begin
            if (d.asz) begin
                if (rm == 4) begin
                    if (!(mod == 0 && d.sib[2:0] == 5)) addr_regs[d.sib[2:0]] = 1;
                    if (d.sib[5:3] != 4) addr_regs[d.sib[5:3]] = 1;
                end else if (!(mod == 0 && rm == 5)) addr_regs[rm] = 1;
            end else case (rm)
                0: addr_regs = 8'h48;                    // BX SI
                1: addr_regs = 8'h88;                    // BX DI
                2: addr_regs = 8'h60;                    // BP SI
                3: addr_regs = 8'ha0;                    // BP DI
                4: addr_regs = 8'h40;
                5: addr_regs = 8'h80;
                6: addr_regs = mod == 0 ? 8'h00 : 8'h20;
                default: addr_regs = 8'h08;
            endcase
        end
    end

    // r/m as a destination, a source, or both.
    task automatic rm_op(input logic rd, input logic wr);
        u.a_rm = 1;
        u.dreg = rm;
        if (memop) begin
            u.mrd = rd;
            u.mwr = wr;
            u.clocks = rd && wr ? 2'd2 : rd ? 2'd1 : 2'd0;
        end else begin
            u.dwr = wr;
            if (rd) u.rd = u.rd | rm_mask;
        end
    endtask
    task automatic src_reg(input logic [2:0] r);
        u.b = B_REG;
        u.breg = r;
        u.rd = u.rd | rmask(r, u.size);
    endtask

    always_comb begin
        u = '0;
        bad = 0;
        u.fast = 1;
        u.size = bs;
        u.alu = 5'd13;                                    // MOV
        u.imm = d.imm;
        u.cnt = 5'd1;
        rm_mask = rmask(rm, bs);
        if (d.two) begin
            if (o[7:4] == 4'h8) begin u.br = BR_JCC; u.pv = 1; end
            else if (o[7:4] == 4'h9) begin
                u.size = 0; u.setcc = 1;
                rm_mask = rmask(rm, 2'd0);
                rm_op(1'b0, 1'b1);
            end else if (o == 8'hb6 || o == 8'hb7 || o == 8'hbe || o == 8'hbf) begin
                u.size = o[0] ? 2'd1 : 2'd0;
                u.movx = 1; u.sx = o[3];
                u.b = B_RM; u.dwr = 1; u.dreg = rf;
                if (memop) u.mrd = 1;
                else u.rd = rmask(rm, u.size);
            end else u.fast = 0;
        end else if (o[7:6] == 0 && o[2] == 0) begin       // ALU r/m,r and r,r/m
            u.alu = {2'b0, o[5:3]};
            u.fl = 1;
            u.pu = 1;
            u.pv = o[5:3] != 2 && o[5:3] != 3;            // ADC and SBB: U only
            if (!o[1]) begin
                rm_op(1'b1, o[5:3] != 7);
                src_reg(rf);
            end else begin
                u.b = B_RM; u.dreg = rf; u.dwr = o[5:3] != 7;
                u.rd = rmask(rf, bs);
                if (memop) begin u.mrd = 1; u.clocks = 1; end
                else u.rd = u.rd | rm_mask;
            end
        end else if (o[7:6] == 0 && o[2:1] == 2'b10) begin // ALU acc,imm
            u.alu = {2'b0, o[5:3]};
            u.fl = 1;
            u.pu = 1;
            u.pv = o[5:3] != 2 && o[5:3] != 3;
            u.b = B_IMM; u.dwr = o[5:3] != 7; u.rd = 8'h01;
        end else case (o)
            8'h68, 8'h6a: begin
                u.push = 1; u.size = osz; u.mwr = 1; u.b = B_IMM; u.pu = 1; u.pv = 1;
                if (o == 8'h6a) u.imm = {{24{d.imm[7]}}, d.imm[7:0]};
            end
            8'h80, 8'h81, 8'h82, 8'h83: begin
                u.alu = {2'b0, rf};
                u.fl = 1;
                u.pu = 1;
                u.pv = rf != 2 && rf != 3;
                rm_op(1'b1, rf != 7);
                u.b = B_IMM;
                if (o == 8'h83) u.imm = {{24{d.imm[7]}}, d.imm[7:0]};
            end
            8'h84, 8'h85: begin                             // TEST r/m,r
                u.alu = 12; u.fl = 1;
                u.pu = 1; u.pv = 1;
                rm_op(1'b1, 1'b0);
                src_reg(rf);
            end
            8'h88, 8'h89: begin
                u.pu = 1; u.pv = 1;
                rm_op(1'b0, 1'b1);
                src_reg(rf);
            end
            8'h8a, 8'h8b: begin
                u.pu = 1; u.pv = 1;
                u.b = B_RM; u.dwr = 1; u.dreg = rf;
                if (memop) u.mrd = 1;
                else u.rd = rm_mask;
            end
            8'h8d: begin
                u.size = osz; u.b = B_LEA; u.dwr = 1; u.dreg = rf; u.pu = 1; u.pv = 1;
                bad = !memop;
            end
            8'h90: begin u.pu = 1; u.pv = 1; end
            8'ha0, 8'ha1: begin u.b = B_RM; u.mrd = 1; u.dwr = 1; u.pu = 1; u.pv = 1; end
            8'ha2, 8'ha3: begin u.mwr = 1; u.pu = 1; u.pv = 1; src_reg(3'd0); end
            8'ha8, 8'ha9: begin u.alu = 12; u.fl = 1; u.b = B_IMM; u.rd = 8'h01; u.pu = 1; u.pv = 1; end
            8'hc0, 8'hc1, 8'hd0, 8'hd1: begin              // shift by 1 or an immediate
                u.alu = 5'd16 + {2'b0, rf == 6 ? 3'd4 : rf};
                u.fl = 1;
                u.pu = rf[2] || o[4];                      // rotates pair only by 1
                rm_op(1'b1, 1'b1);
                if (!o[4]) u.cnt = d.imm[4:0];
            end
            8'hc6, 8'hc7: begin
                u.pu = 1; u.pv = 1;
                rm_op(1'b0, 1'b1);
                u.b = B_IMM;
                bad = rf != 0;
            end
            8'he8: begin u.br = BR_CALL; u.push = 1; u.mwr = 1; u.size = osz; u.pv = 1; end
            8'he9, 8'heb: begin u.br = BR_JMP; u.pv = 1; end
            8'hd8, 8'hd9, 8'hda, 8'hdb, 8'hdc, 8'hdd, 8'hde, 8'hdf: begin
                // x87 instructions of the FPU pipeline (p5_fpu); the FPU decides
                // about the operands. Sets and pairs: Intel 241428-003 sec. 3.6.2.
                u.fp = 1;
                u.size = 2;
                if (memop) begin
                    u.mrd = 1;
                    case (o[2:0])
                        0: u.fset = 1;                                  // arithmetic, m32real
                        4: begin u.size = 3; u.fset = 1; end            // m64real
                        1, 5: begin                                     // FLD, FST, FSTP
                            u.size = o[2] ? 2'd3 : 2'd2;
                            u.fset = rf == 0;
                            if (rf == 2 || rf == 3) begin u.mrd = 0; u.mwr = 1; u.clocks = 1; end
                            else bad = rf != 0;
                        end
                        3: bad = rf != 0;                               // FILD m32
                        7: begin u.size = rf == 5 ? 2'd3 : 2'd1; bad = rf != 0 && rf != 5; end
                        default: bad = 1;
                    endcase
                end else case (o[2:0])
                    0, 4, 6: begin                                      // arithmetic, FCOM, FCOMP, FCOMPP
                        u.fset = 1;
                        if (rf[2:1] == 1) bad = o[2:0] == 4 || (o[2:0] == 6 && !(rf == 3 && rm == 1));
                    end
                    1: case (rf)
                        0: u.fset = 1;                                  // FLD ST(i)
                        1: u.fxch = 1;
                        4: begin u.fset = 1; bad = rm != 0 && rm != 1 && rm != 4; end   // FCHS FABS FTST
                        5: begin u.clocks = 1; bad = rm != 0 && rm != 6; end            // FLD1 FLDZ
                        7: bad = rm != 2;                               // FSQRT
                        default: bad = 1;
                    endcase
                    2: begin u.fset = 1; bad = !(rf == 5 && rm == 1); end               // FUCOMPP
                    5: begin u.fset = rf[2]; bad = rf[2:1] != 1 && rf[2:1] != 2; end    // FST, FUCOM
                    7: begin                                            // FNSTSW AX
                        bad = !(rf == 4 && rm == 0);
                        u.size = 1; u.dwr = 1; u.dreg = 0; u.clocks = 1;
                    end
                    default: bad = 1;
                endcase
            end
            8'hf6, 8'hf7: begin
                bad = rf[2];                               // MUL and DIV
                u.fl = rf != 2;
                u.alu = rf == 2 ? 5'd11 : rf == 3 ? 5'd10 : 5'd12;
                u.b = B_IMM;
                rm_op(1'b1, rf[1]);
            end
            8'hfe, 8'hff: begin
                bad = rf[2:1] != 0;
                u.alu = rf[0] ? 5'd9 : 5'd8; u.fl = 1; u.pu = 1; u.pv = 1;
                rm_op(1'b1, 1'b1);
            end
            default: begin
                if (o[7:4] == 4'h4) begin                  // INC, DEC r
                    u.size = osz; u.alu = o[3] ? 5'd9 : 5'd8; u.fl = 1; u.pu = 1; u.pv = 1;
                    u.dreg = o[2:0]; u.dwr = 1; u.rd = rmask(o[2:0], 2'd2);
                end else if (o[7:4] == 4'h5) begin         // PUSH, POP r
                    u.size = osz; u.pu = 1; u.pv = 1;
                    bad = o[2:0] == 4;
                    if (!o[3]) begin u.push = 1; u.mwr = 1; src_reg(o[2:0]); end
                    else begin u.pop = 1; u.mrd = 1; u.b = B_RM; u.dreg = o[2:0]; u.dwr = 1; end
                end else if (o[7:4] == 4'h7) begin u.br = BR_JCC; u.pv = 1; end
                else if (o[7:4] == 4'hb) begin
                    u.size = o[3] ? osz : 2'd0; u.b = B_IMM; u.dreg = o[2:0]; u.dwr = 1; u.pu = 1; u.pv = 1;
                end else u.fast = 0;
            end
        endcase
        if (u.dwr) u.wr = rmask(u.dreg, u.movx ? osz : u.size);
        u.ard = u.b == B_LEA || u.mrd || u.mwr ? addr_regs : 8'h00;
        u.rd = u.rd | u.ard;
        // A partial write merges with the old register, which the pairing
        // rules treat as the same register anyway.
        if (d.lock || d.too_long || bad || !d.valid) begin u.fast = 0; end
        if (!u.fast) begin u.pu = 0; u.pv = 0; u.fp = 0; u.fset = 0; u.fxch = 0; end
        // Prefixes other than the 0F of Jcc confine an instruction to U.
        if (d.prefixed) u.pv = 0;
        if (d.two && u.br != BR_JCC) u.pv = 0;
    end
endmodule
