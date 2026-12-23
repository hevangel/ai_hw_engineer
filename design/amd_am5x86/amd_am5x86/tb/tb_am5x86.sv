// Pin-level directed test of the Am5x86. The program in directed.s runs from
// reset, checks architectural results itself and drives this bench through
// I/O ports. The bench supplies memory with random wait states, an SMRAM
// overlay, snoops, interrupts and clock-control requests, and checks the
// special cycles, SMIACT# and the SMM save sequence at the pins.
`timescale 1ns/1ps
module tb_am5x86;
    parameter bit WRITE_BACK = 1'b1;
    parameter bit TRIPLED = 1'b0;

    logic clk = 0, core_clk = 0, rst_n = 0;
    // Stand-in for the PLL: aligned edges at RATIO times CLK.
    localparam int RATIO = TRIPLED ? 3 : 4;
    always for (int half = 0; half < 2 * RATIO; half++) begin
        core_clk = half % 2 == 0;
        if (half == 0) clk = 1;
        if (half == RATIO) clk = 0;
        #1;
    end
    int cycle = 0;

    logic wb_wt_n, up_n = 1, intr = 0, nmi = 0, smi_n = 1, sreset = 0, stpclk_n = 1;
    logic flush_n = 1, hold = 0, ahold = 0, eads_n = 1, inv = 0, boff_n = 1;
    logic [31:4] a_i = '0;
    logic ken_n = 1, bs8_n = 1, bs16_n = 1, ready_n = 1, brdy_n = 1;
    logic [31:0] d_i = '0;
    logic smiact_n, ferr_n, hlda, hitm_n, breq, ads_n, blast_n, plock_n, lock_n, cache_n;
    logic [31:2] a_o;
    logic [3:0] be_n, dp_o;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o, pchk_n;
    logic [31:0] d_o;
    logic always_oe, bus_oe, addr_oe, d_oe, cache_oe, hitm_oe;
    logic retire, halted, shutdown, stop_grant;
    logic [1791:0] debug_state;

    amd_am5x86 dut (
        .clkmul(TRIPLED), .ignne_n(1'b1), .a20m_n(1'b1),
        .dp_i({^d_i[31:24], ^d_i[23:16], ^d_i[15:8], ^d_i[7:0]}), .*
    );

    logic [31:0] ram [262144];          // 1 Mbyte
    logic [31:0] smram [16384];         // overlay at 30000h-3FFFFh
    logic [7:0] rom [65536];
    logic smram_open = 0;

    logic command_pending = 0;
    logic intr_storm = 0;
    event do_storm;
    task automatic fail(input string text);
        $display("FAIL: cycle %0d EIP %h: %s", cycle, debug_state[8*32 +: 32], text);
        $fatal;
    endtask

    function automatic bit overlay(input logic [31:0] address);
        overlay = address[31:16] == 16'h0003 && (!smiact_n || smram_open);
    endfunction
    function automatic logic [31:0] load(input logic [31:0] address);
        automatic logic [15:0] offset = {address[15:2], 2'b00};
        if (address[31:16] == 16'hFFFF || address[31:16] == 16'h000F)
            load = {rom[offset + 16'd3], rom[offset + 16'd2], rom[offset + 16'd1], rom[offset]};
        else if (overlay(address)) load = smram[address[15:2]];
        else if (address[31:20] == 0) load = ram[address[19:2]];
        else load = 32'hFFFF_FFFF;
    endfunction
    task automatic save(input logic [31:0] address, input logic [3:0] be,
                        input logic [31:0] data);
        automatic logic [31:0] word = load(address);
        for (int lane = 0; lane < 4; lane++)
            if (be[lane]) word[8 * lane +: 8] = data[8 * lane +: 8];
        if (address[31:20] != 0 || address[19:16] == 4'hF) return;
        if (overlay(address)) smram[address[15:2]] = word;
        else ram[address[19:2]] = word;
    endtask

    // ------------------------------------------------------ event ports
    int n_writeback = 0, n_flush = 0, n_ack1 = 0, n_ack2 = 0, n_halt = 0, n_grant = 0;
    int n_shutdown = 0;
    logic [31:0] peek = '0, stream = '0, snoop_status = 32'h8000_0000;
    logic asleep = 0, stream_trap = 0, fills_shared = 0, flush_seen_first = 0, done = 0;
    int rate_start = 0, rate_clocks = 0, rate_ads = 0;
    int stream_count = 0, poke_count = 0;
    logic [7:0] after_halt = 0, after_shutdown = 0;
    event do_snoop, do_smi, do_stpclk, do_sreset, do_flush, do_nmi, do_intr;
    logic snoop_inv;
    logic hold_nmi = 0;

    function automatic logic [31:0] port_read(input logic [7:0] number);
        case (number)
            8'hE8: port_read = {30'b0, TRIPLED, WRITE_BACK};
            8'hEC: port_read = snoop_status | (flush_seen_first ? 32'd2 : 32'd0);
            8'hF0: port_read = load(peek);
            8'hF4: port_read = asleep ? 32'hFFFF_FFFF : 32'h1234_5678;
            8'hF8: port_read = {4'b0, 4'(n_shutdown), 4'(n_grant), 4'(n_halt), 4'(n_ack2),
                                4'(n_ack1), 4'(n_flush), 4'(n_writeback)};
            8'hFC: port_read = stream;
            default: port_read = 32'hFFFF_FFFF;
        endcase
    endfunction
    // Commands take effect while the I/O cycle is still waiting for ready.
    task automatic command(input logic [7:0] op);
        case (op)
            1, 2: begin snoop_status = 0; snoop_inv = op == 2; ->do_snoop; end
            3: ->do_smi;
            4: begin hold_nmi = 1; ->do_stpclk; end
            5: ->do_sreset;
            6: ->do_flush;
            7, 9, 21: after_halt = op;
            8: ->do_nmi;
            10: fills_shared = 1;
            11: fills_shared = 0;
            12: smram_open = 1;
            13: begin ram[peek[19:2]] = 32'h5A5A_5A5A + 32'h0101_0101 * poke_count; poke_count++; end
            14: smram_open = 0;
            15: begin flush_seen_first = 0; ->do_flush; ->do_smi; end
            18: begin stream_trap = 1; stream_count = 0; end
            20: asleep = 1;
            22: begin after_shutdown = 1; ->do_smi; end
            23: begin intr_storm = 1; ->do_storm; end
            24: intr_storm = 0;
            30: rate_start = cycle;
            31: rate_clocks = cycle - rate_start;
            default: fail("unknown command");
        endcase
    endtask

    // ------------------------------------------------------------ slave
    logic running = 0, cycle_mio, cycle_dc, cycle_wr, first_edge;
    logic [31:0] cycle_addr;
    logic [3:0] cycle_be;
    int waits;
    // Pins as sampled by the rising edge
    logic s_ads_n, s_blast_n, s_wr, s_mio, s_dc, s_smiact_n, s_d_oe;
    logic [31:2] s_a;
    logic [3:0] s_be_n;
    logic [31:0] s_d;
    logic s_ready;
    always @(posedge clk) begin
        s_ads_n = ads_n; s_blast_n = blast_n; s_wr = wr_o; s_mio = mio_o; s_dc = dc_o;
        s_a = a_o; s_be_n = be_n; s_d = d_o; s_ready = !ready_n || !brdy_n; s_d_oe = d_oe;
        s_smiact_n = smiact_n;
        cycle++;
        #0.1;
        if (rst_n) slave();
        else begin running = 0; ready_n = 1; brdy_n = 1; end
    end

    // SMM save sequence at the pins (sections 7.5 and 7.7)
    logic [31:0] save_next = 0, smbase = 32'h30000;
    logic saving = 0;
    int n_saves = 0, n_restores = 0;
    task automatic special();
        if (s_dc || !s_wr) fail("special cycle type");
        case ({s_a[4:2], s_be_n})
            {3'd0, 4'b0111}: n_writeback++;
            {3'd0, 4'b1101}: n_flush++;
            {3'd1, 4'b0111}: n_ack1++;
            {3'd1, 4'b1101}: begin n_ack2++; if (smiact_n) flush_seen_first = 1; end
            {3'd0, 4'b1011}: begin
                n_halt++;
                case (after_halt)
                    7: begin after_halt = 71; ->do_smi; end
                    71: begin after_halt = 0; ->do_nmi; end
                    21: begin after_halt = 0; ->do_smi; end
                    9: begin after_halt = 91; hold_nmi = 0; ->do_stpclk; end
                    91: begin after_halt = 0; ->do_intr; end
                    default: ;
                endcase
            end
            {3'd4, 4'b1011}: n_grant++;
            {3'd0, 4'b1110}: begin
                n_shutdown++;
                if (after_shutdown == 0) fail("unexpected shutdown");
                after_shutdown = 0;
                ->do_sreset;
            end
            default: fail($sformatf("special cycle A=%h BE#=%b", {s_a, 2'b00}, s_be_n));
        endcase
        if (s_a[31:5] != 0) fail("special cycle address");
    endtask

    task automatic slave();
        if (running && s_ready) begin
            if (cycle_wr) begin
                if (!s_d_oe && (cycle_mio || cycle_dc)) fail("write data not driven");
                if (cycle_mio) begin
                    save(cycle_addr, cycle_be, s_d);
                end else if (cycle_dc) begin
                    case (cycle_addr[7:0])
                        8'hE0: begin
                            if (s_d == 32'h600D) done = 1;
                            else fail($sformatf("program check %h", s_d[15:0]));
                        end
                        8'hF0: peek = s_d;
                        8'hF4: asleep = 0;
                        8'hFC: begin stream = {stream[23:0], s_d[7:0]}; stream_count++; end
                        default: ;
                    endcase
                end
            end
            if (!s_blast_n || !ready_n) running = 0;
            else begin
                // The board would count the burst itself; tb_coherence checks
                // the sequence, so this bench follows the internal address.
                cycle_addr = {a_o, 2'b00};
                cycle_be = ~be_n;
                waits = $urandom % 2;
            end
        end
        ready_n = 1; brdy_n = 1;
        if (!s_ads_n) begin
            if (running) fail("ADS# during a cycle");
            if (rate_start != 0 && rate_clocks == 0) rate_ads++;
            running = 1;
            cycle_addr = {s_a, 2'b00};
            cycle_be = ~s_be_n;
            cycle_mio = s_mio; cycle_dc = s_dc; cycle_wr = s_wr;
            waits = $urandom % 3;
            if (!s_mio && !s_dc && s_wr) special();
            else if (!s_mio && s_dc) begin
                waits = 8;              // SMI# early enough for an I/O trap
                if (s_wr && cycle_addr[7:0] == 8'hE4) command_pending = 1;
                if (!s_wr && cycle_addr[7:0] == 8'hF4 && asleep) ->do_smi;
                if (s_wr && cycle_addr[7:0] == 8'hFC && stream_trap && stream_count == 1) begin
                    stream_trap = 0;
                    ->do_smi;
                end
            end
            // The state image is written first, downward from SMBASE+FFFCh.
            if (!s_smiact_n && !saving) begin
                saving = 1;
                n_saves = 0;
            end
            if (s_smiact_n) saving = 0;
            if (saving && n_saves < 71 && s_mio && !s_wr && cycle_addr[31:16] == 16'h0003)
                fail("SMM handler fetched before the state image is complete");
            if (saving && n_saves < 71 && s_mio && s_wr) begin
                if (cycle_addr != {16'(smbase >> 16), 16'hFFFC - 16'(4 * n_saves)} ||
                    s_be_n != 0) begin
                    // A write hit in a modified line does not appear here.
                    if (cycle_addr[31:16] != 16'h0003) n_saves = 71;
                    else fail($sformatf("SMRAM save %0d at %h", n_saves, cycle_addr));
                end else n_saves++;
            end
        end
        if (running && command_pending && s_ads_n) begin
            command_pending = 0;
            command(s_d[7:0]);
        end
        // One clock before ready: cacheability of the cycle
        ken_n = !(running && cycle_mio && cycle_addr[31:20] == 0 && cycle_addr[19:16] != 4'hF &&
                  cycle_addr[19:16] != 4'h3);
        bs8_n = !(running && cycle_mio && cycle_addr[19:16] == 4'hF);
        if (running) begin
            if (waits > 0) waits--;
            else if (s_ads_n) begin
                brdy_n = $urandom % 4 == 0;
                ready_n = !brdy_n;
                if (!cycle_wr)
                    d_i = cycle_mio ? load(cycle_addr) :
                          cycle_dc ? port_read(cycle_addr[7:0]) : 32'h20;
            end
        end
        wb_wt_n = !fills_shared;
    endtask

    // ------------------------------------------------- request generators
    task automatic clocks(input int n);
        repeat (n) @(posedge clk);
        #0.2;
    endtask
    always @(do_smi) begin clocks(1); smi_n = 0; clocks(3); smi_n = 1; end
    always @(do_nmi) begin clocks(1); nmi = 1; clocks(3); nmi = 0; end
    always @(do_flush) begin clocks(1); flush_n = 0; clocks(1); flush_n = 1; end
    always @(do_sreset) begin clocks(1); sreset = 1; clocks(15); sreset = 0; end
    always @(do_intr) begin
        clocks(20); intr = 1;
        while (!(running && !cycle_mio && !cycle_dc && !cycle_wr)) clocks(1);
        intr = 0;
    end
    // INTR at random points, held until its acknowledge
    always @(do_storm) begin
        while (intr_storm) begin
            clocks(200 + $urandom % 128);  // the handler runs from slow ROM
            intr = intr_storm;
            while (intr && !(running && !cycle_mio && !cycle_dc && !cycle_wr)) begin
                clocks(1);
                intr = intr_storm;
            end
            intr = 0;
        end
    end
    int n_stopped = 0;
    always @(do_stpclk) begin
        clocks(1); stpclk_n = 0;
        while (!stop_grant) clocks(1);
        clocks(10);
        if (hold_nmi) nmi = 1;
        repeat (30) begin
            clocks(1);
            if (!ads_n || retire) fail("activity in Stop Grant");
            n_stopped++;
        end
        stpclk_n = 1;
        clocks(3);
        nmi = 0;
    end
    always @(do_snoop) begin
        clocks(20);                      // the I/O cycle is over
        ahold = 1;
        clocks(3);
        while (!ads_n) clocks(1);
        clocks(1);
        eads_n = 0; a_i = peek[31:4]; inv = snoop_inv;
        clocks(1);
        eads_n = 1;
        clocks(2);
        snoop_status = {31'b0, !hitm_n};
        while (!hitm_n) clocks(1);
        ahold = 0;
        clocks(1);
        snoop_status[31] = 1;
    end

    // ----------------------------------------------------------- control
    logic p_smiact_n = 1;
    int n_smm = 0;
    always @(posedge clk) begin
        if (rst_n && p_smiact_n && !smiact_n) n_smm++;
        p_smiact_n <= smiact_n;
        if (rst_n && !pchk_n) fail("PCHK#");
        if (rst_n && !WRITE_BACK && (hitm_oe || cache_oe)) fail("write-back pins driven");
        if (cycle > 3000000) fail("timeout");
    end

    string rom_file;
    int trace = 0;
    always @(posedge clk) if (trace != 0 && retire)
        $display("%0d %h:%h ax %h bx %h cx %h dx %h", cycle, debug_state[11*32 +: 16],
                 debug_state[8*32 +: 32], debug_state[0 +: 32], debug_state[96 +: 32],
                 debug_state[32 +: 32], debug_state[64 +: 32]);
    initial begin
        if (!$value$plusargs("rom=%s", rom_file)) $fatal(1, "+rom=FILE is required");
        if ($test$plusargs("trace")) trace = 1;
        $readmemh(rom_file, rom);
        for (int index = 0; index < 262144; index++) ram[index] = 0;
        // Test mode: FLUSH# low at the end of RESET floats every output.
        wb_wt_n = WRITE_BACK;
        flush_n = 0;
        repeat (5) @(posedge clk);
        #0.1 rst_n = 1;
        repeat (3) @(posedge clk);
        if (always_oe || bus_oe || addr_oe || d_oe || cache_oe || hitm_oe) fail("tri-state test mode");
        #0.1 rst_n = 0; flush_n = 1; up_n = 0;
        repeat (5) @(posedge clk);
        #0.1 rst_n = 1;
        repeat (3) @(posedge clk);
        if (always_oe || bus_oe || addr_oe || d_oe) fail("UP# disable");
        #0.1 rst_n = 0; up_n = 1; wb_wt_n = WRITE_BACK;
        repeat (5) @(posedge clk);
        if (hitm_oe != WRITE_BACK || !hitm_n) fail("HITM# during RESET");
        #0.1 rst_n = 1;
        wait (done);
        if (n_smm != (WRITE_BACK ? 13 : 12)) fail($sformatf("%0d SMM entries", n_smm));
        if (n_stopped != 60) fail("Stop Grant clocks");
        // Only the bytes after the first OUT and the second OUT itself.
        if (rate_clocks == 0 || rate_ads > 3) fail($sformatf("cached loop made %0d bus cycles", rate_ads));
        $display("RATE: %0d CLK for 1000 cached loop passes, %0d bus cycles", rate_clocks, rate_ads);
        $display("PASS: pins, %s, %s, id %h: %0d clocks, %0d SMM entries",
                 WRITE_BACK ? "write-back" : "write-through", TRIPLED ? "3x" : "4x",
                 dut.unit.cpu_id, cycle, n_smm);
        $finish;
    end
endmodule
