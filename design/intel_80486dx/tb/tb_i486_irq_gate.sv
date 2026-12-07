module tb_i486_irq_gate;
    logic clk = 0, rst_n = 0;
    logic start, returning, stack32 = 1, has_error = 0;
    logic [7:0] vector = 8'h20;
    logic [15:0] cs = 16'h10, idtr_limit = 16'h207;
    logic [31:0] idtr_base = 32'h100, ss_base = 32'h400, esp = 32'h100;
    logic [31:0] eip = 32'hc010_2468, eflags = 32'h302, error_code = 3;
    logic active, done, invalid, valid, writing, ready, fault = 0;
    logic [31:0] address, wdata, rdata, target_ip, target_flags, target_esp;
    logic [31:0] memory [512];
    int writes;

    intel_80486dx_irq_gate dut (.*);
    assign ready = valid;
    assign rdata = memory[address[10:2]];

    always_ff @(posedge clk) begin
        if (!rst_n) writes <= 0;
        else if (valid) begin
            assert (address[31:11] == 0 && address[1:0] == 0)
                else $fatal(1, "invalid gate bus address %h", address);
            if (writing) begin
                memory[address[10:2]] <= wdata;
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
        for (int i = 0; i < 12 && !done; i++) step();
        assert (done && !active && invalid == expect_invalid)
            else $fatal(1, "wrong gate completion returning=%0b invalid=%0b", returning, invalid);
    endtask

    initial begin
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
        assert (writes == 10) else $fatal(1, "out-of-limit gate modified the stack");

        $display("PASS: protected IRQ gate, 32-bit stack frame, IRETD, trap IF and IDT bounds");
        $finish;
    end
endmodule
