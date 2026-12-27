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
        .busy_i(1'b0), .error_n_i(1'b1), .pereq_i(1'b0), .data_i(d_i), .data_o(d_o), .address_o(a), .bhe_n_o(bhe_n), .cod_inta_o(cod), .m_io_o(m_io), .s1_o(s1), .s0_o(s0), .status_oe_o(soe), .lock_n_o(lock_n), .hlda_o(hlda),
        .protocol_error_o(perr), .halted_o(halted), .shutdown_o(shutdown));
    logic active=0, wr=0, intr=0, h=0; int n_i=0, idle=0;   // +inta: 80286 HRM Fig. 3-16 note H, three Ti between the INTA cycles
    int waits=2, left=0, n=200; longint c=0; string img; logic [19:0] ad; logic lo, hi;
    task automatic slave();
        if (!ready_n) active = 0;
        ready_n = 1;
        if (intr) begin
            if (soe && !cod && !m_io && !s1 && !s0) begin n_i++; if (n_i == 2) begin intr = 0; $display("%s %0d Ti between the two INTA cycles (manual: 3), HLDA between them: %b", idle == 3 && !h ? "PASS" : "FAIL", idle, h); $finish; end end
            else if (n_i == 1 && !soe && !active) begin idle++; h |= hlda; end
        end
        if (soe) begin
            if (hlda) begin $display("PROTOCOL: Ts with HLDA"); $finish; end
            if (m_io && !s1 && !s0) return;                       // halt or shutdown
            active = 1; wr = s1 && !s0; ad = a[19:0]; lo = !a[0]; hi = !bhe_n; left = rnd(waits+1);
        end else if (active) begin
            if (left > 0) left--; else begin
                d_i = {ram[{ad[19:1],1'b1}], ram[{ad[19:1],1'b0}]};
                if (wr) begin if (lo) ram[{ad[19:1],1'b0}] = d_o[7:0]; if (hi) ram[{ad[19:1],1'b1}] = d_o[15:8]; end
                ready_n = 0; end end
    endtask
    initial begin
        for (int i=0;i<(1<<20);i++) ram[i] = 0;
        void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("n=%d", n)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        ops = ops & 'hff1; $readmemh(img, ram); {ram['hffff4],ram['hffff3],ram['hffff2],ram['hffff1],ram['hffff0]} = 40'h00008000ea;
        repeat (40) tick(); reset = 0; if ($test$plusargs("inta")) begin repeat (300) tick(); intr = 1; end
        while (!halted && !shutdown && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (3000) tick();
        if (!halted) $display("CPU did not halt (shutdown=%b)", shutdown);
        m_report(`NAME, 286, n, 0, c); $finish;
    end
    task automatic tick(); #1 begin clk = 1; clk2 = 1; end #1 clk2 = 0; #1 begin clk2 = 1; clk = 0; end #0.1 if (!reset) begin m_step(); slave(); end #0.5 clk2 = 0; endtask
endmodule
