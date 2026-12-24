// Self-checking test of 43205 error reporting, recovery, bus switching, shadowing and
// checking. Two memory modules, each a master/checker pair with one board, connect to
// buses 0 and 2. The BIUs are modelled: they send requests, repeat reports (MERL and
// BERL, 172487-001 pp.7-6 to 7-9) and retry accesses, writes first (p.8-4).
//
// What a report does comes from ic_error_types.tsv, ic_bus_transitions.tsv and
// ic_bus_states.tsv. The state of every component is compared with the model in each clock.

/* verilator lint_off DECLFILENAME */
/* verilator lint_off BLKSEQ */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PINCONNECTEMPTY */
module tb_memory_board (
    input  logic        clk, ras, we, dein, slad_oe,
    input  logic [19:0] slad_out, flip,
    output logic [19:0] slad_in
);
    logic [39:0] mem [1 << 16];
    logic [15:0] cell_addr;
    logic [19:0] first_half;
    logic        ras_q = 0, dein_q = 0;
    always_comb slad_in = (dein && ras_q)
        ? (dein_q ? mem[cell_addr][19:0] : mem[cell_addr][39:20]) ^ flip : 20'hFFFFF;
    always @(posedge clk) begin
        ras_q <= ras;
        dein_q <= dein;
        first_half <= slad_out;
        if (ras && !ras_q) cell_addr <= slad_out[15:0];
        if (we && slad_oe) mem[cell_addr] <= {first_half, slad_out};
    end
endmodule

