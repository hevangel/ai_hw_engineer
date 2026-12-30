// Self-checking test of the 43202 address unit. gen_address_vectors.py supplies each
// operation, its result and the bus accesses it must make, from the reference model that
// check_address.py compares with AdaPX. Every access is checked in order and in full, and
// answered after a random time.
//   +VECTORS=file. With +define+WITH_BUS the bus master of stage 2 sits in between and the
//   answers come from a slave on its pins.
/* verilator lint_off BLKSEQ */
/* verilator lint_off PINCONNECTEMPTY */
module tb_intel_43202_address #(
    parameter int unsigned OBJECT_ENTRIES = 8,
    parameter int unsigned TABLE_ENTRIES  = 4
);
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = !clk;

    logic        op_valid = 1'b0, op_ready;
    logic [3:0]  op, reg_no;
    logic [1:0]  operand, part, mode;
    logic [2:0]  length;
    logic        half, change, test, base, ict;
    logic [4:0]  kind;
    logic [15:0] selector, disp;
    logic [31:0] ad;
    logic [79:0] wdata;
    logic        done, fault;
    logic [79:0] rdata;
    logic [15:0] fault_code, fault_selector, fault_disp;

    logic [16:0] context_length, code_length;

    logic        req_valid, req_ready, req_other, req_write, req_rmw;
    logic [2:0]  req_length;
    logic [1:0]  req_modifier;
    logic [23:0] req_addr;
    logic [79:0] req_data;
    logic        rsp_valid, rsp_error;
    logic [79:0] rsp_data;

    intel_43202_address #(.OBJECT_ENTRIES, .TABLE_ENTRIES) dut (
        .clk, .rst_n, .op_valid_i(op_valid), .op_ready_o(op_ready), .op_i(op), .reg_i(reg_no),
        .operand_i(operand), .part_i(part), .length_i(length), .mode_i(mode), .half_i(half),
        .change_i(change), .test_i(test), .type_i(kind), .base_i(base), .ict_i(ict),
        .selector_i(selector), .disp_i(disp), .ad_i(ad), .data_i(wdata),
        .done_o(done), .data_o(rdata), .fault_o(fault), .fault_code_o(fault_code),
        .fault_selector_o(fault_selector), .fault_disp_o(fault_disp),
        .context_length_o(context_length), .code_length_o(code_length),
        .req_valid_o(req_valid), .req_ready_i(req_ready), .req_other_o(req_other),
        .req_write_o(req_write), .req_rmw_o(req_rmw), .req_length_o(req_length),
        .req_modifier_o(req_modifier), .req_addr_o(req_addr), .req_data_o(req_data),
        .rsp_valid_i(rsp_valid), .rsp_error_i(rsp_error), .rsp_data_i(rsp_data));

    int unsigned checks = 0, failures = 0;
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 10) $display("FAIL at operation %0d (code %0d): %s", operations, op, what);
        end
    endtask

    // ------------------------------------------------- the expected accesses
    typedef struct packed {
        logic        other, write, rmw;
        logic [23:0] addr;
        logic [2:0]  length;
        logic [1:0]  modifier;
        logic [79:0] data;
        logic        error;
    } access_t;
    // Most accesses of one operation: 2 to mark the environment, 1 access descriptor, 2 tables
    // of 2 with 2 to mark each, 2 descriptors of 2, 2 to mark the object
    localparam int MaxAccesses = 17;
    access_t     want [MaxAccesses];
    int unsigned wanted = 0, made = 0;     // of this operation
    access_t     now;                      // the access under way
    int unsigned operations = 0, accesses = 0;

    function automatic logic [79:0] low_bytes(input logic [79:0] value, input logic [2:0] code);
        logic [6:0] bits;
        bits = code == 3'd0 ? 7'd8 : {code, 4'd0};
        low_bytes = value & ((80'd1 << bits) - 80'd1);
    endfunction

    task automatic check_request;
        check(made < wanted, "access that must not happen");
        if (made < wanted) begin
            now = want[made];
            check({req_other, req_write, req_rmw} == {now.other, now.write, now.rmw}, "kind of access");
            check(req_addr == now.addr, $sformatf("address %h, expected %h", req_addr, now.addr));
            check(req_length == now.length, "length");
            check(req_modifier == now.modifier, "modifier");
            if (now.write) check(low_bytes(req_data, now.length) == now.data, "data written");
        end
        made++;
        accesses++;
    endtask

`ifndef WITH_BUS
    int unsigned delay = 0;
    logic        busy = 1'b0;
    initial begin
        req_ready = 1'b0;
        rsp_valid = 1'b0;
    end
    always @(posedge clk) begin
        rsp_valid <= 1'b0;
        rsp_error <= 1'($urandom);         // means nothing without rsp_valid
        rsp_data  <= {$urandom, $urandom, 16'($urandom)};
        req_ready <= !busy && $urandom_range(3) != 0;
        if (rst_n && req_valid && req_ready) begin
            check(!busy, "second access before the answer");
            check_request();
            busy      <= 1'b1;
            req_ready <= 1'b0;
            delay     <= $urandom_range(5) == 0 ? $urandom_range(12) : $urandom_range(1);
        end
        if (busy) begin
            if (delay == 0) begin
                busy      <= 1'b0;
                rsp_valid <= 1'b1;
                rsp_error <= now.error;
                if (!now.write) rsp_data <= now.data;
            end else delay <= delay - 1;
        end
    end
`else
    logic [15:0] acd, cpu_acd, slave_acd;
    logic        oe, prq, ics, locked, cancelled;
    assign acd = oe ? cpu_acd : slave_acd;
    intel_43202_bus u_bus (
        .clk, .rst_n, .clear_i(1'b0), .req_valid_i(req_valid), .req_ready_o(req_ready),
        .req_other_i(req_other), .req_write_i(req_write), .req_rmw_i(req_rmw), .req_length_i(req_length),
        .req_modifier_i(req_modifier), .req_addr_i(req_addr), .req_data_i(req_data), .cancel_i(1'b0),
        .rsp_valid_o(rsp_valid), .rsp_error_o(rsp_error), .rsp_cancelled_o(cancelled), .rsp_data_o(rsp_data),
        .locked_o(locked), .acd_i(acd), .acd_o(cpu_acd), .acd_oe_o(oe), .prq_o(prq), .ics_i(ics),
        .bout_mid_o());
    // A slave with random stretches: specification and address, transfers, end.
    int unsigned phase = 0, moved = 0;
    logic [7:0]  low;
    assign slave_acd = phase == 2 ? now.data[{moved[2:0], 4'd0} +: 16] : 16'hDEAD;
    always @(posedge clk) begin
        logic to_end;
        if (rst_n && req_valid && req_ready) check_request();
        if (rst_n) check(!cancelled, "cancelled");
        to_end = 1'b0;
        // Before the first clock of a reset the pins mean nothing.
        if (rst_n) case (phase)
            0: if (prq) begin
                check(acd[15:8] == {now.other, now.write, now.rmw, now.length, now.modifier}, "specification on ACD");
                low   <= acd[7:0];
                phase <= 1;
            end
            1: begin
                check({acd, low} == now.addr, "address on ACD");
                moved <= 0;
                phase <= 2;
            end
            2: if (ics) begin
                if (now.write) check(now.length == 0 ? acd[7:0] == now.data[7:0]
                                                     : acd == now.data[{moved[2:0], 4'd0} +: 16], "data on ACD");
                moved  <= moved + 1;
                to_end = moved + 1 >= {29'd0, now.length};
                if (to_end) phase <= 3;
            end
            default: phase <= 0;
        endcase
        ics <= to_end ? now.error : 1'($urandom);
        if (!rst_n) phase <= 0;
    end
`endif

    // ------------------------------------------------------- the operations
    // Driven and sampled at the falling edge, in the middle of a clock.
    initial begin
        string       path, kind_of_line;
        int          file, n;
        logic [31:0] v [21];
        logic [79:0] data, result;
        int unsigned idle;
        logic        reads;
        /* verilator lint_off UNUSEDSIGNAL */
        logic        half_op;
        /* verilator lint_on UNUSEDSIGNAL */
        if ($value$plusargs("VECTORS=%s", path) == 0) $fatal(1, "+VECTORS is missing");
        file = $fopen(path, "r");
        if (file == 0) $fatal(1, "cannot open the vectors");
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        while ($fscanf(file, "%s", kind_of_line) == 1) begin
            if (kind_of_line != "C") $fatal(1, "vectors out of step");
            for (int i = 0; i < 15; i++) n = $fscanf(file, "%h", v[i]);
            n = $fscanf(file, "%h %h %h %h %h %h %h %h", data, v[15], v[16], v[17], result, v[18], v[19], v[20]);
            if (n != 8 || v[18] > MaxAccesses) $fatal(1, "bad vector %0d: %0d fields, %0d accesses", operations, n, v[18]);
            for (int i = 0; i < int'(v[18]); i++) begin
                logic [31:0] a [7];
                logic [79:0] d;
                n = $fscanf(file, "%s %h %h %h %h %h %h %h %h", kind_of_line, a[0], a[1], a[2], a[3], a[4], a[5], d, a[6]);
                if (n != 9 || kind_of_line != "A") $fatal(1, "bad access");
                want[i] = '{other: a[0][0], write: a[1][0], rmw: a[2][0], addr: a[3][23:0], length: a[4][2:0],
                            modifier: a[5][1:0], data: d, error: a[6][0]};
            end
            wanted = v[18];
            made   = 0;
            operations++;

            op_valid = 1'b1;
            half_op  = v[6][0];
            {op, reg_no, operand, part} = {v[0][3:0], v[1][3:0], v[2][1:0], v[3][1:0]};
            {length, mode, half, change, test} = {v[4][2:0], v[5][1:0], v[6][0], v[7][0], v[8][0]};
            {kind, base, ict} = {v[9][4:0], v[10][0], v[11][0]};
            {selector, disp, ad, wdata} = {v[12][15:0], v[13][15:0], v[14], data};
            while (!op_ready) @(negedge clk);
            @(negedge clk);
            op_valid = 1'b0;
            // The inputs count only in the clock of acceptance.
            {reg_no, operand, part, length, mode, half, change, test} = 16'($urandom);
            {kind, base, ict, selector, disp} = 39'({$urandom, $urandom});
            ad =  $urandom;
            wdata = {$urandom, $urandom, 16'($urandom)};
            idle = 0;
            while (!done) begin
                @(negedge clk);
                idle++;
                if (idle > 2000) $fatal(1, "operation %0d does not end", operations);
            end
            check(made == wanted, "accesses missing");
`ifdef WITH_BUS
            check(!locked || half_op, "memory stays locked");
`endif
            check(fault == v[15][0], $sformatf("fault %b %h, expected %b %h", fault, fault_code, v[15][0], v[16]));
            if (v[15][0]) begin
                check(fault_code == v[16][15:0], $sformatf("fault code %h, expected %h", fault_code, v[16]));
                check({fault_selector, fault_disp} == v[17],
                      $sformatf("fault place %h %h, expected %h", fault_selector, fault_disp, v[17]));
            end else begin
                // form, get, select, load, level, slot level
                reads = op inside {4'd0, 4'd1, 4'd3, 4'd5, 4'd11, 4'd12};
                if (reads) check(rdata == result, $sformatf("result %h, expected %h", rdata, result));
            end
            @(negedge clk);
            check({context_length, code_length} == {v[19][16:0], v[20][16:0]}, "lengths of context and instruction object");
            if (failures > 10) break;
        end
        $display("%0d operations, %0d accesses, %0d checks, %0d failures", operations, accesses, checks, failures);
        if (failures == 0 && operations > 0) $display("TEST PASSED");
        else $display("TEST FAILED");
        $finish;
    end
endmodule
