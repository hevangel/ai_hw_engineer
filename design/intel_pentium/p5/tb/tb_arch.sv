// Runs a self-checking program on p5_core and compares memory with expected
// values derived from the Intel manual (tb/test_core_arch.py). It covers
// architecture where the Unicorn replay oracle is silent or wrong.
//
//   +dir=PATH  holds disk.hex (64 KiB ROM) and expected.txt lines
//              "address value name"
//
// Port E0h: raise INTR with the written vector until it is acknowledged.
// Port E2h: the same, 40 clocks later.
module tb_arch;
    /* verilator lint_off UNUSEDSIGNAL */
    logic clk = 0, rst_n = 0;
    logic intr = 0, intr_ack, halted;
    logic [7:0] intr_vector = 0;
    logic ads_n, cache_n, brdy_n = 1, ken_n = 1;
    logic [31:3] addr;
    logic [7:0] be_n, op;
    logic [63:0] data_in = 0;
    logic io_valid, io_write, io_ready = 0;
    logic [15:0] port;
    logic [31:0] io_out, io_in = 0;
    logic [2:0] io_size;
    logic mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_qword, mem_ready = 0;
    logic mem_walk, mem_split;
    logic [2:0] mem_split_index;
    logic [3:0] mem_split_bytes;
    logic [31:0] mem_addr;
    logic [63:0] mem_out, mem_in = 0;
    logic [15:0] ds, es, ss, ldtr, ldtr_limit, gdtr_limit, idtr_limit, cs, ip, flags;
    logic [31:0] cr0, gdtr_base, idtr_base, ldtr_base, fs_base, gs_base, pc, next_pc, eip_out, eflags_out;
    logic retire, unsupported, code32_out;
    logic [127:0] gpr, gpr_hi;
    p5_core dut (.*);

    logic [7:0] ram [0:1048575];
    logic [7:0] rom [65536];
    logic [1:0] fwait = 0, mwait = 0;
    int delay = 0;
    logic [7:0] pend;
    always #5 clk = !clk;

    always @(negedge clk) begin
        // code reads: one quadword, a few wait states
        if (!ads_n) begin
            for (int i = 0; i < 8; i++)
                data_in[8*i +: 8] = addr[31:20] == 0 ? ram[{addr[19:3], i[2:0]}] : rom[{addr[15:3], i[2:0]}];
            fwait = 2;
            brdy_n = 1;
        end else if (fwait != 0) begin
            fwait--;
            brdy_n = fwait != 0;
        end else brdy_n = 1;
        // data
        mem_ready = 0;
        if (mem_valid) begin
            mwait++;
            if (mwait == 2) begin
                int n;
                n = mem_qword ? 8 : mem_dword ? 4 : mem_word ? 2 : 1;
                mwait = 0;
                mem_ready = 1;
                mem_in = 0;
                for (int b = 0; b < n; b++)
                    if (mem_write) ram[mem_addr[19:0] + 20'(b)] = mem_out[8*b +: 8];
                    else mem_in[8*b +: 8] = ram[mem_addr[19:0] + 20'(b)];
            end
        end else mwait = 0;
        io_ready = io_valid && !io_ready;
        if (io_ready && io_write) begin
            if (port == 16'he0) begin intr = 1; intr_vector = io_out[7:0]; end
            if (port == 16'he2) begin delay = 40; pend = io_out[7:0]; end
        end
        if (delay != 0) begin
            delay--;
            if (delay == 0) begin intr = 1; intr_vector = pend; end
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
        logic [31:0] a, v, got;
        if (!$value$plusargs("dir=%s", dir)) dir = "work/jobs/arch-0";
        for (int i = 0; i < 1048576; i++) ram[i] = 0;
        $readmemh({dir, "/disk.hex"}, rom);
        for (int i = 0; i < 65536; i++) ram[983040 + i] = rom[i];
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
        while ($fscanf(f, "%h %h %s", a, v, name) == 3) begin
            got = {ram[a[19:0] + 3], ram[a[19:0] + 2], ram[a[19:0] + 1], ram[a[19:0]]};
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
