`timescale 1ns/1ps
`define MEM ram
`define BO nc_boff_n
`define LB 4
`define WB 0
`define ANS 2
module tb;
    logic [7:0] ram [0:(1<<20)-1];
    logic clk=0, rst_n=0, hold=0, hlda, lock_n, ads_n, mio_o, dc_o, wr_o, d_oe, ready_n=1, na_n=1, bs16_n=1, halted, shutdown;
    logic ahold=0, eads_n=1, inv=0, nc_boff_n=1, hitm_n=1; logic [31:4] a_in=0;
    logic [31:0] a; logic [3:0] be; logic [31:0] d_out, d_in;
    `include "master.svh"
`define C386 .clk, .rst_n, .ads_n, .mio_o, .dc_o, .wr_o, .lock_n, .d_oe, .ready_n, .hold, .hlda, .cp_present_i(1'b0), .pereq_i(1'b0), .busy_n(1'b1), .error_n(1'b1), .intr_i(1'b0), .nmi_i(1'b0), .halted_o(halted), .shutdown_o(shutdown)
`define DBG .rep_stop_i(1'b0), .dbg_load_i(1'b0), .dbg_idx_i('0), .dbg_data_i('0), .pf_flush_i(1'b0)
    logic [3:0] be_n; logic bhe_n, ble_n; logic [15:0] d16;
`ifdef SX
    localparam W16 = 1;
    assign a[31:24] = 0; assign a[0] = 0; assign be = {2'b00, ~bhe_n, ~ble_n}; assign d_out = {16'b0, d16};
 `ifdef CYRIX
    cyrix_cx486slc dut (`C386, .a_o(a[23:1]), .bhe_n, .ble_n, .d_o(d16), .d_i(d_in[15:0]), .ken_n(1'b0), .flush_n(flush_n), .a20m_n(1'b1));
 `else
    intel_80386sx dut (`C386, `DBG, .a_o(a[23:1]), .bhe_n, .ble_n, .d_o(d16), .d_i(d_in[15:0]), .na_n);
 `endif
`else
    localparam W16 = 0;
    assign a[1:0] = 0; assign be = ~be_n;
 `ifdef CYRIX
    cyrix_cx486dlc dut (`C386, .a_o(a[31:2]), .be_n, .d_o(d_out), .d_i(d_in), .bs16_n, .ken_n(1'b0), .flush_n(flush_n), .a20m_n(1'b1));
 `else
    intel_80386dx dut (`C386, `DBG, .a_o(a[31:2]), .be_n, .d_o(d_out), .d_i(d_in), .na_n, .bs16_n);
 `endif
`endif
    logic flush_n = 1;
    typedef struct packed {logic [19:0] a; logic [3:0] be; logic wr, mio, dc, lk;} cyc_t;
    cyc_t cur, nxt; logic active=0, has=0, sp=0; int waits=2, left=0, n=200, smc=0, na=0, b16=0; longint c=0; string img; int n_pipe=0, n_lockfetch=0, n_split=0;
    task automatic slave();
        cyc_t s; logic was; was = !ready_n;
        s = '{a[19:0], be, wr_o, mio_o, dc_o, !lock_n};
        if (was) begin active = 0; if (has) begin cur = nxt; active = 1; has = 0; left = rnd(waits+1); sp = 0; end end
        ready_n = 1; na_n = 1; bs16_n = 1;
        if (!ads_n) begin
            if (hlda) begin $display("PROTOCOL: ADS# with HLDA at %0t", $time); $finish; end
            if (!lock_n && mio_o && !dc_o && !wr_o) n_lockfetch++;
            if (active) begin if (has) begin $display("PROTOCOL: third ADS# at %0t", $time); $finish; end nxt = s; has = 1; n_pipe++; end
            else begin cur = s; active = 1; left = rnd(waits+1); return; end   // this is T1
        end
        if (!active) return;
        if (na && rnd(2) == 0) na_n = 0;
        if (left > 0) begin left--; return; end
        for (int i=0;i<4;i++) d_in[8*i +: 8] = ram[{cur.a[19:2],2'b0}+i];
        if (W16) d_in[15:0] = {ram[{cur.a[19:1],1'b1}], ram[{cur.a[19:1],1'b0}]};
        if (!W16 && b16 && !(na_n == 0) && rnd(2) == 0) begin
            bs16_n = 0;
            if (cur.be[1:0] == 0) d_in = {16'hdead, d_in[31:16]}; else d_in[31:16] = 16'hbeef;
        end
        if (cur.wr && cur.mio && cur.dc) begin
            if (W16) begin for (int i=0;i<2;i++) if (cur.be[i]) ram[{cur.a[19:1],1'b0}+i] = d_out[8*i +: 8]; end
            else if (bs16_n) begin for (int i=0;i<4;i++) if (cur.be[i]) ram[{cur.a[19:2],2'b0}+i] = d_out[8*i +: 8]; end
            else if (cur.be[1:0] != 0) begin for (int i=0;i<2;i++) if (cur.be[i]) ram[{cur.a[19:2],2'b0}+i] = d_out[8*i +: 8]; end
            else for (int i=2;i<4;i++) if (cur.be[i]) ram[{cur.a[19:2],2'b0}+i] = d_out[8*(i-2) +: 8];
        end
        ready_n = 0;
    endtask
    initial begin
        for (int i=0;i<(1<<20);i++) ram[i] = 0;
        void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("na=%d", na)); void'($value$plusargs("b16=%d", b16));
        void'($value$plusargs("n=%d", n)); void'($value$plusargs("smc=%d", smc)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        tssmode = $test$plusargs("tss") != 0; l1st = -1; $readmemh(img, ram); {ram['hffff4],ram['hffff3],ram['hffff2],ram['hffff1],ram['hffff0]} = 40'h00008000ea;
        repeat (20) tick(); rst_n = 1;
        while (!halted && !shutdown && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (3000) tick();
        if (!halted) $display("CPU did not halt (shutdown=%b)", shutdown);
`ifdef DX
        if ($test$plusargs("split") && n_split == 0) begin errs++; $display("  WRONG HOLD was never granted inside a misaligned transfer"); end
`endif
        chk("code fetches with LOCK# low", n_lockfetch, 0); m_report(`NAME, 386, n, smc, c); $display("  pipelined ADS# %0d", n_pipe); $finish;
    end
`ifdef DX   // HOLD between the two cycles of a misaligned transfer (231732-005 sec. 3.6)
    logic split = 0;
    always @(negedge clk) begin
        if (hlda && dut.u_bus.st == dut.u_bus.B_SPLIT && !split) n_split++;
        split = hlda && dut.u_bus.st == dut.u_bus.B_SPLIT;
    end
`endif
    task automatic tick(); #5 clk = 1; #5 clk = 0; if (rst_n) begin #0.1; m_step(); #0.1; slave(); end endtask
endmodule
