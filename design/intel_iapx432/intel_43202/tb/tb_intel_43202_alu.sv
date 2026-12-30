// Self-checking test of the 43202 arithmetic unit. gen_alu_vectors.py supplies operands,
// result and fault of each case from exact arithmetic.  +VECTORS=file
/* verilator lint_off BLKSEQ */
module tb_intel_43202_alu;
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = !clk;

    logic        start = 1'b0, ready, done, fault;
    logic [5:0]  op = 6'd0;
    logic [2:0]  kind = 3'd0;
    logic [79:0] a = 80'd0, result;
    logic [31:0] b = 32'd0;
    logic [31:0] old = 32'd0;
    logic [1:0]  code;

    intel_43202_alu dut (
        .clk, .rst_n, .start_i(start), .ready_o(ready), .op_i(op), .type_i(kind), .a_i(a), .b_i(b),
        .old_i(old), .done_o(done), .result_o(result), .fault_o(fault), .fault_code_o(code));

    // Driven and sampled at the falling edge, in the middle of a clock.
    initial begin
        string       path;
        int          file;
        int unsigned cases, failures, clocks, v_fault;
        logic [31:0] v_op, v_kind;
        logic [79:0] v_a, v_result;
        logic [31:0] v_b, v_old;
        if ($value$plusargs("VECTORS=%s", path) == 0) $fatal(1, "+VECTORS is missing");
        file = $fopen(path, "r");
        if (file == 0) $fatal(1, "cannot open the vectors");
        cases    = 0;
        failures = 0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        while ($fscanf(file, "%h %h %h %h %h %h %h", v_op, v_kind, v_a, v_b, v_old, v_fault, v_result) == 7) begin
            {op, kind, a, b, old} = {v_op[5:0], v_kind[2:0], v_a, v_b, v_old};
            start = 1'b1;
            if (!ready) $fatal(1, "not ready");
            @(negedge clk);
            start = 1'b0;
            // The inputs count only in the first clock.
            {op, kind, a} = 89'({$urandom, $urandom, $urandom});
            b      = $urandom;
            old    = $urandom;
            clocks = 0;
            while (!done) begin
                @(negedge clk);
                clocks++;
                if (clocks > 100) $fatal(1, "case %0d does not end", cases);
            end
            cases++;
            if (fault != (v_fault != 0) || (fault && {30'd0, code} != v_fault - 1) || (!fault && result != v_result)) begin
                failures++;
                if (failures <= 10)
                    $display("FAIL: operator %0d type %0d a %h b %h old %h: %h fault %b %0d, expected %h fault %0d",
                             v_op, v_kind, v_a, v_b, v_old, result, fault, code, v_result, v_fault);
            end
            if ($urandom_range(3) == 0) @(negedge clk);
        end
        $display("%0d cases, %0d failures", cases, failures);
        if (failures == 0 && cases > 10000 && $feof(file)) $display("TEST PASSED");
        else $display("TEST FAILED");
        $finish;
    end
endmodule
