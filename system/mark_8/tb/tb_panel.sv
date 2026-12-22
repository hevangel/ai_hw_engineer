// Mark-8 front-panel, memory, I/O and interrupt tests.
//
// Covers the article's manual controls (LAH/LAL/DEPOSIT/EXAMINE and their
// address auto-increment), the memory-board decode, input/output ports and
// the switch-register interrupt instruction port.
`timescale 1ns/1ps
module tb_panel;
    logic clk = 0;
    always #5 clk = ~clk;

    logic rst_n = 0;
    logic [7:0] sr = 0;
    logic run = 0, jam = 1;
    logic lah = 0, lal = 0, deposit = 0, examine = 0, interrupt = 0, step = 0, init = 0;
    logic [7:0] in_port0 = 0, in_port1 = 0;
    logic [13:0] host_mem_addr = 0;
    logic [7:0] host_mem_data = 0;
    logic host_mem_write = 0;
    logic [7:0] host_mem_read;
    logic [7:0] led_hi, led_lo, led_mem, led_out0;
    logic [7:0] out0, out1, out2, out3, out4, out5, out6;
    logic [4:0] last_output_port;
    logic [7:0] last_output_data;
    logic [13:0] pc;
    logic [7:0] accumulator;
    logic [3:0] flags;
    logic halted, parked, retired;
    logic [31:0] cycle_count, instruction_count;

    mark8 dut (
        .clk, .rst_n, .sr, .run, .jam, .lah, .lal, .deposit, .examine,
        .int_btn(interrupt), .step, .init, .in_port0, .in_port1,
        .host_mem_addr, .host_mem_data, .host_mem_write, .host_mem_read,
        .led_hi, .led_lo, .led_mem, .led_out0,
        .out_latch0(out0), .out_latch1(out1), .out_latch2(out2),
        .out_latch3(out3), .out_latch4(out4), .out_latch5(out5),
        .out_latch6(out6),
        .last_output_port, .last_output_data,
        .pc, .accumulator, .flags, .halted, .parked, .retired,
        .cycle_count, .instruction_count
    );

    int errors = 0;
    int int_entries = 0;

    // Count entries into the 8008 interrupt (T1I) state.
    always @(posedge clk)
        if (dut.s == 3'b110 && dut.sync) int_entries++;

    task automatic tick(input int n = 1);
        repeat (n) @(posedge clk);
        #1;
    endtask

    task automatic check8(input [7:0] got, input [7:0] want, input string what);
        if (got !== want) begin
            $display("FAIL: %s: got %02h want %02h", what, got, want);
            errors++;
        end
    endtask

    task automatic check14(input [13:0] got, input [13:0] want, input string what);
        if (got !== want) begin
            $display("FAIL: %s: got %04h want %04h", what, got, want);
            errors++;
        end
    endtask

    task automatic check_true(input bit cond, input string what);
        if (!cond) begin
            $display("FAIL: %s", what);
            errors++;
        end
    endtask

    task automatic pulse_lah;
        @(negedge clk); lah = 1; @(negedge clk); lah = 0;
    endtask
    task automatic pulse_lal;
        @(negedge clk); lal = 1; @(negedge clk); lal = 0;
    endtask
    task automatic pulse_deposit;
        @(negedge clk); deposit = 1; @(negedge clk); deposit = 0;
    endtask
    task automatic pulse_examine;
        @(negedge clk); examine = 1; @(negedge clk); examine = 0;
    endtask
    task automatic pulse_interrupt;
        @(negedge clk); interrupt = 1; @(negedge clk); interrupt = 0;
    endtask
    task automatic pulse_step;
        @(negedge clk); step = 1; @(negedge clk); step = 0;
    endtask
    // Press SINGLE STEP and wait for the machine cycle to commit.
    task automatic step_one_cycle;
        logic [31:0] cyc_before;
        cyc_before = cycle_count;
        pulse_step();
        for (int i = 0; i < 32 && cycle_count == cyc_before; i++) tick();
    endtask
    task automatic pulse_init;
        @(negedge clk); init = 1; tick(2); @(negedge clk); init = 0;
    endtask

    task automatic host_poke(input [13:0] a, input [7:0] v);
        @(negedge clk); host_mem_addr = a; host_mem_data = v; host_mem_write = 1;
        @(negedge clk); host_mem_write = 0;
    endtask

    task automatic check_mem(input [13:0] a, input [7:0] want, input string what);
        host_mem_addr = a;
        #1;
        check8(host_mem_read, want, what);
    endtask

    task automatic wait_halted(input int max_ticks, input string what);
        bit seen = 0;
        for (int i = 0; i < max_ticks; i++) begin
            tick();
            if (halted) begin seen = 1; break; end
        end
        if (!seen) begin
            $display("FAIL: %s: CPU did not halt in %0d clocks", what, max_ticks);
            errors++;
        end
    endtask

    // After an interrupt the CPU must leave the halt state, run, and halt
    // again (the test program re-halts).
    task automatic wait_restart_halted(input int max_ticks, input string what);
        bit left = 0, seen = 0;
        for (int i = 0; i < max_ticks; i++) begin
            tick();
            if (!halted) left = 1;
            if (left && halted) begin seen = 1; break; end
        end
        if (!seen) begin
            $display("FAIL: %s: CPU did not restart and halt in %0d clocks",
                     what, max_ticks);
            errors++;
        end
    endtask

    initial begin
        // Reset the whole machine.
        tick(4);
        rst_n = 1;
        tick(2);

        // ---------------------------------------------------------------
        // 1. Manual address load, DEPOSIT and EXAMINE with auto-increment.
        // ---------------------------------------------------------------
        jam = 1; run = 0;
        sr = 8'h02; pulse_lah();
        sr = 8'h12; pulse_lal();
        check8(led_hi, 8'h02, "HI latch after LAH");
        check8(led_lo, 8'h12, "LO latch after LAL");

        sr = 8'hAA; pulse_deposit();
        check_mem(14'h0212, 8'hAA, "DEPOSIT wrote 0212");
        check8(led_hi, 8'h02, "HI after deposit increment");
        check8(led_lo, 8'h13, "LO after deposit increment");

        pulse_examine();
        check8(led_hi, 8'h02, "HI after examine increment");
        check8(led_lo, 8'h14, "LO after examine increment");
        check_mem(14'h0212, 8'hAA, "EXAMINE did not alter 0212");

        sr = 8'h55; pulse_deposit();
        check_mem(14'h0214, 8'h55, "DEPOSIT wrote 0214");
        check8(led_lo, 8'h15, "LO after second deposit");

        // A deposit outside JAM/STEP mode must be ignored.
        jam = 0;
        sr = 8'h3C; pulse_deposit();
        check_mem(14'h0215, 8'h00, "DEPOSIT ignored outside JAM+STEP");
        jam = 1;

        // ---------------------------------------------------------------
        // 2. Memory-board decode: 4 KiB mapped, above that unmapped.
        // ---------------------------------------------------------------
        host_poke(14'h0FFF, 8'h5A);
        check_mem(14'h0FFF, 8'h5A, "top of board 4");
        host_poke(14'h1000, 8'h77);
        check_mem(14'h1000, 8'h00, "unmapped 1000 reads 0");

        // ---------------------------------------------------------------
        // 3. Article's I/O + HALT program, run and restarted by interrupt.
        // ---------------------------------------------------------------
        // 000: INP 0 (101 octal)   001: OUT 8 / panel port 0 (121 octal)
        // 002: HLT                 003: JMP 000
        host_poke(14'h0000, 8'h41);
        host_poke(14'h0001, 8'h51);
        host_poke(14'h0002, 8'h00);
        host_poke(14'h0003, 8'h44);
        host_poke(14'h0004, 8'h00);
        host_poke(14'h0005, 8'h00);

        in_port0 = 8'h5A;
        in_port1 = 8'h3C;
        run = 0; pulse_init();
        jam = 0; run = 1;
        wait_halted(4000, "I/O program");
        check8(led_out0, 8'h5A, "OUT 8 latched INP 0");
        check8(last_output_data, 8'h5A, "last output data");
        check_true(last_output_port == 5'd8, "last output port is 8");

        // Restart from the halt with RST 0 (005 octal) on the switch register.
        in_port0 = 8'hA5;
        sr = 8'h05;
        pulse_interrupt();
        wait_restart_halted(4000, "I/O program after interrupt");
        check_true(int_entries == 1, "exactly one interrupt cycle");
        check8(led_out0, 8'hA5, "interrupt restarted program with new input");

        // ---------------------------------------------------------------
        // 3b. Undecoded OUT codes must not alias onto latch A.
        // ---------------------------------------------------------------
        // 000: INP 0   001: OUT 16 (061 octal)   002: HLT
        // Port 16 has io_port[2:0] == 0, which a 3-bit fold would map to
        // latch A. The 7442 decodes only codes 1-7, so latch A must keep the
        // value written by the previous program.
        host_poke(14'h0000, 8'h41);
        host_poke(14'h0001, 8'h61);
        host_poke(14'h0002, 8'h00);
        host_poke(14'h0003, 8'h00);
        in_port0 = 8'hFF;
        run = 0; pulse_init();
        run = 1;
        for (int i = 0; i < 32 && halted; i++) tick(); // leave the old halt
        wait_halted(4000, "undecoded OUT program");
        check8(led_out0, 8'hA5, "OUT 16 leaves latch A unchanged");
        check_true(last_output_port == 5'd8, "OUT 16 is not a latch write");

        // A step request while the CPU is STOPPED can never complete and
        // must not stay pending (it would run a cycle after the next INIT).
        run = 0;
        pulse_step();
        tick(2);
        check_true(!dut.step_pending, "step request cleared while CPU stopped");

        // ---------------------------------------------------------------
        // 4. Single step: one machine cycle per press, cycle count +1.
        // ---------------------------------------------------------------
        // Counter loop: 000: INB  001: LAB  002: OUT 8  003: JMP 000
        host_poke(14'h0000, 8'h08);
        host_poke(14'h0001, 8'hC1);
        host_poke(14'h0002, 8'h51);
        host_poke(14'h0003, 8'h44);
        host_poke(14'h0004, 8'h00);
        host_poke(14'h0005, 8'h00);

        run = 0; pulse_init();
        jam = 1; sr = 8'h00; pulse_lah(); pulse_lal();
        jam = 0; // run/step the program in INTERRUPT mode, as the article says
        for (int i = 0; i < 24; i++) begin
            logic [31:0] cyc_before;
            cyc_before = cycle_count;
            step_one_cycle();
            if (cycle_count !== cyc_before + 32'd1) begin
                $display("FAIL: step %0d advanced %0d cycles", i,
                         cycle_count - cyc_before);
                errors++;
            end
        end
        check_true(instruction_count > 0, "single step retired instructions");
        check_true(out0 != 8'h00, "counter program drove output port 0");

        // ---------------------------------------------------------------
        // 5. Manual JMP test program: 104 000 000 at 000.
        // ---------------------------------------------------------------
        host_poke(14'h0000, 8'h44);
        host_poke(14'h0001, 8'h00);
        host_poke(14'h0002, 8'h00);
        run = 0; pulse_init();
        jam = 0; run = 1;
        tick(200);
        check_true(instruction_count > 10, "JMP 0 loop executed");
        check_true(pc < 14'h0004, "JMP 0 stayed in low memory");

        if (errors == 0) $display("MARK-8 PANEL TESTS PASSED");
        else $fatal(1, "MARK-8 PANEL TESTS FAILED: %0d error(s)", errors);
        $finish;
    end
endmodule
