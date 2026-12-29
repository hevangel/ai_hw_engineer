`timescale 1ns/1ps
// Ports 0 and 1 against vectors from a real processor (alu_vectors.c), with
// random gaps, cancelled micro-ops and the latencies of the specification.
module tb_exec;
    import p6_pkg::*;
    logic clk = 0, rst_n = 0; always #0.5 clk = !clk;
    logic [1:0] ready; iss_t [1:0] iss = '0; wb_t [1:0] wb; logic [31:0] target;
    tag_t head = 0, restart_tag = 0; logic restart = 0, clear = 0;
    p6_port0 p0 (.clk, .rst_n, .ready(ready[0]), .iss(iss[0]), .wb(wb[0]), .head, .restart, .clear, .restart_tag, .fcw(16'h037f));
    p6_port1 p1 (.cs_limit('1), .clk, .rst_n, .ready(ready[1]), .iss(iss[1]), .wb(wb[1]), .target, .br(), .bu());

    typedef struct {int op, sz; logic [79:0] a, b, d; logic [5:0] f, fo, fm; logic [31:0] imm; bit fault, jcc, ptaken; int at, cancelled;} vec_t;
    vec_t v; vec_t pend [40]; bit busy [40]; int fd, n = 0, done = 0, dropped = 0, now = 0, seed; bit have = 0;
    int count [128];
    function automatic bit simple(input int op);
        return !(op inside {[8:15], 20, 21, 23, [24:27], [40:43], [48:51]});
    endfunction
    function automatic bit get();
        int s, t, fl; logic [15:0] ah, dh; logic [63:0] al, bl, dl; int r;
        r = $fscanf(fd, "%d %d %h %h %h %h %h %h %h %h %h %d", v.op, v.sz, ah, al, bl, v.f, v.imm, dh, dl, v.fo, v.fm, fl);
        if (r != 12) return 0;
        v.a = {ah, al}; v.b = {16'b0, bl}; v.d = {dh, dl}; v.fault = fl[0];
        if (v.op == X_RDF) v.imm = 0;            // there imm holds the other bits of EFLAGS
        v.jcc = v.op == X_SET && $urandom_range(1) == 1; v.ptaken = $urandom_range(1) == 1;
        return 1;
    endfunction
    function automatic uop_t mk();
        uop_t u; u = '0; u.op = v.jcc ? {3'b100, v.imm[3:0]} : 7'(v.op); u.d.v = 1; u.d.sz = 2'(v.sz); u.imm = v.imm; u.ptaken = v.ptaken; u.next = ~v.imm; return u;
    endfunction
    function automatic void check(input int p);
        vec_t x; bit ok;
        if (!wb[p].v) return;
        if (!busy[wb[p].tag]) begin $display("FAIL: port %0d, result for a micro-op that is not there, tag %0d", p, wb[p].tag); $fatal(1); end
        x = pend[wb[p].tag]; busy[wb[p].tag] = 0;
        if (x.jcc) ok = wb[p].taken == x.d[0] && wb[p].bad == (x.d[0] != x.ptaken) && target == (x.d[0] ? x.imm : ~x.imm);
        else ok = wb[p].fault == x.fault && (x.fault || (wb[p].d === x.d && ((wb[p].f ^ x.fo) & x.fm) == 0));
        if (!ok) begin
            $display("FAIL: op %0d size %0d a %h b %h f %b imm %h: %h flags %b fault %b, expected %h flags %b mask %b fault %b", x.op, x.sz, x.a, x.b, x.f, x.imm,
                     wb[p].d, wb[p].f, wb[p].fault, x.d, x.fo, x.fm, x.fault); $fatal(1);
        end
        count[x.op]++; done++;
    endfunction
    always @(posedge clk) begin check(0); check(1); now++; end

    // Clocks for m micro-ops of one kind, and from the first to its result
    task automatic rate(input string name, input int op, input int sz, input int m, input int lat, input int total);
        int first, last, sent, got, t0;
        first = -1; sent = 0; got = 0; t0 = now; last = 0;
        while (got < m) begin
            @(negedge clk); iss = '0;
            #0.1;
            if (sent == 0) t0 = now;
            if (sent < m && ready[0]) begin
                iss[0].v = 1; iss[0].tag = 6'(sent % 40); iss[0].u.op = 7'(op); iss[0].u.d.sz = 2'(sz); iss[0].a = 80'd100; iss[0].b = 80'd7;
                pend[sent % 40] = '{op: op, sz: sz, a: 100, b: 7, f: 0, imm: 0, fo: 0, fm: 0, fault: 0, jcc: 0, ptaken: 0, at: now, cancelled: 0,
                    d: op == 48 ? 700 : op == 50 ? (80'd2 << (8 << sz)) + 14 : 107};
                busy[sent % 40] = 1; sent++;
            end
            #0.1; if (wb[0].v) begin got++; if (first < 0) first = now - t0; last = now - t0; end
        end
        $display("%-24s latency %2d, %0d of them in %0d clocks%s", name, first, m, last, first == lat && last == total ? "  ok" : "  FAIL");
        if (first != lat || last != total) $fatal(1);
        @(negedge clk); iss = '0; @(negedge clk);
    endtask
    initial begin
        int oldest, next, p; string file; bit eof;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        void'($urandom(seed)); eof = 0;
        repeat (3) @(negedge clk); rst_n = 1;
        rate("ALU", X_ADD, 2, 20, 1, 20); rate("Multiply", X_MUL, 2, 20, 4, 23);
        rate("Divide, 32 bits", X_DIV, 2, 2, 37, 74); rate("Divide, 16 bits", X_DIV, 1, 2, 21, 42); rate("Divide, 8 bits", X_DIV, 0, 2, 17, 34);
        if (!$value$plusargs("file=%s", file)) file = "work/alu.txt";
        fd = $fopen(file, "r"); if (fd == 0) $fatal(1, "no vectors");
        have = get(); next = 0; head = 0;
        while (have || busy[head]) begin
            @(negedge clk); iss = '0; restart = 0; clear = 0;
            if (busy[head] && now - pend[head].at > 200) begin $display("FAIL: no result of operation %0d", pend[head].op); $fatal(1); end
            while (!busy[head] && head != 6'(next)) head = head == 39 ? 0 : head + 1;
            // Cancel all, or all after one of the waiting micro-ops
            if ($urandom_range(150) == 0) clear = 1;
            else if ($urandom_range(60) == 0) begin restart = 1; restart_tag = 6'((32'(head) + $urandom_range((next - 32'(head) + 40) % 40)) % 40); end
            #0.1;
            for (int k = 0; k < 2; k++) begin
                int q; q = $urandom_range(1);
                if (have && !clear && !restart && (next + 1) % 40 != 32'(head) && $urandom_range(4) != 0) begin
                    p = q == 1 && simple(v.op) ? 1 : v.jcc ? 1 : 0;
                    if (ready[p] && !iss[p].v) begin
                        iss[p].v = 1; iss[p].tag = 6'(next); iss[p].u = mk(); iss[p].a = v.a; iss[p].b = v.b; iss[p].f = v.f;
                        pend[next] = v; pend[next].at = now; busy[next] = 1; next = (next + 1) % 40; n++; have = get();
                    end
                end
            end
            @(posedge clk); #0.1;
            if (clear || restart) for (int t = 0; t < 40; t++) if (busy[t] && (clear || (t - 32'(head) + 40) % 40 > (32'(restart_tag) - 32'(head) + 40) % 40)) begin busy[t] = 0; dropped++; end
        end
        for (int o = 0; o < 52; o++) if (count[o] == 0 && !(o inside {[44:47]})) begin $display("FAIL: operation %0d not tested", o); $fatal(1); end
        $display("exec: PASS, %0d results right, %0d cancelled", done - 46, dropped);
        $finish;
    end
endmodule
