module tb_protected_or_lmsw;
    // Reuse the stalled stack bus, retirement and precise stop scoreboard.
    tb_protected_memory_push stack_bench();

    initial begin
        string scenario;
        int fd;
        logic [31:0] start_pc, want_pc, want_cr0;
        if (!$value$plusargs("case=%s", scenario)) $fatal(1, "missing fixture name");
        fd = $fopen({"work/protected_push_", scenario, ".cr0"}, "r");
        if (fd == 0 || $fscanf(fd, "%h", start_pc) != 1)
            $fatal(1, "missing CR0 trace");
        do @(posedge stack_bench.clk);
        while (!(stack_bench.rst_n && stack_bench.retire && stack_bench.pc == start_pc));
        want_cr0 = 32'h60000011;
        forever begin
            if (stack_bench.cr0 !== want_cr0)
                $fatal(1, "CR0 changed before retirement at PC %h", stack_bench.pc);
            if (stack_bench.retire) begin
                if ($fscanf(fd, "%h %h", want_pc, want_cr0) != 2 || stack_bench.pc !== want_pc)
                    $fatal(1, "missing CR0 retirement row for PC %h", stack_bench.pc);
                @(negedge stack_bench.clk);
                if (stack_bench.cr0 !== want_cr0)
                    $fatal(1, "CR0 after PC %h got %h expected %h", want_pc, stack_bench.cr0, want_cr0);
            end
            if (stack_bench.unsupported) begin
                if ($fscanf(fd, "%h", want_pc) == 1)
                    $fatal(1, "unconsumed CR0 retirement at PC %h", want_pc);
            end
            @(posedge stack_bench.clk);
        end
    end
endmodule
