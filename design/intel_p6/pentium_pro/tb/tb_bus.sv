module tb_bus #(parameter int IOQ = 4);
    logic clk = 0, rst_n = 0;
    logic bus_error;
    logic [35:3] bus_error_pa;
    logic [5:0] bus_error_type;
    logic wb_idle, brq_v, brq_own, brq_ready, brs_v, brs_shared, bwb_v, bwb_ready;
    logic [2:0] brq_id, brs_id, rid, id;
    logic [35:3] brq_pa, pa;
    logic [1:0] brs_chunk, beat, response;
    logic [63:0] data_in, data_out, brs_d;
    logic [35:5] bwb_pa, bsn_pa, snoop_pa;
    logic [255:0] bwb_d, bsr_d;
    logic bsn_v, bsn_inv, bsn_ready, bsr_v, bsr_hit, bsr_hitm;
    logic req, own, write_line, grant, rsp, shared_line;
    logic snoop, invalidate, snoop_ready, snoop_done, hit, hitm, data_v, intervention, data_ready;
    p6_bus #(.IOQ(IOQ)) dut (.*);

    task automatic tick;
        #2; clk = 1; #2; clk = 0; #2;
    endtask
    task automatic enqueue(input logic [2:0] tag);
        brq_v = 1; brq_id = tag; brq_pa = 33'h123 + 33'(tag); brq_own = tag[0];
        #1; if (!brq_ready) $fatal(1, "blocked request %d", tag);
        tick(); brq_v = 0;
    endtask
    task automatic issue(input logic [2:0] tag);
        if (!req) tick();
        repeat (2) begin
            if (!req || id != tag || write_line || pa != 33'h123 + 33'(tag) || own != tag[0])
                $fatal(1, "address changed under backpressure %d", tag);
            tick();
        end
        grant = 1; tick(); grant = 0;
    endtask
    task automatic reply(input logic [2:0] tag, input logic [1:0] status);
        rid = tag; rsp = 1; response = status; shared_line = !tag[0];
        for (int i = 0; i < (status == 0 ? 4 : 1); i++) begin
            data_in = 64'h12340000 + 64'(i); #1;
            if (bus_error != (status == 3)) $fatal(1, "wrong hard error indication");
            if (bus_error && (bus_error_pa != 33'h123 + 33'(tag) ||
                bus_error_type != (tag == 4 ? 2 : tag[0] ? 4 : 0))) $fatal(1, "wrong bus error record");
            if (brs_v != (status == 0)) $fatal(1, "wrong data phase");
            if (brs_v && (brs_id != tag || brs_chunk != ((2'd3 + tag[1:0]) ^ i[1:0]) ||
                brs_d != data_in || brs_shared != shared_line)) $fatal(1, "bad data %d", tag);
            tick();
        end
        rsp = 0;
    endtask
    task automatic drain(input logic inv, input logic [255:0] expected);
        for (int i = 0; i < 4; i++) begin
            tick();
            if (!data_v || intervention != inv || beat != i[1:0] || data_out != expected[i*64 +: 64])
                $fatal(1, "wrong beat %d", i);
            data_ready = 1; tick(); data_ready = 0;
        end
        if (data_v) $fatal(1, "extra beat");
    endtask
    initial begin
        brq_v = 0; bwb_v = 0; rsp = 0; grant = 0; snoop = 0; bsr_v = 0;
        data_ready = 0; bsn_ready = 0; tick(); rst_n = 1;
        for (int i = 0; i < IOQ; i++) begin enqueue(i[2:0]); issue(i[2:0]); end
        brq_id = 4; #1; if (brq_ready) $fatal(1, "queue overflow");
        reply(0, 1); issue(0); reply(0, 2);
        enqueue(4); issue(4);
        // Deferred data returns with all credits in use.
        reply(0, 0);
        reply(4, 0);
        for (int i = IOQ-1; i > 0; i--) reply(i[2:0], 0);

        // A deferred failure cannot exceed IOQ even with all credits
        // occupied. Return a credit and check the retained read address.
        enqueue(1); issue(1); reply(1, 2);
        for (int i = 0; i < IOQ; i++) begin
            enqueue(i == 0 ? 0 : 3'(i+1)); issue(i == 0 ? 0 : 3'(i+1));
        end
        reply(1, 3);
        rid = 1; rsp = 1; response = 0; #1;
        if (brs_v) $fatal(1, "accepted stale data before reissue");
        rsp = 0;
        repeat (4) begin tick(); if (req || brq_ready || bwb_ready) $fatal(1, "credit overrun"); end
        reply(0, 0); tick();  // deferred retry reacquires the returned credit
        issue(1); reply(1, 0);
        for (int i = 1; i < IOQ; i++) reply(3'(i+1), 0);
        enqueue(4); issue(4); reply(4, 3); issue(4); reply(4, 0);
        enqueue(0); issue(0); reply(0, 3); issue(0); reply(0, 0);
        // Two data tags can keep each other queued by alternating
        // retries. The waiting instruction fetch must get the next turn.
        if (IOQ == 4) begin
            enqueue(0); enqueue(1); enqueue(4);
            issue(0); reply(0, 1);
            issue(1); reply(1, 1);
            if (!req || id != 4) $fatal(1, "fetch bypassed by retry %d", id);
            issue(4); reply(4, 0);
            issue(0); reply(0, 0);
            issue(1); reply(1, 0);
        end
        // Tag 1 reclaimed the last deferred credit above. With the
        // queue full, errors on 0 and 4 must therefore serve 4 first.
        enqueue(0); issue(0); reply(0, 2);
        enqueue(4); issue(4); reply(4, 2);
        enqueue(2); issue(2);
        if (IOQ == 4) begin
            enqueue(1); issue(1); enqueue(3); issue(3);
            bwb_pa = 31'h1234; bwb_d = {64'd14,64'd13,64'd12,64'd11};
            bwb_v = 1; #1; if (!bwb_ready) $fatal;
            tick(); bwb_v = 0; tick();
            if (!req || !write_line) $fatal;
            grant = 1; tick(); grant = 0;
        end
        reply(0, 3); reply(4, 3);
        reply(2, 0); tick(); tick();
        if (!req || id != 4) $fatal(1, "credit bypassed fetch %d", id);
        issue(4); reply(4, 0); tick();
        issue(0); reply(0, 0);
        if (IOQ == 4) begin
            drain(0, bwb_d);
            reply(1, 0); reply(3, 0);
        end
        // Return a deferred fill on each possible stalled writeback beat.
        // A competing read targets word three of the victim. Even with
        // spare credits, both the read and the snoop must wait.
        for (int stall_at = 0; stall_at < 4; stall_at++) begin
            enqueue(4); issue(4); reply(4, 2);
            bwb_pa = 31'h48; bwb_d = {64'd4,64'd3,64'd2,64'd1};
            bwb_v = 1; #1; if (!bwb_ready) $fatal;
            tick(); bwb_v = 0; tick();
            if (!req || !write_line || pa != {bwb_pa, 2'b00}) $fatal;
            snoop = 1; snoop_pa = bwb_pa; invalidate = 1; bsn_ready = 1;
            grant = 1; tick(); grant = 0;
            if (snoop_ready || bsn_v) $fatal;
            brq_id = 0; brq_pa = {bwb_pa, 2'b11}; brq_own = 0; brq_v = 1;
            for (int i = 0; i < 4; i++) begin
                if (i == stall_at) reply(4, 0);
                data_ready = 1; #1;
                if (brq_ready || snoop_ready || bsn_v || !data_v || beat != i[1:0] ||
                    data_out != bwb_d[i*64 +: 64] || intervention || wb_idle)
                    $fatal(1, "victim released before beat %d", i);
                tick(); data_ready = 0;
            end
            if (!wb_idle || !brq_ready || data_v) $fatal(1, "victim held after writeback");
            if (!snoop_ready || !bsn_v || !bsn_inv || bsn_pa != snoop_pa) $fatal;
            tick(); snoop = 0; brq_v = 0; tick();
            bsr_d = {64'd9,64'd8,64'd7,64'd6}; bsr_v = 1; bsr_hit = 1; bsr_hitm = 1;
            #1; if (!snoop_done || !hit || !hitm) $fatal;
            tick(); bsr_v = 0;
            drain(1, bsr_d);
            issue(0); reply(0, 0);
        end
        $display("PASS: bus IOQ=%0d retry, defer, hard errors, reordered data, writeback and HITM", IOQ);
        $finish;
    end
endmodule
