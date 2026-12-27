// Random traffic on the write-back cache against a flat reference memory:
// reads and writes, locked pairs, snoops, device writes, WBINVD, changes of write
// mode, and a second master that owns the bus while a request waits.
`timescale 1ns/1ps
module tb_cyrix_cx5x86_l1;
    localparam int WORDS = 4096;             // 16 KB of memory on a 256 B cache
    localparam int SET_BITS = 2;
    logic clk = 0, rst_n = 0;
    always #5 clk = !clk;

    logic cache_disable = 0, write_back = 1, write_through_1 = 0, flush = 0, flush_writeback = 0, flush_busy;
    logic snoop_valid = 0, snoop_invalidate = 0, snoop_done, snoop_hitm;
    logic [31:4] snoop_addr = '0;
    logic req_valid = 0, req_data = 1, req_write = 0, rsp_ready, rsp_data_port, line_valid;
    logic [31:2] req_addr = '0;
    logic [3:0] req_be = '1;
    logic [31:0] req_wdata = '0, rsp_rdata;
    logic req_lock = 0, mem_locked;
    logic [127:0] line;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last, mem_copy_back, mem_write, mem_ready;
    logic mem_cacheable;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;

    cyrix_cx5x86_l1 #(.SET_BITS(SET_BITS)) dut (.*);

    logic [31:0] ram [WORDS], truth [WORDS];
    logic slow = 0, hitm_seen = 0, taken = 0;             // taken: another master has the bus
    int locks, locked_reads, locked_writes, meetings, replaced;
    int reads, writes, snoops, hitms, flushes, devices, copy_backs, line_checks;

    function automatic int index_of(input logic [31:2] address);
        return int'(address[13:2]);
    endfunction

    assign mem_ready = mem_valid && !slow && (!taken || (mem_copy_back && hitm_seen));
    assign mem_rdata = ram[index_of(mem_addr)];
    // The top quarter of memory is not cacheable.
    assign mem_cacheable = mem_addr[13:12] != 2'b11;

    always @(posedge clk) begin
        hitm_seen <= snoop_hitm;
        slow <= $urandom_range(2) == 0;
        if (mem_ready && mem_locked && !mem_write) locked_reads++;
        if (mem_ready && mem_locked && mem_write) locked_writes++;
        if (mem_ready && mem_write) begin
            if (mem_copy_back) copy_backs++;
            for (int lane = 0; lane < 4; lane++)
                if (mem_be[lane]) ram[index_of(mem_addr)][8*lane +: 8] <= mem_wdata[8*lane +: 8];
        end
        if (line_valid) begin
            line_checks++;
            for (int w = 0; w < 4; w++)
                assert (line[32*w +: 32] == truth[index_of({req_addr[31:4], 2'(w)})])
                    else $fatal(1, "instruction line is stale at %h", {req_addr, 2'b0});
        end
    end

    // Most traffic stays in a region a few times the size of the cache.
    function automatic int hot_word();
        return $urandom_range(3) == 0 ? $urandom_range(WORDS - 1) : $urandom_range(159);
    endfunction

    task automatic access(input bit is_write);
        @(negedge clk);
        req_valid = 1;
        req_write = is_write;
        req_data = is_write || $urandom_range(1) == 0;
        req_addr = 30'(hot_word());
        req_be = is_write ? 4'($urandom_range(15, 1)) : 4'hf;
        req_wdata = $urandom;
        #1;
        while (!rsp_ready) begin
            @(negedge clk);
            #1;
        end
        if (is_write) begin
            writes++;
            for (int lane = 0; lane < 4; lane++)
                if (req_be[lane]) truth[index_of(req_addr)][8*lane +: 8] = req_wdata[8*lane +: 8];
        end else begin
            reads++;
            assert (rsp_rdata == truth[index_of(req_addr)])
                else $fatal(1, "read %h got %h, expected %h", {req_addr, 2'b0}, rsp_rdata, truth[index_of(req_addr)]);
        end
        @(negedge clk) req_valid = 0;
    endtask

    // A locked read and write of one word. Both must use the bus.
    task automatic locked_pair();
        logic [31:2] address;
        int r, w;
        address = 30'(hot_word());
        r = locked_reads;
        w = locked_writes;
        for (int pass = 0; pass < 2; pass++) begin
            @(negedge clk);
            req_valid = 1;
            req_lock = 1;
            req_data = 1;
            req_write = pass == 1;
            req_addr = address;
            req_be = 4'hf;
            req_wdata = truth[index_of(address)] + 1;
            #1;
            while (!rsp_ready) begin
                @(negedge clk);
                #1;
            end
            if (pass == 0) assert (rsp_rdata == truth[index_of(address)] && ram[index_of(address)] == rsp_rdata)
                else $fatal(1, "locked read %h got %h, expected %h", {address, 2'b0}, rsp_rdata, truth[index_of(address)]);
        end
        truth[index_of(address)] = req_wdata;
        assert (ram[index_of(address)] == req_wdata) else $fatal(1, "a locked write did not reach memory");
        assert (locked_reads == r + 1 && locked_writes == w + 1) else $fatal(1, "a locked access did not use the bus once");
        @(negedge clk);
        req_valid = 0;
        req_lock = 0;
        locks++;
    endtask

    // The other master owns the bus, snoops a line and writes it while a request waits.
    task automatic meeting();
        logic [31:4] address;
        address = 28'(hot_word() / 4);
        @(negedge clk) taken = 1;
        fork
            access($urandom_range(1) == 0);
            begin
                repeat ($urandom_range(6)) @(negedge clk);
                if (mem_valid) replaced++;
                snoop(address, 1);
                for (int w = 0; w < 4; w++) begin
                    ram[index_of({address, 2'(w)})] = $urandom;
                    truth[index_of({address, 2'(w)})] = ram[index_of({address, 2'(w)})];
                end
                taken = 0;
            end
        join
        meetings++;
    endtask

    task automatic snoop(input logic [31:4] address, input bit invalidate);
        @(negedge clk);
        snoop_valid = 1;
        snoop_addr = address;
        snoop_invalidate = invalidate;
        begin
            bit modified;
            modified = 0;
            #1;
            while (!snoop_done) begin
                modified |= snoop_hitm;
                @(negedge clk);
                #1;
            end
            if (modified || snoop_hitm) hitms++;
        end
        @(negedge clk) snoop_valid = 0;
        snoops++;
        // Memory now holds the line.
        for (int w = 0; w < 4; w++)
            assert (ram[index_of({address, 2'(w)})] == truth[index_of({address, 2'(w)})])
                else $fatal(1, "snoop left memory stale at %h", {address, 4'b0});
    endtask

    task automatic writeback_all();
        @(negedge clk);
        flush = 1;
        flush_writeback = 1;
        @(negedge clk);
        flush = 0;
        flush_writeback = 0;
        while (flush_busy) @(negedge clk);
        flushes++;
        for (int i = 0; i < WORDS; i++)
            assert (ram[i] == truth[i]) else $fatal(1, "WBINVD left word %0d stale", i);
    endtask

    initial begin
        for (int i = 0; i < WORDS; i++) begin
            ram[i] = $urandom;
            truth[i] = ram[i];
        end
        repeat (3) @(negedge clk);
        rst_n = 1;
        for (int step = 0; step < 60000; step++) begin
            case ($urandom_range(99)) inside
                [0:49]: access(0);
                [50:74]: access(1);
                [75:79]: locked_pair();
                [80:84]: meeting();
                [85:90]: snoop(28'(hot_word() / 4), $urandom_range(1) == 0);
                [91:93]: begin        // a device writes a line it has snooped
                    logic [31:4] address;
                    address = 28'(hot_word() / 4);
                    snoop(address, 1);
                    devices++;
                    for (int w = 0; w < 4; w++) begin
                        ram[index_of({address, 2'(w)})] = $urandom;
                        truth[index_of({address, 2'(w)})] = ram[index_of({address, 2'(w)})];
                    end
                end
                94: if ($urandom_range(9) == 0) writeback_all();
                95: if ($urandom_range(9) == 0) write_back = !write_back;
                96: if (cache_disable || $urandom_range(9) == 0) cache_disable = !cache_disable;
                97: if ($urandom_range(9) == 0) write_through_1 = !write_through_1;
                default: access(1);
            endcase
        end
        writeback_all();
        assert (copy_backs > 100 && hitms > 100 && line_checks > 100 && locks > 100 && replaced > 100) else $fatal(1, "coverage too low");
        $display("PASS: cache: %0d reads, %0d writes, %0d snoops (%0d HITM), %0d device writes, %0d write-backs, %0d copy-back words",
                 reads, writes, snoops, hitms, devices, flushes, copy_backs);
        $display("PASS: cache: %0d locked pairs, %0d snoops by a master that owned the bus, %0d while a transfer waited", locks, meetings, replaced);
        $finish;
    end

    initial begin
        repeat (3_000_000) @(posedge clk);
        $fatal(1, "cache test timed out");
    end
endmodule
