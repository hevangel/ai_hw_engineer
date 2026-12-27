// Numeric error delivery and x87 pointers, run by tb/fpu_rom.s.
module tb_i486_fpu;
    logic clk = 0, rst_n = 0;
    logic mem_valid, mem_write;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic halted, unsupported, retire;
    logic [31:0] retire_ip;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] io_wdata;    // only the low byte of an byte output is driven
    /* verilator lint_on UNUSEDSIGNAL */
    logic io_valid, io_write;
    logic [15:0] io_port;
    logic [2:0] io_size;
    logic irq_request, ferr_n, ignne_n, route_error;
    logic [7:0] rom [4096];
    logic [31:0] ram [4096];
    int held_cycles, interrupts;

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx_cached dut (
        .clk, .rst_n, .flush_l1(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
        .mem_valid, .mem_addr, .mem_be, .mem_write, .mem_wdata,
        .mem_rdata, .mem_ready(mem_valid), .mem_cacheable(1'b0),
        .mem_lock(), .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(),
        .io_valid, .io_port, .io_size, .io_write, .io_wdata,
        .io_ready(io_valid), .io_rdata('0), .retire, .retire_ip, .halted, .unsupported,
        .eip(), .eflags(), .cr0(), .cs(), .registers(), .agi_stall(),
        .intr(route_error && !ferr_n && held_cycles >= 20), .irq_request,
        .irq_ready(irq_request), .irq_vector(8'h75), .ferr_n, .ignne_n
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ignne_n <= 1'b1;
            route_error <= 1'b0;
            held_cycles <= 0;
            interrupts <= 0;
        end else begin
            if (io_valid) begin
                assert (io_write && io_port == 16'h90 && io_size == 1 && io_wdata[7:2] == 0)
                    else $fatal(1, "unexpected I/O access");
                {route_error, ignne_n} <= io_wdata[1:0];
            end
            held_cycles <= ferr_n ? 0 : held_cycles + 1;
            if (irq_request) interrupts <= interrupts + 1;
        end
        if (rst_n && mem_valid && mem_write) begin
            assert (mem_addr[31:14] == 0) else $fatal(1, "write outside RAM at %h", {mem_addr, 2'b0});
            for (int lane = 0; lane < 4; lane++)
                if (mem_be[lane]) ram[mem_addr[13:2]][8*lane +: 8] <= mem_wdata[8*lane +: 8];
        end
    end

    always_comb begin
        mem_rdata = '0;
        case (mem_addr)
            30'h3fff_fffc: mem_rdata = 32'h0000_00ea;
            30'h3fff_fffd: mem_rdata = 32'h0000_00f0;
            default: begin
                if (mem_addr[31:12] == 20'h000f0)
                    for (int lane = 0; lane < 4; lane++)
                        mem_rdata[8*lane +: 8] = rom[{mem_addr[11:2], 2'(lane)}];
                if (mem_addr[31:14] == 0) mem_rdata = ram[mem_addr[13:2]];
            end
        endcase
    end

    initial begin
        string rom_file;
        logic [31:0] stop_ip;
        assert ($value$plusargs("rom=%s", rom_file) && $value$plusargs("stop=%h", stop_ip))
            else $fatal(1, "missing FPU ROM");
        for (int i = 0; i < 4096; i++) rom[i] = 8'hf4;
        $readmemh(rom_file, rom);
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        for (int cycle = 0; cycle < 60000 && !unsupported && !halted; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
        end
        assert (halted && !unsupported && retire && retire_ip == stop_ip)
            else $fatal(1, "check %0d failed at %h (halted %b, unsupported %b)",
                        ram['h1fc][15:0], retire_ip, halted, unsupported);
        assert (interrupts == 2) else $fatal(1, "%0d FERR# interrupts", interrupts);
        $display("PASS: x87 pointers in real, protected and virtual-8086 mode, vector 16, FERR# and IGNNE#, blocked stores");
        $finish;
    end
endmodule
