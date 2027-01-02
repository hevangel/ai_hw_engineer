`timescale 1ns/1ps
`define MEM ram
`define BO nc_boff_n
`define LB 4
`define WB 0
`define ANS 2
module tb;
    logic [7:0] ram [0:(1<<20)-1];
    logic clk=0, clk2=0, reset=1, ready_n=1, hold=0, hlda, lock_n, soe, m_io, s1, s0, cod, bhe_n, halted, shutdown, perr;
    logic ahold=0, eads_n=1, inv=0, nc_boff_n=1, hitm_n=1, ads_n; logic [31:4] a_in=0;
    logic [23:0] a; logic [15:0] d_o, d_i;
    assign ads_n = !soe;
    `include "master.svh"
    intel_80286_native_cpu dut (.clk_i(clk), .clk_2x_i(clk2), .reset_i(reset), .res_n_i(1'b1), .ready_n_i(ready_n), .cenl_i(1'b1), .cen_i(1'b1), .cmdly_i(1'b0), .hold_i(hold), .intr_i(intr), .nmi_i(1'b0),
        .busy_i(1'b0), .error_n_i(1'b1), .pereq_i(pereq), .peack_n_o(peack_n), .data_i(d_i), .data_o(d_o), .address_o(a), .bhe_n_o(bhe_n), .cod_inta_o(cod), .m_io_o(m_io), .s1_o(s1), .s0_o(s0), .status_oe_o(soe), .lock_n_o(lock_n), .hlda_o(hlda),
        .protocol_error_o(perr), .halted_o(halted), .shutdown_o(shutdown));
    // +pe: an 80287 that asks for 1 to 4 words after each ESC. The two sides of a word are one
    // locked transfer (80286 HRM tables 3-3 and 3-5): no HLDA and LOCK# low in between.
    logic pereq=0, peack_n, pe=0, pe_open=0; int pe_left=0, pe_gap=0, n_pe=0, n_pehlda=0, n_pelock=0, n_pewait=0;
    logic active=0, wr=0, intr=0, h=0; int n_i=0, idle=0;   // +inta: 80286 HRM Fig. 3-16 note H, three Ti between the INTA cycles
    int waits=2, left=0, n=200, pe_bytes=0; logic m_io_q=0; longint c=0; string img; logic [19:0] ad; logic lo, hi;
    task automatic slave();
        if (pe) begin
            if (pe_open && hlda) begin n_pehlda++; pe_open = 0; if (n_pehlda < 4) $display("%0t HLDA inside a processor-extension transfer", $time); end
            if (pe_open && lock_n) begin n_pelock++; if (n_pelock < 4) $display("%0t LOCK# high inside a processor-extension transfer", $time); end
            if (pe_open && hold) n_pewait++;
            if (pe_gap > 0) begin pe_gap--; if (pe_gap == 0) pereq = pe_left > 0; end
        end
        if (!ready_n) active = 0;
        ready_n = 1;
        if (intr) begin
            if (soe && !cod && !m_io && !s1 && !s0) begin n_i++; if (n_i == 2) begin intr = 0; $display("%s %0d Ti between the two INTA cycles (manual: 3), HLDA between them: %b", idle == 3 && !h ? "PASS" : "FAIL", idle, h); $finish; end end
            else if (n_i == 1 && !soe && !active) begin idle++; h |= hlda; end
        end
        if (soe) begin
            if (hlda) begin $display("PROTOCOL: Ts with HLDA"); $finish; end
            if (m_io && !s1 && !s0) return;                       // halt or shutdown
            active = 1; wr = s1 && !s0; ad = a[19:0]; m_io_q = m_io;
            if (pe && !peack_n && !pe_open) begin pe_open = 1; pe_bytes = 4; pereq = 0; end
            lo = !a[0]; hi = !bhe_n; left = rnd(waits+1);
        end else if (active) begin
            if (left > 0) left--; else begin
                d_i = {ram[{ad[19:1],1'b1}], ram[{ad[19:1],1'b0}]};
                if (wr) begin if (lo) ram[{ad[19:1],1'b0}] = d_o[7:0]; if (hi) ram[{ad[19:1],1'b1}] = d_o[15:8]; end
                ready_n = 0;
                if (pe && !m_io_q && wr && ad == 'hf8) begin pe_left = 1 + rnd(4); pereq = 1; end    // the opcode of an ESC
                if (pe && pe_open) begin                          // both sides move two bytes
                    pe_bytes -= int'(lo) + int'(hi);
                    if (pe_bytes == 0) begin pe_open = 0; n_pe++; pe_left--; pe_gap = 1 + rnd(20); end
                end end end
    endtask
    initial begin
        for (int i=0;i<(1<<20);i++) ram[i] = 0;
        void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("n=%d", n)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        ops = ops & 'hffff1; tssmode = $test$plusargs("tss") != 0; pe = $test$plusargs("pe") != 0; $readmemh(img, ram); {ram['hffff4],ram['hffff3],ram['hffff2],ram['hffff1],ram['hffff0]} = 40'h00008000ea;
        repeat (40) tick(); reset = 0; if ($test$plusargs("inta")) begin repeat (300) tick(); intr = 1; end
        while (!halted && !shutdown && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (3000) tick();
        if (!halted) $display("CPU did not halt (shutdown=%b)", shutdown);
        if (pe) begin
            chk("HLDA inside a transfer", n_pehlda, 0); chk("LOCK# high inside a transfer", n_pelock, 0);
            if (n_pe < n || n_pewait < 10) begin errs++; $display("  WRONG too few transfers with HOLD"); end
            $display("%s 286 extension words %0d, clocks with HOLD waiting %0d, master ops %0d", errs == 0 ? "PASS" : "FAIL", n_pe, n_pewait, n_op);
        end else m_report(`NAME, 286, n, 0, c);
        $finish;
    end
    task automatic tick(); #1 begin clk = 1; clk2 = 1; end #1 clk2 = 0; #1 begin clk2 = 1; clk = 0; end #0.1 if (!reset) begin m_step(); slave(); end #0.5 clk2 = 0; endtask
endmodule
