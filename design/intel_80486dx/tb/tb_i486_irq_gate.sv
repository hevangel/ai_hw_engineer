module tb_i486_irq_gate;
    logic clk = 0, rst_n = 0;
    logic start, returning, far_call = 0, far_return = 0, far_jump = 0, operand32 = 1, stack32 = 1, has_error = 0, software = 0, tss_32bit = 1;
    logic [1:0] cpl;
    logic [63:0] vm_data_segments = 0, returned_vm_segments;
    logic [7:0] vector = 8'h20;
    logic [15:0] cs = 16'h10, idtr_limit = 16'h207;
    logic [31:0] idtr_base = 32'h100, ss_base = 32'h400, esp = 32'h100;
    logic [15:0] call_selector = 'h2b, discard_bytes = 0;
    logic [31:0] call_offset = 0;
    logic [15:0] ss = 16'h18, gdt_limit = 16'h3f;
    logic [31:0] gdt_base = 'h38, ldt_base = 'h80, ldt_limit = 'h17, tss_base = 'h208, tss_limit = 'h67;
    logic [15:0] target_cs, target_ss;
    logic [31:0] target_cs_base, target_ss_base;
    logic change_stack, target_code32, target_stack32;
    logic [31:0] eip = 32'hc010_2468, eflags = 32'h302, error_code = 3;
    logic active, done, invalid, task_target, abort = 0;
    logic [15:2] tr_index = 'h30 >> 2;
    logic [7:0] fault_vector, target_cs_access, target_ss_access;
    logic [15:0] fault_error;
    logic [31:0] target_cs_limit, target_ss_limit;
    logic valid, writing, current_stack, ready;
    logic [2:0] size;
    logic [31:0] address, wdata, rdata, target_ip, target_flags, target_esp;
    logic [31:0] memory [512];
    int writes;

    intel_80486dx_irq_gate dut (.*);
    assign cpl = eflags[17] ? 2'd3 : cs[1:0];
    assign ready = valid;
    assign rdata = memory[address[10:2]] >> {address[1:0], 3'b000};
    // Every pop, and no descriptor access, goes through the caller's stack.
    always @(posedge clk) if (rst_n && current_stack)
        assert (valid && address >= ss_base && (returning ? !writing : writing == !change_stack));

    always_ff @(posedge clk) begin
        if (!rst_n) writes <= 0;
        else if (valid) begin
            assert (address[31:11] == 0 && (size == 2 ? !address[0] : address[1:0] == 0))
                else $fatal(1, "invalid gate bus address %h", address);
            if (writing) begin
                for (int lane = 0; lane < 4; lane++)
                    if (lane >= int'(address[1:0]) && lane < int'(address[1:0]) + int'(size))
                        memory[address[10:2]][8*lane +: 8] <= wdata[8*(lane-int'(address[1:0])) +: 8];
                writes <= writes + 1;
            end
        end
    end

    task automatic step;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic run(input bit returning_frame, input bit expect_invalid);
        returning = returning_frame;
        start = 1;
        step();
        start = 0;
        for (int i = 0; i < 24 && !done; i++) step();
        assert (done && !active && invalid == expect_invalid)
            else $fatal(1, "wrong gate completion returning=%0b invalid=%0b", returning, invalid);
    endtask

    initial begin
        memory['h12] = 32'h0000_ffff;
        memory['h13] = 32'h00cf_9b00;
        memory['h80] = 32'h0010_8765;
        memory['h81] = 32'hc010_8e00;
        step();
        rst_n = 1;
        run(0, 0);
        assert (target_ip == 32'hc010_8765 && target_esp == 'hf4 && target_flags == 2 &&
                writes == 3 && memory['h13d] == eip && memory['h13e] == 32'h10 && memory['h13f] == eflags)
            else $fatal(1, "incorrect interrupt-gate target or frame");
        esp = target_esp;
        run(1, 0);
        assert (target_ip == eip && target_esp == 'h100 && target_flags == eflags && writes == 3)
            else $fatal(1, "incorrect IRETD target, stack or flags");
        esp = target_esp;

        memory['h81] = 32'hc010_8f00;
        run(0, 0);
        assert (target_flags == 32'h202 && writes == 6) else $fatal(1, "trap gate cleared IF");
        has_error = 1;
        run(0, 0);
        assert (target_ip == 32'hc010_8765 && target_esp == 'hf0 && writes == 10 &&
                memory['h13c] == error_code && memory['h13d] == eip)
            else $fatal(1, "wrong exception error code or fault EIP");
        idtr_limit = 16'h106;
        run(0, 1);
        assert (writes == 10 && fault_vector == 13 && fault_error == 'h103)
            else $fatal(1, "out-of-limit gate modified the stack or gave a wrong fault");

        // User selectors reside in the LDT. The ring-0 stack comes from ESP0 and SS0.
        memory['h14] = 32'h0400_ffff;
        memory['h15] = 32'h00cf_9300;
        memory['h22] = 32'h0600_ffff;
        memory['h23] = 32'h00cf_fb00;
        memory['h24] = 32'h0700_ffff;
        memory['h25] = 32'h00cf_f300;
        idtr_limit = 16'h207;
        idtr_base = 'h300;
        memory['h100] = 32'h0010_8765;
        memory['h101] = 32'h0000_ee00;
        memory['h83] = 32'h100;
        memory['h84] = 32'h18;
        cs = 16'h0f;
        ss = 16'h17;
        esp = 'h44;
        ss_base = 'h700;
        eip = 'h222;
        software = 1;
        has_error = 0;
        memory['h101] = 32'h0000_8e00;
        run(0, 1);
        assert (writes == 10 && fault_vector == 13 && fault_error == 'h102)
            else $fatal(1, "denied software interrupt modified the stack or gave a wrong fault");
        memory['h101] = 32'h0000_ee00;
        run(0, 0);
        assert (target_cs == 16'h10 && target_ss == 16'h18 && change_stack &&
                target_code32 && target_stack32 && target_cs_base == 0 &&
                target_cs_limit == '1 && target_ss_limit == '1 &&
                target_cs_access == 8'h9b && target_ss_access == 8'h93 && target_ss_base == 'h400 &&
                target_esp == 'hec && memory['h13b] == 'h222 && memory['h13c] == 'hf &&
                memory['h13d] == eflags && memory['h13e] == 'h44 && memory['h13f] == 'h17)
            else $fatal(1, "incorrect user-to-kernel gate frame");
        cs = target_cs;
        ss = target_ss;
        esp = target_esp;
        ss_base = target_ss_base;
        run(1, 0);
        assert (target_cs == 'hf && target_ss == 'h17 && target_cs_base == 'h600 && target_ss_base == 'h700 &&
                target_esp == 'h44 && target_ip == 'h222 && target_flags == eflags &&
                change_stack && writes == 15)
            else $fatal(1, "incorrect kernel-to-user IRETD frame");

        // A word gate uses a 286 TSS and word-sized stack slots at both privilege levels.
        operand32 = 0;
        stack32 = 0;
        tss_32bit = 0;
        cs = 'hf;
        ss = 'h17;
        ss_base = 'h700;
        esp = 'hfedc_0044;
        memory['h15] = 32'h0000_9300;
        memory['h25] = 32'h0000_f300;
        memory['h82] = 32'h0100_0000;
        memory['h83] = 32'h18;
        memory['h101] = 32'h0000_e600;
        run(0, 0);
        assert (target_ip == 'h8765 && target_cs == 'h10 && target_ss == 'h18 && !target_stack32 &&
                target_esp == 'hf6 && memory['h13f] == 32'h0017_0044 &&
                memory['h13e] == {eflags[15:0], 16'hf} && memory['h13d][31:16] == 'h222)
            else $fatal(1, "incorrect 16-bit interrupt frame");
        cs = target_cs;
        ss = target_ss;
        ss_base = target_ss_base;
        esp = target_esp;
        run(1, 0);
        assert (target_cs == 'hf && target_ss == 'h17 && target_ip == 'h222 &&
                target_esp == 'h44 && target_flags == eflags && !target_stack32 && writes == 20)
            else $fatal(1, "incorrect 16-bit IRET result");

        // A 286 call gate copies two parameters between the saved code and stack pointers.
        far_call = 1;
        cs = target_cs;
        ss = target_ss;
        ss_base = target_ss_base;
        esp = target_esp;
        memory['h18] = 32'h0010_0333;
        memory['h19] = 32'h0000_e402;
        memory['h1d1] = 32'h2222_1111;
        run(0, 0);
        assert (target_ip == 'h333 && target_esp == 'hf4 && writes == 26 &&
                memory['h13f] == 32'h0017_0044 && memory['h13e] == 32'h2222_1111 &&
                memory['h13d] == 32'h000f_0222)
            else $fatal(1, "incorrect protected call-gate frame");
        far_call = 0;
        far_return = 1;
        discard_bytes = 4;
        cs = target_cs;
        ss = target_ss;
        ss_base = target_ss_base;
        esp = target_esp;
        run(1, 0);
        assert (target_cs == 'hf && target_ss == 'h17 && target_ip == 'h222 &&
                target_esp == 'h48 && !target_stack32 && writes == 26)
            else $fatal(1, "incorrect protected far return");

        // Ring 3 can return within its ring through a conforming DPL 0 descriptor.
        cs = target_cs;
        ss = target_ss;
        ss_base = target_ss_base;
        esp = 'h44;
        discard_bytes = 0;
        memory['h16] = 32'h0000_ffff;
        memory['h17] = 32'h0000_9e00;
        memory['h1d1] = 32'h0023_0222;
        run(1, 0);
        assert (target_cs == 'h23 && target_ip == 'h222 && target_esp == 'h48 &&
                !change_stack && writes == 26)
            else $fatal(1, "incorrect return to conforming code");

        memory['h1d1] = 32'h0010_0222;
        run(1, 1);
        assert (fault_vector == 13 && fault_error == 'h10 && target_cs == 'h10 && target_ip == 'h222 && writes == 26)
            else $fatal(1, "far return to an inner ring must fault without changing the frame");

        // The same descriptor ignores its parameter count for a same-ring call.
        far_return = 0;
        far_call = 1;
        cs = 'h10;
        ss = 'h18;
        esp = 'h100;
        ss_base = 'h400;
        run(0, 0);
        assert (target_cs == 'h10 && target_ip == 'h333 && target_esp == 'hfc &&
                memory['h13f] == 32'h0010_0222 && !change_stack && writes == 28)
            else $fatal(1, "same-ring call gate copied parameters");

        call_selector = 'h20;
        call_offset = 'h123;
        memory['h17] = 32'h0000_1a00;
        run(0, 1);
        assert (fault_vector == 11 && fault_error == 'h20 && target_cs == 'h20 && target_ip == 'h123 && writes == 28)
            else $fatal(1, "nonpresent target modified a call frame");

        far_call = 0;
        far_jump = 1;
        memory['h17] = 32'h0000_8900;
        run(0, 0);
        assert (task_target && writes == 28)
            else $fatal(1, "available TSS did not dispatch a task switch");
        call_selector = 'h23;
        run(0, 1);
        assert (!task_target && writes == 28)
            else $fatal(1, "insufficient privilege dispatched a task switch");

        // Exceptions from VM86 save all four data segments before the outer stack.
        far_jump = 0;
        operand32 = 1;
        tss_32bit = 1;
        software = 0;
        has_error = 1;
        eflags = 'h20202;
        cs = 'h1234;
        ss = 'h2345;
        esp = 'heeee_0100;
        vm_data_segments = 64'h6789_5678_4567_3456;
        memory['h83] = 'h100;
        memory['h84] = 'h18;
        memory['h15] = 'h00cf_9300;
        memory['h101] = 'h0000_8e00;
        run(0, 0);
        assert (target_esp == 'hd8 && target_flags == 2 && writes == 38 &&
                memory['h136] == error_code && memory['h137] == eip &&
                memory['h138] == 'h1234 && memory['h139] == eflags &&
                memory['h13a] == esp && memory['h13b] == 'h2345 &&
                memory['h13c] == 'h3456 && memory['h13d] == 'h4567 &&
                memory['h13e] == 'h5678 && memory['h13f] == 'h6789)
            else $fatal(1, "incorrect VM86 exception frame");

        cs = target_cs;
        ss = target_ss;
        esp = target_esp + 4;
        ss_base = target_ss_base;
        stack32 = 1;
        eflags = target_flags;
        has_error = 0;
        run(1, 0);
        assert (target_ip == eip && target_cs == 'h1234 && target_ss == 'h2345 &&
                target_cs_base == 'h12340 && target_ss_base == 'h23450 &&
                target_esp == 'heeee_0100 && target_flags == 'h20202 &&
                change_stack && !target_stack32 && !target_code32 &&
                returned_vm_segments == vm_data_segments &&
                target_cs_limit == 'hffff && target_ss_limit == 'hffff &&
                target_cs_access == 8'hf3 && target_ss_access == 8'hf3)
            else $fatal(1, "incorrect return to VM86");
        // The saved EIP must fit the 64 KiB segment of the VM86 task.
        memory[(ss_base + esp) >> 2] = 32'h1_0000;
        run(1, 1);
        assert (fault_vector == 13 && fault_error == 0) else $fatal(1, "VM86 return accepted EIP 10000h");

        // A TSS with a bad inner stack selector raises #TS, or #SS if it is not present.
        cs = 'hf;
        ss = 'h17;
        eflags = 32'h202;
        esp = 'h44;
        ss_base = 'h700;
        software = 1;
        memory['h101] = 32'h0000_ee00;
        memory['h84] = 'h1b;
        run(0, 1);
        assert (fault_vector == 10 && fault_error == 'h18) else $fatal(1, "wrong fault for the RPL of SS0");
        memory['h84] = 0;
        run(0, 1);
        assert (fault_vector == 10 && fault_error == 0) else $fatal(1, "wrong fault for a null SS0");
        memory['h84] = 'h18;
        memory['h15] = 'h00cf_1300;
        run(0, 1);
        assert (fault_vector == 12 && fault_error == 'h18) else $fatal(1, "wrong fault for an absent SS0");
        memory['h15] = 'h0000_9300;
        memory['h14] = 'h0400_00f0;
        run(0, 1);
        assert (fault_vector == 12 && fault_error == 0) else $fatal(1, "frame beyond the inner stack limit");
        // A task gate, and IRET with NT set, hand over to the task switch.
        memory['h100] = 'h0028_0000;
        memory['h101] = 'h0000_e500;
        run(0, 0);
        assert (task_target && target_cs == 'h28) else $fatal(1, "task gate not recognized");
        eflags = 32'h4202;
        run(1, 0);
        assert (task_target) else $fatal(1, "nested IRET did not dispatch a task switch");

        $display("PASS: protected interrupt, call and return frames across privilege levels");
        $finish;
    end
endmodule
