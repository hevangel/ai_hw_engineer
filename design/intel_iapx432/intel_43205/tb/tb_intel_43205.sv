// Pin-level test of the complete 43205: a master and a checker share one memory bus,
// one storage board and the error report lines, through the documented pads only.
//
// Every input is valid only around the clock edge that 210963-001 pp.28 to 30 gives
// for it and is noise the rest of the time. Every output may change only after its
// edge. INIT parameters come from mcu_registers.tsv, and the report that a fault on
// each pin must cause from mcu_pins.tsv.

/* verilator lint_off BLKSEQ */
/* verilator lint_off INITIALDLY */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDSIGNAL */
module tb_intel_43205;

    // One clock is 40 units: CLKA rises at 0, CLKB at 10, CLKA falls at 20.
    localparam int Setup = 4, Hold = 4;
    logic clka = 0, clkb = 0;
    longint cycle = 0;
    int checks = 0, failures = 0;
    string phase = "start";
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 15) $display("FAIL at clock %0d (%s): %s", cycle, phase, what);
        end
    endtask

    // -------------------------------------------------------------- the pins
    logic        init_n = 1;
    tri1  [15:0] macd;
    tri1  [2:0]  ctl;
    tri1  [1:0]  chk;
    tri0         mbout;
    tri1  [19:0] slad;
    tri1         ras_n, we_n, dein_n;
    tri0         refresh;
    logic        rq_n = 1, cont_n = 1, berl1_n = 1, berl2_n = 1;
    logic [1:0]  berlout_n, bussel, bchk, bchkin_m;
    logic [15:0] bus_macd = '1;
    logic [2:0]  bus_ctl = '1;
    logic [1:0]  bus_chk = '1;
    logic [19:0] board_slad = '1;
    logic        board_oe = 0;
    // The bus buffers follow MBOUT.
    assign macd = mbout ? 16'hzzzz : bus_macd;
    assign ctl  = mbout ? 3'bzzz : bus_ctl;
    assign chk  = mbout ? 2'bzz : bus_chk;
    assign slad = board_oe ? board_slad : 20'hzzzzz;

    wire mcu_bus_oe  = chip[0].mcu.bus_oe || chip[1].mcu.bus_oe;
    wire mcu_slad_oe = chip[0].mcu.slad_oe || chip[1].mcu.slad_oe;
    for (genvar k = 0; k < 2; k++) begin : chip
        intel_43205 mcu (
            .clka, .clkb, .init_n, .macd, .ctl, .chk, .mbout, .rq_n, .cont_n, .berl1_n,
            .berl2_n, .berlout_n(berlout_n[k]), .bussel(bussel[k]), .bchk(bchk[k]),
            .bchkin_m(bchkin_m[k]), .slad, .ras_n, .we_n, .dein_n, .refresh, .abchk(1'b1));
    end

    // A pin shorted to its high level while the MCU drives it.
    logic [15:0] f_macd = 0;
    logic [2:0]  f_ctl = 0;
    logic [1:0]  f_chk = 0;
    logic [19:0] f_slad = 0;
    logic        f_mbout = 0, f_ras = 0, f_we = 0, f_dein = 0, f_refresh = 0;
    for (genvar i = 0; i < 16; i++) begin : short_macd assign macd[i] = f_macd[i] && mcu_bus_oe ? 1'b1 : 1'bz; end
    for (genvar i = 0; i < 3; i++) begin : short_ctl assign ctl[i] = f_ctl[i] && mcu_bus_oe ? 1'b1 : 1'bz; end
    for (genvar i = 0; i < 2; i++) begin : short_chk assign chk[i] = f_chk[i] && mcu_bus_oe ? 1'b1 : 1'bz; end
    for (genvar i = 0; i < 20; i++) begin : short_slad assign slad[i] = f_slad[i] && mcu_slad_oe ? 1'b1 : 1'bz; end
    assign mbout   = f_mbout ? 1'b1 : 1'bz;
    assign ras_n   = f_ras ? 1'b1 : 1'bz;
    assign we_n    = f_we ? 1'b1 : 1'bz;
    assign dein_n  = f_dein ? 1'b1 : 1'bz;
    // Without a master the board asks for the parameters itself.
    logic        board_dein = 0;
    assign dein_n  = board_dein ? 1'b0 : 1'bz;
    assign refresh = f_refresh ? 1'b1 : 1'bz;

    // ------------------------------------------------- when outputs may change
    logic edges_on = 0, init_steady = 0;
    int   n_edges [4];
    task automatic edge_at(input int want, input int kind, input string what);
        if (!edges_on) return;
        n_edges[kind]++;
        check(int'($time % 40) == want, $sformatf("%s changes at %0d, not %0d", what, $time % 40, want));
    endtask
    always @(macd or ctl or chk) if (mbout && mcu_bus_oe) edge_at(10, 0, "MACD, CTL, CHK");
    always @(bchk) edge_at(10, 1, "BCHK");
    always @(mbout or berlout_n or bussel) edge_at(0, 2, "MBOUT, BERLOUT, BUSSEL");
    always @(slad) if (mcu_slad_oe) edge_at(20, 3, "SLAD");
    always @(ras_n or we_n or dein_n or refresh) edge_at(20, 3, "RAS, WE, DEIN, REFRESH");
    logic started = 0;                     // the first INIT is over
    int   low_for = 0, idle_pins = 0;
    logic no_master = 0;
    // The longest storage cycle a chip can wake up in. The parameters must wait for it.
    int   dein_in_ras = 0;
    initial begin
        #1;
        chip[0].mcu.u_core.u_storage.state = 4'd2;
        chip[1].mcu.u_core.u_storage.state = 4'd2;
        chip[0].mcu.u_core.u_storage.timer = 4'd15;
        chip[1].mcu.u_core.u_storage.timer = 4'd15;
    end
    always @(posedge clka) if (cycle > 3) begin
        dein_in_ras <= ras_n ? 0 : dein_in_ras + int'(!dein_n);
        check(dein_in_ras <= 2, "parameters are not read during a storage cycle");
    end
    always @(posedge clka) if (started) begin
        check(!(chip[0].mcu.bus_oe && chip[1].mcu.bus_oe)
              && !(chip[0].mcu.slad_oe && chip[1].mcu.slad_oe), "only the master drives");
        check(!(board_oe && mcu_slad_oe), "one driver on SLAD");
        // DEIN is low for two clocks, in INIT too, unless INIT begins or ends within them.
        low_for <= dein_n || f_dein ? 0 : low_for + 1;
        check(low_for <= 2, "DEIN is low for two clocks");
        if (init_steady && dein_n && low_for != 0) check(low_for == 2, "a pair of parameters");
        if (no_master) begin
            idle_pins++;
            check(!mbout && ras_n && we_n && dein_n && !refresh && !mcu_bus_oe && !mcu_slad_oe,
                  "a checker drives no shared pin");
        end
    end

    // -------------------------------------------------------- clocks and noise
    // Values for the next edge; outside their window the inputs carry noise.
    logic [15:0] nx_macd = '1;
    logic [2:0]  nx_ctl = '1;
    logic [1:0]  nx_chk = 2'b11, role = 2'b01;
    logic        nx_rq = 0, nx_cont = 0;
    logic [1:0]  nx_line;                  // BERL1 and BERL2, 1 is a low pin
    logic        send_line = 0, nx_init = 0;
    logic [19:0] nx_slad = '1;
    logic        nx_board = 0;
    assign nx_line = {2{send_line || berlout_n != 2'b11}};
    initial begin
      #(40 - 10);                          // CLKA rises at multiples of 40
      forever begin
        // before CLKA rises
        #(10 - Setup);
        init_n <= !nx_init;
        bus_macd <= nx_macd; bus_ctl <= nx_ctl; bus_chk <= nx_chk;
        {berl2_n, berl1_n} <= ~nx_line;
        bchkin_m <= nx_init ? role : {2{chip[0].mcu.master ? bchk[0] : bchk[1]}};
        #(Setup);
        clka = 1; cycle++;
        #(Hold);
        {bus_macd, bus_ctl, bus_chk} <= 21'($urandom);
        {berl2_n, berl1_n} <= 2'($urandom);
        if (!nx_init) bchkin_m <= 2'($urandom);
        #(10 - Hold) clkb = 1;
        #(10 - Setup);
        rq_n <= !nx_rq; cont_n <= !nx_cont;
        board_oe <= nx_board; board_slad <= nx_slad;
        #(Setup) clka = 0;
        board_dein = nx_init && role == 2'b00 && cycle % 16 < 2;
        #(Hold);
        {rq_n, cont_n} <= 2'($urandom);
        if (nx_board) board_slad <= 20'($urandom);
        #(10 - Hold) clkb = 0;
      end
    end

    // -------------------------------------------------------- the memory board
    // During INIT the board answers DEIN with its parameters (ledger K54, K55).
    logic [39:0] mem [1 << 16];
    // Writes to take back at the next INIT
    logic [55:0] undo [$];                 // address and data
    logic [55:0] undone;
    logic        keep_undo = 0, restore = 0;
    logic [19:0] d1 = 0, d2 = 0, first_half;
    logic [15:0] cell_addr;
    logic        ras_q = 0, dein_q = 0;
    int          n_param = 0;
    always @(posedge clka) begin
        nx_board = !dein_n;
        if (!dein_n) nx_slad = !init_n ? (dein_q ? d2 : d1)
                                       : dein_q ? mem[cell_addr][19:0] : mem[cell_addr][39:20];
        if (!dein_n && !init_n) n_param++;
        ras_q <= !ras_n;
        dein_q <= !dein_n;
        first_half <= slad;
        if (!ras_n && !ras_q) cell_addr <= slad[15:0];
        if (!we_n && init_n) begin
            if (keep_undo) undo.push_back({cell_addr, mem[cell_addr]});
            mem[cell_addr] = {first_half, slad};
        end
        if (restore) while (undo.size() != 0) begin
            undone = undo.pop_back();
            mem[undone[55:40]] = undone[39:0];
        end
    end

    // ------------------------------------------------- decoder of the reports
    int          dec = 0, n_reports = 0;
    logic [14:0] bits_in;
    logic        seen, echo_on = 1;        // echo: the BIUs send the last message
    logic [13:0] last_report;
    int          echo = 0;
    logic [16:0] echo_bits;
    always @(posedge clka) begin
        if (!init_n) begin dec = 0; echo = 0; send_line <= 0; end
        else begin
            seen = !berl1_n;
            if (dec == 0) dec = int'(seen);
            else if (dec == 1) begin check(!seen, "a report starts with 1, 0"); dec = seen ? 0 : 2; end
            else begin
                bits_in = {bits_in[13:0], seen};
                dec++;
                if (dec == 17) begin
                    dec = 0;
                    check($countones(bits_in) % 2 == 1, "parity of a report");
                    last_report = bits_in[14:1];
                    if (!last_report[13]) begin
                        n_reports++;
                        echo_bits = {2'b10, 1'b1, last_report[12:0], 1'b0};
                        echo_bits[0] = 1'($countones(echo_bits) % 2);
                        if (echo_on) echo = 36;
                    end
                end
            end
            if (echo > 0) echo--;
            send_line <= echo > 0 && echo <= 17 && echo_bits[echo - 1];
        end
    end

    // The pins as they were at the last rising edge of CLKA
    logic [15:0] s_macd;
    logic [2:0]  s_ctl;
    logic [1:0]  s_chk;
    logic        s_mbout = 0;
    always @(posedge clka) {s_macd, s_ctl, s_chk, s_mbout} <= {macd, ctl, chk, mbout};

    // --------------------------------------------------------------- the BIU
    function automatic logic [1:0] parity(input logic [15:0] d, input logic [2:0] c);
        // 210963-001 p.17: XOR of the odd group is 0, of the even group 1.
        parity[1] = ^(d & 16'hAAAA) ^ c[1];
        parity[0] = ~(^(d & 16'h5555) ^ c[2] ^ c[0]);
    endfunction
    task automatic drive(input logic [15:0] d, input logic [2:0] c);
        nx_macd = d; nx_ctl = c; nx_chk = parity(d, c);
    endtask
    task automatic tick(input int n);
        repeat (n) @(posedge clka);
        #1;
    endtask
    localparam logic [3:0] Rd = 4'b0000, RmwRd = 4'b0001, Wr = 4'b0010, RegRd = 4'b0100, RegWr = 4'b0101;

    // One access. ok = 0: no reply, because a report came first or nobody answered.
    logic [127:0] got;
    logic         ok;
    logic         stop_at_ras = 0;         // return when the storage cycle starts
    task automatic access(input logic [3:0] code, input logic [23:0] a, input int bytes,
                          input logic [127:0] d);
        int total, n;
        int want_n;
        if ($urandom_range(1) == 0) begin  // contention first: no grant yet
            {nx_rq, nx_cont} = 2'b11;
            tick(1);
        end
        {nx_rq, nx_cont} = 2'b10;
        tick(1);
        nx_rq = 0;
        tick(2);
        total = 2 + (code[1] || code == RegWr ? (bytes + 1) / 2 : 0);
        for (int i = 0; i < total; i++) begin
            drive(i == 0 ? {code, 4'(bytes - 1), a[23:16]} : i == 1 ? a[15:0] : d[16*(i-2) +: 16],
                  i == total - 2 ? 3'b000 : 3'b001);
            tick(1);
        end
        drive('1, '1);
        // The reply, sampled at the rising edge of CLKA.
        got = '1;
        ok = 0;
        n = 0;
        do begin
            tick(1);
            n++;
            if (n == 400 || dec != 0 || !init_n || (stop_at_ras && !ras_n)) return;
        end while (!(s_mbout && s_ctl != 3'b111));
        // A report may cut it short. The codes are those of 172487-001 p.F-6.
        want_n = total == 2 ? (bytes + 1) / 2 : 1;
        for (n = 0; s_mbout; n++) begin
            // edges_on is 0 while a pin is shorted.
            check(!edges_on || s_chk == parity(s_macd, s_ctl), "parity of a reply");
            check(!edges_on || s_ctl == (total != 2 ? 3'b110 : want_n == 1 || n == want_n - 2 ? 3'b010 : 3'b011),
                  "codes of a reply");
            if (n < 8 && total == 2) got[16*n +: 16] = s_macd;
            tick(1);
        end
        ok = n == want_n;
    endtask

    logic [2:0] bus_id;
    logic [5:0] module_id;
    function automatic logic [23:0] reg_addr(input logic [4:0] r);
        reg_addr = {3'b111, 6'b0, r, bus_id, module_id, 1'b0};
    endfunction
    task automatic reg_write(input logic [4:0] r, input logic [15:0] v);
        access(RegWr, reg_addr(r), 2, 128'(v));
        check(ok, "register write answered");
    endtask

    // INIT for so many clocks, with the parameters p1, p2, m.
    task automatic start_up(input int clocks, input logic [19:0] p1, p2, input logic [15:0] m);
        // Catch a storage cycle in progress where there is one.
        for (int i = 0; i < 200 && ras_n && started && !no_master; i++) tick(1);
        edges_on = 0;
        no_master = 0;
        nx_init = 1;
        restore = 1;
        {f_macd, f_ctl, f_chk, f_slad, f_mbout, f_ras, f_we, f_dein, f_refresh} = '0;
        {nx_rq, nx_cont} = 2'b00;
        d1 = p1; d2 = p2;
        d1[7] = ^p1[6:1];
        bus_id = m[10:8];
        module_id = p1[6:1];
        drive(m, 3'b111);
        n_param = 0;
        tick(5);
        init_steady = 1;
        tick(clocks - 6);
        init_steady = 0;
        tick(1);
        restore = 0;
        nx_init = 0;
        drive('1, '1);
        tick(2);
        check(n_param >= 2, "parameters were read");
        started = 1;
        edges_on = 1;
    endtask
    // Usual set-up: 64K RAMs, buffer check on, redundant bus, memory at 30xxxx.
    task automatic usual(input logic [1:0] roles);
        role = roles;
        start_up(40 + $urandom_range(60), 20'h18000 | 20'($urandom_range(62)) << 1, 20'h00004,
                 {5'b0, 1'($urandom), 1'b0, 1'($urandom), 8'h00});
        reg_write(5'h07, 16'h0030);
        reg_write(5'h09, 16'h3030);
        reg_write(5'h06, 16'h0080);
    endtask

    // ---------------------------------------------------------------- tables
    function automatic string field(input string line, input int n);
        int from, k;
        from = 0; k = 0;
        for (int i = 0; i <= line.len(); i++)
            if (i == line.len() || line.getc(i) == 8'h09 || line.getc(i) == 8'h0A) begin
                if (k == n) return line.substr(from, i - 1);
                k++;
                from = i + 1;
            end
        return "";
    endfunction
    typedef struct { logic [4:0] a; int hi, lo, src, from; } param_t;
    param_t params [$];
    typedef struct { string name; logic [3:0] kind; } fault_t;
    fault_t faults [$];
    task automatic load(input string dir);
        int fd;
        string line, s;
        param_t p;
        fault_t f;
        fd = $fopen({dir, "/mcu_registers.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_registers.tsv");
        while ($fgets(line, fd) != 0) begin
            if (line[0] == "#") continue;
            s = field(line, 5);
            if (s.len() < 4) continue;
            if (s[0] != "D" && s.substr(0, 3) != "MACD") continue;
            p.a = field(line, 0).atohex();
            p.hi = field(line, 3).atoi();
            p.lo = field(line, 4).atoi();
            p.src = s[0] == "M" ? 0 : s[1] == "1" ? 1 : 2;
            p.from = 0;
            for (int i = p.src == 0 ? 4 : 3; i < s.len(); i++)
                p.from = s[i] == ":" ? 0 : p.from * 10 + int'(s[i]) - 48;
            if (p.a != 5'h06) params.push_back(p);
        end
        $fclose(fd);
        fd = $fopen({dir, "/mcu_pins.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open mcu_pins.tsv");
        while ($fgets(line, fd) != 0) begin
            if (line[0] == "#") continue;
            f.name = field(line, 1);
            s = field(line, 3);
            f.kind = s == "unsafe module" ? 4'd13 : s == "module" ? 4'd9 : s == "bus/module-high" ? 4'd11 : 4'd0;
            if (f.kind != 0) faults.push_back(f);
        end
        $fclose(fd);
        check(params.size() >= 10 && faults.size() == 46, "tables read");
    endtask
    function automatic int number(input string s);
        number = 0;
        for (int i = 0; i < s.len(); i++)
            if (s[i] >= "0" && s[i] <= "9") number = number * 10 + int'(s[i]) - 48;
    endfunction

    int         n_warm_cut = 0;
    logic [7:0] model [1024];
    task automatic traffic(input int n);
        for (int i = 0; i < n; i++) begin
            automatic int bytes = 1 + $urandom_range(15), o = $urandom_range(1008);
            automatic logic [127:0] d = {$urandom, $urandom, $urandom, $urandom}, e = '1;
            if ($urandom_range(1) == 0) begin
                access(Wr, 24'h302400 + 24'(o), bytes, d);
                if (ok) for (int j = 0; j < bytes; j++) model[o + j] = d[8*j +: 8];
            end else begin
                access(Rd, 24'h302400 + 24'(o), bytes, '0);
                for (int j = 0; j < bytes; j++) e[8*j +: 8] = model[o + j];
                if (bytes % 2 == 1) got[8*bytes +: 8] = 8'hFF;
                if (ok) check(got == e, $sformatf("read data %h, not %h", got, e));
            end
            check(ok, "access answered");
        end
    endtask

    initial begin
        string dir;
        int n0;
        if (!$value$plusargs("SPEC=%s", dir)) dir = "spec";
        foreach (n_edges[i]) n_edges[i] = 0;
        load(dir);

        // The array is noise at power-up. INIT comes first, or the outputs may fight.
        phase = "clear memory";
        usual(2'b01);
        reg_write(5'h18, 16'h0000);
        tick(100_000);
        foreach (model[i]) model[i] = 8'h00;

        phase = "traffic";
        for (int r = 0; r < 4; r++) begin
            usual(r[0] ? 2'b10 : 2'b01);
            reg_write(5'h07, 16'h0200);
            n0 = n_reports;
            check(chip[0].mcu.master == !r[0] && chip[1].mcu.master == r[0], "roles from BCHKIN/M");
            check(bussel == {2{bus_id[1]}}, "BUSSEL");
            traffic(400);
            check(n_reports == n0, "no error report");
        end

        // From here on each INIT puts the array back: scrubbing with other RAM parameters
        // and shorted pins both damage it.
        keep_undo = 1;
        phase = "parameters";
        for (int i = 0; i < 150; i++) begin
            automatic logic [19:0] p1 = 20'($urandom) | 20'h10000, p2 = 20'($urandom);
            automatic logic [15:0] m = 16'($urandom);
            role = i % 2 == 0 ? 2'b01 : 2'b10;
            if (p1[6:1] == 6'd63) p1[6:1] = 6'd5;
            start_up(i < 61 ? 40 + i : 40, p1, p2, m);
            // After a warm start a scrub cycle can come at once. With other RAM parameters
            // it finds an error, and the report may cut off the first access.
            access(RegWr, reg_addr(5'h07), 2, 128'h0030);
            for (int j = 0; j < 10 && !ok && m[11]; j++) begin
                n_warm_cut++;
                tick(200);
                check(last_report[12:9] inside {4'd5, 4'd6}, "only ECC errors after a warm start");
                access(RegWr, reg_addr(5'h07), 2, 128'h0030);
            end
            check(ok, "register write answered");
            foreach (params[j]) begin
                automatic logic [19:0] v = params[j].src == 0 ? {4'b0, m} : params[j].src == 1 ? d1 : d2;
                automatic int w = params[j].hi - params[j].lo + 1;
                access(RegRd, reg_addr(params[j].a), 2, '0);
                check(ok && ((got[15:0] >> params[j].lo) & ((1 << w) - 1)) == ((v >> params[j].from) & ((1 << w) - 1)),
                      $sformatf("register %h bits %0d:%0d", params[j].a, params[j].hi, params[j].lo));
            end
        end

        // The longest cycle: one byte into slow RAM. INIT must let it finish first.
        phase = "INIT during a write";
        for (int i = 0; i < 20; i++) begin
            usual(i % 2 == 0 ? 2'b01 : 2'b10);
            start_up(50, d1, 20'h00000, 16'h0000);
            reg_write(5'h07, 16'h0030);
            reg_write(5'h09, 16'h3030);
            reg_write(5'h06, 16'h0080);
            stop_at_ras = 1;
            access(Wr, 24'h302800, 1, 128'h55);
            stop_at_ras = 0;
            start_up(40 + i, d1, 20'h00004, 16'h0000);
        end

        // Bad parity keeps the MCU in INIT: it leaves the bus.
        phase = "bad parity";
        role = 2'b01;
        start_up(50, 20'h1800A, 20'h00004, 16'h0000);
        nx_init = 1;
        tick(5);
        nx_macd = 16'h0001;                // the check bits still belong to 0000
        tick(45);
        nx_init = 0;
        drive('1, '1);
        tick(3);
        access(RegRd, reg_addr(5'h02), 2, '0);
        check(!ok, "a node with bad parameters does not answer");

        // A short on every pin that the checker compares.
        phase = "pin faults";
        foreach (faults[i]) begin
            automatic int b = number(faults[i].name);
            automatic string s = faults[i].name.substr(0, 1);
            usual(i % 2 == 0 ? 2'b01 : 2'b10);
            phase = {"fault on ", faults[i].name};
            echo_on = 0;
            reg_write(5'h07, 16'h0200);
            tick(3);
            n0 = n_reports;
            edges_on = 0;
            if (s == "SL") f_slad[b] = 1;
            else if (faults[i].name.substr(0, 3) == "MACD") f_macd[b] = 1;
            else if (s == "CT") f_ctl[b] = 1;
            else if (s == "CH") f_chk[b] = 1;
            else if (s == "MB") f_mbout = 1;
            else if (s == "RA") f_ras = 1;
            else if (s == "WE") f_we = 1;
            else if (s == "DE") f_dein = 1;
            else if (s == "RE") f_refresh = 1;
            else check(0, {"unknown pin ", faults[i].name});
            for (int j = 0; j < 40 && n_reports == n0; j++) begin
                // Only the reply to an RMW Read (101) drives CTL1 low.
                access(j % 3 == 0 ? Wr : j % 3 == 1 ? Rd : RmwRd, 24'h302800, 16, {$urandom, $urandom, $urandom, $urandom});
                if (!ok) tick(20);
            end
            check(n_reports == n0 + 1 && last_report[12:9] == faults[i].kind,
                  $sformatf("report %0d, not %0d", last_report[12:9], faults[i].kind));
            check(last_report[8:0] == {bus_id, module_id}, "node ID in the report");
        end
        echo_on = 1;

        // Two checkers and no master: nobody may drive, whatever is asked of them.
        phase = "two checkers";
        role = 2'b00;
        start_up(50, 20'h1800A, 20'h00004, 16'h0000);
        no_master = 1;
        for (int i = 0; i < 6; i++) access(i % 2 == 0 ? RegWr : RegRd, reg_addr(5'h09), 2, 128'h3030);
        tick(1000);
        check(idle_pins > 1000, "the pins were watched");

        // Interchange: a report on BERLOUT, the last message on BERL, then BUSSEL.
        phase = "interchange";
        usual(2'b01);
        n0 = n_reports;
        begin
            automatic logic was = bussel[0];
            reg_write(5'h1D, 16'h0000);
            tick(80);
            check(n_reports == n0 + 1 && last_report[12:9] == 4'd3, "Interchange reported");
            check(bussel == {2{!was}}, "BUSSEL changes");
            tick(400);
            access(RegRd, reg_addr(5'h00), 2, '0);
            check(ok && got[12:0] == {4'd3, bus_id, module_id}, "Interchange logged");
        end

        foreach (n_edges[i]) check(n_edges[i] > 1000, "outputs of every kind changed");
        $display("Accesses repeated after a warm start: %0d", n_warm_cut);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

    initial begin
        #(40 * 900_000);
        $display("TIMEOUT in %s", phase);
        $fatal(1, "TIMEOUT");
    end

endmodule
