`timescale 1ns/1ps
`define MEM ram
`define BO nc_boff_n
`define LB 4
`define WB 0
`define ANS 2
module tb;
    logic [7:0] ram [0:(1<<20)-1];
    logic clk=0, reset=1, ready=1, hold=0, hlda, hlda_min, lock_n, lock_pin, halted, fault, minm=1; logic [1:0] rq_n=3, gnt_n, gnt_oe; logic [2:0] st, ph;
    logic ahold=0, eads_n=1, inv=0, nc_boff_n=1, hitm_n=1, ads_n; logic [31:4] a_in=0; logic [3:0] as; logic hold_pin; logic bhe_n;
    assign lock_n = 1; assign ads_n = ph != 1;
    `include "master.svh"
`define C86 .clk, .reset_i(reset), .min_mode_i(minm), .ready_i(ready), .intr_i(1'b0), .nmi_i(1'b0), .test_n_i(1'b0), .hold_i(hold_pin), .rqgt_n_i(rq_n), .address_status_o(as), .hlda_o(hlda_min), .rqgt_n_o(gnt_n), .rqgt_oe_o(gnt_oe), .status_o(st), .phase_o(ph), .lock_n_o(lock_pin), .halted_o(halted), .fault_o(fault)
    logic [19:0] ad; logic [2:0] cs_st; logic lo, hi;
`ifdef I88
    logic [7:0] ado, adi, ah;
    intel_8088_chip dut (`C86, .ad_i(adi), .ad_o(ado), .high_address_o(ah));
    assign adi = ram[ad]; wire [19:0] apin = {as, ah, ado};
`else
    logic [15:0] ado, adi;
    intel_8086_chip dut (`C86, .ad_i(adi), .ad_o(ado), .bhe_status_n_o(bhe_n));
    assign adi = {ram[{ad[19:1],1'b1}], ram[{ad[19:1],1'b0}]}; wire [19:0] apin = {as, ado};
`endif
    // Maximum mode: request pulse, grant pulse, release pulse on RQ/GT0 or RQ/GT1 (8086 family manual, ch. 4).
    int rs = 0; logic line = 0, gr = 0;
    assign hold_pin = minm && hold; assign hlda = minm ? hlda_min : gr;
    task automatic rqgt();
        rq_n = 3;
        case (rs) 0: if (hold && !minm) begin line = rnd(2) != 0; rq_n[line] = 0; rs = 1; end
            1: if (gnt_oe[line] && !gnt_n[line]) begin gr = 1; rs = 2; end
            2: if (!hold) begin rq_n[line] = 0; gr = 0; rs = 3; end
            3: rs = 4; default: rs = 0; endcase
    endtask
    int waits=2, left=0, n=200, n_hold_bus=0; longint c=0; string img; logic done;
    task automatic slave();
        if (ph == 1) begin ad = apin; cs_st = st; left = rnd(waits+1); lo = !ad[0]; hi = `ifdef I88 0 `else !bhe_n `endif ; done = 0; if (hlda) begin $display("PROTOCOL: T1 while the bus is granted"); $finish; end end
        ready = 1; if (ph == 2 || ph == 3 || ph == 4) begin ready = left == 0; if (left > 0) left--; end
        if (ph == 5 && !done) begin done = 1; if (cs_st == 3'b110) begin
`ifdef I88
            ram[ad] = ado;
`else
            if (lo) ram[{ad[19:1],1'b0}] = ado[7:0]; if (hi) ram[{ad[19:1],1'b1}] = ado[15:8];
`endif
        end end
    endtask
    initial begin
        for (int i=0;i<(1<<20);i++) ram[i] = 0;
        void'($value$plusargs("img=%s", img)); void'($value$plusargs("waits=%d", waits)); void'($value$plusargs("seed=%d", mr)); void'($value$plusargs("n=%d", n)); void'($value$plusargs("gap=%d", gapmax)); void'($value$plusargs("ops=%h", ops));
        minm = $test$plusargs("max") == 0; l1st = -1; ops = ops & 'h3f3; $readmemh(img, ram); {ram['hffff4],ram['hffff3],ram['hffff2],ram['hffff1],ram['hffff0]} = 40'h00008000ea;
        repeat (10) tick(); reset = 0;
        while (!halted && !fault && c < 6000000) begin tick(); c++; end
        mstop = 1; repeat (3000) tick();
        if (!halted) $display("CPU did not halt (fault=%b)", fault);
        m_report({`NAME, minm ? " min" : " max"}, 86, n, 0, c); $finish;
    end
    task automatic tick(); #5 clk = 1; #5 clk = 0; #0.1 if (!reset) begin slave(); m_step(); rqgt(); end endtask
endmodule
