// Self-checking test of the General Data Processor core with whole programs: random ones and
// hand-written ones with known answers. gen_program_vectors.py runs them on the reference
// model that check_programs.py compares with AdaPX. After each instruction the instruction
// pointer, stack pointer, top-of-stack register and every bus access must agree. A trace event
// counts as an instruction, and so does a fault with the start of its handler. A fault that
// stops the processor must also show its code and place.
//   +VECTORS=file, with the memory images in file.bin
// The memory sits on the pins, stretches at random, and checks where instructions are read.
/* verilator lint_off BLKSEQ */
module tb_intel_gdp_programs #(
    parameter int unsigned OBJECT_ENTRIES = 8,
    parameter int unsigned TABLE_ENTRIES  = 4
);
    localparam int unsigned Image = 'h13000;
    localparam int unsigned Limit = 200000; // clocks for one instruction

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = !clk;

    logic [15:0] acd_in, acd_out;
    logic        oe, prq, ics = 1'b1, bout;
    logic        load_valid = 1'b0, load_ready;
    logic        pclk_n = 1'b1;
    logic [2:0]  load_op = 3'd0;
    logic [3:0]  load_reg = 4'd0;
    logic [31:0] load_value = 32'd0;
    logic [15:0] load_length = 16'd0;
    logic        retire, idle, tos_valid, stopped, unbuilt;
    logic [15:0] ip, sp, tos, fault_code, fault_selector, fault_disp;
    logic [79:0] exceptional;

    intel_gdp_core #(.OBJECT_ENTRIES, .TABLE_ENTRIES) dut (
        .clk, .rst_n, .acd_i(acd_in), .acd_o(acd_out), .acd_oe_o(oe), .prq_o(prq), .ics_i(ics), .bout_mid_o(bout),
        .alarm_i(1'b0), .pclk_ni(pclk_n), .load_valid_i(load_valid), .load_ready_o(load_ready), .load_op_i(load_op),
        .load_reg_i(load_reg), .load_value_i(load_value), .load_length_i(load_length), .retire_o(retire), .idle_o(idle), .ip_o(ip),
        .sp_o(sp), .tos_valid_o(tos_valid), .tos_o(tos), .stopped_o(stopped), .unbuilt_o(unbuilt),
        .fault_code_o(fault_code), .fault_selector_o(fault_selector), .fault_disp_o(fault_disp),
        .exceptional_o(exceptional));

    int unsigned checks = 0, failures = 0, programs = 0, instructions = 0, accesses = 0, answers = 0, clocks = 0;
    task automatic check(input logic ok, input string what);
        checks++;
        if (!ok) begin
            failures++;
            if (failures <= 12) $display("FAIL: program %0d, instruction %0d in all, ip %h: %s", programs, instructions,
                                         ip, what);
        end
    endtask
    always @(posedge clk) clocks++;

    // ----------------------------------------------------------------- memory
    typedef struct packed {
        logic        other, write, rmw;
        logic [23:0] addr;
        logic [2:0]  length;
        logic [1:0]  modifier;
        logic [79:0] data;
        logic [1:0]  error;                // 1: bus error, 2: another processor has just stored the data
    } access_t;
    localparam int unsigned MaxAccesses = 1024;
    logic [7:0]  mem [Image];
    access_t     want [MaxAccesses];
    int unsigned wanted = 0, made = 0;
    logic        closing = 1'b0;           // the program has ended; what follows does not count
    int unsigned code_base = 0, code_size = 0, code_next = 0, bad_code = 0;

    int unsigned phase = 0, moved = 0, slow = 1;
    logic [23:0] addr;
    logic [7:0]  spec = 8'd0;
    logic [79:0] rdata = 80'd0;
    logic        error = 1'b0;
    function automatic int unsigned bytes_of(input logic [2:0] code);
        return code == 3'd0 ? 1 : {28'd0, code, 1'b0};
    endfunction

    // A lock that is taken: the old value goes back, and 300 clocks pass before the next try [p.10-63].
    logic        refused = 1'b0;
    logic [23:0] refused_addr;
    int unsigned refused_at;
    int unsigned retries = 0;

    // Ticks of the system clock that are still to come. The memory answers after them, so that all of
    // them count before the processor goes on.
    int unsigned due = 0, held = 0;
    always @(negedge clk) begin
        if (due != 0 && pclk_n) pclk_n = 1'b0;
        else if (!pclk_n && due != 0) begin
            pclk_n = 1'b1;
            due--;
        end
    end

    // The whole address is known: is this the access that must come now?
    task automatic check_access;
        logic        code;
        int unsigned n, left;
        logic [79:0] stored;
        accesses++;
        if ($test$plusargs("SHOW")) $display("%0d %b %h", clocks, spec, addr);
        code   = !spec[7] && !spec[6] && spec[1:0] == 2'd0;
        n      = bytes_of(spec[4:2]);
        stored = 80'd0;
        for (int unsigned i = 0; i < n; i++) if ({8'd0, addr} + i < Image) stored[8*i +: 8] = mem[{8'd0, addr} + i];
        rdata  = stored;
        error  = 1'b0;
        if (code) begin
            left = code_size - code_next;
            check({8'd0, addr} == code_base + code_next && !spec[5],
                  $sformatf("instructions read at %h, expected %h", addr, code_base + code_next));
            check(code_next < code_size && n == (left >= 4 ? 4 : left >= 2 ? 2 : 1), "bytes of instructions read");
            error     = bad_code >= {8'd0, addr} && bad_code < {8'd0, addr} + n;
            code_next = code_next + n;
        end else begin
            if (!spec[6] && held != 0) begin        // the first read of a step
                due  = held;
                held = 0;
            end
            check(made < wanted, $sformatf("access that must not happen: %b at %h", spec, addr));
            if (made < wanted) begin
                access_t w;
                w = want[made];
                check(spec == {w.other, w.write, w.rmw, w.length, w.modifier},
                      $sformatf("specification %b, expected %b", spec, {w.other, w.write, w.rmw, w.length, w.modifier}));
                check(addr == w.addr, $sformatf("address %h, expected %h", addr, w.addr));
                error = w.error == 2'd1;
                if (w.error == 2'd2) begin
                    for (int unsigned i = 0; i < n; i++) mem[{8'd0, addr} + i] = w.data[8*i +: 8];
                    stored = w.data;
                end
                rdata = w.data;            // for a write: what must come
                if (refused && spec[6:5] == 2'b01 && addr == refused_addr) begin
                    retries++;
                    check(clocks - refused_at >= 300 && clocks - refused_at < 400,
                          $sformatf("next try of a lock after %0d clocks", clocks - refused_at));
                end
                refused      = spec[6:5] == 2'b11 && stored == w.data;
                refused_addr = addr;
                refused_at   = clocks;
                if (!w.write && !w.other && !error && {8'd0, addr} + n <= Image)
                    check(stored == w.data, $sformatf("memory differs from the model's at %h: %h, model %h", addr, stored, w.data));
            end
            made++;
        end
    endtask

    assign acd_in = phase == 2 ? rdata[{moved[2:0], 4'd0} +: 16] : 16'hDEAD;
    always @(posedge clk) begin
        logic to_end;
        to_end = 1'b0;
        if (rst_n) case (phase)
            0: if (prq) begin
                {spec, addr[7:0]} = acd_out;
                check(oe && bout, "specification without output enable");
                phase <= 1;
            end
            1: begin
                addr[23:8] = acd_out;
                if (!closing) check_access();
                moved <= 0;
                phase <= prq || closing ? 0 : 2;
                check(!prq, "cancelled");
            end
            2: if (ics) begin
                int unsigned a;
                a = {8'd0, addr} + 2 * moved;
                if (spec[6]) begin
                    check(spec[4:2] == 3'd0 ? acd_out[7:0] == rdata[7:0] : acd_out == rdata[{moved[2:0], 4'd0} +: 16],
                          $sformatf("data %h written to %h, expected %h", acd_out, a, rdata[{moved[2:0], 4'd0} +: 16]));
                    if (!error && !spec[7] && a < Image) begin
                        mem[a] = acd_out[7:0];
                        if (spec[4:2] != 3'd0 && a + 1 < Image) mem[a + 1] = acd_out[15:8];
                    end
                end
                moved  <= moved + 1;
                to_end = moved + 1 >= {29'd0, spec[4:2]};
                if (to_end) phase <= 3;
            end
            default: phase <= 0;
        endcase
        ics <= to_end ? error : due == 0 && $urandom_range(slow) == 0;
        if (!rst_n) phase <= 0;
    end

    // --------------------------------------------------------------- programs
    int    file, images;
    string word;
    task automatic numbers(input int count, output logic [79:0] v [16]);
        for (int i = 0; i < count; i++)
            if ($fscanf(file, "%h", v[i]) != 1) $fatal(1, "vectors out of step in program %0d", programs);
    endtask
    task automatic read_accesses(input int unsigned count);
        logic [79:0] v [16];
        if (count > MaxAccesses) $fatal(1, "too many accesses");
        for (int unsigned i = 0; i < count; i++) begin
            if ($fscanf(file, "%s", word) != 1 || word != "A") $fatal(1, "access expected in program %0d", programs);
            numbers(8, v);
            want[i] = '{other: v[0][0], write: v[1][0], rmw: v[2][0], addr: v[3][23:0], length: v[4][2:0],
                        modifier: v[5][1:0], data: v[6], error: v[7][1:0]};
        end
        wanted = count;
        made   = 0;
    endtask
    task automatic load(input logic [2:0] op, input logic [3:0] r, input logic [31:0] value, input logic [15:0] size);
        int unsigned waited;
        {load_op, load_reg, load_value, load_length} = {op, r, value, size};
        load_valid = 1'b1;
        waited     = 0;
        #1;
        while (!load_ready) begin
            @(negedge clk);
            #1;
            waited++;
            if (waited > Limit) $fatal(1, "a register cannot be loaded");
        end
        @(negedge clk);
        load_valid = 1'b0;
        {load_reg, load_value, load_length} = 52'({$urandom, $urandom});
    endtask

    // Driven and sampled at the falling edge, in the middle of a clock.
    initial begin
        string       path;
        logic [79:0] p [16], v [16];
        int unsigned waited;
        logic        fault, resting;
        if ($value$plusargs("VECTORS=%s", path) == 0) $fatal(1, "+VECTORS is missing");
        file   = $fopen(path, "r");
        images = $fopen({path, ".bin"}, "rb");
        if (file == 0 || images == 0) $fatal(1, "cannot open the vectors");
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        fault   = 1'b0;
        resting = 1'b0;
        while (failures < 12 && $fscanf(file, "%s", word) == 1) begin
            if (word != "P") $fatal(1, "program expected after program %0d", programs);
            numbers(16, p);
            // After a stop the processor takes a new context without a reset.
            if (!fault || resting || $urandom_range(3) == 0) begin
                rst_n = 1'b0;
                repeat (3) @(negedge clk);
                rst_n = 1'b1;
            end
            if ($fread(mem, images) != int'(Image)) $fatal(1, "images too short");
            programs++;
            slow      = $urandom_range(3);
            closing   = 1'b0;
            resting   = 1'b0;
            code_base = p[11][31:0];
            code_size = p[12][31:0];
            bad_code  = p[13][31:0];       // physical address
            code_next = {19'd0, p[1][15:4], 1'b0};
            @(negedge clk);
            check(stopped, "not stopped before the start");
            // PCLK/: a long pulse clears the system timer, then p[15] single ones
            pclk_n = 1'b0;
            repeat (2) @(negedge clk);
            pclk_n = 1'b1;
            @(negedge clk);
            repeat (p[15][31:0]) begin
                pclk_n = 1'b0;
                @(negedge clk);
                pclk_n = 1'b1;
                @(negedge clk);
            end
            read_accesses(p[14][31:0]);
            load(3'd3, 4'd0, 32'd0, 16'd0);
            load(3'd0, 4'd7, 32'd8, 16'd239);
            load(3'd1, 4'd6, p[3][31:0], 16'd0);
            load(3'd1, 4'd0, p[4][31:0], 16'd0);
            load(3'd1, 4'd4, p[8][31:0], 16'd0);
            load(3'd1, 4'd5, p[9][31:0], 16'd0);
            for (int e = 1; e < 4; e++) begin
                load(3'd2, 4'(e), 32'd0, 16'd0);
                load(3'd1, 4'(e), p[4 + e][31:0], 16'd0);
            end
            load(3'd6, 4'd0, p[0][31:0], 16'd0);
            load(3'd7, 4'd0, p[10][31:0], 16'd0);
            load(3'd4, 4'd0, p[2][31:0], 16'd0);
            check(made == wanted, "accesses missing while the registers are loaded");
            made   = 0;
            wanted = 0;
            load(3'd5, 4'd0, p[1][31:0], 16'd0);

            fault = 1'b0;
            while ($fscanf(file, "%s", word) == 1 && word == "I") begin
                numbers(15, v);
                read_accesses(v[13][31:0]);
                waited = 0;
                fault  = v[5][0];
                if (resting) due = v[14][31:0];     // an idle processor waits for the clock
                else held = v[14][31:0];
                resting = v[5][1];             // 2: idle, no process to run
                // A stop shows one clock after the start is accepted.
                do begin
                    @(negedge clk);
                    waited++;
                end while (!(retire && !resting) && !(stopped && waited > 3)
                           && !(resting && idle && made == wanted && due == 0 && waited > 3) && waited < Limit);
                check(waited < Limit, "the instruction does not end");
                check(made == wanted, $sformatf("%0d accesses, expected %0d", made, wanted));
                check(!unbuilt, "operator without a routine");
                check(retire == !(fault || resting) && idle == resting,
                      fault ? "does not stop" : resting ? "does not wait" : $sformatf("stops, fault %h", fault_code));
                check(ip == v[0][15:0], $sformatf("next instruction, expected %h", v[0][15:0]));
                check(sp == v[1][15:0], $sformatf("stack pointer %h, expected %h", sp, v[1][15:0]));
                check(tos_valid == v[2][0] && (!tos_valid || tos == v[3][15:0]),
                      $sformatf("top of stack %b %h, expected %b %h", tos_valid, tos, v[2][0], v[3][15:0]));
                if (v[5][0]) begin
                    check(fault_code == v[6][15:0], $sformatf("fault code %h, expected %h", fault_code, v[6][15:0]));
                    check({fault_selector, fault_disp} == {v[7][15:0], v[8][15:0]},
                          $sformatf("fault place %h %h, expected %h %h", fault_selector, fault_disp, v[7][15:0], v[8][15:0]));
                    check(!v[9][0] || exceptional == v[10], $sformatf("exceptional result %h, expected %h", exceptional,
                                                                      v[10]));
                end
                if (v[4][0]) begin
                    code_next = {19'd0, v[0][15:4], 1'b0};
                    code_base = v[11][31:0];
                    code_size = v[12][31:0];
                end
                instructions++;
                made   = 0;
                wanted = 0;
                if (failures >= 12) break;
            end
            closing = 1'b1;
            while (word == "K") begin
                numbers(3, v);
                answers++;
                for (int unsigned i = 0; i < v[1][31:0]; i++)
                    check(mem[v[0][31:0] + i] == v[2][8*i +: 8], $sformatf("answer at %h", v[0][23:0]));
                if ($fscanf(file, "%s", word) != 1) $fatal(1, "vectors end inside a program");
            end
            if (word != "E" && failures < 12) $fatal(1, "end of program %0d expected, not %s", programs, word);
            if (fault || resting) begin            // it must stay stopped or idle, without any access
                closing = 1'b0;
                repeat ($urandom_range(40)) @(negedge clk);
                check(resting ? idle : stopped, "goes on after a stop");
            end
        end
        $display("%0d programs, %0d instructions, %0d accesses, %0d known answers, %0d retries of locks, %0d clocks, %0d checks, %0d failures",
                 programs, instructions, accesses, answers, retries, clocks, checks, failures);
        if (failures == 0 && instructions > 1000 && answers > 10 && retries > 30 && $feof(file) != 0) $display("TEST PASSED");
        else $display("TEST FAILED");
        $finish;
    end
endmodule
