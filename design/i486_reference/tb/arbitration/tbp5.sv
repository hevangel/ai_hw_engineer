`timescale 1ns/1ps
`define MEM bus.ram
`define BO m_boff_n
`define LB 5
`define WB 1
`define ANS 2
module tb;
    /* verilator lint_off UNUSEDSIGNAL */
    logic clk = 0, rst_n = 0, intr = 0, intr_ack, halted, dbg_single = 0;
    logic [7:0] intr_vector = 0, inta_vector = 0;
    logic ads_n, m_io_n, d_c_n, w_r_n, cache_n, lock_n, pcd, pwt, d_oe, hlda, hit_n, hitm_n, breq;
    logic [31:3] a; logic [7:0] be_n, op_x; logic [63:0] d_out, d_in;
    logic brdy_n, ken_n, wb_wt_n, boff_n, boff_x, retire, retire2, unsupported, code32_out;
    logic [31:0] pc, next_pc, eip_out, eflags_out; logic [15:0] cs, ip, flags, ds, es, ss; logic [127:0] gpr, gpr_hi;
    logic io_wr; logic [15:0] io_port; logic [31:0] io_data, io_value = 0;
    int waits = 2, n_cycles, n_bursts, n_special, n_inta, n_locked, n_boff; logic wt = 0, backoff = 0, m_boff_n = 1;
    `include "p5_pins.svh"
    p5_cpu dut (.*, .op(op_x), .boff_n(boff_x), .intr_vector_valid(1'b0));
    p5_bus_model #(.RAM(1048576)) bus (.*, .boff_max(4), .io_base(16'hf0));
    assign boff_x = boff_n & m_boff_n; assign shared = 0;
    `include "master.svh"
    int n = 200, smc = 0; string img; longint c = 0; logic tr = 0;
    // LOCK# must stay low from the locked read to the end of the locked write, and no write-back may come
    // in between unless HITM# asks for it (Intel 241428-003 sec. 6.3.3.4, NOTE).
    logic in_lock = 0; int n_invade = 0, n_drop = 0;
    always @(negedge clk) if (rst_n) begin
        if (dut.lock_hold && in_lock && lock_n) begin n_drop++; if (n_drop < 4) $display("%0t LOCK# high inside a locked read-modify-write, pc=%h", $time, pc); in_lock = 0; end
        if (!ads_n && in_lock && dut.lock_hold && w_r_n && !cache_n && hitm_n) begin n_invade++; if (n_invade < 4) $display("%0t write-back of line %h inside a locked read-modify-write, LOCK#=%b", $time, {a[31:5],5'b0}, lock_n); end
        if (!ads_n && !lock_n && !w_r_n) in_lock = 1;
        if (!ads_n && !lock_n && w_r_n && cache_n) in_lock = 0;
    end
    // +pins: an inquiry of a line whose write-back is running must not cause a second one
    // (241428 Fig. 6-28), and HLDA follows HOLD while BOFF# is low (ch. 5, HLDA).
    int pst = 0, pt = 0, n_same = 0, n_again = 0, n_late = 0, n_held = 0; logic pins = 0, was_hit = 0;
    task automatic p_step();
        eads_n = 1; pt++;
        if (pst inside {[1:3]} && was_hit && !ads_n) begin n_again++; if (n_again < 4) $display("%0t second write-back of line %h", $time, {a[31:5],5'b0}); end
        case (pst)
            0: begin pt = 0; was_hit = 0;
                if (!ads_n && w_r_n && !cache_n && hitm_n && rnd(4) != 0) begin ahold = 1; a_in = a[31:5]; inv = 1'(rnd(2)); pst = 1; end
                else if (lock_n && rnd(100) == 0) begin m_boff_n = 0; hold = 1; pst = 4; end end
            1: if (pt == 2 + rnd(2) || pt > 3) begin eads_n = 0; pt = 0; pst = 2; end
            2: if (pt == 2) begin was_hit = !hitm_n; n_same += int'(was_hit); pst = 3; end
            3: if (hitm_n && pt > 4) begin ahold = 0; pst = 0; end
            4: if (hlda) begin n_held++; hold = 0; pt = 0; pst = 5; end else if (pt > 4) begin n_late++; hold = 0; pt = 0; pst = 5; end
            5: if (!hlda && pt > 1) begin m_boff_n = 1; pst = 0; end else if (pt > 4) begin n_late++; m_boff_n = 1; pst = 0; end
        endcase
    endtask
    initial begin
        pins = $test$plusargs("pins") != 0; mstop = pins; gap = pins ? 0 : 20;
        #1; void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("modes=%d", modes));
        void'($value$plusargs("n=%d", n)); void'($value$plusargs("smc=%d", smc)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        backoff = $test$plusargs("backoff") != 0; tr = $test$plusargs("trace") != 0; tssmode = $test$plusargs("tss") != 0; l1st = -1; hold = 0; ahold = 0; eads_n = 1; inv = 1; a_in = 0;
        $readmemh(img, bus.ram); {bus.rom[65524], bus.rom[65523], bus.rom[65522], bus.rom[65521], bus.rom[65520]} = 40'h00008000ea;
        repeat (10) tick(); rst_n = 1;
        while (!halted && !shutdown && !unsupported && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (3000) tick();
        if (!halted) $display("CPU did not halt (shutdown=%b unsupported=%b pc=%h)", shutdown, unsupported, pc);
        chk("LOCK# dropped inside a locked RMW", n_drop, 0); chk("write-back inside a locked RMW", n_invade, 0);
        if (pins) begin
            chk("second write-back for one inquiry", n_again, 0); chk("HLDA late with BOFF# low", n_late, 0);
            if (n_same == 0 || n_held == 0) begin errs++; $display("  WRONG no inquiry during a write-back, or no HOLD with BOFF# low"); end
            $display("  inquiries during a write-back %0d, HOLD with BOFF# low %0d", n_same, n_held);
        end
        m_report(`NAME, 586, n, smc, c); $finish;
    end
    task automatic tick(); #5 clk = 1; #5 clk = 0; if (rst_n) begin #0.1; if (pins) p_step(); else m_step(); if (!m_boff_n) bus.active = 0;
        if (tr && (!ads_n || !eads_n || !brdy_n)) $display("%0d ads%b a%h wr%b mio%b dc%b cache%b lock%b brdy%b | eads%b %h hitm%b hlda%b mst%0d op%0d pc%h", c, ads_n, {a,3'b0}, w_r_n, m_io_n, d_c_n, cache_n, lock_n, brdy_n, eads_n, {a_in,5'b0}, hitm_n, hlda, mst, op, pc); end endtask
endmodule
