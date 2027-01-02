// The paging unit against a page walk written from V3 chapter 3. Random tables,
// controls and requests on the three ports, table writes followed by the flush
// they need, and a memory that answers after a random time.
//
// +seed=N  +n=EPOCHS
module tb_mmu
    import p6_pkg::*;
;
    logic clk = 0, rst_n = 0; always #5 clk = !clk;
    sys_t sys = '0;
    logic forget = 0, sup = 0;
    logic flush = 0, flush_all = 0, inv = 0, drop = 0; logic [31:0] inv_la = 0;
    logic i_v = 0, i_old = 0, i_hit, i_fault; logic [31:0] i_la = 0; logic [35:12] i_pa;
    logic [1:0] d_v = 0, d_old = 0, d_hit, d_fault; logic [1:0][31:0] d_la = 0; logic [1:0][35:12] d_pa;
    logic wake; logic [31:0] i_cr2, d_cr2; logic [3:0] i_err, d_err;
    logic w_v, w_hi, w_ack = 0; logic [35:3] w_pa; logic [6:5] w_set; logic [31:0] w_exp; logic [63:0] w_d = 0;
    logic [4:3] i_attr, w_attr; logic [1:0][4:3] d_attr;
    logic d_rmw = 0;
    p6_mmu dut (.*);

    // ------------------------------------------------------------------
    // Memory: quadwords by address
    logic [63:0] mem [longint];
    function automatic logic [63:0] rd(input longint a);      // byte address of a quadword
        return mem.exists(a >> 3) ? mem[a >> 3] : 64'b0;
    endfunction
    function automatic logic [31:0] rd4(input longint a);
        logic [63:0] q; q = rd(a & ~64'sd7);
        return a[2] ? q[63:32] : q[31:0];
    endfunction

    // The reference: entries are at these addresses
    typedef struct { bit ok, present, rs; longint pde_a, pte_a; bit large_, us, rw, g; logic [35:12] pa; } walk_t;
    function automatic walk_t walk(input logic [31:0] la);
        walk_t r; logic [63:0] e, f, p;
        r = '{default: 0};
        if (sys.pae) begin
            p = rd(64'({sys.cr3[31:5], 5'b0}) + 8 * la[31:30]);
            if (!p[0]) return r;
            r.pde_a = 64'({p[35:12], 12'b0}) + 8 * la[29:21]; e = rd(r.pde_a);
        end else begin
            r.pde_a = 64'({sys.cr3[31:12], 12'b0}) + 4 * la[31:22]; e = {32'b0, rd4(r.pde_a)};
        end
        if (!e[0]) return r;
        if (sys.pae && e[63:36] != 0) begin r.rs = 1; r.present = 1; return r; end
        r.large_ = (sys.pae || sys.pse) && e[7];
        if (r.large_) begin
            if (sys.pae ? e[20:13] != 0 : e[21:12] != 0) begin r.rs = 1; r.present = 1; return r; end
            r.present = 1; r.us = e[2]; r.rw = e[1]; r.g = e[8];
            r.pa = sys.pae ? {e[35:21], la[20:12]} : {4'b0, e[31:22], la[21:12]};
        end else begin
            r.pte_a = sys.pae ? 64'({e[35:12], 12'b0}) + 8 * la[20:12] : 64'({e[31:12], 12'b0}) + 4 * la[21:12];
            f = sys.pae ? rd(r.pte_a) : {32'b0, rd4(r.pte_a)};
            if (!f[0]) return r;
            r.present = 1;
            if (sys.pae && f[63:36] != 0) begin r.rs = 1; return r; end
            r.us = e[2] && f[2]; r.rw = e[1] && f[1]; r.g = f[8];
            r.pa = sys.pae ? f[35:12] : {4'b0, f[31:12]};
        end
        r.ok = 1;
        return r;
    endfunction
    function automatic bit permits(input walk_t r, input bit wr);
        return r.ok && (!sys.user || r.us) && (!wr || r.rw || (!sys.user && !sys.wp));
    endfunction

    // ------------------------------------------------------------------
    // Pool of linear addresses: neighbours, sets that collide, large pages
    logic [31:0] pool [48];
    longint entries [longint];                   // entry address -> original value
    bit dirty_ok [longint];                      // a store that was the oldest has asked for this entry
    int epoch = 0, seed = 1, epochs = 400;
    int hits = 0, faults = 0, spec_miss = 0, kept = 0, renewed = 0, marks = 0, reread = 0;

    task automatic fail(input string s);
        $display("FAIL %s (epoch %0d, time %0t, pg %b pae %b pse %b pge %b wp %b user %b)", s, epoch, $time, sys.pg, sys.pae, sys.pse, sys.pge, sys.wp, sys.user);
        $fatal(1);
    endtask

    // An entry that points to `base`, present and permitted most of the time
    function automatic logic [63:0] entry(input logic [35:12] base, input bit leaf_large);
        logic [63:0] e;
        e = {28'b0, base, 12'b0};
        e[0] = $urandom_range(9) != 0; e[1] = $urandom_range(3) != 0; e[2] = $urandom_range(3) != 0;
        e[5] = $urandom_range(2) == 0; e[6] = e[5] && $urandom_range(2) == 0; e[7] = leaf_large; e[8] = $urandom_range(2) == 0;
        e[4:3] = 2'($urandom); e[11:9] = 3'($urandom);
        if ($urandom_range(30) == 0) e[sys.pae ? 36 + $urandom_range(27) : 13 + $urandom_range(7)] = 1;
        return e;
    endfunction
    task automatic put(input longint a, input logic [63:0] v);
        logic [63:0] q;
        if (sys.pae) mem[a >> 3] = v;
        else begin q = rd(a & ~64'sd7); if (a[2]) q[63:32] = v[31:0]; else q[31:0] = v[31:0]; mem[a >> 3] = q; end
        entries[a] = sys.pae ? v : {32'b0, v[31:0]};
    endtask

    // Tables for the pool under the present controls
    task automatic tables();
        longint pd [4]; longint pt [longint]; int np = 16;
        mem.delete(); entries.delete(); dirty_ok.delete();
        sys.cr3 = sys.pae ? 32'h1000 + 32 * $urandom_range(3) : 32'h1000;
        for (int k = 0; k < 4; k++) begin
            pd[k] = sys.pae ? (64'h10 + 64'(k)) << 12 : 64'h1000;
            if (sys.pae) mem[64'({sys.cr3[31:5], 5'b0} >> 3) + 64'(k)] = 64'(pd[k]) | 64'($urandom_range(15) != 0);
        end
        foreach (pool[i]) begin
            logic [31:0] la; longint da, ta; logic [63:0] e; bit big_;
            la = pool[i];
            da = sys.pae ? pd[la[31:30]] + 8 * la[29:21] : 64'h1000 + 4 * la[31:22];
            if (!entries.exists(da)) begin
                big_ = (sys.pae || sys.pse) && $urandom_range(3) == 0;
                e = entry(24'h100 + 24'(np), big_);
                // Bits 20:13 are address bits on a non-PAE table pointer.
                // Keep tables distinct so changing one PTE needs one INVLPG.
                if (!sys.pae && !big_) e[31:12] = 20'h100 + 20'(np);
                np++;
                if (big_) begin
                    // the address bits below the page size are reserved
                    if (sys.pae) e[20:13] = $urandom_range(20) == 0 ? 8'($urandom) : 8'b0; else e[21:12] = $urandom_range(20) == 0 ? 10'($urandom) : 10'b0;
                    if (sys.pae) e[35:21] = 15'($urandom); else e[31:22] = 10'($urandom);
                end
                put(da, e);
            end
            e = 64'(entries[da]);
            if (!((sys.pae || sys.pse) && e[7])) begin
                ta = sys.pae ? 64'({e[35:12], 12'b0}) + 8 * la[20:12] : 64'({e[31:12], 12'b0}) + 4 * la[21:12];
                if (!entries.exists(ta)) put(ta, entry(24'($urandom), 0));
            end
        end
    endtask

    // Changes of the tables by "software" come with the flush that makes them valid

    // ------------------------------------------------------------------
    // The memory port. An entry may be marked by another agent in between
    int delay = 0, latency = 0;                  // fixed for the directed cases
    always @(negedge clk) begin
        w_ack <= 0;
        if (w_v && !w_ack) begin
            if (delay == 0) delay = latency != 0 ? latency : 1 + $urandom_range(6);
            delay--;
            if (delay == 0) begin w_ack <= 1; w_d <= rd(64'({w_pa, 3'b0})); end
        end
    end
    always @(posedge clk) if (w_v && w_ack && w_set != 0) begin
        longint a; logic [31:0] old; logic [63:0] q;
        a = 64'({w_pa, w_hi, 2'b0});
        old = rd4(a);
        if (old != w_d[32 * w_hi +: 32]) fail("the entry changed within one clock");
        if ((old & ~32'h60) == (w_exp & ~32'h60)) begin
            q = rd(a & ~64'sd7); q[32 * w_hi + 5 +: 2] = q[32 * w_hi + 5 +: 2] | w_set; mem[a >> 3] = q; marks++;
            if (w_set[6] && !dirty_ok.exists(a)) fail("dirty bit without a store that was the oldest");
        end else reread++;
    end

    // ------------------------------------------------------------------
    // Requests. Port 0 fetch, 1 load, 2 store
    int idx [3], age [3]; bit on [3], old_ [3];

    task automatic answer(input int p, input bit hit, input bit fault, input logic [35:12] pa, input logic [31:0] cr2, input logic [3:0] err);
        walk_t r; bit wr; longint leaf; logic [4:3] attr;
        wr = p == 2; r = walk(pool[idx[p]]);
        attr = p == 0 ? i_attr : p == 1 ? d_attr[0] : d_attr[1];
        if (!hit) return;
        if (fault) begin
            if (!old_[p]) fail("fault for a speculative request");
            if (permits(r, wr)) fail("fault for a permitted access");
            if (cr2 !== pool[idx[p]]) fail("CR2");
            if (err !== {r.rs, sys.user, wr, r.present}) fail($sformatf("error code %b, want %b%b%b%b", err, r.rs, sys.user, wr, r.present));
            faults++;
        end else begin
            if (!sys.pg) begin if (attr != 0 || pa !== {4'b0, pool[idx[p]][31:12]}) fail("address without paging"); end
            else begin
                if (!permits(r, wr)) fail($sformatf("port %0d translates %h without permission", p, pool[idx[p]]));
                if (pa !== r.pa) fail($sformatf("port %0d: %h gives %h, want %h", p, pool[idx[p]], pa, r.pa));
                leaf = r.large_ ? r.pde_a : r.pte_a;
                if (attr !== rd4(leaf)[4:3]) fail($sformatf("port %0d: PCD/PWT %b, want %b", p, attr, rd4(leaf)[4:3]));
                if (!rd4(r.pde_a)[5] || !rd4(leaf)[5]) fail("accessed bit missing");
                if (wr && !rd4(leaf)[6]) fail("dirty bit missing");
            end
            hits++;
        end
        on[p] = 0;
    endtask

    task automatic requests(input int clocks);
        for (int c = 0; c < clocks; c++) begin
            @(negedge clk);
            drop = 0;
            for (int p = 0; p < 3; p++) begin
                if (!on[p] && c < clocks - 300 && $urandom_range(1) == 0) begin
                    on[p] = 1; idx[p] = $urandom_range(47); if ($urandom_range(2) != 0) idx[p] = idx[p] % 6;
                    old_[p] = 0; age[p] = 0;
                end
                if (on[p] && !old_[p] && $urandom_range(9) == 0) old_[p] = 1;
                if (on[p] && !old_[p] && $urandom_range(40) == 0) on[p] = 0;       // wrong path
                if (on[p] && p == 2 && old_[p]) begin
                    walk_t r; r = walk(pool[idx[p]]);
                    if (r.ok) dirty_ok[r.large_ ? r.pde_a : r.pte_a] = 1;
                end
            end
            i_v = on[0]; i_la = pool[idx[0]]; i_old = old_[0];
            d_v = {on[2], on[1]}; d_la = {pool[idx[2]], pool[idx[1]]}; d_old = {old_[2], old_[1]};
            #1;
            // Without a request, `old` must not let a fault through either
            if (i_v) answer(0, i_hit, i_fault, i_pa, i_cr2, i_err);
            if (d_v[0]) answer(1, d_hit[0], d_fault[0], d_pa[0], d_cr2, d_err);
            if (d_v[1]) answer(2, d_hit[1], d_fault[1], d_pa[1], d_cr2, d_err);
            for (int p = 0; p < 3; p++) if (on[p]) begin
                if (old_[p]) age[p]++;
                if (age[p] > 200) fail($sformatf("port %0d, the oldest, gets no answer for %h", p, pool[idx[p]]));
                if (!old_[p]) spec_miss++;
            end
        end
    endtask

    task automatic pulse(ref logic s);
        @(negedge clk); i_v = 0; d_v = 0; s = 1; @(negedge clk); s = 0;
    endtask

    // Directed: what random traffic with flushed tables cannot show
    logic [63:0] dir_pte;
    task automatic plain_tables(input logic [63:0] pte);
        mem.delete(); entries.delete(); dirty_ok.delete();
        repeat (100) @(negedge clk);             // walks of the case before
        sys = '0; sys.pg = 1; sys.cr3 = 32'h1000;
        put(64'h1000, 64'h2027);                             // PDE 0: table at 2000h, accessed
        put(64'h2000 + 4 * 1, pte);                          // page 1
        put(64'h2000 + 4 * 2, 64'h9027);                     // page 2
        put(64'h2000 + 4 * 3, 64'ha027);                     // page 3
        pulse(flush_all);
        i_old = 0; d_old = 0;
    endtask
    task automatic until_wake();
        for (int c = 0; c < 100; c++) begin @(negedge clk); #1; if (wake) return; end
        fail("no wake");
    endtask
    task automatic load_oldest(input logic [31:0] la, input bit want_fault, input logic [35:12] want);
        for (int c = 0; c < 100; c++) begin
            @(negedge clk); d_v = 2'b01; d_la[0] = la; d_old = 2'b01; #1;
            if (d_hit[0]) begin
                if (d_fault[0] != want_fault || (!want_fault && d_pa[0] != want)) fail($sformatf("directed: %h gives fault %b address %h", la, d_fault[0], d_pa[0]));
                @(negedge clk); d_v = 0; return;
            end
        end
        fail("directed: no answer");
    endtask
    task automatic directed();
        latency = 8;
        // The load port needs write permission for a read-modify-write.
        // A protection fault marks the readable leaf accessed but clean.
        plain_tables(64'h8005);
        sys.wp = 1; d_rmw = 1;
        load_oldest(32'h1234, 1, 0);
        if (d_err != 3 || d_cr2 != 32'h1234 || rd4(64'h2004)[6:5] != 1)
            fail("RMW protection fault on 4 KB page");
        plain_tables(64'h0);
        sys.wp = 1; sys.pse = 1; put(64'h1000, 64'h400085);
        load_oldest(32'h1234, 1, 0);
        if (d_err != 3 || d_cr2 != 32'h1234 || rd4(64'h1000)[6:5] != 1)
            fail("RMW protection fault on 4 MB page");
        d_rmw = 0;
        // A speculative walk finds no page. A store makes it present, without a
        // flush. The oldest then must not get the old answer
        plain_tables(64'h0);
        @(negedge clk); d_v = 2'b01; d_la[0] = 32'h1000; @(negedge clk); d_v = 0;
        until_wake();
        put(64'h2004, 64'h8027);
        load_oldest(32'h1000, 0, 24'h8);
        // An entry changes between its read and the mark: it is read again
        plain_tables(64'h8007);
        @(negedge clk); d_v = 2'b01; d_la[0] = 32'h1000; d_old = 2'b01;
        @(negedge clk); d_v = 0;                  // one request, one walk
        do @(posedge clk); while (!(w_v && w_ack && w_set == 0 && w_pa == 33'(64'h2004 >> 3)));
        #1 put(64'h2004, 64'hb007);              // the walker has just read the old entry
        repeat (100) @(negedge clk);
        load_oldest(32'h1000, 0, 24'hb);
        // The walker is busy. The oldest load misses, then a younger one on the
        // same port: the walk of the oldest still follows
        plain_tables(64'h8027);
        @(negedge clk); i_v = 1; i_la = 32'h1000; @(negedge clk); i_v = 0;
        @(negedge clk); d_v = 2'b01; d_la[0] = 32'h2000; d_old = 2'b01;
        @(negedge clk); d_la[0] = 32'h3000; d_old = 2'b00;
        @(negedge clk); d_v = 0;
        repeat (100) @(negedge clk);             // both walks end
        d_v = 2'b01; d_la[0] = 32'h2000; #1;
        if (!d_hit[0]) fail("directed: the oldest request was displaced");
        d_v = 0;
        // Invalidate on the very clock when the old translation would
        // enter an empty way. Checking only the existing tags misses this.
        plain_tables(64'h8027);
        @(negedge clk); d_v = 1; d_la[0] = 32'h1000; d_old = 1;
        @(negedge clk); d_v = 0;
        until_wake();
        put(64'h2004, 64'hb027);
        inv_la = 32'h1000; inv = 1;
        @(negedge clk); inv = 0;
        load_oldest(32'h1000, 0, 24'hb);
        latency = 0;
    endtask

    initial begin
        void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("n=%d", epochs));
        void'($urandom(seed));
        repeat (4) @(negedge clk); rst_n = 1;
        directed();
        for (epoch = 0; epoch < epochs; epoch++) begin
            sys = '0;
            sys.pg = $urandom_range(19) != 0; sys.pae = 1'($urandom); sys.pse = 1'($urandom); sys.pge = 1'($urandom);
            sys.wp = 1'($urandom); sys.user = 1'($urandom);
            foreach (pool[i]) begin
                pool[i] = $urandom;
                if (i > 0 && $urandom_range(1) == 0) pool[i] = pool[$urandom_range(i-1)] + (32'($urandom_range(3)) << 12);
                if (i > 0 && $urandom_range(5) == 0) pool[i] = pool[$urandom_range(i-1)] ^ (32'h1 << (15 + $urandom_range(8)));
            end
            tables();
            pulse(flush_all);
            foreach (on[p]) on[p] = 0;
            requests(1500);

            // Software changes leaf entries. INVLPG for one page: the new entry counts at once
            for (int t = 0; t < 4; t++) begin
                walk_t r; longint a; int k; logic [63:0] e;
                k = $urandom_range(5); r = walk(pool[k]);
                if (!sys.pg || !r.ok) continue;
                a = r.large_ ? r.pde_a : r.pte_a;
                e = sys.pae ? rd(a) : {32'b0, rd4(a)};
                if (r.large_) e[25] = !e[25]; else e[12 + $urandom_range(10)] ^= 1;
                put(a, e); dirty_ok.delete(a);
                inv_la = pool[k]; pulse(inv);
                on[1] = 1; idx[1] = k; old_[1] = 1; age[1] = 0;
                requests(400);
            end

            // CR3 written: global pages may keep their translation, others may not
            begin
                walk_t was [48];
                foreach (pool[i]) was[i] = walk(pool[i]);
                for (int i = 0; i < 48; i++) if (was[i].ok && !was[i].large_) begin
                    logic [63:0] e; e = sys.pae ? rd(was[i].pte_a) : {32'b0, rd4(was[i].pte_a)};
                    if (e[31:12] == was[i].pa[31:12]) begin e[30] = !e[30]; put(was[i].pte_a, e); end
                end
                pulse(flush);
                for (int i = 0; i < 6; i++) begin
                    walk_t r; bit got; logic [35:12] pa;
                    r = walk(pool[i]); got = 0;
                    if (!sys.pg || !permits(r, 0) || !was[i].ok) continue;
                    for (int c = 0; c < 200 && !got; c++) begin
                        @(negedge clk); d_v = 2'b01; d_la[0] = pool[i]; d_old = 2'b01; #1;
                        if (d_hit[0]) begin got = 1; pa = d_pa[0]; if (d_fault[0]) fail("fault after a flush"); end
                    end
                    d_v = 0;
                    if (!got) fail("no answer after a flush");
                    if (pa === r.pa) renewed++;
                    else if (pa === was[i].pa && was[i].g && sys.pge) kept++;
                    else fail($sformatf("stale translation after a flush, global %b", was[i].g));
                end
            end
            @(negedge clk); d_v = 0; drop = 1;
        end
        if (hits == 0 || faults == 0 || kept == 0 || renewed == 0 || marks == 0) fail("a case never happened");
        $display("PASS mmu seed %0d: %0d translations, %0d faults, %0d clocks of speculative waiting, %0d entries marked, %0d global kept, %0d renewed", seed, hits, faults, spec_miss, marks, kept, renewed);
        $finish;
    end
endmodule
