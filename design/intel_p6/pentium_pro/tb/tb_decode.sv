// Compares the microcode decoders with the first decoder, over every opcode,
// ModRM register and r/m field, operand and address size, prefix and random
// addresses and immediates, through every line of a sequence.
module tb_decode;
    import p6_pkg::*, p6_ucode_pkg::*;
    logic clk = 0;
    insn_t x; sys_t sys; logic df = 0;
    logic go_on = 0; line_t line = L_FAULT; logic [5:0] it = 0;
    uop_t [3:0] u; uop_t [0:0] u1; logic one, one1; logic [2:0] n, n1; logic more, pass, br, dir, br1, dir1; line_t next; btype_t bt, bt1; logic [31:0] tl, tl1; logic tl_ok, tl_ok1;
    logic df_n; assign df_n = !x.tb && x.op[7:1] == 7'h7e ? x.op[0] : df;
    p6_decode #(.N(4)) d0 (.direct(dir), .fps(FPS_RESET), .fps_n(), .*);
    p6_decode #(.N(1)) d1 (.x, .sys, .df(1'b0), .df_n, .fps(FPS_RESET), .fps_n(), .go_on(1'b0), .line(L_FAULT), .it(6'd0), .u(u1), .one(one1), .n(n1), .more(), .pass(), .next(),
        .br(br1), .direct(dir1), .bt(bt1), .tl(tl1), .tl_ok(tl_ok1));
    logic [5:0] rit = 0; logic [4:0] at = 0;
    uop_t [3:0] r; logic [4:0] rn; logic rmore, rbr, rdir; btype_t rbt; logic [31:0] rtgt;
    p6_flow_ref #(.N(4)) ref_ (.x, .sys, .it(rit), .skip(at), .df, .u(r), .n(rn), .more(rmore), .br(rbr), .direct(rdir), .bt(rbt), .tgt(rtgt));

    // Fields without a meaning are cleared: an absent operand, the size of an absent destination of a memory micro-op
    function automatic uop_t norm(input uop_t i);
        uop_t o;
        o = i;
        if (!o.a.v) o.a = '0;
        if (!o.b.v) o.b = '0;
        if (!o.d.v) begin o.d = '0; if (o.port == P_0 || o.port == P_1 || o.port == P_01) o.d.sz = i.d.sz; end
        // MOV r, CR names its destination
        if (o.port == P_STD || (o.port == P_NONE && o.imm[3:0] != 3)) o.d = '0;
        if (o.port == P_NONE && o.imm[9:8] != 2'b01) o.d = '0;
        o.fps = '0; o.fpe = '0;                  // the x87 stack is not part of the reference
        return o;
    endfunction
    bit seen [256]; int lines = 0, words = 0, insns = 0, singles = 0, seed, count;
    function automatic string show(input uop_t o);
        return $sformatf("%s op %0d d %h a %h b %h zero %b bimm %b imm %h fw %b fr %b br %b first %b last %b fault %b sc %0d seg %0d a16 %b bt %0d df %b eip %h next %h", o.port.name(), o.op, o.d, o.a, o.b,
            o.zero, o.bimm, o.imm, o.fw, o.fr, o.br, o.first, o.last, o.fault, o.sc, o.seg, o.a16, o.bt, o.df, o.eip, o.next);
    endfunction
    task automatic fail(input string s);
        $display("FAIL %s: 0F=%0d op %h rg %0d rm %0d mem %0d os %0d as %0d ss32 %0d rep %0d line %s at %0d it %0d", s, x.tb, x.op, x.rg, x.rm, x.mem, x.os, x.as, sys.ss32, x.rep, d0.l.name(), at, it);
        for (int i = 0; i < 4; i++) begin $display("  %0d new %s", i, show(norm(u[i]))); $display("    old %s", show(norm(r[i]))); end
        $fatal(1);
    endtask
    function automatic opnd_t anyr();
        return '{v: $urandom_range(3) != 0, r: 5'($urandom_range(7)), sz: x.as ? 2'd2 : 2'd1, hi: 1'b0};
    endfunction
    task automatic insn(input logic [8:0] op, input logic [2:0] rg, rm, input logic mem);
        int guard;
        x = '0; x.v = 1; {x.tb, x.op} = op; x.rg = rg; x.rm = rm; x.mem = mem;
        {x.os, x.as, x.rep, df, x.hit} = 6'($urandom); if (x.rep == 1) x.rep = 0;
        sys.pe = 1; sys.limit[1] = '1; sys.ss32 = 1'($urandom); sys.cs32 = 1'($urandom); sys.efl = $urandom & ~32'h20000;
        for (int i = 0; i < 6; i++) begin sys.base[i] = $urandom; sys.sel[i] = 16'($urandom); end
        x.la = $urandom; x.nla = x.la + 32'($urandom_range(15, 1)); x.tgt = $urandom; x.rsp = {$urandom, $urandom};
        x.base = anyr(); x.idx = anyr(); x.sc = 2'($urandom); x.seg = 3'($urandom_range(5)); x.disp = $urandom;
        x.imm = $urandom_range(3) == 0 ? 32'($urandom_range(3)) << 5 : $urandom; x.imm2 = 8'($urandom);
        if ($urandom_range(3) == 0) x.imm2[4:0] = 5'($urandom_range(3));
        x.pf = $urandom_range(199) == 0; x.bad = $urandom_range(199) == 0;
        if (x.pf || x.bad) begin x.op = 8'h90; x.tb = 0; end
        go_on = 0; it = 0; at = 0; rit = 0; insns++; guard = 0;
        #1;
        // Half of the predicted targets are right, and a quarter wrong in one bit
        if ($urandom_range(3) != 0) begin x.tgt = rtgt + sys.base[1]; if ($urandom_range(2) == 0) x.tgt[5'($urandom)] ^= 1; #1; end
        if ({br, dir} != {rbr, rdir} || (br && bt != rbt) || (dir && (tl != rtgt + sys.base[1] || tl_ok != (x.tgt == rtgt + sys.base[1])))) fail("branch");
        if (one1 != (rn == 1 && !rmore) || one1 != one) fail("single");
        if (one1) begin
            singles++;
            if (norm(u1[0]) != norm(r[0])) begin $display("  D1 %s", show(norm(u1[0]))); fail("D1"); end
            if (n1 != 1 || br1 != br || dir1 != dir || bt1 != bt || tl1 != tl || tl_ok1 != tl_ok) fail("D1 branch");
        end
        forever begin
            seen[d0.l] = 1; lines++;
            for (int i = 0; i < 32'(n); i++) begin
                words++;
                if (32'(at) + i >= 32'(rn)) begin
                    // ENTER takes a line past the end of a pass
                    fail("too many micro-ops");
                end
                if (norm(u[i]) != norm(r[i])) fail($sformatf("micro-op %0d", i));
            end
            at = at + 5'(n);
            guard++;
            if (at == rn) begin
                if (more != rmore) fail("end");
                if (!more || (x.rep != 0 && x.op != 8'hc8 && it == 2)) break;
                if (!pass) fail("pass");
                at = 0; rit = rit + 1;
            end else if (!more || pass) begin
                fail("end of a line");
            end
            line = next; if (pass) it = it + 1; go_on = 1;
            if (guard > 100) fail("endless");
            #1;
        end
    endtask
    initial begin
        if (!$value$plusargs("n=%d", count)) count = 20;
        for (int k = 0; k < count; k++)
            for (int op = 0; op < 512; op++) if (!(op inside {[9'h0d8:9'h0df], 9'h09b})) for (int rg = 0; rg < 8; rg++) for (int rm = 0; rm < 8; rm++) for (int m = 0; m < 2; m++)
                insn(9'(op), 3'(rg), 3'(rm), 1'(m));
        for (int i = 0; i < 256; i++) begin
            line_t q; q = line_t'(i);
            if (q.name() != "" && !seen[i] && !(q inside {[L_FAR:L_SYSAS]})) begin $display("FAIL: line %s never used", q.name()); $fatal(1); end
        end
        $display("PASS: decoders, %0d instructions (%0d single), %0d lines, %0d micro-ops equal", insns, singles, lines, words);
        $finish;
    end
endmodule
