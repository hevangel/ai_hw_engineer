// A decoder: up to N micro-ops per clock (4 for D0, 1 for D1 and D2).
// D0 is also the microcode sequencer. An instruction of more than one line
// stays in front of it, and `go_on` makes it read the line `line` instead of
// the first one.
module p6_decode
    import p6_pkg::*, p6_ucode_pkg::*;
#(parameter int N = 4) (
    input  insn_t        x,
    input  sys_t         sys,
    input  logic         df, df_n,               // direction flag before and after the instruction
    input  fps_t         fps,                    // x87 stack before it
    output fps_t         fps_n,                  // ... and after it
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic         go_on,
    input  line_t        line,
    input  logic [5:0]   it,                     // pass through the sequence
    /* verilator lint_on UNUSEDSIGNAL */
    output uop_t [N-1:0] u,
    output logic         one,                    // a single micro-op
    output logic [2:0]   n,                      // micro-ops of this line
    output logic         more, pass,             // another line follows; it belongs to the next pass
    output line_t        next,
    output logic         br, direct,             // a branch; its target is known now
    output btype_t       bt,
    output logic [31:0]  tl,                     // ... as a linear address
    output logic         tl_ok                   // it is the predicted one
);
    line_t       first, l, rnext;
    seq_t        seq;
    uw_t [N-1:0] t;
    logic [9:0]  flt;
    logic [31:0] ip, nip, tgt, off, ret, it0, it1, ent;
    logic [4:0]  fx; fpa_t fa; logic [31:0] fc;
    p6_xlat u_xlat (.x, .sys, .l(first), .flt, .br, .direct, .bt, .fx, .fa, .fc);
`ifdef PENTIUM_II
    // Name the physical slot after FXCH, regardless of TOP.
    wire mm = flt == V_MMX;
    wire mm_dword = x.op inside {8'h60,8'h61,8'h62,8'h6e,8'h7e};
    wire mm_shift = x.op inside {[8'h71:8'h73]};
    wire mm_reverse = x.op inside {8'h7e, 8'h7f};
    wire mm_move = mm_reverse || x.op inside {8'h6e, 8'h6f};
    wire [7:0] mm_op = mm_shift ? {2'b11, x.rg[2:1], x.op[3:0]} : x.op;
    wire [4:0] mm_r = {2'b10, fps.map[x.rg]};
    wire [4:0] mm_rm = {2'b10, fps.map[x.rm]};
    always_comb begin
        fps_n = N == 1 ? fps : fp_step(fps, fa, x.rm);
        if (mm) begin fps_n.top = 0; fps_n.empty = {8{x.op == 8'h77}}; end
    end
`else
    assign fps_n = N == 1 ? fps : fp_step(fps, fa, x.rm);
