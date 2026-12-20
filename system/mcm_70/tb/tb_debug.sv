// Scratch debug bench (not part of the regression set).
module tb_debug;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic start_key = 0;
    logic cpu_enable = 1;
    logic key_push = 0;
    logic [7:0] key_code = 0;
    logic key_full, key_empty;
    logic host_mem_write = 0;
    logic [13:0] host_mem_addr = 0;
    logic [7:0] host_mem_data = 0;
    logic [7:0] host_mem_read;
    logic printer_strobe;
    logic [7:0] printer_data;
    logic tape0_loaded = 0, tape1_loaded = 0;
    logic tape0_host_write = 0, tape1_host_write = 0;
    logic [13:0] tape0_host_addr = 0, tape1_host_addr = 0;
    logic [7:0] tape0_host_data = 0, tape1_host_data = 0;
    logic [7:0] tape0_host_read, tape1_host_read;
    logic [7:0] tape0_status, tape1_status;
    logic [13:0] tape0_head, tape1_head;
    logic [13:0] pc;
    logic [7:0] accumulator;
    logic [3:0] flags;
    logic halted, retired;
    logic [13:0] bus_addr;
    logic [7:0] bus_data;
    logic bus_mem_read, bus_write, bus_io_read, bus_io_write;
    logic [4:0] io_port;
    logic [3:0] rom_bank;
    logic [7:0] selected_device;
    logic [1775:0] display;
    logic [31:0] instruction_count, cycle_count;
    logic machine_on, cpu_parked;

    mcm_70 dut (.*);

    integer i;
    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (4) @(negedge clk);
        start_key = 1;
        @(negedge clk);
        start_key = 0;
        for (i = 0; i < 900000; i = i + 1) begin
            @(negedge clk);
            if (retired && i % 100 == 0) $display("MARK %0d", i);
            if (retired) $display("%0d op=%02X %04X %02X %d%d%d%d %d io=%0d rd=%0d wr=%0d data=%02X halted=%0d on=%0d", i, dut.cpu.cpu.core.op, pc, accumulator, flags[3], flags[2], flags[1], flags[0], rom_bank, io_port, bus_io_read, bus_io_write, bus_data, halted, machine_on);
            else if (retired) ;
        end
        $finish(0);
    end
endmodule
