// p5_cpu with its caches on the repo's pin-level P5 bus model. Same plusargs and output as
// probe_priv.sv; results are read through the data cache. The bench drives nothing but reset.
module probe_priv;
    /* verilator lint_off UNUSEDSIGNAL */
    logic clk = 0, rst_n = 0, intr = 0, intr_ack, halted, dbg_single = 0;
    logic [7:0] intr_vector = 0, inta_vector = 0;
    logic ads_n, m_io_n, d_c_n, w_r_n, cache_n, lock_n, pcd, pwt, d_oe, hlda, hit_n, hitm_n, breq;
    logic [31:3] a; logic [7:0] be_n, op; logic [63:0] d_out, d_in;
    logic brdy_n, ken_n, wb_wt_n, boff_n, retire, retire2, unsupported, code32_out;
    logic [31:0] pc, next_pc, eip_out, eflags_out; logic [15:0] cs, ip, flags, ds, es, ss; logic [127:0] gpr, gpr_hi;
    logic io_wr; logic [15:0] io_port; logic [31:0] io_data, io_value = 32'h5a5a5a5a;
    int waits = 0, n_cycles, n_bursts, n_special, n_inta, n_locked, n_boff, ios = 0;
    logic wt = 0, backoff = 0;
    `include "p5_pins.svh"
    p5_cpu dut (.*, .intr_vector_valid(1'b0));
    p5_bus_model #(.RAM(1048576)) bus (.*, .boff_max(1), .io_base(16'hf0));
    `include "p5_peek.svh"
    function automatic logic [31:0] rd(input logic [31:0] x); return {peek(x + 3), peek(x + 2), peek(x + 1), peek(x)}; endfunction
    assign hold = 0; assign ahold = 0; assign eads_n = 1; assign inv = 0; assign shared = 0; assign a_in = 0;
    always @(negedge clk) if (rst_n && !ads_n && !m_io_n && d_c_n) ios++;
    logic stopped; assign stopped = unsupported || shutdown;
    initial begin
        string f; int n, c;
        #1; void'($value$plusargs("img=%s", f)); void'($value$plusargs("waits=%d", waits)); wt = $test$plusargs("wt") != 0; backoff = $test$plusargs("backoff") != 0; $readmemh(f, bus.ram);
        {bus.rom[65524], bus.rom[65523], bus.rom[65522], bus.rom[65521], bus.rom[65520]} = 40'h00008000ea; // JMP 0000:8000
        repeat (4) begin #5 clk = 1; #5 clk = 0; end rst_n = 1;
        for (c = 0; c < 200000 && !halted && !stopped; c++) begin #5 clk = 1; #5 clk = 0; end
        repeat (100) begin #5 clk = 1; #5 clk = 0; end
        $display("END %s ios=%0d", stopped ? "STOP" : halted ? "HALT" : "TIMEOUT", ios);
        if ($test$plusargs("why")) $display("unsupported=%b shutdown=%b pc=%h op=%h", unsupported, shutdown, pc, op);
        for (int i = 'h500; i < 'h560; i += 4) $display("%03x %08x", i, rd(i));
        for (int i = 0; i < 16; i++) if ($value$plusargs({"w", i < 10 ? string'(8'(48 + i)) : {"1", string'(8'(38 + i))}, "=%h"}, n)) $display("%03x %08x", n, rd(n));
        $finish;
    end
endmodule
