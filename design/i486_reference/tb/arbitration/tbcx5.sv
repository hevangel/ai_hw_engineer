`timescale 1ns/1ps
`define MEM ram
`define BO nc_boff_n
`define LB 4
`ifdef WRITEBACK
`define CACHE_WB 1
`else
`define CACHE_WB 0
`endif
`define WB 1                            // the master waits for the answer in both cache modes
`define ANS (answered ? wt_n : -1)
// Cyrix 5x86, with the same word port and arbiter as tb486dx.sv. A snoop is held until
// snoop_done, and the copy-back of a dirty line may use the bus while AHOLD is active.
module tb;
    logic [7:0] ram [0:(1<<20)-1];
    logic clk = 0, rst_n = 0, hold = 0, hlda = 0, ahold = 0, eads_n = 1, inv = 0, nc_boff_n = 1, hitm_n = 1, ads_n = 1, lock_n;
    logic [31:4] a_in = 0;
    logic mem_valid, mem_write, mem_ready = 0, mem_lock, halted, unsupported; logic [31:2] mem_addr; logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata = 0, eip;
    logic snoop_valid = 0, snoop_done, hitm, mem_copy_back, copying = 0, answered = 0, inv_q = 0, done_seen = 0, hitm_seen = 0; logic [31:4] snoop_addr = 0;
    `include "master.svh"
    cyrix_cx5x86 #(.PCR0_RESET(8'h07), .CCR2_RESET(`CACHE_WB ? 8'h06 : 8'h00)) dut (.clk, .rst_n, .clkmul(1'b0), .flush_n(1'b1),
        .snoop_valid, .snoop_addr, .snoop_invalidate(inv_q), .snoop_done, .hitm,
        .mem_valid, .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(), .mem_copy_back, .mem_addr, .mem_write, .mem_be, .mem_wdata, .mem_lock,
        .mem_ready, .mem_rdata, .mem_cacheable(1'b1),
        .io_valid(), .io_write(), .io_port(), .io_size(), .io_wdata(), .io_ready(1'b0), .io_rdata('0),
        .intr(1'b0), .irq_request(), .irq_ready(1'b0), .irq_vector('0), .ferr_n(), .ignne_n(1'b1),
        .retire(), .retire_ip(), .halted, .unsupported, .agi_stall(), .branch_events(), .eip, .eflags(), .cr0(), .cs(), .registers());
    assign lock_n = !mem_lock;
    int waits = 2, left = 0, n = 200, smc = 0, n_locked = 0, n_lockfetch = 0, n_open = 0; logic active = 0, need = 0; string img; longint c = 0;
    task automatic slave();
        if (mem_ready) active = 0;
        mem_ready = 0;
        // A locked read needs its write before mem_lock falls. These programs cause no faults.
        if (need && !mem_lock) begin n_open++; need = 0; if (n_open < 4) $display("%0t mem_lock fell before the locked write, eip=%h", $time, eip); end
        if (!hold) hlda = 0;
        else if (!active && !mem_lock) hlda = 1;
        if (active && copying != (hitm && mem_copy_back)) active = 0;      // a copy-back replaced the waiting transfer
        copying = hitm && mem_copy_back;
        if (hlda || !mem_valid || (ahold && !active && !copying)) return;
        if (!active) begin active = 1; left = rnd(waits + 1); if (mem_lock && !mem_copy_back && !dut.l1.owner) n_lockfetch++; end
        if (left > 0) begin left--; return; end
        for (int i=0;i<4;i++) mem_rdata[8*i +: 8] = ram[{mem_addr[19:2],2'b0}+i];
        if (mem_write) for (int i=0;i<4;i++) if (mem_be[i]) ram[{mem_addr[19:2],2'b0}+i] = mem_wdata[8*i +: 8];
        if (mem_lock && !mem_copy_back) begin n_locked++; need = !mem_write; end
        mem_ready = 1;
    endtask
    initial begin
        for (int i=0;i<(1<<20);i++) ram[i] = 0;
        void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("modes=%d", modes));
        void'($value$plusargs("n=%d", n)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        tssmode = $test$plusargs("tss") != 0; l1st = -1;
        $readmemh(img, ram); {ram['hffff4],ram['hffff3],ram['hffff2],ram['hffff1],ram['hffff0]} = 40'h00008000ea;
        repeat (20) tick(); rst_n = 1;
        while (!halted && !unsupported && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (3000) tick();
        if (!halted) $display("CPU did not halt (unsupported=%b eip=%h)", unsupported, eip);
        chk("code fetches with mem_lock high", n_lockfetch, 0); chk("lock released before the write", n_open, 0);
        if (n_locked == 0) begin errs++; $display("  WRONG no locked transfer"); end
        if (`CACHE_WB && ops < 'h400 && n_wb == 0) begin errs++; $display("  WRONG no snoop hit a dirty line"); end
        m_report(`NAME, 486, n, smc, c); $display("  locked transfers %0d", n_locked); $finish;
    end
    task automatic tick();
        #5 done_seen = snoop_valid && snoop_done; hitm_seen = hitm; clk = 1; #5 clk = 0;
        if (!rst_n) return;
        if (done_seen) snoop_valid = 0;
        if (done_seen || hitm_seen) answered = 1;
        hitm_n = !hitm_seen;
        #0.1 m_step();
        if (!eads_n) begin
            if (snoop_valid) begin errs++; $display("  WRONG a second snoop before snoop_done"); end
            snoop_valid = 1; snoop_addr = a_in; inv_q = inv; answered = 0;
        end
        #0.1 slave();
    endtask
endmodule
