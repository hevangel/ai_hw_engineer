`timescale 1ns/1ps
`define MEM ram
`define BO boff_n
`define LB 4
`ifdef AM5X86
 `define WB wbmode
`else
 `define WB 0
`endif
`define ANS ansclk
module tb;
    int ansclk = 2; logic wbmode = 0, aimed = 0;
    logic [7:0] ram [0:(1<<20)-1];
    logic clk = 0, core_clk = 0, rst_n = 0, por = 1;   // Am486 TAP needs a falling POR#
    logic hold=0, ahold=0, eads_n=1, inv=1, boff_n=1, hlda, hitm_n, lock_n; logic [31:4] a_in = 0;
    logic ken_n=0, bs8_n=1, bs16_n=1, ready_n=1, brdy_n=1, ads_n, blast_n, bus_oe, addr_oe, d_oe, mio_o, dc_o, wr_o, halted, shutdown;
    logic [31:2] a_o; logic [3:0] be_n; logic [31:0] d_o, d_i;
    `include "master.svh"
`define COMMON .clk, .intr(1'b0), .nmi(1'b0), .ignne_n(1'b1), .a20m_n(1'b1), .flush_n(1'b1), .ken_n, .bs8_n, .bs16_n, .ready_n, .brdy_n, .hold, .ahold, .eads_n, .boff_n, .d_i, .dp_i(4'b0), \
    .hlda, .bus_oe, .addr_oe, .ads_n, .blast_n, .lock_n, .a_o, .be_n, .mio_o, .dc_o, .wr_o, .d_o, .d_oe, .halted, .shutdown
`ifdef AM5X86
    amd_am5x86 dut (`COMMON, .core_clk, .rst_n, .clkmul(1'b0), .wb_wt_n(wbmode), .up_n(1'b1), .smi_n(1'b1), .sreset(1'b0), .stpclk_n(1'b1), .inv, .a_i(a_in), .hitm_n);
`elsif AM486
    assign hitm_n = 1;
    amd_am486dx_native32 dut (`COMMON, .reset(!rst_n), .a_i({a_in, 2'b0}), .tck(1'b0), .por_n(por), .tms(1'b1), .tdi(1'b1));
`elsif CX486
    assign hitm_n = 1;
    cyrix_cx486dx_native32 dut (`COMMON, .rst_n, .snoop_valid(1'b0), .snoop_addr('0), .a_i(a_in));
`else
    assign hitm_n = 1;
    i486_reference_native32 dut (`COMMON, .rst_n, .snoop_valid(1'b0), .snoop_addr('0), .a_i(a_in));
`endif
    int waits = 2, width = 0, n = 200, smc = 0, gen = 486, left = 0; logic active = 0, fresh = 0; string img; longint c = 0; int nc = 0;
    logic [31:0] ad;
    task automatic slave();
        ready_n = 1; brdy_n = 1;
        if (!boff_n) active = 0;
        if (!ads_n && boff_n) begin
            if (active) begin $display("PROTOCOL: ADS# inside a cycle at %0t", $time); $finish; end
            if (hlda) begin $display("PROTOCOL: ADS# with HLDA"); $finish; end
            active = 1; fresh = 1; left = rnd(waits+1); nc++;
            bs8_n = !(width == 1 || (width == 3 && rnd(3) == 0)); bs16_n = !(width == 2 || (width == 3 && rnd(2) == 0));
        end else if (active) begin
            if (left > 0) left--;
            else begin
                ad = {12'b0, a_o[19:2], 2'b0};
                if (a_o[31:20] == 12'hfff) ad = {12'b0, a_o[19:2], 2'b0};
                for (int i=0;i<4;i++) d_i[8*i +: 8] = ram[ad+i];
                if (wr_o && mio_o) begin
                    logic [3:0] m; m = ~be_n;
                    if (!bs8_n) m = m & (~m + 4'd1); else if (!bs16_n) m = m[1:0] != 0 ? m & 4'b0011 : m;
                    for (int i=0;i<4;i++) if (m[i]) ram[ad+i] = d_o[8*i +: 8];
                end
                if (rnd(3) == 0) ready_n = 0; else brdy_n = 0;
                if (!ready_n || !blast_n) active = 0;
                left = rnd(waits+1);
            end
        end
    endtask
    initial begin
        for (int i=0;i<(1<<20);i++) ram[i] = 0;
        void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("width=%d", width)); void'($value$plusargs("modes=%d", modes));
        void'($value$plusargs("n=%d", n)); void'($value$plusargs("smc=%d", smc)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        wbmode = $test$plusargs("wb") != 0; tssmode = $test$plusargs("tss") != 0; l1st = -1; aimed = $test$plusargs("aim") != 0;
        $readmemh(img, ram); {ram['hffff4],ram['hffff3],ram['hffff2],ram['hffff1],ram['hffff0]} = 40'h00008000ea;
        por = 0; repeat (20) tick(); por = 1; rst_n = 1;
        while (!halted && !shutdown && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (6000) tick();
        if (!halted) $display("CPU did not halt (shutdown=%b)", shutdown);
        m_report(`NAME, gen, n, smc, c); $finish;
    end
    task automatic tick();
        for (int k=0;k<4;k++) begin #1 begin core_clk = 1; if (k == 0) clk = 1; end #1 begin core_clk = 0; if (k == 1) clk = 0; end
            if (k == 1 && rst_n) begin #0.1;
                // +aim: write X only while the CPU reads the rest of X's first word (BS8#, BS16#).
                aim = !aimed || (bus_oe && !wr_o && {a_o,2'b0} == X && be_n[0] && !(&be_n));
                m_step(); slave(); end end
    endtask
endmodule
