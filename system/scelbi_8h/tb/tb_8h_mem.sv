// 8H memory-boundary test: the 4 KiB profile must not expose the 8B's
// upper 12 KiB. A small 8008 loader (through the host memory port, the
// same interface the front panel uses) stores to the last 8H byte
// (0x0FFF), then attempts a store to 0x1000 (first 8B-only byte) and a
// read back from 0x1000 into 0x0FFE. Checks: 0x0FFF holds the stored
// value, the CPU read at 0x1000 returns 0 (so 0x0FFE becomes 0, not the
// 0x77 preloaded there), the host read at 0x1000 returns 0, a host poke
// at 0x1000 is ignored, and address 0 was not aliased by wrapping.
module tb_8h_mem;
    localparam [7:0] OP_LHI = 8'h2E, OP_LLI = 8'h36, OP_LAI = 8'h06,
                     OP_LAM = 8'hC7, OP_LMM = 8'hF8, OP_JMP = 8'h44,
                     OP_HLT = 8'h00;

    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0;
    logic cpu_enable = 0;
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

    integer guard, errors, i;
    reg [7:0] prog [0:31];

    task automatic host_poke(input [13:0] addr, input [7:0] data);
        begin
            @(negedge clk);
            host_mem_addr = addr;
            host_mem_data = data;
            host_mem_write = 1;
            @(negedge clk);
            host_mem_write = 0;
            @(negedge clk);
        end
    endtask

    // host_mem_read is a combinational assign off host_mem_addr; sample
    // it on a later clock edge than the address change.
    task automatic host_peek(input [13:0] addr, output [7:0] value);
        begin
            @(negedge clk);
            host_mem_addr = addr;
            @(negedge clk);
            value = host_mem_read;
        end
    endtask

    task automatic check(input [13:0] addr, input [7:0] expected, input string what);
        reg [7:0] got;
        begin
            host_peek(addr, got);
            if (got !== expected) begin
                $display("FAIL: %0s at %04x: got %02x expected %02x", what, addr, got, expected);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;
        // Loader at 0x0200; JMP 0x0200 at address 0 (reset vector).
        prog[0]  = OP_LHI; prog[1]  = 8'h0F;
        prog[2]  = OP_LLI; prog[3]  = 8'hFF;   // HL = 0x0FFF (last 8H byte)
        prog[4]  = OP_LAI; prog[5]  = 8'hA5;
        prog[6]  = OP_LMM;                      // [0x0FFF] = A5
        prog[7]  = OP_LHI; prog[8]  = 8'h10;
        prog[9]  = OP_LLI; prog[10] = 8'h00;   // HL = 0x1000 (first 8B byte)
        prog[11] = OP_LAI; prog[12] = 8'h5A;
        prog[13] = OP_LMM;                      // [0x1000] = 5A (must be ignored)
        prog[14] = OP_LAM;                      // A = [0x1000] (must read 0)
        prog[15] = OP_LHI; prog[16] = 8'h0F;
        prog[17] = OP_LLI; prog[18] = 8'hFE;   // HL = 0x0FFE
        prog[19] = OP_LMM;                      // [0x0FFE] = A (0)
        prog[20] = OP_HLT;
        repeat (2) @(negedge clk);
        rst_n = 1;
        for (i = 0; i < 21; i = i + 1) host_poke(14'h0200 + i[13:0], prog[i]);
        host_poke(14'h0000, OP_JMP);
        host_poke(14'h0001, 8'h00);
        host_poke(14'h0002, 8'h02);
        host_poke(14'h0FFE, 8'h77);            // sentinel the CPU readback must overwrite with 0
        cpu_enable = 1;
        guard = 0;
        while (!halted && guard < 2_000_000) begin
            @(negedge clk);
            guard = guard + 1;
        end
        if (!halted) $fatal(1, "loader did not halt");
        cpu_enable = 0;
        repeat (4) @(negedge clk);
        check(14'h0FFF, 8'hA5, "store to last 8H byte");
        check(14'h0FFE, 8'h00, "CPU read at 0x1000 returned 0 into 0x0FFE");
        check(14'h1000, 8'h00, "host read at 0x1000");
        check(14'h0000, OP_JMP, "no wraparound alias onto address 0");
        host_poke(14'h1000, 8'hFF);
        check(14'h1000, 8'h00, "host poke at 0x1000 ignored");
        if (memory_bytes !== 4096) begin
            $display("FAIL: memory_bytes=%0d, expected 4096", memory_bytes);
            errors = errors + 1;
        end
        if (errors != 0) $fatal(1, "%0d memory-boundary checks failed", errors);
        $display("PASS: 8H 4 KiB boundary enforced (0x0FFF stored, 0x1000 reads 0 / ignores writes, %0d instructions)",
                 instruction_count);
        $finish;
    end
endmodule
