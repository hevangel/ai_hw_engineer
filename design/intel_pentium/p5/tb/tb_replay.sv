// Generic archive replay for p5_core. Compares every retirement with a
// Unicorn reference archive (tb/oracle.py --record-reference or the default
// disk fixture): PC, next PC, first opcode byte, ordered memory transfers,
// I/O events, CS:EIP, general registers, segment selectors and FLAGS under
// the reference's defined-flag mask. Port input values come from the
// reference trace; INS data comes from the matching reference memory write,
// so no device model is needed. With an archive recorded with --timer,
// disk.irq lists the rows that start with IRQ0 delivery and the vector; the
// bench raises INTR at that instruction boundary. Otherwise HLT is followed
// by INTR with vector 08h, as the oracle does.
//
//   +dir=PATH     directory holding disk.trace, disk.mem, disk.hex, vga.hex
//   +limit=N      stop comparing after N retirements (default: all)
//   +progress=N   print a line every N retirements
//   +frames=PATH  write VGA frames as PATH_NNNN.ppm when the CRTC start
//                 address changes (page flip) and at the end
//   +text         print the 80x25 text screen at the end
//
// The VGA capture only observes core outputs; it does not change data read
// by the core, which sees flat RAM exactly as the reference does. It models
// the sequencer map mask and memory mode, the DAC and the CRTC start address
// for chained mode 13h and unchained 256-colour pages.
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
    logic mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_qword, mem_ready = 0;
    logic mem_walk, mem_split;
    logic [2:0] mem_split_index;
    logic [3:0] mem_split_bytes;
    logic [63:0] split_value;
    logic [31:0] mem_addr;
    logic [63:0] mem_out, mem_in = 0;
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

    // ---------------- VGA observer ----------------
    /* verilator lint_off WIDTHEXPAND */
    /* verilator lint_off WIDTHTRUNC */
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0] planes [4][65536];
    logic [7:0] dac [768];
    logic [7:0] seq_index, crtc_index, seq_map, seq_mode, dac_write;
    logic [1:0] dac_phase;
    logic [15:0] crtc_start;
    string frame_path;
    int frame_count = 0, frame_limit = 400;
    bit frames_on = 0;
    initial begin
        seq_map = 8'hf; seq_mode = 8'h0e; crtc_start = 0; dac_write = 0; dac_phase = 0;
        for (int i = 0; i < 768; i++) dac[i] = 0;
        for (int p = 0; p < 4; p++) for (int i = 0; i < 65536; i++) planes[p][i] = 0;
    end
    task automatic dump_frame;
        integer f;
        string name;
        if (!frames_on || frame_count >= frame_limit) return;
        name = $sformatf("%s_%04d.ppm", frame_path, frame_count);
        f = $fopen(name, "wb");
        $fwrite(f, "P6\n320 200\n255\n");
        for (int y = 0; y < 200; y++)
            for (int x = 0; x < 320; x++) begin
                logic [7:0] c;
                if (seq_mode[3]) c = planes[x & 3][16'(crtc_start * 4 + y * 320 + x) >> 2];
                else c = planes[x & 3][16'(crtc_start + y * 80 + (x >> 2))];
                $fwrite(f, "%c%c%c", {dac[c*3][5:0], 2'b0}, {dac[c*3+1][5:0], 2'b0}, {dac[c*3+2][5:0], 2'b0});
            end
        $fclose(f);
        frame_count++;
    endtask
    task automatic vga_byte_out(input logic [15:0] p, input logic [7:0] v);
        case (p)
            16'h3c4: seq_index = v;
            16'h3c5: begin if (seq_index == 2) seq_map = v; else if (seq_index == 4) seq_mode = v; end
            16'h3c8: begin dac_write = v; dac_phase = 0; end
            16'h3c9: begin
                dac[dac_write * 3 + dac_phase] = v;
                if (dac_phase == 2) begin dac_phase = 0; dac_write++; end
                else dac_phase++;
            end
            16'h3d4: crtc_index = v;
            16'h3d5: begin
                logic [15:0] old;
                old = crtc_start;
                if (crtc_index == 8'h0c) crtc_start[15:8] = v;
                else if (crtc_index == 8'h0d) crtc_start[7:0] = v;
                if (crtc_index == 8'h0c && old != crtc_start) dump_frame();
            end
            default: ;
        endcase
    endtask
    task automatic vga_out(input logic [15:0] p, input logic [31:0] v, input logic [2:0] sz);
        for (int i = 0; i < sz; i++) vga_byte_out(p + 16'(i), v[8*i +: 8]);
    endtask
    task automatic vga_write(input logic [31:0] a, input logic [63:0] v, input int bytes);
        for (int i = 0; i < bytes; i++) begin
            logic [31:0] b;
            b = a + i;
            if (b >= 32'ha0000 && b < 32'hb0000) begin
                if (seq_mode[3]) planes[b[1:0]][16'(b - 32'ha0000) >> 2] = v[8*i +: 8];
                else for (int pl = 0; pl < 4; pl++)
                    if (seq_map[pl]) planes[pl][16'(b - 32'ha0000)] = v[8*i +: 8];
            end
        end
    endtask
    task automatic print_text;
        for (int r = 0; r < 25; r++) begin
            string line;
            line = "";
            for (int c = 0; c < 80; c++) begin
                logic [7:0] ch;
                ch = ram[32'hb8000 + r * 160 + c * 2];
                line = {line, string'((ch >= 32 && ch < 127) ? ch : 8'h20)};
            end
            $display("|%s|", line);
        end
    endtask
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_on WIDTHTRUNC */
    /* verilator lint_on WIDTHEXPAND */

    task automatic read_fpu_row(input integer f, output integer row, output logic [31:0] cw, sw, tag,
                                output logic [79:0] regs [8]);
        if ($fscanf(f, "%h %h %h %h", row, cw, sw, tag) != 4) row = -1;
        else for (int i = 0; i < 8; i++) if ($fscanf(f, "%h", regs[i]) != 1) $fatal(1, "short disk.fpu row");
    endtask

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    /* verilator lint_off UNUSEDSIGNAL */
    initial begin
        string dir;
        integer fd, mfd, count, limit, progress, n, cycles, waits, stalled, transactions;
        logic [31:0] stop, expected_pc, expected_next, expected_ip, expected_flags, out_value, expected_count;
        logic [31:0] owner, write_mem, location, size;
        logic [63:0] value, p_value;
        logic [15:0] expected_cs, expected_ds, expected_es, expected_ss, mask, out_port;
        logic [127:0] expected_gpr, expected_high;
        logic [7:0] opcode, stop_op;
        logic [3:0] event_type;
        logic [2:0] expected_size;
        logic peeked, have_row;
        logic [31:0] p_owner, p_write, p_location, p_size;
        integer ffd, fpu_row, fpu_checks;
        logic [31:0] e_fcw, e_fsw, e_ftag;
        logic [79:0] e_st [8];
        integer ifd, irq_row, irq_count;
        logic [31:0] irq_vector;
        logic after_halt;
        if (!$value$plusargs("dir=%s", dir)) dir = "work";
        if (!$value$plusargs("limit=%d", limit)) limit = -1;
        if (!$value$plusargs("progress=%d", progress)) progress = 0;
        if ($value$plusargs("frames=%s", frame_path)) frames_on = 1;
        if (!$value$plusargs("frame_limit=%d", frame_limit)) frame_limit = 400;
        for (int i = 0; i < RAM; i++) ram[i] = 0;
        $readmemh({dir, "/disk.hex"}, rom);
        for (int i = 0; i < 65536; i++) ram[983040 + i] = rom[i];
        $readmemh({dir, "/vga.hex"}, ram, 786432, 819199);
        fd = $fopen({dir, "/disk.trace"}, "r");
        if (fd == 0 || $fscanf(fd, "%d %h %h", count, stop, stop_op) != 3) $fatal(1, "missing trace in %s", dir);
        mfd = $fopen({dir, "/disk.mem"}, "r");
        if (mfd == 0) $fatal(1, "missing memory log");
        if (limit >= 0 && limit < count) count = limit;
        ifd = $fopen({dir, "/disk.irq"}, "r");
        irq_row = -1;
        irq_count = 0;
        if (ifd != 0 && $fscanf(ifd, "%h %h", irq_row, irq_vector) != 2) irq_row = -1;
        // x87 state after selected rows (tb/oracle.py side file disk.fpu):
        // row FCW FSW tag-word, then physical registers R0..R7.
        ffd = $fopen({dir, "/disk.fpu"}, "r");
        fpu_row = -1;
        fpu_checks = 0;
        if (ffd != 0) read_fpu_row(ffd, fpu_row, e_fcw, e_fsw, e_ftag, e_st);
        after_halt = 0;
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
            if (n == irq_row) begin
                // Deliver IRQ0 at this boundary (after HLT the core is halted).
                intr_vector = irq_vector[7:0];
                intr = 1;
                #1;
                if (!intr_ack) $fatal(1, "step %0d: interrupt not acknowledged", n);
                tick();
                intr = 0;
                #1;
                irq_count++;
                if ($fscanf(ifd, "%h %h", irq_row, irq_vector) != 2) irq_row = -1;
            end else if (after_halt) $fatal(1, "step %0d: HLT without a recorded interrupt", n);
            after_halt = 0;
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
                if (mem_valid && mem_walk) begin
                    // Page-walk cycle: served from the bench image, not compared
                    // (tb/README_paging_reference.md).
                    waits++;
                    if (waits == 3) begin
                        mem_ready = 1;
                        if (mem_write)
                            for (int b = 0; b < 4; b++) ram[mem_addr[23:0] + 24'(b)] = mem_out[8*b +: 8];
                        else mem_in = {32'b0, ram[mem_addr[23:0] + 3], ram[mem_addr[23:0] + 2],
                                       ram[mem_addr[23:0] + 1], ram[mem_addr[23:0]]};
                        waits = 0;
                    end
                end else if (mem_valid) begin
                    logic [3:0] bytes;
                    bytes = mem_split ? mem_split_bytes : mem_qword ? 4'd8 : mem_dword ? 4'd4 : mem_word ? 4'd2 : 4'd1;
                    if (!have_row && !unsupported) begin
                        // Past the archive end the next instruction has started its transfers.
                        $display("PASS replay: %0d retirements, %0d transfers; next PC %h op %h executes",
                                 count, transactions, pc, op);
                        if (ffd != 0) $display("x87 state checks: %0d", fpu_checks);
                        $finish;
                    end
                    if (waits == 0 && (!mem_split || mem_split_index == 0)) begin
                        if (peeked) begin
                            {owner, write_mem, location, size, value} = {p_owner, p_write, p_location, p_size, p_value};
                            peeked = 0;
                        end else if ($fscanf(mfd, "%h %h %h %h %h", owner, write_mem, location, size, value) != 5)
                            $fatal(1, "step %0d extra data request at %h PC %h", n, mem_addr, pc);
                        if (owner != n || mem_write != write_mem[0] || location != mem_addr || size != {28'b0, bytes} ||
                            (write_mem[0] && !mem_split && value != mem_out))
                            $fatal(1, "step %0d PC %h op %h: got %s %0d bytes at %h data %h, expected owner %0d %s %0d bytes at %h data %h",
                                   n, pc, op, mem_write ? "write" : "read", bytes,
                                   mem_addr, mem_out, owner, write_mem[0] ? "write" : "read", size, location, value);
                        split_value = 0;
                    end
                    if (waits == 0 && mem_split && mem_write && mem_out[7:0] != value[8*mem_split_index +: 8])
                        $fatal(1, "step %0d split write byte %0d at %h: %h, expected %h", n, mem_split_index,
                               mem_addr, mem_out[7:0], value[8*mem_split_index +: 8]);
                    waits++;
                    if (waits == 3) begin
                        mem_ready = 1;
                        if (mem_write) begin
                            if (mem_addr >= 32'h9fffd && mem_addr < 32'hb0000)
                                vga_write(mem_addr, mem_out, mem_split ? 1 : int'(bytes));
                            for (int b = 0; b < (mem_split ? 1 : int'(bytes)); b++)
                                ram[mem_addr[23:0] + 24'(b)] = mem_out[8*b +: 8];
                        end else if (mem_split) begin
                            mem_in = {56'b0, ram[mem_addr[23:0]]};
                            split_value[8*mem_split_index +: 8] = ram[mem_addr[23:0]];
                            if ({1'b0, mem_split_index} + 4'd1 == mem_split_bytes && split_value != value)
                                $fatal(1, "step %0d split read %h, reference %h", n, split_value, value);
                        end else begin
                            mem_in = 0;
                            for (int b = 0; b < int'(bytes); b++) mem_in[8*b +: 8] = ram[mem_addr[23:0] + 24'(b)];
                            if (mem_in != value) $fatal(1, "step %0d read mismatch at %h: RAM %h reference %h",
                                                        n, mem_addr, mem_in, value);
                        end
                        if (!mem_split || {1'b0, mem_split_index} + 4'd1 == mem_split_bytes) transactions++;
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
                            io_in = p_value[31:0];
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
            if (io_valid && io_write && (port[15:4] == 12'h3c || port[15:4] == 12'h3d))
                vga_out(port, io_out, io_size);
            tick();
            mem_ready = 0;
            io_ready = 0;
            stalled = 0;
            // A HLT that faults (CPL > 0) lands in the handler instead.
            if (opcode == 8'hf4 && expected_next == expected_pc + 1) begin
                repeat (4) begin
                    if (!halted || retire || mem_valid || io_valid || intr_ack) $fatal(1, "HLT did not quiesce");
                    tick();
                end
            end
            if (opcode == 8'hf4 && expected_next == expected_pc + 1 && ifd != 0) after_halt = 1;
            else if (opcode == 8'hf4 && expected_next == expected_pc + 1) begin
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
            if (n == fpu_row) begin
                logic bad;
                bad = dut.fpu_fcw != e_fcw[15:0] || dut.fpu_fsw != e_fsw[15:0] || dut.fpu.tagword != e_ftag[15:0];
                for (int i = 0; i < 8; i++) if (dut.fpu_st[i] != e_st[i]) bad = 1;
                if (bad) begin
                    $display("step %0d PC %h op %h: x87 FCW %h FSW %h tags %h, expected %h %h %h", n, expected_pc, opcode,
                             dut.fpu_fcw, dut.fpu_fsw, dut.fpu.tagword, e_fcw[15:0], e_fsw[15:0], e_ftag[15:0]);
                    for (int i = 0; i < 8; i++) $display("   R%0d %h expected %h%s", i, dut.fpu_st[i], e_st[i],
                                                         dut.fpu_st[i] != e_st[i] ? "  <--" : "");
                    $fatal(1, "x87 state mismatch");
                end
                fpu_checks++;
                read_fpu_row(ffd, fpu_row, e_fcw, e_fsw, e_ftag, e_st);
            end
            if (progress > 0 && (n + 1) % progress == 0)
                $display("progress %0d retirements, %0d transfers, PC %h", n + 1, transactions, expected_pc);
        end
        dump_frame();
        if ($test$plusargs("text")) print_text();
        if (frames_on) $display("VGA frames written: %0d", frame_count);
        if (ffd != 0) $display("x87 state checks: %0d", fpu_checks);
        if (count == limit) begin
            $display("PASS replay: %0d retirements, %0d transfers, %0d timer interrupts (limit)",
                     count, transactions, irq_count);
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
