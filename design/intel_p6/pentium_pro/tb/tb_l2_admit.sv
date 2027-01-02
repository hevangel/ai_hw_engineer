// Saturate both sides of L2 while an instruction miss is pending.
module tb_l2_admit;
    localparam int SETS = 4;
    logic clk = 0, rst_n = 0;
    logic ready, rq_v = 0, rq_own = 0, rq_ready, rs_v, rs_shared, ev_v = 0, ev_ready, sn_v, sn_inv, sn_hit, sn_hitm, irq_v = 0, irq_ready, irs_v, iinv_v;
    logic [1:0] rq_id = 0, rs_id, rs_chunk, irs_chunk; logic [35:3] rq_pa = 0, irq_pa = 0; logic [63:0] rs_d, irs_d;
    logic [35:5] ev_pa = 0, sn_pa, iinv_pa; logic [255:0] ev_d = 0, sn_d;
    logic brq_v, brq_own, brq_ready = 0, brs_v = 0, brs_shared = 0, bwb_v, bwb_ready = 0, bsn_v = 0, bsn_inv = 0, bsn_ready, bsr_v, bsr_hit, bsr_hitm;
    logic [2:0] brq_id, brs_id = 0; logic [1:0] brs_chunk = 0; logic [35:3] brq_pa; logic [63:0] brs_d = 0;
    logic [35:5] bwb_pa, bsn_pa = 0; logic [255:0] bwb_d, bsr_d;
    logic wb_idle = 1, cache_done, l2_flush = 0, cache_wb = 0;
    p6_l2 #(.SETS(SETS)) dut (.advance(1'b1), .*);

    task automatic tick;
        #2; clk = 1; #2; clk = 0; #2;
    endtask
    task automatic next_lookup(input bit code);
        #1;
        while (!irq_ready && !rq_ready) tick();
        if (irq_ready != code || rq_ready == code)
            $fatal(1, "lookup bypassed, expected code=%d", code);
        tick();
    endtask
    task automatic next_miss(input logic [2:0] tag, input logic [35:3] addr);
        #1;
        if (!brq_v || brq_id != tag || brq_pa != addr || brq_own)
            $fatal(1, "expected miss %d got %d", tag, brq_id);
        tick();
    endtask

    initial begin
        #2000; $fatal(1, "L2 admission timeout");
    end
    initial begin
        sn_hit = 0; sn_hitm = 0; sn_d = 0;
        tick(); rst_n = 1;
        while (!ready) tick();
        // Keep a second data miss ready. The first may pass the
        // instruction once. Delay the bus until all misses are queued.
        irq_pa = 33'h12a; irq_v = 1;
        rq_id = 0; rq_pa = 33'h123; rq_v = 1;
        next_lookup(0);
        rq_id = 1; rq_pa = 33'h125;
        // An unrelated snoop keeps priority without consuming the turn.
        bsn_pa = 31'h312; bsn_v = 1; #1;
        while (!bsn_ready) begin
            if (irq_ready || rq_ready) $fatal(1, "lookup passed snoop");
            tick();
        end
        tick(); bsn_v = 0;
        next_lookup(1); irq_v = 0;
        next_lookup(0); rq_v = 0;
        repeat (8) tick();
        repeat (3) next_miss(0, 33'h123);
        brq_ready = 1;
        next_miss(0, 33'h123);
        brq_ready = 0;
        repeat (5) next_miss(4, 33'h12a);
        brq_ready = 1;
        next_miss(4, 33'h12a);
        next_miss(1, 33'h125);
        if (brq_v) $fatal(1, "duplicate miss");
        // If the waiting fetch wins over a dirty eviction of the same
        // line, the L1 snoop must supply the new code before installation.
        rst_n = 0; brq_ready = 0; tick(); rst_n = 1;
        while (!ready) tick();
        irq_v = 1; rq_v = 1; rq_id = 0; rq_pa = 33'h123;
        next_lookup(0); rq_v = 0;
        ev_pa = irq_pa[35:5]; ev_v = 1; ev_d = {64'd13,64'd12,64'd11,64'd10};
        next_lookup(1); irq_v = 0;
        if (!sn_v || sn_inv || sn_pa != ev_pa || ev_ready) $fatal(1, "missing L1 probe");
        sn_hit = 1; sn_hitm = 1; sn_d = ev_d;
        tick(); sn_hit = 0; sn_hitm = 0; sn_d = 0; ev_v = 0;
        next_miss(0, 33'h123); brq_ready = 1;
        next_miss(0, 33'h123);
        while (!irs_v) begin
            if (brq_v) $fatal(1, "refetch of modified code");
            tick();
        end
        for (int i = 0; i < 4; i++) begin
            if (!irs_v || irs_chunk != (2'd2 ^ i[1:0]) ||
                irs_d != ev_d[64*irs_chunk +: 64] || brq_v)
                $fatal(1, "stale instruction chunk %d", i);
            tick();
        end
        $display("PASS: L2 fetch admission, snoop priority and dirty eviction data");
        $finish;
    end
endmodule
