module tb_cache_controller;
    logic clk = 0;
    logic rst_n = 0;
    logic cache_disable = 0;
    logic no_write_through = 0;
    logic flush = 0;
    logic snoop_valid = 0;
    logic [31:4] snoop_addr = '0;
    logic req_valid = 0;
    logic req_ready;
    logic [31:2] req_addr = '0;
    logic req_memory = 1;
    logic req_locked = 0;
    logic req_pcd = 0;
    logic req_write = 0;
    logic [3:0] req_be = '1;
    logic [31:0] req_wdata = '0;
    logic rsp_valid;
    logic rsp_ready = 0;
    logic [31:0] rsp_data;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last;
    logic [31:2] mem_addr;
    logic mem_write;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata;
    logic mem_ready = 0;
    logic [31:0] mem_rdata = '0;
    logic mem_cacheable = 0;

    i486_reference_cache_controller dut (.*);

    task automatic tick;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic request(input logic [31:2] addr, input logic write = 0,
                           input logic [31:0] data = 0, input logic [3:0] lanes = '1);
        req_valid = 1;
        req_addr = addr;
        req_write = write;
        req_wdata = data;
        req_be = lanes;
        #1;
        assert (req_ready) else $fatal(1, "controller rejected request");
        tick();
        req_valid = 0;
        // The controller must hold accepted request fields independently.
        req_addr = '1;
        req_wdata = '1;
        req_be = '0;
    endtask

    task automatic transfer(input logic [31:2] addr, input logic [31:0] data,
                            input logic ken, input logic write = 0,
                            input logic [3:0] lanes = '1,
                            input logic [31:0] write_data = 0);
        for (int delay_cycle = 0; delay_cycle < 2; delay_cycle++) begin
            #1;
            assert (mem_valid && mem_addr == addr && mem_write == write && mem_be == lanes)
                else $fatal(1, "expected bus word %08x, write=%b, enables=%b; got %08x, valid=%b, write=%b, enables=%b",
                            {addr, 2'b00}, write, lanes, {mem_addr, 2'b00}, mem_valid, mem_write, mem_be);
            assert ((!mem_fill_last || mem_fill_follow) &&
                    !(mem_fill_first && mem_fill_follow) &&
                    (!mem_fill_follow || (!write && mem_be == 4'b1111)))
                else $fatal(1, "wrong cache fill markers");
            if (write)
                assert (mem_wdata == write_data) else $fatal(1, "wrong bus write data");
            if (delay_cycle == 0)
                tick();
        end
        mem_rdata = data;
        mem_cacheable = ken;
        mem_ready = 1;
        tick();
        mem_ready = 0;
    endtask

    task automatic response(input logic [31:0] expected);
        #1;
        if (!rsp_valid) begin
            assert (!mem_valid) else $fatal(1, "unexpected external transfer");
            tick();
        end
        repeat (2) begin
            #1;
            assert (rsp_valid && rsp_data == expected && !mem_valid && !req_ready)
                else $fatal(1, "expected response %08x, got %08x (valid=%b)", expected, rsp_data, rsp_valid);
            tick();
        end
        rsp_ready = 1;
        tick();
        rsp_ready = 0;
    endtask

    task automatic fill(input logic [31:2] base, input logic [31:0] data);
        request(base);
        transfer(base, data, 1);
        transfer(base + 1, data + 1, 0);
        transfer(base + 2, data + 2, 0);
        transfer(base + 3, data + 3, 1);
        response(data);
    endtask

    task automatic invalidate(input logic [31:4] line);
        snoop_addr = line;
        snoop_valid = 1;
        tick();
        snoop_valid = 0;
    endtask

    localparam logic [31:2] A = 30'h0040;
    localparam logic [31:2] B = A + 512;
    localparam logic [31:2] C = B + 512;
    localparam logic [31:2] D = C + 512;
    localparam logic [31:2] E = D + 512;

    initial begin
        tick();
        rst_n = 1;

        // Intel Table 7.7: offset four fills in the order 4, 0, C, 8.
        request(A + 1, 0, 0, 4'b0010);
        transfer(A + 1, 32'h11111111, 1, 0, 4'b0010);
        transfer(A,     32'h00000000, 0);
        transfer(A + 3, 32'h33333333, 0);
        transfer(A + 2, 32'h22222222, 1);
        response(32'h11111111);
        request(A + 3);
        response(32'h33333333);
        request(A + 2);
        response(32'h22222222);
        request(A);
        response(0);

        // Invalid ways win. With all four full, touching A makes C the PLRU victim.
        fill(B, 20);
        fill(C, 30);
        fill(D, 40);
        request(A + 1);
        response(32'h11111111);
        fill(E, 50);
        request(C);
        transfer(C, 30, 0);
        response(30);
        request(B);
        response(20);
        request(D);
        response(40);

        // An invalidate opens up the lowest invalid way.
        invalidate(B[31:4]);
        fill(C, 30);
        request(B);
        transfer(B, 20, 0);
        response(20);

        request(A + 1, 1, 32'haabbccdd, 4'b0101);
        transfer(A + 1, 0, 0, 1, 4'b0101, 32'haabbccdd);
        response(0);
        request(A + 1);
        response(32'h11bb11dd);
        request(B, 1, 99);
        transfer(B, 0, 1, 1, '1, 99);
        response(0);
        request(B);
        transfer(B, 99, 0);
        response(99);

        // CD forbids fills but allows hits. NW also ignores snoops and
        // suppresses external cycles for write hits only.
        cache_disable = 1;
        no_write_through = 1;
        request(A + 1, 1, 77);
        response(0);
        invalidate(A[31:4]);
        request(A + 1);
        response(77);
        request(B, 1, 98);
        transfer(B, 0, 1, 1, '1, 98);
        response(0);
        request(B);
        transfer(B, 98, 1);
        response(98);
        no_write_through = 0;
        cache_disable = 0;

        req_locked = 1;
        request(A + 1);
        transfer(A + 1, 10, 1);
        response(10);
        req_locked = 0;
        req_memory = 0;
        request(A + 1);
        transfer(A + 1, 11, 1);
        response(11);
        req_memory = 1;
        req_pcd = 1;
        request(B);
        transfer(B, 98, 1);
        response(98);
        req_pcd = 0;

        // A deasserted final KEN drops the allocation.
        request(B + 2);
        transfer(B + 2, 12, 1);
        transfer(B + 3, 13, 0);
        transfer(B, 10, 0);
        transfer(B + 1, 11, 0);
        response(12);
        request(B + 2);
        transfer(B + 2, 12, 0);
        response(12);

        // A same-line snoop during a fill drops allocation but keeps the first word.
        request(B + 3);
        transfer(B + 3, 13, 1);
        invalidate(B[31:4]);
        transfer(B + 2, 12, 0);
        transfer(B + 1, 11, 0);
        transfer(B, 10, 1);
        response(13);
        request(B + 3);
        transfer(B + 3, 13, 0);
        response(13);

        // So does one before the first word is complete (BS8# and BS16# split it).
        request(B + 3);
        invalidate(B[31:4]);
        transfer(B + 3, 13, 1);
        transfer(B + 2, 12, 0);
        transfer(B + 1, 11, 0);
        transfer(B, 10, 1);
        response(13);
        request(B + 3);
        transfer(B + 3, 13, 0);
        response(13);

        // An unrelated snoop delays installation by one cycle without dropping it.
        request(B);
        transfer(B, 10, 1);
        transfer(B + 1, 11, 0);
        transfer(B + 2, 12, 0);
        transfer(B + 3, 13, 1);
        invalidate(A[31:4]);
        response(10);
        request(B + 2);
        response(12);

        flush = 1;
        tick();
        flush = 0;
        request(B + 2);
        transfer(B + 2, 12, 0);
        response(12);

        $display("PASS: i486 cache controller policy and bus transfers");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "cache controller regression timed out");
    end
endmodule