module tb_intel_43205_recovery;

    logic clk = 0;
    always #5 clk <= !clk;
    longint cycle = 0;
    int checks = 0, failures = 0;
    string phase_name = "start";
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 15) $display("FAIL at clock %0d (%s): %s", cycle, phase_name, what);
        end
    endtask

    // ------------------------------------------------------------- the wires
    // Bus index b carries bus ID 2*b. Module index m; component index k: 0 master.
    logic        init = 0, d1 = 0, d2 = 0;
    logic        params = 0;               // the board drives the INIT parameters
    logic [15:0] init_macd [2];
    logic [19:0] init_slad [2];
    logic [15:0] macd [2], biu_macd [2];
    logic [2:0]  ctl [2], biu_ctl [2];
    logic [1:0]  chk [2], biu_chk [2], flip_chk [2];
    logic        rq [2], biu_line [2];
    logic [1:0]  berl [2], line_low [2], line_high [2], line_flip [2];
    logic        berl_raw [2];
    logic        role_pin [2][2];

    logic [15:0] c_macd [2][2];
    logic [2:0]  c_ctl [2][2];
    logic [1:0]  c_chk [2][2];
    logic        c_out [2][2], c_berl [2][2], c_sel [2][2], c_bchk [2][2], c_master [2][2];
    logic [19:0] c_slad [2][2];
    logic        c_oe [2][2];
    logic [3:0]  c_array [2][2];
    logic [1:0]  c_phase [2][2];           // quiet, waiting or window
    logic [1:0]  c_depth [2][2], c_grants [2][2];
    logic [3:0]  c_state [2][2];
    logic        c_on [2][2], c_married [2][2], c_lock [2][2];
    logic [15:0] c_log [2][2];
    logic [2:0]  c_busid [2][2];

    logic        c_clear [2];              // Clear Memory is running
    logic        c_reading [2];            // an access to the array is running
    logic        sel_ok [2], held_sel [2]; // buffers enabled, bus last agreed on
    logic        drives [2];               // module m drives its bus
    logic [19:0] slad_pins [2], board_in [2], ecc_flip [2];
    logic [19:0] break_slad [2];
    logic [3:0]  array_pins [2], break_array [2];
    logic        break_loop [2], break_mbout [2];
    logic [15:0] break_macd [2];
    logic [4:0]  break_side [2];           // CHK, CTL
    logic        misread [2];              // a module has seen a broken CTL
    logic [1:0]  sent [2];                 // components that have pulled BERL
    logic [19:0] fake_slad [2];            // seen by the MCUs, not by the board
    logic        fix_loop [2], fake_mbout [2];
    int          drv [2];                  // which component is the master

    function automatic logic [1:0] parity(input logic [15:0] d, input logic [2:0] c);
        int odd, even;
        odd = int'(c[1]);
        even = int'(c[2]) + int'(c[0]);
        for (int i = 0; i < 16; i++) if (i % 2 == 1) odd += int'(d[i]); else even += int'(d[i]);
        parity = {odd % 2 == 1, even % 2 == 0};
    endfunction

    always_comb begin
        for (int m = 0; m < 2; m++) begin
            drv[m]    = c_master[m][0] ? 0 : 1;
            sel_ok[m] = c_sel[m][0] == c_sel[m][1];
            drives[m] = c_out[m][drv[m]] && !init;
        end
        for (int b = 0; b < 2; b++) begin
            macd[b] = biu_macd[b];
            ctl[b]  = biu_ctl[b];
            chk[b]  = biu_chk[b];
            berl_raw[b] = biu_line[b];
            for (int m = 0; m < 2; m++) begin
                if (drives[m] && sel_ok[m] && c_sel[m][0] == b[0]) begin
                    macd[b] &= c_macd[m][drv[m]];
                    ctl[b]  &= c_ctl[m][drv[m]];
                    chk[b]  = c_chk[m][drv[m]];
                end
                if ((sel_ok[m] ? c_sel[m][0] : held_sel[m]) == b[0])
                    berl_raw[b] |= c_berl[m][0] || c_berl[m][1];
            end
            chk[b] ^= flip_chk[b];
            berl[b] = (({2{berl_raw[b]}} ^ line_flip[b]) | line_low[b]) & ~line_high[b];
        end
    end
    always @(posedge clk) for (int m = 0; m < 2; m++) if (sel_ok[m]) held_sel[m] <= c_sel[m][0];

    for (genvar m = 0; m < 2; m++) begin : module_
        assign slad_pins[m]  = params ? init_slad[m]
                             : (c_oe[m][drv[m]] ? c_slad[m][drv[m]] : board_in[m]) ^ break_slad[m];
        assign array_pins[m] = c_array[m][drv[m]] ^ break_array[m];
        logic s;                           // bus of this module
        assign s = sel_ok[m] ? c_sel[m][0] : held_sel[m];
        logic [15:0] pin_macd;
        logic [2:0]  pin_ctl;
        logic [1:0]  pin_chk;
        assign pin_macd = init ? init_macd[m] : sel_ok[m] ? macd[s] ^ break_macd[m] : 16'hFFFF;
        assign pin_ctl  = init ? 3'b111 : sel_ok[m] ? ctl[s] ^ break_side[m][2:0] : 3'b111;
        assign pin_chk  = init ? parity(init_macd[m], 3'b111) : sel_ok[m] ? chk[s] ^ break_side[m][4:3] : 2'b11;
        for (genvar k = 0; k < 2; k++) begin : part
            intel_43205_core mcu (
                .clk, .init_i(init), .init_d1_i(d1), .init_d2_i(d2), .macd_i(pin_macd),
                .ctl_i(pin_ctl), .chk_i(pin_chk), .rq_i(rq[s] && sel_ok[m]), .cont_i(1'b0),
                .macd_o(c_macd[m][k]), .ctl_o(c_ctl[m][k]), .chk_o(c_chk[m][k]),
                .mbout_o(c_out[m][k]), .slad_i(slad_pins[m] ^ fake_slad[m]), .slad_o(c_slad[m][k]),
                .slad_oe_o(c_oe[m][k]), .ras_o(c_array[m][k][3]), .we_o(c_array[m][k][2]),
                .dein_o(c_array[m][k][1]), .dein_next_o(), .refresh_o(c_array[m][k][0]), .berl_i(berl[s]),
                .berlout_o(c_berl[m][k]), .bussel_o(c_sel[m][k]), .bchk_o(c_bchk[m][k]),
                .bchkin_i(init ? role_pin[m][k] : c_bchk[m][drv[m]] ^ ((!sel_ok[m] && !fix_loop[m]) || break_loop[m])),
                .master_o(c_master[m][k]), .mbout_i(c_out[m][drv[m]] ^ break_mbout[m] ^ fake_mbout[m]),
                .ras_i(array_pins[m][3]), .we_i(array_pins[m][2]), .dein_i(array_pins[m][1]),
                .refresh_i(array_pins[m][0]));
            // INIT waits for the end of a storage cycle (p.C-25).
            always @(posedge clk) if (init && cycle > 40) check(!(mcu.init && mcu.storage_busy), "INIT cuts a storage cycle");
            assign c_phase[m][k]   = {mcu.quiet, mcu.u_errors.phase[1]};
            assign c_depth[m][k]   = mcu.u_bus.u_monitor.depth;
            assign c_grants[m][k]  = mcu.u_bus.u_monitor.grants;
            assign c_state[m][k]   = mcu.bus_state;
            assign c_on[m][k]      = mcu.mem_enabled;
            assign c_married[m][k] = mcu.married;
            assign c_busid[m][k]   = mcu.bus_id;
            assign c_lock[m][k]    = mcu.u_bus.lock_final;
            assign c_log[m][k]     = {mcu.u_regs.log_permanent, mcu.u_regs.log_count, mcu.log_last};
        end
        assign c_clear[m] = part[0].mcu.u_refresh.clear_busy_o;
        assign c_reading[m] = part[0].mcu.u_bus.ex_state == 3'd2;
        tb_memory_board board (.clk, .ras(array_pins[m][3]), .we(array_pins[m][2]),
            .dein(array_pins[m][1]), .slad_oe(c_oe[m][drv[m]]), .slad_out(slad_pins[m]),
            .flip(ecc_flip[m]), .slad_in(board_in[m]));
    end

    // ---------------------------------------------------------------- tables
    function automatic string field(input string line, input int n);
        int from, k;
        from = 0;
        k = 0;
        for (int i = 0; i <= line.len(); i++) begin
            if (i == line.len() || line.getc(i) == 8'h09 || line.getc(i) == 8'h0A) begin
                if (k == n) return line.substr(from, i - 1);
                k++;
                from = i + 1;
            end
        end
        return "";
    endfunction
    function automatic logic [3:0] bits(input string s);
        for (int i = 0; i < 4; i++) bits[3 - i] = s.getc(i) == "1";
    endfunction

    logic   area_bus [16], area_module [16], can_repeat [16], at_once [16];
    string  type_name [16];
    int     rows_sw = 0;
    logic [3:0] sw_from [64], sw_to [64];
    string  sw_cond [64];
    logic   uses_backup [16];
    logic [3:0] of_figure [16];            // register code of a figure code

    task automatic load_tables(input string dir);
        int fd, n;
        string line, area;
        fd = $fopen({dir, "/ic_error_types.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open ic_error_types.tsv");
        n = 0;
        while ($fgets(line, fd) != 0) if (line.getc(0) != "#" && line.substr(0, 3) != "code") begin
            int c;
            c = field(line, 0).atoi();
            area = field(line, 4);
            type_name[c]   = field(line, 1);
            area_bus[c]    = area == "bus" || area == "bus+module";
            area_module[c] = area == "module" || area == "bus+module";
            can_repeat[c]  = field(line, 6) != "n/a";
            at_once[c]     = field(line, 5) == "always permanent";
            n++;
        end
        $fclose(fd);
        if (n != 16) $fatal(1, "expected 16 report types, got %0d", n);
        fd = $fopen({dir, "/ic_bus_states.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open ic_bus_states.tsv");
        n = 0;
        while ($fgets(line, fd) != 0) if (line.getc(0) >= "0" && line.getc(0) <= "9") begin
            of_figure[bits(field(line, 2))]   = bits(field(line, 1));
            uses_backup[bits(field(line, 1))] = field(line, 4).substr(0, 5) == "back-u";
            n++;
        end
        $fclose(fd);
        if (n != 7) $fatal(1, "expected 7 bus states, got %0d", n);
        fd = $fopen({dir, "/ic_bus_transitions.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open ic_bus_transitions.tsv");
        while ($fgets(line, fd) != 0) if (line.substr(0, 2) == "F-2") begin
            sw_from[rows_sw] = of_figure[bits(field(line, 1))];
            sw_to[rows_sw]   = of_figure[bits(field(line, 2))];
            sw_cond[rows_sw] = field(line, 3);
            // Ledger J1: this entry needs a partner bus.
            if (field(line, 1) == "0000" && field(line, 2) == "0010") sw_cond[rows_sw] = "AN & PAIR";
            rows_sw++;
        end
        $fclose(fd);
        if (rows_sw != 26) $fatal(1, "expected 26 transitions in Figure F-2, got %0d", rows_sw);
    endtask

    // Events: "AN" and "AB" name the bus that the attach comes FROM, as in F-2 (J2).
    int used_row [64];
    function automatic logic [3:0] switched(input logic [3:0] s, input string ev,
                                            input logic four, input logic red);
        switched = s;
        for (int r = 0; r < rows_sw; r++) if (sw_from[r] == s) begin
            string c, t;
            logic ok;
            int from;
            c = {sw_cond[r], " "};
            ok = 1;
            from = 0;
            for (int i = 0; i < c.len(); i++) if (c.getc(i) == " " || c.getc(i) == "&") begin
                t = c.substr(from, i - 1);
                from = i + 1;
                if (i == 0 || t.len() == 0) continue;
                case (t)
                    "4WAY": ok &= four;
                    "!4WAY": ok &= !four;
                    "RED": ok &= red;
                    "SPARE": ok = 0;
                    "!SPARE", "|": ;
                    "PAIR": ok &= four || red;
                    "(4WAY": begin ok &= four || !red; end
                    "!RED)": ;
                    default: ok &= t == ev;
                endcase
            end
            if (ok) begin switched = sw_to[r]; used_row[r]++; end
        end
    endfunction

    // -------------------------------------------------------------- requests
    typedef enum int {Rd, RmwRd, Wr, RmwWr, RegRd, RegWr, Force} op_e;
    typedef struct {
        op_e          op;
        logic [23:0]  addr;
        int           bytes;
        logic [127:0] data;
        logic [127:0] got;
        logic         locked, failed;
        int           target;              // module that must answer; 2: nobody
    } req_t;
    localparam int Procs = 4;
    typedef enum int {PIdle, PWant, PBusy, PDone} proc_e;
    req_t   q [Procs];
    proc_e  ps [Procs];
    int     half [Procs];                  // 1: the write of an RMW pair comes next
    logic   traffic = 0, no_rmw = 0;

    // Bus model
    typedef struct { int p; int age; int mod; } fin_t;
    int     want [2][$], gq [2][$], pipe [2][$];
    fin_t   fin [2][$];
    int     frame [2], pos [2], rep_p [2], rep_mod [2];
    logic   in_rep [2];
    int     tx_p [2], tx_pos [2], tx_total [2];
    logic   tx_on [2];
    int     ptimer [2];
    localparam int Limit = 128;

    // Recovery model, for each bus. 0 run, 1 report, 2 wait, 3 window
    int         ph [2], left [2];
    // The window runs on while a report comes in: a repeat counts if it is complete by
    // the last clock (US 4,503,535 Figures 5 and 6; US 4,438,494; 43204 ledger J24).
    logic       from_window [2];
    int         past_end [2];              // clocks since the window ran out in a report
    int         n_edge [4];                // reports ending 1 before, at, 1 and 2 after the end
    logic [15:0] mlog [2][2];              // of module m, component k
    logic [3:0] bstate [2];
    logic       on [2], failed [2], married [2], isolated [2], shadow [2], four [2];
    logic       red = 1, no_recovery = 0;
    logic [2:0] idbus [2];
    logic [5:0] idmod [2], spouse [2];
    int         turn = 0, at [2];          // at: bus of each module in this clock
    logic [31:0] mm [2][256];              // test region of each module
    logic       lock [2];
    logic [23:0] base [2];
    int n_reports = 0, n_perm = 0, n_retry = 0, n_final = 0, n_cut = 0, n_locked = 0, n_expired = 0,
        n_lost_reply = 0, n_type [16], n_turns [2];
    logic       cleared = 0, log_check = 1, verbose = 0;
    longint     fault_at = 0;              // clock of the last fault, for the report delay
    int         last_report_delay = 0;
    logic [13:0] last_first;               // latest first report and its bus
    int         last_first_bus = 0, n_first = 0;

    function automatic int bus_of(input int m);
        if (m == 2) return 0;
        return int'(idbus[m][1] ^ uses_backup[bstate[m]]);
    endfunction
    function automatic logic is_mem(input req_t r);
        return r.op != RegRd && r.op != RegWr;
    endfunction
    function automatic logic is_write(input req_t r);
        return r.op == Wr || r.op == RmwWr || r.op == RegWr || r.op == Force;
    endfunction
    function automatic int words(input req_t r);
        return (r.bytes + 1) / 2;
    endfunction
    function automatic logic [15:0] req_word(input req_t r, input int n);
        logic [3:0] l, code;
        l = 4'(r.bytes - 1);
        case (r.op)
            Rd: code = 4'b0000;
            RmwRd: code = 4'b0001;
            Wr: code = 4'b0010;
            RmwWr: code = 4'b0011;
            RegRd: code = 4'b0100;
            RegWr: code = 4'b0101;
            default: code = 4'b1010;
        endcase
        if (n == 0) return {code, l, r.addr[23:16]};
        if (n == 1) return r.addr[15:0];
        return r.data[16*(n - 2) +: 16];
    endfunction

    // Carry out request p for good, and compare its reply.
    task automatic commit(input int p);
        int w0, m;
        logic [127:0] exp;
        logic [31:0] w;
        m = q[p].target;
        n_final++;
        ps[p] = PDone;
        if (!is_mem(q[p]) || m == 2) return;
        w0 = int'(q[p].addr[9:0]);
        exp = '1;
        case (q[p].op)
            Rd, RmwRd: begin
                if (q[p].op == RmwRd) begin
                    check(q[p].locked == lock[m], "lock state seen by a read-modify-write");
                    if (q[p].locked) begin n_locked++; return; end
                    lock[m] = 1;
                end
                for (int i = 0; i < q[p].bytes; i++) begin
                    w = mm[m][((w0 + i) / 4) % 256];
                    exp[8*i +: 8] = w[8*((w0 + i) % 4) +: 8];
                end
                check(q[p].got == exp, $sformatf("read data %h, not %h", q[p].got, exp));
            end
            default: begin
                if (q[p].op == RmwWr) lock[m] = 0;
                for (int i = 0; i < q[p].bytes; i++)
                    mm[m][((w0 + i) / 4) % 256][8*((w0 + i) % 4) +: 8] = q[p].data[8*i +: 8];
            end
        endcase
    endtask

    // ------------------------------------------------------- report network
    // Independent bit-level decoder of each BERL, and the BIUs' senders.
    int          dec [2];                  // 0 idle, 1 one start bit, 2.. fields, 99 stuck
    logic [14:0] bits_in [2];
    logic [16:0] out_bits [2];
    int          out_n [2];
    logic [13:0] merl_msg;
    int          merl = 0;                 // clocks until the MERL message is complete
    logic        due [2];                  // the BIUs of bus b must send the last message
    logic        inject_on [2];
    logic [12:0] inject_msg [2];
    logic        spoil_final = 0;

    function automatic logic [16:0] message(input logic s, input logic [12:0] f);
        logic [15:0] x;
        x = {2'b10, s, f};
        return {x, 1'($countones(x) % 2)};
    endfunction

    // The last message has ended on bus b: every node acts by itself (pp.8-6 to 8-9).
    task automatic apply(input int b, input logic [12:0] f);
        logic [3:0] t, prev_state;
        logic perm, act;
        logic [15:0] old;
        t = f[12:9];
        n_reports++;
        n_type[t]++;
        if (verbose) $display("%0d: bus %0d report %s bus %0d module %0d", cycle, b, type_name[t], f[8:6], f[5:0]);
        for (int m = 0; m < 2; m++) if (at[m] == b) begin
            old = mlog[m][0];
            perm = at_once[t]
                 || (from_window[b] && can_repeat[t] && (area_bus[t] || area_module[t]) && old[12:9] == t
                     && (!area_bus[t] || old[8:6] == f[8:6]) && (!area_module[t] || old[5:0] == f[5:0]));
            if (perm) n_perm++;
            for (int k = 0; k < 2; k++) begin
                old = mlog[m][k];
                if (type_name[t] == "Interchange") mlog[m][k] = {1'b1, 2'd0, f};
                else mlog[m][k] = {perm || (old[15] && old[14:13] != 0),
                                   old[14:13] == 3 ? 2'd3 : old[14:13] + 2'd1, f};
            end
            act = !no_recovery;
            if (act && perm && area_module[t] && f[5:0] == idmod[m]) begin
                on[m] = 0;
                failed[m] = 1;
            end
            if (act && perm && area_module[t] && married[m] && f[5:0] == spouse[m]) married[m] = 0;
            prev_state = bstate[m];
            if (!failed[m]) begin
                string from;
                from = f[7] == idbus[m][1] ? "N" : "B";
                if (f[8] == idbus[m][2] && f[6] == idbus[m][0] && act) begin
                    if (perm && area_bus[t]) bstate[m] = switched(prev_state, {"D", from}, four[m], red);
                    if (type_name[t] == "Detach") bstate[m] = switched(prev_state, {"D", from}, four[m], red);
                    if (type_name[t] == "Attach") bstate[m] = switched(prev_state, {"A", from}, four[m], red);
                end
                if (type_name[t] == "Interchange") bstate[m] = switched(prev_state, "I", four[m], red);
            end else if (act && ((perm && area_bus[t]) || type_name[t] == "Detach")
                         && f[8:6] == {1'b0, b[0], 1'b0}) isolated[m] = 1;
        end
    endtask

    // Everything open on bus b goes back to its processor.
    task automatic cut(input int b);
        if (frame[b] != 0) n_cut++;
        foreach (fin[b][i]) begin
            ps[fin[b][i].p] = PWant;
            n_lost_reply++;
        end
        foreach (pipe[b][i]) ps[pipe[b][i]] = PWant;
        foreach (gq[b][i]) ps[gq[b][i]] = PWant;
        if (in_rep[b] && frame[b] != 0) ps[rep_p[b]] = PWant;
        n_retry += fin[b].size() + pipe[b].size();
        fin[b].delete();
        pipe[b].delete();
        gq[b].delete();
        want[b].delete();
        frame[b] = 0;
        tx_on[b] = 0;
        rq[b] <= 0;
        biu_macd[b] <= '1;
        biu_ctl[b] <= '1;
        biu_chk[b] <= 2'b11;
    endtask

    // Requests of a restarted bus: writes first, then reads (p.8-4).
    task automatic refill(input int b);
        want[b].delete();
        for (int pass = 0; pass < 2; pass++) for (int i = 0; i < Procs; i++) begin
            automatic int p = (i + int'(cycle % Procs)) % Procs;
            if (ps[p] == PWant && bus_of(q[p].target) == b && is_write(q[p]) == (pass == 0))
                want[b].push_back(p);
        end
    endtask

    function automatic logic [2:0] tx_code(input int b, input int n);
        if (n == tx_total[b] - 2) return 3'b000;
        return 3'b001;                     // the last clock too (p.F-5)
    endfunction

    // ------------------------------------------------------------- one clock
    always @(posedge clk) begin
        cycle <= cycle + 1;
        for (int m = 0; m < 2; m++) at[m] = bus_of(m);
        for (int m = 0; m < 2; m++) for (int k = 0; k < 2; k++) if (c_berl[m][k]) sent[m][k] = 1;
        if (init) begin
            for (int b = 0; b < 2; b++) begin
                cut(b);
                ph[b] = 0;
                dec[b] = 0;
                out_n[b] = 0;
                due[b] = 0;
                biu_line[b] <= 0;
                ptimer[b] = Limit;
            end
            merl = 0;
            turn = 0;
        end else begin
            for (int m = 0; m < 2; m++) for (int k = 0; k < 2; k++) begin
                automatic int b = bus_of(m);
                check(c_phase[m][k] == {ph[b] == 1 || ph[b] == 2, ph[b] >= 2}, "recovery phase");
                check(c_state[m][k] == bstate[m], $sformatf("bus state %b, not %b", c_state[m][k], bstate[m]));
                check(c_on[m][k] == on[m], "Memory Enabled");
                check(c_married[m][k] == married[m], "Married");
                check(c_busid[m][k] == idbus[m], "bus ID");
                check(c_sel[m][k] == b[0] || !sel_ok[m], "BUSSEL");
                if (log_check) check(c_log[m][k] == mlog[m][k],
                                     $sformatf("log %h, not %h", c_log[m][k], mlog[m][k]));
                if (ph[b] == 0 || ph[b] == 3)
                    check(!sel_ok[m] || misread[m] || (c_depth[m][k] == 2'(pipe[b].size())
                                         && c_grants[m][k] == 2'(gq[b].size())), "record of the bus");
                check(!(drives[m] && (ph[b] == 1 || ph[b] == 2)), "nothing is sent during recovery");
            end

            for (int m = 0; m < 2; m++) misread[m] = break_side[m] != 0 || (misread[m] && ph[bus_of(m)] != 1);

            // ---- error report lines
            for (int b = 0; b < 2; b++) begin
                automatic logic x = berl_raw[b], started = 0, ended = 0;
                case (dec[b])
                    0:  if (x) dec[b] = 1;
                    1:  begin dec[b] = x ? 99 : 2; started = !x; end
                    99: if (!x) dec[b] = 0;
                    default: begin
                        bits_in[b] = {bits_in[b][13:0], x};
                        dec[b]++;
                        if (dec[b] == 17) begin ended = 1; dec[b] = 0; end
                    end
                endcase
                // ---- the bus stops
                if (started && (ph[b] == 0 || ph[b] == 3)) begin
                    from_window[b] = ph[b] == 3;
                    ph[b] = 1;
                    cut(b);
                    last_report_delay = int'(cycle - fault_at) - 1;
                end
                if (ended) begin
                    check($countones(bits_in[b]) % 2 == 1, "parity of a report");
                    if (!bits_in[b][14]) begin
                        n_first++;
                        last_first = bits_in[b][14:1];
                        last_first_bus = b;
                        // MERL: the first to arrive goes on; at the same time, the higher.
                        if (merl == 0 && !due[0] && !due[1]) begin
                            merl_msg = bits_in[b][14:1];
                            merl = 18;
                        end else if (merl == 18 && bits_in[b][13:1] > merl_msg[12:0])
                            merl_msg = bits_in[b][14:1];
                    end else begin
                        check(ph[b] == 1, "last message ends the reporting phase");
                        if (from_window[b] && left[b] <= 2) n_edge[2 - left[b]]++;
                        if (past_end[b] == 1 || past_end[b] == 2) n_edge[1 + past_end[b]]++;
                        past_end[b] = 0;
                        apply(b, spoil_final ? {4'd10, 3'(2 * b), idmod[b]} : bits_in[b][13:1]);
                        ph[b] = 2;
                        left[b] = Limit + 1;
                    end
                end
                if (ph[b] == 1 && past_end[b] != 0) past_end[b]++;
                if (ph[b] == 1 && from_window[b]) begin
                    left[b]--;
                    if (left[b] == 0) begin from_window[b] = 0; past_end[b] = 1; end
                end
                if (ph[b] >= 2) begin
                    left[b]--;
                    if (left[b] == 0) begin
                        if (ph[b] == 2) begin
                            ph[b] = 3;
                            left[b] = Limit;
                            turn = 0;
                            refill(b);
                        end else begin
                            ph[b] = 0;
                            ptimer[b] = Limit + 1;
                        end
                    end
                end
            end
            if (merl > 0) begin
                merl--;
                if (merl == 0) begin due[0] = 1; due[1] = 1; end
            end
            for (int b = 0; b < 2; b++) begin
                // A sender stops when it sends 0 and reads 1.
                if (out_n[b] > 0) begin
                    if (!biu_line[b] && berl_raw[b] && out_n[b] < 16) out_n[b] = 0;
                    else out_n[b]--;
                end
                if (out_n[b] == 0 && dec[b] == 0 && !berl_raw[b]) begin
                    if (due[b]) begin
                        out_bits[b] = message(1, merl_msg[12:0]);
                        out_n[b] = 17;
                        due[b] = 0;
                    end else if (inject_on[b] && (ph[b] == 0 || ph[b] == 3)) begin
                        out_bits[b] = message(0, inject_msg[b]);
                        out_n[b] = 17;
                    end
                end
                inject_on[b] = 0;
                biu_line[b] <= out_n[b] > 0 && out_bits[b][out_n[b] - 1];
            end

            // ---- memory bus
            for (int b = 0; b < 2; b++) if (ph[b] == 0 || ph[b] == 3) begin
                automatic int depth_now = pipe[b].size(), grants_now = gq[b].size();
                automatic logic popped = 0;
                automatic int n_drv = int'(tx_on[b]);
                for (int m = 0; m < 2; m++) if (drives[m] && bus_of(m) == b) n_drv++;
                check(n_drv <= 1, "one driver at a time");
                foreach (fin[b][i]) fin[b][i].age++;
                if (fin[b].size() > 0 && fin[b][0].age == 2) begin
                    commit(fin[b][0].p);
                    void'(fin[b].pop_front());
                end
                if (frame[b] == 0 && ctl[b] != 3'b111) begin
                    pos[b] = 0;
                    in_rep[b] = !tx_on[b];
                    if (tx_on[b]) begin
                        void'(gq[b].pop_front());
                        pipe[b].push_back(tx_p[b]);
                    end else if (depth_now == 0) begin
                        $fatal(1, "TEST FAILED: reply without a request at clock %0d", cycle);
                    end else begin
                        automatic int m;
                        popped = 1;
                        rep_p[b] = pipe[b].pop_front();
                        q[rep_p[b]].locked = 0;
                        q[rep_p[b]].got = '1;
                        // Who answers: a married pair takes turns with memory replies.
                        m = q[rep_p[b]].target;
                        if (married[0] && married[1] && is_mem(q[rep_p[b]])) begin
                            m = turn;
                            n_turns[m]++;
                            turn = 1 - turn;
                        end
                        rep_mod[b] = m;
                        check(m < 2 && drives[m & 1] && bus_of(m & 1) == b, "the right module answers");
                        if (ctl[b] == 3'b110) begin
                            check(q[rep_p[b]].op == RmwRd || is_write(q[rep_p[b]]), "kind of reply");
                            q[rep_p[b]].locked = q[rep_p[b]].op == RmwRd;
                            check(macd[b] == (q[rep_p[b]].op == RmwRd ? 16'hFFFC
                                              : q[rep_p[b]].op == RmwWr ? 16'hFFFE : 16'hFFFF), "acknowledge code");
                        end else check(!is_write(q[rep_p[b]]), "kind of reply");
                    end
                    frame[b] = ctl[b][0] ? 1 : 2;
                    if (in_rep[b] && ctl[b] != 3'b110) q[rep_p[b]].got[15:0] = macd[b];
                end else if (frame[b] != 0) begin
                    pos[b]++;
                    if (in_rep[b] && !q[rep_p[b]].locked && !is_write(q[rep_p[b]])
                        && pos[b] < words(q[rep_p[b]])) q[rep_p[b]].got[16*pos[b] +: 16] = macd[b];
                    if (frame[b] == 2) begin
                        frame[b] = 0;
                        if (in_rep[b]) begin
                            automatic fin_t f;
                            f.p = rep_p[b];
                            f.age = 0;
                            f.mod = rep_mod[b];
                            fin[b].push_back(f);
                        end
                    end else if (!ctl[b][0]) frame[b] = 2;
                end

                // ---- timeout, in normal operation only
                if (ph[b] == 0) begin
                    if (depth_now > 0 && ptimer[b] == 1 && !popped) begin
                        automatic int p = pipe[b].pop_front();
                        popped = 1;
                        n_expired++;
                        check(q[p].target == 2 || !on[q[p].target & 1], "only a dead module times out");
                        q[p].failed = 1;
                        ps[p] = PDone;
                    end
                    ptimer[b] = (ptimer[b] == Limit + 1) ? Limit
                              : (depth_now == 0 || popped) ? Limit : ptimer[b] - 1;
                end

                // ---- grants and sending
                if (rq[b]) begin gq[b].push_back(want[b][0]); void'(want[b].pop_front()); end
                rq[b] <= want[b].size() > 0 && gq[b].size() < 2 && $urandom_range(3) != 0;
                if (tx_on[b] && tx_pos[b] < tx_total[b]) begin
                    biu_macd[b] <= req_word(q[tx_p[b]], tx_pos[b]);
                    biu_ctl[b]  <= tx_code(b, tx_pos[b]);
                    biu_chk[b]  <= parity(req_word(q[tx_p[b]], tx_pos[b]), tx_code(b, tx_pos[b]));
                    tx_pos[b]++;
                end else begin
                    tx_on[b] = 0;
                    biu_macd[b] <= '1;
                    biu_ctl[b] <= '1;
                    biu_chk[b] <= 2'b11;
                    if (frame[b] == 0 && grants_now > 0 && depth_now < 3) begin
                        tx_p[b] = gq[b][0];
                        tx_on[b] = 1;
                        tx_total[b] = 2 + (is_write(q[tx_p[b]]) && q[tx_p[b]].op != Force
                                           ? words(q[tx_p[b]]) : 0);
                        biu_macd[b] <= req_word(q[tx_p[b]], 0);
                        biu_ctl[b]  <= tx_code(b, 0);
                        biu_chk[b]  <= parity(req_word(q[tx_p[b]], 0), tx_code(b, 0));
                        tx_pos[b] = 1;
                    end
                end
            end

            // ---- processors
            if (traffic) for (int p = 0; p < Procs; p++) begin
                if (ps[p] == PDone) begin
                    half[p] = int'(q[p].op == RmwRd && !q[p].locked);
                    ps[p] = PIdle;
                end
                if (ps[p] == PIdle && $urandom_range(7) == 0) new_access(p);
            end
        end
    end

    task automatic ask(input int p);
        automatic int b = bus_of(q[p].target);
        q[p].failed = 0;
        ps[p] = PWant;
        if (ph[b] == 0 || ph[b] == 3) want[b].push_back(p);
    endtask

    task automatic new_access(input int p);
        int k, m, o;
        k = $urandom_range(99);
        if (half[p] == 1) begin
            q[p].op = RmwWr;
            half[p] = 0;
        end else begin
            m = $urandom_range(1);
            q[p].op = k < 45 ? Rd : k < 85 || no_rmw ? Wr : RmwRd;
            q[p].bytes = 1 + $urandom_range(15);
            o = $urandom_range(1023);
            if (o + q[p].bytes > 1024) o = 1024 - q[p].bytes;
            q[p].target = married[0] ? 0 : m;
            q[p].addr = (married[0] ? base[0] : base[m]) + 24'(o);
        end
        q[p].data = {$urandom, $urandom, $urandom, $urandom};
        ask(p);
    endtask

    // -------------------------------------------------------------- stimulus
    task automatic tick(input int n);
        repeat (n) @(negedge clk);
        #1;
    endtask
    task automatic settle_down();
        logic busy;
        traffic = 0;
        do begin
            tick(1);
            busy = ph[0] != 0 || ph[1] != 0 || merl != 0 || due[0] || due[1] || dec[0] != 0 || dec[1] != 0;
            for (int p = 0; p < Procs; p++) begin
                if (ps[p] == PDone) begin
                    half[p] = int'(q[p].op == RmwRd && !q[p].locked && !q[p].failed);
                    ps[p] = PIdle;
                end
                if (ps[p] == PIdle && half[p] == 1) new_access(p);
                if (ps[p] != PIdle) busy = 1;
            end
        end while (busy);
        tick(3);
    endtask

    // One access by processor 0; wait for its end if so asked.
    task automatic one(input op_e op, input logic [23:0] a, input int bytes,
                       input logic [127:0] d, input int target);
        q[0].op = op; q[0].addr = a; q[0].bytes = bytes; q[0].data = d; q[0].target = target;
        ask(0);
        while (ps[0] != PDone) tick(1);
        ps[0] = PIdle;
    endtask
    function automatic logic [23:0] reg_addr(input int m, input logic [4:0] r);
        reg_addr = {3'b111, 6'b0, r, idbus[m], idmod[m], 1'b0};
    endfunction
    task automatic reg_write(input int m, input logic [4:0] r, input logic [15:0] v);
        one(RegWr, reg_addr(m, r), 2, 128'(v), m);
    endtask
    task automatic report_from_biu(input int b, input logic [3:0] t, input logic [2:0] bus,
                                   input logic [5:0] mod);
        inject_msg[b] = {t, bus, mod};
        inject_on[b] = 1;
    endtask
    // The report in progress is over, and the bus runs again.
    task automatic until_phase(input int b, input int p);
        while (ph[b] != p) tick(1);
    endtask

    // Start both modules. mate: a married pair on bus 0; else one on each bus.
    task automatic start_up(input logic mate, input logic is_red, input logic is_four,
                            input logic [15:0] diag);
        log_check = 0;
        traffic = 0;
        init = 1;
        if (failures > 200) $fatal(1, "TEST FAILED: too many failures");
        red = is_red;
        for (int p = 0; p < Procs; p++) begin ps[p] = PIdle; half[p] = 0; end
        for (int m = 0; m < 2; m++) begin
            idbus[m] = mate ? 3'd0 : 3'(2 * m);
            idmod[m] = 6'(20 + 13 * m);
            spouse[m] = 6'(20 + 13 * (1 - m));
            bstate[m] = is_red ? 4'b0101 : 4'b0000;
            {on[m], failed[m], married[m], isolated[m], shadow[m], four[m], lock[m]} = '0;
            base[m] = {mate ? 8'h30 : 8'h30 + 8'(m), 16'h2400};
            init_slad[m] = 0;
            init_macd[m] = 0;
        end
        no_recovery = 0;
        // A running storage cycle ends before INIT starts (p.C-25).
        tick(30);
        params = 1;
        for (int m = 0; m < 2; m++) begin
            // Good 256K RAMs, buffer check on, no array size; bit 16: redundant bus.
            init_slad[m] = {1'b0, 2'b11, is_red, 1'b1, 6'd0, 1'b0, ^idmod[m], idmod[m], 1'b0};
            init_macd[m] = {5'b0, idbus[m], 8'h00};
        end
        d1 = 1; tick(1); d1 = 0;
        for (int m = 0; m < 2; m++) begin init_slad[m] = 20'h00004; init_macd[m] = 0; end
        d2 = 1; tick(1); d2 = 0;
        tick(1);
        {params, init} = 2'b00;
        tick(2);
        // A module without a redundant bus must be attached first.
        if (!is_red) for (int m = 0; m < 2; m++) deposit_state(m, 4'b0001);
        // The arrays hold noise at power-on: clear them once, with reports off.
        for (int m = 0; m < 2; m++) reg_write(m, 5'h07, 16'h0020);
        if (!cleared) begin
            for (int m = 0; m < 2; m++) reg_write(m, 5'h18, 0);
            tick(20);
            while (c_clear[0] || c_clear[1]) tick(1);
            cleared = 1;
        end
        // The log keeps type and node through INIT. Interchange clears it (p.7-14).
        for (int m = 0; m < 2; m++) begin
            reg_write(m, 5'h0F, 16'(60 + 17 * m));
            reg_write(m, 5'h09, {base[m][23:16], base[m][23:16]});
            reg_write(m, 5'h05, 16'(spouse[m]));
            q[0].failed = 0;
            on[m] = 0;
        end
        for (int m = 0; m < 2; m++) begin
            automatic logic [15:0] v = {7'b0, is_four, 5'b10000, 1'b0, mate && m == 1, 1'b0};
            expect_state(m, v);
            if (mate) begin v[0] = 1; expect_state(m, v); end
        end
        turn = 0;
        for (int m = 0; m < 2; m++) reg_write(m, 5'h07, diag);
        report_from_biu(0, 4'd3, 3'd4, 6'd1);   // Interchange, twice: the bus state returns
        until_phase(0, 2);
        until_phase(1, 2);
        report_twice_guard();
        for (int m = 0; m < 2; m++) for (int k = 0; k < 2; k++) check(c_log[m][k][14:13] == 0, "log cleared");
        log_check = 1;
        // Fill the test region.
        for (int m = 0; m < (mate ? 1 : 2); m++) for (int w = 0; w < 256; w += 4)
            one(Wr, base[m] + 24'(4 * w), 16, {$urandom, $urandom, $urandom, $urandom}, m);
        if (mate) for (int w = 0; w < 256; w++) mm[1][w] = mm[0][w];
    endtask
    task automatic report_twice_guard();
        settle_down();
        report_from_biu(0, 4'd3, 3'd4, 6'd1);
        tick(3);
        settle_down();
    endtask
    // Write the State register; the model changes when the write is carried out.
    task automatic expect_state(input int m, input logic [15:0] v);
        fork
            reg_write(m, 5'h06, v);
            begin
                while (c_on[m][0] != v[7] || c_married[m][0] != v[0]) @(negedge clk);
                on[m] = v[7]; married[m] = v[0];
                shadow[m] = v[1]; four[m] = v[8];
            end
        join
    endtask
    // Put a bus state into both components while the buses are idle.
    task automatic deposit_state(input int m, input logic [3:0] s);
        if (m == 0) begin
            module_[0].part[0].mcu.u_regs.bus_state_o = s;
            module_[0].part[1].mcu.u_regs.bus_state_o = s;
        end else begin
            module_[1].part[0].mcu.u_regs.bus_state_o = s;
            module_[1].part[1].mcu.u_regs.bus_state_o = s;
        end
        bstate[m] = s;
    endtask

    task automatic compare_boards(input logic mate);
        logic [39:0] v;
        settle_down();
        tick(60);
        for (int m = 0; m < 2; m++) for (int w = 0; w < 256; w++) begin
            v = m == 0 ? module_[0].board.mem[16'h0900 + 16'(w)] : module_[1].board.mem[16'h0900 + 16'(w)];
            check(word_of(v) == mm[mate ? 0 : m][w], "array contents");
        end
    endtask
    // SLAD19:0 carries D31:12, then check bits, D11:0 and spare (ledger K6, K28).
    function automatic logic [31:0] word_of(input logic [39:0] v);
        word_of = {v[39:20], v[12:1]};
    endfunction

    // Random traffic with transient faults everywhere.
    task automatic storm(input int clocks, input logic mate, input logic doubles);
        longint stop_at;
        stop_at = cycle + longint'(clocks);
        traffic = 1;
        while (cycle < stop_at) begin
            automatic int b = $urandom_range(1), k = $urandom_range(5), m = $urandom_range(1);
            tick(1 + $urandom_range(500));
            if (ph[b] != 0 && k != 5) continue;
            case (k)
                0, 1: begin                // parity error on a bus
                    automatic logic mcu = (drives[0] && bus_of(0) == b) || (drives[1] && bus_of(1) == b)
                                        || (bus_of(0) != b && bus_of(1) != b);
                    flip_chk[b] = 2'(1 + $urandom_range(1));
                    // A BIU sees it too, and must if an MCU is driving.
                    if (mcu || $urandom_range(1) == 0) report_from_biu(b, 4'd8, 3'(2 * b), 6'd3);
                    tick(1);
                    flip_chk[b] = 0;
                end
                2: begin                   // one or two wrong bits from the array
                    automatic int i = $urandom_range(19);
                    while (!array_pins[m][1]) tick(1);
                    if (ph[0] != 0 || ph[1] != 0) continue;
                    ecc_flip[m] = 20'd1 << i;
                    if (doubles && $urandom_range(1) == 0) ecc_flip[m] |= 20'd1 << ((i + 7) % 20);
                    tick(1);
                    ecc_flip[m] = 0;
                end
                3: report_from_biu(b, 4'd9, 3'(2 * b), 6'd4);
                4: begin                   // two reports at once: the higher wins
                    report_from_biu(0, 4'(8 + $urandom_range(1)), 3'd0, 6'd5);
                    report_from_biu(1, 4'(8 + $urandom_range(1)), 3'd2, 6'd6);
                end
                default: begin             // one bad copy of a line is masked
                    automatic logic [1:0] copy = 2'(1 << $urandom_range(1));
                    while (dec[b] < 2) begin
                        // Idle: stuck at either level, over a message or part of it.
                        if (dec[b] == 0 && !berl_raw[b] && $urandom_range(99) == 0) break;
                        if (dec[b] == 0 && $urandom_range(199) == 0) report_from_biu(b, 4'd9, 3'(2 * b), 6'd7);
                        tick(1);
                    end
                    if (dec[b] >= 2) begin
                        tick($urandom_range(17 - dec[b] > 0 ? 16 - dec[b] : 0));
                        line_flip[b] = copy;
                        tick(1);
                        line_flip[b] = 0;
                    end else begin
                        if ($urandom_range(1) == 0) line_low[b] = copy; else line_high[b] = copy;
                        if ($urandom_range(1) == 0) report_from_biu(b, 4'd9, 3'(2 * b), 6'd8);
                        tick(2 + $urandom_range(40));
                        line_low[b] = 0;
                        line_high[b] = 0;
                    end
                end
            endcase
        end
        settle_down();
        compare_boards(mate);
    endtask

    // The report that module m sends, and what the logs show.
    task automatic expect_report(input int m, input string name, input int first_no);
        for (int i = 0; i < 400 && n_first == first_no; i++) tick(1);
        check(n_first == first_no + 1, {"a report is sent: ", name});
        check(type_name[last_first[12:9]] == name, {"type ", type_name[last_first[12:9]], ", not ", name});
        check(last_first[5:0] == idmod[m] && last_first[8:6] == 3'(2 * last_first_bus), "node ID in the report");
    endtask

    task automatic run_storm();
        int n0;
        phase_name = "storm";
        start_up(0, 1, 0, 16'h0200);
        storm(120_000, 0, 1);
        phase_name = "storm, married";
        start_up(1, 1, 0, 16'h0200);
        storm(120_000, 1, 0);
        check(n_turns[0] > 500 && n_turns[1] > 500, "both partners reply");
    endtask

    task automatic run_permanent(input int from_mode, input int to_mode);
        int n0;
        // ---- every report type, once, twice with a pause, twice in a row, and twice
        // in a row from different places
        phase_name = "permanent errors";
        for (int t = 5; t < 16; t++) for (int who = 0; who < 4; who++) for (int mode = from_mode; mode <= to_mode; mode++) begin
            automatic logic [2:0] bus = who[1] ? 3'd2 : 3'd0;
            automatic logic [5:0] mod;
            start_up(t[0], 1, who[0], mode == 2 && who == 3 ? 16'h0202 : 16'h0200);
            no_recovery = mode == 2 && who == 3;
            mod = who[0] ? idmod[0] : who[1] ? idmod[1] : 6'd2;
            report_from_biu(0, 4'(t), bus, mod);
            if (mode > 0) begin
                tick(40);
                until_phase(0, mode == 1 ? 0 : 3);
                until_phase(1, mode == 1 ? 0 : 3);
                tick(1 + $urandom_range(60));
                // Modes 3 and 4: the same type from another bus or another module.
                report_from_biu(1, 4'(t), mode == 3 ? bus ^ 3'd2 : bus, mode == 4 ? 6'd9 : mod);
            end
            tick(40);
            settle_down();
            // Whatever still works must answer.
            for (int m = 0; m < 2; m++) begin
                if (on[m] && bstate[m] != 0) one(Rd, base[m] + 24'(4 * t), 16, 0, m);
                one(RegRd, reg_addr(m, 5'h00), 2, 0, m);
                check(q[0].got[15:0] == mlog[m][0], "log read by software");
            end
        end

        for (int t = 5; t < 16; t++) check(n_type[t] > 0, {"type seen: ", type_name[t]});
    endtask

    task automatic run_switch();
        int n0;
        // ---- every state, event and configuration of the bus switch
        phase_name = "bus switch";
        for (int cfg = 0; cfg < 4; cfg++) begin
            start_up(0, cfg[0], cfg[1], 0);
            for (int s = 0; s < 16; s++) for (int ev = 0; ev < 5; ev++) begin
                automatic logic known = 0;
                for (int r = 0; r < rows_sw; r++) known |= sw_from[r] == 4'(s);
                if (!known) continue;
                for (int m = 0; m < 2; m++) deposit_state(m, 4'(s));
                tick(2);
                report_from_biu(ev % 2, ev == 0 ? 4'd3 : ev < 3 ? 4'd2 : 4'd1, 3'(ev % 2 * 2), 6'd2);
                tick(3);
                settle_down();
            end
        end

        for (int r = 0; r < rows_sw; r++) if (sw_cond[r].substr(sw_cond[r].len() - 7, sw_cond[r].len() - 1) != "& SPARE")
            check(used_row[r] > 0, {"transition used: ", sw_cond[r]});
    endtask

    task automatic run_commands();
        int n0;
        // ---- commands
        phase_name = "commands";
        for (int m = 0; m < 2; m++) begin
            automatic string names [5] = '{"Test Report", "Test Report", "Interchange", "Detach", "Attach"};
            automatic logic [4:0] cmd [5] = '{5'h1C, 5'h1C, 5'h1D, 5'h1E, 5'h1F};
            start_up(0, 1, 1, 0);
            // Data 0 is the checker, 1 the master. With one of them silenced, only the
            // other can be heard.
            for (int i = 0; i < 5; i++) begin
                n0 = n_first;
                sent[m] = 0;
                reg_write(m, cmd[i], 16'(i == 1));
                expect_report(m, names[i], n0);
                check(sent[m] == (i == 0 ? 2'b10 : i == 1 ? 2'b01 : 2'b11), "component that reports");
                check(last_first_bus == bus_of(m) || i > 1, "report on the bus in use");
                tick(40);
                settle_down();
            end
            n0 = n_first;
            one(RegRd, reg_addr(m, 5'h1B), 2, 0, m);
            expect_report(m, "No Error", n0);
            settle_down();
            // The same with one detector that does not trip: its pin shows exactly the
            // inverted value, or the outside logic does not break the BCHK loop.
            for (int i = 0; i < 4; i++) begin
                n0 = n_first;
                fork
                    one(RegRd, reg_addr(m, 5'h1B), 2, 0, m);
                    begin
                        automatic logic reply = 0;
                        while (!(m == 0 ? module_[0].part[0].mcu.test_run : module_[1].part[0].mcu.test_run)) @(posedge clk) #1;
                        case (i)
                            0: begin fake_slad[m] = 20'd1 << $urandom_range(19); @(posedge clk) #1; fake_slad[m] = 0; end
                            1: begin fix_loop[m] = 1; repeat (4) @(posedge clk); #1 fix_loop[m] = 0; end
                            default: begin
                                while (!drives[m]) @(posedge clk) #1;
                                if (i == 2) break_macd[m] = 16'd5 << $urandom_range(12);
                                else fake_mbout[m] = 1;
                                @(posedge clk) #1;
                                break_macd[m] = 0;
                                fake_mbout[m] = 0;
                            end
                        endcase
                    end
                join
                expect_report(m, "Module", n0);
                tick(60);
                settle_down();
            end
        end
        // Toggle: the acknowledge on the old bus, the report on the new one.
        start_up(0, 1, 1, 0);
        n0 = n_first;
        fork
            reg_write(0, 5'h17, 0);
            begin
                while (c_busid[0][0] == idbus[0]) @(posedge clk) #1;
                idbus[0][1] = !idbus[0][1];
            end
        join
        expect_report(0, "Toggle", n0);
        check(last_first_bus == 1, "Toggle reports on the new bus");
        settle_down();
        one(Rd, base[0] + 24'd40, 16, 0, 0);
    endtask

    task automatic run_checking();
        int n0;
        // ---- faults on the pins of a module, seen by its checker
        phase_name = "checking";
        for (int m = 0; m < 2; m++) for (int f = 0; f < 34; f++) begin
            automatic string want_name;
            automatic int p0;
            start_up(0, 1, 0, 16'h0210);
            traffic = 1;
            tick(100 + $urandom_range(200));
            n0 = n_first;
            if (f < 20) begin
                while (!c_oe[m][0]) tick(1);
                break_slad[m] = 20'd1 << f;
                want_name = "Unsafe Module";
            end else if (f < 24) begin
                break_array[m] = 4'd1 << (f - 20);
                want_name = "Unsafe Module";
            end else if (f == 24) begin
                break_mbout[m] = 1;
                want_name = "Bus/Module-High";
            end else if (f == 25) begin
                break_loop[m] = 1;
                want_name = "Module";
            end else if (f >= 29) begin
                while (!drives[m]) tick(1);
                break_side[m] = 5'd1 << (f - 29);   // parity is bad too, but Module is higher
                want_name = "Module";
            end else begin
                while (!drives[m]) tick(1);
                break_macd[m] = 16'd5 << (5 * (f - 26));  // two bits: the parity stays good
                want_name = "Module";
            end
            traffic = 0;
            tick(1);
            {break_slad[m], break_array[m], break_mbout[m], break_loop[m], break_macd[m], break_side[m]} = '0;
            p0 = n_perm;
            expect_report(m, want_name, n0);
            tick(40);
            until_phase(0, 2);
            check((n_perm > p0) == (f < 24) && on[m] == (f >= 24), "only array damage is permanent at once");
            // The write may have damaged the array of a failed module: do not compare it.
            until_phase(0, 0);
            until_phase(1, 0);
            tick(400);
            settle_down();
            one(RegRd, reg_addr(m, 5'h00), 2, 0, m);
            check(q[0].got[15:0] == mlog[m][0], "a failed module still answers register reads");
        end
    endtask

    task automatic run_lines();
        int n0;
        // ---- roles: swapped by Diagnostic bit 2
        phase_name = "roles";
        start_up(0, 1, 0, 16'h0204);
        check(!c_master[0][0] && c_master[0][1] && !c_master[1][0] && c_master[1][1], "roles are swapped");
        traffic = 1;
        tick(3000);
        compare_boards(0);

        // ---- the error report lines themselves
        phase_name = "report lines";
        for (int m = 0; m < 2; m++) for (int f = 0; f < 5; f++) begin
            start_up(1, 1, 0, 16'h0200);
            case (f)
                0: line_low[0] = 2'(1 << m);
                1: line_high[0] = 2'(1 << m);
                default: ;
            endcase
            tick(5);
            if (f < 2) begin
                traffic = 1;
                tick(200);
                report_from_biu(0, 4'd9, 3'd0, 6'd4);
                tick(100);
                settle_down();
                line_low[0] = 0; line_high[0] = 0;
                tick(5);
            end
            // Both copies of the first message bad: harmless now, reported in the window.
            if (f == 2) begin
                report_from_biu(0, 4'd9, 3'd0, 6'd4);
                tick(8);
                line_flip[0] = 2'b11; tick(1); line_flip[0] = 0;
                n0 = n_first;
                until_phase(0, 2);
                until_phase(0, 3);
                n0 = n_first;
                expect_report(1, "Bus/Module-High", n0);
                settle_down();
            end
        end

        // One copy joins a message late and is still high when the good copy ends.
        phase_name = "late copy";
        for (int i = 0; i < 8; i++) begin
            start_up(1, 1, 0, 16'h0200);
            line_high[0] = 2'(1 << i % 2);
            report_from_biu(0, 4'd9, 3'd0, 6'(2 + i));
            while (dec[0] != 5 + i / 2) tick(1);
            line_high[0] = 0;
            while (dec[0] != 16) tick(1);
            line_low[0] = 2'(1 << i % 2);
            tick(2);
            line_low[0] = 0;
            settle_down();
        end

        // The last message is bad on both copies: No Error is logged, and then every
        // node reports the line. With the sequence bit itself (i = 2) wrong, a bus that
        // had no first message could not tell the two apart (K48).
        phase_name = "bad last message";
        for (int i = 3; i < 17; i++) begin
            start_up(0, 1, 0, 16'h0200);
            report_from_biu(0, 4'd9, 3'd0, 6'd4);
            n0 = n_first;
            while (n_first == n0) tick(1);
            n0 = n_first;
            spoil_final = 1;
            while (dec[0] != i || dec[1] != i) tick(1);
            for (int b = 0; b < 2; b++) line_flip[b] = 2'b11;
            tick(1);
            for (int b = 0; b < 2; b++) line_flip[b] = 0;
            until_phase(0, 2);
            spoil_final = 0;
            until_phase(0, 3);
            for (int j = 0; j < 100 && n_first < n0 + 2; j++) tick(1);
            check(n_first == n0 + 2 && type_name[last_first[12:9]] == "Bus/Module-High", "bad line reported");
            settle_down();
        end

        // ---- array damage found while a report is on its way
        phase_name = "damage during recovery";
        for (int m = 0; m < 2; m++) for (int p = 1; p < 3; p++) begin
            start_up(0, 1, 0, 16'h0200);
            report_from_biu(m, 4'd9, 3'(2 * m), 6'd4);
            until_phase(m, p);
            tick(3);
            n0 = n_first;
            if (p == 1) while (dec[m] != 0) begin tick(1); n0 = n_first; end
            break_array[m] = 4'b1000;
            tick(1);
            break_array[m] = 0;
            until_phase(m, 3);
            expect_report(m, "Unsafe Module", n0);
            settle_down();
            check(!on[m], "damage removes the module");
        end

        // ---- a failed module reports every error as Bus/Module-Low, and nothing once
        // its bus has failed too (Table 7-2)
        phase_name = "failed module";
        for (int m = 0; m < 2; m++) begin
            start_up(0, 1, 0, 16'h0200);
            report_from_biu(m, 4'd13, 3'(2 * m), idmod[m]);
            tick(40);
            until_phase(m, 0);
            check(!on[m], "Unsafe Module is permanent");
            for (int i = 0; i < 2; i++) begin
                n0 = n_first;
                break_mbout[m] = 1;
                tick(1);
                break_mbout[m] = 0;
                if (i == 0) begin
                    expect_report(m, "Bus/Module-Low", n0);
                    tick(40);
                    until_phase(m, 0);
                    // Now its bus fails.
                    report_from_biu(m, 4'd8, 3'(2 * m), 6'd4);
                    tick(40);
                    until_phase(m, 3);
                    report_from_biu(m, 4'd8, 3'(2 * m), 6'd4);
                    tick(40);
                    until_phase(m, 0);
                    log_check = 0;             // it logs its own errors from now on
                end else begin
                    tick(200);
                    check(n_first == n0, "a failed module on a failed bus is mute");
                end
            end
            settle_down();
        end

    endtask

    // The same error again, its report ending around the end of the window. After one
    // that is too late the new window counts as usual.
    task automatic run_edge();
        phase_name = "end of the window";
        for (int t = 0; t < 3; t++) for (int at_left = 64; at_left > 0; at_left--) begin
            logic [3:0] kind;
            // The whole range for one type; around the end for the others.
            if (t != 0 && (at_left < 45 || at_left > 62)) continue;
            kind = t == 0 ? 4'd8 : t == 1 ? 4'd9 : 4'd11;
            start_up(0, 1, 0, 16'h0200);
            for (int n = 0; n < 3; n++) begin
                report_from_biu(at_left % 2, kind, 3'd0, idmod[0]);
                tick(40);
                until_phase(0, 3);
                while (left[0] != (n == 0 ? at_left : 100)) tick(1);
            end
            settle_down();
        end
        $display("Reports ending 1 before, at, 1 and 2 after the end of the window: %0d %0d %0d %0d",
                 n_edge[0], n_edge[1], n_edge[2], n_edge[3]);
        foreach (n_edge[i]) check(n_edge[i] > 0, "reports around the end of the window");
    endtask

    task automatic run_late();
        int n0;
        // ---- Diagnostic bit 3: errors are logged by their own node only
        phase_name = "reporting off";
        start_up(0, 1, 0, 16'h0208);
        n0 = n_first;
        log_check = 0;
        flip_chk[0] = 1; tick(1); flip_chk[0] = 0;
        tick(80);
        check(n_first == n0 && c_log[0][0][14:0] == {2'd1, 4'd7, 3'd0, idmod[0]}
              && c_log[1][0][14:13] == 0, "logged but not sent");

        // ---- delay: the report starts within one clock of the message's end (p.7-6)
        phase_name = "delay";
        start_up(0, 1, 0, 16'h0200);
        for (int i = 0; i < 40; i++) begin
            q[1].op = Wr; q[1].addr = base[0]; q[1].bytes = 4; q[1].data = 128'($urandom); q[1].target = 0;
            ask(1);
            while (frame[0] != 2) tick(1);
            n0 = n_first;
            flip_chk[0] = 2'(1 + i % 2);
            fault_at = cycle;
            tick(1);
            flip_chk[0] = 0;
            expect_report(0, "Bus/Module-Low", n0);
            check(last_report_delay <= 1, "the report starts in the clock after the message");
            settle_down();
        end

        // ---- the passive partner finds an uncorrectable error too late (p.5-11)
        phase_name = "late error";
        begin
            automatic int late = 0;
            for (int i = 0; i < 40; i++) begin
                automatic int m = i % 2;
                start_up(1, 1, 0, 16'h0200);
                // Time the request so that a refresh holds the passive partner back, then
                // spoil its read.
                reg_write(m, 5'h0F, 16'd60);
                if (m == 0) one(Rd, base[0], 1, 0, 0);
                q[1].op = Rd; q[1].addr = base[0] + 24'd64; q[1].bytes = 4; q[1].target = 0;
                n0 = n_first;
                while (!array_pins[m][0]) tick(1);
                while (array_pins[m][0]) tick(1);
                tick(38 + i / 2 % 14);
                ask(1);
                while (!(c_reading[m] && array_pins[m][1])) tick(1);
                ecc_flip[m] = 20'h00300;
                tick(1);
                ecc_flip[m] = 0;
                for (int j = 0; j < 60 && n_first == n0; j++) tick(1);
                if (n_first != n0 && type_name[last_first[12:9]] == "Unsafe Module") begin
                    late++;
                    check(last_first[5:0] == idmod[m], "late error: node");
                    tick(60);
                    check(married[1 - m] == 0 && on[1 - m] && !on[m], "the partner takes over");
                end
                tick(60);
                settle_down();
                one(Rd, base[0] + 24'd64, 16, 0, on[0] ? 0 : 1);
            end
            $display("Late uncorrectable errors: %0d", late);
            check(late > 3, "late uncorrectable errors happened");
        end
    endtask

    initial begin
        string dir, part;
        if (!$value$plusargs("SPEC43204=%s", dir)) dir = "../intel_43204/spec";
        verbose = $test$plusargs("VERBOSE") != 0;
        load_tables(dir);
        for (int b = 0; b < 2; b++) begin
            {flip_chk[b], line_low[b], line_high[b], line_flip[b]} = '0;
            {frame[b], pos[b], ph[b], left[b], dec[b], out_n[b], inject_on[b], due[b]} = '0;
            in_rep[b] = 0;
            {biu_macd[b], biu_ctl[b], biu_chk[b]} = '1;
            {rq[b], biu_line[b]} = '0;
        end
        for (int m = 0; m < 2; m++) begin
            {ecc_flip[m], break_slad[m], break_array[m], break_loop[m], break_mbout[m], break_macd[m]} = '0;
            {break_side[m], misread[m], sent[m]} = '0;
            {fake_slad[m], fix_loop[m], fake_mbout[m]} = '0;
            role_pin[m][0] = 1; role_pin[m][1] = 0;
            n_turns[m] = 0;
        end
        foreach (n_type[i]) n_type[i] = 0;
        foreach (n_edge[i]) n_edge[i] = 0;
        foreach (past_end[i]) past_end[i] = 0;
        foreach (used_row[i]) used_row[i] = 0;

        if (!$value$plusargs("PART=%s", part)) part = "all";
        if (part == "storm" || part == "all") run_storm();
        if (part == "permanent" || part == "all") run_permanent(0, 2);
        if (part == "elsewhere" || part == "all") run_permanent(3, 4);
        if (part == "switch" || part == "all") run_switch();
        if (part == "commands" || part == "all") run_commands();
        if (part == "checking" || part == "all") run_checking();
        if (part == "lines" || part == "all") run_lines();
        if (part == "edge" || part == "all") run_edge();
        if (part == "late" || part == "all") run_late();
        $display("Reports: %0d  Permanent: %0d  Retried: %0d  Final: %0d  Cut messages: %0d", n_reports,
                 n_perm, n_retry, n_final, n_cut);
        $display("Replies taken back: %0d  Locked replies: %0d  Timeouts: %0d  Turns: %0d, %0d", n_lost_reply,
                 n_locked, n_expired, n_turns[0], n_turns[1]);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

    initial begin
        repeat (3_000_000) @(posedge clk);
        $display("TIMEOUT in %s", phase_name);
        $fatal(1, "TIMEOUT");
    end

endmodule
