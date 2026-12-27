module tb_i486_cached;
    logic clk = 0, rst_n = 0;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last, mem_write;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic mem_ready, mem_cacheable;
    logic retire, halted, unsupported;
    logic unused_agi;
    logic [31:0] unused_retire_ip, unused_eip, unused_eflags, cr0;
    logic [15:0] unused_cs;
    logic [255:0] unused_registers;
    logic [7:0] rom [256];
    logic [31:0] ram [128];
    int data_reads, data_writes, code_line_fills, wait_count;
    localparam logic [31:0] READ_ORDER [16] = '{
        'h100, 'h104, 'h108, 'h10c, 'h12c, 'h128, 'h124, 'h120,
        'h130, 'h134, 'h138, 'h13c, 'h150, 'h154, 'h158, 'h15c
    };

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx_cached dut (
        .mem_lock(), .io_valid(), .io_write(), .io_port(), .io_size(), .io_wdata(),
        .io_ready(1'b0), .io_rdata('0),
        .flush_l1(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
        .agi_stall(unused_agi), .retire_ip(unused_retire_ip), .eip(unused_eip),
        .eflags(unused_eflags), .cs(unused_cs), .registers(unused_registers), .*,
        .intr(1'b0), .irq_request(), .irq_ready(1'b0), .irq_vector('0), .ferr_n(), .ignne_n(1'b1)
    );

    /* verilator lint_on PINCONNECTEMPTY */

    assign mem_ready = mem_valid && wait_count == 2;
    assign mem_cacheable = mem_addr[31:12] != 20'hfffff;
    always_comb begin
        mem_rdata = '0;
        case (mem_addr)
            30'h3fff_fffc: mem_rdata = 32'h0000_00ea;
            30'h3fff_fffd: mem_rdata = 32'h0000_00f0;
            default: begin
                if (mem_addr[31:8] == 24'h0f00)
                    for (int i = 0; i < 4; i++)
                        mem_rdata[8*i +: 8] = rom[{mem_addr[7:2], 2'(i)}];
                else if (mem_addr[31:9] == 0)
                    mem_rdata = ram[mem_addr[8:2]];
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data_reads <= 0;
            data_writes <= 0;
            code_line_fills <= 0;
            wait_count <= 0;
            for (int i = 0; i < 128; i++) ram[i] <= 0;
            ram['h40] <= 32'h4433_2211;
            ram['h41] <= 32'h8877_6655;
            ram['h4b] <= 32'hddcc_bbaa;
            ram['h4c] <= 32'h9988_77ee;
        end else begin
            if (!mem_valid || mem_ready) wait_count <= 0;
            else wait_count <= wait_count + 1;
            if (mem_ready) begin
                if (mem_addr[31:12] == 20'hfffff)
                    assert (!mem_fill_first && !mem_fill_follow)
                        else $fatal(1, "reset filled the cache with CR0.CD set");
                if (mem_addr[31:4] == 28'hf000 && mem_fill_first)
                    code_line_fills <= code_line_fills + 1;
                if (mem_addr[31:9] == 0) begin
                    if (mem_write) begin
                        assert (!mem_fill_first && !mem_fill_follow && !mem_fill_last)
                            else $fatal(1, "store initiated a fill");
                        case (data_writes)
                            0: assert (mem_addr == 30'h40 && mem_be == 4'b1000);
                            1: assert (mem_addr == 30'h41 && mem_be == 4'b0111);
                            2: assert (mem_addr == 30'h54 && mem_be == 4'b1111);
                            default: $fatal(1, "unexpected external write");
                        endcase
                        for (int i = 0; i < 4; i++)
                            if (mem_be[i]) ram[mem_addr[8:2]][8*i +: 8] <= mem_wdata[8*i +: 8];
                        data_writes <= data_writes + 1;
                    end else begin
                        assert (data_reads < 16 && {mem_addr, 2'b0} == READ_ORDER[data_reads] &&
                                mem_fill_first == (data_reads % 4 == 0) &&
                                mem_fill_follow == (data_reads % 4 != 0) &&
                                mem_fill_last == (data_reads % 4 == 3))
                            else $fatal(1, "wrong cache fill or unexpected external read %0d at %h",
                                        data_reads, {mem_addr, 2'b0});
                        data_reads <= data_reads + 1;
                    end
                end
            end
        end
    end

    initial begin
        string rom_path;
        int retired;
        assert ($value$plusargs("rom=%s", rom_path)) else $fatal(1, "missing ROM");
        $readmemh(rom_path, rom);
        retired = 0;
        #1 clk = 1;
        #1 clk = 0;
        assert (cr0 == 32'h6000_0010) else $fatal(1, "wrong CR0 at reset");
        rst_n = 1;
        for (int cyc = 0; cyc < 500 && !halted; cyc++) begin
            #1 clk = 1;
            #1 clk = 0;
            if (retire) retired++;
            assert (!unsupported) else $fatal(1, "cache ROM stopped on unsupported opcode");
        end
        assert (halted && retired == 16 && data_reads == 16 && data_writes == 3 &&
                code_line_fills == 1 && cr0 == 32'h10)
            else $fatal(1, "wrong halt or transaction totals (%0d, %0d, %0d, %0d)",
                        retired, data_reads, data_writes, code_line_fills);
        assert (unused_registers[32*7 +: 32] == 32'h6000_0010 &&
                unused_registers[32*6 +: 32] == 32'h7766_5544 &&
                unused_registers[32*2 +: 32] == 32'ha1b2_c3d4 &&
                unused_registers[32*1 +: 32] == 32'h8877_eedd &&
                unused_registers[32*5 +: 32] == 32'ha1b2_c3d4 &&
                unused_registers[32*3 +: 32] == {rom[3], rom[2], rom[1], rom[0]})
            else $fatal(1, "wrong CR0, split load/store, or unified instruction/data value");
        $display("PASS: cached i486 reset, CR0, shared instruction/data line, split accesses and four fills");
        $finish;
    end
endmodule