`endif
    assign one = first < L_ALU_M1;
    assign l = N == 1 ? line_t'({2'b0, first[5:0]}) : go_on ? line : first;
    p6_urom #(.N(N)) u_rom (.l, .w(t), .n, .seq, .next(rnext));

    assign ip = x.la - sys.base[1];
    assign nip = x.nla - sys.base[1];
    // The target from the linear address, with one addition in each path:
    // nla - base + imm as offset, nla + imm as linear address. With 16-bit
    // offsets the lower half of the sum is right, and the upper half is that of
    // the base, plus one if the lower half has passed it.
    logic [31:0] cs, cc, sum, same;
    assign cs = x.nla ^ ~sys.base[1] ^ x.imm;
    assign cc = {(x.nla[30:0] & ~sys.base[1][30:0]) | (x.nla[30:0] & x.imm[30:0]) | (~sys.base[1][30:0] & x.imm[30:0]), 1'b1};
    assign tgt = (cs + cc) & (x.os ? 32'hffffffff : 32'hffff);
    assign sum = x.nla + x.imm;
    assign tl = x.os ? sum : {sys.base[1][31:16] + 16'(sum[15:0] < sys.base[1][15:0]), sum[15:0]};
    // nla + imm == x.tgt without a carry chain: the carries that the sum bits imply are those that occur
    assign same = x.nla ^ x.imm ^ x.tgt ^ {(x.nla[30:0] & x.imm[30:0]) | ((x.nla[30:0] | x.imm[30:0]) & ~x.tgt[30:0]), 1'b0};
    assign tl_ok = x.os ? same == 0 : tl == x.tgt;
    if (N > 1) begin : g_sums
        logic [2:0] size;
        logic [6:0] level;
        assign size = x.os ? 3'd4 : 3'd2;
        assign level = {1'b0, it} + 7'd1;
        assign off = x.disp + (x.base.v && x.base.r == 4 ? 32'(size) : 32'd0);
        assign ret = x.imm + 32'(size);
        // -(it + 1) * size is the complement of it * size + size - 1
        logic [31:0] ones;
        assign ones = x.os ? {24'b0, it, 2'b11} : {25'b0, it, 1'b1};
        assign it0 = -(x.os ? {24'b0, it, 2'b00} : {25'b0, it, 1'b0});
        assign it1 = ~ones;
        assign ent = ~(ones + x.imm);
        always_comb begin
            next = rnext;
            if (seq == S_ENTER) next = x.imm2[4:0] == 0 ? L_ENTER_0 : level < {2'b0, x.imm2[4:0]} ? L_ENTER_L : L_ENTER_F;
            more = seq != S_END;
            pass = seq == S_LOOP || (seq == S_ENTER && x.imm2[4:0] != 0);
        end
    end else begin : g_no_sums
        /* verilator lint_off UNUSEDSIGNAL */
        logic unused;
        assign unused = ^{rnext, seq};
        /* verilator lint_on UNUSEDSIGNAL */
        assign off = 0; assign ret = 0; assign it0 = 0; assign it1 = 0; assign ent = 0;
        assign next = L_FAULT; assign more = 0; assign pass = 0;
    end

    // Pending #MF is checked at retirement. The non-waiting control
    // instructions must still run so the handler can read and clear status.
    logic esc, no_wait, control_fp;
    assign esc = !x.tb && x.op[7:3] == 5'b11011 && first != L_FAULT;
    assign no_wait = (x.mem && (x.op == 8'hd9 || x.op == 8'hdd) && x.rg >= 6) ||
                     (!x.mem && x.op == 8'hdb && x.rg == 4 && (x.rm == 2 || x.rm == 3)) ||
                     (!x.mem && x.op == 8'hdf && x.rg == 4 && x.rm == 0);
    assign control_fp = no_wait || (x.mem && ((x.op == 8'hd9 && x.rg >= 4) ||
                                               (x.op == 8'hdd && x.rg == 4)));
    uop_t [N-1:0] f;
    for (genvar i = 0; i < N; i++) begin : g_slot
        p6_fill #(.SIMPLE(N == 1)) u_fill (.t(t[i]), .x, .sys, .df, .nip, .tgt, .off, .ret, .it0, .it1, .ent, .flt, .fps, .fx, .fa(N == 1 ? FA_NONE : fa), .fc, .u(f[i]));
        always_comb begin
            u[i] = f[i];
`ifdef PENTIUM_II
            if (i == 1 && mm && x.mem) u[i].op[1:0] = mm_dword ? 2'd2 : 2'd3;
            if (i == 2 && l == L_MMX_ST) begin
                u[i].b = '{1'b1, mm_r, 2'd2, 1'b0};
                u[i].fps = fps_n;
            end
            if ((i == 0 && mm && !x.mem) || (i == 2 && l == L_MMX_LD)) begin
                u[i] = '0;
                u[i].op = X_MMX;
                u[i].fps = fps_n;
                u[i].imm = {15'b0, mm_shift, x.imm[7:0], mm_op};
                // ASSUMPTION: simple operations share the two ALU ports.
                case (mm_op)
                    8'hd5, 8'he5, 8'hf5: u[i].port = P_0;
                    8'hd1, 8'hd2, 8'hd3, 8'he1, 8'he2,
                    8'hf1, 8'hf2, 8'hf3: u[i].port = P_1;
                    default: u[i].port = P_01;
                endcase
                if (x.op != 8'h77) begin
                    u[i].d = '{1'b1, mm_shift || mm_reverse ? mm_rm : mm_r, 2'd2, 1'b0};
                    u[i].a = '{!mm_move, mm_shift ? mm_rm : mm_r, 2'd2, 1'b0};
                    u[i].b = '{!mm_shift, mm_reverse ? mm_r : mm_rm, 2'd2, 1'b0};
                    if (x.mem) u[i].b.r = 5'd24; // FT0, renamed by the load
                    else if (x.op == 8'h6e) u[i].b.r = {2'b0, x.rm};
                    if (x.op == 8'h7e) u[i].d.r = {2'b0, x.rm};
                end
            end
`endif
            if (l == L_SYSA && i == 1) u[i].a16 = !x.as;
            // Keep stores and register updates speculative until a taken
            // near transfer has passed the CS check. Let operand loads retire
            // first so a page fault can still reach the head of the ROB.
            if (sys.limit[1] != 32'hffffffff) case (l)
                L_CALL, L_CALL_R: if (i == 0) u[i].check_br = 3;
                L_CALL_SP, L_CALL_M: if (i == 1) u[i].check_br = 3;
                L_RET, L_RETI: if (i == 1) u[i].check_br = 1;
                L_LOOP: if (i == 0) u[i].check_br = 1;
                L_LOOPE, L_LOOPNE: if (i == 0) u[i].check_br = 2;
                default: ;
            endcase
            u[i].eip = ip; u[i].next = nip; u[i].rsp = x.rsp; u[i].df = df_n; u[i].bt = bt;
            u[i].first = i == 0 && !(N > 1 && go_on);
            u[i].fp_wait = u[i].first && ((esc && !no_wait) || (!x.tb && x.op == 8'h9b && first != L_FAULT));
`ifdef PENTIUM_II
            if (flt == V_MMX) u[i].fp_wait = u[i].first;
`endif
            u[i].fp_record = esc && !control_fp;
            if (esc) u[i].fp_opcode = {x.op[2:0], x.mod_bits, x.rg, x.rm};
            u[i].last = 3'(i + 1) == n && (seq == S_END || seq == S_LOOP);
            u[i].rmw = f[i].port == P_LD && l inside {
                L_ALU_M, L_ADC_M, L_INC_M, L_NOT_M, L_NEG_M, L_XCHG_M, L_XADD_M,
                L_CX_M, L_CX8, L_BTW, L_BTIW_M, L_ARPL_M, L_SHI_M, L_SHC_M, L_SHZ_M,
                L_RCI_M, L_RCC_M, L_RCZ_M, L_SHLDI_M, L_SHLDC_M, L_SHLDZ_M,
                L_SHRDI_M, L_SHRDC_M, L_SHRDZ_M};
            u[i].locked = first != L_FAULT && (x.lock || first == L_XCHG_M);
            u[i].rep_end = u[i].last && seq == S_LOOP;
        end
    end
endmodule
