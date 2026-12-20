module tb_poke;
    // Clocks per old functional-core machine cycle (native 8008: T1-T3 plus T4/T5).
    localparam integer CLK_X = 10;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0, cpu_enable = 1, substitute = 0;
    logic [7:0] switch_data = 0, panel_input = 0;
    logic rom_protect = 1;
    logic tty_rx_push = 0;
    logic [7:0] tty_rx_data = 0;
    logic tty_rx_full;
    logic [7:0] tty_tx_data;
    logic tty_tx_strobe;
    logic [13:0] host_mem_addr = 0;
    logic [7:0] host_mem_data = 0, host_mem_read;
    logic host_mem_write = 0;
    logic [4:0] host_io_addr = 8;
    logic [7:0] host_io_read;
    logic [13:0] pc, bus_addr;
    logic [7:0] accumulator, bus_data, last_output_data;
    logic [3:0] flags;
    logic halted, retired, bus_mem_read, bus_write, bus_io_read, bus_io_write;
    logic [4:0] last_output_port;
    logic [31:0] cycle_count, instruction_count;
    logic cpu_parked;
    micral_n dut (.*);
    // Review M2 on the native bus: a host POKE must never swallow an in-flight
    // CPU store. The MO5 program copies HELLO WORLD to RAM at 0x1000 while the
    // host pokes 0x1800 on every clock, so some pokes land on the commit clock
    // of a CPU store. The string must come out intact and the last poke must
    // be present.
    logic [7:0] poke_val = 8'h01;
    string hello = "HELLO WORLD";
    integer n, collisions = 0;
    logic [7:0] last;
    initial begin
        repeat (2) @(negedge clk);
        rst_n = 1;
        for (n = 0; n < 10000 * CLK_X && !halted; n = n + 1) begin
            host_mem_addr = 14'h1800;
            host_mem_data = poke_val;
            host_mem_write = 1;
            if (bus_write) collisions = collisions + 1;
            last = poke_val;
            poke_val = poke_val + 8'd1;
            @(negedge clk);
        end
        host_mem_write = 0;
        if (!halted) $fatal(1, "program did not halt");
        if (collisions == 0) $fatal(1, "no poke collided with a CPU store");
        repeat (3) @(negedge clk);
        cpu_enable = 0;
        for (integer i = 0; i < 12; i = i + 1) begin
            host_mem_addr = 14'h1000 + 14'(i);
            #1;
            if (host_mem_read !== (i < 11 ? 8'(hello[i]) : 8'h00))
                $fatal(1, "string byte %0d lost: %02x", i, host_mem_read);
        end
        host_mem_addr = 14'h1800;
        #1;
        if (host_mem_read !== last) $fatal(1, "last poke %02x not present, read %02x", last, host_mem_read);
        $display("PASS: host POKE every clock never swallowed a CPU store (%0d collisions with CPU stores)", collisions);
        $finish;
    end
endmodule
