module tb_i486_task_switch;
    logic clk = 0, rst_n = 0, start = 0;
    logic [31:0] gdt_base = 'h100, old_tss_base = 'h200, old_tss_limit = 'h67;
    logic [15:0] task_selector = 'h28, gdt_limit = 'h3f;
    logic [12:0] old_task_index = 4;
    logic [31:0] old_next_ip = 'h7654, old_flags = 'h202;
    logic [255:0] old_gpr = {32'h77, 32'h66, 32'h55, 32'h44, 32'h33, 32'h22, 32'h11, 32'h00};
    logic [95:0] old_selectors = {16'h0, 16'h18, 16'h18, 16'h18, 16'h10, 16'h18};
    logic active, done, invalid, valid, write_access, ready, fault = 0, enter_task, load_cr3;
    logic [31:0] address, wdata, rdata, new_cr3, new_ip, new_flags;
    logic [2:0] size;
    logic [255:0] new_gpr;
    logic [95:0] new_selectors;
    logic [191:0] new_bases;
    logic [15:0] new_tr, new_ldtr;
    logic [31:0] new_tss_base, new_tss_limit, new_ldt_base, new_ldt_limit;
    logic new_code32, new_stack32, cr3_ready = 0;
    logic [31:0] memory [256];
    int writes, cr3_cycles, entries;

    intel_80486dx_task_switch dut (.*);

    assign ready = valid;
    assign rdata = memory[address[9:2]] >> {address[1:0], 3'b0};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            writes <= 0;
            entries <= 0;
            cr3_cycles <= 0;
        end else begin
            if (enter_task) begin
                assert (valid && write_access && size == 1 && wdata[7:0] == 8'h8b)
                    else $fatal(1, "task activated before new descriptor became busy");
                entries <= entries + 1;
            end
            if (load_cr3) begin
                cr3_cycles <= cr3_cycles + 1;
                assert (!valid && new_cr3 == 32'h0010_1000)
                    else $fatal(1, "bus used before incoming CR3 acknowledgement");
            end
            if (valid) begin
                assert (address < 1024 && (size == 1 || address[1:0] == 0))
                    else $fatal(1, "unexpected task bus request at %h", address);
                if (write_access) begin
                    writes <= writes + 1;
                    for (int lane = 0; lane < 4; lane++)
                        if (lane < size) memory[address[9:2]][8*(int'(address[1:0])+lane) +: 8] <= wdata[8*lane +: 8];
                end
            end
        end
    end

    task automatic step;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic run(input bit expect_invalid);
        start = 1;
        step();
        start = 0;
        for (int cycles = 0; cycles < 100 && !done; cycles++) begin
            cr3_ready = cr3_cycles >= 2;
            step();
        end
        assert (done && !active && invalid == expect_invalid)
            else $fatal(1, "wrong task completion, inactive=%0b done=%0b invalid=%0b", !active, done, invalid);
    endtask

    initial begin
        memory['h44] = 'hffff;
        memory['h45] = 'h00cf_9b00;
        memory['h46] = 'hffff;
        memory['h47] = 'h00cf_9300;
        memory['h48] = 'h0200_0067;
        memory['h49] = 'h0000_8b00;
        memory['h4a] = 'h0300_0067;
        memory['h4b] = 'h0000_8b00; // Reject a busy destination without stores.
        memory['h4c] = 'hffff;
        memory['h4d] = 'h00cf_fa00;
        memory['h4e] = 'hffff;
        memory['h4f] = 'h00cf_f200;
        memory['hc7] = 'h0010_1000;
        memory['hc8] = 'h3456;
        memory['hc9] = 'h4602;
        for (int i = 0; i < 8; i++) memory['hca+i] = 32'('h1000+i);
        memory['hd2] = 'h3b;
        memory['hd3] = 'h33;
        memory['hd4] = 'h3b;
        memory['hd5] = 'h3b;
        step();
        rst_n = 1;
        run(1);
        assert (writes == 0 && entries == 0) else $fatal(1, "busy destination modified outgoing state");

        memory['h4b] = 'h0000_8900;
        run(0);
        assert (writes == 20 && memory['h88] == old_next_ip && memory['h89] == old_flags &&
                memory['h49] == 'h8900 && memory['h4b] == 'h8b00 &&
                memory['h4d] == 'h00cf_fb00 && memory['h4f] == 'h00cf_f300)
            else $fatal(1, "wrong outgoing context or descriptor updates");
        for (int i = 0; i < 8; i++)
            assert (memory['h8a+i] == old_gpr[32*i +: 32] && new_gpr[32*i +: 32] == 32'('h1000+i))
                else $fatal(1, "GPR %0d not saved or restored", i);
        for (int i = 0; i < 6; i++)
            assert (memory['h92+i][15:0] == old_selectors[16*i +: 16])
                else $fatal(1, "selector %0d not saved", i);
        assert (new_ip == 'h3456 && new_flags == 'h602 && new_tr == 'h28 &&
                new_tss_base == 'h300 && new_tss_limit == 'h67 && cr3_cycles == 3 &&
                new_code32 && new_stack32 && new_selectors == 96'h0000_0000_003b_003b_0033_003b &&
                new_bases == 0 && new_ldtr == 0 && new_ldt_base == 0 && new_ldt_limit == 0)
            else $fatal(1, "wrong incoming task context");
        old_task_index = 5;
        old_tss_base = new_tss_base;
        old_tss_limit = new_tss_limit;
        old_next_ip = new_ip + 6;
        old_gpr = new_gpr;
        old_selectors = new_selectors;
        task_selector = 'h20;
        memory['h87] = 'h0010_1000;
        run(0);
        assert (writes == 38 && entries == 2 && new_tr == 'h20 && new_tss_base == 'h200 &&
                new_ip == 'h7654 && memory['hc8] == 'h345c && memory['h49] == 'h8b00 &&
                memory['h4b] == 'h8900 && cr3_cycles == 4)
            else $fatal(1, "return task lost the saved context or descriptor state");
        old_task_index = 4;
        old_tss_base = new_tss_base;
        old_tss_limit = new_tss_limit;
        task_selector = 'h28;
        memory['hc9] = 'h20202;
        for (int i = 0; i < 6; i++) memory['hd2+i] = 32'('h2100+i);
        run(0);
        assert (new_flags == 'h20202 && !new_code32 && !new_stack32 &&
                new_selectors == 96'h2105_2104_2103_2102_2101_2100 &&
                new_bases == {32'h21050, 32'h21040, 32'h21030, 32'h21020, 32'h21010, 32'h21000} &&
                writes == 56 && entries == 3)
            else $fatal(1, "wrong VM86 task context");
        $display("PASS: JMP task switches between rings 0 and 3, and into VM86");
        $finish;
    end
endmodule
