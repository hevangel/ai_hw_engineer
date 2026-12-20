// Generic archive replay for p5_core. Compares every retirement with a
// Unicorn reference archive (tb/oracle.py --record-reference or the default
// disk fixture): PC, next PC, first opcode byte, ordered memory transfers,
// I/O events, CS:EIP, general registers, segment selectors and FLAGS under
// the reference's defined-flag mask. Port input values come from the
// reference trace; INS data comes from the matching reference memory write,
// so no device model is needed. After HLT the bench raises INTR with vector
// 08h, as the oracle does.
//
//   +dir=PATH     directory holding disk.trace, disk.mem, disk.hex, vga.hex
//   +limit=N      stop comparing after N retirements (default: all)
//   +progress=N   print a line every N retirements
module tb_replay;
    /* verilator lint_off UNUSEDSIGNAL */
    logic intr = 0, intr_ack, halted;
    logic [7:0] intr_vector = 0;
    logic clk = 0, rst_n = 0;
    logic ads_n, cache_n, brdy_n = 1, ken_n = 1;
    logic [31:3] addr;
    logic [15:0] port;
    logic [7:0] be_n, op;
    logic [31:0] io_out, io_in = 0;
    logic [2:0] io_size;
    logic [63:0] data_in;
    logic io_valid, io_write, io_ready = 0, retire, unsupported;
    logic [31:0] pc, next_pc, eip_out, eflags_out;
    logic [15:0] cs, ip, flags;
    logic [127:0] gpr, gpr_hi;
    logic mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_ready = 0;
    logic [31:0] mem_addr, mem_out, mem_in = 0;
    logic [15:0] ds, es, ss;
    logic [31:0] cr0, gdtr_base, idtr_base, ldtr_base, fs_base, gs_base;
    logic [15:0] ldtr, ldtr_limit, gdtr_limit, idtr_limit;
    logic code32_out;
    /* verilator lint_on UNUSEDSIGNAL */
    localparam int RAM = 16 * 1024 * 1024;
    logic [7:0] ram [0:RAM-1];
    logic [7:0] rom [65536];

    /* verilator lint_off UNUSEDSIGNAL */
    p5_core dut (.*);
    /* verilator lint_on UNUSEDSIGNAL */

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    /* verilator lint_off UNUSEDSIGNAL */
    initial begin
        string dir;
        integer fd, mfd, count, limit, progress, n, cycles, waits, stalled, transactions;
        logic [31:0] stop, expected_pc, expected_next, expected_ip, expected_flags, out_value, expected_count;
        logic [31:0] owner, write_mem, location, size, value;
        logic [15:0] expected_cs, expected_ds, expected_es, expected_ss, mask, out_port;
        logic [127:0] expected_gpr, expected_high;
        logic [7:0] opcode, stop_op;
        logic [3:0] event_type;
        logic [2:0] expected_size;
        logic peeked, have_row;
        logic [31:0] p_owner, p_write, p_location, p_size, p_value;
        if (!$value$plusargs("dir=%s", dir)) dir = "work";
        if (!$value$plusargs("limit=%d", limit)) limit = -1;
        if (!$value$plusargs("progress=%d", progress)) progress = 0;
        for (int i = 0; i < RAM; i++) ram[i] = 0;
        $readmemh({dir, "/disk.hex"}, rom);
        for (int i = 0; i < 65536; i++) ram[983040 + i] = rom[i];
        $readmemh({dir, "/vga.hex"}, ram, 786432, 819199);
        fd = $fopen({dir, "/disk.trace"}, "r");
        if (fd == 0 || $fscanf(fd, "%d %h %h", count, stop, stop_op) != 3) $fatal(1, "missing trace in %s", dir);
        mfd = $fopen({dir, "/disk.mem"}, "r");
        if (mfd == 0) $fatal(1, "missing memory log");
        if (limit >= 0 && limit < count) count = limit;
        tick();
        rst_n = 1;
        cycles = 0;
        waits = 0;
        stalled = 0;
        transactions = 0;
        peeked = 0;
        for (n = 0; n <= count; n++) begin
            have_row = n < count;
            if (have_row && $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h", expected_pc, opcode,
                expected_next, expected_cs, expected_ip, expected_gpr, expected_flags, event_type, out_port,
                out_value, expected_ds, expected_es, expected_ss, expected_count, expected_high, mask,
                expected_size) != 17) $fatal(1, "short trace at row %0d", n);
            while (!retire && !unsupported) begin
                cycles++;
                if (cycles > 2000000000) $fatal(1, "timeout at step %0d", n);
                if (!ads_n) begin
                    for (int i = 0; i < 8; i++)
                        data_in[8*i +: 8] = addr[31:16] == 16'hffff ? rom[{addr[15:3], i[2:0]}] :
                                            addr[31:24] == 0 ? ram[{addr[23:3], i[2:0]}] : 8'hff;
                    if (addr[31:24] != 0 && addr[31:16] != 16'hffff)
                        $fatal(1, "step %0d fetch outside RAM at %h", n, {addr, 3'b0});
                end
                brdy_n = cycles % 3 == 0;
                if (mem_valid) begin
                    if (waits == 0) begin
                        if (peeked) begin
                            {owner, write_mem, location, size, value} = {p_owner, p_write, p_location, p_size, p_value};
                            peeked = 0;
                        end else if ($fscanf(mfd, "%h %h %h %h %h", owner, write_mem, location, size, value) != 5)
                            $fatal(1, "step %0d extra data request at %h PC %h", n, mem_addr, pc);
                        if (owner != n || mem_write != write_mem[0] || location != mem_addr ||
                            size != (mem_dword ? 4 : mem_word ? 2 : 1) ||
                            (write_mem[0] && value != mem_out))
                            $fatal(1, "step %0d PC %h op %h: got %s %0d bytes at %h data %h, expected owner %0d %s %0d bytes at %h data %h",
                                   n, pc, op, mem_write ? "write" : "read", mem_dword ? 4 : mem_word ? 2 : 1,
                                   mem_addr, mem_out, owner, write_mem[0] ? "write" : "read", size, location, value);
                    end
                    waits++;
                    if (waits == 3) begin
                        mem_ready = 1;
                        if (mem_write) begin
                            ram[mem_addr[23:0]] = mem_out[7:0];
                            if (mem_word) ram[mem_addr[23:0] + 1] = mem_out[15:8];
                            if (mem_dword) begin
                                ram[mem_addr[23:0] + 2] = mem_out[23:16];
                                ram[mem_addr[23:0] + 3] = mem_out[31:24];
                            end
                        end else begin
                            mem_in = {mem_dword ? ram[mem_addr[23:0] + 3] : 8'b0,
                                      mem_dword ? ram[mem_addr[23:0] + 2] : 8'b0,
                                      mem_word ? ram[mem_addr[23:0] + 1] : 8'b0, ram[mem_addr[23:0]]};
                            if (mem_in != value) $fatal(1, "step %0d read mismatch at %h: RAM %h reference %h",
                                                        n, mem_addr, mem_in, value);
                        end
                        transactions++;
                        waits = 0;
                    end
                end
                if (io_valid) begin
                    if (!io_write) begin
                        if (event_type != 0) io_in = out_value;
                        else begin
                            // INS: the value is the next reference memory write.
                            if (!peeked) begin
                                if ($fscanf(mfd, "%h %h %h %h %h", p_owner, p_write, p_location, p_size, p_value) != 5)
                                    $fatal(1, "step %0d INS without a reference write", n);
                                peeked = 1;
                            end
                            io_in = p_value;
                        end
                    end
                    stalled++;
                    if (stalled == 3) io_ready = 1;
                end
                #1;
                if (!retire) begin
                    if (io_valid && io_ready) stalled = 0;
                    tick();
                    io_ready = 0;
                    mem_ready = 0;
                    #1;
                end
            end
            if (!have_row) break;
            if (unsupported || pc != expected_pc || next_pc != expected_next || op != opcode)
                $fatal(1, "step %0d expected PC %h op %h next %h, got PC %h op %h next %h retire=%b unsupported=%b",
                       n, expected_pc, opcode, expected_next, pc, op, next_pc, retire, unsupported);
            if (io_valid != (event_type != 0) ||
                (io_valid && (io_write != (event_type == 2) || port != out_port || io_size != expected_size ||
                 (io_write && io_out != out_value))))
                $fatal(1, "step %0d I/O mismatch at %h: port %h write %b size %0d value %h, expected type %0d port %h size %0d value %h",
                       n, pc, port, io_write, io_size, io_write ? io_out : io_in, event_type, out_port, expected_size, out_value);
            tick();
            mem_ready = 0;
            io_ready = 0;
            stalled = 0;
            if (opcode == 8'hf4) begin
                repeat (4) begin
                    if (!halted || retire || mem_valid || io_valid || intr_ack) $fatal(1, "HLT did not quiesce");
                    tick();
                end
                intr_vector = 8'h08;
                intr = 1;
                #1;
                if (!intr_ack) $fatal(1, "step %0d: no interrupt acknowledgment", n);
                tick();
                intr = 0;
                #1;
            end
            if (ds != expected_ds || es != expected_es || ss != expected_ss || transactions != expected_count)
                $fatal(1, "step %0d PC %h: DS/ES/SS %h/%h/%h transfers %0d, expected %h/%h/%h %0d", n, expected_pc,
                       ds, es, ss, transactions, expected_ds, expected_es, expected_ss, expected_count);
            if (cs != expected_cs || (code32_out ? eip_out : {16'b0, ip}) != expected_ip || gpr != expected_gpr ||
                gpr_hi != expected_high || ((flags ^ expected_flags[15:0]) & mask) != 0)
                $fatal(1, "step %0d PC %h op %h: CS:EIP %h:%h EFLAGS %h GPR %h:%h, expected %h:%h %h %h:%h mask %h",
                       n, expected_pc, opcode, cs, eip_out, eflags_out, gpr_hi, gpr, expected_cs, expected_ip,
                       expected_flags, expected_high, expected_gpr, mask);
            if (progress > 0 && (n + 1) % progress == 0)
                $display("progress %0d retirements, %0d transfers, PC %h", n + 1, transactions, expected_pc);
        end
        if (count == limit) begin
            $display("PASS replay: %0d retirements, %0d transfers (limit)", count, transactions);
        end else begin
            if (!unsupported) begin
                // The archive ended by budget; the next instruction should still decode.
                $display("PASS replay: %0d retirements, %0d transfers; next PC %h op %h executes",
                         count, transactions, stop, stop_op);
            end else if (pc != stop || op != stop_op)
                $fatal(1, "stop at PC %h op %h, expected %h op %h", pc, op, stop, stop_op);
            else $display("PASS replay: %0d retirements, %0d transfers, stopped at %h opcode %h",
                          count, transactions, stop, stop_op);
        end
        $finish;
    end
    /* verilator lint_on UNUSEDSIGNAL */
endmodule
