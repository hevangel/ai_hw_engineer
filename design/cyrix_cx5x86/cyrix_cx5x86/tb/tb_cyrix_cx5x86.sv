// Runs a program image on the 5x86. The program reports through I/O ports:
//   F4h  exit code (0 passes)         E9h  dump one dword to stdout
//   F0h  snoop with invalidate        F8h  set / read the backing-memory window
//   FCh  write backing memory, as a DMA device would
//   ECh  interrupt every N clocks (0 stops)
`timescale 1ns/1ps
module tb_cyrix_cx5x86;
    localparam int WORDS = 1 << 18;          // 1 MB of RAM, ROM aliased at the top

    logic clk = 0, rst_n = 0;
    always #5 clk = !clk;

    logic snoop_valid, snoop_done, hitm, mem_valid, mem_write, mem_ready, mem_copy_back;
    logic mem_fill_first, mem_fill_follow, mem_fill_last, mem_cacheable;
    logic [31:4] snoop_addr;
    logic [31:2] mem_addr;
    logic [3:0] mem_be, branch_events;
    logic [31:0] mem_wdata, mem_rdata, io_wdata, io_rdata, retire_ip, eip, eflags, cr0;
    logic io_valid, io_write, io_ready, irq_request, irq_ready, intr, retire, halted, unsupported;
    logic [15:0] io_port, cs;
    logic [2:0] io_size;
    logic [255:0] registers;

    cyrix_cx5x86 dut (
        .clk, .rst_n, .clkmul(1'b0), .flush_n(1'b1),
        .snoop_valid, .snoop_addr, .snoop_invalidate(1'b1), .snoop_done, .hitm,
        .mem_valid, .mem_fill_first, .mem_fill_follow, .mem_fill_last, .mem_copy_back, .mem_addr,
        .mem_write, .mem_be, .mem_wdata, .mem_lock(), .mem_ready, .mem_rdata, .mem_cacheable,
        .io_valid, .io_write, .io_port, .io_size, .io_wdata, .io_ready, .io_rdata,
        .intr, .irq_request, .irq_ready, .irq_vector(8'h40), .ferr_n(), .ignne_n(1'b1),
        .retire, .retire_ip, .halted, .unsupported, .agi_stall(), .branch_events,
        .eip, .cs, .eflags, .cr0, .registers
    );

    logic [31:0] ram [WORDS];
    logic [31:0] window;
    int cycles, retired, predicted, mispredicted, missed, reused, copy_backs, interrupts, period, tick;
    int wait_left, max_wait, seed;
    logic [31:0] noise;
    string image;

    function automatic int index_of(input logic [31:2] address);
        return int'(address[19:2]);
    endfunction

    assign mem_ready = mem_valid && wait_left == 0;
    assign mem_rdata = ram[index_of(mem_addr)];
    assign mem_cacheable = 1'b1;
    assign irq_ready = irq_request;

    assign snoop_addr = io_wdata[31:4];
    assign snoop_valid = io_valid && io_write && io_port == 16'h00f0;
    assign io_ready = io_valid && (io_port != 16'h00f0 || snoop_done);
    assign io_rdata = io_port == 16'h00f8 ? ram[window[19:2]] : '0;

    initial begin
        if (!$value$plusargs("image=%s", image)) $fatal(1, "no +image");
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("wait=%d", max_wait)) max_wait = 3;
        for (int i = 0; i < WORDS; i++) ram[i] = '0;
        $readmemh(image, ram);
        repeat (4) @(posedge clk);
        @(negedge clk) rst_n = 1;
        repeat (20_000_000) @(posedge clk);
        $fatal(1, "timeout at eip %h", eip);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cycles <= 0;
            period <= 0;
            tick <= 0;
            intr <= 0;
            window <= '0;
            wait_left <= 0;
            noise <= 32'(seed);
        end else begin
            cycles <= cycles + 1;
            retired <= retired + int'(retire);
            predicted <= predicted + int'(branch_events[0]);
            mispredicted <= mispredicted + int'(branch_events[1]);
            missed <= missed + int'(branch_events[2]);
            reused <= reused + int'(branch_events[3]);
            if (mem_ready) begin
                copy_backs <= copy_backs + int'(mem_copy_back);
                if (mem_write)
                    for (int lane = 0; lane < 4; lane++)
                        if (mem_be[lane]) ram[index_of(mem_addr)][8*lane +: 8] <= mem_wdata[8*lane +: 8];
                wait_left <= max_wait == 0 ? 0 : int'(noise[23:16] % 8'(max_wait + 1));
                noise <= noise * 32'd1664525 + 32'd1013904223;
            end else if (mem_valid && wait_left != 0) wait_left <= wait_left - 1;

            if (period != 0) begin
                tick <= tick + 1;
                if (tick >= period) begin
                    intr <= 1;
                    tick <= 0;
                end
            end
            if (irq_request && irq_ready) begin
                intr <= 0;
                interrupts <= interrupts + 1;
            end

            if (io_valid && io_ready && io_write) begin
                case (io_port)
                    16'h00e9: $display("OUT %h", io_wdata);
                    16'h00ec: begin period <= int'(io_wdata); tick <= 0; if (io_wdata == 0) intr <= 0; end
                    16'h00f8: window <= io_wdata;
                    16'h00fc: ram[window[19:2]] <= io_wdata;
                    16'h00f4: begin
                        $display("STATS cycles=%0d retired=%0d predicted=%0d mispredicted=%0d missed=%0d reused=%0d copybacks=%0d interrupts=%0d",
                                 cycles, retired, predicted, mispredicted, missed, reused, copy_backs, interrupts);
                        if (io_wdata == 0) begin
                            $display("EXIT 0");
                            $finish;
                        end else $fatal(1, "program failed check %0d (eip %h)", io_wdata, eip);
                    end
                    default: ;
                endcase
            end
            if (retire && $test$plusargs("trace")) $display("T %h", retire_ip);
            if (mem_ready && mem_write && $test$plusargs("bus")) $display("W %h %h %b cb=%b", {mem_addr, 2'b00}, mem_wdata, mem_be, mem_copy_back);
            if (io_valid && io_ready && $test$plusargs("bus")) $display("IO %h %b %h %h", io_port, io_write, io_wdata, io_rdata);
            if (unsupported) $fatal(1, "unsupported instruction at %h", eip);
            if (halted && !intr && period == 0) $fatal(1, "halted at %h", eip);
        end
    end
endmodule
