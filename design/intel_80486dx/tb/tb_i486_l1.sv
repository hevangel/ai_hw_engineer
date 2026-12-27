module tb_i486_l1;
    logic clk = 0, rst_n = 0, cache_disable = 0, no_write_through = 0;
    logic flush_l1 = 0, snoop_valid = 0;
    logic [31:4] snoop_addr = 0;
    logic req_valid = 0, req_data = 0, req_write = 0;
    logic [31:2] req_addr = 0;
    logic [3:0] req_be = '1;
    logic [31:0] req_wdata = 0;
    logic req_lock = 0, mem_locked;
    logic rsp_ready, rsp_data_port;
    logic [31:0] rsp_rdata;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last, mem_write;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic mem_ready = 1, mem_cacheable = 1;

    intel_80486dx_l1 dut (.*);

    function automatic logic [31:0] memory_word(input logic [31:2] address);
        return {address, 2'b0} ^ 32'h5a5a_5a5a;
    endfunction
    assign mem_rdata = memory_word(mem_addr);

    task automatic cycle;
        #1 clk = 1;
        #1 clk = 0;
        #1;
    endtask

    task automatic access_word(input logic [31:0] addr, input int expected_cycles,
                               input logic [31:0] value,
                               input bit write_cycle = 0, input bit invalidate_fill = 0,
                               input bit deny_last_ken = 0);
        int beats;
        logic [1:0] offset;
        beats = 0;
        req_addr = addr[31:2];
        req_write = write_cycle;
        req_wdata = value;
        req_data = write_cycle;
        req_valid = 1;
        #1;
        // In the IDLE state the first active rising edge selects the request.
        for (int ticks = 0; ticks < 14 && !rsp_ready; ticks++) begin
            if (mem_valid) begin
                offset = addr[3:2] ^ 2'(beats);
                assert (mem_addr == {addr[31:4], offset} && mem_write == write_cycle &&
                        mem_be == 4'hf && (!write_cycle || mem_wdata == value))
                    else $fatal(1, "unstable or wrong cache/bus beat");
                assert (mem_fill_first == (!write_cycle && !cache_disable && !req_lock && beats == 0) &&
                        mem_fill_follow == (beats > 0) && mem_fill_last == (beats == 3))
                    else $fatal(1, "wrong fill markers");
                assert (mem_locked == req_lock) else $fatal(1, "wrong lock marker");
                if (invalidate_fill && beats == 1) begin
                    snoop_valid = 1;
                    snoop_addr = addr[31:4];
                end
                if (deny_last_ken && beats == 3) mem_cacheable = 0;
                beats++;
            end
            cycle();
            snoop_valid = 0;
            mem_cacheable = 1;
            // A competing request can appear while an earlier miss owns the bus.
            if (!write_cycle) req_data = 1;
        end
        assert (rsp_ready && rsp_data_port == write_cycle && beats == expected_cycles &&
                (write_cycle || rsp_rdata == value))
            else $fatal(1, "wrong response for %08x after %0d beats, data=%08x", addr, beats, rsp_rdata);
        cycle();
        req_valid = 0;
    endtask

    initial begin
        cycle();
        rst_n = 1;
        access_word('h0000, 4, memory_word(30'h0));
        access_word('h0800, 4, memory_word(30'h200));
        access_word('h1000, 4, memory_word(30'h400));
        access_word('h1800, 4, memory_word(30'h600));
        access_word('h0000, 0, memory_word(30'h0));
        access_word('h2000, 4, memory_word(30'h800));
        access_word('h1800, 0, memory_word(30'h600));
        access_word('h1000, 4, memory_word(30'h400));

        cache_disable = 1;
        access_word('h1800, 0, memory_word(30'h600));
        access_word('h3000, 1, memory_word(30'hc00));
        access_word('h3000, 1, memory_word(30'hc00));
        no_write_through = 1;
        access_word('h1800, 0, 32'h1234_5678, 1);
        snoop_addr = 28'h180;
        snoop_valid = 1;
        cycle();
        snoop_valid = 0;
        access_word('h1800, 0, 32'h1234_5678);
        no_write_through = 0;
        snoop_valid = 1;
        cycle();
        snoop_valid = 0;
        access_word('h1800, 1, memory_word(30'h600));

        cache_disable = 0;
        access_word('h3104, 4, memory_word(30'hc41), 0, 1);
        access_word('h3104, 4, memory_word(30'hc41), 0, 0, 1);
        access_word('h3104, 4, memory_word(30'hc41));
        access_word('h3104, 0, memory_word(30'hc41));
        flush_l1 = 1;
        cycle();
        flush_l1 = 0;
        access_word('h3104, 4, memory_word(30'hc41));
        // A locked read ignores a hit and never fills. Unlocked reads still hit.
        req_lock = 1;
        access_word('h3104, 1, memory_word(30'hc41));
        access_word('h5104, 1, memory_word(30'h1441));
        access_word('h3104, 1, 32'h0bad_cafe, 1);
        req_lock = 0;
        access_word('h3104, 0, 32'h0bad_cafe);
        access_word('h5104, 4, memory_word(30'h1441));
        $display("PASS: L1 tree replacement, CD/NW, snoops, final-beat KEN, flush and locked accesses");
        $finish;
    end
endmodule
