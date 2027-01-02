`timescale 1ns/1ps
// The x87 unit against vectors from a real processor (fp_vectors.c), started
// as fast as it takes them, with random gaps and cancellation; and the
// latencies of the specification.
module tb_fpx;
    logic clk = 0, rst_n = 0; always #0.5 clk = !clk;
    logic v = 0, ea = 0, eb = 0, full = 0, kill = 0, ready, done, sf, c1, busy_;
    logic [63:0] killed;
    assign killed = {64{kill}};
    logic [4:0] op = 0; logic [79:0] a = 0, b = 0, d; logic [1:0] pc = 3, rc = 0; logic [5:0] tag = 0, done_tag, exc; logic [2:0] cc;
    logic [1:0] range_mask = 3;
    p6_fpx dut (.*, .busy(busy_));
    typedef struct {int op; int cw; logic [79:0] a, b, d; int f, c1, cc; bit ea, eb, full; int at;} vec_t;
    bit directed = 0; vec_t cur, pend [64]; bit busy [64]; int fd, now = 0, n = 0, checked = 0, cancelled = 0, seed; int count [24];
    int counts_kind [3];
    function automatic bit get();
        int r;
        r = $fscanf(fd, "%d %h %h %h %h %h %d %d", cur.op, cur.cw, cur.a, cur.b, cur.d, cur.f, cur.c1, cur.cc);
        cur.ea = 0; cur.eb = 0; cur.full = 0;
        return r == 8;
    endfunction
    task automatic drive(input vec_t x, input int t);
        v = 1; range_mask = 2'(x.cw >> 3); op = 5'(x.op); a = x.a; b = x.b; pc = 2'(x.cw >> 8); rc = 2'(x.cw >> 10); tag = 6'(t); ea = x.ea; eb = x.eb; full = x.full;
    endtask
    // Only these bits of a result reach memory
    function automatic logic [79:0] stored(input int o);
        return o == 14 ? 80'hffff : o == 15 || o == 12 ? 80'hffffffff : {80{1'b1}};
    endfunction
    always @(posedge clk) begin
        now++;
        if (done && rst_n && !kill && !directed) begin      // in the clock of a cancel they are dropped
            vec_t x;
            if (!busy[done_tag]) begin $display("FAIL: result without an operation, tag %0d", done_tag); $fatal(1); end
            x = pend[done_tag]; busy[done_tag] = 0;
            // An unmasked memory range exception leaves the destination
            // unchanged. Retirement suppresses the unused conversion data.
            if ((!(x.op inside {6, 7, 21, 22, 23}) &&
                 !(x.op inside {12, 13} && (x.f & ~x.cw & 'h18) != 0) &&
                 (d & stored(x.op)) !== x.d) || int'(exc) != x.f || int'(c1) != x.c1 || int'(cc) != x.cc) begin
                $display("FAIL: op %0d cw %h a %h b %h: %h flags %h c1 %b cc %0d, expected %h flags %h c1 %0d cc %0d", x.op, x.cw, x.a, x.b, d, exc, c1, cc, x.d, x.f, x.c1, x.cc);
                $fatal(1);
            end
            count[x.op]++; checked++;
        end
    end
    // Clocks for m operations of one kind: to the first result, and to the last
    task automatic rate(input string name, input int o, input int cw, input int m, input int lat, input int total);
        int sent, got, t0, first, last;
        sent = 0; got = 0; first = -1; last = 0; t0 = 0;
        while (got < m) begin
            @(negedge clk); v = 0;
            #0.1;
            if (sent < m) begin
                op = 5'(o);
                #0.1;
                if (ready && !busy[sent]) begin
                    vec_t x; x = '{op: o, cw: cw, a: 80'h3fff_8000000000000000, b: 80'h3fff_8000000000000000, d: 0, f: 0, c1: 0, cc: 0, ea: 0, eb: 0, full: 0, at: now};
                    x.d = o == 0 ? 80'h4000_8000000000000000 : 80'h3fff_8000000000000000;
                    drive(x, sent); pend[sent] = x; busy[sent] = 1; if (sent == 0) t0 = now; sent++;
                end
            end
            @(posedge clk); #0.1;
            if (done) begin got++; last = now - t0; if (first < 0) first = last; end
        end
        @(negedge clk); v = 0;
        $display("%-28s latency %2d, %0d of them in %0d clocks%s", name, first, m, last, first == lat && last == total ? "  ok" : "  FAIL");
        if (first != lat || last != total) $fatal(1);
        repeat (4) @(negedge clk);
    endtask
    initial begin
        string file; int next; bit have;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        void'($urandom(seed));
        repeat (3) @(negedge clk); rst_n = 1;
        // Latencies of OPT table 2-1
        rate("Add", 0, 'h37f, 20, 3, 22); rate("Multiply", 2, 'h37f, 10, 5, 23);
        rate("Divide, extended", 3, 'h37f, 1, 56, 56); rate("Divide, double", 3, 'h27f, 1, 36, 36); rate("Divide, single", 3, 'h07f, 1, 17, 17);
        rate("Square root", 4, 'h37f, 1, 70, 70);
        rate("Round to integer", 5, 'h37f, 20, 3, 22);
        if (!$value$plusargs("file=%s", file)) file = "work/fp.txt";
        fd = $fopen(file, "r"); if (fd == 0) $fatal(1, "no vectors");
        have = get(); next = 0;
        while (have || busy.or() != 0) begin
            @(negedge clk); v = 0; kill = 0;
            if ($urandom_range(2000) == 0) begin
                kill = 1;
                for (int t = 0; t < 64; t++) if (busy[t]) begin busy[t] = 0; cancelled++; end
            end else if (have && !busy[next] && $urandom_range(5) != 0) begin
                drive(cur, next);
                #0.1;
                if (ready) begin pend[next] = cur; pend[next].at = now; busy[next] = 1; next = (next + 1) % 64; n++; have = get(); end
            end
            for (int t = 0; t < 64; t++) if (busy[t] && now - pend[t].at > 200) begin $display("FAIL: no result of operation %0d", pend[t].op); $fatal(1); end
            @(posedge clk); #0.2;
        end
        // An empty register or a full stack: the default NaN, IE and the stack fault
        directed = 1; repeat (100) @(negedge clk);
        for (int o = 0; o < 20; o++) begin
            @(negedge clk);
            op = 5'(o); a = 80'h3fff_8000000000000000; b = a; pc = 3; rc = 0; tag = 0;
            ea = !(o inside {8, 9, 10, 11}); eb = 0; full = o inside {8, 9, 10, 11};
            #0.1; v = 1;
            while (!ready) @(negedge clk);
            @(negedge clk); v = 0; ea = 0; full = 0;
            while (!done) @(negedge clk);
            if (!exc[0] || !sf || (o inside {8, 9, 10, 11} && !c1) || (!(o inside {6, 7, 12, 13, 14, 15, 16}) && d !== 80'hffff_c000000000000000)) begin
                $display("FAIL: stack fault of operation %0d: %h flags %h sf %b c1 %b", o, d, exc, sf, c1); $fatal(1);
            end
            @(negedge clk);
        end
        for (int o = 0; o < 24; o++) if (o != 20 && count[o] == 0) begin $display("FAIL: operation %0d not tested", o); $fatal(1); end
        $display("fpx: PASS seed %0d, %0d results right, %0d cancelled", seed, checked, cancelled);
        $finish;
    end
endmodule
