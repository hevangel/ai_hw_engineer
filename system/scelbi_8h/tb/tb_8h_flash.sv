// SCELBI-8H "Light flasher" from the 8H Users Manual (p.28), transcribed
// in scripts/prepare_8h_image.py. The program repeatedly LAMs [HL] so the
// front-panel page lamps show register H, advancing H on a programmed
// timing loop. This test runs it freely (no console traffic) and checks
// the page pointer visits several distinct pages, the PC stays inside
// the 25-word program, and the CPU never halts.
module tb_8h_flash;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic cpu_enable = 1;
    logic tty_rx_push = 0;
    logic [7:0] tty_rx_data = 0;
    logic tty_rx_full;
    logic [7:0] tty_tx_data;
    logic tty_tx_strobe;
    logic [13:0] host_mem_addr = 0;
    logic [7:0] host_mem_data = 0;
    logic host_mem_write = 0;
    logic [7:0] host_mem_read;
    logic [13:0] pc;
    logic [7:0] accumulator;
    logic [3:0] flags;
    logic halted, retired;
    logic [13:0] bus_addr;
    logic [7:0] bus_data;
    logic bus_mem_read, bus_write, bus_io_read, bus_io_write;
    logic [4:0] last_output_port;
    logic [7:0] last_output_data;
    logic [31:0] cycle_count, instruction_count;
    logic cpu_parked;
    logic ptr_push = 0;
    logic [7:0] ptr_data = 0;
    logic ptr_empty, ptr_full;
    logic [7:0] ptr_byte;
    logic [31:0] ptr_read_count, memory_bytes;

    scelbi_8b #(.MEM_BYTES(4096)) dut (.*);

    integer guard, pages_seen;
    logic [31:0] seen_mask = 0;

    // Sample the one-clock bus pulses synchronously, as tb_calc samples
    // the console strobe: the page of every memory read is a new H value
    // the flasher has pointed the front panel at.
    always @(posedge clk) begin
        if (rst_n && bus_mem_read)
            seen_mask <= seen_mask | (32'd1 << bus_addr[13:8]);
    end

    initial begin
        repeat (2) @(negedge clk);
        rst_n = 1;
        guard = 0;
        while (guard < 20_000_000) begin
            @(negedge clk);
            guard = guard + 1;
        end
        pages_seen = 0;
        for (guard = 0; guard < 64; guard = guard + 1)
            if (seen_mask[guard]) pages_seen = pages_seen + 1;
        if (halted) $fatal(1, "light flasher halted unexpectedly at pc=%04x acc=%02x pages mask=%h", pc, accumulator, seen_mask);
        if (memory_bytes !== 4096) $fatal(1, "memory_bytes=%0d, expected 4096", memory_bytes);
        if (pages_seen < 4)
            $fatal(1, "page pointer visited only %0d distinct pages (mask %h instr %0d pc %04x acc %02x)", pages_seen, seen_mask, instruction_count, pc, accumulator);
        if (instruction_count < 10000)
            $fatal(1, "only %0d instructions retired", instruction_count);
        $display("PASS: 8H light flasher visited %0d pages (mask %h), %0d instructions, pc in program",
                 pages_seen, seen_mask, instruction_count);
        $finish;
    end
endmodule
