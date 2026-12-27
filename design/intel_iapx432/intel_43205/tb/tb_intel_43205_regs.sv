// Self-checking test of the 43205 register block.
//
// Bounds, INIT values and access rights of every field are read from
// spec/mcu_registers.tsv. Rules that the table only describes in words
// (conditional bus state writes, logs, command effects) are modelled below.
module tb_intel_43205_regs;

    logic clk = 0;
    always #100 clk <= !clk;

    logic        init, d1, d2, macd_perr, init_int;
    logic [15:0] macd;
    logic [19:0] slad;
    logic        req, write, cmd_valid;
    logic [4:0]  addr;
    logic [1:0]  be;
    logic [15:0] wdata, rdata;
    logic        log_valid, log_perm, ecc_valid, ecc_uncorr, ecc_scrub, fbe;
    logic [3:0]  log_type;
    logic [2:0]  log_bus;
    logic [5:0]  log_module;
    logic [19:0] ecc_addr;
    logic [6:0]  ecc_syn;
    logic        toggle, divorce, module_off, bs_we, rc_we, ra_we;
    logic [3:0]  bs;
    logic [7:0]  rc, tmsb;
    logic [19:0] ra;

    logic [15:0] o_type;
    logic [5:0]  o_module, o_spouse, o_spare, o_size;
    logic [2:0]  o_bus;
    logic        o_married, o_shadow, o_en, o_four, o_stage, o_warm, o_empty;
    logic [3:0]  o_bs;
    logic [13:0] o_diag;
    logic [7:0]  o_tdur, o_start, o_end, o_rint, o_rc;
    logic [19:0] o_aaddr, o_ra;

    /* verilator lint_off UNUSEDSIGNAL */
    logic [12:0] log_last;                 // tested in the recovery test
    /* verilator lint_on UNUSEDSIGNAL */
    intel_43205_regs dut (
        .log_last_o(log_last),
        .clk, .init_i(init), .init_d1_i(d1), .init_d2_i(d2), .macd_i(macd), .slad_i(slad),
        .macd_parity_err_i(macd_perr), .init_o(init_int),
        .req_i(req), .write_i(write), .addr_i(addr), .be_i(be), .wdata_i(wdata),
        .rdata_o(rdata), .cmd_valid_o(cmd_valid),
        .log_valid_i(log_valid), .log_type_i(log_type), .log_bus_i(log_bus),
        .log_module_i(log_module), .log_permanent_i(log_perm),
        .ecc_valid_i(ecc_valid), .ecc_uncorr_i(ecc_uncorr), .ecc_scrub_i(ecc_scrub),
        .ecc_addr_i(ecc_addr), .ecc_syndrome_i(ecc_syn), .fbe_i(fbe),
        .toggle_bus_i(toggle), .divorce_i(divorce), .module_off_i(module_off),
        .bus_state_we_i(bs_we), .bus_state_i(bs),
        .refresh_count_we_i(rc_we), .refresh_count_i(rc),
        .refresh_addr_we_i(ra_we), .refresh_addr_i(ra), .timeout_msb_i(tmsb),
        .device_type_o(o_type), .module_id_o(o_module), .bus_id_o(o_bus), .spouse_id_o(o_spouse),
        .married_o(o_married), .shadow_o(o_shadow), .bus_state_o(o_bs), .mem_enabled_o(o_en),
        .four_way_o(o_four), .force_staging_o(o_stage), .warm_start_o(o_warm),
        .diagnostic_o(o_diag), .timeout_duration_o(o_tdur), .mem_start_o(o_start),
        .mem_end_o(o_end), .spare_select_o(o_spare), .array_addr_o(o_aaddr),
        .ecc_log_empty_o(o_empty), .refresh_interval_o(o_rint), .refresh_count_o(o_rc),
        .array_size_o(o_size), .refresh_addr_o(o_ra));

    typedef struct {
        int    a, hi, lo;
        string init, access;
        logic  cold_only;
    } field_t;
    field_t fields [$];

    logic [15:0] model [32];
    logic [15:0] known [32];               // bits with a defined value
    logic [5:0]  ra_top;                   // hidden bits 19:14 of register 12
    logic        ra_top_known = 0;
    logic [31:0] cmd_rd, cmd_wr;           // command registers by direction
    int checks = 0, failures = 0;
    int n_warm = 0, n_cold = 0, n_bad = 0;

    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 10) $display("FAIL at %0t: %s", $time, what);
        end
    endtask

    function automatic logic has(input string s, input string t);
        has = 1'b0;
        for (int i = 0; i + t.len() <= s.len(); i++)
            if (s.substr(i, i + t.len() - 1) == t) has = 1'b1;
    endfunction

    task automatic load_fields(input string dir);
        int fd;
        string line, col [9];
        field_t f;
        cmd_rd = '0;
        cmd_wr = '0;
        fd = $fopen({dir, "/mcu_registers.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_registers.tsv");
        while ($fgets(line, fd) != 0) begin
            int n, from;
            if (line.len() < 5 || line[0] == "#" || line[0] == "a") continue;
            foreach (col[i]) col[i] = "";
            n = 0;
            from = 0;
            for (int i = 0; i < line.len(); i++) begin
                if (line[i] == "\t" || line[i] == "\n") begin
                    if (i > from && n < 9) col[n] = line.substr(from, i - 1);
                    n++;
                    from = i + 1;
                end
            end
            f.a = col[0].atohex();
            f.hi = col[3].atoi();
            f.lo = col[4].atoi();
            f.init = col[5];
            f.access = col[6];
            f.cold_only = has(col[8], "cold INIT") || has(col[8], "kept on warm");
            if (has(f.access, "CR")) cmd_rd[f.a] = 1'b1;
            if (has(f.access, "CW")) cmd_wr[f.a] = 1'b1;
            if (!has(f.access, "C")) fields.push_back(f);
        end
        $fclose(fd);
        // 70 rows, 11 of them commands (App. C).
        check(fields.size() == 59, "number of register fields");
        check($countones(cmd_rd | cmd_wr) == 11, "number of command registers");
    endtask

    // Value on the pins named by an INIT entry such as "D1.18:17" or "MACD11".
    function automatic logic [15:0] pins(input string s, input logic [19:0] p1, p2,
                                         input logic [15:0] m);
        logic [19:0] v;
        int lo, i;
        v = s[0] == "M" ? {4'b0, m} : s[1] == "1" ? p1 : p2;
        i = s[0] == "M" ? 4 : 3;
        lo = 0;
        for (int k = i; k < s.len(); k++)
            lo = s[k] == ":" ? 0 : lo * 10 + int'(s[k]) - 48;
        pins = 16'(v >> lo);
    endfunction

    function automatic logic [15:0] mask(input field_t f);
        mask = 16'(((32'd1 << (f.hi - f.lo + 1)) - 1) << f.lo);
    endfunction

    task automatic model_init(input logic [19:0] p1, p2, input logic [15:0] m);
        foreach (fields[i]) begin
            field_t f;
            logic [15:0] v, w;
            f = fields[i];
            w = mask(f);
            if (f.init == "kept" || f.init == "-") continue;
            if (f.cold_only && m[11]) continue;
            if (f.init == "mask") v = 16'd0;        // DeviceVersion default
            else if (has(f.init, "D")) v = pins(f.init, p1, p2, m);
            else v = 16'(f.init.atoi());
            // One pin sets two of the four bus state bits (p.C-13).
            if (f.a == 6 && f.lo == 3) v = p1[16] ? 16'b0101 : 16'b0000;
            model[f.a] = (model[f.a] & ~w) | ((v << f.lo) & w);
            known[f.a] |= w;
        end
        if (!m[11]) begin
            ra_top = p1[14:9];
            ra_top_known = 1'b1;
        end
    endtask

    task automatic idle();
        {req, write, addr, be, wdata} = '0;
        {log_valid, log_type, log_bus, log_module, log_perm} = '0;
        {ecc_valid, ecc_uncorr, ecc_scrub, ecc_addr, ecc_syn, fbe} = '0;
        {toggle, divorce, module_off, bs_we, bs, rc_we, rc, ra_we, ra} = '0;
    endtask

    task automatic do_init(input logic warm, input logic bad_id, input logic bad_macd);
        logic [19:0] p1, p2;
        logic [15:0] m;
        p1 = 20'($urandom);
        p2 = 20'($urandom);
        m = 16'($urandom);
        m[11] = warm;
        p1[7] = (^p1[6:1]) ^ bad_id;
        @(negedge clk);
        idle();
        init = 1;
        repeat ($urandom_range(3)) @(negedge clk);
        d1 = 1; slad = p1; macd = m; macd_perr = bad_macd;
        @(negedge clk);
        d1 = 0; d2 = 1; slad = p2; macd = 16'($urandom); macd_perr = 1'($urandom);
        @(negedge clk);
        d2 = 0; slad = 20'($urandom);
        repeat ($urandom_range(3)) @(negedge clk);
        init = 0;
        model_init(p1, p2, m);
        #1 check(init_int == (bad_id || bad_macd), "locked in INIT");
    endtask

    task automatic compare();
        logic [15:0] want;
        for (int a = 0; a < 32; a++) begin
            // Undriven reads must not disturb anything: no request is made.
            addr = 5'(a);
            #1;
            want = model[a];
            if (a == 8) want[15:8] = tmsb;
            check(((rdata ^ want) & known[a]) == 0,
                  $sformatf("register %h: read %h, expected %h, known %h", a, rdata, want, known[a]));
        end
        // Outputs must show the same contents as the registers.
        check(o_type == model[1] && o_module == model[2][5:0] && o_bus == model[2][10:8]
              && o_spouse == model[5][5:0], "identity outputs");
        check({o_warm, o_stage, o_four, o_en, o_bs, 1'b0, o_shadow, o_married} == model[6][10:0],
              "state outputs");
        check(o_diag == model[7][13:0] && o_tdur == model[8][7:0]
              && {o_end, o_start} == model[9], "control outputs");
        check(o_spare == model[10][5:0] && o_aaddr == {model[12][3:0], model[11]}
              && o_empty == (model[14][5:4] == 0), "array outputs");
        check(o_rint == model[15][7:0] && o_size == model[17][13:8]
              && ((o_rc ^ model[16][7:0]) & known[16][7:0]) == 0
              && (!ra_top_known || o_ra == {ra_top, model[18][13:0]}), "refresh outputs");
    endtask

    // Apply one clock of the current inputs to the model.
    task automatic model_step();
        logic [15:0] bytes, w;
        logic diag4;
        diag4 = model[7][4];
        // Hardware counters lose to a software write.
        if (rc_we) begin model[16][7:0] = rc; known[16][7:0] = '1; end
        if (ra_we) begin {ra_top, model[18][13:0]} = ra; ra_top_known = 1'b1; end
        if (req && write) begin
            bytes = {{8{be[1]}}, {8{be[0]}}};
            foreach (fields[i]) begin
                if (fields[i].a != int'(addr) || !has(fields[i].access, "W")) continue;
                w = mask(fields[i]) & bytes;
                if (addr == 5'h06 && fields[i].lo == 3 && !model[7][12]) continue;
                model[addr] = (model[addr] & ~w) | (wdata & w);
                known[addr] |= w;
            end
            if (addr == 5'h12 && be == 2'b11) ra_top = '0;
        end
        // Hardware changes to State win over a write.
        if (divorce) model[6][0] = 1'b0;
        if (module_off) model[6][7] = 1'b0;
        if (bs_we) model[6][6:3] = bs;
        if (toggle) model[2][9] = !model[2][9];
        if (fbe) model[14][7] = 1'b1;
        if (ecc_valid && !(ecc_scrub && diag4)) begin
            if (model[14][5:4] != 0) model[14][6] = 1'b1;
            else begin
                model[14][15:8] = {ecc_scrub, ecc_syn};
                model[14][5:4] = ecc_uncorr ? 2'b10 : 2'b01;
                {model[14][3:0], model[13]} = ecc_addr;
                known[13] = '1;
                known[14] = '1;
            end
        end
        if (log_valid) begin
            logic [1:0] n;
            logic p;
            n = model[0][14:13];
            p = model[0][15];
            if (log_type == 4'd3) begin n = 0; p = 1'b1; end
            else begin
                p = log_perm || (n != 0 && p);
                n = n == 3 ? 2'd3 : n + 2'd1;
            end
            model[0] = {p, n, log_type, log_bus, log_module};
            known[0] = '1;
        end
    endtask

    function automatic logic often(input int n);
        often = $urandom_range(n - 1) == 0;
    endfunction

    task automatic random_step(input logic quiet);
        @(negedge clk);
        idle();
        tmsb = 8'($urandom);
        req = !often(4);
        write = !often(4);
        addr = 5'($urandom);
        if (often(3)) addr = often(2) ? 5'h0E : 5'h07;
        be = 2'($urandom);
        wdata = 16'($urandom);
        if (!quiet) begin
            log_valid = often(6);  log_type = often(5) ? 4'd3 : 4'($urandom);
            log_bus = 3'($urandom); log_module = 6'($urandom); log_perm = often(3);
            ecc_valid = often(4);  ecc_uncorr = often(2); ecc_scrub = often(2);
            ecc_addr = 20'($urandom); ecc_syn = 7'($urandom); fbe = often(12);
            toggle = often(8); divorce = often(8); module_off = often(8);
            bs_we = often(8); bs = 4'($urandom);
            rc_we = often(2); rc = 8'($urandom);
            ra_we = often(2); ra = 20'($urandom);
        end
        #1;
        check(cmd_valid == (req && (write ? cmd_wr[addr] : cmd_rd[addr])), "command decode");
        model_step();
        @(posedge clk);
        #1;
        idle();
        compare();
    endtask

    // After bad parity nothing answers and nothing changes until the next INIT.
    task automatic locked_steps();
        logic [15:0] held [32];
        for (int a = 0; a < 32; a++) begin addr = 5'(a); #1; held[a] = rdata; end
        for (int k = 0; k < 40; k++) begin
            @(negedge clk);
            req = 1; write = 1'(k); addr = 5'($urandom); be = '1; wdata = 16'($urandom);
            {log_valid, ecc_valid, fbe, toggle, bs_we, rc_we, ra_we} = '1;
            bs = 4'($urandom); ra = 20'($urandom); rc = 8'($urandom);
            #1 check(init_int && !cmd_valid, "locked chip starts a command");
        end
        @(posedge clk);
        #1 idle();
        for (int a = 0; a < 32; a++) begin
            addr = 5'(a);
            #1;
            if (a != 8) check(rdata == held[a], "locked chip changed a register");
        end
    endtask

    initial begin
        string dir;
        if (!$value$plusargs("SPEC=%s", dir)) dir = "spec";
        {init, d1, d2, macd, slad, macd_perr, tmsb} = '0;
        idle();
        foreach (model[a]) begin model[a] = '0; known[a] = '1; end
        load_fields(dir);
        // Fields without a defined INIT value start out unknown.
        foreach (fields[i])
            if (fields[i].init == "kept" || fields[i].init == "-") known[fields[i].a] &= ~mask(fields[i]);
        for (int r = 0; r < 400; r++) begin
            logic w;
            w = r > 0 && often(2);
            if (w) n_warm++; else n_cold++;
            do_init(w, 1'b0, 1'b0);
            compare();
            repeat (60) random_step(r % 4 == 0);
            if (r % 8 == 7) begin
                n_bad++;
                do_init(1'b1, r[3], !r[3]);
                locked_steps();
            end
        end
        $display("Cold starts: %0d  Warm starts: %0d  Bad parity: %0d", n_cold, n_warm, n_bad);
        check(n_cold > 100 && n_warm > 100 && n_bad == 50, "every kind of start was tested");
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

endmodule
