module tb_top;
    logic clk = 0;
    logic rst_n = 0;
    logic [31:2] addr = '0;
    logic hit;
    logic [1:0] hit_way;
    logic [3:0] valid_ways;
    logic [31:0] read_data;
    logic flush = 0;
    logic invalidate = 0;
    logic fill = 0;
    logic [1:0] fill_way = '0;
    logic [127:0] fill_data = '0;
    logic store = 0;
    logic [3:0] store_be = '0;
    logic [31:0] store_data = '0;
    int checks = 0;

    i486_reference_cache dut (.*);

    task automatic tick;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic expect_word(input logic [31:2] word_addr, input logic want_hit,
                               input logic [31:0] want_data);
        addr = word_addr;
        #1;
        assert (hit === want_hit && read_data === want_data)
            else $fatal(1, "address %08x hit=%b data=%08x expected hit=%b data=%08x",
                        {addr, 2'b00}, hit, read_data, want_hit, want_data);
        if (want_hit)
            assert (valid_ways[hit_way]) else $fatal(1, "hit way must be valid");
        checks++;
    endtask

    function automatic logic [31:0] pattern(input int way, input int set, input int word);
        return 32'('h1234_0000 + 1024 * way + 4 * set + word);
    endfunction

    function automatic logic [31:2] word_address(input int tag, input int set, input int word);
        return 30'(tag * 512 + set * 4 + word);
    endfunction

    task automatic fill_line(input logic [31:2] word_addr, input logic [1:0] way,
                             input logic [127:0] data);
        addr = word_addr;
        fill_data = data;
        fill_way = way;
        fill = 1;
        tick();
        fill = 0;
    endtask

    initial begin
        tick();
        rst_n = 1;
        for (int set = 0; set < 128; set++) begin
            for (int way = 0; way < 4; way++) begin
                expect_word(word_address(way, set, 0), 0, 0);
                fill_line(word_address(way, set, 2), 2'(way),
                          {pattern(way, set, 3), pattern(way, set, 2),
                           pattern(way, set, 1), pattern(way, set, 0)});
            end
        end
        for (int set = 0; set < 128; set++)
            for (int way = 0; way < 4; way++)
                for (int word = 0; word < 4; word++)
                    expect_word(word_address(way, set, word), 1, pattern(way, set, word));

        // Refresh a resident line even when a different victim was requested.
        fill_line(word_address(0, 0, 0), 2'd1, {4{32'h1020_3040}});
        expect_word(word_address(0, 0, 3), 1, 32'h1020_3040);
        expect_word(word_address(1, 0, 3), 1, pattern(1, 0, 3));

        // Use the highest physical tag to check tag width and same-set eviction.
        fill_line(word_address('h1fffff, 0, 0), 2'd1, {4{32'h1020_3040}});
        expect_word(word_address(1, 0, 0), 0, 0);
        expect_word(word_address(1, 1, 0), 1, pattern(1, 1, 0));
        expect_word(word_address('h1fffff, 0, 0), 1, 32'h1020_3040);

        for (int mask = 0; mask < 16; mask++) begin
            logic [31:0] expected;
            fill_line(word_address(0, 0, 0), 2'd0, {4{32'h1020_3040}});
            addr = word_address(0, 0, 2);
            store = 1;
            store_be = 4'(mask);
            store_data = 32'ha1b2_c3d4;
            tick();
            store = 0;

            expected = 32'h1020_3040;
            for (int lane = 0; lane < 4; lane++)
                if ((mask & (1 << lane)) != 0)
                    expected[8 * lane +: 8] = store_data[8 * lane +: 8];
            expect_word(word_address(0, 0, 2), 1, expected);
            expect_word(word_address(0, 0, 1), 1, 32'h1020_3040);
        end

        addr = word_address(8, 0, 0);
        store = 1;
        tick();
        store = 0;
        expect_word(word_address(8, 0, 0), 0, 0);

        // Invalidate wins over fill and store and matches at any word offset.
        addr = word_address(0, 0, 3);
        fill = 1;
        store = 1;
        invalidate = 1;
        tick();
        fill = 0;
        store = 0;
        invalidate = 0;
        expect_word(word_address(0, 0, 0), 0, 0);
        expect_word(word_address(2, 0, 0), 1, pattern(2, 0, 0));

        // Flush wins over fill. Recheck the entire previously populated array.
        flush = 1;
        fill = 1;
        tick();
        flush = 0;
        fill = 0;
        for (int set = 0; set < 128; set++)
            for (int tag = 0; tag < 4; tag++)
                expect_word(word_address(tag, set, 1), 0, 0);
        expect_word(word_address('h1fffff, 0, 0), 0, 0);

        fill_line(word_address(2, 127, 0), 2'd2, '1);
        expect_word(word_address(2, 127, 0), 1, '1);
        rst_n = 0;
        tick();
        rst_n = 1;
        expect_word(word_address(2, 127, 0), 0, 0);

        $display("PASS: %0d cache lookups checked", checks);
        $finish;
    end
endmodule
