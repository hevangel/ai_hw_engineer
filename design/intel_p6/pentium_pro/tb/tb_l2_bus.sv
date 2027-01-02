module tb_l2_bus;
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
    logic ready, cache_done, l2_flush = 0, cache_wb = 0;
    logic rq_v = 0, rq_ready, rq_own = 0, rs_v, rs_shared;
    logic [1:0] rq_id, rs_id, rs_chunk, irs_chunk;
    logic [35:3] rq_pa, irq_pa;
    logic [63:0] rs_d, irs_d;
    logic irq_v = 0, irq_ready, irs_v, iinv_v;
    logic ev_v = 0, ev_ready, sn_v, sn_inv, sn_hit = 0, sn_hitm = 0;
    logic [35:5] ev_pa = 0, sn_pa, iinv_pa;
    logic [255:0] ev_d = 0, sn_d = 0;

    p6_l2 #(.SETS(4)) cache (.advance(1'b1), .*);
    p6_bus #(.IOQ(4)) bus (.*);

    task automatic tick;
        #2; clk = 1; #2; clk = 0; #2;
    endtask
    // Three cold lines. Start each transfer at a different critical word.
    function automatic logic [35:3] addr(input logic [2:0] tag);
        case (tag)
            0: return 33'h123;
            1: return 33'h125;
            default: return 33'h12a;
        endcase
    endfunction

    task automatic lookup(input logic [2:0] tag);
        rq_id = tag[1:0]; rq_pa = addr(tag); irq_pa = addr(tag);
        irq_v = tag == 4; rq_v = !irq_v;
        #1;
        while (!(irq_ready || rq_ready)) tick();
        tick(); irq_v = 0; rq_v = 0;
    endtask

    task automatic accept(input logic [2:0] tag);
        while (!req) tick();
        repeat (3) begin
            if (!req || id != tag || pa != addr(tag) || own || write_line)
                $fatal(1, "expected tag %d, got %d", tag, id);
            tick();
        end
        grant = 1; tick(); grant = 0;
    endtask

    task automatic reject(input logic [2:0] tag, input logic [1:0] status);
        rsp = 1; rid = tag; response = status; #1;
        if (irs_v || rs_v || bus_error) $fatal(1, "spurious reply");
        tick(); rsp = 0;
    endtask

    task automatic line(input logic [2:0] tag, input bit cached);
        logic [1:0] index;
        if (cached) begin
            lookup(tag);
            while (!irs_v && !rs_v) begin
                if (brq_v || req) $fatal(1, "refetched cached tag %d", tag);
                tick();
            end
        end
        for (int i = 0; i < 4; i++) begin
            index = 2'(addr(tag)) ^ i[1:0];
            rid = tag; response = 0; rsp = !cached;
            data_in = cached ? '1 : {59'd0, tag, index};
            #1;
            if (tag == 4) begin
                if (rs_v || !irs_v || irs_chunk != index || irs_d != {59'd0, tag, index})
                    $fatal(1, "instruction word %d cached=%d", index, cached);
            end else if (irs_v || !rs_v || rs_id != tag[1:0] ||
                         rs_chunk != index || rs_d != {59'd0, tag, index})
                $fatal(1, "data tag %d word %d cached=%d", tag, index, cached);
            tick();
        end
        rsp = 0; #1;
        if (irs_v || rs_v) $fatal(1, "duplicate word");
    endtask

    initial begin
        #5000; $fatal(1, "L2/bus timeout");
    end
    initial begin
        snoop = 0; invalidate = 0; snoop_pa = 0; grant = 0; rsp = 0;
        data_ready = 0; shared_line = 0; response = 0; rid = 0; data_in = 0;
        tick(); rst_n = 1;
        while (!ready) tick();
        // Hold the first address until L2 has passed all three misses.
        lookup(0); lookup(1); lookup(4);
        while (!(brq_v && brq_ready && brq_id == 4)) tick();
        tick();
        accept(0); reject(0, 1);
        accept(1); reject(1, 1);
        accept(4); reject(4, 2);
        // Keep both data tags competing while the fetch is deferred.
        repeat (3) begin
            accept(0); reject(0, 1);
            accept(1); reject(1, 1);
        end
        accept(0); accept(1);
        line(1, 0); line(4, 0); line(0, 0);
        line(4, 1); line(0, 1); line(1, 1);
        $display("PASS: L2/bus eight retries, deferred fetch, reordered fills and cached hits");
        $finish;
    end
endmodule
