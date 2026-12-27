module tb_i486_interrupt;
    logic clk = 0, rst_n = 0;
    logic mem_valid, mem_write;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic retire, halted, unsupported;
    logic [31:0] retire_ip, eip, eflags;
    logic [15:0] cs;
    logic [255:0] registers;
    logic [7:0] rom [2048];
    logic [31:0] ram [8192];
    logic io_valid, io_write;
    logic [15:0] io_port;
    logic [2:0] io_size;
    logic [31:0] io_wdata, io_rdata;
    int io_reads, io_writes, vm_reads;

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx_cached dut (
        .clk, .rst_n, .flush_l1(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
        .mem_valid, .mem_addr, .mem_be, .mem_write, .mem_wdata,
        .mem_rdata, .mem_ready(mem_valid), .mem_cacheable(1'b0),
        .mem_lock(), .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(),
        .io_valid, .io_port, .io_size, .io_write, .io_wdata,
        .io_ready(io_valid), .io_rdata, .retire, .retire_ip, .halted, .unsupported,
        .eip, .eflags, .cr0(), .cs, .registers, .agi_stall(),
        .intr(1'b0), .irq_request(), .irq_ready(1'b0), .irq_vector('0), .ferr_n(), .ignne_n(1'b1)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign io_rdata = io_port == 16'h80 ? 32'h5a : io_reads == 0 ? 32'h1234 : 32'h5678;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            io_reads <= 0;
            io_writes <= 0;
            vm_reads <= 0;
        end else if (io_valid) begin
            if (io_port == 16'h80) begin
                assert (!io_write && io_size == 1) else $fatal(1, "wrong VM86 I/O transfer");
                vm_reads <= vm_reads + 1;
            end else if (io_write) begin
                assert (io_port == 16'h1f0 && io_size == 2) else $fatal(1, "wrong string I/O port or size");
                assert (io_reads == 2 && io_writes < 2 &&
                        io_wdata[15:0] == (io_writes == 0 ? 16'h1234 : 16'h5678))
                    else $fatal(1, "wrong string I/O ordering or data %08h", io_wdata);
                io_writes <= io_writes + 1;
            end else begin
                assert (io_port == 16'h1f0 && io_size == 2) else $fatal(1, "wrong string I/O port or size");
                io_reads <= io_reads + 1;
            end
        end
    end

    always_comb begin
        mem_rdata = '0;
        case (mem_addr)
            30'h3fff_fffc: mem_rdata = 32'h0000_00ea;
            30'h3fff_fffd: mem_rdata = 32'h0000_00f0;
            default: begin
                if (mem_addr[31:11] == 21'h1e0)
                    for (int lane = 0; lane < 4; lane++)
                        mem_rdata[8*lane +: 8] = rom[{mem_addr[10:2], 2'(lane)}];
                if (mem_addr[31:15] == 0) mem_rdata = ram[mem_addr[14:2]];
            end
        endcase
    end

    always_ff @(posedge clk)
        if (rst_n && mem_valid && mem_write) begin
            assert (mem_addr[31:15] == 0) else $fatal(1, "non-RAM write in interrupt ROM");
            for (int lane = 0; lane < 4; lane++)
                if (mem_be[lane]) ram[mem_addr[14:2]][8*lane +: 8] <= mem_wdata[lane*8 +: 8];
        end

    initial begin
        string rom_file;
        logic [31:0] resume_ip, handler_ip, halt_ip, final_ip;
        bit entered, returned;
        assert ($value$plusargs("rom=%s", rom_file) && $value$plusargs("resume=%h", resume_ip) &&
                $value$plusargs("handler=%h", handler_ip) && $value$plusargs("stop=%h", halt_ip) &&
                $value$plusargs("finished=%h", final_ip)) else $fatal(1, "missing interrupt ROM symbols");
        $readmemh(rom_file, rom);
        ram['h400] = 32'h0000_2003;
        ram['h800] = 32'h0000_0003;
        ram['h804] = 32'h0000_3003;
        ram['h805] = 32'h0000_5003;
        ram['h8f0] = 32'h000f_0003;
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        for (int cycle = 0; cycle < 5000 && !unsupported && !halted; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            if (retire && !halted && eip == handler_ip) begin
                assert (cs == 16'hf000 && !eflags[9] && registers[128 +: 16] == 16'h7a);
                entered = 1;
            end
            if (retire && eip == resume_ip) begin
                assert (entered && cs == 16'hf000 && eflags[9] && registers[128 +: 16] == 16'h80);
                returned = 1;
            end
        end
        assert (halted && !unsupported && entered && returned && retire_ip == halt_ip && eip == final_ip &&
                ram['h1e][31:16] == resume_ip[15:0] && ram['h1f] == 32'h0246_f000 &&
                eflags == 32'h246 && io_reads == 2 && io_writes == 2 && vm_reads == 1 &&
                ram['h88] == 32'h5678_1234 && ram['hc0b] == 32'hdead_beef &&
                ram['hfff][31:16] == 16'h5678 && ram['h1400][15:0] == 16'h1234 &&
                ram['h17ff][31:16] == 16'hbeef &&
                registers == {32'd0, 32'd0, 32'd0, 32'h80, 32'd0, 32'h400, 32'd0, 32'h46})
            else $fatal(1, "wrong INT/IRET state at %h with stack %h %h", eip, ram['h1e], ram['h1f]);
        $display("PASS: INT/IRET, far jumps and calls, paged PUSHAD/POPAD, split-page stores and #PF prevalidation, PUSHA/POPA, XCHG, ENTER/LEAVE, IDIV, REPNE SCAS, memory ALU, REP port transfers, descriptor queries, #UD delivery, real-mode limit and #NP/x87 fault retry");
        $finish;
    end
endmodule
