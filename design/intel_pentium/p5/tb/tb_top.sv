module tb_top;
    logic clk = 0;
    logic rst_n, req_valid, req_ready, req_cacheable, ads_n, cache_n;
    logic brdy_n, ken_n, done, line_valid;
    logic [31:3] req_addr, addr;
    logic [7:0] be_n;
    logic [63:0] data_in;
    logic [255:0] line_data;
    p5_code_read dut (.*);

    // Intel 241428-003, table 6-12, byte offsets divided by eight.
    localparam int ORDER [4][4] = '{
        '{0,1,2,3}, '{1,0,3,2}, '{2,3,0,1}, '{3,2,1,0}
    };

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    task automatic launch(input logic [31:3] address, input bit eligible);
        if (!req_ready) $fatal(1, "not ready");
        req_valid = 1;
        req_addr = address;
        req_cacheable = eligible;
        brdy_n = 0;
        ken_n = 1;
        data_in = '1;
        tick();
        if (ads_n || req_ready || done || addr != address ||
            be_n != 0 || cache_n != !eligible) $fatal(1, "bad T1");
        req_valid = 0;
        req_addr = ~address;
        req_cacheable = !eligible;
        tick(); // BRDY# asserted during T1 must be ignored.
        if (!ads_n || done || req_ready) $fatal(1, "bad T2 entry");
    endtask

    task automatic read_test(input int start, input bit eligible,
                             input bit enable_fill, input bit waits);
        logic [31:3] address;
        logic [255:0] expected;
        int count, slot;
        address = {27'h7ffffff, start[1:0]};
        count = eligible && enable_fill ? 4 : 1;
        expected = '0;
        launch(address, eligible);
        for (int i = 0; i < count; i++) begin
            if (waits) begin
                repeat (i+1) begin
                    brdy_n = 1;
                    ken_n = enable_fill;
                    data_in = '1;
                    tick();
                    if (done || line_valid || req_ready || !ads_n)
                        $fatal(1, "advanced during wait");
                end
            end
            slot = ORDER[start][i];
            data_in = {32'habcd1234, start[7:0], 6'b0, waits, eligible, i[15:0]};
            expected[slot*64 +: 64] = data_in;
            brdy_n = 0;
            ken_n = i == 0 ? !enable_fill : enable_fill;
            tick();
            if (addr != address || !ads_n || cache_n != !eligible ||
                done != (i == count-1) || req_ready != done ||
                line_valid != (i == 3)) $fatal(1, "bad control start=%0d beat=%0d", start, i);
        end
        if (count == 4 && line_data != expected) $fatal(1, "bad fill start=%0d", start);
        if (line_data[start*64 +: 64] != expected[start*64 +: 64])
            $fatal(1, "bad first quadword");
    endtask

    initial begin
        req_valid = 0;
        rst_n = 0;
        tick();
        rst_n = 1;
        for (int s = 0; s < 4; s++)
            for (int mode = 0; mode < 8; mode++)
                read_test(s, mode[0], mode[1], mode[2]);

        launch(29'h1234567, 1);
        ken_n = 0;
        tick();
        tick();
        rst_n = 0;
        tick();
        if (!req_ready || done || line_valid) $fatal(1, "partial fill survived reset");
        rst_n = 1;
        read_test(2, 0, 1, 0); // FFFFFFF0h, cache-disabled reset address
        tick();
        if (done || line_valid) $fatal(1, "completion stuck");
        $display("PASS 32 read combinations, partial fill abort and uncached retry");
        $finish;
    end
endmodule
