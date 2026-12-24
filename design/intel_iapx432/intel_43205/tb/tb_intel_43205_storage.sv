// Self-checking test of the 43205 storage controller and array commands, with
// the real register, refresh, address and ECC blocks.
//
// The memory board model sees only the storage bus pins. The monitor predicts
// each operation from the board's cells, using the syndrome and SLAD tables in
// spec/*.tsv and the partial RAM table of p.C-8, never from the RTL's results.
module tb_intel_43205_storage;

    logic clk = 0;
    always #5 clk <= !clk;
    longint cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    int checks = 0, failures = 0;
    logic armed = 0;                       // set once the power-up state has run out
    /* verilator lint_off BLKSEQ */
    task automatic check(input logic ok, input string what);
        if (armed) checks++;
        if (armed && !ok) begin
            failures++;
            if (failures <= 10) $display("FAIL at clock %0d: %s", cycle, what);
        end
    endtask
    /* verilator lint_on BLKSEQ */

    // ---------------------------------------------------------------- design
    logic        init_pin = 0, d1 = 0, d2 = 0, init_go = 0, init_int;
    logic [15:0] macd = 0, wdata = 0, rdata;
    logic [19:0] slad_pins = 0;
    logic        req = 0, write = 0, cmd_valid;
    logic [4:0]  raddr = 0;
    logic [1:0]  rbe = 0;
    logic [15:0] dtype;
    logic [13:0] diag;
    logic [5:0]  spare, size;
    logic [19:0] aaddr, ra, ra_n;
    logic [7:0]  interval, count, count_n;
    logic        log_empty, count_we, ra_we;

    logic        op_req, op_urgent, op_clear, op_start, op_result, op_corr, op_uncorr, op_wb, op_done;
    logic [19:0] op_addr, cur_addr;
    logic        scrub_error, scrub_report, clear_start, clear_busy;
    logic        acc_req, acc_start, acc_result, acc_done, acc_corr, acc_uncorr, fbe, busy;
    logic [2:0]  acc_kind;
    logic [19:0] acc_addr;
    logic [3:0]  acc_be;
    logic [31:0] acc_wdata, rd_raw, rd_data;
    logic [6:0]  rd_check, syndrome;
    logic [19:0] slad_o, slad_i;
    logic        slad_oe, ras, we, dein, dein_next, refresh;
    logic        dein_said = 0;                // dein_next of the last clock

    // Accesses come from the command block, or else from this test.
    logic        c_req, c_busy, reply_valid, reply_taken = 0;
    logic [2:0]  c_kind;
    logic [3:0]  c_be;
    logic [31:0] c_wdata;
    logic [15:0] reply_data;
    logic        t_req = 0;
    logic [2:0]  t_kind = 0;
    logic [19:0] t_addr = 0;
    logic [3:0]  t_be = 0;
    logic [31:0] t_wdata = 0;
    assign acc_req   = c_req || t_req;
    assign acc_kind  = c_busy ? c_kind : t_kind;
    assign acc_addr  = c_busy ? aaddr : t_addr;
    assign acc_be    = c_busy ? c_be : t_be;
    assign acc_wdata = c_busy ? c_wdata : t_wdata;

    // INIT waits for a running storage cycle (p.C-25).
    always @(posedge clk) init_go <= init_pin && (init_go || !busy);

    /* verilator lint_off PINCONNECTEMPTY */
    /* verilator lint_off UNUSEDSIGNAL */
    logic [12:0] log_last;                 // tested in the recovery test
    /* verilator lint_on UNUSEDSIGNAL */
    intel_43205_regs regs (
        .log_last_o(log_last),
        .clk, .init_i(init_go), .init_d1_i(d1), .init_d2_i(d2), .macd_i(macd), .slad_i(slad_pins),
        .macd_parity_err_i(1'b0), .init_o(init_int),
        .req_i(req), .write_i(write), .addr_i(raddr), .be_i(rbe), .wdata_i(wdata),
        .rdata_o(rdata), .cmd_valid_o(cmd_valid),
        .log_valid_i(1'b0), .log_type_i('0), .log_bus_i('0), .log_module_i('0),
        .log_permanent_i(1'b0),
        .ecc_valid_i(scrub_error || acc_corr || acc_uncorr), .ecc_uncorr_i(op_uncorr || acc_uncorr),
        .ecc_scrub_i(scrub_error), .ecc_addr_i(cur_addr), .ecc_syndrome_i(syndrome), .fbe_i(fbe),
        .toggle_bus_i(1'b0), .divorce_i(1'b0), .module_off_i(1'b0),
        .bus_state_we_i(1'b0), .bus_state_i('0),
        .refresh_count_we_i(count_we), .refresh_count_i(count_n),
        .refresh_addr_we_i(ra_we), .refresh_addr_i(ra_n), .timeout_msb_i('0),
        .device_type_o(dtype), .module_id_o(), .bus_id_o(), .spouse_id_o(), .married_o(),
        .shadow_o(), .bus_state_o(), .mem_enabled_o(), .four_way_o(), .force_staging_o(),
        .warm_start_o(), .diagnostic_o(diag), .timeout_duration_o(), .mem_start_o(),
        .mem_end_o(), .spare_select_o(spare), .array_addr_o(aaddr), .ecc_log_empty_o(log_empty),
        .refresh_interval_o(interval), .refresh_count_o(count), .array_size_o(size),
        .refresh_addr_o(ra));
    /* verilator lint_on PINCONNECTEMPTY */

    intel_43205_refresh u_refresh (
        .clk, .init_i(init_int), .interval_i(interval), .count_i(count), .array_size_i(size),
        .addr_i(ra), .dis_scrub_report_i(diag[4]), .dis_ecc_report_i(diag[5]),
        .scrub_en_i(diag[9]), .dis_refresh_i(diag[10]), .cont_refresh_i(diag[11]),
        .ecc_log_empty_i(log_empty), .count_we_o(count_we), .count_o(count_n),
        .addr_we_o(ra_we), .addr_o(ra_n), .clear_start_i(clear_start),
        .clear_busy_o(clear_busy), .op_req_o(op_req), .op_urgent_o(op_urgent),
        .op_clear_o(op_clear), .op_addr_o(op_addr), .op_start_i(op_start),
        .op_result_i(op_result), .op_correctable_i(op_corr), .op_uncorrectable_i(op_uncorr),
        .op_writeback_o(op_wb), .op_done_i(op_done),
        .scrub_error_o(scrub_error), .scrub_report_o(scrub_report));

    /* verilator lint_off PINCONNECTEMPTY */
    intel_43205_array_cmd u_cmd (
        .clk, .init_i(init_int), .cmd_valid_i(cmd_valid), .cmd_write_i(write), .cmd_addr_i(raddr),
        .cmd_be_i(rbe), .cmd_wdata_i(wdata), .busy_o(c_busy), .test_begin_o(), .test_run_o(), .reply_valid_o(reply_valid),
        .reply_data_o(reply_data), .reply_taken_i(reply_taken), .clear_start_o(clear_start),
        .acc_req_o(c_req), .acc_kind_o(c_kind), .acc_be_o(c_be), .acc_wdata_o(c_wdata),
        .acc_start_i(acc_start), .acc_result_i(acc_result), .acc_done_i(acc_done),
        .rd_raw_i(rd_raw), .rd_check_i(rd_check));
    /* verilator lint_on PINCONNECTEMPTY */

    intel_43205_storage dut (
        .clk, .init_i(init_pin), .busy_o(busy), .partial_type_i(dtype[13:12]),
        .ram_type_i(dtype[15:14]), .nominal_speed_i(dtype[8]), .spare_select_i(spare),
        .dis_correct_i(diag[8]), .scrub_en_i(diag[9]),
        .acc_req_i(acc_req), .acc_hold_i(clear_start || clear_busy), .acc_kind_i(acc_kind),
        .acc_addr_i(acc_addr), .acc_be_i(acc_be), .acc_wdata_i(acc_wdata),
        .acc_start_o(acc_start), .acc_result_o(acc_result), .acc_done_o(acc_done),
        .acc_correctable_o(acc_corr), .acc_uncorrectable_o(acc_uncorr), .fbe_o(fbe),
        .rd_raw_o(rd_raw), .rd_data_o(rd_data), .rd_check_o(rd_check),
        .op_req_i(op_req), .op_urgent_i(op_urgent), .op_clear_i(op_clear), .op_addr_i(op_addr),
        .op_start_o(op_start), .op_result_o(op_result), .op_correctable_o(op_corr),
        .op_uncorrectable_o(op_uncorr), .op_writeback_i(op_wb), .op_done_o(op_done),
        .cur_addr_o(cur_addr), .syndrome_o(syndrome),
        .slad_o(slad_o), .slad_oe_o(slad_oe), .slad_i(slad_i), .ras_o(ras), .we_o(we),
        .dein_o(dein), .dein_next_o(dein_next), .refresh_o(refresh));

    // ---------------------------------------------------------------- tables
    logic [6:0] column [59];               // 0-31 data, 32-51 address, 52-58 check
    int slad_src [4][20];

    task automatic load_tables(input string dir);
        int fd, n, maps;
        string line, name, rest;
        logic [6:0] s;
        logic [58:0] seen;
        logic [1:0] tt;
        seen = '0;
        maps = 0;
        fd = $fopen({dir, "/mcu_ecc.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_ecc.tsv");
        while ($fgets(line, fd) != 0) begin
            if (line.len() == 0 || line[0] == "#" || line[0] == "s") continue;
            n = $sscanf(line, "%h %s", s, name);
            if (n != 2 || name == "FBE") continue;
            rest = name.substr(1, name.len() - 1);
            n = rest.atoi() + (name[0] == "D" ? 0 : name[0] == "A" ? 32 : 52);
            column[n] = s;
            seen[n] = 1'b1;
        end
        $fclose(fd);
        fd = $fopen({dir, "/mcu_slad_map.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_slad_map.tsv");
        while ($fgets(line, fd) != 0) begin
            int pos, v;
            if (line.len() < 3 || (line[0] != "0" && line[0] != "1")) continue;
            tt = {line[0] == "1", line[1] == "1"};
            pos = 3;
            while (line[pos] != "\t") pos++;
            for (int b = 19; b >= 0; b--) begin
                pos++;
                v = 0;
                while (pos < line.len() && line[pos] >= "0" && line[pos] <= "9") begin
                    v = v * 10 + int'(line[pos]) - 48;
                    pos++;
                end
                slad_src[tt][b] = v;
            end
            maps++;
        end
        $fclose(fd);
        if (seen != '1 || maps != 3) $fatal(1, "incomplete tables");
    endtask

    // Bit positions of the partial RAM quarter in the array address.
    function automatic logic [4:0] quarter_lsb(input logic [1:0] tt);
        quarter_lsb = tt == 2'b01 ? 5'd14 : 5'd16;
    endfunction

    function automatic logic [19:0] to_array(input logic [19:0] lin, input logic [1:0] tt, pp);
        logic [3:0][7:0] rows;             // p.C-8 as printed
        logic [1:0] q;
        logic [4:0] l;
        rows = {8'b00_01_10_11, 8'b01_00_11_10, 8'b10_11_00_01, 8'b11_10_01_00};
        to_array = lin;
        if (tt != 2'b10) begin
            l = quarter_lsb(tt);
            q = lin[l +: 2];
            to_array[l +: 2] = rows[q][(3 - int'(pp)) * 2 +: 2];
        end
    endfunction

    function automatic logic [19:0] to_slad(input logic [19:0] a, input logic [1:0] tt);
        for (int b = 0; b < 20; b++) to_slad[b] = a[slad_src[tt][b]];
    endfunction

    function automatic logic [6:0] parity(input logic [31:0] d, input logic [19:0] a);
        parity = '0;
        for (int b = 0; b < 32; b++) if (d[b]) parity ^= column[b];
        for (int b = 0; b < 20; b++) if (a[b]) parity ^= column[32 + b];
    endfunction

    // The 39 bits seen through the spare: check bits 38:32, data 31:0.
    function automatic logic [38:0] through_spare(input logic [39:0] c, input logic [5:0] sel);
        through_spare = {c[19:13], c[39:20], c[12:1]};
        if (sel < 39) through_spare[sel] = c[0];
    endfunction

    function automatic logic [39:0] make_cell(input logic [31:0] d, input logic [6:0] e,
                                              input logic [5:0] sel);
        logic [38:0] w;
        w = {e, d};
        make_cell = {d[31:12], e, d[11:0], sel < 39 ? w[sel] : 1'b0};
    endfunction

    function automatic logic [31:0] data_of(input logic [39:0] c);
        data_of = 32'(through_spare(c, 6'd63));
    endfunction

    // ------------------------------------------------------------ memory board
    logic [39:0] mem [1 << 20];            // by address as latched from SLAD
    logic [19:0] row_col, first_half;
    logic [19:0] addr_fault = 0;           // address lines read wrong
    logic        ras_q = 0, refresh_q = 0, oe_q = 0, dein_q = 0, we_seen = 0;
    int          since_addr = 0, high_for = 100, n_dein = 0, n_write = 0;
    int          access_clocks;
    assign access_clocks = dtype[8] ? 2 : 3;

    // Data is only valid once the access time has passed, first half first.
    logic [19:0] junk = 0;
    always_comb begin
        slad_i = junk;
        if (dein && ras_q && since_addr > access_clocks)
            slad_i = dein_q ? mem[row_col][19:0] : mem[row_col][39:20];
        if (!busy) slad_i = slad_pins;
    end

    always @(posedge clk) begin
        junk <= 20'($urandom);
        ras_q <= ras;
        refresh_q <= refresh;
        dein_q <= dein;
        dein_said <= dein_next;
        oe_q <= slad_oe;
        first_half <= slad_o;
        check(!(slad_oe && dein), "SLAD driven from both sides");
        check(dein == dein_said, "dein_next tells dein one clock ahead");
        if (!ras) begin
            check(!we && !dein && !slad_oe, "strobe outside a cycle");
            high_for <= high_for + 1;
        end else if (!ras_q) begin
            check(high_for >= 2, "precharge");
            check(slad_oe && !we && !dein, "address clock");
            row_col <= slad_o ^ addr_fault;
            since_addr <= 1;
            high_for <= 0;
            n_dein <= 0;
            we_seen <= 1'b0;
        end else begin
            since_addr <= since_addr + 1;
            check(refresh == refresh_q, "REFRESH changed in a cycle");
            if (dein) n_dein <= n_dein + 1;
            if (we) begin
                check(slad_oe && oe_q && !we_seen, "write pulse");
                mem[row_col] <= {first_half, slad_o};
                n_write <= n_write + 1;
                we_seen <= 1'b1;
            end
        end
    end

    // ---------------------------------------------------------------- monitor
    logic        m_active = 0, m_ref, m_clear_now = 0, m_write;
    logic [2:0]  m_kind;
    logic [19:0] m_lin, m_array, m_cell;
    logic [3:0]  m_be;
    logic [31:0] m_wdata;
    logic [39:0] m_expect;
    int          m_writes, m_len;
    int          n_ops [8];
    int          n_ref = 0, n_sweep = 0, n_corr = 0, n_uncorr = 0, n_abort = 0, n_again = 0, n_scrubbed = 0;
    int          urgent_wait = 0, max_wait = 0, max_len = 0;
    logic        bad_quarter_check = 0;

    always @(posedge clk) begin
        if (op_req && op_urgent && !op_clear && !op_start) begin
            urgent_wait <= urgent_wait + 1;
            if (urgent_wait + 1 > max_wait) max_wait <= urgent_wait + 1;
        end else urgent_wait <= 0;
        check(!(op_start && acc_start), "two starts");
        check(!acc_start || !(op_req && op_urgent), "timed refresh goes first");
        check(!op_start || op_urgent || !acc_req || clear_busy, "continuous refresh goes last");

        if (op_start || acc_start) begin
            logic [19:0] lin, arr;
            check(!m_active, "start while running");
            lin = op_start ? op_addr : acc_addr;
            arr = to_array(lin, dtype[15:14], dtype[13:12]);
            m_active <= 1'b1;
            m_len <= 1;
            m_ref <= op_start;
            m_kind <= op_start ? (op_clear ? 3'd4 : 3'd0) : acc_kind;
            m_lin <= lin;
            m_array <= arr;
            m_cell <= to_slad(arr, dtype[15:14]) ^ addr_fault;
            m_be <= acc_be;
            m_wdata <= acc_wdata;
            m_writes <= n_write;
            m_write <= 1'b0;
            m_clear_now <= op_start ? op_clear : acc_kind == 3'd4;
            if (acc_start) n_ops[acc_kind] <= n_ops[acc_kind] + 1;
            else if (op_clear) n_sweep <= n_sweep + 1;
            else n_ref <= n_ref + 1;
            // The bad quarter of a partial RAM is never touched.
            if (bad_quarter_check && dtype[15:14] != 2'b10 && dtype[13:12] != 2'b11)
                check(arr[quarter_lsb(dtype[15:14]) +: 2] != dtype[13:12], "bad quarter used");
        end else if (!busy) m_active <= 1'b0;
        else if (m_active) m_len <= m_len + 1;

        // Clearing decides on its data in the address clock.
        if (m_clear_now) begin
            m_clear_now <= 1'b0;
            m_write <= 1'b1;
            m_expect <= make_cell(32'd0, parity(32'd0, m_array), spare);
        end

        if (acc_result || op_result) begin
            logic [38:0] seen;
            logic [31:0] d, good, neu;
            logic [6:0] syn, e;
            logic is_corr, is_bad, wr, again;
            int hit;
            check(m_active && acc_result == !m_ref, "result for the wrong side");
            check(m_kind != 3'd4, "result while clearing");
            seen = through_spare(mem[m_cell], spare);
            d = seen[31:0];
            syn = seen[38:32] ^ parity(d, m_array);
            hit = -1;
            for (int i = 0; i < 59; i++) if (column[i] == syn) hit = i;
            is_corr = hit >= 0 && (hit < 32 || hit >= 52);
            is_bad = syn != 0 && !is_corr;
            again = is_bad && !m_ref && m_kind == 3'd2 && syn == 7'h7F;  // K58
            good = d;
            if (is_corr && hit < 32) good[hit] = !good[hit];
            if (!m_ref && diag[8]) good = d;
            check(rd_raw == d && rd_check == seen[38:32], "raw data");
            check(rd_data == good, "corrected data");
            check(syndrome == syn && cur_addr == m_lin, "syndrome and address");
            if (m_ref) check(op_corr == is_corr && op_uncorr == is_bad && !acc_corr && !acc_uncorr,
                             "refresh error flags");
            else check(acc_corr == (is_corr && m_kind != 3'd5) && !op_corr && !op_uncorr
                       && acc_uncorr == (is_bad && m_kind != 3'd5 && !again), "access error flags");
            neu = good;
            if (!m_ref && m_kind == 3'd1)
                for (int i = 0; i < 4; i++) if (m_be[i]) neu[8*i +: 8] = m_wdata[8*i +: 8];
            e = parity(neu, m_array);
            if (!m_ref && m_kind == 3'd2) e = ~e;
            if (!m_ref && m_kind == 3'd3) e = m_wdata[6:0];
            if (m_ref) wr = is_corr && diag[9];
            else wr = m_kind inside {3'd1, 3'd2, 3'd3} && !(is_bad && diag[9] && !again);
            m_write <= wr;
            m_expect <= make_cell(neu, e, spare);
            if (is_corr) n_corr <= n_corr + 1;
            if (again) n_again <= n_again + 1;
            if (is_bad) n_uncorr <= n_uncorr + 1;
            if (is_bad && !m_ref && m_kind inside {3'd1, 3'd2, 3'd3} && diag[9] && !again)
                n_abort <= n_abort + 1;
            if (m_ref && wr) n_scrubbed <= n_scrubbed + 1;
        end

        if (acc_done || op_done) begin
            check(m_active && acc_done == !m_ref, "end of the wrong side");
            check(n_write - m_writes == (m_write ? 1 : 0), "number of writes");
            if (m_write) check(mem[m_cell] == m_expect, "cell after the operation");
            check(fbe == (!m_ref && m_kind == 3'd2), "FBE flag");
            check(n_dein == (m_kind == 3'd4 ? 0 : 2), "two data cycles in");
            m_active <= 1'b0;
            if (m_len + 1 > max_len) max_len <= m_len + 1;
        end
        check(busy == m_active, "busy");
        check(refresh == (ras && m_ref), "REFRESH marks refresh and sweep cycles");
        check(!acc_start || !(clear_start || clear_busy), "accesses wait for Clear Memory");
    end

    // ---------------------------------------------------------------- stimulus
    task automatic tick(input int n);
        repeat (n) @(negedge clk);
        #1;
    endtask

    task automatic wr_reg(input logic [4:0] a, input logic [15:0] d, input logic [1:0] b);
        tick(1);
        req = 1; write = 1; raddr = a; rbe = b; wdata = d;
        tick(1);
        req = 0; write = 0;
    endtask

    // A command through its register; returns the reply.
    task automatic command(input logic [4:0] a, input logic w, input logic [15:0] d,
                           input logic [1:0] b, output logic [15:0] r);
        tick(1);
        req = 1; write = w; raddr = a; rbe = b; wdata = d;
        tick(1);
        req = 0; write = 0;
        check(c_busy, "command accepted");
        while (!reply_valid) tick(1);
        r = reply_data;
        repeat ($urandom_range(3)) begin
            check(!clear_busy && !clear_start, "Clear Memory waits for its reply");
            tick(1);
        end
        reply_taken = 1;
        tick(1);
        reply_taken = 0;
    endtask

    task automatic do_init(input logic warm, input logic [1:0] tt, pp, input logic nominal,
                           input logic [5:0] sz);
        tick(1);
        init_pin = 1;
        tick(20);                          // longer than any storage cycle
        check(!busy && init_go, "INIT waits for the storage cycle only");
        d1 = 1; macd = {4'b0, warm, 11'b0}; slad_pins = {1'b0, pp, 2'b0, sz, 9'b0};
        tick(1);
        d1 = 0; d2 = 1; slad_pins = {17'b0, nominal, tt};
        tick(1);
        d2 = 0;
        tick(2);
        init_pin = 0;
        tick(2);
    endtask

    task automatic access(input logic [2:0] k, input logic [19:0] a);
        t_kind = k; t_addr = a; t_be = 4'($urandom); t_wdata = $urandom;
        t_req = 1;
        #1;
        while (!acc_start) tick(1);
        tick(1);
        t_req = 0;
        while (!acc_done) tick(1);
        tick($urandom_range(2));
    endtask

    logic [19:0] pool [48];
    function automatic logic [19:0] cell_of(input logic [19:0] lin);
        cell_of = to_slad(to_array(lin, dtype[15:14], dtype[13:12]), dtype[15:14]);
    endfunction

    initial begin
        string dir;
        logic [15:0] r;
        logic [1:0] tt, pp;
        logic nominal;
        longint t0;
        real ms;
        logic [4:0] lsb;

        if (!$value$plusargs("SPEC=%s", dir)) dir = "spec";
        load_tables(dir);
        foreach (n_ops[i]) n_ops[i] = 0;
        // The chip wakes up in any state and must reach idle by itself.
        init_pin = 1;
        tick(30);
        armed = 1;
        check(!busy, "idle after power-up");
        for (int cfg = 0; cfg < 12; cfg++) begin
            foreach (mem[i]) mem[i] = {8'($urandom), $urandom};
            tt = 2'(cfg % 3);
            pp = 2'(cfg / 3);
            nominal = cfg[0];
            lsb = quarter_lsb(tt);
            do_init(1'b0, tt, pp, nominal, 6'd0);
            bad_quarter_check = 1;

            // Clear Memory: 16K words, then the time for 256 Kbytes at 8 MHz.
            command(5'h18, 1'b1, 16'($urandom), 2'b11, r);
            t0 = cycle;
            t_kind = 0; t_addr = 20'd5; t_req = 1;  // a queued access has to wait
            while (clear_busy) tick(1);
            ms = real'(cycle - t0) * 4.0 * 125.0e-6;
            check(ms > 36.0 && ms < 44.0, $sformatf("Clear Memory of 256 Kbytes: %f ms", ms));
            while (!acc_start) tick(1);
            tick(1);
            t_req = 0;
            while (!acc_done) tick(1);
            for (int i = 0; i < 16384; i++) begin
                logic [19:0] a;
                a = to_array(20'(i), tt, pp);
                if (mem[cell_of(20'(i))] != make_cell(32'd0, parity(32'd0, a), 6'd63)) begin
                    check(1'b0, "cleared word");
                    break;
                end
            end

            // Random operations with faults, during refresh.
            foreach (pool[i]) begin
                pool[i] = i < 24 ? 20'($urandom_range(16383)) : 20'($urandom);
                if (tt != 2'b10 && pool[i][lsb +: 2] == 2'b11) pool[i][lsb +: 2] = 2'b00;
                access(3'd4, pool[i]);
            end
            wr_reg(5'h0F, 16'd25, 2'b11);
            for (int k = 0; k < 1500; k++) begin
                logic [19:0] a, c;
                a = pool[$urandom_range(47)];
                if ($urandom_range(15) == 0)
                    wr_reg(5'h07, 16'($urandom) & 16'h0F30 & ~16'h0400, 2'b11);
                if ($urandom_range(31) == 0)
                    wr_reg(5'h0A, $urandom_range(1) == 0 ? 16'd63 : 16'($urandom_range(38)), 2'b11);
                // Point the scrubber at a used word now and then.
                if ($urandom_range(3) == 0 && a < 16384) wr_reg(5'h12, a[15:0], 2'b11);
                if (!busy) begin
                    c = cell_of(a);
                    if ($urandom_range(3) == 0) mem[c] ^= 40'd1 << $urandom_range(39);
                    if ($urandom_range(15) == 0) mem[c] ^= 40'd1 << $urandom_range(39);
                    addr_fault = $urandom_range(15) == 0 ? 20'd1 << $urandom_range(19) : 20'd0;
                    if (addr_fault != 0) bad_quarter_check = 0;
                end
                access(3'($urandom_range(5)), a);
                if (!busy) begin addr_fault = 0; bad_quarter_check = 1; end
            end
            while (busy) tick(1);
            addr_fault = 0;

            // Direct array commands, checked by their effect on the cell.
            wr_reg(5'h07, 16'h0000, 2'b11);
            wr_reg(5'h0A, 16'd63, 2'b11);
            for (int k = 0; k < 60; k++) begin
                logic [19:0] a, c;
                logic [39:0] old;
                logic [15:0] v;
                a = pool[$urandom_range(47)];
                c = cell_of(a);
                v = 16'($urandom);
                wr_reg(5'h0B, a[15:0], 2'b11);
                wr_reg(5'h0C, {12'b0, a[19:16]}, 2'b11);
                command(5'h19, 1'b1, v, 2'b11, r);
                check(data_of(mem[c]) == 0, "Clear Location");
                command(5'h14, 1'b1, v, 2'b11, r);
                check(data_of(mem[c]) == {16'd0, v}, "Access Data Low write");
                command(5'h15, 1'b1, ~v, 2'b11, r);
                check(data_of(mem[c]) == {~v, v}, "Access Data High write");
                command(5'h15, 1'b1, 16'hA55A, 2'b10, r);
                check(data_of(mem[c]) == {8'hA5, ~v[7:0], v}, "byte write");
                check(mem[c][19:13] == parity(data_of(mem[c]), to_array(a, tt, pp)), "good check bits");
                command(5'h14, 1'b0, 16'd0, 2'b11, r);
                check(r == v, "Access Data Low read");
                command(5'h15, 1'b0, 16'd0, 2'b11, r);
                check(r == {8'hA5, ~v[7:0]}, "Access Data High read");
                command(5'h16, 1'b0, 16'd0, 2'b11, r);
                check(r == {9'd0, mem[c][19:13]}, "Access ECC Bits read");
                old = mem[c];
                command(5'h16, 1'b1, v, 2'b11, r);
                check(mem[c] == make_cell(data_of(old), v[6:0], 6'd63), "Access ECC Bits write");
                mem[c] = old ^ (40'd1 << (k % 16 < 12 ? k % 16 + 1 : k % 16 + 8));
                command(5'h1B, 1'b0, 16'd0, 2'b11, r);
                check(r == 16'(data_of(mem[c])), "Test Detection returns the raw low half");
                old = mem[c];
                command(5'h16, 1'b1, v, 2'b10, r);
                check(mem[c] == old, "Access ECC Bits without its low byte");
                command(5'h19, 1'b1, v, 2'b11, r);
            end

            // INIT in the middle of a write: the word is old or new, never mixed.
            for (int k = 0; k < 16; k++) begin
                logic [39:0] old;
                logic [19:0] c;
                c = cell_of(pool[0]);
                access(3'd4, pool[0]);
                while (busy) tick(1);
                old = mem[c];
                t_kind = 3'd1; t_addr = pool[0]; t_be = '1; t_wdata = 32'hDEAD_BEEF; t_req = 1;
                tick(k);
                do_init(1'b1, tt, pp, nominal, 6'd0);
                t_req = 0;
                while (busy) tick(1);
                check(mem[c] == old || mem[c] == make_cell(32'hDEAD_BEEF,
                      parity(32'hDEAD_BEEF, to_array(pool[0], tt, pp)), 6'd63), "word after INIT");
            end
        end

        // Activating the spare bit (p.6-8): scrubbing reports single errors in the
        // replaced bit and corrects the spare; the next pass finds no error.
        do_init(1'b0, 2'b00, 2'b11, 1'b1, 6'd0);
        command(5'h18, 1'b1, 16'd0, 2'b11, r);
        while (clear_busy) tick(1);
        for (int i = 0; i < 16384; i++) begin
            logic [31:0] d;
            d = $urandom;
            mem[cell_of(20'(i))] = make_cell(d, parity(d, 20'(i)), 6'd63);
        end
        wr_reg(5'h12, 16'h3FFF, 2'b11);
        wr_reg(5'h07, 16'h0A00, 2'b11);    // scrubbing and continuous refresh
        for (int pass = 0; pass < 3; pass++) begin
            int c0, u0, r0;
            if (pass == 1) wr_reg(5'h0A, 16'd17, 2'b11);
            c0 = n_corr; u0 = n_uncorr; r0 = n_ref;
            while (n_ref - r0 < 16384 + 2) tick(1);
            check(n_uncorr == u0, "spare activation: no double errors");
            if (pass == 1) check(n_corr - c0 > 7000 && n_corr - c0 < 9400, "burst of single errors");
            else check(n_corr == c0, "clean pass");
        end

        // Limits that the proof of the refresh block relies on.
        check(max_wait <= 40, $sformatf("longest wait of a timed refresh: %0d", max_wait));
        check(max_len <= 30, $sformatf("longest cycle: %0d", max_len));
        for (int k = 0; k < 6; k++) check(n_ops[k] > 1000, "every kind of access ran");
        check(n_corr > 1000 && n_uncorr > 500 && n_abort > 100 && n_scrubbed > 100 && n_ref > 5000 && n_again > 20,
              "every kind of error ran");
        $display("Accesses: %0d %0d %0d %0d %0d %0d  Refreshes: %0d  Sweep: %0d", n_ops[0], n_ops[1],
                 n_ops[2], n_ops[3], n_ops[4], n_ops[5], n_ref, n_sweep);
        $display("Correctable: %0d  Uncorrectable: %0d  Aborted writes: %0d  Scrubbed: %0d  Marked again: %0d",
                 n_corr, n_uncorr, n_abort, n_scrubbed, n_again);
        $display("Longest refresh wait: %0d  Longest cycle: %0d  Clear Memory: %0.1f ms", max_wait,
                 max_len, ms);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

    initial begin
        repeat (6_000_000) @(posedge clk);
        $display("TIMEOUT");
        $fatal(1, "TIMEOUT");
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, rdata, scrub_report, diag, dtype, op_corr};

endmodule
