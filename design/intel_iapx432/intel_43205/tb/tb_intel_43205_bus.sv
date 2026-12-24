// Self-checking test of the 43205 memory bus side. Two complete MCUs (every
// finished block, with a model of each memory board) share one bus with four
// modelled BIUs.
//
// Message formats come from ic_bus_messages.tsv (Appendix F), arbitration from
// US 4,473,880, and the rule for sending a reply from US 4,480,307. Memory and
// registers are modelled at byte level, in the order of the requests on the bus.

/* verilator lint_off DECLFILENAME */
// Memory board: sees only the storage bus. Its cells hold both SLAD halves.
module tb_board (
    input  logic        clk, ras, we, dein, slad_oe,
    input  logic [19:0] slad_out,
    output logic [19:0] slad_in
);
    logic [39:0] mem [1 << 20];
    logic [19:0] cell_addr, first_half;
    logic        ras_q = 0, dein_q = 0;
    always_comb slad_in = (dein && ras_q) ? (dein_q ? mem[cell_addr][19:0] : mem[cell_addr][39:20])
                                          : 20'hFFFFF;
    always @(posedge clk) begin
        ras_q <= ras;
        dein_q <= dein;
        first_half <= slad_out;
        if (ras && !ras_q) cell_addr <= slad_out;
        if (we && slad_oe) mem[cell_addr] <= {first_half, slad_out};
    end
endmodule

