// Self-checking test of the processor bus master of the 43202 together with the bus monitor
// of the 43201. The partner is a slave model written from 171873-001 Figures 11 to 17 and
// Tables 1 to 4. ICS and ACD carry noise in every state in which they mean nothing.
//
// Everything changes just after the rising edge and is looked at in the middle of the clock.
module tb_intel_43202_bus;

    /* verilator lint_off BLKSEQ */
    logic clk = 0;
    always #50 clk <= !clk;
    int     checks = 0, failures = 0;
    longint cycle = 0;
    function automatic void check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 15) $display("FAIL at clock %0d: %s", cycle, what);
            if (failures > 300) $fatal(1, "TEST FAILED: stopped after %0d", failures);
        end
    endfunction

    logic        rst_n = 0, clear = 0;
    logic        valid = 0, ready, other = 0, write = 0, rmw = 0, cancel = 0;
    logic [2:0]  length = 0;
    logic [1:0]  modifier = 0;
    logic [23:0] addr = 0;
    logic [79:0] wdata = 0;
    logic        rsp, rsp_error, rsp_cancelled, locked;
    logic [79:0] rdata;
    logic [15:0] acd, cpu_acd, slave_acd = 0;
    logic        oe, prq, bout, ics = 1;
    logic        ins, ins_error, message, taken = 0;
    logic [31:0] ins_data;
    logic [2:0]  ins_bytes;
    assign acd = oe ? cpu_acd : slave_acd;

    intel_43202_bus dut (
        .clk, .rst_n, .clear_i(clear), .req_valid_i(valid), .req_ready_o(ready),
        .req_other_i(other), .req_write_i(write), .req_rmw_i(rmw), .req_length_i(length),
        .req_modifier_i(modifier), .req_addr_i(addr), .req_data_i(wdata), .cancel_i(cancel),
        .rsp_valid_o(rsp), .rsp_error_o(rsp_error), .rsp_cancelled_o(rsp_cancelled),
        .rsp_data_o(rdata), .locked_o(locked), .acd_i(acd), .acd_o(cpu_acd), .acd_oe_o(oe),
        .prq_o(prq), .ics_i(ics), .bout_mid_o(bout));
    intel_43201_monitor mon (
        .clk, .rst_n, .clear_i(clear), .acd_i(acd), .prq_i(prq), .ics_i(ics),
        .ins_valid_o(ins), .ins_data_o(ins_data), .ins_bytes_o(ins_bytes),
        .ins_error_o(ins_error), .message_o(message), .taken_i(taken));

    localparam int Bytes [8] = '{1, 2, 4, 6, 8, 10, 16, 32};

    // ------------------------------------------------------ accepted requests
    typedef struct {
        logic        other, write, rmw;
        logic [2:0]  length;
        logic [1:0]  modifier;
        logic [23:0] addr;
        logic [79:0] data;                 // to write, or read
        logic        error, cancelled;
        longint      start;                // clock of its first state
    } access_t;
    access_t todo [$];                     // accepted, first state still to come
    access_t running [$];                  // first state seen, response still to come

    // ------------------------------------------------------------- the slave
    typedef enum {Idle, Second, Skip, Data, End} state_t;
    state_t      s = Idle;
    access_t     now;
    int          t = 0, waits = 0, slow = 0, quiet = 0;
    logic        must_cancel, bout_before = 0, lock = 0;
    logic [2:0]  pending = 0;              // messages, as in interconnect register 2
    logic        gap = 0;                  // ICS must be high once before the next message
    logic        next_ics;
    logic [15:0] next_acd;
    int          errors_percent = 10;
    int n_length [8], n_over = 0, n_over_error = 0, n_cancel = 0, n_error = 0, n_rmw = 0, n_wait = 0,
        n_message = 0, n_clear = 0, n_cut = 0, n_ins = 0, n_refused = 0, n_other = 0, n_done = 0, n_short [2], n_quiet = 0;

    function automatic void first_state();
        logic [7:0] want;
        check(todo.size() > 0, "an access nobody asked for");
        if (todo.size() == 0) return;
        now = todo.pop_front();
        now.start = cycle;
        want = {now.other, now.write, now.rmw, now.length, now.modifier};
        check(oe && bout, "ACD and BOUT in the first state");
        check(acd[15:8] == want, $sformatf("specification %b, expected %b", acd[15:8], want));
        check(acd[7:0] == now.addr[7:0], "low address");
    endfunction

    // One look at each state, and the ICS and ACD of the next one
    always @(negedge clk) begin
        state_t next;
        next     = s;
        next_ics = 1'($urandom);
        next_acd = 16'($urandom);
        if (!rst_n || clear) begin
            check(!ready, "a request accepted during INIT or CLR/");
            next = Idle;
            if (clear) begin
                n_clear++;
                n_cut += int'(s == Data);
                quiet = 6;
                todo.delete();
                running.delete();
                lock = 0;
                gap = 0;
            end
            bout_before = 0;
        end else begin
            check(locked == lock, "the lock output");
            // Requests and responses first: the slave has not changed the queues yet.
            if (rsp) begin
                access_t a;
                check(running.size() > 0 || s == Second, "a response without an access");
                if (s == Second) begin     // cancelled: the slave sees it in this very state
                    check(rsp_cancelled && prq && !rsp_error, "a response in the second state");
                end else if (running.size() > 0) begin
                    a = running.pop_front();
                    check(s == End && !rsp_cancelled && rsp_error == a.error, "bus error or its time");
                    if (!a.write && !a.error)
                        check(rdata == a.data, $sformatf("read data %h, expected %h", rdata, a.data));
                    if (!a.other && !a.write && a.modifier == 0) begin
                        n_ins++;
                        check(ins && ins_error == a.error && int'(ins_bytes) == Bytes[a.length], "instruction data announced");
                        if (!a.error) check(ins_data == a.data[31:0], "instruction data");
                    end else check(!ins, "instruction data that is none");
                    if (a.rmw && !a.write && !a.error) lock = 1;
                    n_done++;
                    n_error += int'(a.error);
                    if (!a.write && a.length < 2 && waits == 0) n_short[0] += int'(cycle - a.start == 3);
                end
            end else check(!ins && s != End && !(s == Second && prq), "a missing response");
            case (s)
                Idle, Skip: begin
                    check(prq == bout_before, "BOUT before the first state");
                    if (prq) begin
                        first_state();
                        must_cancel = cancel;
                        next = Second;
                    end else begin
                        check(!oe, "ACD driven in Ti");
                        check(bout == (valid && ready), "BOUT in Ti");
                        next = Idle;
                    end
                end
                Second: begin
                    must_cancel &= !(now.rmw && now.write);
                    check(prq == must_cancel, must_cancel ? "not cancelled" : "cancelled without reason");
                    check(oe && bout, "ACD and BOUT in the second state");
                    if (prq) begin
                        n_cancel++;
                        next = Skip;
                    end else begin
                        check(acd == now.addr[23:8], "high address");
                        check(!lock || (now.rmw && now.write), "another access between the halves");
                        t = 0;
                        waits = 0;
                        n_length[now.length]++;
                        n_other += int'(now.other);
                        now.error = $urandom_range(99) < errors_percent;
                        if (!now.write) begin
                            logic [79:0] d;
                            d = random_data();
                            for (int i = Bytes[now.length]; i < 10; i++) d[8*i +: 8] = 8'h00;
                            now.data = d;
                            if (now.other && now.addr == 24'h2) begin
                                now.data = 80'(pending);
                                now.error = 0;
                            end
                        end
                        next = Data;
                    end
                end
                Data: begin
                    check(!prq && oe == now.write && bout == now.write, "PRQ, ACD or BOUT during the data");
                    if (now.write) begin
                        check(acd[7:0] == now.data[16*t +: 8], "low byte written");
                        if (now.length != 0) check(acd[15:8] == now.data[16*t+8 +: 8], "high byte written");
                    end
                    if (!ics) begin waits++; n_wait++; end
                    else begin
                        t++;
                        if (2 * t >= Bytes[now.length]) begin
                            next = End;
                            running.push_back(now);
                            if (now.rmw && now.write) begin lock = 0; n_rmw++; end
                            if (now.other && !now.write && now.addr == 24'h2) begin
                                // The highest message is cleared.
                                if (pending[2]) pending[2] = 0;
                                else if (pending[1]) pending[1] = 0;
                                else pending[0] = 0;
                                gap = 1;
                            end
                        end
                    end
                end
                default: begin             // End
                    if (prq) begin
                        logic error;
                        check(now.write, "an access overlaps a read");
                        error = now.error;
                        n_short[1] += int'(cycle - now.start == 3);
                        first_state();
                        must_cancel = cancel || error;
                        n_over++;
                        n_over_error += int'(error);
                        next = Second;
                    end else begin
                        check(!oe && !bout, "ACD or BOUT in Tv");
                        next = Idle;
                    end
                end
            endcase
            bout_before = (s == Idle || s == Skip) && !prq && bout;
            if (valid && ready) begin
                access_t a;
                a.other = other; a.write = write; a.rmw = rmw; a.length = length;
                a.modifier = modifier; a.addr = addr; a.data = wdata;
                a.error = 0; a.cancelled = 0; a.start = 0;
                todo.push_back(a);
            end
            check(todo.size() <= 1 && running.size() <= 1, "too many accesses at once");
        end
        // Messages come at any time.
        if ($urandom_range(150) == 0 && !quiet_messages) begin
            logic [2:0] m;
            m = 3'(1 << $urandom_range(2));
            n_message += int'((pending & m) == 0);
            pending |= m;
        end
        if (quiet > 0) quiet--;
        case (next)
            Idle, Second: if (quiet == 0) begin
                next_ics = pending == 0 || gap;
                gap = 0;
            end else n_quiet += int'(!next_ics);
            Skip: ;
            Data: begin
                next_ics = slow == 0 || $urandom_range(slow) == 0;
                if (!now.write && next_ics) begin
                    int n;
                    n = s == Data ? t : 0;
                    next_acd[7:0] = now.data[16*n +: 8];
                    if (now.length != 0) next_acd[15:8] = now.data[16*n+8 +: 8];
                end
            end
            default: next_ics = now.error;
        endcase
        if (rst_n) check(!$isunknown({prq, oe, bout}), "undefined pins");
        s = next;
        cycle++;
    end
    always @(posedge clk) begin
        #1;
        ics = next_ics;
        slave_acd = next_acd;
        cancel = $urandom_range(cancel_rate) == 0;
    end
    int   cancel_rate = 20;
    logic quiet_messages = 0;

    // ----------------------------------------------------------- the requester
    logic aborted = 0;                     // CLR/ came
    task automatic step();
        @(posedge clk);
        #1;
    endtask
    logic got_ready, got_rsp, got_error, got_cancelled, got_message;
    logic [2:0]  got_data;             // of interconnect register 2
    int   open_now = 0;                    // accepted minus answered
    always @(negedge clk) begin
        #1;
        got_ready     = ready;
        got_rsp       = rsp;
        got_error     = rsp_error;
        got_cancelled = rsp_cancelled;
        got_data      = rdata[2:0];
        got_message   = message;
    end
    task automatic clock();                // one clock, with the count of open accesses
        logic v;
        v = valid;
        step();
        open_now += int'(v && got_ready) - int'(got_rsp);
        if (aborted) open_now = 0;
    endtask
    task automatic present(input logic o, input logic w, input logic r, input logic [2:0] l,
                           input logic [1:0] m, input logic [23:0] a, input logic [79:0] d);
        valid = 1; other = o; write = w; rmw = r; length = l; modifier = m; addr = a; wdata = d;
    endtask
    task automatic withdraw();
        valid = 0;
        {other, write, rmw, length, modifier} = 8'($urandom);
        addr = 24'($urandom);
        wdata = {16'($urandom), $urandom, $urandom};
    endtask
    // Wait until the request on the inputs is accepted.
    task automatic until_accepted();
        if (!aborted) do clock(); while (!got_ready && !aborted);
        withdraw();
    endtask
    task automatic until_answered();
        while (open_now > 0 && !aborted) clock();
    endtask
    function automatic logic [79:0] random_data();
        return {16'($urandom), $urandom, $urandom};
    endfunction

    // Forget the message first, then read the register: a new one may follow.
    task automatic take_message();
        if (!aborted) begin taken = 1; clock(); taken = 0; end
        if (!aborted) do begin
            present(1, 0, 0, 1, 3, 24'h2, '0);
            until_accepted();
            until_answered();
        end while (got_cancelled && !aborted);
        if (!aborted) check(got_data != 0 && !got_error, "a message was announced");
    endtask
    task automatic read_modify_write(input logic [23:0] a);
        logic       o;
        logic [2:0] l;
        o = $urandom_range(3) == 0;
        l = 3'($urandom_range(1, 2));
        present(o, 0, 1, l, 3, a, '0);
        until_accepted();
        until_answered();
        if (!aborted && !got_error && !got_cancelled) begin
            if ($urandom_range(1) == 0) begin
                // Something else must wait.
                present(0, 1'($urandom), 0, 1, 0, 24'($urandom), random_data());
                repeat ($urandom_range(1, 6)) if (!aborted) begin
                    clock();
                    if (!aborted) check(!got_ready, "accepted between the halves");
                    n_refused++;
                end
                withdraw();
            end
            repeat ($urandom_range(4)) if (!aborted) clock();
            if (!aborted) present(o, 1, 1, l, 3, a, random_data());
            until_accepted();
            if ($urandom_range(1) == 0) until_answered();
        end
    endtask
    // Note: Verilator 5.020 moves an assignment behind "if (...) continue" before it, so
    // this test does without.
    task automatic work(input int n);
        for (int i = 0; i < n; i++) begin
            int k;
            logic [23:0] a;
            while (aborted) begin          // it may come again meanwhile
                withdraw();
                aborted = 0;
                open_now = 0;
                repeat ($urandom_range(2, 12)) clock();
            end
            k = $urandom_range(99);
            a = 24'($urandom);
            if (a == 24'h2) a = 24'h4;
            if (got_message && $urandom_range(3) != 0) begin
                until_answered();
                take_message();
            end else if (k < 15) read_modify_write(a);
            else if (k < 40) begin
                present(0, 0, 0, 3'($urandom_range(2)), 0, a, '0);
                until_accepted();
            end else begin
                present(1'($urandom_range(4) == 0), k < 75, 0, 3'($urandom_range(5)), 2'($urandom_range(1, 3)), a, random_data());
                until_accepted();
            end
            if ($urandom_range(3) == 0) begin until_answered(); repeat ($urandom_range(6)) clock(); end
        end
        until_answered();
        withdraw();
        repeat (12) clock();
    endtask

    // CLR/ at any time, one clock or more
    int clear_rate = 0;
    always @(posedge clk) begin
        #1;
        clear = rst_n && clear_rate != 0 && $urandom_range(clear_rate) == 0;
        #60 if (clear) aborted = 1;
    end

    initial begin
        for (int i = 0; i < 8; i++) n_length[i] = 0;
        withdraw();
        repeat (3) step();
        rst_n = 1;
        for (int round = 0; round < 120; round++) begin
            slow = round % 4 == 0 ? 0 : round % 4;
            errors_percent = round % 3 == 0 ? 0 : 15;
            cancel_rate = round % 5 == 0 ? 2 : 20;
            clear_rate = round % 6 == 5 ? 40 : 0;
            work(400);
        end
        clear_rate = 0;
        cancel_rate = 1000000;
        repeat (12) clock();
        aborted = 0;
        open_now = 0;
        quiet_messages = 1;
        repeat (4) begin
            repeat (3) clock();
            if (got_message) take_message();
            repeat (8) clock();
        end
        check(pending == 0 && !message, "a message is lost");
        for (int i = 0; i < 6; i++) check(n_length[i] > 500, "every length");
        check(n_over > 1000 && n_over_error > 100 && n_cancel > 500 && n_error > 500 && n_rmw > 500 && n_wait > 5000
              && n_message > 300 && n_clear > 100 && n_cut > 50 && n_ins > 1000 && n_refused > 500 && n_other > 500
              && n_quiet > 100 && n_short[0] > 100 && n_short[1] > 100, "every case seen");
        $display("Accesses %0d (%0d/%0d/%0d/%0d/%0d/%0d by length), overlapped %0d (%0d behind an error), cancelled %0d, bus errors %0d",
                 n_done, n_length[0], n_length[1], n_length[2], n_length[3], n_length[4], n_length[5], n_over, n_over_error, n_cancel, n_error);
        $display("Read-modify-writes %0d, refused in between %0d, instruction reads %0d, messages %0d, CLR/ %0d (%0d during data), shortest %0d reads %0d writes",
                 n_rmw, n_refused, n_ins, n_message, n_clear, n_cut, n_short[0], n_short[1]);
        $display("Checks: %0d  Failures: %0d", checks, failures);
        if (failures == 0) $display("TEST PASSED"); else $fatal(1, "TEST FAILED");
        $finish;
    end
    initial begin #200000000 $fatal(1, "TEST FAILED: too long"); end
    /* verilator lint_on BLKSEQ */
endmodule
