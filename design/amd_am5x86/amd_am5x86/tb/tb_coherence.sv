// Randomized two-master coherence test of the Am5x86 cache and bus units.
//
// The processor port and a second bus master share 16 lines that all map to
// two cache sets. Every byte has one writer: the processor owns bytes 0 and 1
// of each doubleword, the other master bytes 2 and 3. A history of the values
// written to each byte is the reference: a read must return a value that was
// current at some time during the read. The reference knows nothing about MESI
// states. The slave model computes burst addresses and bus-size lanes itself
// and drives inverted data on lanes that a transfer must not use.
`timescale 1ns/1ps
module tb_coherence;
    parameter bit WRITE_BACK = 1'b1;
    parameter int RATIO = 4;            // core clocks per bus clock
    localparam int DWORDS = 64;
    localparam int HISTORY = 16;

    logic clk = 0;
    logic rst_n = 0;
    logic core_clk = 0, bus_en;
    int phase = 0;
    assign bus_en = phase == RATIO - 1;
    int n_mech [3] = '{0, 0, 0}, n_mech_hit [3] = '{0, 0, 0};
    logic line_end_q = 0, demanded_done = 0;
    logic master_done = 0;
    logic ads_after_hitm = 0;
    always begin
        #5 core_clk = 1;
        if (bus_en) clk = 1;
        #5 core_clk = 0;
        if (phase == RATIO / 2) clk = 0;
    end
    always @(posedge core_clk) phase <= bus_en ? 0 : phase + 1;
    int cycle = 0;                      // core clocks
    always @(posedge core_clk) cycle <= cycle + 1;

    // Processor port
    logic req_valid = 0, req_ready, req_locked = 0, req_write = 0, req_special = 0;
    logic req_pcd = 0, req_pwt = 0, req_walk = 0, cache_disable = 0;
    logic [31:2] req_addr = '0;
    logic [3:0] req_be = '0;
    logic [31:0] req_wdata = '0, rsp_data;
    logic rsp_valid, rsp_ready = 0;
    // Controller to bus
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last, mem_copy_back, mem_snooped;
    logic [31:2] mem_addr, wb_addr;
    logic mem_write, mem_ready, mem_cacheable, mem_exclusive, mem_awaiting;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata, wb_data;
    logic wb_valid, wb_last, wb_ready, hitm;
    logic snoop_pending, snoop_valid, snoop_invalidate;
    logic [31:4] snoop_addr;
    // Pins
    logic ken_n = 1, wb_wt_n = 0, bs8_n = 1, bs16_n = 1, ready_n = 1, brdy_n = 1;
    logic hold = 0, ahold = 0, boff_n = 1, eads_n = 1, inv = 0;
    logic [31:4] a_i = '0;
    logic [31:0] d_i = '0;
    logic [3:0] dp_i = '0;
    logic hlda, breq, bus_oe, addr_oe, ads_n, blast_n, plock_n, lock_n, cache_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o, d_oe, pchk_n;
    logic [31:2] a_o;
    logic [3:0] be_n, dp_o;
    logic [31:0] d_o;
    logic unused_tr_ack;
    logic [31:0] unused_tr_rdata;

    amd_am5x86_cache_controller controller (
        .clk(core_clk), .write_back(WRITE_BACK), .no_write_through(1'b0), .flush(1'b0),
        .req_memory(!req_special), .tr_valid(1'b0), .tr_write(1'b0), .tr_index(3'd0),
        .tr_wdata('0), .tr_ack(unused_tr_ack), .tr_rdata(unused_tr_rdata), .*
    );
    amd_am5x86_bus bus (
        .clk(core_clk), .write_back(WRITE_BACK), .mem_io(1'b0), .mem_fetch(1'b0),
        .mem_locked(req_locked), .mem_inta(1'b0), .mem_special(req_special),
        .mem_pcd(req_pcd), .mem_pwt(req_pwt), .mem_stall(1'b0), .*
    );

    // ---------------------------------------------------------- reference
    logic [31:0] memory [DWORDS];
    logic [7:0] written [DWORDS*4][HISTORY];
    int from [DWORDS*4][HISTORY], until_ [DWORDS*4][HISTORY], count [DWORDS*4];

    function automatic logic [31:2] to_addr(input int index);
        // Eight tags in each of sets 5 and A5h.
        to_addr = {17'h00012, 3'(index / 8), (index / 4) % 2 == 0 ? 8'h05 : 8'hA5, 2'(index)};
    endfunction
    function automatic int to_index(input logic [31:2] address);
        to_index = int'(address[14:12]) * 8 + (address[11:4] == 8'h05 ? 0 : 4)
                   + int'(address[3:2]);
        if (to_addr(to_index) != address) begin
            $display("FAIL: cycle %0d address %h outside the test range", cycle, {address, 2'b00});
            $fatal;
        end
    endfunction
    task automatic record_start(input int cell_, input logic [7:0] value);
        count[cell_]++;
        written[cell_][count[cell_] % HISTORY] = value;
        from[cell_][count[cell_] % HISTORY] = cycle;
        until_[cell_][count[cell_] % HISTORY] = 32'h7fffffff;
    endtask
    task automatic record_end(input int cell_);
        until_[cell_][count[cell_] % HISTORY] = cycle;
    endtask
    function automatic bit allowed(input int cell_, input logic [7:0] value,
                                   input int first, input int last);
        // Value i may be seen if write i began by the end of the read and
        // write i+1 had not completed before the read began.
        allowed = 0;
        for (int back = 0; back < HISTORY - 1 && back <= count[cell_]; back++) begin
            automatic int entry = (count[cell_] - back) % HISTORY;
            if (back > 0 && until_[cell_][(entry + 1) % HISTORY] < first)
                break;
            if (written[cell_][entry] == value && from[cell_][entry] <= last)
                allowed = 1;
        end
    endfunction
    int checked_reads = 0;
    task automatic check(input string who, input int index, input logic [3:0] lanes,
                         input logic [31:0] value, input int first);
        checked_reads++;
        for (int lane = 0; lane < 4; lane++)
            if (lanes[lane] && !allowed(index * 4 + lane, value[8 * lane +: 8], first, cycle)) begin
                $display("FAIL: %s read %h lane %0d value %h, newest %h, cycles %0d to %0d",
                         who, {to_addr(index), 2'b00}, lane, value[8 * lane +: 8],
                         written[index * 4 + lane][count[index * 4 + lane] % HISTORY], first, cycle);
                $fatal;
            end
    endtask

    // ------------------------------------------------------- memory slave
    // Pins are sampled on the rising edge; stimulus changes after it.
    int n_line_writes = 0, n_fills = 0, n_sized = 0, n_abort_line_write = 0, n_abort_fill = 0;
    int n_copy_locked = 0, n_specials = 0, n_flushes = 0;
    logic running = 0;
    logic [31:2] slave_addr;
    logic [3:0] slave_be, moved;
    logic slave_write, slave_special, line_write, line_fill, first_edge;
    logic last_ken_n, last_bs8_n, last_bs16_n;
    int wait_states;
    int target;
    logic [31:0] read_value;

    function automatic logic [3:0] lanes_moved(input logic [3:0] want);
        // 240440-002 section 7.1.3: 8-bit slaves take the lowest enabled
        // byte, 16-bit slaves the lowest enabled half.
        if (!last_bs8_n) begin
            lanes_moved = '0;
            for (int lane = 3; lane >= 0; lane--)
                if (want[lane]) lanes_moved = 4'(1 << lane);
        end else if (!last_bs16_n)
            lanes_moved = |want[1:0] ? want & 4'b0011 : want & 4'b1100;
        else
            lanes_moved = want;
    endfunction

    task automatic idle_pins();
        ready_n <= 1; brdy_n <= 1; d_i <= $urandom;
        ken_n <= ($urandom % 4) == 0;
        wb_wt_n <= ($urandom % 4) != 0;
        bs8_n <= ($urandom % 8) != 0;
        bs16_n <= ($urandom % 8) != 0;
    endtask

    logic [3:0] left;
    always @(posedge clk) begin
        #1;
        if (rst_n) slave();
    end
    // The slave keeps its own view of the pins of the previous clock.
    logic s_ads_n, s_blast_n, s_boff_n, s_cache_n, s_wr, s_mio, s_ready_n, s_brdy_n, s_lock_n;
    logic s_hitm, s_wbwt;
    logic [31:2] s_a;
    logic [3:0] s_be_n;
    logic [31:0] s_d;
    logic s_bus_oe, s_addr_oe, s_d_oe, s_hlda, s_ahold;
    always @(posedge clk) begin
        s_ads_n = ads_n; s_blast_n = blast_n; s_boff_n = boff_n; s_cache_n = cache_n;
        s_wr = wr_o; s_mio = mio_o; s_ready_n = ready_n; s_brdy_n = brdy_n; s_a = a_o;
        s_be_n = be_n; s_d = d_o; s_bus_oe = bus_oe; s_addr_oe = addr_oe; s_d_oe = d_oe;
        s_lock_n = lock_n; s_hitm = hitm; s_hlda = hlda; s_ahold = ahold; s_wbwt = wb_wt_n;
    end

    // Write-back demanded by a snoop: address and beat count
    logic demanded = 0;
    logic [31:4] demanded_line;
    logic hitm_last = 0, line_end = 0;
    int demanded_ads = 0;

    // Transfers that RDY#, AHOLD or BOFF# can split are followed as groups:
    // 0 processor cycle, 1 copy-back, 2 write-back for a snoop.
    logic [2:0] open = 0;               // unfinished line transfer
    logic [31:4] open_line [3];
    logic [1:0] open_start [3], open_beat [3];
    int group = 0;
    logic lock_seen = 0;                // a locked cycle of this sequence started
    logic split_read = 0;               // non-cacheable read cut by the bus size

    task automatic fail(input string text);
        $display("FAIL: cycle %0d %s (address %h)", cycle, text, {slave_addr, 2'b00});
        $fatal;
    endtask

    task automatic data_edge();
        if (slave_write && !slave_special) begin
            if (!s_d_oe) fail("write data not driven");
            target = to_index(slave_addr);
            for (int lane = 0; lane < 4; lane++)
                if (moved[lane]) memory[target][8 * lane +: 8] = s_d[8 * lane +: 8];
        end
        if (first_edge && line_fill) begin
            if (last_ken_n) line_fill = 0;
            else begin
                n_fills++;
                slave_be = 4'b1111;
                open[0] = 1;
                open_line[0] = slave_addr[31:4];
                open_start[0] = slave_addr[3:2];
                open_beat[0] = 0;
            end
        end
        first_edge = 0;
        left = slave_be & ~moved;
        split_read = !slave_write && !open[0] && left != 0;
        if (left != 0 && !slave_special) n_sized++;
        if (left == 0 && open[group]) begin
            if (open_beat[group] == 2'd3) begin
                open[group] = 0;
                if (line_write) begin line_end = 1; n_line_writes++; end
            end else
                open_beat[group]++;
        end
        // BLAST# marks the last edge of the whole transfer.
        if (!slave_special && s_blast_n != (left != 0 || open[group])) fail("BLAST# polarity");
        if (!s_blast_n || !s_ready_n)
            running = 0;                    // done, or a new ADS# continues
        else begin
            if (left != 0) slave_be = left;
            else begin
                slave_be = 4'b1111;
                slave_addr = {open_line[group], open_start[group] ^ open_beat[group]};
            end
            if (addr_oe && a_o != slave_addr) fail("burst address");
            wait_states = $urandom % 3;
        end
    endtask

    task automatic address_strobe();
        slave_addr = s_a;
        if (!s_bus_oe || !s_addr_oe || s_hlda) fail("ADS# without the bus");
        running = 1;
        slave_be = ~s_be_n;
        slave_write = s_wr;
        slave_special = !s_mio;
        first_edge = 1;
        wait_states = $urandom % 4;
        line_fill = 0;
        line_write = 0;
        group = 0;
        if (slave_special) begin
            n_specials++;
            if (!s_be_n[1]) n_flushes++;
            if (slave_be != 4'b1000 && slave_be != 4'b0010) fail("special cycle byte enables");
        end else if (s_wr) begin
            // A continued line write has CACHE# high after its first edge.
            for (int g = 1; g < 3; g++)
                if (open[g] && s_a == {open_line[g], open_start[g] ^ open_beat[g]} &&
                    s_cache_n == (open_beat[g] != 0)) begin
                    line_write = 1;
                    group = g;
                end
            if (!line_write && !s_cache_n) begin
                line_write = 1;
                group = demanded && s_a[31:4] == demanded_line ? 2 : 1;
                if (open[group]) fail("line write abandoned");
                if (s_a[3:2] != 0 || s_be_n != 0) fail("line write does not start at offset 0");
                open[group] = 1;
                open_line[group] = s_a[31:4];
                open_start[group] = 0;
                open_beat[group] = 0;
                if (!s_lock_n && !lock_seen) fail("LOCK# before the locked cycle");
                if (req_locked && group == 1) n_copy_locked++;
            end
        end else if (open[0]) begin
            if (s_a != {open_line[0], open_start[0] ^ open_beat[0]}) fail("line fill abandoned");
        end else begin
            // Write-through mode has no CACHE#; use the processor's view.
            line_fill = WRITE_BACK ? !s_cache_n : s_lock_n && !req_pcd && !cache_disable &&
                                                      !split_read;
        end
        if (!s_lock_n && !line_write) lock_seen = 1;
        // Section 4.8.5: a demanded write-back goes before other cycles.
        if (demanded && ads_after_hitm) begin
            if (!line_write || s_a[31:4] != demanded_line) fail("cycle before the demanded line");
            demanded_ads++;
        end
    endtask

    task automatic slave();
        line_end = 0;
        if (!req_locked) lock_seen = 0;
        if (!s_boff_n) begin
            if (running && line_write) n_abort_line_write++;
            if (running && line_fill) n_abort_fill++;
            running = 0;
        end else if (running && (!s_ready_n || !s_brdy_n))
            data_edge();
        if (!s_ads_n && s_boff_n) address_strobe();
        ads_after_hitm = demanded;

        // Drive the next data edge
        last_ken_n = ken_n; last_bs8_n = bs8_n; last_bs16_n = bs16_n;
        idle_pins();
        if (running) begin
            if (wait_states > 0) wait_states--;
            else begin
                moved = line_write || slave_special ? slave_be : lanes_moved(
                    first_edge && line_fill && !last_ken_n ? 4'b1111 : slave_be);
                if ($urandom % 4 == 0) ready_n <= 0;
                else brdy_n <= 0;
                if ($urandom % 16 == 0) begin ready_n <= 0; brdy_n <= 0; end
                if (!slave_write) begin
                    read_value = memory[to_index(slave_addr)];
                    for (int lane = 0; lane < 4; lane++)
                        if (!moved[lane]) read_value[8 * lane +: 8] = ~read_value[8 * lane +: 8];
                    d_i <= read_value;
                    dp_i <= {^read_value[31:24], ^read_value[23:16], ^read_value[15:8],
                             ^read_value[7:0]};
                end
            end
        end
    endtask
    // --------------------------------------------------- protocol checks
    logic p_boff_n = 1, p_hlda = 0, p_ahold = 0, p_rst_n = 0;
    logic [2:0] eads_pipe = 0;
    int n_hitm = 0, n_snooped_copy = 0;
    always @(posedge clk) begin
        if (rst_n && p_rst_n) begin
            if (!p_boff_n && (bus_oe || d_oe || addr_oe || !ads_n))
                begin $display("FAIL: pins driven after BOFF#"); $fatal; end
            if (hlda && (bus_oe || d_oe || addr_oe || !ads_n))
                begin $display("FAIL: pins driven in hold"); $fatal; end
            if (p_ahold && addr_oe && !hitm && ads_n == 0)
                begin $display("FAIL: cycle %0d address driven in address hold", cycle); $fatal; end
            if (WRITE_BACK && !plock_n) begin $display("FAIL: PLOCK# in write-back mode"); $fatal; end
            if (!WRITE_BACK && (hitm || !cache_n))
                begin $display("FAIL: write-back pin active in write-through mode"); $fatal; end
            if (!pchk_n) begin $display("FAIL: PCHK# with good parity"); $fatal; end
            // HITM# falls exactly two clocks after a sampled EADS#.
            if (hitm && !hitm_last) begin
                n_hitm++;
                if (!eads_pipe[1]) begin $display("FAIL: HITM# timing"); $fatal; end
                if (mem_snooped) n_snooped_copy++;
            end
            // HITM# rises in the clock after the last data edge.
            if (hitm_last && !hitm && !line_end_q)
                begin $display("FAIL: cycle %0d HITM# released early", cycle); $fatal; end
            if (hitm_last && hitm && line_end_q && demanded_done)
                begin $display("FAIL: cycle %0d HITM# released late", cycle); $fatal; end
        end
        eads_pipe <= {eads_pipe[1:0], !eads_n};
        hitm_last <= hitm;
        p_boff_n <= boff_n;
        p_hlda <= hlda;
        p_ahold <= ahold;
        p_rst_n <= rst_n;
    end
    always @(negedge clk) begin
        line_end_q = line_end;
        demanded_done = line_end && demanded && slave_addr[31:4] == demanded_line;
        if (hitm && !demanded) demanded = 1;
        if (!hitm) demanded = 0;
    end

    // -------------------------------------------------- processor side
    int operations = 60000;
    int n_cpu = 0, n_locked = 0, n_hits = 0;
    logic cpu_done = 0;
    task automatic access(input logic [31:2] address, input logic [3:0] be,
                          input logic wr, input logic [31:0] data, output logic [31:0] result);
        #1;
        req_valid = 1; req_addr = address; req_be = be; req_write = wr; req_wdata = data;
        @(posedge core_clk);
        while (!req_ready) @(posedge core_clk);
        #1;
        req_valid = 0; rsp_ready = 1;
        @(posedge core_clk);
        while (!rsp_valid) @(posedge core_clk);
        result = rsp_data;
        #1;
        rsp_ready = 0;
    endtask
    task automatic cpu_write(input int index, input logic [1:0] pair);
        automatic logic [31:0] data = $urandom, unused;
        for (int lane = 0; lane < 2; lane++)
            if (pair[lane]) record_start(index * 4 + lane, data[8 * lane +: 8]);
        access(to_addr(index), {2'b00, pair}, 1'b1, data, unused);
        for (int lane = 0; lane < 2; lane++)
            if (pair[lane]) record_end(index * 4 + lane);
    endtask
    task automatic cpu_read(input int index);
        automatic logic [31:0] value;
        automatic int first = cycle;
        automatic logic [3:0] be;
        case ($urandom % 4)
            0: be = 4'(1 << ($urandom % 4));
            1: be = 4'(3 << ($urandom % 3));
            2: be = 4'b0111;
            default: be = 4'b1111;
        endcase
        access(to_addr(index), be, 1'b0, '0, value);
        check("processor", index, be, value, first);
    endtask
    task automatic special_cycles();
        automatic logic [31:0] unused;
        req_special = 1;
        access('0, 4'b1000, 1'b1, '0, unused);
        access('0, 4'b0010, 1'b1, '0, unused);
        req_special = 0;
    endtask

    int hot = 0;
    initial begin
        for (int index = 0; index < DWORDS; index++) begin
            memory[index] = $urandom;
            for (int lane = 0; lane < 4; lane++) begin
                count[index * 4 + lane] = 0;
                written[index * 4 + lane][0] = memory[index][8 * lane +: 8];
                from[index * 4 + lane][0] = 0;
                until_[index * 4 + lane][0] = 0;
            end
        end
        if (!$value$plusargs("operations=%d", operations)) operations = 60000;
        repeat (4) @(posedge clk);
        #1 rst_n = 1;
        repeat (2) @(posedge core_clk);
        for (n_cpu = 0; n_cpu < operations; n_cpu++) begin
            // Stay near one line for a while so that lines become modified.
            if ($urandom % 6 == 0) hot = $urandom % DWORDS;
            req_pcd = ($urandom % 16) == 0;
            req_pwt = ($urandom % 8) == 0;
            req_walk = ($urandom % 16) == 0;
            cache_disable = ($urandom % 32) == 0;
            case ($urandom % 16)
                0, 1, 2, 3, 4, 5: cpu_read((hot & ~3) + int'($urandom % 4));
                6: cpu_read(int'($urandom % DWORDS));
                7, 8, 9, 10, 11, 12: cpu_write((hot & ~3) + int'($urandom % 4),
                                               2'($urandom % 3 + 1));
                13: cpu_write(int'($urandom % DWORDS), 2'($urandom % 3 + 1));
                14: begin
                    #1 req_locked = 1;
                    cpu_read(hot);
                    repeat ($urandom % 3) @(posedge core_clk);
                    cpu_write(hot, 2'b11);
                    req_locked = 0;
                    n_locked++;
                end
                default: if ($urandom % 64 == 0) special_cycles();
                         else repeat ($urandom % 8) @(posedge core_clk);
            endcase
        end
        cpu_done = 1;
        wait (master_done);
        req_pcd = 0; cache_disable = 0;
        special_cycles();
        repeat (4) @(posedge core_clk);
        for (int index = 0; index < DWORDS; index++)
            for (int lane = 0; lane < 4; lane++)
                if (memory[index][8 * lane +: 8] !=
                    written[index * 4 + lane][count[index * 4 + lane] % HISTORY]) begin
                    $display("FAIL: final memory %h lane %0d", {to_addr(index), 2'b00}, lane);
                    $fatal;
                end
        $display("mode %s, %0dx: %0d operations, %0d checked reads, %0d locked, %0d fills, %0d line writes",
                 WRITE_BACK ? "write-back" : "write-through", RATIO, n_cpu, checked_reads, n_locked,
                 n_fills, n_line_writes);
        $display("snoops: HOLD %0d, AHOLD %0d, BOFF# %0d; HITM# %0d (HOLD %0d, AHOLD %0d, BOFF# %0d)",
                 n_mech[0], n_mech[1], n_mech[2], n_hitm, n_mech_hit[0], n_mech_hit[1],
                 n_mech_hit[2]);
        $display("snooped copy-backs %0d, aborted line writes %0d, aborted fills %0d, sized %0d, locked copy-backs %0d, reordered %0d",
                 n_snooped_copy, n_abort_line_write, n_abort_fill, n_sized, n_copy_locked,
                 demanded_ads);
        if (n_mech[0] == 0 || n_mech[1] == 0 || n_mech[2] == 0 || n_fills == 0 || n_sized == 0 ||
            n_abort_fill == 0)
            begin $display("FAIL: coverage"); $fatal; end
        if (WRITE_BACK && (n_mech_hit[0] == 0 || n_mech_hit[1] == 0 || n_mech_hit[2] == 0 ||
                           n_snooped_copy == 0 || n_abort_line_write == 0 || n_copy_locked == 0 ||
                           demanded_ads == 0))
            begin $display("FAIL: write-back coverage"); $fatal; end
        $display("PASS: coherence, %s, %0dx", WRITE_BACK ? "write-back" : "write-through", RATIO);
        $finish;
    end

    // ------------------------------------------------- second bus master
    task automatic snoop_once(input int index, input logic wr, output logic dirty);
        #1;
        eads_n = 0; a_i = 28'(to_addr(index) >> 2); inv = wr;
        demanded_line = a_i;
        @(posedge clk);
        #1;
        eads_n = 1; a_i = 28'($urandom); inv = $urandom % 2 == 0;
        @(posedge clk);
        @(posedge clk);         // HITM# is valid here
        dirty = hitm;
    endtask
    task automatic master_access(input int index, input logic wr, input int first);
        automatic logic [31:0] data = $urandom;
        #1;
        if (wr) begin
            for (int lane = 2; lane < 4; lane++) begin
                record_start(index * 4 + lane, data[8 * lane +: 8]);
                memory[index][8 * lane +: 8] = data[8 * lane +: 8];
                record_end(index * 4 + lane);
            end
        end else
            check("master", index, 4'b1111, memory[index], first);
    endtask
    task automatic master_op();
        automatic int index = $urandom % 3 == 0 ? int'($urandom % DWORDS) :
                                                  (hot & ~3) + int'($urandom % 4);
        automatic int mechanism = $urandom % 3;
        automatic logic wr = $urandom % 2 == 0;
        automatic logic dirty = 1;
        automatic int first = cycle;
        // Aim some snoops at the line in the copy-back buffer.
        if (controller.copy_valid && $urandom % 2 == 0)
            index = to_index({controller.copy_addr, 2'($urandom)});
        n_mech[mechanism]++;
        case (mechanism)
            0: while (dirty) begin
                #1 hold = 1;
                @(posedge clk);
                while (!hlda) @(posedge clk);
                snoop_once(index, wr, dirty);
                if (dirty) begin
                    n_mech_hit[0]++;
                    #1 hold = 0;
                    while (hitm) @(posedge clk);
                end else begin
                    master_access(index, wr, first);
                    repeat ($urandom % 3) @(posedge clk);
                    #1 hold = 0;
                end
            end
            1: begin
                #1 ahold = 1;
                @(posedge clk);
                repeat ($urandom % 3) @(posedge clk);
                // Section 3: EADS# is ignored in the clock after ADS#.
                @(posedge clk); #1;
                while (!ads_n || !s_ads_n || hitm) begin @(posedge clk); #1; end
                snoop_once(index, wr, dirty);
                if (dirty) begin
                    n_mech_hit[1]++;
                    if ($urandom % 4 == 0) begin
                        // Reorder with BOFF# (section 4.8.6).
                        #1 boff_n = 0;
                        repeat ($urandom % 3 + 1) @(posedge clk);
                        #1 boff_n = 1;
                    end
                    while (hitm) @(posedge clk);
                end
                master_access(index, wr, first);
                repeat ($urandom % 3) @(posedge clk);
                #1 ahold = 0;
            end
            default: while (dirty) begin
                #1 boff_n = 0;
                @(posedge clk);
                @(posedge clk); #1;
                while (hitm) begin
                    // A write-back is still open: let it finish first.
                    boff_n = 1; @(posedge clk); #1;
                    while (hitm) begin @(posedge clk); #1; end
                    boff_n = 0; @(posedge clk); @(posedge clk); #1;
                end
                @(posedge clk);
                snoop_once(index, wr, dirty);
                if (dirty) begin
                    n_mech_hit[2]++;
                    #1 boff_n = 1;
                    if ($urandom % 3 == 0) begin
                        // Abort the write-back once.
                        repeat ($urandom % 6 + 2) @(posedge clk);
                        #1 boff_n = 0;
                        repeat ($urandom % 3 + 1) @(posedge clk);
                        #1 boff_n = 1;
                    end
                    while (hitm) @(posedge clk);
                end else begin
                    master_access(index, wr, first);
                    repeat ($urandom % 3) @(posedge clk);
                    #1 boff_n = 1;
                end
            end
        endcase
        @(posedge clk);
    endtask
    initial begin
        wait (rst_n);
        while (!cpu_done) begin
            repeat ($urandom % 24) @(posedge clk);
            master_op();
        end
        master_done = 1;
    end

    // +trace=N prints the pins from cycle N on.
    int trace_from = 0;
    initial if (!$value$plusargs("trace=%d", trace_from)) trace_from = 32'h7fffffff;
    always @(posedge clk) if (cycle >= trace_from)
        $display("%0d ctl %0d bus %0d sel %b | ads %b a %h be %b wr %b blast %b cache %b aoe %b doe %b d %h | rdy %b brdy %b ken %b bs8 %b bs16 %b di %h | hold %b hlda %b ahold %b boff %b eads %b hitm %b",
                 cycle, controller.state, bus.state, bus.sel, ads_n, {a_o, 2'b00}, be_n, wr_o,
                 blast_n, cache_n, addr_oe, d_oe, d_o, ready_n, brdy_n, ken_n, bs8_n, bs16_n, d_i,
                 hold, hlda, ahold, boff_n, eads_n, hitm);

    // Deadlock watchdog
    int stall = 0;
    always @(posedge core_clk) begin
        stall <= rsp_valid || !(req_valid || rsp_ready) ? 0 : stall + 1;
        if (stall > 20000) begin
            $display("FAIL: cycle %0d no progress (controller %0d, bus %0d)", cycle,
                     controller.state, bus.state);
            $fatal;
        end
    end
endmodule
