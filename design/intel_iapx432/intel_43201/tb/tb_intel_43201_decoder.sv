// Self-checking test of instruction fetch and decoder together.
//
// Objects and expected results come from scripts/gen_decoder_vectors.py. Memory answers
// after random delays. The test also jumps to other instructions at random times, delays
// the acceptance of instructions, and injects bus errors.
/* verilator lint_off UNUSEDSIGNAL */      // upper bits of small integers
/* verilator lint_off BLKSEQ */
module tb_intel_43201_decoder;

    localparam int MaxObjects = 4000;
    localparam int MaxRecords = 400000;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic        restart = 1'b0;
    logic [15:0] restart_ip = 16'd0;
    logic        req, req_ready = 1'b0, rsp_valid = 1'b0, rsp_error = 1'b0;
    logic [12:0] req_addr;
    logic [31:0] rsp_data = 32'd0;
    logic [2:0]  rsp_bytes = 3'd0;
    logic [31:0] window;
    logic [6:0]  avail;
    logic        at_end, bus_error;
    logic [4:0]  take;
    logic        valid, ready = 1'b0, undefined, fetch_fault, fetch_error, branch, absolute;
    logic [15:0] ip, target;
    logic [8:0]  length;
    logic [7:0]  oper;
    logic [2:0][2:0]  size, opnd;
    logic [2:0][1:0]  mode, sel_mode, base_kind, index_kind;
    logic [2:0][7:0]  sel_as, base_as, index_as;
    logic [2:0][15:0] sel_disp, direct, base_disp, index_disp;

    intel_43201_fetch u_fetch (
        .clk, .rst_n, .restart_i(restart), .ip_i(restart_ip), .req_o(req), .req_ready_i(req_ready),
        .req_addr_o(req_addr), .rsp_valid_i(rsp_valid), .rsp_data_i(rsp_data), .rsp_bytes_i(rsp_bytes),
        .rsp_error_i(rsp_error), .window_o(window), .avail_o(avail), .end_o(at_end),
        .bus_error_o(bus_error), .take_i(take));

    intel_43201_decoder u_decoder (
        .clk, .rst_n, .restart_i(restart), .ip_i(restart_ip), .window_i(window), .avail_i(avail),
        .end_i(at_end), .bus_error_i(bus_error), .take_o(take), .valid_o(valid), .ready_i(ready),
        .ip_o(ip), .length_o(length), .undefined_o(undefined), .fetch_fault_o(fetch_fault),
        .fetch_error_o(fetch_error), .operator_o(oper), .size_o(size), .opnd_o(opnd), .branch_o(branch),
        .absolute_o(absolute), .target_o(target), .mode_o(mode), .sel_mode_o(sel_mode), .sel_as_o(sel_as),
        .sel_disp_o(sel_disp), .direct_o(direct), .base_kind_o(base_kind), .base_as_o(base_as),
        .base_disp_o(base_disp), .index_kind_o(index_kind), .index_as_o(index_as),
        .index_disp_o(index_disp));

    logic [95:0]  r [3];
    logic [331:0] got;
    always_comb begin
        for (int i = 0; i < 3; i++)
            r[i] = {mode[i], sel_mode[i], sel_as[i], sel_disp[i], direct[i], base_kind[i], base_as[i],
                    base_disp[i], index_kind[i], index_as[i], index_disp[i]};
        got = {oper, size[0], size[1], size[2], opnd[0], opnd[1], opnd[2], branch, absolute, target,
               r[0], r[1], r[2]};
    end

    // Vectors
    byte unsigned mem [MaxObjects * 8192];
    int           bytes_of [MaxObjects], count_of [MaxObjects];
    int           rec_ip [MaxRecords], rec_len [MaxRecords], rec_kind [MaxRecords];
    logic [331:0] rec_fields [MaxRecords];
    int           objects = 0, records = 0;

    int obj = 0, next_obj = 0;             // object that memory serves
    int bad = -1;                          // byte address with a bus error, -1: none
    int slow = 0;                          // average delay of memory

    // Memory
    int  wait_left = -1;
    int  addr;
    logic outstanding = 1'b0;
    logic accepted = 1'b0;
    logic [12:0] accepted_addr = 13'd0;
    always @(posedge clk) begin
        if (req && int'(req_addr) > bytes_of[obj] + 3) fail("request far behind the end");
        accepted      <= req && req_ready;
        accepted_addr <= req_addr;
    end
    always @(negedge clk) begin
        if (accepted) begin
            if (outstanding) fail("second request while one is open");
            if (accepted_addr[0]) fail("odd address");
            outstanding = 1'b1;
            addr        = int'(accepted_addr);
            wait_left   = $urandom_range(0, slow);
        end
        rsp_valid = 1'b0;
        rsp_error = 1'b0;
        rsp_data  = $urandom;
        rsp_bytes = 3'($urandom);
        if (outstanding) begin
            if (wait_left > 0) wait_left--;
            else begin
                rsp_valid   = 1'b1;
                outstanding = 1'b0;
                rsp_bytes   = 3'd0;
                for (int i = 0; i < 4; i++)
                    if (addr + i < bytes_of[obj]) begin
                        rsp_bytes++;
                        rsp_data[8*i +: 8] = mem[obj * 8192 + addr + i];
                    end
                // The 43202 reads three last bytes in two parts, and may always deliver fewer
                if (rsp_bytes == 3'd3 || (rsp_bytes == 3'd4 && $urandom_range(3) == 0)) rsp_bytes = 3'd2;
                if (bad >= addr && bad < addr + 4) rsp_error = 1'b1;
            end
        end
        req_ready = $urandom_range(0, slow) == 0;
    end
    int checks = 0, failures = 0;
    int n_ok = 0, n_end = 0, n_undefined = 0, n_error = 0, n_restart = 0, n_restart_busy = 0, n_hold = 0;
    int n_oper [256], n_bit [32], n_mode [4][4], n_base [4], n_index [4], longest = 0;

    task automatic fail(input string what);
        failures++;
        if (failures > 300) begin
            $display("TEST FAILED: stopped after %0d", failures);
            $finish;
        end
        if (failures <= 15) $display("FAIL: %s (object %0d, ip %0d, time %0t)", what, obj, ip, $time);
    endtask

    task automatic jump(input int to);
        @(negedge clk);
        restart    = 1'b1;
        restart_ip = 16'(to);
        obj        = next_obj;
        ready      = 1'($urandom);         // must not matter
        n_restart++;
        if (outstanding) n_restart_busy++;
        @(negedge clk);
        restart    = 1'b0;
        restart_ip = 16'($urandom);
        ready      = 1'b0;
    endtask

    // Wait for the next instruction and compare it. stop: it was the last possible one.
    task automatic one(input int k, output logic stop);
        int limit, hold;
        logic [331:0] first;
        logic in_error;
        limit = 0;
        stop = 1'b0;
        @(negedge clk);
        while (!valid) begin
            limit++;
            if (limit > 3000) begin
                fail("no result");
                stop = 1'b1;
                return;
            end
            @(negedge clk);
        end
        checks++;
        // A bus error hides everything from its request on. Requests start at the last restart,
        // so the first lost byte is even with the restart address: the outcome is known only
        // for instructions that end before, or start behind, the 4 bytes around it.
        in_error = bad >= 0 && fetch_error;
        if (int'(ip) != rec_ip[k] % 65536) fail($sformatf("ip, expected %0d", rec_ip[k]));
        if (in_error) begin
            if (undefined || fetch_fault) fail("two reasons");
            if (rec_kind[k] != 1 && rec_ip[k] + rec_len[k] <= 8 * (bad - 3)) fail("early bus error");
            n_error++;
            stop = 1'b1;
        end else if (bad >= 0 && rec_ip[k] + rec_len[k] > 8 * bad + 8 && rec_ip[k] < 8 * bad + 8) begin
            fail("bus error not reported");
        end else if (rec_kind[k] == 1) begin
            if (!fetch_fault || undefined || fetch_error) fail("end of object not reported");
            n_end++;
            stop = 1'b1;
        end else if (rec_kind[k] == 2) begin
            if (!undefined || fetch_fault || fetch_error || int'(length) != rec_len[k]) fail("undefined opcode");
            n_undefined++;
            stop = 1'b1;
        end else begin
            if (undefined || fetch_fault || fetch_error) fail("unexpected fault");
            if (int'(length) != rec_len[k]) fail($sformatf("length %0d, expected %0d", length, rec_len[k]));
            if (got != rec_fields[k]) fail($sformatf("fields\n  got      %h\n  expected %h", got, rec_fields[k]));
            n_ok++;
            n_oper[oper]++;
            n_bit[ip[4:0]]++;
            if (int'(length) > longest) longest = int'(length);
            for (int i = 0; i < 3; i++)
                if (opnd[0] == 3'(i + 1) || opnd[1] == 3'(i + 1) || opnd[2] == 3'(i + 1)) begin
                    n_mode[mode[i]][sel_mode[i]]++;
                    n_base[base_kind[i]]++;
                    n_index[index_kind[i]]++;
                end
        end
        // Held until it is accepted
        hold = ($urandom_range(0, 3) == 0) ? $urandom_range(1, 12) : 0;
        first = got;
        repeat (hold) begin
            @(negedge clk);
            if (!valid || got != first) fail("not held");
            n_hold++;
        end
        ready = 1'b1;
        @(posedge clk);
        #1 ready = 1'b0;
    endtask

    initial begin
        int f, n, first, base, k, stray, skip;
        string dir;
        logic stop;
        if (!$value$plusargs("VECTORS=%s", dir)) $fatal(1, "+VECTORS=directory missing");
        f = $fopen({dir, "/objects.bin"}, "rb");
        if (f == 0) $fatal(1, "no vectors");
        n = $fread(mem, f);
        $fclose(f);
        f = $fopen({dir, "/objects.txt"}, "r");
        while ($fscanf(f, "%d %d", bytes_of[objects], count_of[objects]) == 2) objects++;
        $fclose(f);
        f = $fopen({dir, "/records.txt"}, "r");
        while ($fscanf(f, "%d %d %d %h", rec_ip[records], rec_len[records], rec_kind[records],
                       rec_fields[records]) == 4) records++;
        $fclose(f);
        if (n != objects * 8192 || objects == 0) $fatal(1, "bad vectors");

        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        first = 0;
        for (int o = 0; o < objects; o++) begin
            next_obj = o;                  // the memory changes with the jump
            slow = $urandom_range(0, 3) == 0 ? $urandom_range(3, 20) : 0;
            bad  = -1;
            jump(rec_ip[first]);
            k = 0;
            stop = 1'b0;
            while (!stop && k < count_of[o]) begin
                if ($urandom_range(0, 30) == 0) begin
                    // A few instructions elsewhere, then back
                    repeat ($urandom_range(0, 12)) @(negedge clk);
                    stray = $urandom_range(0, count_of[o] - 1);
                    if (rec_ip[first + stray] >= 65536) stray = 0;
                    jump(rec_ip[first + stray]);
                    base = $urandom_range(0, 3);
                    for (int i = 0; i < base && stray + i < count_of[o]; i++) begin
                        logic s;
                        one(first + stray + i, s);
                        if (s) break;
                    end
                    if (rec_ip[first + k] >= 65536) break;
                    jump(rec_ip[first + k]);
                end
                one(first + k, stop);
                k++;
            end
            // The same object with a bus error
            if (o % 4 == 0) begin
                while (outstanding || rsp_valid) @(negedge clk);
                skip = $urandom_range(0, count_of[o] - 1);
                if (rec_ip[first + skip] < 65536) begin
                    bad = rec_ip[first + skip] / 8 + $urandom_range(0, 80);
                    if (bad < bytes_of[o]) begin
                        jump(rec_ip[first + skip]);
                        stop = 1'b0;
                        for (int i = skip; !stop && i < count_of[o]; i++) one(first + i, stop);
                    end
                    while (outstanding || rsp_valid) @(negedge clk);
                    bad = -1;
                end
            end
            first += count_of[o];
        end

        for (int i = 1; i <= 224; i++) if (n_oper[i] == 0) fail($sformatf("operator %0d never seen", i));
        for (int i = 0; i < 32; i++) if (n_bit[i] == 0) fail("a bit position never seen");
        for (int i = 0; i < 4; i++) begin
            if (n_base[i] == 0 || n_index[i] == 0) fail("an indirect form never seen");
            for (int j = 0; j < 4; j++) if (n_mode[i][j] == 0) fail("a reference form never seen");
        end
        if (longest != 272) fail("the longest instruction never seen");
        if (n_end == 0 || n_undefined == 0 || n_error == 0 || n_restart_busy == 0 || n_hold == 0)
            fail("a case never seen");
        $display("%0d checks: %0d instructions (longest %0d bits), %0d ends, %0d undefined, %0d bus errors",
                 checks, n_ok, longest, n_end, n_undefined, n_error);
        $display("%0d jumps, %0d of them with a read under way", n_restart, n_restart_busy);
        if (failures == 0) $display("TEST PASSED"); else $display("TEST FAILED: %0d", failures);
        $finish;
    end

endmodule
