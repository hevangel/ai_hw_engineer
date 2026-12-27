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
//   +frame_every=N  also write a frame every N retirements
//   +blank        start from a blank display, so that frames show only what the
//                 core wrote (archives that start at a checkpoint)
//   +text         print the 80x25 text screen at the end
//   +cache        ignore CR0.CD, for programs that never enable the caches
//   +waits=N      up to N wait states per bus transfer (default 2)
//   +wt           write-through (WB/WT# low) in one of eight pages
//   +boff         BOFF# at random; +single issues no pairs
//
// An archive recorded from a checkpoint (--resume-state) also has disk.start
// and disk.ram; the core then starts from that state (p5_start.svh).
//
// The processor runs behind its bus pins (p5_bus_model). Data transfers are
// compared where they leave the pipes or the sequencer, before the data
// cache. At the end, memory seen through the data cache must equal the
// image built from the reference's writes.
//
// The VGA capture only observes core outputs; it does not change data read
// by the core, which sees flat RAM exactly as the reference does. It models
// the sequencer map mask and memory mode, the DAC and the CRTC start address
// for chained mode 13h and unchained 256-colour pages.
module tb_replay;
    /* verilator lint_off UNUSEDSIGNAL */
    logic clk = 0, rst_n = 0;
    logic intr = 0, intr_ack, halted;
    logic [7:0] intr_vector = 0;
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
    logic [31:0] io_data, io_value = 0;
    int waits = 2, n_cycles, n_bursts, n_special, n_inta, n_locked, n_boff;
    logic wt = 0, backoff = 0;
    /* verilator lint_on UNUSEDSIGNAL */
    localparam int RAM = 16 * 1024 * 1024;
    logic [7:0] ram [0:RAM-1];           // reference image, not read by the core

    `include "p5_pins.svh"
    p5_cpu #(.TSC_RETIRE(1), .FP_REF(1)) dut (.*,
                                  .intr_vector_valid(1'b1));
    p5_bus_model #(.RAM(RAM)) bus (.*, .boff_max(snoop_on ? 8 : 1), .io_base(dut.port), .inta_vector(8'h00));
    `include "p5_peek.svh"
    `include "p5_snooper.svh"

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

    `include "p5_start.svh"

    task automatic read_fpu_row(input integer f, output integer row, output logic [31:0] cw, sw, tag,
                                output logic [7:0][79:0] regs);
        if ($fscanf(f, "%h %h %h %h", row, cw, sw, tag) != 4) row = -1;
        else for (int i = 0; i < 8; i++) begin
            logic [79:0] v;
            if ($fscanf(f, "%h", v) != 1) $fatal(1, "short disk.fpu row");
            regs[i] = v;
        end
    endtask

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
        #1;
    endtask

    // x87 state of the last x87 row that retired, not compared yet
    integer ffd = 0, fpu_row = -1, fpu_checks = 0, fpu_merged = 0, fpu_piped = 0, fpu_pairs = 0, w_row;
    logic [31:0] e_fcw, e_fsw, e_ftag, w_fcw, w_fsw, w_ftag;
    logic [7:0][79:0] e_st, w_st;
    logic w_valid = 0;
    task automatic take_fpu_row;
        if (w_valid) fpu_merged++;
        w_valid = 1;
        w_row = fpu_row; w_fcw = e_fcw; w_fsw = e_fsw; w_ftag = e_ftag; w_st = e_st;
        read_fpu_row(ffd, fpu_row, e_fcw, e_fsw, e_ftag, e_st);
    endtask
    task automatic check_fpu;
        if (w_valid) begin
            if (dut.core.fpu_fcw != w_fcw[15:0] || dut.core.fpu_fsw != w_fsw[15:0] ||
                dut.core.fpu.tagword != w_ftag[15:0] || dut.core.fpu_st != w_st) begin
                $display("step %0d, checked at PC %h: x87 FCW %h FSW %h tags %h, expected %h %h %h", w_row, pc,
                         dut.core.fpu_fcw, dut.core.fpu_fsw, dut.core.fpu.tagword, w_fcw[15:0], w_fsw[15:0], w_ftag[15:0]);
                for (int i = 0; i < 8; i++) $display("   R%0d %h expected %h%s", i, dut.core.fpu_st[i], w_st[i],
                                                     dut.core.fpu_st[i] != w_st[i] ? "  <--" : "");
                $fatal(1, "x87 state mismatch");
            end
            fpu_checks++;
            w_valid = 0;
        end
    endtask

    // One reference row
    typedef struct {
        logic [31:0] pc, next, ip, flags, value, count;
        logic [15:0] cs, ds, es, ss, mask, port;
        logic [127:0] gpr, high;
        logic [7:0] op;
        logic [3:0] kind;
        logic [2:0] size;
    } row_t;
    integer fd, mfd, transactions = 0;
    task automatic read_row(input integer n, output row_t r);
        if ($fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h", r.pc, r.op, r.next, r.cs, r.ip,
                    r.gpr, r.flags, r.kind, r.port, r.value, r.ds, r.es, r.ss, r.count, r.high, r.mask, r.size) != 17)
            $fatal(1, "short trace at row %0d", n);
    endtask

    // Reference transfers, one ahead for INS
    logic peeked = 0;
    logic [31:0] m_owner, m_wr, m_at, m_size;
    logic [63:0] m_val;
    task automatic next_transfer(input integer n);
        if (!peeked && $fscanf(mfd, "%h %h %h %h %h", m_owner, m_wr, m_at, m_size, m_val) != 5)
            $fatal(1, "step %0d: transfer past the reference log, PC %h", n, pc);
        peeked = 1;
    endtask
    task automatic transfer(input integer n, input logic wr, input logic [31:0] at_i, input logic [3:0] bytes_i,
                            input logic [63:0] v_i);
        logic [31:0] at; logic [3:0] bytes; logic [63:0] v;
        logic [63:0] m;
        at = at_i; bytes = bytes_i; v = v_i;
        // Locked access-byte update: the re-read is not in the log; the log may hold a 4-byte write.
        if (dut.core.m_desc && !wr) return;
        if (dut.core.m_desc) begin
            next_transfer(n);
            if (m_size == 4 && m_at + 1 == at) begin v = {32'b0, ram[at[23:0]+2], ram[at[23:0]+1], v_i[7:0], ram[at[23:0]-1]}; at = m_at; bytes = 4; end
        end
        m = bytes == 8 ? '1 : (64'd1 << {bytes, 3'b000}) - 64'd1;
        next_transfer(n);
        peeked = 0;
        if (m_owner != n || wr != m_wr[0] || m_at != at || m_size != {28'b0, bytes} || m_val != (v & m))
            $fatal(1, "step %0d PC %h op %h: got %s %0d bytes at %h data %h, expected owner %0d %s %0d bytes at %h data %h",
                   n, pc, op, wr ? "write" : "read", bytes, at, v & m, m_owner, m_wr[0] ? "write" : "read", m_size,
                   m_at, m_val);
        if (wr) begin
            if (at >= 32'h9fff9 && at < 32'hb0000) vga_write(at, v, int'(bytes));
            for (int b = 0; b < int'(bytes); b++) ram[at[23:0] + 24'(b)] = v[8*b +: 8];
        end
        transactions++;
    endtask
    task automatic compare(input integer n, input row_t r, input logic [31:0] e, input logic [31:0] f,
                           input logic [127:0] lo, input logic [127:0] hi, input integer done);
        if (ds != r.ds || es != r.es || ss != r.ss || done != r.count)
            $fatal(1, "step %0d PC %h op %h: DS/ES/SS %h/%h/%h transfers %0d, expected %h/%h/%h %0d", n, r.pc, r.op,
                   ds, es, ss, done, r.ds, r.es, r.ss, r.count);
        if (cs != r.cs || (code32_out ? e : {16'b0, e[15:0]}) != r.ip || lo != r.gpr || hi != r.high ||
            ((f[15:0] ^ r.flags[15:0]) & r.mask) != 0)
            $fatal(1, "step %0d PC %h op %h: CS:EIP %h:%h EFLAGS %h GPR %h:%h, expected %h:%h %h %h:%h mask %h",
                   n, r.pc, r.op, cs, e, f, hi, lo, r.cs, r.ip, r.flags, r.high, r.gpr, r.mask);
    endtask

    /* verilator lint_off UNUSEDSIGNAL */
    initial begin
        string dir;
        integer count, limit, progress, n, idle, first, stopat, frame_every, sfd;
        longint cycles, pairs, jumps, misses;
        logic [31:0] stop;
        logic [7:0] stop_op;
        logic [63:0] split_value;
        integer ifd, irq_row, irq_count;
        logic [31:0] irq_vector;
        logic after_halt, single;
        row_t r, r2;
        if (!$value$plusargs("dir=%s", dir)) dir = "work";
        if (!$value$plusargs("limit=%d", limit)) limit = -1;
        if (!$value$plusargs("frame_every=%d", frame_every)) frame_every = 0;
        if (!$value$plusargs("progress=%d", progress)) progress = 0;
        if ($value$plusargs("frames=%s", frame_path)) frames_on = 1;
        if (!$value$plusargs("frame_limit=%d", frame_limit)) frame_limit = 400;
        if (!$value$plusargs("waits=%d", waits)) waits = 2;
        wt = $test$plusargs("wt");
        backoff = $test$plusargs("boff");
        snoop_on = $test$plusargs("snoop");
        single = $test$plusargs("single");
        if ($test$plusargs("cache")) force dut.core.cache_off = 1'b0;
        #1;
        for (int i = 0; i < RAM; i++) ram[i] = 0;
        $readmemh({dir, "/disk.hex"}, bus.rom);
        for (int i = 0; i < 65536; i++) ram[983040 + i] = bus.rom[i];
        $readmemh({dir, "/vga.hex"}, ram, 786432, 819199);
        for (int i = 786432; i < 1048576; i++) bus.ram[i] = ram[i];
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
        if (ffd != 0) read_fpu_row(ffd, fpu_row, e_fcw, e_fsw, e_ftag, e_st);
        after_halt = 0;
        tick();
        rst_n = 1;
        first = 0;
        sfd = $fopen({dir, "/disk.start"}, "r");
        if (sfd != 0) load_start(sfd, {dir, "/disk.ram"}, first, transactions);
        if ($test$plusargs("blank")) for (int p = 0; p < 4; p++) for (int i = 0; i < 65536; i++) planes[p][i] = 0;
        while (irq_row >= 0 && irq_row < first)
            if ($fscanf(ifd, "%h %h", irq_row, irq_vector) != 2) irq_row = -1;
        stopat = first + count;
        cycles = 0; pairs = 0; jumps = 0; misses = 0;
        idle = 0;
        split_value = 0;
        #1;
        for (n = first; n < stopat; n++) begin
            integer done_u;
            read_row(n, r);
            // An interrupt or the end of the log needs a boundary after row n.
            dbg_single = single || irq_row == n + 1 || n + 1 == stopat;
            if (n == irq_row) begin
                intr_vector = irq_vector[7:0];
                intr = 1;
                #1;
                if (!intr_ack) $fatal(1, "step %0d: interrupt not acknowledged", n);
                tick();
                intr = 0;
                #1;
                cycles++;
                irq_count++;
                if ($fscanf(ifd, "%h %h", irq_row, irq_vector) != 2) irq_row = -1;
                dbg_single = dbg_single || irq_row == n + 1;
            end else if (after_halt) $fatal(1, "step %0d: HLT without a recorded interrupt", n);
            after_halt = 0;
            #1;
            idle = 0;
            forever begin
                idle++;
                if (unsupported) $fatal(1, "step %0d: core stopped at PC %h op %h, expected PC %h op %h", n, pc, op, r.pc, r.op);
                if (idle > 20000000) $fatal(1, "timeout at step %0d, PC %h op %h", n, pc, op);
                // Sequencer transfers
                if (dut.mem_valid && dut.mem_ready) begin
                    logic [3:0] bytes;
                    bytes = dut.mem_split ? dut.mem_split_bytes : dut.mem_qword ? 4'd8 : dut.mem_dword ? 4'd4 : dut.mem_word ? 4'd2 : 4'd1;
                    if (dut.mem_clean) ;                      // cache clean before a page-crossing locked read: no transfer
                    else if (dut.mem_walk) begin
                        // Page-walk cycles update the image and are not compared
                        // (tb/README_paging_reference.md).
                        if (dut.mem_write)
                            for (int b = 0; b < 4; b++) ram[dut.mem_addr[23:0] + 24'(b)] = dut.mem_out[8*b +: 8];
                    end else if (dut.mem_split) begin
                        // The bytes of a page-crossing access; compared as one transfer
                        // at the first byte's physical address.
                        next_transfer(n);
                        if (dut.mem_split_index == 0 && dut.mem_addr != m_at)
                            $fatal(1, "step %0d split access at %h, expected %h", n, dut.mem_addr, m_at);
                        split_value[8*dut.mem_split_index +: 8] = dut.mem_write ? dut.mem_out[7:0] : dut.mem_in[7:0];
                        if (dut.mem_write) begin
                            ram[dut.mem_addr[23:0]] = dut.mem_out[7:0];
                            vga_write(dut.mem_addr, dut.mem_out, 1);
                        end
                        if ({1'b0, dut.mem_split_index} + 4'd1 == bytes) begin
                            for (int b = int'(bytes); b < 8; b++) split_value[8*b +: 8] = 0;
                            if (m_owner != n || m_wr[0] != dut.mem_write || m_size != {28'b0, bytes} || m_val != split_value)
                                $fatal(1, "step %0d split %s %0d bytes %h, expected owner %0d %0d bytes %h", n,
                                       dut.mem_write ? "write" : "read", bytes, split_value, m_owner, m_size, m_val);
                            peeked = 0;
                            transactions++;
                        end
                    end else transfer(n, dut.mem_write, dut.mem_addr, bytes, dut.mem_write ? dut.mem_out : dut.mem_in);
                end
                if (dut.io_valid && !dut.io_write) begin
                    // INS: the value is the next reference memory write.
                    if (r.kind != 0) io_value = r.value;
                    else begin next_transfer(n); io_value = m_val[31:0]; end
                    #1;
                end
                // The status of pipelined x87 instructions is final when the FPU
                // is idle, and that is before any other kind of x87 instruction.
                if (dut.core.fpu_idle) check_fpu();
                if (retire) break;
                tick();
                cycles++;
            end
            // Pipe transfers of the retiring instruction(s)
            if (dut.p_use[0]) begin
                if (dut.core.uux.mrd) transfer(n, 1'b0, dut.p_addr[0], 4'd1 << dut.p_size[0], {dut.p_rhi, dut.p_rdata[0]});
                if (dut.core.uux.mwr) transfer(n, 1'b1, dut.p_addr[0], 4'd1 << dut.p_size[0], {dut.p_whi, dut.p_wdata[0]});
            end
            done_u = transactions;
            if (pc != r.pc || next_pc != r.next || op != r.op)
                $fatal(1, "step %0d expected PC %h op %h next %h, got PC %h op %h next %h",
                       n, r.pc, r.op, r.next, pc, op, next_pc);
            if (dut.io_valid != (r.kind != 0) ||
                (dut.io_valid && (dut.io_write != (r.kind == 2) || dut.port != r.port || dut.io_size != r.size ||
                 (dut.io_write ? dut.io_out : dut.io_in) != r.value)))
                $fatal(1, "step %0d I/O mismatch at %h: port %h write %b size %0d value %h, expected type %0d port %h size %0d value %h",
                       n, pc, dut.port, dut.io_write, dut.io_size, dut.io_write ? dut.io_out : dut.io_in, r.kind, r.port, r.size, r.value);
            if (dut.io_valid && dut.io_write && (dut.port[15:4] == 12'h3c || dut.port[15:4] == 12'h3d))
                vga_out(dut.port, dut.io_out, dut.io_size);
            if (dut.core.btb_upd) begin
                jumps++;
                if (dut.core.fast_kill || dut.core.ucode_redirect) misses++;
            end
            if (retire2) begin
                // U completed first: compare the state between the two.
                logic [127:0] lo, hi;
                pairs++;
                for (int i = 0; i < 8; i++) begin
                    lo[16*i +: 16] = dut.core.R_u[i][15:0];
                    hi[16*i +: 16] = dut.core.R_u[i][31:16];
                end
                compare(n, r, dut.core.ueip, dut.core.fl_u, lo, hi, done_u);
                if (n == fpu_row) take_fpu_row();
                n++;
                read_row(n, r2);
                r = r2;
                if (dut.p_use[1]) begin
                    if (dut.core.uvx.mrd) transfer(n, 1'b0, dut.p_addr[1], 4'd1 << dut.p_size[1], {32'b0, dut.p_rdata[1]});
                    if (dut.core.uvx.mwr) transfer(n, 1'b1, dut.p_addr[1], 4'd1 << dut.p_size[1], {32'b0, dut.p_wdata[1]});
                end
                if (dut.core.vx.pc != r.pc || dut.core.next_v != r.next || dut.core.vx.first != r.op || r.kind != 0)
                    $fatal(1, "step %0d (V) expected PC %h op %h next %h, got PC %h op %h next %h",
                           n, r.pc, r.op, r.next, dut.core.vx.pc, dut.core.vx.first, dut.core.next_v);
            end
            if (dut.core.x_fire) begin fpu_piped++; if (dut.core.x_xch) fpu_pairs++; end
            tick();
            cycles++;
            compare(n, r, eip_out, eflags_out, gpr, gpr_hi, transactions);
            // A HLT that faults (CPL > 0) lands in the handler instead.
            if (r.op == 8'hf4 && r.next == r.pc + 1) begin
                repeat (4) begin
                    if (!halted || retire || dut.mem_valid || dut.io_valid || intr_ack) $fatal(1, "HLT did not quiesce");
                    tick();
                end
                if (ifd != 0) after_halt = 1;
                else if (n + 1 < stopat) begin
                    intr_vector = 8'h08;
                    intr = 1;
                    #1;
                    if (!intr_ack) $fatal(1, "step %0d: no interrupt acknowledgment", n);
                    tick();
                    intr = 0;
                    #1;
                end
            end
            if (n == fpu_row) take_fpu_row();
            if (dut.core.fpu_idle) check_fpu();
            if (frame_every > 0 && n / frame_every != (n + 1) / frame_every) dump_frame();
            if (progress > 0 && n / progress != (n + 1) / progress)
                $display("progress %0d retirements, %0d transfers, PC %h", n + 1, transactions, r.pc);
        end
        // Finish pipelined x87 instructions, but do not run past the archive.
        for (int i = 0; i < 200 && !dut.core.fpu_idle && !retire; i++) tick();
        if (dut.core.fpu_idle) check_fpu();
        // Memory through the data cache equals the reference image.
        begin
            integer bad;
            bad = 0;
            for (int i = 0; i < RAM; i++) if (peek(i) != ram[i]) begin
                if (bad < 5) $display("memory %h: %h, reference image %h", i, peek(i), ram[i]);
                bad++;
            end
            if (bad != 0) $fatal(1, "%0d memory bytes differ at the end", bad);
        end
        dump_frame();
        if ($test$plusargs("text")) print_text();
        if (frames_on) $display("VGA frames written: %0d", frame_count);
        if (ffd != 0) $display("x87 state checks: %0d, and %0d results checked with a later one; %0d pipelined, %0d with FXCH",
                               fpu_checks, fpu_merged, fpu_piped, fpu_pairs);
        $display("clocks %0d, pairs %0d, near branches %0d, mispredicted %0d, bus cycles %0d, bursts %0d, locked %0d, BOFF# %0d",
                 cycles, pairs, jumps, misses, n_cycles, n_bursts, n_locked, n_boff);
        if (count != limit) begin
            // The archive ended by budget; the next instruction must still decode.
            for (idle = 0; idle < 1000 && !unsupported && !dut.core.ux.valid; idle++) tick();
            if (pc != stop || op != stop_op) $fatal(1, "next instruction at PC %h op %h, expected %h op %h", pc, op, stop, stop_op);
        end
        if (snoop_on) begin
            $display("snoops: %0d, %0d hits, %0d modified", n_snoop, n_hit, n_mod);
            if (n_snoop == 0) $fatal(1, "no snoops");
        end
        $display("PASS replay: %0d retirements, %0d transfers, %0d timer interrupts", count, transactions, irq_count);
        $finish;
    end
    /* verilator lint_on UNUSEDSIGNAL */
endmodule
