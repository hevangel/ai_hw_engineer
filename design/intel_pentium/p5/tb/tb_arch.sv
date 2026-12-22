// Runs a self-checking program on p5_cpu and compares memory, seen through
// the data cache, with expected values derived from the Intel manual
// (tb/test_core_arch.py). It covers architecture where the Unicorn replay
// oracle is silent or wrong.
//
//   +dir=PATH  holds disk.hex (64 KiB ROM) and expected.txt lines
//              "address value name"
//
// Interrupt vectors come from bus acknowledge cycles. Port E0h: raise INTR
// with the written vector until it is acknowledged. Port E2h: the same, 40
// clocks later.
module tb_arch;
    /* verilator lint_off UNUSEDSIGNAL */
    logic clk = 0, rst_n = 0;
    logic intr = 0, intr_ack, halted;
    logic [7:0] intr_vector = 0, inta_vector = 0;
    logic dbg_single = 0;
    logic ads_n, m_io_n, d_c_n, w_r_n, cache_n, lock_n, pcd, pwt, d_oe, hlda, hit_n, hitm_n, breq;
    logic [31:3] a;
    logic [7:0] be_n, op;
    logic [63:0] d_out, d_in;
    logic brdy_n, ken_n, wb_wt_n, boff_n;
    logic retire, retire2, unsupported, code32_out;
    logic [31:0] pc, next_pc, eip_out, eflags_out;
    logic [15:0] cs, ip, flags, ds, es, ss;
    logic [127:0] gpr, gpr_hi;
    logic io_wr;
    logic [15:0] io_port;
    logic [31:0] io_data;
    int waits = 2, n_cycles, n_bursts, n_special, n_inta, n_locked, n_boff;
    logic wt = 0, backoff = 0;
    `include "p5_pins.svh"
    p5_cpu dut (.*, .hold(1'b0), .ahold(1'b0), .eads_n(1'b1), .inv(1'b0), .a_in(27'b0),
                .intr_vector_valid(1'b0));
    p5_bus_model #(.RAM(16 * 1024 * 1024)) bus (.*, .io_value(32'd0), .io_base(16'd0));
    `include "p5_peek.svh"

    int delay = 0;
    logic [7:0] pend;
    always #5 clk = !clk;

    always @(negedge clk) begin
        #1;
        if (io_wr && io_port == 16'he0) begin intr = 1; inta_vector = io_data[7:0]; end
        if (io_wr && io_port == 16'he2) begin delay = 40; pend = io_data[7:0]; end
        if (delay != 0) begin
            delay--;
            if (delay == 0) begin intr = 1; inta_vector = pend; end
        end
        #1;
        if (intr_ack) begin
            @(posedge clk);
            #1 intr = 0;
        end
    end

    initial begin
        string dir, name;
        integer f, bad, n;
        logic [31:0] at, v, got;
        if (!$value$plusargs("dir=%s", dir)) dir = "work/jobs/arch-0";
        #1;
        $readmemh({dir, "/disk.hex"}, bus.rom);
        if (!$value$plusargs("waits=%d", waits)) waits = 2;
        backoff = $test$plusargs("boff");
        for (int i = 0; i < 65536; i++) bus.ram[983040 + i] = bus.rom[i];
        repeat (3) @(negedge clk);
        rst_n = 1;
        n = 0;
        while (!(halted && !eflags_out[9]) && !unsupported && n < 2000000) begin
            @(negedge clk);
            if ($test$plusargs("trace") && retire) $display("%h op %h next %h eax %h esp %h", pc, op, next_pc,
                {gpr_hi[15:0], gpr[15:0]}, {gpr_hi[79:64], gpr[79:64]});
            n++;
        end
        if (unsupported) $fatal(1, "stopped at PC %h op %h", pc, op);
        if (!halted) $fatal(1, "timeout at PC %h", pc);
        f = $fopen({dir, "/expected.txt"}, "r");
        if (f == 0) $fatal(1, "missing expected.txt");
        bad = 0;
        n = 0;
        while ($fscanf(f, "%h %h %s", at, v, name) == 3) begin
            got = {peek(at + 3), peek(at + 2), peek(at + 1), peek(at)};
            n++;
            if (got != v) begin
                bad++;
                $display("%s: got %h, expected %h", name, got, v);
            end
        end
        if (bad != 0 || n == 0) $fatal(1, "%0d of %0d checks failed", bad, n);
        $display("PASS arch: %0d checks", n);
        $finish;
    end
    /* verilator lint_on UNUSEDSIGNAL */
endmodule
