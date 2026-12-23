// Self-checking test of the 43204 register block.
//
// Bounds, INIT values and access rights of every field are read from
// spec/biu_registers.tsv, and the INIT pins again from spec/biu_init.tsv. Rules that the
// tables only describe in words (log, IPC, activity, command effects) are modelled below.
module tb_intel_43204_regs;

    logic clk = 0;
    always #100 clk <= !clk;

    logic        init, macd_perr, init_int;
    logic [15:0] acd, macd;
    logic        req, write, own, cmd, ipc_send;
    logic [4:0]  addr;
    logic [1:0]  be;
    logic [15:0] wdata, rdata;
    logic        log_valid, log_perm, divorce, module_off, bs_we, bad_access, merl_sent, prq;
    logic [3:0]  log_type, bs;
    logic [2:0]  log_bus, ipc_set, ipc_clear;
    logic [5:0]  log_module;
    logic [7:0]  tmsb;

    logic [12:0] o_log;
    logic        o_master, o_bchk, o_red, o_married, o_shadow, o_noretry, o_disable;
    logic [5:0]  o_module, o_logical, o_spouse;
    logic [2:0]  o_bus, o_ipc, o_mask;
    logic [3:0]  o_bs;
    logic [6:0]  o_diag;
    logic [7:0]  o_tdur, o_start, o_end, o_pid;
    logic [15:0] o_test;

    intel_43204_regs dut (
        .clk, .init_i(init), .acd_i(acd), .macd_i(macd), .macd_parity_err_i(macd_perr),
        .init_o(init_int), .req_i(req), .write_i(write), .own_i(own), .addr_i(addr), .be_i(be),
        .wdata_i(wdata), .rdata_o(rdata), .cmd_valid_o(cmd), .ipc_send_o(ipc_send),
        .log_valid_i(log_valid), .log_type_i(log_type), .log_bus_i(log_bus),
        .log_module_i(log_module), .log_permanent_i(log_perm), .divorce_i(divorce),
        .module_off_i(module_off), .bus_state_we_i(bs_we), .bus_state_i(bs),
        .bad_access_i(bad_access), .ipc_set_i(ipc_set), .ipc_clear_i(ipc_clear),
        .merl_sent_i(merl_sent), .prq_i(prq), .timeout_msb_i(tmsb), .log_last_o(o_log),
        .master_o(o_master), .bchk_enable_o(o_bchk), .redundant_o(o_red), .module_id_o(o_module),
        .bus_id_o(o_bus), .logical_id_o(o_logical), .spouse_id_o(o_spouse),
        .married_o(o_married), .shadow_o(o_shadow), .dis_retry_o(o_noretry),
        .bus_state_o(o_bs), .disable_o(o_disable), .diagnostic_o(o_diag),
        .timeout_duration_o(o_tdur), .mem_start_o(o_start), .mem_end_o(o_end),
        .processor_id_o(o_pid), .test_data_o(o_test), .ipc_o(o_ipc), .mask_o(o_mask));

    typedef struct {
        int    a, hi, lo;
        string name, init, access;
    } field_t;
    field_t fields [$], params [$];        // params: a is 0 for ACD, 1 for MACD

    logic [15:0] model [32], known [32];   // known: bits with a defined value
    logic        master, was_reset = 0;
    logic [31:0] cmd_rd = 0, cmd_wr = 0, seen_wr = 0;
    int checks = 0, failures = 0, n_bad = 0, n_cmd = 0, n_ipc_both = 0, n_ws = 0;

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

    function automatic void columns(input string line, output string col [9]);
        int n, from;
        n = 0; from = 0;
        foreach (col[i]) col[i] = "";
        for (int i = 0; i < line.len(); i++) if (line[i] == "\t" || line[i] == "\n") begin
            if (i > from && n < 9) col[n] = line.substr(from, i - 1);
            n++;
            from = i + 1;
        end
    endfunction

    task automatic load(input string dir);
        int fd;
        string line, col [9];
        field_t f;
        fd = $fopen({dir, "/biu_registers.tsv"}, "r");
        if (fd == 0) $fatal(1, "no biu_registers.tsv");
        while ($fgets(line, fd) != 0) if (line.len() > 5 && line[0] != "#" && line[0] != "a") begin
            columns(line, col);
            f.a = col[0].atohex();
            f.name = col[2];
            f.hi = col[3].atoi();
            f.lo = col[4].atoi();
            f.init = col[5];
            f.access = col[6];
            if (f.access == "CR") cmd_rd[f.a] = 1'b1;
            else if (f.access == "CW") cmd_wr[f.a] = 1'b1;
            else fields.push_back(f);
        end
        $fclose(fd);
        check(fields.size() == 39 && $countones(cmd_rd | cmd_wr) == 6, "45 rows, 6 of them commands");
        fd = $fopen({dir, "/biu_init.tsv"}, "r");
        if (fd == 0) $fatal(1, "no biu_init.tsv");
        while ($fgets(line, fd) != 0) if (line.len() > 5 && line[0] != "#" && line[0] != "b") begin
            columns(line, col);
            f.a = col[0] == "MACD" ? 1 : 0;
            f.hi = col[1].atoi();
            f.lo = col[2].atoi();
            f.name = col[3];
            params.push_back(f);
        end
        $fclose(fd);
        check(params.size() == 9, "INIT parameters");
    endtask

    function automatic logic [15:0] mask_of(input field_t f);
        mask_of = 16'(((32'd1 << (f.hi - f.lo + 1)) - 1) << f.lo);
    endfunction

    // Pins named by an INIT entry: "ACD13:8", "MACD10:8", or "ACD8:13" for reversed order.
    function automatic logic [15:0] pins(input string s);
        int i, a, b;
        logic [15:0] v;
        i = s[0] == "M" ? 4 : 3;
        v = s[0] == "M" ? macd : acd;
        a = 0;
        while (i < s.len() && s[i] != ":") begin a = a * 10 + int'(s[i]) - 48; i++; end
        b = i < s.len() ? 0 : a;
        i++;
        for (; i < s.len(); i++) b = b * 10 + int'(s[i]) - 48;
        pins = '0;
        for (int k = 0; k <= (a > b ? a - b : b - a); k++) pins[k] = v[a > b ? b + k : b - k];
    endfunction

    // The value of a named parameter on the pins, from the other table.
    function automatic logic [15:0] param(input string name);
        param = '0;
        foreach (params[i]) if (params[i].name == name)
            param = ((params[i].a == 1 ? macd : acd) & mask_of(params[i])) >> params[i].lo;
    endfunction

    task automatic model_init();
        foreach (fields[i]) begin
            field_t f;
            logic [15:0] v, w;
            f = fields[i];
            w = mask_of(f);
            if (f.init == "kept" || f.init == "-") continue;
            if (f.init == "mask") v = 16'd0;                 // DeviceVersion default
            else if (has(f.init, "ACD")) v = pins(f.init);
            else v = 16'(f.init.atoi());
            if (f.name == "bus state") v = acd[7] ? 16'b0101 : 16'b0000;
            model[f.a] = (model[f.a] & ~w) | ((v << f.lo) & w);
            known[f.a] |= w;
        end
        master = 1'(param("master"));
        check(model[2][5:0] == 6'(param("processor ID")) && model[10][7:0] == 8'(param("processor ID"))
              && model[2][10:8] == 3'(param("bus ID")) && model[1][12:11] == 2'(param("board type"))
              && model[1][10:8] == 3'(param("processor type")), "the two tables agree");
    endtask

    task automatic idle();
        {req, write, own, addr, be, wdata} = '0;
        {log_valid, log_type, log_bus, log_module, log_perm} = '0;
        {divorce, module_off, bs_we, bs, bad_access, ipc_set, ipc_clear, merl_sent, prq} = '0;
    endtask

    task automatic do_init(input logic bad_id, input logic bad_macd);
        @(negedge clk);
        idle();
        init = 1;
        // Only the last clock counts (ledger J29).
        repeat ($urandom_range(6)) begin
            acd = 16'($urandom); macd = 16'($urandom); macd_perr = 1'($urandom);
            @(negedge clk);
        end
        acd = 16'($urandom);
        macd = 16'($urandom);
        acd[1] = (^acd[13:8]) ^ bad_id;
        macd_perr = bad_macd;
        model_init();
        @(negedge clk);
        init = 0;
        acd = 16'($urandom); macd = 16'($urandom); macd_perr = 1'($urandom);
        #1 check(init_int == (bad_id || bad_macd), "locked in INIT");
    endtask

    task automatic compare();
        logic [15:0] want;
        for (int a = 0; a < 32; a++) begin
            addr = 5'(a);
            own = 1'($urandom);
            #1;
            want = model[a];
            if (a == 8) want[15:8] = tmsb;
            if (a == 27 && !own) want = model[11];
            if (a != 0 || was_reset)
                check(((rdata ^ want) & (a == 0 ? known[0] : 16'hFFFF)) == 0,
                      $sformatf("register %h: read %h, expected %h", a, rdata, want));
        end
        check({o_red, o_bchk} == model[1][12:11] && o_master == master && o_module == model[2][5:0]
              && o_bus == model[2][10:8] && o_logical == model[4][5:0]
              && o_spouse == model[5][5:0], "identity outputs");
        check({o_disable, o_bs, o_noretry, o_shadow, o_married} == model[6][7:0]
              && o_diag == model[7][6:0], "state outputs");
        check(o_tdur == model[8][7:0] && {o_end, o_start} == model[9] && o_pid == model[10][7:0]
              && o_test == model[11] && o_ipc == model[12][2:0] && o_mask == model[13][2:0]
              && ((o_log ^ model[0][12:0]) & known[0][12:0]) == 0, "control outputs");
    endtask

    // Apply one clock of the current inputs to the model.
    task automatic model_step();
        logic [15:0] w;
        logic no_recovery, old_merl;
        no_recovery = model[7][1];
        old_merl = model[26][0];
        if (req && write) begin
            seen_wr[addr] = 1'b1;
            foreach (fields[i]) begin
                if (fields[i].a != int'(addr) || !has(fields[i].access, "W")
                    || fields[i].access == "WO") continue;
                w = mask_of(fields[i]) & {{8{be[1]}}, {8{be[0]}}};
                model[addr] = (model[addr] & ~w) | (wdata & w);
            end
            if (addr == 5'h1A && be[0] && !wdata[1]) model[26][1] = 1'b0;
        end
        // Hardware changes win over a write, and new events over clearing.
        if (divorce) model[6][0] = 1'b0;
        if (module_off) model[6][7] = 1'b1;
        if (bs_we) model[6][6:3] = bs;
        if (bad_access) model[7][6] = 1'b1;
        for (int i = 0; i < 3; i++) begin
            if (ipc_clear[i]) model[12][i] = 1'b0;
            if (ipc_set[i] && !(i == 2 && no_recovery)) model[12][i] = 1'b1;
            if (ipc_clear[i] && ipc_set[i]) n_ipc_both++;
        end
        if (merl_sent) model[26][0] = !old_merl;
        if (prq) model[26][1] = 1'b1;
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
        own = often(2);
        addr = 5'($urandom);
        if (often(3)) addr = often(2) ? 5'h06 : 5'h07;
        if (often(8)) addr = 5'h1A;
        be = 2'($urandom);
        wdata = 16'($urandom);
        // The pins move freely outside INIT.
        acd = 16'($urandom); macd = 16'($urandom); macd_perr = 1'($urandom);
        if (!quiet) begin
            log_valid = often(6);  log_type = often(5) ? 4'd3 : 4'($urandom);
            log_bus = 3'($urandom); log_module = 6'($urandom); log_perm = often(3);
            divorce = often(8); module_off = often(8); bs_we = often(8); bs = 4'($urandom);
            bad_access = often(8); merl_sent = often(4); prq = often(4);
            ipc_set = 3'($urandom) & 3'($urandom); ipc_clear = 3'($urandom);
        end
        #1;
        check(cmd == (req && (write ? cmd_wr[addr] : cmd_rd[addr] && !own)), "command decode");
        check(ipc_send == (req && write && addr == 5'h0C && be[0]), "message to send");
        if (cmd) n_cmd++;
        if (req && write && be[0] && addr == 5'h06 && (divorce || module_off || bs_we)) n_ws++;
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
            idle();
            req = 1; write = 1'(k); addr = 5'($urandom); be = '1; wdata = 16'($urandom);
            {log_valid, bs_we, bad_access, merl_sent, prq, divorce} = '1;
            ipc_set = '1; bs = 4'($urandom);
            acd = 16'($urandom); macd = 16'($urandom);
            #1 check(init_int && !cmd && !ipc_send, "locked chip starts something");
        end
        @(posedge clk);
        #1 idle();
        for (int a = 0; a < 32; a++) begin
            addr = 5'(a);
            #1;
            // Log fields are only defined once a report has been logged.
            if (a != 8) check(((rdata ^ held[a]) & (a == 0 ? known[0] : 16'hFFFF)) == 0,
                              "locked chip changed a register");
        end
        n_bad++;
    endtask

    initial begin
        string dir;
        if (!$value$plusargs("SPEC=%s", dir)) dir = "spec";
        foreach (model[i]) begin model[i] = '0; known[i] = '0; end
        {init, acd, macd, macd_perr, tmsb} = '0;
        idle();
        load(dir);
        for (int round = 0; round < 200; round++) begin
            do_init(1'b0, 1'b0);
            was_reset = 1;
            compare();
            repeat (100) random_step(round % 4 == 0);
            if (round % 5 == 4) begin
                do_init(1'(round), 1'(!round[0] || often(2)));
                locked_steps();
            end
        end
        // A module ID that goes bad later locks the chip too (p.9-1).
        do_init(1'b0, 1'b0);
        @(negedge clk);
        dut.module_id_o[3] = !dut.module_id_o[3];
        @(posedge clk);
        #1 check(init_int, "module ID failure");
        locked_steps();
        do_init(1'b0, 1'b0);
        compare();
        check((~seen_wr) == 0 && n_cmd > 100 && n_bad > 20 && n_ipc_both > 100 && n_ws > 100,
              "every case seen");
        $display("Commands: %0d  Locked: %0d  State written during a hardware change: %0d", n_cmd, n_bad, n_ws);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED"); else $fatal(1, "TEST FAILED");
        $finish;
    end

endmodule
