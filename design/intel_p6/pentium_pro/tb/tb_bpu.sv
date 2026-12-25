`timescale 1ns/1ps
// Branch predictor: measures mispredictions of branch patterns whose result
// FOG 3.3 states. Branches execute `delay` clocks after their prediction.
module tb_bpu;
    import p6_pkg::*;
    logic clk = 0, rst_n = 0;
    always #0.5 clk = !clk;
    logic req = 0, hit, use_v = 0, push_v = 0, up_v = 0, up_taken = 0, restart = 0;
    logic [31:0] req_la = 0, hit_tgt, push_la = 0, up_la = 0, up_tgt = 0;
    logic [1:0] rsp_b, push_ix = 0; logic [3:0] hit_off; logic [15:0] known; logic [1:0] rsp, restart_rsp = 0; btype_t up_type = BT_COND;
    p6_bpu dut (.*);

    typedef struct {logic [31:0] la, tgt; btype_t ty; bit taken; bit bad; logic [1:0] sp; int due;} br_t;
    br_t fl [$];
    int now = 0, delay = 8, bad = 0, total = 0;
    logic [1:0] sp_ok = 0;
    // Runs one branch: `start` is the first byte fetched, `last` its last byte
    task automatic branch(input logic [31:0] start, input logic [31:0] last, input logic [31:0] tgt, input btype_t ty, input bit taken);
        br_t b; bit p;
        @(negedge clk) tick(); req = 1; req_la = start; use_v = 0;
        @(negedge clk) tick(); req = 0; use_v = 1; #0.1;
        p = hit && hit_off == last[3:0];
        b = '{la: last, tgt: tgt, ty: ty, taken: taken, bad: (p != taken) || (p && hit_tgt != tgt), sp: rsp, due: now + delay};
        total++;
        if (b.bad) begin
            bad++;
            // Nothing younger is real until this branch has executed
            b.sp = ty == BT_CALL ? sp_ok + 2'd1 : ty == BT_RET ? sp_ok - 2'd1 : sp_ok;
        end
        sp_ok = b.sp;
        fl.push_back(b);
        if (b.bad) begin
            // The wrong path predicts up to two calls. More would overwrite live entries of the return stack.
            for (int i = 0; i < 2 && fl.size() != 0; i++) begin
                @(negedge clk) tick(); req = fl.size() != 0; req_la = 32'h5000;
                if (fl.size() != 0) begin @(negedge clk) tick(); req = 0; use_v = fl.size() != 0; end
            end
            while (fl.size() != 0) begin @(negedge clk) use_v = 0; req = 0; tick(); end
            use_v = 0; req = 0;
        end
    endtask
    task automatic tick();
        now++;
        up_v = 0; restart = 0; use_v = 0;
        if (fl.size() != 0 && fl[0].due <= now) begin
            br_t b; b = fl.pop_front();
            up_v = 1; up_la = b.la; up_tgt = b.tgt; up_type = b.ty; up_taken = b.taken;
            restart = b.bad; restart_rsp = b.sp;
        end
    endtask
    task automatic start(input int d);
        while (fl.size() != 0) @(negedge clk) tick();
        rst_n = 0; delay = d; repeat (2) @(negedge clk) tick(); rst_n = 1; sp_ok = 0; bad = 0; total = 0;
    endtask
    task automatic judge(input string s, input int lo, input int hi);
        $display("%-52s %0d wrong of %0d%s", s, bad, total, bad < lo || bad > hi ? "  FAIL" : "  ok");
        if (bad < lo || bad > hi) $fatal(1);
    endtask

    initial begin
        for (int dl = 0; dl < 3; dl++) begin
            int d; d = dl == 0 ? 2 : dl == 1 ? 8 : 25;
            // Loops: taken n-1 times, then not
            for (int n = 2; n <= 8; n++) begin
                start(d);
                for (int i = 0; i < 40; i++) for (int k = 0; k < n; k++) branch(32'h1000, 32'h1009, 32'h1000, BT_COND, k != n - 1);
                bad = 0; total = 0;
                for (int i = 0; i < 200; i++) for (int k = 0; k < n; k++) branch(32'h1000, 32'h1009, 32'h1000, BT_COND, k != n - 1);
                judge($sformatf("loop of %0d, %0d clocks to execute", n, d), n <= 5 ? 0 : 200, n <= 5 ? 0 : n == 6 ? 400 : 420);
            end
            // Every pattern of period 2 to 5
            begin
                int worst; worst = 0;
                for (int n = 2; n <= 5; n++) for (int m = 1; m < (1 << n) - 1; m++) begin
                    start(d);
                    for (int i = 0; i < 60 * n; i++) branch(32'h2000, 32'h2005, 32'h3000, BT_COND, m[i % n]);
                    bad = 0; total = 0;
                    for (int i = 0; i < 50 * n; i++) branch(32'h2000, 32'h2005, 32'h3000, BT_COND, m[i % n]);
                    if (bad > worst) worst = bad;
                end
                bad = worst; judge($sformatf("any pattern of period 2 to 5, %0d clocks", d), 0, 0);
            end
            // One function called from 3 places, two levels deep
            start(d);
            for (int i = 0; i < 100; i++) begin
                if (i == 5) begin bad = 0; total = 0; end
                for (int c = 0; c < 3; c++) begin
                    branch(32'h4000 + 64 * c, 32'h4004 + 64 * c, 32'h5000, BT_CALL, 1);
                    branch(32'h5000, 32'h5006, 32'h6000, BT_CALL, 1);
                    branch(32'h6000, 32'h6003, 32'h5007, BT_RET, 1);
                    branch(32'h5007, 32'h5009, 32'h4005 + 64 * c, BT_RET, 1);
                end
            end
            judge($sformatf("returns to different callers, %0d clocks", d), 0, 0);
            // The same with a branch before each return that is always mispredicted
            start(d);
            for (int i = 0; i < 100; i++) begin
                if (i == 5) begin bad = 0; total = 0; end
                for (int c = 0; c < 3; c++) begin
                    branch(32'h4000 + 64 * c, 32'h4004 + 64 * c, 32'h5000, BT_CALL, 1);
                    branch(32'h5000, 32'h5006, 32'h6000, BT_CALL, 1);
                    branch(32'h7000, 32'h7003, 32'h100 * (i * 3 + c + 1), BT_JUMP, 1);
                    branch(32'h6000, 32'h6003, 32'h5007, BT_RET, 1);
                    branch(32'h5007, 32'h5009, 32'h4005 + 64 * c, BT_RET, 1);
                end
            end
            judge($sformatf("returns after a misprediction, %0d clocks", d), 285, 285);
            // 512 different branches fit
            start(d);
            for (int i = 0; i < 6; i++) begin
                if (i == 1) begin bad = 0; total = 0; end
                for (int k = 0; k < 512; k++) branch(32'h8000 + 16 * k, 32'h8004 + 16 * k, 32'h9000, BT_JUMP, 1);
            end
            judge($sformatf("512 different jumps, %0d clocks", d), 0, 0);
        end
        $finish;
    end
endmodule
