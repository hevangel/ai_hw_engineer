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
    logic [7:0] rom [64];
    logic [31:0] ram [256];

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx_cached dut (
        .clk, .rst_n, .flush_l1(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
        .mem_valid, .mem_addr, .mem_be, .mem_write, .mem_wdata,
        .mem_rdata, .mem_ready(mem_valid), .mem_cacheable(1'b0),
        .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(),
        .io_valid(), .io_port(), .io_size(), .io_write(), .io_wdata(),
        .io_ready(1'b0), .io_rdata('0), .retire, .retire_ip, .halted, .unsupported,
        .eip, .eflags, .cr0(), .cs, .registers, .agi_stall()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_comb begin
        mem_rdata = '0;
        case (mem_addr)
            30'h3fff_fffc: mem_rdata = 32'h0000_00ea;
            30'h3fff_fffd: mem_rdata = 32'h0000_00f0;
            default: begin
                if (mem_addr[31:6] == 26'h3c00)
                    for (int lane = 0; lane < 4; lane++)
                        mem_rdata[8*lane +: 8] = rom[{mem_addr[5:2], 2'(lane)}];
                if (mem_addr[31:10] == 0) mem_rdata = ram[mem_addr[9:2]];
            end
        endcase
    end

    always_ff @(posedge clk)
        if (rst_n && mem_valid && mem_write) begin
            assert (mem_addr[31:10] == 0) else $fatal(1, "non-RAM write in interrupt ROM");
            for (int lane = 0; lane < 4; lane++)
                if (mem_be[lane]) ram[mem_addr[9:2]][8*lane +: 8] <= mem_wdata[lane*8 +: 8];
        end

    initial begin
        string rom_file;
        logic [31:0] resume_ip, handler_ip, halt_ip, final_ip;
        bit entered, returned;
        assert ($value$plusargs("rom=%s", rom_file) && $value$plusargs("resume=%h", resume_ip) &&
                $value$plusargs("handler=%h", handler_ip) && $value$plusargs("stop=%h", halt_ip) &&
                $value$plusargs("finished=%h", final_ip)) else $fatal(1, "missing interrupt ROM symbols");
        $readmemh(rom_file, rom);
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        for (int cycle = 0; cycle < 500 && !unsupported && !halted; cycle++) begin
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
                eflags == 32'h246 &&
                registers == {32'd0, 32'd0, 32'd0, 32'h80, 32'd0, 32'h400, 32'd0, 32'h46})
            else $fatal(1, "wrong INT/IRET state at %h with stack %h %h", eip, ram['h1e], ram['h1f]);
        $display("PASS: real-mode INT vector, FLAGS/CS/IP frame, handler IF, and exact IRET target");
        $finish;
    end
endmodule
