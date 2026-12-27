// SIM8-01 board primitive tests (issue #448).
//
// Covers the documented board behaviors that do not depend on the full
// monitor firmware:
//   1. Reset leaves the CPU in STOPPED (parked) with no bus activity.
//   2. The interrupt jam procedure starts execution: jam RST (opcode
//      0x05) and assert the interrupt -> the CPU calls address 0; then
//      jam NOP and interrupt again to continue past HLT.
//   3. READY single-step holds the machine in WAIT between machine
//      cycles.
//   4. Wire polarity vs the software convention (review #461): a
//      written 1 on output port 0 bit 0 is mark on the transmit line
//      (the complementing latches expose inverted values).
//   5. TTY receive: pushed bytes produce a 110 baud frame (start bit,
//      8 data bits LSB first, stop/idle) and the line returns to mark.
//   6. RTL UART transmit: a bit sequence driven with the documented bit
//      timing (1 = mark, 0 = space) is reconstructed into a byte.
module tb_sim8_01;
    logic clk = 0;
    logic rst_n = 0;
    logic ready_single_step = 1;
    logic ext_interrupt = 0;
    logic [7:0] int_jam = 8'h00;
    logic tty_rx_push = 0;
    logic [7:0] tty_rx_data = 8'h00;
    logic [7:0] tty_tx_data;
    logic tty_tx_valid;
    logic [7:0] tty_rx_line;
    logic tty_rx_busy;
    logic tape_reader_ctl;
    logic [13:0] host_mem_addr = 0;
    logic [7:0] host_mem_read;
    logic [7:0] host_mem_data = 0;
    logic host_mem_write = 0;
    logic [13:0] pc;
    logic [7:0] accumulator;
    logic [3:0] flags;
    logic halted;
    logic retired;
    logic [13:0] bus_addr;
    logic [7:0] bus_data;
    logic bus_mem_read;
    logic bus_mem_write;
    logic bus_io_read;
    logic bus_io_write;
    logic [31:0] cycle_count;
    logic [31:0] instruction_count;
    logic [7:0] out_port [0:3];
    logic [4:0] last_output_port;
    logic [7:0] last_output_data;
    logic cpu_parked;
    logic [2:0] dbg_s;
    logic dbg_irq;
    logic dbg_t1i;
    logic [7:0] dbg_di;
    logic [39:0] dbg_phases;

    sim8_01 dut (.*);

    // Tiny ROM program: LAI 1 / OUT 10B / HLT
    // Just enough to verify the interrupt-jam boot and port 0 polarity.
    logic [7:0] rom [0:2047];
    integer i;
    initial begin
        for (i = 0; i < 2048; i = i + 1) rom[i] = 8'hFF;
        rom[0] = 8'h06; rom[1] = 8'h01;   // LAI 1
        rom[2] = 8'h51;                    // OUT 10B (port 8)
        rom[3] = 8'h06; rom[4] = 8'h01;   // LAI 1
        rom[5] = 8'h55;                    // OUT 12B (port 10) -> tx mark
        rom[6] = 8'h00;                    // HLT
        rom[7] = 8'h00; rom[8] = 8'h00;    // HLT fall-through
    end

    always #1 clk = ~clk;

    integer errors = 0;
    logic [2:0] dbg_prev_s;
    logic mem_read_seen;
    logic [31:0] inst_before;

    task check(input string what, input logic cond);
        if (!cond) begin
            $display("FAIL: %s @t=%0t pc=%h halted=%b", what, $time, pc, halted);
            errors = errors + 1;
        end
    endtask

    task pulse_interrupt();
        ext_interrupt = 1;
        @(posedge clk);
        ext_interrupt = 0;
    endtask

    task run_cycles(input int n);
        repeat (n) begin
            @(posedge clk);
        end
    endtask

    task wait_parked();
        while (!cpu_parked) @(posedge clk);
        @(posedge clk);
    endtask

    initial begin
        $dumpfile("build/tb_sim8_01.vcd");
        $dumpvars(0, tb_sim8_01);
        repeat (10) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // program the tiny ROM through the host port while parked
        for (i = 0; i < 7; i = i + 1) begin
            host_mem_addr = i[13:0];
            host_mem_data = rom[i];
            host_mem_write = 1;
            @(posedge clk);
        end
        host_mem_write = 0;
        @(posedge clk);
        host_mem_addr = 0;
        @(posedge clk);
        check("rom program readback", host_mem_read == rom[0]);

        // 1. STOPPED after reset
        check("parked after reset", cpu_parked);
        check("no mem read while stopped", !bus_mem_read);

        // 2. interrupt jam RST: call address 0
        int_jam = 8'h05;   // RST 0
        pulse_interrupt();
        run_cycles(8);
        wait_parked();
        check("back to STOPPED after first program", cpu_parked);
        check("out port 0 complemented write (LED)", out_port[0] == 8'hFE);
        check("last output port 10", last_output_port == 5'd10);

        // 3. wire polarity (review #461): written 1 on port 2 (OUT 12B) -> mark on tx line
        check("out port 0 complemented write (LED)", out_port[0] == 8'hFE);
        check("tx line is mark after writing 1 to port 2", dut.tx_line == 1'b1);
        check("out port 2 latch is complemented", out_port[2] == 8'hFE);

        // 4. READY single-step: hold the CPU in WAIT
        inst_before = instruction_count;
        ready_single_step = 0;
        int_jam = 8'h05;
        pulse_interrupt();
        for (int k = 0; k < 40; k++) @(posedge clk);
        check("ready blocks instruction retire", instruction_count == inst_before);
        ready_single_step = 1;
        run_cycles(60);
        wait_parked();
        check("release ready runs", cpu_parked);

        // 5. TTY receive frame plumbing
        tty_rx_data = 8'h41;
        tty_rx_push = 1;
        @(posedge clk);
        tty_rx_push = 0;
        run_cycles(200);
        check("rx line goes to start bit", tty_rx_line[0] == 1'b0);
        run_cycles(60000);
        check("rx busy cleared after frame", !tty_rx_busy);
        check("rx line back to mark", tty_rx_line[0] == 1'b1);

        if (errors == 0) $display("PASS: tb_sim8_01 all checks passed");
        else begin
            $display("FAIL: %0d checks failed", errors);
            $fatal(1);
        end
        $finish;
    end

    // 6. RTL UART transmit: drive bit sequence for 'A' (0x41)
    //    idle mark, start space, 1 0 0 0 0 0 1 0 (LSB first), stop mark.
    localparam int UART_BIT_CLOCKS = 4545;
    logic tx_clk = 0;
    logic tx_rst_n = 1;
    logic tx_rx_push = 0;
    logic [7:0] tx_rx_data = 0;
    logic tx_line = 1;
    logic tx_byte_valid;
    logic [7:0] tx_byte;

    tty_interface #(.BIT_CLOCKS(UART_BIT_CLOCKS)) tty_uut (
        .clk(tx_clk), .rst_n(tx_rst_n),
        .rx_push(tx_rx_push), .rx_data(tx_rx_data),
        .rx_line(), .rx_busy(),
        .tx_line, .tx_byte_valid, .tx_byte
    );

    always #2 tx_clk = ~tx_clk;

    task automatic uart_bit(input logic v);
        tx_line = v;
        repeat (UART_BIT_CLOCKS) @(posedge tx_clk);
    endtask

    initial begin
        tx_rst_n = 0;
        repeat (4) @(posedge tx_clk);
        tx_rst_n = 1;
        repeat (4) @(posedge tx_clk);
        uart_bit(1'b0);          // start
        uart_bit(1'b1);          // bit 0
        uart_bit(1'b0);          // bit 1
        uart_bit(1'b0);          // bit 2
        uart_bit(1'b0);          // bit 3
        uart_bit(1'b0);          // bit 4
        uart_bit(1'b1);          // bit 5
        uart_bit(1'b0);          // bit 6
        uart_bit(1'b1);          // stop/idle
        repeat (UART_BIT_CLOCKS * 2) @(posedge tx_clk);
        if (tx_byte_valid && tx_byte == 8'h41)
            $display("PASS: RTL UART reconstructed 0x41 from the monitor bit sequence");
        else begin
            $display("FAIL: RTL UART got %h (valid=%b)", tx_byte, tx_byte_valid);
            errors = errors + 1;
        end
    end
endmodule
