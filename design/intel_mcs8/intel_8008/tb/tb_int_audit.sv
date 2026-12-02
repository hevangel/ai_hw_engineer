// Interrupt and reset audit of intel_8008_native (issue #318). Expected values
// come from the MCS-8 User's Manual (references/intel_mcs8_users_manual_nov1973.md):
// INTERRUPT is honoured at an instruction boundary, the CPU enters T1I, the
// external logic jams one instruction (RST n = 00AAA101) onto D0-D7, the PC is
// not incremented by T1I, RST pushes the PC and jumps to AAA000, STOPPED is
// left only by INTERRUPT, reset leaves the CPU STOPPED with PC 0.
// The bench plays memory and the interrupt controller: it drops INTERRUPT when
// it sees T1I (as the SIM8-01 style logic does) unless a scenario holds it.
module tb_int_audit;
    localparam logic [2:0] S_T1 = 3'b010, S_T1I = 3'b110, S_T2 = 3'b100,
                           S_T3 = 3'b001, S_WAIT = 3'b000, S_STOP = 3'b011;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0, ready = 1, interrupt_i = 0;
    logic [7:0] d_i;
    logic [7:0] d_o;
    logic d_oe, sync, retire, halted;
    logic [2:0] s;
    logic [13:0] pc_debug;
    logic [7:0] a_debug;
    logic [3:0] flags_debug;
    intel_8008_native #(.BOOT_STOPPED(1'b1)) dut (.*);

    logic [7:0] mem [0:16383];
    logic [7:0] jam;
    logic hold_int;          // scenario: keep INTERRUPT asserted
    integer ready_low;       // scenario: states of READY low after each T1I T2
    logic [7:0] lo, hi;
    logic jam_cycle;
    // Fetch log: address and whether the fetch was a T1I jam.
    logic [13:0] f_addr [0:255];
    logic        f_int  [0:255];
    logic [7:0]  f_a    [0:255];
    integer nf;
    integer t1i_count, wait_count, jam_reads;
    integer errors = 0, checks = 0;

    task automatic check(input bit ok, input string what);
        checks++;
        if (!ok) begin errors++; $display("FAIL: %s", what); end
    endtask

    // Bus / memory / interrupt-controller model, evaluated at each negedge.
    always @(negedge clk) begin
        d_i = 8'h5a;
        if ((s == S_T1 || s == S_T1I) && d_oe) lo = d_o;
        if (s == S_T1I && sync) begin
            jam_cycle = 1; t1i_count++;
            if (!hold_int) interrupt_i = 0;
        end
        if (s == S_T2 && d_oe && sync) begin
            hi = d_o;
            if (d_o[7:6] == 2'b00) begin
                f_addr[nf] = {d_o[5:0], lo}; f_int[nf] = jam_cycle; f_a[nf] = a_debug; nf++;
            end
        end
        if (s == S_WAIT && sync) wait_count++;
        if (s == S_T3 && !d_oe) begin
            if (jam_cycle) begin d_i = jam; end
            else d_i = mem[{hi[5:0], lo}];
        end
        if (s == S_T3 && !sync) begin
            if (jam_cycle) begin jam_cycle = 0; jam_reads++; end
        end
        // READY held low for `ready_low` states in the T2 of a T1I cycle.
        if (s == S_T2 && jam_cycle && ready_low > 0 && sync) ready = 0;
        if (s == S_WAIT && sync && ready_low > 0) begin
            ready_low--;
            if (ready_low == 0) ready = 1;
        end
    end

    task automatic do_reset(input logic [7:0] fill);
        rst_n = 0; interrupt_i = 0; hold_int = 0; ready = 1; ready_low = 0;
        jam_cycle = 0; nf = 0; t1i_count = 0; wait_count = 0; jam_reads = 0;
        for (int i = 0; i < 16384; i++) mem[i] = fill;
        repeat (4) @(negedge clk);
        rst_n = 1;
    endtask
    task automatic clocks(input integer n);
        repeat (n) @(negedge clk);
    endtask

    initial begin
        // 1. Power-on/simulation reset: STOPPED, PC 0, no bus activity until INTERRUPT.
        do_reset(8'hC0);
        for (int i = 0; i < 40; i++) begin
            check(s == S_STOP && !d_oe, "reset: CPU must stay STOPPED without INTERRUPT");
            @(negedge clk);
        end
        check(nf == 0 && pc_debug == 14'd0, "reset: no fetch and PC 0 while STOPPED");

        // 2. RST n jam at every vector from STOPPED. Mem at vector is HLT.
        for (int n = 0; n < 8; n++) begin
            do_reset(8'hC0);
            mem[n*8] = 8'h00;           // HLT at the vector
            jam = {2'b00, n[2:0], 3'b101};
            clocks(3);
            interrupt_i = 1;
            clocks(80);
            check(nf >= 2, $sformatf("RST %0d: expected T1I fetch then vector fetch", n));
            check(f_int[0] && f_addr[0] == 14'd0, $sformatf("RST %0d: T1I fetch at PC 0 (PC not incremented)", n));
            check(!f_int[1] && f_addr[1] == 14'(n*8), $sformatf("RST %0d: next fetch at %0d got %0d", n, n*8, f_addr[1]));
            check(nf == 2, $sformatf("RST %0d: one jam only (fetches %0d)", n, nf));
            check(jam_reads == 1 && t1i_count == 1, $sformatf("RST %0d: exactly one T1I and one jam read", n));
            check(s == S_STOP, $sformatf("RST %0d: HLT at vector reaches STOPPED", n));
        end

        // 3. HLT then wake with RST 3 (return address is the HLT successor).
        do_reset(8'hC0);
        mem[0] = 8'h00; mem[8'h18] = 8'h00;
        jam = 8'hC0;                    // NOP jam wakes the CPU into PC 0 = HLT
        clocks(3); interrupt_i = 1; clocks(60);
        check(s == S_STOP && nf == 2 && !f_int[1] && f_addr[1] == 14'd0, "HLT wake: NOP jam then HLT at 0");
        jam = {2'b00, 3'd3, 3'b101};
        interrupt_i = 1; clocks(80);
        check(s == S_STOP && nf == 4 && f_int[2] && f_addr[2] == 14'd1 && f_addr[3] == 14'h18,
              $sformatf("HLT wake: T1I at PC 1 then vector 18h (nf=%0d addr2=%0d addr3=%0h)", nf, f_addr[2], f_addr[3]));

        // 4. READY low during injection: the jam is consumed once, address unchanged.
        do_reset(8'hC0);
        mem[8'h28] = 8'h00;
        jam = {2'b00, 3'd5, 3'b101};
        ready_low = 5;
        clocks(3); interrupt_i = 1; clocks(120);
        check(wait_count == 5, $sformatf("wait during T1I: %0d wait states, expected 5", wait_count));
        check(nf == 2 && f_int[0] && f_addr[1] == 14'h28 && jam_reads == 1 && s == S_STOP,
              "wait during T1I: single jam, vector 28h reached");

        // 5. INTERRUPT during a two-cycle instruction is taken after it completes.
        do_reset(8'hC0);
        mem[0] = 8'h06; mem[1] = 8'h11; mem[8'h08] = 8'h00;
        jam = 8'hC0;
        clocks(3); interrupt_i = 1;      // wake with a NOP jam
        wait (nf == 2);                    // LAI fetch started, NOP jam consumed
        jam = {2'b00, 3'd1, 3'b101};
        interrupt_i = 1;                   // request while LAI is executing
        clocks(120);
        check(nf == 4 && !f_int[1] && f_addr[1] == 14'd0,
              "mid-instruction: LAI runs to completion (instruction fetch log: wake, LAI, T1I, vector)");
        check(f_int[2] && f_addr[2] == 14'd2 && f_addr[3] == 14'h08 && f_a[3] == 8'h11,
              $sformatf("mid-instruction: T1I after LAI at PC 2, A=11h at vector (nf=%0d)", nf));

        // 6. Held request: INTERRUPT is level sensitive here, so while held every
        // instruction boundary is a T1I and no ordinary instruction executes.
        do_reset(8'hC0);
        jam = 8'h05;                       // RST 0
        hold_int = 1; clocks(3); interrupt_i = 1; clocks(200);
        check(t1i_count > 8, $sformatf("held request: T1I repeats (%0d)", t1i_count));
        begin
            logic all_int = 1;
            for (int i = 0; i < nf; i++) if (!f_int[i]) all_int = 0;
            check(all_int, "held request: no ordinary fetch while INTERRUPT is held");
        end
        hold_int = 0; interrupt_i = 0; clocks(60);
        check(nf > t1i_count - 1 && !f_int[nf-1], "held request: normal fetches resume after release");

        // 7. Reset in the middle of operation returns to STOPPED, PC 0.
        do_reset(8'hC0);
        jam = 8'hC0; clocks(3); interrupt_i = 1; clocks(60);
        check(s != S_STOP, "reset: running before reset");
        rst_n = 0; clocks(3); rst_n = 1; clocks(10);
        check(s == S_STOP && pc_debug == 14'd0 && !d_oe, "reset: mid-run reset returns to STOPPED at PC 0");

        $display("int_audit: %0d checks, %0d errors", checks, errors);
        if (errors != 0) $fatal(1, "int audit failed");
        $display("PASS: interrupt/reset audit, %0d checks", checks);
        $finish;
    end
endmodule
