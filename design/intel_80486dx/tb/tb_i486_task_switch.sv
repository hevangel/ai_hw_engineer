module tb_i486_task_switch;
    logic clk = 0, rst_n = 0, start = 0;
    logic [31:0] gdt_base = 'h100, old_tss_base = 'h200, old_tss_limit = 'h67;
    logic [15:0] task_selector = 'h28, gdt_limit = 'h3f;
    logic [12:0] old_task_index = 4;
    logic [31:0] old_next_ip = 'h7654, old_flags = 'h202;
    logic [255:0] old_gpr = {32'h77, 32'h66, 32'h55, 32'h44, 32'h33, 32'h22, 32'h11, 32'h00};
    logic [95:0] old_selectors = {16'h0, 16'h18, 16'h18, 16'h18, 16'h10, 16'h18};
    logic locked, was_locked_read;
    logic active, done, invalid, valid, write_access, ready, enter_task, load_cr3;
    logic [31:0] address, wdata, rdata, new_cr3, new_ip, new_flags;
    logic [2:0] size;
    logic [255:0] new_gpr;
    logic [95:0] new_selectors;
    logic [191:0] new_bases;
    logic [15:0] new_tr, new_ldtr;
    logic [31:0] new_tss_base, new_tss_limit, new_ldt_base, new_ldt_limit;
    logic new_code32, new_stack32, cr3_ready = 0;
    logic abort = 0, nested = 0, returning = 0, external = 0, committed, unsupported, new_trap;
    logic [7:0] fault_vector;
    logic [15:0] fault_error;
    logic [191:0] new_limits;
    logic [47:0] new_accesses;
    logic [5:0] new_wide;
    logic [31:0] memory [256];
    int writes, cr3_cycles, entries;
    logic change_dpl = 0;

    intel_80486dx_task_switch dut (.*);

    assign ready = valid;
    assign rdata = memory[address[9:2]] >> {address[1:0], 3'b0};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            was_locked_read <= 0;
            writes <= 0;
            entries <= 0;
            cr3_cycles <= 0;
        end else begin
            if (enter_task) begin
                assert (load_cr3 && cr3_ready && memory[(gdt_base + 32'(task_selector & 16'hfff8) + 4) >> 2][12:8] == 5'h0b)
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
                // Every write to the GDT follows a locked read of the same byte.
                was_locked_read <= locked && !write_access;
                if (write_access && address >= gdt_base && address < gdt_base + 64)
                    assert (locked && was_locked_read) else $fatal(1, "descriptor updated without a lock");
                // Another master counts in the DPL of the incoming TSS just before that read.
                if (address == gdt_base + 'h2c && !locked && change_dpl) memory['h4b][14:13] <= 2'b11;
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
        assert (fault_vector == 13 && fault_error == 'h28 && !committed && !unsupported)
            else $fatal(1, "wrong fault for a busy destination");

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
                new_bases == 0 && new_limits == {64'b0, {4{32'hffff_ffff}}} &&
                new_accesses == 48'h0000_f3f3_fbf3 && new_wide == 6'b001111 && !new_trap && committed && new_ldtr == 0 && new_ldt_base == 0 && new_ldt_limit == 0)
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
                new_limits == {6{32'hffff}} && new_accesses == {6{8'hf3}} && new_wide == 0 &&
                new_bases == {32'h21050, 32'h21040, 32'h21030, 32'h21020, 32'h21010, 32'h21000} &&
                writes == 56 && entries == 3)
            else $fatal(1, "wrong VM86 task context");
        // CALL links back, sets NT and leaves the old TSS busy. IRET undoes all three.
        memory['h4b] = 'h0000_8900;
        memory['h49] = 'h0000_8b00;
        memory['hc9] = 'h202;
        memory['hd2] = 'h3b;
        memory['hd3] = 'h33;
        for (int i = 2; i < 6; i++) memory['hd2+i] = 'h3b;
        memory['hd9] = 1;
        nested = 1;
        run(0);
        assert (new_flags == 'h4202 && memory['hc0][15:0] == 'h20 && new_trap &&
                memory['h49] == 'h8b00 && memory['h4b] == 'h8b00)
            else $fatal(1, "wrong nested task state");
        nested = 0;
        returning = 1;
        old_task_index = 5;
        old_tss_base = 'h300;
        old_flags = new_flags;
        task_selector = 'h20;
        run(0);
        assert (new_tr == 'h20 && !new_flags[14] && !memory['hc9][14] &&
                memory['h49] == 'h8b00 && memory['h4b] == 'h8900)
            else $fatal(1, "wrong return from a nested task");
        // A change of the DPL between the check and the update survives.
        returning = 0;
        old_task_index = 4;
        old_tss_base = 'h200;
        task_selector = 'h28;
        change_dpl = 1;
        run(0);
        change_dpl = 0;
        assert (memory['h4b] == 'heb00) else $fatal(1, "task switch undid a change of the descriptor");
        memory['h49] = 'h8b00;
        memory['h4b] = 'h8900;
        // A bad selector in the new TSS belongs to the new task.
        returning = 0;
        external = 1;
        old_task_index = 4;
        old_tss_base = 'h200;
        task_selector = 'h28;
        memory['hd4] = 'h38;
        run(1);
        assert (committed && fault_vector == 10 && fault_error == 'h39 && new_accesses[23:16] == 0 &&
                new_tr == 'h28)
            else $fatal(1, "wrong fault for the new stack selector");
        $display("PASS: JMP, CALL and IRET task switches between rings 0 and 3, and into VM86, with their faults");
        $finish;
    end
endmodule
