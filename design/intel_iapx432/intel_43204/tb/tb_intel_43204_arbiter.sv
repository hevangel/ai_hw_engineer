// Self-checking test of the arbiter: up to eight of them on shared lines, against a model
// of the rules in US 4,473,880, col. "time order" and Figure 4: slots in the order of
// NREQ, and within a slot the lowest ID first. The patent's example must also give its
// grants in its clocks. One arbiter pair can be married.
module tb_intel_43204_arbiter;

    localparam int N = 8;
    logic clk = 0;
    always #5 clk <= !clk;
    int   checks = 0, failures = 0, cycle = 0;

    logic       flush = 1, load = 0, room;
    logic       new_ [N], first [N], second [N], won [N], nout [N], rout [N], act [N];
    logic [5:0] id [N];
    logic       nreq, rq, cont;
    logic       rq_s [N], cont_s [N];
    always_comb begin
        int n, m;
        n = 0; m = 0;
        for (int i = 0; i < N; i++) begin n += int'(rout[i]); m += int'(nout[i]); end
        nreq = m > 0;
        rq = n > 0;
        cont = n > 1;
    end
    for (genvar i = 0; i < N; i++) begin : u
        intel_43204_arbiter dut (.clk, .flush_i(flush), .new_i(new_[i]), .load_i(load),
            .load_first_i(first[i]), .load_second_i(second[i]), .won_o(won[i]), .id_i(id[i]),
            .room_i(room), .active_i(act[i]), .nreqout_o(nout[i]), .rqout_o(rout[i]),
            .nreq_i(nreq), .rq_i(rq), .cont_i(cont), .rq_o(rq_s[i]), .cont_o(cont_s[i]));
    end

    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 12) $display("FAIL at clock %0d: %s", cycle, what);
        end
    endtask

    // Model: for each slot the set of requests. The grants waiting are limited to three.
    logic [N-1:0] slot [$], nset, wset;
    logic [N-1:0] waiting = 0;
    int   grants = 0, n_grant = 0, n_cont = 0, n_full = 0, n_load = 0, n_empty = 0, n_married = 0;
    int   idle = 0, longest = 0;
    logic married = 0;                     // 0 and 1 share an ID; one of them is active
    logic compare = 1;
    assign room = grants < 3;

    function automatic int lowest(input logic [N-1:0] s);
        lowest = -1;
        for (int i = 0; i < N; i++)
            if (s[i] && (lowest < 0 || id[i] < id[lowest])) lowest = i;
    endfunction

    // Called before a clock edge, with the inputs for it.
    task automatic tick(input logic use_grant);
        int w, k;
        // Requests made two edges ago appear on NREQ now, and open a slot.
        for (int i = 0; i < N; i++) nset[i] = nout[i];
        if (married && (nset[1:0] != 0)) nset[1:0] = 2'b11;
        @(posedge clk);
        #1;
        cycle++;
        if (use_grant && grants > 0) grants--;
        if (married) check(!(nout[0] && nout[1]) && !(rout[0] && rout[1]), "both of a pair drive");
        for (int i = 0; i < N; i++) wset[i] = won[i];
        k = $countones(wset);
        if (compare) begin
            if (married && wset[1:0] == 2'b11) begin k--; n_married++; end
            check(k <= 1, "two winners");
            check(!(married && (wset[1:0] == 2'b01 || wset[1:0] == 2'b10)), "a married pair disagrees");
            for (int i = 1; i < N; i++) check(rq_s[i] == rq_s[0] && cont_s[i] == cont_s[0], "sampled lines");
            check((k == 1) == (rq_s[0] && !cont_s[0]), "the grant is not what the others see");
            if (k == 1) begin
                while (slot.size() > 0 && slot[0] == 0) begin void'(slot.pop_front()); n_empty++; end
                check(slot.size() > 0, "a grant without a request");
                if (slot.size() > 0) begin
                    w = lowest(slot[0]);
                    check(wset[w], $sformatf("grant to %b, not to %0d", wset, w));
                    if ($countones(slot[0]) > 1) n_cont++;
                    slot[0] &= ~wset;
                    waiting &= ~wset;
                    if (slot[0] == 0) void'(slot.pop_front());
                end
                n_grant++;
                grants++;
                idle = 0;
            end else if (slot.size() > 0 && grants < 3) begin
                idle++;
                if (idle > longest) longest = idle;
                check(idle < 40, "a request is not served");
            end
            if (grants == 3) n_full++;
        end
        if (nset != 0) slot.push_back(nset);
    endtask

    task automatic clear();
        foreach (new_[i]) begin new_[i] = 0; first[i] = 0; second[i] = 0; end
        load = 0;
    endtask
    task automatic restart(input logic pair);
        clear();
        flush = 1;
        repeat (3) @(posedge clk);
        #1;
        slot = {};
        waiting = 0;
        grants = 0;
        idle = 0;
        married = pair;
        for (int i = 0; i < N; i++) begin
            act[i] = 1;
            id[i] = 6'($urandom);
            for (int j = 0; j < i; j++) if (id[j] == id[i]) begin id[i]++; j = -1; end
        end
        if (pair) begin id[1] = id[0]; act[1] = 0; end
        flush = 0;
    endtask

    // The example of the patent: five requests in one slot.
    task automatic example();
        int t0, at [5], n;
        int want_at [5] = '{5, 9, 14, 17, 19}, who [5] = '{4, 0, 1, 3, 2};
        restart(0);
        id[0] = 6'b001000; id[1] = 6'b010000; id[2] = 6'b100000; id[3] = 6'b011000; id[4] = 6'b000100;
        id[5] = 1; id[6] = 2; id[7] = 3;
        for (int i = 0; i < 5; i++) new_[i] = 1;
        tick(0);
        clear();
        // Clock 1 is the first in which RQ is asserted.
        t0 = -1;
        n = 0;
        for (int i = 0; i < 60; i++) begin
            tick(1);
            if (t0 < 0 && rq) t0 = cycle;
            for (int k = 0; k < 5; k++) if (won[k]) begin
                check(n < 5 && who[n] == k, "winner of the example");
                if (n < 5) at[n] = cycle - t0 + 1;
                n++;
            end
        end
        check(n == 5, "five grants");
        for (int i = 0; i < 5; i++) check(at[i] == want_at[i], $sformatf("grant %0d in clock %0d, not %0d", i, at[i], want_at[i]));
    endtask

    // Slots with one request each: a round of one clock, and one clock between rounds.
    task automatic singles();
        int last, n;
        restart(0);
        for (int i = 0; i < 6; i++) begin
            clear();
            new_[i] = i < 4;
            tick(0);
        end
        clear();
        last = 0;
        n = 0;
        for (int i = 0; i < 20; i++) begin
            tick(1);
            if (wset != 0) begin
                if (n > 0) check(cycle - last == 2, "time between grants of single requests");
                last = cycle;
                n++;
            end
        end
        check(n > 1, "single requests are granted");
    endtask

    initial begin
        clear();
        foreach (act[i]) begin act[i] = 1; id[i] = 6'(i); end
        example();
        singles();
        for (int round = 0; round < 60; round++) begin
            int busy, drain;
            restart(round % 4 == 3);
            busy = $urandom_range(1, 12);
            drain = $urandom_range(1, 12);
            // Retry: two slots at once, without NREQ. Either may be empty.
            if (round % 2 == 1) begin
                logic [N-1:0] s0, s1;
                s0 = N'($urandom);
                s1 = N'($urandom) & ~s0;
                if (round % 8 == 5) s0 = 0;
                if (round % 8 == 1) s1 = 0;
                if (married) begin s0[1] = s0[0]; s1[1] = s1[0]; end
                foreach (first[i]) begin first[i] = s0[i]; second[i] = s1[i]; end
                load = 1;
                tick(0);
                clear();
                slot = {s0, s1};
                waiting = s0 | s1;
                n_load++;
            end
            for (int t = 0; t < 3000; t++) begin
                foreach (new_[i]) new_[i] = !waiting[i] && $urandom_range(busy * 6) == 0;
                if (married) new_[1] = new_[0];
                foreach (new_[i]) if (new_[i]) waiting[i] = 1;
                if (married && $urandom_range(9) == 0) begin act[0] = !act[0]; act[1] = !act[1]; end
                tick($urandom_range(drain) == 0);
            end
            clear();
            repeat (400) tick(1);
            check(waiting == 0 && slot.size() <= 2, "requests left over");
        end
        check(n_cont > 1000 && n_full > 1000 && n_load == 30 && n_empty > 5 && n_married > 100, "every case seen");
        $display("Grants: %0d, %0d after contention, %0d with three waiting before. Longest wait for a grant: %0d clocks",
                 n_grant, n_cont, n_full, longest);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED"); else $fatal(1, "TEST FAILED");
        $finish;
    end
endmodule
