// Directed pin-level test of intel_8008_native. Every state of every machine
// cycle is compared with scripts/gen_native.py (independent expected sequence):
// S2-S0, SYNC (high in phase 0 of each state), whether the CPU drives D0-D7,
// and the driven value. The bench plays memory, an input port and the READY
// and INTERRUPT sources from the generated stimulus: READY wait states of 0 to
// 3 at every machine-cycle boundary and cycle type, READY/INTERRUPT noise in
// every other state and in phase 0 (must be ignored), jams at T1I including
// wake from STOPPED, 3FFFh address wrap, back-to-back cycles. The bench drives
// D0-D7 only in T3 read cycles and asserts the CPU is not driving then.
// Writes are counted: exactly one memory write per PCW cycle regardless of
// wait states. Final memory and OUT events are compared with the model.
module tb_native;
    parameter int PROGS = 32;
    localparam logic [2:0] S_T1 = 3'b010, S_T1I = 3'b110, S_T2 = 3'b100,
                           S_T3 = 3'b001, S_WAIT = 3'b000;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic ready = 1;
    logic interrupt_i = 0;
    logic [7:0] d_i;
    logic [7:0] d_o;
    logic d_oe, sync, retire, halted;
    logic [2:0] s;
    logic [13:0] pc_debug;
    logic [7:0] a_debug;
    logic [3:0] flags_debug;

    intel_8008_native #(.BOOT_STOPPED(1'b1)) dut (.*);

    logic [7:0] mem [0:16383];
    logic [7:0] all_mem [0:PROGS*16384-1];
    logic [7:0] all_final [0:PROGS*16384-1];
    logic [11:0] exp [0:600000];
    logic [3:0] stim [0:600000];
    logic [7:0] jams [0:20000];
    logic [12:0] outs [0:20000];
    logic [31:0] lens [0:PROGS*3-1];

    function automatic logic [7:0] in_port(input logic [4:0] p);
        in_port = {p, 3'b000} ^ 8'h5a ^ {3'b000, p};  // mirrors ref_ring.in_port
    endfunction

    integer sbase = 0, jbase = 0, obase = 0;
    integer total_states = 0, writes = 0, pcw_cycles = 0, waits_seen = 0;
    integer t1i_seen = 0, stopped_seen = 0, outs_seen = 0;
    integer reads_total = 0;
    logic [7:0] lo, hi, junk;
    logic [1:0] cc;
    logic drive;
    logic jam_cycle;
    integer jcur, ocur, n, ph;
    logic [11:0] e;

    initial begin
        $readmemh("design/intel_mcs8/intel_8008/build/native/mem_all.hex", all_mem);
        $readmemh("design/intel_mcs8/intel_8008/build/native/final_all.hex", all_final);
        $readmemh("design/intel_mcs8/intel_8008/build/native/exp.hex", exp);
        $readmemh("design/intel_mcs8/intel_8008/build/native/stim.hex", stim);
        $readmemh("design/intel_mcs8/intel_8008/build/native/jam.hex", jams);
        $readmemh("design/intel_mcs8/intel_8008/build/native/outs.hex", outs);
        $readmemh("design/intel_mcs8/intel_8008/build/native/lens.hex", lens);
        junk = 8'h96;
        for (int k = 0; k < PROGS; k++) begin
            rst_n = 0;
            ready = 1;
            interrupt_i = 0;
            drive = 0;
            jam_cycle = 0;
            for (int i = 0; i < 16384; i++) mem[i] = all_mem[k*16384 + i];
            repeat (2) @(negedge clk);
            rst_n = 1;
            jcur = jbase;
            ocur = obase;
            lo = 0; hi = 0; cc = 0;
            for (n = 0; n < lens[3*k]; n++) begin
                for (ph = 0; ph < 2; ph++) begin
                    e = exp[sbase + n];
                    if (s !== e[11:9] || sync !== (ph == 0) || d_oe !== e[8] ||
                        (e[8] && d_o !== e[7:0]))
                        $fatal(1, "native: program %0d state %0d phase %0d: expected S=%03b oe=%0d D=%02x, got S=%03b SYNC=%0d oe=%0d D=%02x",
                               k, n, ph, e[11:9], e[8], e[7:0], s, sync, d_oe, d_o);
                    // Bus latches, as the SIM8-01 does with 3404 latches.
                    if ((s == S_T1 || s == S_T1I) && d_oe) lo = d_o;
                    if (s == S_T2 && d_oe) begin hi = d_o; cc = d_o[7:6]; end
                    if (s == S_T1I) jam_cycle = 1;
                    if (s == S_T1I && ph == 0) t1i_seen++;
                    if (s == 3'b011 && ph == 0) stopped_seen++;
                    if (s == S_WAIT && ph == 0) waits_seen++;
                    // Bus drive: memory, jam or input port, only in T3 reads.
                    drive = 0;
                    junk = {junk[6:0], junk[7] ^ junk[5] ^ junk[4] ^ junk[3]};
                    d_i = junk;
                    if (s == S_T3 && !d_oe) begin
                        drive = 1;
                        if (d_oe) $fatal(1, "native: bus contention in T3 read");
                        if (cc == 2'b00 || cc == 2'b10) begin
                            if (jam_cycle) d_i = jams[jcur];
                            else d_i = mem[{hi[5:0], lo}];
                            if (ph == 0) reads_total++;
                        end else if (cc == 2'b01 && hi[4:0] < 8) begin
                            d_i = in_port(hi[4:0]);
                        end
                    end
                    if (s == S_T3 && ph == 1) begin
                        if (d_oe) begin
                            mem[{hi[5:0], lo}] = d_o;
                            writes++;
                        end
                        if (cc == 2'b00 && jam_cycle) begin jcur++; jam_cycle = 0; end
                        if (cc == 2'b01 && hi[4:0] >= 8) begin
                            if (outs[ocur] !== {hi[4:0], lo})
                                $fatal(1, "native: program %0d OUT mismatch: expected %04x got %04x", k, outs[ocur], {hi[4:0], lo});
                            ocur++;
                            outs_seen++;
                        end
                    end
                    if (cc == 2'b11 && s == S_T3 && ph == 0) pcw_cycles++;
                    ready = ph ? stim[sbase + n][2] : stim[sbase + n][0];
                    interrupt_i = ph ? stim[sbase + n][3] : stim[sbase + n][1];
                    @(negedge clk);
                end
            end
            if (jcur - jbase != lens[3*k+1]) $fatal(1, "native: program %0d jam count %0d != %0d", k, jcur - jbase, lens[3*k+1]);
            if (ocur - obase != lens[3*k+2]) $fatal(1, "native: program %0d OUT count %0d != %0d", k, ocur - obase, lens[3*k+2]);
            for (int i = 0; i < 16384; i++)
                if (mem[i] !== all_final[k*16384 + i])
                    $fatal(1, "native: program %0d final memory mismatch at %04x", k, i);
            total_states += lens[3*k];
            sbase += lens[3*k];
            jbase += lens[3*k+1];
            obase += lens[3*k+2];
        end
        if (writes != pcw_cycles) $fatal(1, "native: %0d writes for %0d PCW cycles", writes, pcw_cycles);
        $display("PASS: native pin-level, %0d programs, %0d states (x2 phases), %0d memory reads, %0d writes (one per PCW), %0d OUT events, %0d wait states, %0d T1I jams, %0d STOPPED states",
                 PROGS, total_states, reads_total, writes, outs_seen, waits_seen, t1i_seen, stopped_seen);
        $finish;
    end
endmodule
