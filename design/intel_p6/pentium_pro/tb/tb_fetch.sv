// Fetch unit against a sequential model. The code is random bytes with runs of
// prefixes; the predictor claims jumps at random bytes, the cache answers late,
// some pages are missing, and the decoders take instructions irregularly.
module tb_fetch;
    import p6_pkg::*;
    logic clk = 0, rst_n = 0, d32 = 1, go = 0, stop = 0;
    always #1 clk = !clk;
    logic [31:0] go_la = 0, bp_la, t_la, la1;
    logic bp_req, bp_use, bp_hit, t_v, t_hit = 0, t_fault, ic_v, ic_accept, ic_hit = 0;
    logic [3:0] bp_off; logic [31:0] bp_tgt; logic [15:0] bp_known; rsp_t bp_rsp, bp_rsp_b;
    logic [4:3] t_attr = 0, ic_attr;
    logic [35:12] t_pa; logic [35:4] ic_pa; logic [127:0] ic_d;
    insn_t [2:0] x; logic [1:0] x_n, x_room = 0;
    logic empty;
    p6_fetch dut (.*);

    logic [7:0] mem [65536];
    int unsigned salt;
    // What the predictor says about a request; the same request always gets the same answer
    typedef struct packed {logic hit; logic [3:0] off; logic [31:0] tgt; logic [15:0] known; rsp_t rsp, rsp_b;} pred_t;
    function automatic int unsigned mix(input int unsigned a);
        a = (a ^ salt) * 32'h9e3779b1; a ^= a >> 15; a *= 32'h85ebca77; return a ^ (a >> 13);
    endfunction
    function automatic pred_t pred(input logic [31:0] la);
        pred_t p; int unsigned h;
        h = mix({la[31:4], 4'd0});
        p.off = h[3:0]; p.hit = h[5:4] == 0 && p.off >= la[3:0];
        p.tgt = {16'h0, 16'(mix(la ^ 32'h5555))}; p.known = 16'(mix(la ^ 32'h1234));
        p.rsp = rsp_t'({mix(la ^ 32'h77), mix(la ^ 32'h99)}); p.rsp_b = rsp_t'({mix(la ^ 32'haa), mix(la ^ 32'hbb)});
        return p;
    endfunction
    function automatic logic missing(input logic [31:0] la); return la[15:12] == 4'd9; endfunction
    pred_t a; assign a = pred(la1);
    assign bp_hit = a.hit, bp_off = a.off, bp_tgt = a.tgt, bp_known = a.known, bp_rsp = a.rsp, bp_rsp_b = a.rsp_b;
    assign t_fault = missing(t_la), t_pa = {8'h0, t_la[27:12]};
    always_comb for (int i = 0; i < 16; i++) ic_d[8*i +: 8] = ic_hit ? mem[{ic_pa[15:4], 4'(i)}] : 8'(i * 37 + 1);

    // Model: address of the next instruction, and the request that brought its chunk
    logic [31:0] pc, req; int np; bit dead, wide;
    logic [14:0][7:0] rb; insn_t r, rr; logic [4:0] rlen;
    p6_predec_ref ref_ (.b(rb), .d32, .x(rr), .len(rlen));
    int n = 0, hits = 0, fixes = 0, faults = 0, longs = 0, prefixed = 0, three = 0, seed, count;
    task automatic start(input logic [31:0] la);
        pc = la; req = la; np = 0; dead = 0;
    endtask
    task automatic fail(input string s, input insn_t i);
        $display("FAIL %s at %h, instruction %0d: %h", s, pc, n, rb);
        $display("  core  len %0d bad %b pf %b nla %h os %b as %b seg %0d rep %0d known %b hit %b tgt %h rsp %h", i.len, i.bad, i.pf, i.nla, i.os, i.as, i.seg, i.rep, i.known, i.hit, i.tgt, i.rsp);
        $display("  model len %0d bad %b pf %b nla %h os %b as %b seg %0d rep %0d known %b hit %b tgt %h rsp %h", r.len, r.bad, r.pf, r.nla, r.os, r.as, r.seg, r.rep, r.known, r.hit, r.tgt, r.rsp);
        $display("  other fields: core op %h rg %0d rm %0d mem %b base %h idx %h sc %0d disp %h imm %h imm2 %h, model op %h rg %0d rm %0d mem %b base %h idx %h sc %0d disp %h imm %h imm2 %h", i.op, i.rg, i.rm, i.mem, i.base, i.idx, i.sc, i.disp, i.imm, i.imm2, r.op, r.rg, r.rm, r.mem, r.base, r.idx, r.sc, r.disp, r.imm, r.imm2); $fatal(1);
    endtask
    // One instruction of the core against the model
    task automatic take(input insn_t i);
        logic [31:0] e, q, qn; pred_t p; bit again, pf, h; int m, k; bit many;
        do begin
            again = 0; pf = 0; h = 0; q = req; m = np;
            for (int j = 0; j < 15; j++) rb[j] = mem[16'(pc + j)];
            #0.002;                              // the reference is combinational
            r = rr;
            // Above 15 bytes only the refusal counts. The reference sees 15 bytes, so the end is taken from the core
            k = 0; while (k < 15 && rb[k] inside {8'h26, 8'h2e, 8'h36, 8'h3e, [8'h64:8'h67], 8'hf0, 8'hf2, 8'hf3}) k++;
            many = k == 15 || rlen > 15;
            e = many ? i.nla - 32'd1 : pc + 32'(rlen) - 1;
            // Chunk by chunk to the last byte
            forever begin
                p = pred(q); if (m != 0) begin p.hit = 0; p.known = 0; end
                if (missing(q)) begin pf = 1; break; end
                if (p.hit && (q[31:4] != e[31:4] || p.off < e[3:0])) begin again = 1; break; end
                if (q[31:4] == e[31:4]) begin h = p.hit && p.off == e[3:0]; break; end
                q = {q[31:4] + 28'd1, 4'd0}; if (m != 0) m--;
            end
            if (again) begin req = pc; np = 2; fixes++; end
        end while (again);
        if (i.pf !== pf || i.la !== pc) fail("address or missing page", i);
        if (pf) begin faults++; dead = 1; return; end
        if (many) begin if (!i.bad) fail("length not refused", i); longs++; end
        else begin
            r.la = pc; r.nla = e + 1; r.bad = 0; r.len = rlen[3:0]; r.pf = 0;
            r.hit = h; r.known = p.known[e[3:0]]; r.tgt = h ? p.tgt : i.tgt; r.rsp = h ? p.rsp : p.rsp_b;
            begin
                // Fields that the instruction does not have show the bytes behind it
                if (!ref_.m) begin i.mod_bits = r.mod_bits; i.rg = r.rg; i.rm = r.rm; end
                if (ref_.isz == 0) i.imm = r.imm;
                if (r.tb || r.op != 8'hc8) i.imm2 = r.imm2;
                if (i !== r) fail("instruction", i);
            end
        end
        n++; if (k > 1) prefixed++;
        if (h) begin hits++; pc = p.tgt; req = p.tgt; np = 0; end
        else begin pc = e + 1; if (q[31:4] != pc[31:4]) begin q = {q[31:4] + 28'd1, 4'd0}; if (m != 0) m--; end req = q; np = m; end
    endtask
    initial begin
        int w;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("n=%d", count)) count = 1000000;
        w = $urandom(seed); salt = $urandom; d32 = seed[0];
        for (int i = 0; i < 65536; i++) mem[i] = 8'($urandom);
        for (int i = 0; i < 1500; i++) begin
            int at, l; at = $urandom_range(65535); l = $urandom_range(9) == 0 ? $urandom_range(17) : $urandom_range(4, 1);
            for (int j = 0; j < l; j++) case ($urandom_range(10))
                0: mem[16'(at + j)] = 8'h26; 1: mem[16'(at + j)] = 8'h2e; 2: mem[16'(at + j)] = 8'h36; 3: mem[16'(at + j)] = 8'h3e; 4: mem[16'(at + j)] = 8'h64; 5: mem[16'(at + j)] = 8'h65;
                6: mem[16'(at + j)] = 8'h66; 7: mem[16'(at + j)] = 8'h67; 8: mem[16'(at + j)] = 8'hf0; 9: mem[16'(at + j)] = 8'hf2; default: mem[16'(at + j)] = 8'hf3;
            endcase
        end
        repeat (3) @(negedge clk);
        rst_n = 1;
        w = 0; dead = 1;
        while (n < count) begin
            @(negedge clk);
            go = 0; stop = 0;
            if (dead ? $urandom_range(3) == 0 : $urandom_range(299) == 0) begin
                go = $urandom_range(7) != 0; stop = !go; go_la = {16'h0, 16'($urandom)};
            end
            // Quiet phases with everything ready, and irregular ones
            if ($urandom_range(99) == 0) wide = !wide;
            x_room = wide ? 2'd3 : 2'($urandom); ic_hit = wide || $urandom_range(3) != 0; t_hit = wide || $urandom_range(3) != 0;
            #0.5;
            // A missing page is reported until the next start
            if (dead && x_n != 0 && !(x_n == 1 && x[0].pf)) begin $display("FAIL instruction after the end"); $fatal(1); end
            if (!dead) begin
                if (x_n > x_room) begin $display("FAIL no room"); $fatal(1); end
                if (x_n == 3) three++;
                for (int i = 0; i < 32'(x_n) && !dead; i++) take(x[i]);
                w = x_n != 0 ? 0 : w + 1;
                if (w > 400) begin $display("FAIL nothing arrives at %h", pc); $fatal(1); end
            end
            if (stop) dead = 1;
            if (go) begin start(go_la); w = 0; end
        end
        $display("PASS fetch seed %0d: %0d instructions, %0d predicted jumps, %0d inside of an instruction, %0d missing pages, %0d with several prefixes, %0d too long, %0d times three",
            seed, n, hits, fixes, faults, prefixed, longs, three);
        $finish;
    end
    always_ff @(posedge clk) if (bp_req) la1 <= bp_la;
endmodule
