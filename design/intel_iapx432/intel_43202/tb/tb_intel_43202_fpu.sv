// Test of intel_43202_fpu with the vectors of scripts/gen_fpu_vectors.py. Results, faults and
// exceptional results are compared bit by bit; the unit also gets pauses and resets.
module tb_intel_43202_fpu;
    logic        clk = 1'b0, rst_n = 1'b0;
    logic        start = 1'b0, ready, done, fault, inexact;
    logic [5:0]  op;
    logic [2:0]  type_a, type_b;
    logic [79:0] a, b, result;
    logic [4:0]  mode;
    logic [1:0]  code;
    intel_43202_fpu dut (
        .clk, .rst_n, .start_i(start), .ready_o(ready), .op_i(op), .type_a_i(type_a), .type_b_i(type_b),
        .a_i(a), .b_i(b), .precision_i(mode[1:0]), .rounding_i(mode[3:2]), .trap_i(mode[4]),
        .done_o(done), .result_o(result), .fault_o(fault), .fault_code_o(code), .inexact_o(inexact));
    initial forever #5 clk = !clk;

    localparam int Limit = 100;            // clocks for one operation
    int          file, count = 0, failures = 0, faults [5] = '{default: 0}, longest = 0;
    /* verilator lint_off UNUSEDSIGNAL */
    int          v_mode;
    /* verilator lint_on UNUSEDSIGNAL */
    int          v_op, v_ta, v_tb, v_fault, v_inexact, clocks, resets = 0;
    logic [79:0] v_a, v_b, v_result;
    string       path;

    task automatic noise();
        op     = 6'($urandom);
        type_a = 3'($urandom);
        type_b = 3'($urandom);
        mode   = 5'($urandom);
        a      = {16'($urandom), $urandom, $urandom};
        b      = {16'($urandom), $urandom, $urandom};
    endtask

    initial begin
        if ($value$plusargs("VECTORS=%s", path) == 0) $fatal(1, "+VECTORS is missing");
        file = $fopen(path, "r");
        if (file == 0) $fatal(1, "cannot open the vectors");
        noise();
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        while ($fscanf(file, "%h %h %h %h %h %h %h %h %h", v_op, v_ta, v_tb, v_mode, v_a, v_b, v_fault, v_inexact,
                       v_result) == 9) begin
            if (!ready || done) begin
                failures++;
                $display("FAIL: case %0d: not ready", count);
            end
            // Now and then a reset in the middle of the operation, which then starts again
            for (int again = 32'($urandom_range(99) == 0); again >= 0; again--) begin
                {op, type_a, type_b, mode, a, b} = {6'(v_op), 3'(v_ta), 3'(v_tb), 5'(v_mode), v_a, v_b};
                start = 1'b1;
                @(negedge clk);
                start = 1'b0;
                noise();
                if (again > 0) begin
                    repeat ($urandom_range(80)) @(negedge clk);
                    rst_n = 1'b0;
                    @(negedge clk);
                    rst_n = 1'b1;
                    resets++;
                end
            end
            clocks = 1;
            while (!done && clocks < Limit) begin
                @(negedge clk);
                clocks++;
            end
            if (clocks > longest) longest = clocks;
            count++;
            faults[v_fault]++;
            if (!done || fault != (v_fault != 0) || (fault && (code != 2'(v_fault - 1) || inexact != (v_inexact != 0))) || result != v_result) begin
                failures++;
                if (failures < 20)
                    $display("FAIL: op %0d types %0d %0d mode %b a %h b %h: done %b fault %b %0d result %h, expected %0d %h",
                             v_op, v_ta, v_tb, 5'(v_mode), v_a, v_b, done, fault, code, result, v_fault, v_result);
                if (!done) $fatal(1, "the operation does not end");
            end
            @(negedge clk);
        end
        $display("%0d cases: %0d results, %0d domain errors, %0d overflows, %0d underflows, %0d inexact; %0d resets, longest %0d clocks, %0d failures",
                 count, faults[0], faults[1], faults[2], faults[3], faults[4], resets, longest, failures);
        if (failures == 0 && count > 1000 && resets > 10) $display("TEST PASSED");
        $finish;
    end
endmodule
