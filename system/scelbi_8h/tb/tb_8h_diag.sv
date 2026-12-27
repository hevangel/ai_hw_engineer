// SCELBI-8H memory diagnostic from the 8H Users Manual (pp.21-27),
// transcribed in scripts/prepare_8h_image.py. The image encodes the page
// under test in the reset trampoline (the operator's front-panel H
// setting). A passing run halts on the 000 opcode at page 00 loc 034
// octal (0x001C) with the tested page filled with 377 octal; a failing
// run halts on the 377 opcode at loc 015 octal (0x000D), reached in the
// relocated subroutine copy at 0x0054 (pc_debug 0x0055). The +expect
// plusarg ("pass"/"fail") selects the outcome: "fail" runs the same
// diagnostic against page 0x10, which is beyond the 8H's 4 KiB, so the
// writes are ignored and the read-back check must fail-halt.
module tb_8h_diag;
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

    string mode = "pass";
    integer page = 1;
    integer guard, k, errors;
    logic [13:0] chk_addr;

    initial begin
        if (!$value$plusargs("expect=%s", mode)) mode = "pass";
        if (!$value$plusargs("page=%d", page)) page = 1;
        repeat (2) @(negedge clk);
        rst_n = 1;
        guard = 0;
        while (!halted && guard < 400_000_000) begin
            @(negedge clk);
            guard = guard + 1;
        end
        if (!halted) $fatal(1, "diagnostic did not halt within %0d clocks", guard);
        errors = 0;
        if (memory_bytes !== 4096) begin
            $display("FAIL: memory_bytes=%0d, expected 4096", memory_bytes);
            errors = errors + 1;
        end
        if (mode == "pass") begin
            // Success halt: HLT (000) at 0x001C; the core reports the
            // next PC, 0x001D, in pc_debug.
            if (pc !== 14'h001D) begin
                $display("FAIL: pass run halted at pc=%04x, expected 001d (HLT at 001c)", pc);
                errors = errors + 1;
            end
            // Every word of the tested page must hold 377 octal (0xFF):
            // the diagnostic's last act per location is storing all-ones.
            for (k = 0; k < 256; k = k + 1) begin
                chk_addr = page * 256 + k;
                if (dut.memory[chk_addr] !== 8'hFF) begin
                    $display("FAIL: tested page byte %0d at %04x is %02x, expected ff",
                             k, chk_addr, dut.memory[chk_addr]);
                    errors = errors + 1;
                    k = 256;
                end
            end
            if (dut.memory[14'h001C] !== 8'h00) begin
                $display("FAIL: success-halt byte at 001c is %02x, expected 00", dut.memory[14'h001C]);
                errors = errors + 1;
            end
        end else begin
            // Failure halt: the subroutine copy at 0x0047 falls through
            // to its STOP HLT (377) at 0x0054 -> pc_debug 0x0055. (The
            // copy's STOP, not the original at 0x000D, is reached because
            // CAL AGAIN was retargeted to the copy.)
            if (pc !== 14'h0055) begin
                $display("FAIL: fail run halted at pc=%04x, expected 0055 (copy STOP HLT at 0054)", pc);
                errors = errors + 1;
            end
        end
        if (errors != 0) $fatal(1, "%0d diagnostic checks failed", errors);
        $display("PASS: 8H memory diagnostic (%s) halted at pc=%04x after %0d instructions",
                 mode, pc, instruction_count);
        $finish;
    end
endmodule
