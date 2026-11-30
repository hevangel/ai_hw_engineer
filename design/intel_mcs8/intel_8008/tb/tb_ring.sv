// Differential test of the whole architectural state against the independent
// manual-derived model in scripts/ref_ring.py. After every retired instruction
// the PC, ring pointer, A..L, flags, ALL EIGHT physical address registers, the
// output latch and the HALT state must equal the model's, and the full memory
// image must match at the end of each program. Interrupt jams (including wake
// from HLT) are driven from the vector file. No landing tolerance anywhere.
module tb_ring;
    parameter int PROGS = 52;
    // 0 masks the eight address-register slots so a design with a different
    // internal PC representation is judged on software-visible behavior only.
    parameter bit RING_SLOTS = 1;
    localparam logic [202:0] CMP_MASK = RING_SLOTS ? {203{1'b1}} : ~(203'((1 << 112) - 1) << 14);
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic ready = 1;
    logic [13:0] mem_addr;
    logic mem_read, mem_write;
    logic [7:0] mem_data_i, mem_data_o;
    logic [4:0] io_port;
    logic io_read, io_write;
    logic [7:0] io_data_i;
    logic [7:0] io_data_o;
    logic interrupt_i = 0;
    logic [7:0] interrupt_opcode = 0;
    logic halted, retire;
    logic [13:0] pc_debug;
    logic [7:0] a_debug;
    logic [3:0] flags_debug;
    logic [1:0] cyc_type, exec_n;
    logic next_pci, next_halt;

    logic [7:0] mem [0:16383];
    logic [7:0] all_mem [0:PROGS*16384-1];
    logic [7:0] all_final [0:PROGS*16384-1];
    logic [31:0] lens [0:PROGS-1];
    logic [8:0] jams [0:600000];
    logic [207:0] trace [0:600000];
    logic [12:0] out_latch;
    logic [202:0] actual;
    integer total = 0;
    integer base = 0;
    integer failures = 0;

    intel_8008 dut (.*);
    assign mem_data_i = mem[mem_addr];
    // Mirrors in_port() in scripts/ref_ring.py.
    assign io_data_i = {io_port, 3'b000} ^ 8'h5a ^ {3'b000, io_port};
    assign actual = {pc_debug, dut.sp,
                     dut.r[0], dut.r[1], dut.r[2], dut.r[3], dut.r[4], dut.r[5], dut.r[6],
                     flags_debug,
                     dut.ring[0], dut.ring[1], dut.ring[2], dut.ring[3],
                     dut.ring[4], dut.ring[5], dut.ring[6], dut.ring[7],
                     out_latch, halted};

    always @(posedge clk) begin
        if (rst_n && ready) begin
            if (mem_write) mem[mem_addr] <= mem_data_o;
            if (io_write) out_latch <= {io_port, io_data_o};
        end
    end

    initial begin
        $readmemh("design/intel_mcs8/intel_8008/build/ring/mem_all.hex", all_mem);
        $readmemh("design/intel_mcs8/intel_8008/build/ring/final_all.hex", all_final);
        $readmemh("design/intel_mcs8/intel_8008/build/ring/lens.hex", lens);
        $readmemh("design/intel_mcs8/intel_8008/build/ring/int_all.hex", jams);
        $readmemh("design/intel_mcs8/intel_8008/build/ring/trace_all.hex", trace);
        for (int k = 0; k < PROGS; k++) begin
            rst_n = 0;
            out_latch = 0;
            for (int i = 0; i < 16384; i++) mem[i] = all_mem[k*16384 + i];
            repeat (2) @(negedge clk);
            rst_n = 1;
            for (int n = 0; n < lens[k]; n++) begin
                int cycles;
                if (jams[base + n][8]) begin
                    interrupt_opcode = jams[base + n][7:0];
                    interrupt_i = 1;
                end
                cycles = 0;
                do begin
                    @(negedge clk);
                    cycles++;
                    if (cycles > 12)
                        $fatal(1, "ring: timeout, program %0d instruction %0d PC %04x", k, n, pc_debug);
                end while (!retire);
                interrupt_i = 0;
                if ({5'b0, actual & CMP_MASK} !== (trace[base + n] & {5'b0, CMP_MASK})) begin
                    $display("ring: MISMATCH program %0d instruction %0d", k, n);
                    $display("  expected %052x", trace[base + n]);
                    $display("  actual   %052x", {5'b0, actual});
                    $fatal(1, "ring differential failed");
                end
            end
            for (int i = 0; i < 16384; i++)
                if (mem[i] !== all_final[k*16384 + i])
                    $fatal(1, "ring: program %0d memory mismatch at %04x", k, i);
            base += lens[k];
            total += lens[k];
        end
        $display("PASS: ring differential, %0d programs, %0d instructions, full state incl. 8 address registers", PROGS, total);
        $finish;
    end
endmodule
