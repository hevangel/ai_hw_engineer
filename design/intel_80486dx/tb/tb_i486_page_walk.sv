module tb_i486_page_walk;
    logic clk = 0, rst_n = 0;
    logic paging = 1, write_protect = 1, invalidate = 0;
    logic [31:12] directory = 20'h1;
    logic req_valid, req_data, req_write, req_user = 0, req_probe = 0, rsp_ready, rsp_data, rsp_fault, rsp_fault_present;
    logic [31:2] req_addr, physical_addr;
    logic [3:0] req_be = 4'b1111, physical_be;
    logic [31:0] req_wdata, rsp_rdata, physical_rdata, physical_wdata;
    logic req_lock = 0, physical_lock, walk_lock, change_entry = 0, changed;
    logic physical_valid, physical_data, physical_write, physical_ready, physical_owner;
    logic [31:0] memory [8192];
    int transfers;

    intel_80486dx_page_walk dut (.*);

    assign physical_ready = physical_valid;
    assign physical_owner = physical_data;
    assign physical_rdata = memory[physical_addr[14:2]];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            transfers <= 0;
            changed <= 0;
        end else if (physical_valid) begin
            assert (physical_addr[31:15] == 0) else $fatal(1, "unexpected physical address");
            transfers <= transfers + 1;
            assert (physical_lock == (walk_lock || req_lock) && (!physical_write || physical_addr[31:2] >= 'hc00 || walk_lock))
                else $fatal(1, "page table entry written without a lock");
            // Another master moves the page after the first read of its entry.
            if (change_entry && !changed && !walk_lock && physical_addr == 'h804) begin
                memory['h804] <= 32'h0000_4e03;
                changed <= 1;
            end
            if (physical_write)
                for (int i = 0; i < 4; i++)
                    if (physical_be[i]) memory[physical_addr[14:2]][i*8 +: 8] <= physical_wdata[i*8 +: 8];
        end
    end

    task automatic step;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic access_page(input logic [31:0] address, input bit data_port,
                               input bit write_request, input bit fault, input logic [31:0] value);
        req_valid = 1;
        req_addr = address[31:2];
        assert (address[1:0] == 0);
        req_data = data_port;
        req_write = write_request;
        req_wdata = value;
        step();
        for (int i = 0; i < 16 && !rsp_ready; i++) step();
        assert (rsp_ready && rsp_fault == fault && rsp_data == data_port &&
                rsp_fault_present == (fault && address != 32'h0040_6000))
            else $fatal(1, "wrong translation response at %h", address);
        if (!write_request && !fault)
            assert (rsp_rdata == value) else $fatal(1, "wrong physical data at %h", address);
        step();
        req_valid = 0;
    endtask

    initial begin
        memory['h401] = 32'h0000_2003; // PDE for 0040_0000.
        memory['h804] = 32'h0000_3003; // PTE for 0040_4000.
        memory['h805] = 32'h0000_4001; // Read-only PTE for 0040_5000.
        memory['hc00] = 32'h1122_3344;
        memory['h1000] = 32'h5566_7788;
        step();
        rst_n = 1;

        access_page(32'h0040_4000, 0, 0, 0, 32'h1122_3344);
        assert (memory['h401] == 32'h2023 && memory['h804] == 32'h3023 && transfers == 7)
            else $fatal(1, "instruction translation did not set PDE/PTE accessed bits");
        access_page(32'h0040_4000, 1, 0, 0, 32'h1122_3344);
        assert (transfers == 8) else $fatal(1, "translation did not hit for the same page");
        req_probe = 1;
        access_page(32'h0040_4000, 1, 1, 0, 32'hdead_beef);
        assert (transfers == 8 && memory['h804] == 32'h3023 && memory['hc00] == 32'h1122_3344)
            else $fatal(1, "write prevalidation accessed or dirtied the physical destination");
        access_page(32'h0040_5000, 1, 1, 1, 0);
        req_probe = 0;
        access_page(32'h0040_4000, 1, 1, 0, 32'h99aa_bbcc);
        assert (memory['hc00] == 32'h99aa_bbcc && memory['h804] == 32'h3063)
            else $fatal(1, "write translation did not set dirty and update physical RAM");

        access_page(32'h0040_5000, 1, 1, 1, 32'h1234_5678);
        assert (memory['h1000] == 32'h5566_7788 && memory['h805] == 32'h4001)
            else $fatal(1, "write-protect fault changed memory");
        write_protect = 0;
        access_page(32'h0040_5000, 1, 1, 0, 32'hfedc_ba98);
        assert (memory['h1000] == 32'hfedc_ba98 && memory['h805] == 32'h4061)
            else $fatal(1, "supervisor store bypass failed with WP clear");
        access_page(32'h0040_6000, 0, 0, 1, 0);

        memory['h805] = 32'h0000_3003;
        invalidate = 1;
        step();
        invalidate = 0;
        access_page(32'h0040_5000, 1, 0, 0, 32'h99aa_bbcc);
        // A cached supervisor translation cannot satisfy a user request.
        req_user = 1;
        access_page(32'h0040_5000, 0, 0, 1, 0);
        memory['h401] |= 4;
        memory['h805] = 32'h0000_3005;
        invalidate = 1;
        step();
        invalidate = 0;
        access_page(32'h0040_5000, 0, 0, 0, 32'h99aa_bbcc);
        access_page(32'h0040_5000, 1, 1, 1, 0);
        assert (memory['hc00] == 32'h99aa_bbcc && memory['h805] == 32'h3025)
            else $fatal(1, "user write bypassed a read-only page with WP clear");
        // The entry changes between the two reads: use the new one, and keep its AVL bits.
        req_user = 0;
        memory['h804] = 32'h0000_3003;
        invalidate = 1;
        step();
        invalidate = 0;
        change_entry = 1;
        access_page(32'h0040_4000, 1, 1, 0, 32'h0c0a_0b0e);
        assert (changed && memory['h804] == 32'h4e63 && memory['h1000] == 32'h0c0a_0b0e && memory['hc00] == 32'h99aa_bbcc)
            else $fatal(1, "a changed page table entry was overwritten or ignored");
        $display("PASS: i486 page walk, nonidentity fetch, A/D updates, WP, missing page, invalidation and locked updates");
        $finish;
    end
endmodule
