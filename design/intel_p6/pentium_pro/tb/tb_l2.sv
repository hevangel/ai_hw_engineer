`timescale 1ns/1ps
// The second-level cache between a model of the first-level caches and a model
// of memory with another processor. Every chunk that goes up and every snoop
// answer is compared with the latest value written anywhere; the data cache may
// only write lines that it owns and that the instruction cache does not hold.
//
// +seed=N +n=CLOCKS
module tb_l2;
    parameter int SETS = 4;
    logic clk = 0, rst_n = 0; always #0.5 clk = !clk;
    logic ready, rq_v = 0, rq_own = 0, rq_ready, rs_v, rs_shared, ev_v = 0, ev_ready, sn_v, sn_inv, sn_hit, sn_hitm, irq_v = 0, irq_ready, irs_v, iinv_v;
    logic [1:0] rq_id = 0, rs_id, rs_chunk, irs_chunk; logic [35:3] rq_pa = 0, irq_pa = 0; logic [63:0] rs_d, irs_d;
    logic [35:5] ev_pa = 0, sn_pa, iinv_pa; logic [255:0] ev_d = 0, sn_d;
    logic brq_v, brq_own, brq_ready = 0, brs_v = 0, brs_shared = 0, bwb_v, bwb_ready = 0, bsn_v = 0, bsn_inv = 0, bsn_ready, bsr_v, bsr_hit, bsr_hitm;
    logic [2:0] brq_id, brs_id = 0; logic [1:0] brs_chunk = 0; logic [35:3] brq_pa; logic [63:0] brs_d = 0;
    logic [35:5] bwb_pa, bsn_pa = 0; logic [255:0] bwb_d, bsr_d;
    logic wb_idle = 1, cache_done, l2_flush = 0, cache_wb = 0;
    p6_l2 #(.SETS(SETS)) dut (.advance(1'b1), .*);

    localparam int LINES = 40;
    typedef logic [30:0] la_t;
    la_t pool [LINES];
    logic [255:0] gold [la_t], mem [la_t];       // latest value; what memory holds
    // Data cache: state 1 shared, 2 exclusive, 3 modified
    int dst_ [la_t]; logic [255:0] dd [la_t];
    bit code_ [la_t];                            // the instruction cache holds it
    bit shared_ext [la_t];                       // the other processor has a copy
    // Requests in flight
    bit busy [4]; bit sent [4]; la_t rl [4]; bit ro [4]; int got [4];
    bit ibusy, isent; la_t il; int igot;
    typedef struct {int id; logic [35:3] pa; bit own; int due;} bq_t;
    bq_t bq [$]; bq_t cur; int beat = 0; bit cursh;
    bit snbusy, sninv, expect_hit; la_t snl;
    int now = 0, n, seed, reads = 0, writes = 0, evs = 0, snoops = 0, hitms = 0, fetches = 0, invs = 0, upg = 0, wbs = 0;

    function automatic void fail(input string s);
        $display("FAIL seed %0d clock %0d: %s", seed, now, s); $fatal(1);
    endfunction
    function automatic bit inflight(input la_t l);
        for (int i = 0; i < 4; i++) if (busy[i] && rl[i] == l) return 1;
        return (ibusy && il == l) || (snbusy && snl == l);
    endfunction

    // The data cache answers snoops in the same clock
    always_comb begin
        sn_hit = sn_v && ((ev_v && ev_pa == sn_pa) || dst_.exists(sn_pa));
        sn_hitm = 0; sn_d = '0;
        if (sn_v && ev_v && ev_pa == sn_pa) begin sn_hitm = 1; sn_d = ev_d; end
        else if (sn_v && dst_.exists(sn_pa) && dst_[sn_pa] == 3) begin sn_hitm = 1; sn_d = dd[sn_pa]; end
    end

    bit draining = 0;
    always @(negedge clk) if (rst_n && ready) begin
        // Requests
        if (!rq_v && !draining) for (int i = 0; i < 4; i++) if (!busy[i] && $urandom_range(3) == 0) begin
            la_t l; bit own;
            l = pool[$urandom_range(LINES - 1)]; own = $urandom_range(2) == 0;
            if (!inflight(l) && !(ev_v && ev_pa == l) && (!dst_.exists(l) || (own && dst_[l] == 1))) begin
                if (dst_.exists(l)) upg++;
                busy[i] = 1; sent[i] = 0; got[i] = 0; rl[i] = l; ro[i] = own;
                rq_v = 1; rq_id = 2'(i); rq_pa = {l, 2'($urandom)}; rq_own = own;
                break;
            end
        end
        if (!irq_v && !ibusy && !draining && $urandom_range(5) == 0) begin
            la_t l; l = pool[$urandom_range(LINES - 1)];
            if (!inflight(l) && !code_.exists(l)) begin ibusy = 1; isent = 0; igot = 0; il = l; irq_v = 1; irq_pa = {l, 2'($urandom)}; end
        end
        // Evictions: a clean line is dropped, a modified one written down
        if (!ev_v && $urandom_range(4) == 0) begin
            la_t l; l = pool[$urandom_range(LINES - 1)];
            if (dst_.exists(l) && !inflight(l)) begin
                if (dst_[l] == 3) begin ev_v = 1; ev_pa = l; ev_d = dd[l]; end
                dst_.delete(l); dd.delete(l);
            end
        end
        // The data cache writes a line that it owns
        if ($urandom_range(2) == 0) begin
            la_t l; l = pool[$urandom_range(LINES - 1)];
            if (dst_.exists(l) && dst_[l] >= 2 && !inflight(l)) begin
                if (code_.exists(l)) fail($sformatf("write to line %h, which the instruction cache holds", l));
                dd[l][64*$urandom_range(3) +: 64] = {$urandom, $urandom};
                dst_[l] = 3; gold[l] = dd[l]; writes++;
            end
        end
        // Snoops of the other processor
        if (!bsn_v && !snbusy && !draining && $urandom_range(12) == 0) begin
            la_t l; l = pool[$urandom_range(LINES - 1)];
            if (!inflight(l)) begin snbusy = 1; snl = l; sninv = $urandom_range(1) == 1; bsn_v = 1; bsn_pa = l; bsn_inv = sninv; snoops++; end
        end
        // Bus
        brq_ready = $urandom_range(2) != 0; bwb_ready = $urandom_range(3) == 0;
        brs_v = 0;
        if (beat == 0 && bq.size() != 0 && bq[0].due <= now) begin
            cur = bq.pop_front(); beat = 4;
            cursh = !cur.own && (shared_ext.exists(cur.pa[35:5]) || $urandom_range(3) == 0);
            if (cursh) shared_ext[cur.pa[35:5]] = 1; else shared_ext.delete(cur.pa[35:5]);
        end
        if (beat != 0 && $urandom_range(3) != 0) begin
            la_t l; l = cur.pa[35:5];
            brs_v = 1; brs_id = 3'(cur.id); brs_chunk = cur.pa[4:3] ^ 2'(4 - beat); brs_d = mem[l][64*brs_chunk +: 64]; brs_shared = cursh;
            beat--;
        end
    end

    always @(posedge clk) if (rst_n && ready) begin
        now++;
        if (rq_v && rq_ready) begin sent[rq_id] = 1; rq_v <= 0; end
        if (irq_v && irq_ready) begin isent = 1; irq_v <= 0; end
        if (ev_v && ev_ready) begin ev_v <= 0; evs++; end
        if (bsn_v && bsn_ready) bsn_v <= 0;
        if (brq_v && brq_ready) begin bq_t r; r = '{id: brq_id, pa: brq_pa, own: brq_own, due: now + 1 + $urandom_range(20)}; bq.push_back(r); end
        if (bwb_v && bwb_ready) begin mem[bwb_pa] = bwb_d; wbs++; end
        if (rs_v) begin
            la_t l; l = rl[rs_id];
            if (!busy[rs_id] || !sent[rs_id]) fail("data that was not asked for");
            if (rs_d !== gold[l][64*rs_chunk +: 64]) fail($sformatf("line %h chunk %0d: %h, expected %h", l, rs_chunk, rs_d, gold[l][64*rs_chunk +: 64]));
            if (rs_shared && ro[rs_id]) fail("shared although owned");
            if (!rs_shared && !ro[rs_id] && shared_ext.exists(l)) fail($sformatf("line %h, which the other processor holds, passed up as exclusive", l));
            got[rs_id] |= 1 << rs_chunk;
            if (got[rs_id] == 15) begin
                busy[rs_id] = 0; reads++;
                dst_[l] = rs_shared ? 1 : 2; dd[l] = gold[l];
                if (ro[rs_id] && code_.exists(l)) fail("owned without invalidating the instruction cache");
            end
        end
        if (irs_v) begin
            if (!ibusy || !isent) fail("instructions that were not asked for");
            if (irs_d !== gold[il][64*irs_chunk +: 64]) fail($sformatf("instructions of line %h chunk %0d: %h, expected %h", il, irs_chunk, irs_d, gold[il][64*irs_chunk +: 64]));
            igot |= 1 << irs_chunk;
            if (igot == 15) begin ibusy = 0; code_[il] = 1; fetches++; end
        end
        if (sn_v) begin
            if (snbusy && sn_pa == snl && sn_hit) expect_hit = 1;
            // (a snoop passed up reaches both first-level caches)
            if (dst_.exists(sn_pa)) begin if (sn_inv) begin dst_.delete(sn_pa); dd.delete(sn_pa); end else dst_[sn_pa] = 1; end
            if (sn_inv) code_.delete(sn_pa);
            if (ev_v && ev_pa == sn_pa) ev_v <= 0;               // the snooper has taken it, as in p6_mob
        end
        if (iinv_v) begin code_.delete(iinv_pa); invs++; end
        if (bsr_v) begin
            if (!snbusy) fail("snoop answer without a snoop");
            if ((expect_hit || bsr_hitm) && !bsr_hit) fail("missing HIT for L1 snoop");
            expect_hit = 0;
            if (bsr_hitm) begin
                if (bsr_d !== gold[snl]) fail($sformatf("snoop of line %h: %h, expected %h", snl, bsr_d, gold[snl]));
                mem[snl] = bsr_d; hitms++;
            end else if (mem[snl] !== gold[snl]) fail($sformatf("line %h is not in memory and the snoop says clean", snl));
            if (sninv) begin
                if (dst_.exists(snl) || code_.exists(snl)) fail("a first-level copy survives an invalidation");
                if ($urandom_range(1) == 0) begin gold[snl][64*$urandom_range(3) +: 64] = {$urandom, $urandom}; mem[snl] = gold[snl]; end
            end
            shared_ext[snl] = 1;                 // the other processor has read or taken it
            snbusy = 0;
        end
    end

    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("n=%d", n)) n = 200000;
        void'($urandom(seed));
        foreach (pool[i]) begin pool[i] = 31'($urandom_range(15)) * 31'(SETS) + 31'($urandom_range(SETS - 1)); gold[pool[i]] = {8{32'(pool[i]) ^ 32'h5a5a1234}}; mem[pool[i]] = gold[pool[i]]; end
        repeat (3) @(negedge clk); rst_n = 1;
        while (now < n) @(posedge clk);
        // Drain: nothing new, then every line is snooped out and memory is complete
        draining = 1; repeat (2000) @(posedge clk);
        if (ibusy || busy[0] || busy[1] || busy[2] || busy[3]) fail("a request is never answered");
        foreach (pool[i]) begin
            @(negedge clk); #0.1; while (snbusy || ev_v) @(negedge clk);
            snbusy = 1; snl = pool[i]; sninv = 0; bsn_v = 1; bsn_pa = pool[i]; bsn_inv = 0;
            while (snbusy) @(posedge clk);
        end
        // A clean WT or WP line can be resident solely in the L1.
        // Its first invalidation must hit and its second must miss.
        for (int i = 0; i < 2; i++) begin
            @(negedge clk); #0.1;
            snl = 31'h123456;
            if (i == 0) begin
                dst_[snl] = 1;
                mem[snl] = 0; gold[snl] = 0; dd[snl] = 0;
            end
            snbusy = 1; sninv = 1; bsn_v = 1; bsn_pa = snl; bsn_inv = 1;
            while (snbusy) @(posedge clk);
            if (bsr_hit != (i == 0) || bsr_hitm) fail("clean L1-only line");
        end
        repeat (50) @(posedge clk);
        foreach (pool[i]) if (mem[pool[i]] !== gold[pool[i]]) fail($sformatf("memory of line %h is %h, expected %h", pool[i], mem[pool[i]], gold[pool[i]]));
        $display("l2: PASS seed %0d, %0d reads (%0d upgrades), %0d fetches, %0d writes, %0d evictions, %0d write backs, %0d snoops (%0d modified), %0d invalidations",
                 seed, reads, upg, fetches, writes, evs, wbs, snoops, hitms, invs);
        if (reads == 0 || upg == 0 || fetches == 0 || wbs == 0 || hitms == 0 || invs == 0) fail("a case never happened");
        $finish;
    end
endmodule
