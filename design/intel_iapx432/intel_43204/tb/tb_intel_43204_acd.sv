// Self-checking test of the processor bus side: one processor model and the blocks of four
// BIUs (buses 0 to 3) on its bus. The memory bus sides are models with a random delay.
//
// Memory is keyed by bus address, which stays unique when one bus takes over another. The
// expected contents are keyed by processor address. Recovery stops the buses one after the
// other, waits, and repeats what is left, sometimes with a bus or the whole module gone.
module tb_intel_43204_acd;

    /* verilator lint_off BLKSEQ */
    /* verilator lint_off UNUSEDSIGNAL */
    localparam int N = 4;
    logic clk = 0;
    always #50 clk <= !clk;
    int     checks = 0, failures = 0;
    longint cycle = 0;
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 15) $display("FAIL at clock %0d: %s", cycle, what);
        end
    endtask

    // ---------------------------------------------------------------- the module
    logic        init = 1, prq = 0, drive = 0, ics;
    logic [15:0] cpu_acd = 0, acd;
    logic        n_low [N], low_q [N], n_mmal [N], n_mmah [N];
    logic [15:0] n_acd [N], acd_q [N];
    logic [1:0]  n_oe [N], oe_q [N];
    logic        mmal, mmah;
    logic        open [N], stop [N], hold = 0, retry = 0, modfail = 0;
    logic [3:0]  bus_state [N];
    logic        disable_ = 0, bad [N], diag = 0, married = 0, dis_retry = 0;
    logic [2:0]  mask = 3'b011;
    logic [7:0]  mstart = 8'h00, mend = 8'hFF;
    logic        set_bad [N];
    logic [2:0]  ipc [N], ipc_clear [N];
    logic        rreq [N], rwrite [N], rgrant [N];
    logic [4:0]  raddr [N];
    logic [1:0]  rbe [N];
    logic [15:0] rwdata [N];
    logic        q_new [N], q_first [N], q_second [N], q_note [N];
    logic [3:0]  q_op [N], q_len [N];
    logic [23:0] q_addr [N];
    logic [2:0]  txw [N], rxw [N];
    logic [15:0] txd [N], rxd [N];
    logic        rxwe [N], q_done [N], q_exp [N];

    always_comb begin
        int l;
        l = 0;
        mmal = 0; mmah = 0;
        acd = drive ? cpu_acd : 16'hFFFF;
        for (int i = 0; i < N; i++) begin
            l += int'(low_q[i]);
            mmal |= n_mmal[i];
            mmah |= n_mmah[i];
            if (oe_q[i][0]) acd[7:0] = acd_q[i][7:0];
            if (oe_q[i][1]) acd[15:8] = acd_q[i][15:8];
        end
        ics = l == 0;
    end
    for (genvar i = 0; i < N; i++) begin : biu
        intel_43204_acd dut (.clk, .init_i(init), .acd_i(acd), .prq_i(prq), .ics_i(ics),
            .ics_low_next_o(n_low[i]), .acd_next_o(n_acd[i]), .acd_oe_next_o(n_oe[i]),
            .mmal_i(mmal), .mmah_i(mmah), .mmal_o(n_mmal[i]), .mmah_o(n_mmah[i]),
            .open_i(open[i]), .hold_i(hold), .retry_i(retry), .stop_i(stop[i]),
            .module_failed_i(modfail), .bus_id_i(3'(i)), .node_id_i(6'h15),
            .bus_state_i(bus_state[i]), .disable_i(disable_), .mask_i(mask),
            .mem_start_i(mstart), .mem_end_i(mend),
            .dis_retry_i(dis_retry), .diag_mode_i(diag), .bad_access_i(bad[i]),
            .bad_access_o(set_bad[i]), .ipc_i(ipc[i]), .ipc_set_i(ipc_set), .ipc_clear_o(ipc_clear[i]),
            .reg_req_o(rreq[i]), .reg_write_o(rwrite[i]), .reg_addr_o(raddr[i]),
            .reg_be_o(rbe[i]), .reg_wdata_o(rwdata[i]), .reg_grant_i(rgrant[i]),
            .reg_rdata_i(regs[i][raddr[i]]), .req_new_o(q_new[i]), .req_first_o(q_first[i]),
            .req_second_o(q_second[i]), .req_note_o(q_note[i]), .req_op_o(q_op[i]),
            .req_len_o(q_len[i]), .req_addr_o(q_addr[i]), .req_ready_o(q_ready[i]), .tx_word_i(txw[i]),
            .tx_data_o(txd[i]), .rx_we_i(rxwe[i]), .rx_word_i(rxw[i]), .rx_data_i(rxd[i]),
            .req_done_i(q_done[i]), .req_expired_i(q_exp[i]));
        always @(posedge clk) begin
            low_q[i] <= n_low[i];
            acd_q[i] <= n_acd[i];
            oe_q[i]  <= n_oe[i];
        end
    end

    // ---------------------------------------------------------------- models
    logic [7:0]  mem [int], want_mem [int];
    logic [15:0] regs [N][32];
    logic [15:0] node_regs [int];          // registers of other nodes
    logic        lock [N];                 // by the bus whose memory it is
    int          st [N], delay [N], phase = 0, timer = 0;
    int          first_bus = 0, dead_bus = -1;
    logic        new_config = 0, will_die = 0;
    int          exp_percent = 0, exp_seen = 0, forced = 0, notes [N];
    int          n_kind [16], n_retry1 = 0, n_retry2 = 0, n_two = 0, n_odd = 0, n_recover = 0, n_half [4],
                 n_plain = 0, n_err = 0, n_ipc = 0, n_cancel = 0, n_over = 0, n_moved = 0, n_edges = 0;
    logic        ipc_busy = 0;
    logic [2:0]  ipc_set = 0, late_set = 0;
    logic        seen_ipc [N];
    int          n_late = 0;
    logic        q_ready [N];
    logic        exp_any = 0;
    int          n_cut_off = 0;            // accesses over the end of the memory
    logic        exp_live = 0;             // a timeout that no retry has undone

    // Whose memory, and where: Table B-5 for the masks used here.
    function automatic int home(input logic [23:0] a);
        case (mask)
            3'b001: return int'(a[6]);
            3'b011, 3'b111: return int'({a[7], a[6]});
            default: return 0;
        endcase
    endfunction
    function automatic int busaddr(input logic [23:0] a);
        case (mask)
            3'b001: return int'({a[6], a[23:7], a[5:0]});
            3'b011: return int'({a[7:6], a[23:8], a[5:0]});
            3'b111: return int'({a[8:6], a[23:9], a[5:0]});
            default: return int'(a);
        endcase
    endfunction
    function automatic int owner(input logic [23:0] a); // -1: nobody
        int h;
        h = home(a);
        if (a[23:16] < mstart || a[23:16] > mend || disable_) return -1;
        if (bus_state[h][0]) return h;
        if (bus_state[h ^ 2][1]) return h ^ 2;
        return -1;
    endfunction

    // The access in progress
    logic [23:0] ca;
    logic [15:0] cspec;
    int          clen = 0;
    logic        cwrite, half_done [N];    // done, by home bus
    logic [127:0] cdata, got;

    function automatic int part_len(input int b, output logic [23:0] a, output int off);
        int n;
        n = 0; a = 0; off = 0;
        for (int i = 0; i < clen; i++)
            if (24'(ca + 24'(i)) >= ca && owner(24'(ca + 24'(i))) == b) begin
                if (n == 0) begin a = ca + 24'(i); off = i; end
                n++;
            end
        return n;
    endfunction

    // Check a request against the access, and carry it out when it is final.
    task automatic serve(input int b, input logic final_);
        logic [23:0] a;
        int n, off, h, other;
        logic lockable;
        if (q_note[b]) begin
            check(cspec[15] && cwrite && ca == 24'h2 && (b == 0 || b == 2), "a message nobody asked for");
            check(txd[b][7:0] == cdata[7:0], "destination of a message");
            if (final_) notes[b]++;
            return;
        end
        n_kind[q_op[b]] += int'(final_);
        if (q_op[b][3:1] == 3'b010) begin
            check(q_op[b][0] == cwrite, "register read or write");
            if (ca[23:21] == 3'b000) begin
                check(q_addr[b] == {3'b111, 6'd0, 5'h0C, 3'(b), 6'h15, 1'b0}, "address of the IPC register");
                rxd[b] = {13'b0, ipc[b]};
            end else begin
                check(q_addr[b] == ca && int'(ca[9:7]) == b, "register address");
                check(q_len[b] == (cspec[10] ? 4'd1 : 4'd0), "register length");
                if (final_ && cwrite) node_regs[int'(ca)] = cspec[10] ? cdata[15:0] : {8'hFF, cdata[7:0]};
                if (cwrite) check(txd[b] == (cspec[10] ? cdata[15:0] : {8'hFF, cdata[7:0]}), "register data");
                rxd[b] = node_regs.exists(int'(ca)) != 0 ? node_regs[int'(ca)] : 16'h1234;
            end
            return;
        end
        if (q_op[b] == 4'b1010) begin
            if (final_) begin
                forced++;
                for (int i = 0; i < clen; i++)
                    if (busaddr(ca + 24'(i)) == int'(q_addr[b]))
                        check(will_die && !married && half_done[home(ca + 24'(i))], "Force Bad ECC without need");
            end
            return;
        end
        n = part_len(b, a, off);
        check(!cspec[15] && n > 0 && int'(q_len[b]) == n - 1 && int'(q_addr[b]) == busaddr(a), "address or length of a request");
        h = home(a);
        other = -1;
        for (int i = 0; i < clen; i++) if (home(ca + 24'(i)) != h) other = home(ca + 24'(i));
        // The lock (pp.8-4, 8-5): taken once and released once.
        lockable = cspec[13] && !half_done[h];
        check(q_op[b] == {2'b00, cwrite, lockable}, "operation of a request");
        if (final_) begin
            if (cspec[13] && half_done[h]) n_plain++;
            if (lockable) begin
                check(lock[h] == cwrite, "lock taken twice or released twice");
                lock[h] = !cwrite;
            end
            if ($test$plusargs("show")) $display("  %0d: bus %0d op %b %h n %0d half %b%b%b%b", cycle, b, q_op[b], a, n, half_done[0], half_done[1], half_done[2], half_done[3]);
            for (int i = 0; i < n; i++) if (cwrite) mem[busaddr(a) + i] = txd_byte(b, i);
            half_done[h] = 1;
        end
    endtask
    logic [127:0] txbuf [N];
    function automatic logic [7:0] txd_byte(input int b, input int i);
        return txbuf[b][8*i +: 8];
    endfunction

    // Memory bus side of each BIU: 0 idle, 1 waits, 2 moves data, 3 final next.
    int word_no [N];
    always @(posedge clk) begin
        cycle <= cycle + 1;
        #10;
        for (int b = 0; b < N; b++) begin
            q_done[b] = 0; q_exp[b] = 0; rxwe[b] = 0;
            if (stop[b]) open[b] = 0;          // one clock after the report, as in the chip
            stop[b] = 0;
            rgrant[b] = $urandom_range(2) != 0;
        end
        retry = 0;
        modfail = 0;
        // Recovery
        case (phase)
            0: ;
            1: begin                       // the first bus stops, then the others
                timer--;
                if (timer == 38) stop[first_bus] = 1;
                if (timer == 18) for (int b = 0; b < N; b++) if (open[b]) stop[b] = 1;
                if (timer == 0) begin
                    hold = 1;
                    phase = 2;
                    timer = $urandom_range(6, 60);
                    n_recover++;
                    if (new_config) begin
                        bus_state[dead_bus] = 0;
                        if (mask[1]) bus_state[dead_bus ^ 2] = 4'b0011;
                        n_moved++;
                    end
                    if (will_die) modfail = !married;
                end
            end
            2: begin
                if (will_die) begin
                    disable_ = 1;
                    for (int b = 0; b < N; b++) bus_state[b] = 0;
                end
                timer--;
                if (timer == 0) begin retry = 1; phase = 3; end
            end
            default: begin
                hold = 0;
                phase = 0;
                for (int b = 0; b < N; b++) open[b] = 1;
            end
        endcase
        #10;
        for (int b = 0; b < N; b++) begin
            logic again;
            again = retry && (q_first[b] || q_second[b]);
            check(!(q_first[b] && q_second[b]) && (retry || !(q_first[b] || q_second[b])), "retry slot at another time");
            check(!(q_new[b] && (!open[b] || st[b] != 0)), "request at a wrong time");
            if (stop[b]) st[b] = 0;
            if (retry || stop[b]) begin seen_ipc[b] = 0;
                if (retry) begin late_set = 0; exp_live = 0; end end
            if (again) begin
                logic [23:0] a;
                int n, off;
                logic mine, oth, first;
                n = part_len(b, a, off);
                mine = n > 0 && half_done[home(a)];
                oth = 0;
                for (int i = 0; i < clen; i++) if (n > 0 && home(ca + 24'(i)) != home(a) && half_done[home(ca + 24'(i))]) oth = 1;
                first = cwrite || (!cspec[15] && cspec[13] && oth && !mine);
                if (!exp_any && !dis_retry) check(q_first[b] == first, "slot of a retry");
                if (first) n_retry1++; else n_retry2++;
                if (oth || mine) n_half[{cspec[13], cwrite}]++;
            end
            if ((q_new[b] && !stop[b]) || again) begin
                st[b] = 1;
                delay[b] = 4 + $urandom_range($urandom_range(40));
                word_no[b] = 0;
                txw[b] = 0;
            end else if (st[b] == 1) begin
                // The first data word goes out three clocks after the block is ready.
                if (delay[b] != 3 || q_ready[b]) delay[b]--;
                if (delay[b] == 0) begin
                    // The fields are valid only from the clock after the retry on.
                    st[b] = 2;
                    serve(b, 0);
                end
            end else if (st[b] == 2) begin
                // One word in each clock, to or from the block
                txbuf[b][16*word_no[b] +: 16] = txd[b];
                txw[b] = 3'(word_no[b] + 1);   // seen in the next clock
                if (q_op[b] == 4'b0000 || q_op[b] == 4'b0001 || q_op[b] == 4'b0100) begin
                    logic [23:0] a;
                    int n, off;
                    rxwe[b] = 1;
                    rxw[b] = 3'(word_no[b]);
                    if (q_op[b] == 4'b0100) serve(b, 0);
                    else begin
                        n = part_len(b, a, off);
                        for (int i = 0; i < 2; i++)
                            rxd[b][8*i +: 8] = 2 * word_no[b] + i < n ? rd(busaddr(a) + 2 * word_no[b] + i) : 8'hEE;
                    end
                end
                word_no[b]++;
                if (2 * word_no[b] > int'(q_len[b])) st[b] = 3;
            end else if (st[b] == 3) begin
                st[b] = 4;
                seen_ipc[b] = 1;
                txw[b] = 0;
            end else if (st[b] == 4) begin
                st[b] = 0;
                if ($urandom_range(99) < exp_percent && q_op[b] != 4'b1010 && !(cspec[15] && ca[23:21] == 0)) begin
                    q_exp[b] = 1;
                    exp_seen++;
                    exp_live = 1;
                    if ($test$plusargs("show")) $display("  %0d: bus %0d times out", cycle, b);
                    exp_any = 1;
                end else begin
                    q_done[b] = 1;
                    serve(b, 1);
                end
            end
        end
        if (cycle > 5000000) $fatal(1, "TEST FAILED: too long");
        #10;
        // Registers of the BIUs
        for (int b = 0; b < N; b++) begin
            if (set_bad[b]) bad_n[b] = 1;
            if (rreq[b] && rgrant[b]) begin
                check(cspec[15] && rwrite[b] == cwrite && !hold, "register access at a wrong time");
                if (rwrite[b]) begin
                    if (rbe[b][0]) regs_n[b][raddr[b]][7:0] = rwdata[b][7:0];
                    if (rbe[b][1]) regs_n[b][raddr[b]][15:8] = rwdata[b][15:8];
                end
            end
            ipc_n[b] = ipc[b] & ~ipc_clear[b];
        end
        // A message arrives on both buses, if both are in use (ledger J43). The memory bus gives it one place before or after
        // a read of the register (p.9-3).
        ipc_set = 0;
        if (!quiet_ipc && !init && open[0] && open[2] && !stop[0] && !stop[2]
            && (!ipc_busy || ((seen_ipc[0] == seen_ipc[2] || !in_use(0) || !in_use(2))
                              && (st[0] != 3 || !in_use(0)) && (st[2] != 3 || !in_use(2))))
            && $urandom_range(ipc_busy ? 6 : 60) == 0) begin
            logic [2:0] m;
            m = 3'(1 << $urandom_range(2));
            if (in_use(0)) ipc_n[0] |= m;
            if (in_use(2)) ipc_n[2] |= m;
            ipc_set = m;
            if (seen_ipc[ipc_owner()]) begin late_set |= m; n_late++; end
        end
    end
    logic        bad_n [N];
    logic [15:0] regs_n [N][32];
    logic [2:0]  ipc_n [N];
    always @(posedge clk) begin
        ipc  <= ipc_n;
        bad  <= bad_n;
        regs <= regs_n;
    end
    function automatic logic [7:0] rd(input int a);
        return mem.exists(a) != 0 ? mem[a] : 8'(a ^ (a >> 8) ^ (a >> 16));
    endfunction
    function automatic logic [7:0] want(input logic [23:0] a);
        return want_mem.exists(int'(a)) != 0 ? want_mem[int'(a)] : 8'(busaddr(a) ^ (busaddr(a) >> 8) ^ (busaddr(a) >> 16));
    endfunction

    // At most one BIU drives a byte, and only in the data clocks of a read.
    logic may_read = 0;
    always @(negedge clk) if (!init) begin
        int d0, d1;
        d0 = 0; d1 = 0;
        for (int b = 0; b < N; b++) begin d0 += int'(oe_q[b][0]); d1 += int'(oe_q[b][1]); end
        check(d0 <= 1 && d1 <= 1, "two drivers on ACD");
        check((d0 == 0 && d1 == 0) || may_read, "ACD driven outside a read");
        check(mmal == 0 || clen != 0 || cspec[15], "MMAL outside an access");
    end

    // ------------------------------------------------------------- processor
    // Clocks are counted as in 171873-001 Figure 11. ipc_level follows the clocks in which
    // ICS says whether a message is waiting.
    logic ipc_level = 1, message = 0;
    task automatic ipc_sample();
        if (!ics && ipc_level) begin message = 1; n_edges++; end
        ipc_level = ics;
    endtask
    task automatic step();
        @(posedge clk);
        #40;                               // models have settled; pins of this clock hold
    endtask

    // One access. The caller is in the clock before T1 (or T1 itself overlaps Tv).
    task automatic access(input logic [15:0] spec, input logic [23:0] a, input int len,
                          input logic [127:0] d, input logic overlap, output logic err);
        int transfers;
        // T1
        if ($test$plusargs("show")) $display("%0d: %h %h len %0d state %0d phase %0d", cycle, a, spec, len, biu[0].dut.state, phase);
        prq = 1; drive = 1;
        cpu_acd = {spec[15:8], a[7:0]};
        #10;
        if (!overlap) ipc_sample();
        step();
        // T2, sometimes cancelled first
        while ($urandom_range(15) == 0) begin
            cpu_acd = 16'($urandom);
            ipc_sample();
            n_cancel++;
            step();
            if ($urandom_range(1) == 0) begin prq = 0; drive = 0; step(); end
            prq = 1; drive = 1;            // ICS means nothing in this clock
            cpu_acd = {spec[15:8], a[7:0]};
            step();
        end
        prq = 0;
        cpu_acd = a[23:8];
        ca = a; cspec = spec; clen = len; cwrite = spec[14]; cdata = d;
        for (int b = 0; b < N; b++) begin half_done[b] = 0; notes[b] = 0; end
        forced = 0;
        {exp_live, exp_any} = 0;
        late_set = 0;
        for (int b = 0; b < N; b++) seen_ipc[b] = 0;
        ipc_busy = spec[15] && a[23:21] == 0 && !spec[14];
        #10 ipc_sample();
        step();
        transfers = (len + 1) / 2;
        got = '0;
        may_read = !spec[14];
        for (int t = 0; t < transfers; t++) begin
            int w;
            w = 0;
            drive = spec[14];
            cpu_acd = t < 8 ? d[16*t +: 16] : 16'h0;
            if (len == 1) cpu_acd[15:8] = 8'($urandom);
            #10;
            while (!ics) begin
                w++;
                if (w > 3000) begin check(0, "the access never ends"); $fatal(1, "TEST FAILED"); end
                step();
            end
            if (t < 8) got[16*t +: 16] = acd;
            step();
        end
        may_read = 0;
        drive = 0;
        err = ics;                         // Tv or Tvo
        clen = 0;
        ipc_busy = 0;
    endtask

    task automatic idle(input int n);
        prq = 0;
        drive = 0;
        for (int i = 0; i < n; i++) begin step(); ipc_sample(); end
    endtask

    int   n_len [8];
    logic after_write = 0;
    task automatic random_access(input int kinds);
        logic [23:0] a;
        logic [15:0] s;
        logic [127:0] d;
        int code, len, k;
        int lens [8] = '{1, 2, 4, 6, 8, 10, 16, 32};
        for (int i = 0; i < 4; i++) d[32*i +: 32] = $urandom;
        k = $urandom_range(99);
        s = 16'h0000;
        s[9:8] = 2'($urandom);
        if (will_die && !disable_) k = 0;
        if (k < 60) begin
            // Memory, often across a boundary, in a small region
            code = $urandom_range(19) == 0 ? 7 : $urandom_range(6);
            a = {7'd0, 1'($urandom), 6'd0, 10'($urandom)};
            if ($urandom_range(1) == 0) a[5:0] = 6'd63 - 6'($urandom_range(15));
            if ($urandom_range(30) == 0) a[23:16] = 8'h40;
            if ($urandom_range(20) == 0) begin a[23:6] = {mend, 10'h3FF}; n_cut_off++; end
            s[13] = $urandom_range(1) == 0;
            s[14] = $urandom_range(1) == 0;
            if (will_die) begin
                // Mostly writes across a boundary, to be cut in half
                s[14:13] = 2'b10;
                code = 6;
                a[5:0] = 6'd56;
            end
        end else begin
            code = $urandom_range(1);
            s[15] = 1;
            s[9:8] = 2'b11;
            s[14] = $urandom_range(1) == 0;
            a = {3'b111, 6'($urandom), 5'($urandom_range(31)), 1'b0, 2'($urandom_range(3)), 6'($urandom_range(3)), 1'b0};
            if (code == 0) a[0] = 1'($urandom);
            if (k < 75) a[6:1] = 6'd63;
            else if (k < 80) a = {3'b000, 20'd0, 1'b0};
            else if (k < 90) begin a = 24'h2; code = 1; if (kinds == 1) s[14] = 0; end
            if (a[23:21] == 0 && a[1] == 0) begin s[14] = 0; code = 1; end
        end
        if (message && $urandom_range(3) == 0) begin a = 24'h2; s = 16'h8300; code = 1; end
        len = lens[code];
        s[12:10] = 3'(code);
        n_len[code]++;
        // An RMW write needs the lock that its read has taken.
        if (!s[15] && s[13]) begin
            s[14] = 0;
            do_rmw(a, s, len, d);
            return;
        end
        access_and_check(a, s, len, d);
    endtask
    task automatic do_rmw(input logic [23:0] a, input logic [15:0] s, input int len, input logic [127:0] d);
        logic ok;
        logic [15:0] s2;
        access_and_check(a, s, len, d);
        ok = 1;
        for (int i = 0; i < len; i++) if (!lock[home(a + 24'(i))]) ok = 0;
        // The processor sends no write after a bus error, and the model frees the memory.
        if (!last_err && ok) begin
            s2 = s;
            s2[14] = 1;
            if (phase == 0 && $urandom_range(1) == 0) begin
                first_bus = $urandom_range(3);
                phase = 1;
                timer = $urandom_range(45, 65);
            end
            access_and_check(a, s2, len, d);
        end
        for (int b = 0; b < N; b++) begin
            if (!last_err && !diag && !dis_retry) check(!lock[b], "a lock is left");
            lock[b] = 0;
        end
    endtask

    function automatic logic in_use(input int b);
        return bus_state[b][1:0] != 2'b00;
    endfunction
    function automatic int ipc_owner();
        return bus_state[0][0] ? 0 : 2;
    endfunction
    logic last_err = 0;
    task automatic access_and_check(input logic [23:0] a, input logic [15:0] s, input int len, input logic [127:0] d);
        logic err, unowned, overlap;
        logic [2:0] ipc_before;
        logic [1:0] used_before;           // the bus may go out of use meanwhile
        int   b, r, owner_before;
        logic [15:0] old;
        logic bad_before [N];
        bad_before = bad_n;
        overlap = after_write && $urandom_range(1) == 0;
        if (overlap) n_over++;
        else begin
            // Tv, then maybe idle clocks
            step();
            if ($urandom_range(1) == 0) idle($urandom_range(6));
        end
        ipc_before = ipc[ipc_owner()];
        used_before = {in_use(2), in_use(0)};
        owner_before = ipc_owner();
        old = regs[int'(a[8:7])][a[14:10]];
        access(s, a, len, d, overlap, err);
        last_err = err;
        after_write = s[14];
        n_err += int'(err);
        if (!s[15]) begin
            unowned = len == 32;
            for (int i = 0; i < len; i++) if (owner(24'(a + 24'(i))) < 0 || 24'(a + 24'(i)) < a) unowned = 1;
            check(err == (unowned || (exp_live && !diag)), $sformatf("bus error %b for %h length %0d", err, a, len));
            if (home(a) != home(a + 24'(len - 1)) && len < 32) begin n_two++; n_odd += int'(a[0]); end
            if (!err && !exp_live && !dis_retry) for (int i = 0; i < len; i++) begin
                if (s[14]) want_mem[int'(a) + i] = d[8*i +: 8];
                else check(got[8*i +: 8] == want(a + 24'(i)), $sformatf("read data of byte %0d at %h, length %0d", i, a, len));
            end else if (s[14]) for (int i = 0; i < len; i++) want_mem[int'(a) + i] = rd(busaddr(a + 24'(i)));
            if (will_die && phase == 0 && disable_) begin
                r = 0;
                for (int k = 0; k < N; k++) r += int'(half_done[k]);
                check(forced == ((r == 1 && !married && home(a) != home(a + 24'(len - 1)) && s[14]) ? 1 : 0), "Force Bad ECC after half of a write");
            end
            return;
        end
        b = int'(a[8:7]);
        if (a[23:21] == 3'b111) begin
            check(!err, "bus error for a register");
            if (&a[6:1]) begin
                if (s[14]) begin
                    if (len == 2) old = d[15:0]; else if (a[0]) old[15:8] = d[7:0]; else old[7:0] = d[7:0];
                    step_regs();
                    check(regs[b][a[14:10]] == old, "own register written");
                end else check(len == 2 ? got[15:0] == old : got[7:0] == (a[0] ? old[15:8] : old[7:0]), "own register read");
            end else if (disable_ || bad_before[b]) begin
                check(!exp_live, "a request despite the bad access flag");
                step_regs();
                check(bad[b], "bad access flag");
            end else if (exp_live) begin
                step_regs();
                check(bad[b], "bad access flag after a timeout");
            end else if (!s[14] && !dis_retry) begin
                old = node_regs.exists(int'(a)) != 0 ? node_regs[int'(a)] : 16'h1234;
                check(len == 2 ? got[15:0] == old : got[7:0] == old[7:0], "register read over the bus");
            end
            for (int k = 0; k < N; k++) if ($urandom_range(1) == 0) bad_n[k] = 0;
            return;
        end
        // The processor's own registers
        check(err == !(bus_state[0][0] || bus_state[2][1]), "answer for the processor's own registers");
        if (err || dis_retry) return;
        if (a[1] == 0) check(got[15:0] == regs[ipc_owner()][5'h0A] || got[15:0] == regs[owner_before][5'h0A], "processor ID");
        else if (s[14]) begin
            check(disable_ || ((notes[0] >= 1 || !in_use(0)) && (notes[2] >= 1 || !in_use(2))
                                && (notes[0] == 0 || used_before[0]) && (notes[2] == 0 || used_before[1])), "a message on each bus");
        end else begin
            logic [2:0] g;
            g = got[2:0];
            check(g != 0 || !message, "a message was announced");
            step_regs();
            check(ipc[0] == ipc[2] || !in_use(0) || !in_use(2), $sformatf("copies of the IPC register %b %b, read %b, late %b", ipc[0], ipc[2], g, late_set));
            check((g & ipc_before) == ipc_before, "messages read");
            check((late_set & ~ipc_n[ipc_owner()]) == 0, "a message after the read is lost");
            message = 0;
            n_ipc++;
        end
    endtask
    // Let register updates show, without leaving Tv.
    task automatic step_regs();
        #10;
        after_write = 0;
        step();
        ipc_sample();
    endtask

    initial begin
        for (int b = 0; b < N; b++) begin
            open[b] = 1; stop[b] = 0; bad_n[b] = 0; ipc_n[b] = 0; st[b] = 0; lock[b] = 0;
            q_done[b] = 0; q_exp[b] = 0; rxwe[b] = 0; rxw[b] = 0; rxd[b] = 0; txw[b] = 0; rgrant[b] = 0;
            for (int r = 0; r < 32; r++) regs_n[b][r] = 16'($urandom);
        end
        regs_n[2][5'h0A] = regs_n[0][5'h0A];
        for (int round = 0; round < 200; round++) begin
            init = 1;
            prq = 0; drive = 0;
            repeat (3) step();
            // Every fourth round has another interleave, or a special mode.
            mask = (round % 4 == 1) ? 3'b001 : (round % 4 == 2) ? 3'b111 : 3'b011;
            mend = round % 5 == 4 ? 8'h00 : 8'h0F;
            exp_percent = round % 6 == 5 ? 20 : 0;
            diag = round % 12 == 11;
            dis_retry = round % 24 == 14;
            disable_ = 0;
            will_die = 0;
            new_config = 0;
            married = round % 10 == 8;
            hold = 0;
            phase = 0;
            for (int b = 0; b < N; b++) begin
                bus_state[b] = mask == 3'b001 && b >= 2 ? 4'b0000 : 4'b0101;
                bad_n[b] = 0; ipc_n[b] = 0; open[b] = 1; st[b] = 0; lock[b] = 0;
            end
            ipc_level = 1;
            message = 0;
            after_write = 0;
            mem.delete();
            want_mem.delete();
            step();
            init = 0;
            step();
            if ($test$plusargs("show")) $display("round %0d at %0d", round, cycle);
            for (int t = 0; t < 60; t++) begin
                if (phase == 0 && !disable_ && $urandom_range(1) == 0) begin
                    first_bus = $urandom_range(3);
                    new_config = round % 3 == 0 && t > 20 && !new_config && mask[1];
                    if (new_config) dead_bus = $urandom_range(3);
                    if (new_config && bus_state[dead_bus ^ 2] != 4'b0101) new_config = 0;
                    will_die = round % 5 == 3 && t > 20;
                    phase = 1;
                    timer = $urandom_range(39, 70);
                end
                random_access(0);
                while (will_die && phase != 0) random_access(1);
                if (will_die) n_dead++;
            end
            // Every message announced so far is read.
            while (phase != 0) begin step(); ipc_sample(); end
            if (!disable_ && !dis_retry) begin
                quiet_ipc = 1;
                for (int k = 0; k < 6; k++) begin
                    step();
                    after_write = 0;
                    idle(6);
                    check(message == (ipc[ipc_owner()] != 0), "message shown on ICS");
                    if (message) access_and_check(24'h2, 16'h8700, 2, '0);
                end
                check(ipc[ipc_owner()] == 0, "messages left");
                quiet_ipc = 0;
            end
        end
        for (int i = 0; i < 8; i++) check(n_len[i] > 20, "every length");
        for (int i = 0; i < 4; i++) check(n_half[i] > 0, $sformatf("a retry of a half-finished access of type %0d", i));
        check(n_cut_off > 50 && n_late > 10 && n_forced > 0 && n_plain > 3 && n_moved > 5 && n_two > 300 && n_odd > 100 && n_over > 100
              && n_cancel > 100 && n_ipc > 50 && n_err > 50 && n_retry1 > 50 && n_retry2 > 50, "every case seen");
        $display("Accesses over two buses %0d (%0d odd), overlapped %0d, cancelled %0d, bus errors %0d, IPC reads %0d for %0d signals",
                 n_two, n_odd, n_over, n_cancel, n_err, n_ipc, n_edges);
        $display("Recoveries %0d (%0d with a lost bus), repeated first %0d and second %0d, half done %0d/%0d/%0d/%0d, plain %0d, Force Bad ECC %0d",
                 n_recover, n_moved, n_retry1, n_retry2, n_half[0], n_half[1], n_half[2], n_half[3], n_plain, n_forced);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED"); else $fatal(1, "TEST FAILED");
        $finish;
    end
    logic quiet_ipc = 0;
    int   n_dead = 0, n_forced = 0;
    always @(posedge clk) #45 if (forced == 1 && !f_seen) begin n_forced++; f_seen = 1; end else if (forced == 0) f_seen = 0;
    logic f_seen = 0;
    /* verilator lint_on BLKSEQ */
endmodule
