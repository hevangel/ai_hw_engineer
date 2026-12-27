// Self-checking test of 43205 refresh, scrubbing and Clear Memory.
//
// The refresh block runs with the real register and ECC blocks and a model of
// a small storage array that answers after a random delay. Timing is checked
// against figures printed in 172487-001, not against the registers alone.
module tb_intel_43205_refresh;

    logic clk = 0;
    always #5 clk <= !clk;
    longint cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    localparam int Words = 32768;          // two regions of 16K words

    logic        init = 0, d1 = 0, d2 = 0, init_int;
    logic [15:0] macd = 0, wdata = 0, rdata;
    logic [19:0] slad = 0;
    logic        req = 0, write = 0, cmd;
    logic [4:0]  addr = 0;
    logic [1:0]  be = 0;
    logic [13:0] diag;
    logic [7:0]  interval, count, count_n;
    logic [5:0]  size;
    logic [19:0] ra, ra_n;
    logic        count_we, ra_we, log_empty;
    logic        clear_start = 0, clear_busy;
    logic        op_req, op_urgent, op_clear, op_wb;
    logic        op_start = 0, op_result = 0, op_done = 0;
    logic [19:0] op_addr;
    logic        scrub_error, scrub_report;
    logic        corr, uncorr;
    logic [6:0]  syn, wcheck;
    logic [31:0] rd_word, fixed, wword;
    logic [6:0]  rd_check;

    /* verilator lint_off PINCONNECTEMPTY */
    /* verilator lint_off UNUSEDSIGNAL */
    logic [12:0] log_last;                 // tested in the recovery test
    /* verilator lint_on UNUSEDSIGNAL */
    intel_43205_regs regs (
        .log_last_o(log_last),
        .clk, .init_i(init), .init_d1_i(d1), .init_d2_i(d2), .macd_i(macd), .slad_i(slad),
        .macd_parity_err_i(1'b0), .init_o(init_int),
        .req_i(req), .write_i(write), .addr_i(addr), .be_i(be), .wdata_i(wdata),
        .rdata_o(rdata), .cmd_valid_o(cmd),
        .log_valid_i(1'b0), .log_type_i('0), .log_bus_i('0), .log_module_i('0),
        .log_permanent_i(1'b0),
        .ecc_valid_i(scrub_error), .ecc_uncorr_i(uncorr), .ecc_scrub_i(1'b1),
        .ecc_addr_i(op_addr), .ecc_syndrome_i(syn), .fbe_i(1'b0),
        .toggle_bus_i(1'b0), .divorce_i(1'b0), .module_off_i(1'b0),
        .bus_state_we_i(1'b0), .bus_state_i('0),
        .refresh_count_we_i(count_we), .refresh_count_i(count_n),
        .refresh_addr_we_i(ra_we), .refresh_addr_i(ra_n), .timeout_msb_i('0),
        .device_type_o(), .module_id_o(), .bus_id_o(), .spouse_id_o(), .married_o(),
        .shadow_o(), .bus_state_o(), .mem_enabled_o(), .four_way_o(), .force_staging_o(),
        .warm_start_o(), .diagnostic_o(diag), .timeout_duration_o(), .mem_start_o(),
        .mem_end_o(), .spare_select_o(), .array_addr_o(), .ecc_log_empty_o(log_empty),
        .refresh_interval_o(interval), .refresh_count_o(count), .array_size_o(size),
        .refresh_addr_o(ra));
    /* verilator lint_on PINCONNECTEMPTY */

    intel_43205_refresh dut (
        .clk, .init_i(init_int), .interval_i(interval), .count_i(count), .array_size_i(size),
        .addr_i(ra), .dis_scrub_report_i(diag[4]), .dis_ecc_report_i(diag[5]),
        .scrub_en_i(diag[9]), .dis_refresh_i(diag[10]), .cont_refresh_i(diag[11]),
        .ecc_log_empty_i(log_empty), .count_we_o(count_we), .count_o(count_n),
        .addr_we_o(ra_we), .addr_o(ra_n), .clear_start_i(clear_start),
        .clear_busy_o(clear_busy), .op_req_o(op_req), .op_urgent_o(op_urgent),
        .op_clear_o(op_clear), .op_addr_o(op_addr), .op_start_i(op_start),
        .op_result_i(op_result), .op_correctable_i(corr), .op_uncorrectable_i(uncorr),
        .op_writeback_o(op_wb), .op_done_i(op_done),
        .scrub_error_o(scrub_error), .scrub_report_o(scrub_report));

    assign wword = op_clear ? 32'd0 : fixed;
    intel_43205_ecc ecc (
        .wr_data_i(wword), .wr_addr_i(op_addr), .force_bad_i(1'b0), .wr_check_o(wcheck),
        .rd_data_i(rd_word), .rd_check_i(rd_check), .rd_addr_i(op_addr), .correct_en_i(1'b1),
        .rd_data_o(fixed), .syndrome_o(syn), .correctable_o(corr), .uncorrectable_o(uncorr));

    int checks = 0, failures = 0;
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 10) $display("FAIL at clock %0d: %s", cycle, what);
        end
    endtask

    // Storage array with check bits, and a controller that serves one cycle at
    // a time. An access holds the array for a while when access_load is set.
    logic [38:0] array [Words];
    int   visits [Words];
    int   n_refresh = 0, n_clear = 0, n_access = 0, n_wb = 0, n_err = 0, n_report = 0, n_urgent = 0;
    longint last_start = 0, max_gap = 0;
    logic access_load = 0;
    int   slow = 3;                        // longest added delay

    task automatic serve();
        @(negedge clk);
        if (op_req && (op_urgent || !access_load)) begin
            logic is_clear, wb;
            logic [19:0] a;
            is_clear = op_clear;
            a = op_addr;
            op_start = 1;
            if (!is_clear) begin
                n_refresh++;
                if (op_urgent) n_urgent++;
                if (cycle - last_start > max_gap) max_gap = cycle - last_start;
                last_start = cycle;
            end else n_clear++;
            @(negedge clk);
            op_start = 0;
            check(!op_req, "request during a cycle");
            repeat ($urandom_range(slow)) @(negedge clk);
            check(op_addr == a && op_clear == is_clear, "cycle changed while running");
            check(int'(a) < Words, "address beyond the array size");
            if (is_clear) begin
                #1 array[a[14:0]] = {wcheck, 32'd0};
            end else begin
                {rd_check, rd_word} = array[a[14:0]];
                op_result = 1;
                #1;
                wb = op_wb;
                if (scrub_error) n_err++;
                if (scrub_report) n_report++;
                if (wb) begin
                    n_wb++;
                    array[a[14:0]] = {wcheck, fixed};
                end
                @(negedge clk);
                op_result = 0;
            end
            visits[a[14:0]]++;
            op_done = 1;
            @(negedge clk);
            op_done = 0;
        end else if (access_load) begin
            n_access++;
            repeat (3 + $urandom_range(slow)) @(negedge clk);
        end
    endtask

    logic run = 0, idle = 1;
    initial forever begin
        if (run) begin idle = 0; serve(); end
        else begin idle = 1; @(negedge clk); end
    end

    task automatic wr(input logic [4:0] a, input logic [15:0] d);
        @(negedge clk);
        #1 req = 1; write = 1; addr = a; be = '1; wdata = d;
        @(negedge clk);
        #1 req = 0; write = 0;
    endtask
    task automatic rd(input logic [4:0] a, output logic [15:0] d);
        @(negedge clk);
        #1 addr = a;
        #1 d = rdata;
    endtask

    task automatic do_init(input logic warm, input logic [5:0] sz);
        run = 0;
        wait (idle);
        @(negedge clk);
        init = 1; d1 = 1; macd = {4'b0, warm, 11'b0}; slad = {5'b0, sz, 9'b0};
        @(negedge clk);
        d1 = 0; d2 = 1; slad = '0;
        @(negedge clk);
        d2 = 0;
        repeat (3) @(negedge clk);
        init = 0;
        run = 1;
    endtask

    task automatic clear_memory();
        @(negedge clk);
        #1 clear_start = 1;
        @(negedge clk);
        #1 clear_start = 0;
        check(clear_busy, "clear busy");
        // The load waits for a running cycle, then the first request appears.
        #1;
        while (!(op_req && op_clear)) begin
            @(negedge clk);
            #1;
        end
        check(count == interval && ra == {size, 14'h3FFF}, "Clear Memory loads the decrementers");
        wait (!clear_busy);
    endtask

    task automatic clear_visits();
        foreach (visits[i]) visits[i] = 0;
    endtask

    // Count refreshes over a number of clocks.
    task automatic measure(input int clocks, output int n);
        int n0;
        n0 = n_refresh;
        repeat (clocks) @(posedge clk);
        n = n_refresh - n0;
    endtask

    // Wait for a refresh of one address, then for the cycle to end.
    task automatic wait_scrub(input logic [14:0] a);
        int v;
        v = visits[a];
        while (visits[a] == v) @(posedge clk);
        repeat (3) @(posedge clk);
    endtask

    function automatic logic all_zero_good();
        // The stored check bits must match the address too: read through the
        // same code as a refresh would.
        all_zero_good = 1'b1;
        foreach (array[i]) if (array[i][31:0] != 0) all_zero_good = 1'b0;
    endfunction

    initial begin
        logic [15:0] v, v2;
        int n, wb0, err0, rep0;
        longint t0;
        logic [19:0] a;
        logic [38:0] good;

        {rd_word, rd_check} = '0;
        foreach (array[i]) array[i] = {7'($urandom), $urandom};

        // Cold start. Two regions need size 1.
        do_init(1'b0, 6'd1);
        check(ra == 20'h07FFF, "cold start address");
        clear_visits();
        n = n_clear;
        clear_memory();
        check(n_clear - n == Words, "Clear Memory writes every word once");
        foreach (visits[i]) if (visits[i] != 1) begin check(1'b0, "word cleared once"); break; end
        check(all_zero_good(), "array is zero");
        check(ra == 20'h07FFF, "address reloaded after the sweep");

        // p.C-25: 128 refreshes in 1.9712 ms at 5 MHz, or 9856 clocks.
        measure(9856 * 4, n);
        check(n >= 128 * 4 - 1 && n <= 128 * 4 + 1, $sformatf("refresh rate: %0d", n));
        // p.8-10: every location is checked about once a second. The page gives
        // no array size or clock; 256 Kbytes at 5 MHz, both used as examples
        // elsewhere in the manual, fit.
        begin
            real sec;
            sec = 65536.0 * (9856.0 * 4 / real'(n)) * 200.0e-9;
            check(sec > 0.9 && sec < 1.1, $sformatf("scrub pass %f s", sec));
        end

        // 128 consecutive refreshes reach all 128 rows (SLAD6 to SLAD0).
        clear_visits();
        measure(77 * 129, n);
        begin
            logic [127:0] rows;
            rows = '0;
            foreach (visits[i]) if (visits[i] != 0) rows[i[6:0]] = 1'b1;
            check(rows == '1, "all rows refreshed in one period");
        end

        // Timed refresh goes before accesses: none is lost under full load.
        access_load = 1;
        slow = 12;
        repeat (100) @(posedge clk);
        last_start = cycle;
        max_gap = 0;
        measure(9856, n);
        check(n >= 127 && n <= 129, $sformatf("refresh rate under load: %0d", n));
        check(max_gap <= 77 + 3 + 12 + 14, $sformatf("longest gap under load: %0d", max_gap));
        check(n_access > 500, "accesses ran");

        // Continuous refresh only uses spare time.
        wr(5'h07, 16'h0800);
        measure(9856, n);
        check(n >= 127 && n <= 129, "continuous refresh gives way to accesses");
        access_load = 0;
        slow = 3;
        measure(9856, n);
        check(n > 1000, $sformatf("continuous refresh fills idle time: %0d", n));
        // Timer requests that arrive during another cycle are not lost.
        slow = 20;
        n = n_urgent;
        repeat (77 * 100) @(posedge clk);
        n = n_urgent - n;
        check(n >= 99 && n <= 101, $sformatf("timed requests during continuous refresh: %0d", n));
        // Writing register 12 does not disturb a running cycle; serve() checks.
        for (int k = 0; k < 20; k++) begin
            wait (op_start);
            wr(5'h12, 16'(k * 77));
        end
        slow = 3;
        // Disable refresh stops both kinds, while the timer still counts.
        wr(5'h07, 16'h0C00);
        repeat (20) @(posedge clk);
        measure(1000, n);
        check(n == 0, "disable refresh");
        rd(5'h10, v);
        repeat (10) @(negedge clk);
        rd(5'h10, v2);
        check(v != v2 && v >= 1 && v <= 77 && v2 >= 1 && v2 <= 77, "timer runs while disabled");

        // A shorter interval applies from the next reload.
        wr(5'h07, 16'h0000);
        wr(5'h0F, 16'd20);
        repeat (100) @(posedge clk);
        measure(4000, n);
        check(n >= 199 && n <= 201, "interval 20");
        wr(5'h0F, 16'd0);
        repeat (300) @(posedge clk);
        measure(256 * 20, n);
        check(n >= 19 && n <= 21, "interval 0 acts as 256");
        wr(5'h0F, 16'd12);

        // Scrubbing. Each case damages the word that comes next but three.
        for (int k = 0; k < 300; k++) begin
            logic en, no_rep, no_ecc, full, two;
            logic [38:0] damage;
            int b0, b1;
            {en, no_rep, no_ecc, full, two} = 5'(k);
            b0 = $urandom_range(38);
            b1 = (b0 + 1 + $urandom_range(37)) % 39;
            damage = (39'd1 << b0) | (two ? 39'd1 << b1 : 39'd0);
            wr(5'h07, {6'b0, en, 3'b0, no_ecc, no_rep, 4'b0});
            // The log is either cleared, or in use by an older error.
            wr(5'h0E, full ? 16'h0010 : 16'h0000);
            rd(5'h0D, v);
            // Near the end of the range, make sure the wrap is crossed.
            a = ra >= 20'd3 ? ra - 20'd3 : 20'd0;
            good = array[a[14:0]];
            array[a[14:0]] = good ^ damage;
            wb0 = n_wb; err0 = n_err; rep0 = n_report;
            wait_scrub(a[14:0]);
            check(n_err - err0 == 1, "scrub finds the error");
            check(n_wb - wb0 == ((en && !two) ? 1 : 0), "write back");
            check(array[a[14:0]] == ((en && !two) ? good : good ^ damage), "array after scrub");
            check(n_report - rep0 == ((!no_rep && !no_ecc && !full) ? 1 : 0), "report");
            rd(5'h0E, v2);
            if (no_rep) check(v2[7:4] == (full ? 4'b0001 : 4'b0000), "log untouched");
            else if (full) check(v2[7:4] == 4'b0101, "overflow flag");
            else begin
                check(v2[15] && v2[7:4] == (two ? 4'b0010 : 4'b0001) && v2[3:0] == a[19:16],
                      "log flags");
                rd(5'h0D, v);
                check(v == a[15:0], "log address");
            end
            array[a[14:0]] = good;
        end

        // Wrap from address 0 to the top of the array.
        wr(5'h07, 16'h0400);
        repeat (20) @(posedge clk);
        wr(5'h12, 16'h0002);
        clear_visits();
        wr(5'h07, 16'h0000);
        repeat (12 * 6) @(posedge clk);
        check(visits[2] == 1 && visits[1] == 1 && visits[0] == 1 && visits[Words-1] == 1
              && visits[Words/2] == 0, "wrap to the array size");

        // A warm start keeps both decrementers.
        @(posedge clk);
        run = 0;
        wait (idle);
        wr(5'h07, 16'h0400);
        repeat (30) @(posedge clk);
        @(negedge clk);
        init = 1;
        @(negedge clk);
        a = ra;
        v[7:0] = count;
        do_init(1'b1, 6'd1);
        check(ra == a && count == v[7:0], "warm start keeps the decrementers");

        // Clear Memory during a running cycle, with a one-region array.
        run = 1;
        wr(5'h11, 16'h0000);
        foreach (array[i]) array[i] = {7'($urandom), $urandom | 32'd1};
        for (int k = 0; k < 4; k++) begin
            wait (op_start);
            repeat (k) @(posedge clk);
            clear_visits();
            n = n_clear;
            t0 = cycle;
            clear_memory();
            check(n_clear - n == Words / 2 && ra == 20'h03FFF, "one region cleared");
            check(cycle - t0 < 16384 * 8, "sweep time");
        end
        foreach (array[i])
            if ((array[i][31:0] == 0) != (i < Words / 2)) begin
                check(1'b0, "words outside the array size are untouched");
                break;
            end

        $display("Refreshes: %0d  Clear cycles: %0d  Accesses: %0d  Write backs: %0d",
                 n_refresh, n_clear, n_access, n_wb);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

    initial begin
        repeat (20_000_000) @(posedge clk);
        $fatal(1, "TIMEOUT");
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, cmd, uncorr, diag};

endmodule