module tb_intel_43205_bus;

    /* verilator lint_off BLKSEQ */
    logic clk = 0;
    always #5 clk <= !clk;
    longint cycle = 0;
    int checks = 0, failures = 0;
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 10) $display("FAIL at clock %0d: %s", cycle, what);
        end
    endtask
    /* verilator lint_off UNUSEDSIGNAL */
    /* verilator lint_off PINCONNECTEMPTY */

    // -------------------------------------------------------------- the bus
    logic [15:0] macd, biu_macd = '1;
    logic [2:0]  ctl, biu_ctl = '1;
    logic [1:0]  chk, biu_chk = 2'b11, flip_chk = 0;
    logic [15:0] flip_macd = 0;
    logic        biu_drives = 0, rq = 0, cont = 0;
    logic [15:0] m_macd [2];
    logic [2:0]  m_ctl [2];
    logic [1:0]  m_chk [2];
    logic        m_out [2], perr [2], erep [2], eunc [2], srep [2];
    logic        init = 0, d1 = 0, d2 = 0;
    logic [1:0]  m_depth [2], m_grants [2];
    logic [19:0] pins [2];

    function automatic logic [1:0] parity(input logic [15:0] d, input logic [2:0] c);
        int odd, even;
        odd = int'(c[1]);
        even = int'(c[2]) + int'(c[0]);
        for (int i = 0; i < 16; i++) if (i % 2 == 1) odd += int'(d[i]); else even += int'(d[i]);
        parity = {odd % 2 == 1, even % 2 == 0};
    endfunction

    // Undriven lines float to one.
    always_comb begin
        macd = biu_macd;
        ctl  = biu_ctl;
        chk  = biu_chk;
        for (int i = 0; i < 2; i++) if (m_out[i]) begin
            macd &= m_macd[i];
            ctl  &= m_ctl[i];
            chk  = m_chk[i];
        end
        macd ^= flip_macd;
        chk  ^= flip_chk;
    end

    for (genvar g = 0; g < 2; g++) begin : node
        logic [19:0] so, si, board_in;
        logic        oe, ras, we, dein, refresh;
        assign si = init ? pins[g] : board_in;
        intel_43205_core mcu (
            .clk, .init_i(init), .init_d1_i(d1), .init_d2_i(d2), .macd_i(macd), .ctl_i(ctl),
            .chk_i(chk), .rq_i(rq), .cont_i(cont), .macd_o(m_macd[g]), .ctl_o(m_ctl[g]),
            .chk_o(m_chk[g]), .mbout_o(m_out[g]), .slad_i(si), .slad_o(so), .slad_oe_o(oe),
            .ras_o(ras), .we_o(we), .dein_o(dein), .dein_next_o(), .refresh_o(refresh),
            // A lone master with nobody on the error report line: recovery has its own
            // test. The signals below are what would start a report.
            .berl_i(2'b00), .berlout_o(berlout), .bussel_o(bussel), .bchk_o(bchk),
            .bchkin_i(init || bchk), .master_o(master), .mbout_i(m_out[g]), .ras_i(ras),
            .we_i(we), .dein_i(dein), .refresh_i(refresh));
        logic berlout, bussel, bchk, master;
        assign perr[g] = mcu.parity_err;
        assign erep[g] = mcu.ecc_uncorr || mcu.ecc_corr;
        assign eunc[g] = mcu.ecc_uncorr;
        assign srep[g] = mcu.scrub_report;
        assign m_depth[g] = mcu.u_bus.u_monitor.depth;
        assign m_grants[g] = mcu.u_bus.u_monitor.grants;
        tb_board board (.clk, .ras, .we, .dein, .slad_oe(oe), .slad_out(so), .slad_in(board_in));
        logic unused_ok;
        assign unused_ok = &{1'b0, berlout, bussel, master};
    end

    // ------------------------------------------------------- message formats
    localparam int Rows = 16;
    string fmt_name [Rows], fmt_word [Rows], fmt_ctl [Rows];
    int    rows = 0;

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

    task automatic load_formats(input string dir);
        int fd;
        string line;
        fd = $fopen({dir, "/ic_bus_messages.tsv"}, "r");
        if (fd == 0) $fatal(1, "cannot open ic_bus_messages.tsv");
        while ($fgets(line, fd) != 0) begin
            if (line.getc(0) == "#" || line.substr(0, 4) == "class") continue;
            fmt_name[rows] = field(line, 1);
            fmt_word[rows] = field(line, 2);
            fmt_ctl[rows]  = field(line, 3);
            rows++;
        end
        $fclose(fd);
        if (rows != 15) $fatal(1, "expected 15 message formats, got %0d", rows);
    endtask

    function automatic int row_of(input string name);
        for (int i = 0; i < rows; i++) if (fmt_name[i] == name) return i;
        $fatal(1, "no message format %s", name);
        return 0;
    endfunction

    // First word from the printed pattern.
    function automatic logic [15:0] word0(input int row, input logic [3:0] len,
                                          input logic [7:0] low);
        int l;
        byte c;
        l = 3;
        for (int i = 0; i < 16; i++) begin
            c = fmt_word[row].getc(i);
            if (c == "0" || c == "1") word0[15 - i] = c == "1";
            else if (c == "L") begin word0[15 - i] = len[l]; l--; end
            else if (c == "B") word0[15 - i] = len[0];
            else word0[15 - i] = low[15 - i];
        end
    endfunction

    // Control code in clock n of a message of total clocks.
    function automatic logic [2:0] code(input int row, input int n, input int total);
        logic [2:0] c [12];
        logic       star [12];
        int         k, pos, fixed;
        string      s;
        s = fmt_ctl[row];
        k = 0;
        fixed = 0;
        for (int i = 0; i < s.len(); i++) begin
            if (s.getc(i) == "0" || s.getc(i) == "1") begin
                star[k] = i > 0 && s.getc(i - 1) == "(";
                c[k] = {s.getc(i) == "1", s.getc(i + 1) == "1", s.getc(i + 2) == "1"};
                if (!star[k]) fixed++;
                k++;
                i += 2;
            end
        end
        pos = 0;
        for (int i = 0; i < k; i++) begin
            int reps;
            reps = star[i] ? total - fixed : 1;
            if (n < pos + reps) return c[i];
            pos += reps;
        end
        return 3'bxxx;
    endfunction

    // ------------------------------------------------------------- the model
    typedef enum int {OpRead, OpRmwRead, OpWrite, OpRmwWrite, OpRegRead, OpRegWrite, OpForce,
                      OpIpc, OpEnqueue} op_e;
    typedef enum int {RpNone, RpData, RpRmwData, RpAck, RpRmwAck, RpLocked} reply_e;
    typedef struct {
        op_e          op;
        logic [23:0]  addr;
        logic [3:0]   len;                 // bytes - 1
        logic [127:0] data;
        int           who;
        int           target;              // 0, 1 MCU; 2 BIU; 3 nobody
        reply_e       reply;
        logic [127:0] expect_data;
        longint       sent;
    } req_t;

    localparam logic [7:0] Base = 8'h10;   // MCU i holds the 64 Kbytes at Base + i
    logic [31:0] mm [2][16384];
    logic        bad [2][16384];
    logic        locked [2];
    logic [15:0] r_low [2];                // register 0B
    logic        scrub_en [2];
    int          enqueued = 0;

    // Carry out a request on the model and note the reply it must get.
    task automatic perform(inout req_t r);
        int m, w, half;
        logic [13:0] cw;
        logic [15:0] v, old;
        r.reply = RpNone;
        r.expect_data = '1;
        m = r.target;
        if (r.op == OpIpc || r.op == OpEnqueue || m == 3) return;
        if (m == 2) begin
            r.reply = r.op == OpRegRead ? RpData : RpAck;
            r.expect_data[15:0] = r.data[31:16];
            return;
        end
        unique case (r.op)
            OpRead, OpRmwRead: begin
                r.reply = r.op == OpRead ? RpData : locked[m] ? RpLocked : RpRmwData;
                if (r.op == OpRmwRead) locked[m] = 1;
                for (int i = 0; i <= int'(r.len); i++) begin
                    w = int'(r.addr[15:0]) + i;
                    r.expect_data[8*i +: 8] = mm[m][w / 4][8*(w % 4) +: 8];
                end
            end
            OpWrite, OpRmwWrite: begin
                r.reply = r.op == OpWrite ? RpAck : RpRmwAck;
                if (r.op == OpRmwWrite) locked[m] = 0;
                for (int i = 0; i <= int'(r.len); i++) begin
                    w = int'(r.addr[15:0]) + i;
                    if (!(bad[m][w / 4] && scrub_en[m])) mm[m][w / 4][8*(w % 4) +: 8] = r.data[8*i +: 8];
                end
                for (int i = 0; i <= int'(r.len); i++)
                    if (!scrub_en[m]) bad[m][(int'(r.addr[15:0]) + i) / 4] = 0;
            end
            OpForce: begin
                r.reply = RpAck;
                for (int i = 0; i <= int'(r.len); i++)
                    if (!(bad[m][(int'(r.addr[15:0]) + i) / 4] && scrub_en[m]))
                        bad[m][(int'(r.addr[15:0]) + i) / 4] = 1;
            end
            OpRegRead, OpRegWrite: begin
                half = r.addr[10] ? 16 : 0;
                cw = r_low[m][13:0];
                r.reply = r.op == OpRegRead ? RpData : RpAck;
                old = r.addr[14:10] == 5'h0B ? r_low[m]
                    : r.addr[14:11] == 4'hA ? mm[m][cw][half +: 16] : 16'd0;
                v = old;
                if (r.len[0]) v = r.data[15:0];
                else if (r.addr[0]) v[15:8] = r.data[7:0];
                else v[7:0] = r.data[7:0];
                if (r.op == OpRegRead)
                    r.expect_data[15:0] = r.len[0] ? old : {8'hFF, r.addr[0] ? old[15:8] : old[7:0]};
                else if (r.addr[14:10] == 5'h0B) r_low[m] = v;
                else if (r.addr[14:11] == 4'hA) begin
                    if (!(bad[m][cw] && scrub_en[m])) mm[m][cw][half +: 16] = v;
                    if (!scrub_en[m]) bad[m][cw] = 0;
                end else if (r.addr[14:10] == 5'h07) scrub_en[m] = r.data[9];
            end
            default: ;
        endcase
    endtask

    // ------------------------------------------------------------------ BIUs
    localparam int Bius = 4;
    typedef enum int {BiuIdle, BiuWait, BiuGranted, BiuSent, BiuDone} biu_e;
    biu_e        st [Bius];
    req_t        cur [Bius];
    logic        start [Bius];             // a new operation is in cur
    logic [5:0]  lid [Bius];               // logical IDs
    logic        random_on = 0;
    int          phase [Bius];             // read-modify-write sequence
    int          pops_seen [Bius];
    int          rmw_acks = 0;
    int          biu_delay = 0;

    // Time order slots and binary arbitration (US 4,473,880).
    logic [Bius-1:0] slots [$];
    logic [Bius-1:0] contend = 0, holding = 0, in_slot = 0;
    int              id_bit = 5;
    logic            round = 0;
    int              grant_q [$];
    int              n_contended = 0;

    // Bus record of this test, one clock behind the wires like every node's.
    req_t        pipe [$];
    int          depth_d = 0, grants_d = 0;
    int          left = 0, total = 0, pos = 0, row = 0, timer = 0, limit = 128;
    logic [2:0]  want_ctl;
    logic        reply_now = 0;
    req_t        tx, replying;
    logic        tx_on = 0, tx_reply = 0;
    int          tx_pos = 0, tx_total = 0, tx_row = 0;
    int          n_msg [Rows];
    int          n_full = 0, n_timeouts = 0, n_perr = 0, n_erep [2], n_eunc [2], n_b2b = 0;
    longint      lat_sum = 0;
    int          lat_n = 0, lat_min = 1000000, lat_max = 0, last_end = 0;
    logic        expect_perr = 0, drop_request = 0;

    function automatic int beats(input req_t r);
        beats = int'(r.len) / 2 + 1;
    endfunction
    function automatic int req_row(input req_t r);
        unique case (r.op)
            OpRead:     return row_of("Memory Read");
            OpRmwRead:  return row_of("Memory RMW Read");
            OpWrite:    return row_of("Memory Write");
            OpRmwWrite: return row_of("Memory RMW Write");
            OpRegRead:  return row_of("Interconnect Read");
            OpRegWrite: return row_of("Interconnect Write");
            OpForce:    return row_of("Force Bad ECC");
            OpIpc:      return row_of("Interprocessor Communication");
            default:    return row_of("RMW Enqueue");
        endcase
    endfunction
    function automatic int req_total(input req_t r);
        if (r.op == OpWrite || r.op == OpRmwWrite || r.op == OpRegWrite) return 2 + beats(r);
        return 2;
    endfunction
    function automatic int rep_row(input req_t r);
        unique case (r.reply)
            RpData:    return row_of(beats(r) == 1 ? "Read, 1 or 2 bytes" : "Read, over 2 bytes");
            RpRmwData: return row_of("RMW Read");
            RpAck:     return row_of("Write Acknowledge");
            RpRmwAck:  return row_of("RMW Write Acknowledge");
            default:   return row_of("RMW Read Locked");
        endcase
    endfunction
    function automatic int rep_total(input req_t r);
        if (r.reply == RpRmwData) return beats(r) + 1;
        if (r.reply == RpData && beats(r) > 1) return beats(r);
        return 2;
    endfunction
    function automatic logic [15:0] rep_word(input req_t r, input int n);
        if (r.reply == RpData || r.reply == RpRmwData)
            return n < beats(r) ? r.expect_data[16*n +: 16] : 16'hFFFF;
        return n > 0 ? 16'hFFFF : word0(rep_row(r), 4'd0, 8'd0);
    endfunction

    function automatic logic [23:0] reg_addr(input int target, input logic [4:0] r);
        // Node-local address (p.E-2): register, bus ID 0, module ID.
        reg_addr = {3'b111, 6'b0, r, 3'd0, target < 2 ? 6'(10 + target) : 6'(40), 1'b0};
    endfunction

    // A random operation for BIU i.
    task automatic make_random(input int i);
        int k, room;
        logic [15:0] offset;
        cur[i].who = i;
        cur[i].data = {$urandom, $urandom, $urandom, $urandom};
        if (phase[i] == 1) begin           // second half of a read-modify-write
            cur[i].op = OpRmwWrite;
            phase[i] = 0;
            return;
        end
        cur[i].target = $urandom_range(1);
        offset = $urandom_range(3) == 0 ? 16'($urandom) : 16'($urandom_range(255));
        cur[i].len = 4'($urandom);
        room = 65535 - int'(offset);
        if (int'(cur[i].len) > room) cur[i].len = 4'(room);
        cur[i].addr = {8'(Base + 8'(cur[i].target)), offset};
        k = $urandom_range(99);
        if (k < 35) cur[i].op = OpRead;
        else if (k < 65) cur[i].op = OpWrite;
        else if (k < 80) cur[i].op = OpRmwRead;
        else if (k < 82) cur[i].op = OpForce;
        else if (k < 85) cur[i].op = OpIpc;
        else begin
            logic [4:0] r;
            cur[i].op = $urandom_range(1) == 0 ? OpRegRead : OpRegWrite;
            if ($urandom_range(3) == 0) cur[i].target = 2;
            r = 5'h0B;
            if ($urandom_range(2) == 0) r = 5'h14 + 5'($urandom_range(1));
            cur[i].addr = reg_addr(cur[i].target, r);
            // Keep the array address inside the 16K words.
            cur[i].len = 4'($urandom_range(1));
            if (cur[i].len == 0) cur[i].addr[0] = $urandom_range(1) == 1;
            if (r == 5'h0B) begin
                cur[i].data[15:14] = 0;
                if (cur[i].addr[0]) cur[i].data[7:6] = 0;
            end
        end
    endtask

    logic mcu_drives;
    int   drivers;
    always @(posedge clk) begin
        automatic int grants_now = grant_q.size(), depth_now = pipe.size();
        automatic logic next_free, expired;
        automatic logic [Bius-1:0] new_slot = '0;
        automatic int who;
        cycle <= cycle + 1;
        drivers = int'(m_out[0]) + int'(m_out[1]) + int'(biu_drives);
        mcu_drives = m_out[0] || m_out[1];
        if (init) begin
            pipe.delete();
            grant_q.delete();
            slots.delete();
            left = 0;
            round = 0;
            contend = 0;
            holding = 0;
            rq <= 0;
            cont <= 0;
            timer = limit;
        end else begin
            // ---- wires
            check(drivers <= 1, "one driver at a time");
            check(expect_perr || chk == parity(macd, ctl), "parity");
            check(perr[0] == perr[1] && (!perr[0] || expect_perr), "parity error signal");
            if (perr[0]) n_perr++;
            for (int m = 0; m < 2; m++) begin
                if (erep[m]) n_erep[m]++;
                if (eunc[m]) n_eunc[m]++;
            end

            // Every node must keep the same record, or two would drive at once.
            check(m_depth[0] == 2'(depth_now) && m_depth[1] == 2'(depth_now), "requests waiting");
            check(m_grants[0] == 2'(grants_now) && m_grants[1] == 2'(grants_now), "grants waiting");

            // ---- framing and contents
            expired = 0;
            reply_now = 0;
            if (left == 0) begin
                if (ctl == 3'b111) begin
                    check(drivers == 0 && (macd == 16'hFFFF || expect_perr), "idle bus");
                end else begin
                    pos = 0;
                    if (tx_on && !tx_reply && tx_pos == 1) begin
                        row = tx_row;
                        total = tx_total;
                        who = grant_q.pop_front();
                        check(who == tx.who && ctl[2:1] != 2'b01, "request from the granted BIU");
                        if (tx.op != OpIpc && tx.op != OpEnqueue) begin
                            perform(tx);
                            if (drop_request) tx.reply = RpNone;
                            tx.sent = cycle + longint'(tx_total) - 1;
                            pipe.push_back(tx);
                            check(pipe.size() <= 3, "at most three requests wait");
                            if (pipe.size() == 3) n_full++;
                        end
                    end else begin
                        reply_now = 1;
                        check(depth_now > 0, "a reply needs a request");
                        if (depth_now == 0) $fatal(1, "TEST FAILED: unexpected reply");
                        row = rep_row(pipe[0]);
                        total = rep_total(pipe[0]);
                        check(pipe[0].reply != RpNone, "reply that nobody owes");
                        check(pipe[0].target == 2 ? biu_drives : m_out[pipe[0].target & 1],
                              "the node addressed replies");
                        check(depth_d > 0 && (grants_d == 0 || depth_d == 3),
                              "a reply gives way to a grant");
                        if (last_end == 1) n_b2b++;
                        if (pipe[0].target < 2) begin
                            int lat;
                            lat = int'(cycle - pipe[0].sent);
                            lat_sum += longint'(lat);
                            lat_n++;
                            if (lat < lat_min) lat_min = lat;
                            if (lat > lat_max) lat_max = lat;
                        end
                        // The answer goes to its BIU.
                        who = pipe[0].who;
                        cur[who] = pipe[0];
                        replying = pipe[0];
                        st[who] <= BiuDone;
                        if (pipe[0].reply == RpRmwAck) rmw_acks++;
                    end
                    left = total;
                    n_msg[row]++;
                end
            end
            last_end = left == 0 ? last_end + 1 : 0;
            if (left > 0) begin
                want_ctl = code(row, pos, total);
                check(ctl == want_ctl, $sformatf("control code of %s, clock %0d of %0d: %b",
                                                 fmt_name[row], pos, total, ctl));
                if (reply_now || (pos > 0 && mcu_drives) || (!tx_on && pos > 0))
                    check(macd == rep_word(replying, pos),
                          $sformatf("%s, word %0d is %h", fmt_name[row], pos, macd));
                pos++;
                left--;
            end

            // ---- timeout stands in for a reply
            if (depth_now > 0 && timer == 1 && !reply_now) begin
                expired = 1;
                n_timeouts++;
                check(limit == 128, "timeout only where expected");
                cur[pipe[0].who] = pipe[0];
                cur[pipe[0].who].reply = RpNone;
                st[pipe[0].who] <= BiuDone;
            end
            if (reply_now || expired) void'(pipe.pop_front());
            timer = (depth_now == 0 || reply_now || expired) ? limit : timer - 1;

            // ---- arbitration: what the lines show was requested a clock ago
            if (rq && !cont) begin
                for (int i = 0; i < Bius; i++) if (contend[i]) begin
                    grant_q.push_back(i);
                    in_slot[i] = 0;
                    st[i] <= BiuGranted;
                end
                contend = 0;
                holding = 0;
                round = 0;
            end else if (round) begin
                automatic logic [Bius-1:0] look = rq ? contend : holding;
                if (rq && id_bit == 5) n_contended++;
                if (rq) holding = 0;       // earlier holders lose
                contend = 0;
                if (!rq) holding = 0;
                for (int i = 0; i < Bius; i++) if (look[i]) begin
                    if (lid[i][id_bit]) holding[i] = 1; else contend[i] = 1;
                end
                id_bit--;
            end else begin
                if (in_slot == 0 && slots.size() > 0) in_slot = slots.pop_front();
                if (in_slot != 0 && grant_q.size() < 3) begin
                    round = 1;
                    contend = in_slot;
                    holding = 0;
                    id_bit = 5;
                end
            end
            rq <= contend != 0;
            cont <= $countones(contend) > 1;

            // ---- BIUs: finish, choose, ask
            for (int i = 0; i < Bius; i++) begin
                if (st[i] == BiuDone && random_on) begin
                    if (cur[i].op == OpRmwRead && cur[i].reply == RpLocked) begin
                        phase[i] = 2;      // queue up behind the lock
                        cur[i].data = 128'(cur[i].addr);
                        cur[i].op = OpEnqueue;
                        pops_seen[i] = rmw_acks;
                        start[i] = 1;
                        enqueued++;
                    end else begin
                        if (cur[i].op == OpRmwRead) phase[i] = 1;
                    end
                    st[i] <= BiuIdle;
                end else if (st[i] == BiuIdle && !start[i]) begin
                    if (phase[i] == 2 && rmw_acks != pops_seen[i]) begin
                        cur[i].op = OpRmwRead;
                        phase[i] = 0;
                        start[i] = 1;
                    end else if (phase[i] != 2 && (random_on || phase[i] == 1)
                                 && $urandom_range(2) == 0) begin
                        make_random(i);
                        start[i] = 1;
                    end
                end
                if (start[i] && st[i] == BiuIdle) begin
                    new_slot[i] = 1;
                    start[i] = 0;
                    st[i] <= BiuWait;
                end
            end
            if (new_slot != 0) slots.push_back(new_slot);

            // ---- drive the next clock
            next_free = left == 0;
            if (tx_on && tx_pos < tx_total && !(tx_reply && tx_total == 2)) begin
                biu_drives <= code(tx_row, tx_pos, tx_total) != 3'b111;
                biu_ctl <= code(tx_row, tx_pos, tx_total);
                biu_macd <= tx_word(tx_pos);
                biu_chk <= parity(tx_word(tx_pos), code(tx_row, tx_pos, tx_total));
                tx_pos++;
            end else begin
                tx_on = 0;
                biu_drives <= 0;
                biu_macd <= '1;
                biu_ctl <= '1;
                biu_chk <= 2'b11;
                if (next_free && grants_now > 0 && depth_now < 3) begin
                    tx = cur[grant_q[0]];
                    tx_on = 1;
                    tx_reply = 0;
                    tx_row = req_row(tx);
                    tx_total = req_total(tx);
                    st[tx.who] <= (tx.op == OpIpc || tx.op == OpEnqueue) ? BiuIdle : BiuSent;
                end else if (next_free && depth_now > 0 && pipe.size() > 0 && !expired && !reply_now
                             && pipe[0].target == 2 && (grants_now == 0 || depth_now == 3)
                             && biu_delay == 0) begin
                    tx = pipe[0];
                    tx_on = 1;
                    tx_reply = 1;
                    tx_row = rep_row(tx);
                    tx_total = rep_total(tx);
                    biu_delay = $urandom_range(40);
                end else if (biu_delay > 0) biu_delay--;
                if (tx_on) begin
                    biu_drives <= 1;
                    biu_ctl <= code(tx_row, 0, tx_total);
                    biu_macd <= tx_word(0);
                    biu_chk <= parity(tx_word(0), code(tx_row, 0, tx_total));
                    tx_pos = 1;
                end
            end
            depth_d = depth_now;
            grants_d = grants_now;
        end
    end

    function automatic logic [15:0] tx_word(input int n);
        if (tx_reply) return rep_word(tx, n);
        if (n == 0) return word0(tx_row, tx.len, tx.op == OpIpc ? tx.data[7:0] : tx.addr[23:16]);
        if (tx.op == OpIpc || tx.op == OpEnqueue) return 16'hFFFF;
        if (n == 1) return tx.addr[15:0];
        return tx.data[16*(n - 2) +: 16];
    endfunction

    // -------------------------------------------------------------- stimulus
    task automatic tick(input int n);
        repeat (n) @(negedge clk);
        #1;
    endtask

    // One operation by BIU 0, with the reply it got.
    task automatic one(input op_e op, input logic [23:0] a, input int bytes,
                       input logic [127:0] d, input int target);
        tick(1);
        cur[0].op = op; cur[0].addr = a; cur[0].len = 4'(bytes - 1); cur[0].data = d;
        cur[0].who = 0; cur[0].target = target;
        start[0] = 1;
        while (st[0] == BiuIdle) tick(1);
        while (st[0] != BiuDone) tick(1);
        st[0] = BiuIdle;
    endtask

    task automatic wait_quiet();
        logic busy;
        random_on = 0;
        busy = 1;
        while (busy) begin
            tick(1);
            busy = 0;
            for (int i = 0; i < Bius; i++) begin
                if (st[i] == BiuDone) begin
                    if (cur[i].op == OpRmwRead && cur[i].reply == RpRmwData) phase[i] = 1;
                    st[i] = BiuIdle;
                end
                if (st[i] != BiuIdle || start[i] || phase[i] == 1) busy = 1;
                if (phase[i] == 2 && !busy) phase[i] = 0;
            end
        end
    endtask

    function automatic logic [19:0] cell_of(input logic [13:0] w);
        cell_of = 20'(w);                  // 256K RAMs, good parts: no reordering
    endfunction

    task automatic setup(input int m, input logic staging, input logic scrub, input logic noparity);
        one(OpRegWrite, reg_addr(m, 5'h08), 2, 128'd2, m);
        one(OpRegWrite, reg_addr(m, 5'h09), 2, 128'({8'(Base + 8'(m)), 8'(Base + 8'(m))}), m);
        one(OpRegWrite, reg_addr(m, 5'h06), 2, 128'({6'b0, staging, 1'b0, 8'h80}), m);
        one(OpRegWrite, reg_addr(m, 5'h07), 2, 128'({6'b0, scrub, 8'b0, noparity}), m);
    endtask

    // The board of either MCU.
    function automatic logic [39:0] peek(input int m, input logic [13:0] w);
        peek = m == 0 ? node[0].board.mem[cell_of(w)] : node[1].board.mem[cell_of(w)];
    endfunction
    task automatic poke(input int m, input logic [13:0] w, input logic [39:0] v);
        if (m == 0) node[0].board.mem[cell_of(w)] = v; else node[1].board.mem[cell_of(w)] = v;
    endtask

    initial begin
        string dir;
        logic [39:0] v;
        logic [31:0] was;
        int e0, u0, t0, p0;

        if (!$value$plusargs("SPEC43204=%s", dir)) dir = "../intel_43204/spec";
        load_formats(dir);
        foreach (n_msg[i]) n_msg[i] = 0;
        for (int i = 0; i < Bius; i++) begin
            st[i] = BiuIdle; start[i] = 0; phase[i] = 0; lid[i] = 6'(i * 16 + $urandom_range(15));
        end
        for (int m = 0; m < 2; m++) begin
            n_erep[m] = 0; n_eunc[m] = 0; locked[m] = 0; r_low[m] = 0; scrub_en[m] = 0;
            for (int w = 0; w < 16384; w++) begin mm[m][w] = 0; bad[m][w] = 0; end
        end

        // Cold start.
        init = 1;
        for (int m = 0; m < 2; m++) pins[m] = 0;
        tick(40);
        for (int m = 0; m < 2; m++) begin
            logic [5:0] id;
            id = 6'(10 + m);
            pins[m] = {1'b0, 2'b11, 1'b1, 1'b0, 6'd0, 1'b0, ^id, id, 1'b0};
        end
        biu_macd = 16'h0000; biu_ctl = '1; biu_chk = parity(16'h0000, 3'b111);
        d1 = 1; tick(1); d1 = 0;
        for (int m = 0; m < 2; m++) pins[m] = 20'h00004;
        d2 = 1; tick(1); d2 = 0;
        biu_macd = '1; biu_chk = 2'b11;
        tick(2);
        init = 0;
        tick(4);

        // Identity, then set-up. The long timeout must be in every node first.
        for (int m = 0; m < 2; m++) begin
            t0 = n_timeouts;
            one(OpRead, {8'(Base + 8'(m)), 16'd0}, 4, 0, 3);
            check(n_timeouts == t0 + 1 && cur[0].reply == RpNone, "no reply before Memory Enabled");
        end
        for (int m = 0; m < 2; m++) setup(m, 0, 0, 0);
        limit = 2 * 65536 + 128;
        tick(2);
        // Clear both arrays; a read has to wait for the end.
        for (int m = 0; m < 2; m++) one(OpRegWrite, reg_addr(m, 5'h18), 2, 0, m);
        one(OpRead, {8'(Base + 8'd1), 16'hFFF0}, 16, 0, 1);
        lat_sum = 0; lat_n = 0; lat_max = 0; lat_min = 1000000;

        // Latency on an idle bus.
        for (int n = 1; n <= 16; n++) begin
            longint s;
            int k;
            s = lat_sum; k = lat_n;
            one(OpRead, {Base, 16'(64 * n)}, n, 0, 0);
            if (n == 1 || n == 4 || n == 16)
                $display("Read of %0d bytes on an idle bus: %0d clocks from request to reply", n,
                         int'(lat_sum - s) / (lat_n - k));
        end
        lat_sum = 0; lat_n = 0; lat_max = 0; lat_min = 1000000;

        // Random traffic: without and with write protection of bad words.
        for (int round_no = 0; round_no < 2; round_no++) begin
            random_on = 1;
            tick(400_000);
            wait_quiet();
            check(!(locked[0] || locked[1]), "all locks released");
            for (int m = 0; m < 2; m++) one(OpRegWrite, reg_addr(m, 5'h07), 2, 128'h200, m);
        end
        for (int m = 0; m < 2; m++) one(OpRegWrite, reg_addr(m, 5'h07), 2, 0, m);
        $display("Reply latency under load: %0d to %0d clocks, mean %0d", lat_min, lat_max,
                 int'(lat_sum / longint'(lat_n)));

        // The boards hold what the model holds.
        for (int m = 0; m < 2; m++) for (int w = 0; w < 16384; w++) begin
            v = peek(m, 14'(w));
            check({v[39:20], v[12:1]} == mm[m][w], "array contents after random traffic");
        end

        // Errors: read data goes out uncorrected and is reported, or with staging
        // corrected and not reported (pp.5-11, 10-4).
        for (int st_on = 0; st_on < 2; st_on++) for (int m = 0; m < 2; m++) begin
            setup(m, st_on == 1, 0, 0);
            for (int k = 0; k < 40; k++) begin
                logic [13:0] w;
                int b;
                w = 14'(512 + 40 * st_on + k);
                b = $urandom_range(11);
                one(OpWrite, {8'(Base + 8'(m)), w, 2'b00}, 4, 128'($urandom), m);
                v = peek(m, w);
                poke(m, w, v ^ (40'd1 << (b + 1)));
                was = mm[m][w];
                if (st_on == 0) mm[m][w][b] = !mm[m][w][b];
                e0 = n_erep[m]; u0 = n_eunc[m];
                one(OpRead, {8'(Base + 8'(m)), w, 2'b00}, 4, 0, m);
                tick(2);
                check(n_erep[m] - e0 == (st_on == 0 ? 1 : 0) && n_eunc[m] == u0,
                      "report of a corrected error");
                mm[m][w] = was;
                // A byte write corrects the rest of the word.
                one(OpWrite, {8'(Base + 8'(m)), w, 2'b11}, 1, 128'($urandom), m);
                one(OpRead, {8'(Base + 8'(m)), w, 2'b00}, 4, 0, m);
                one(OpForce, {8'(Base + 8'(m)), w, 2'b10}, 1, 0, m);
                // Repeated after an error report, it does not complain about its own mark (K58).
                e0 = n_erep[m]; u0 = n_eunc[m];
                one(OpForce, {8'(Base + 8'(m)), w, 2'b10}, 1, 0, m);
                tick(2);
                check(n_erep[m] == e0 && n_eunc[m] == u0, "report of a repeated Force Bad ECC");
                one(OpRead, {8'(Base + 8'(m)), w, 2'b00}, 4, 0, m);
                tick(2);
                check(n_erep[m] == e0 + 1 && n_eunc[m] == u0 + 1, "report of an uncorrectable error");
                one(OpWrite, {8'(Base + 8'(m)), w, 2'b00}, 4, 128'($urandom), m);
            end
        end

        // A request with bad parity is not carried out; with detection off it is.
        for (int off = 0; off < 2; off++) begin
            for (int m = 0; m < 2; m++) begin
                setup(m, 0, 0, off == 1);
                one(OpRegWrite, reg_addr(m, 5'h08), 2, 0, m);
            end
            limit = 128;
            tick(4);
            for (int k = 0; k < 60; k++) begin
                logic [31:0] keep;
                int at;
                keep = mm[0][700 + k];
                t0 = n_timeouts; p0 = n_perr;
                at = $urandom_range(3);
                cur[0].op = OpWrite; cur[0].addr = {Base, 14'(700 + k), 2'b00}; cur[0].len = 3;
                cur[0].data = 128'($urandom); cur[0].who = 0; cur[0].target = 0;
                start[0] = 1;
                expect_perr = off == 0;
                drop_request = off == 0;
                while (!biu_drives) tick(1);
                tick(at);
                flip_chk = 2'(1 << (k % 2));
                expect_perr = 1;
                tick(1);
                flip_chk = 0;
                if (off == 1) expect_perr = 0;
                while (st[0] != BiuDone) tick(1);
                st[0] = BiuIdle;
                expect_perr = 0;
                drop_request = 0;
                if (off == 0) mm[0][700 + k] = keep;
                check(n_timeouts - t0 == (off == 0 ? 1 : 0), "bad parity: reply only if ignored");
                check(n_perr - p0 == (off == 0 ? 1 : 0), "bad parity: one signal");
                one(OpRead, {Base, 14'(700 + k), 2'b00}, 4, 0, 0);
            end
        end

        // Timeouts: to nobody, and to an MCU that is busy with Clear Memory.
        for (int m = 0; m < 2; m++) one(OpRegWrite, reg_addr(m, 5'h07), 2, 0, m);
        for (int k = 0; k < 40; k++) begin
            one(OpRead, {8'h40, 16'($urandom)}, 1 + $urandom_range(15), 0, 3);
            check(cur[0].reply == RpNone, "nobody replies");
            one(OpRead, {8'(Base + 8'(k % 2)), 16'($urandom_range(60000))}, 1 + $urandom_range(15),
                0, k % 2);
        end
        one(OpRegWrite, reg_addr(0, 5'h18), 2, 0, 0);
        t0 = n_timeouts;
        for (int k = 0; k < 6; k++) begin
            // Reads only: they are carried out late, or not at all once four wait.
            one(OpRead, {Base, 16'(k * 32)}, 8, 0, 3);
            one(OpRead, {8'(Base + 8'd1), 16'(k * 32)}, 8, 0, 1);
        end
        check(n_timeouts == t0 + 6, "requests time out during Clear Memory");
        for (int w = 0; w < 16384; w++) begin mm[0][w] = 0; bad[0][w] = 0; end
        tick(83_000);
        one(OpRead, {Base, 16'h1234}, 13, 0, 0);
        // A read-modify-write that times out must not leave the lock behind.
        one(OpRegWrite, reg_addr(0, 5'h18), 2, 0, 0);
        one(OpRmwRead, {Base, 16'h0040}, 4, 0, 3);
        tick(83_000);
        one(OpRmwRead, {Base, 16'h0040}, 4, 0, 0);
        check(cur[0].reply == RpRmwData, "lock is free after a timeout");
        one(OpRmwWrite, {Base, 16'h0040}, 4, 128'hABCD_1234, 0);

        for (int i = 0; i < rows; i++) begin
            check(n_msg[i] > 40, {"message seen: ", fmt_name[i]});
            $display("  %-30s %0d", fmt_name[i], n_msg[i]);
        end
        check(n_full > 1000 && n_contended > 300 && enqueued > 50, "full pipeline, contention, queueing");
        $display("Pipeline full: %0d  Contended rounds: %0d  RMW queued: %0d  Timeouts: %0d", n_full,
                 n_contended, enqueued, n_timeouts);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED");
        else $fatal(1, "TEST FAILED");
        $finish;
    end

    initial begin
        repeat (5_000_000) @(posedge clk);
        $display("TIMEOUT");
        $fatal(1, "TIMEOUT");
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, srep[0], srep[1]};

endmodule
