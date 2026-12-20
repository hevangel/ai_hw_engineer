// Authentic SCELBAL on the native pin-level top. A behavioral memory and input
// port are attached to the multiplexed bus through 3404-style address latches
// (T1 low byte, T2 high byte plus cycle code), READY is held high. After every
// retired instruction PC, A..L, flags and the ring pointer are compared with
// the same SIMH-derived trace used for the functional core, and the final
// memory image must match.
module tb_native_scelbal;
    // 1: take the address and cycle code from a SIM8-01 style address path
    // built from the repository's intel_3205 (state decoder) and intel_3404
    // (6-bit latch) models instead of behavioral latches (issue #318 SIM8-01).
    parameter bit USE_SIM8 = 1'b0;
    localparam logic [2:0] S_T1 = 3'b010, S_T2 = 3'b100, S_T3 = 3'b001;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic ready = 1;
    logic interrupt_i = 0;
    logic [7:0] d_i = 0;
    logic [7:0] d_o;
    logic d_oe, sync, retire, halted;
    logic [2:0] s;
    logic [13:0] pc_debug;
    logic [7:0] a_debug;
    logic [3:0] flags_debug;

    intel_8008_native #(.BOOT_STOPPED(1'b0)) dut (.*);

    logic [7:0] mem [0:16383];
    logic [7:0] final_mem [0:16383];
    logic [76:0] expected [0:199999];
    logic [76:0] actual;
    logic [7:0] lo_b, hi_b, lo, hi;
    logic [7:0] sel_n;
    logic [5:0] lo_a_q, lo_c_q, hi_a_q, hi_c_q;
    generate if (USE_SIM8) begin : g_sim8
        // 3205 decodes S2S1S0 (T1 -> output 2, T2 -> 4, T1I -> 6). The latch
        // write enable is low during T1/T1I (low address) or T2 (high address
        // and the two cycle-control bits), as on the SIM8-01 schematic.
        intel_3205 dec (.a_i(s), .e1_n_i(1'b0), .e2_n_i(1'b0), .e3_i(1'b1), .out_n_o(sel_n));
        logic w_lo_n, w_hi_n;
        assign w_lo_n = sel_n[2] & sel_n[6];
        assign w_hi_n = sel_n[4];
        intel_3404 l_a (.clk(clk), .rst_n(rst_n), .d_i(d_o[5:0]), .w4_n_i(w_lo_n), .w2_n_i(w_lo_n), .q_n_o(lo_a_q));
        intel_3404 l_c (.clk(clk), .rst_n(rst_n), .d_i({d_o[7:6], 4'b0}), .w4_n_i(w_lo_n), .w2_n_i(w_lo_n), .q_n_o(lo_c_q));
        intel_3404 h_a (.clk(clk), .rst_n(rst_n), .d_i(d_o[5:0]), .w4_n_i(w_hi_n), .w2_n_i(w_hi_n), .q_n_o(hi_a_q));
        intel_3404 h_c (.clk(clk), .rst_n(rst_n), .d_i({d_o[7:6], 4'b0}), .w4_n_i(w_hi_n), .w2_n_i(w_hi_n), .q_n_o(hi_c_q));
        assign lo = ~{lo_c_q[5:4], lo_a_q};
        assign hi = ~{hi_c_q[5:4], hi_a_q};
    end else begin : g_beh
        assign sel_n = 8'hff;
        assign lo_a_q = 6'h3f; assign lo_c_q = 6'h3f; assign hi_a_q = 6'h3f;
        assign hi_c_q = 6'h3f;
        assign lo = lo_b;
        assign hi = hi_b;
    end endgenerate
    integer n = 0, reads = 0, writes = 0, inputs = 0, outputs = 0, states = 0;

    assign actual = {pc_debug, dut.core.r[0], dut.core.r[1], dut.core.r[2],
                     dut.core.r[3], dut.core.r[4], dut.core.r[5], dut.core.r[6],
                     flags_debug, dut.core.sp};

    // Bus model: latch address at T1/T2, answer in T3 (inputs read as zero,
    // matching the SIMH-derived trace), write on PCW.
    always @(negedge clk) begin
        states <= states + 1;
        if (s == S_T1 && d_oe) lo_b <= d_o;
        if (s == S_T2 && d_oe) hi_b <= d_o;
        if (s == S_T2 && !d_oe) $fatal(1, "T2 without bus drive");
    end
    always @(*) begin
        d_i = 8'h00;
        if (s == S_T3 && !d_oe && hi[7:6] != 2'b01) d_i = mem[{hi[5:0], lo}];
    end
    always @(posedge clk) begin
        if (s == S_T3 && dut.phase) begin
            if (hi[7:6] == 2'b11) begin mem[{hi[5:0], lo}] <= d_o; writes <= writes + 1; end
            else if (hi[7:6] == 2'b01) begin
                if (hi[4:0] < 8) inputs <= inputs + 1; else outputs <= outputs + 1;
            end else reads <= reads + 1;
        end
    end

    initial begin
        $readmemh("design/intel_mcs8/intel_8008/build/scelbal_mem.hex", mem);
        $readmemh("design/intel_mcs8/intel_8008/build/scelbal_expected.hex", expected);
        $readmemh("design/intel_mcs8/intel_8008/build/scelbal_final_mem.hex", final_mem);
        repeat (2) @(negedge clk);
        rst_n = 1;
        for (n = 0; n < 200000; n = n + 1) begin
            int guard;
            guard = 0;
            do begin
                @(negedge clk);
                guard++;
                if (guard > 100) $fatal(1, "native SCELBAL timeout at instruction %0d PC %04x", n, pc_debug);
            end while (!retire);
            if (actual !== expected[n])
                $fatal(1, "native SCELBAL mismatch at %0d expected %020x got %020x", n, expected[n], actual);
        end
        for (int i = 0; i < 16384; i++)
            if (mem[i] !== final_mem[i]) $fatal(1, "native SCELBAL memory mismatch at %04x", i);
        if (halted) $fatal(1, "native SCELBAL unexpectedly halted");
        $display("PASS: 200000 authentic SCELBAL instructions on the native pin-level top (SIM8_PATH=%0d); %0d clocks, %0d reads, %0d writes, %0d inputs, %0d outputs",
                 USE_SIM8, states, reads, writes, inputs, outputs);
        $finish;
    end
endmodule
