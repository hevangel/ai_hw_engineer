// Run the historical entry points on the Intel pipeline with a minimal bus fixture.
module tb_i486_boot_probe;
    logic clk = 0, rst_n = 0;
    logic mem_valid, mem_write, mem_ready;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic io_valid, io_write, io_ready;
    logic [15:0] io_port;
    logic [2:0] io_size;
    logic [31:0] io_wdata, io_rdata;
    logic retire, halted, unsupported;
    logic [31:0] retire_ip, eip, eflags, cr0;
    logic [15:0] cs;
    logic [255:0] registers;
    logic [7:0] rom [65536];
    logic [7:0] ram [2**21];
    logic [7:0] cmos_index;
    logic [20:0] ram_address;
    logic [31:0] linear_ip, physical_ip, opcode_bytes;
    logic linux_case;
    int io_count, retired;
    localparam logic [23:0] PIC_WRITES [10] = '{
        24'h002011, 24'h00a011, 24'h002120, 24'h00a128, 24'h002104,
        24'h00a102, 24'h002101, 24'h00a101, 24'h00a1ff, 24'h0021fb
    };
    localparam logic [23:0] BIOS_WRITES [4] = '{
        24'h000d00, 24'h00da00, 24'h00d6c0, 24'h00d400
    };

    /* verilator lint_off PINCONNECTEMPTY */
    intel_80486dx_cached dut (
        .flush_l1(1'b0), .snoop_valid(1'b0), .snoop_addr('0), .mem_cacheable(1'b1),
        .mem_lock(), .mem_fill_first(), .mem_fill_follow(), .mem_fill_last(), .agi_stall(), .*,
        .intr(1'b0), .irq_request(), .irq_ready(1'b0), .irq_vector('0), .ferr_n(), .ignne_n(1'b1)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    function automatic logic [7:0] read_byte(input logic [31:0] addr);
        if (addr[31:16] == 16'h000f || addr[31:16] == 16'hffff) return rom[addr[15:0]];
        if (addr[31:21] == 0) return ram[addr[20:0]];
        return 8'hff;
    endfunction

    function automatic logic [31:0] ram_word(input logic [20:0] addr);
        return {ram[addr + 3], ram[addr + 2], ram[addr + 1], ram[addr]};
    endfunction

    assign mem_ready = mem_valid;
    assign ram_address = {mem_addr[20:2], 2'b0};
    assign io_ready = io_valid;
    assign io_rdata = (io_port == 16'h71 && cmos_index == 8'h0f) ? 32'd0 : 32'hffff_ffff;
    assign linear_ip = dut.pipeline.cs_base + eip;
    always_comb begin
        logic [31:0] pde, pte;
        pde = ram_word({dut.pipeline.cr3[20:12], linear_ip[31:22], 2'b00});
        pte = ram_word({pde[20:12], linear_ip[21:12], 2'b00});
        if (!cr0[31]) physical_ip = linear_ip;
        else if ((pde & 32'hffe0_0001) == 1 && (pte & 32'h0000_0001) == 1)
            physical_ip = {pte[31:12], linear_ip[11:0]};
        else physical_ip = 32'hffff_ffff;
    end
    always_comb begin
        for (int lane = 0; lane < 4; lane++) begin
            mem_rdata[8*lane +: 8] = read_byte({mem_addr, 2'(lane)});
            opcode_bytes[31-8*lane -: 8] = read_byte(physical_ip + 32'(lane));
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            io_count <= 0;
            cmos_index <= 0;
        end else begin
            if (mem_ready && mem_write && mem_addr[31:21] == 0 && mem_addr[20:16] != 5'h0f)
                for (int lane = 0; lane < 4; lane++)
                    if (mem_be[lane]) ram[ram_address + 21'(lane)] <= mem_wdata[8*lane +: 8];
            if (io_ready) begin
                if (linux_case && io_count < 10)
                    assert (io_write && io_size == 1 && {io_port, io_wdata[7:0]} == PIC_WRITES[io_count])
                        else $fatal(1, "Linux PIC step %0d at port %h: %h", io_count, io_port, io_wdata);
                if (!linux_case && io_count < 4)
                    assert (io_write && io_size == 1 && {io_port, io_wdata[7:0]} == BIOS_WRITES[io_count])
                        else $fatal(1, "BIOS DMA step %0d at port %h: %h", io_count, io_port, io_wdata);
                if (io_write && io_port == 16'h70) cmos_index <= io_wdata[7:0];
                io_count <= io_count + 1;
            end
        end
    end

    initial begin
        string path, profile;
        int fd, used, cycles;
        bit reached, loaded_cr3;
        assert ($value$plusargs("profile=%s", profile) && (profile == "linux" || profile == "windows"))
            else $fatal(1, "use +profile=linux or +profile=windows");
        linux_case = profile == "linux";
        assert ($value$plusargs("rom=%s", path)) else $fatal(1, "missing ROM path");
        fd = $fopen(path, "rb");
        assert (fd != 0) else $fatal(1, "cannot open ROM %s", path);
        used = $fread(rom, fd);
        $fclose(fd);
        assert (used == 65536) else $fatal(1, "expected a 64 KiB ROM");
        if (linux_case) begin
            assert ($value$plusargs("kernel=%s", path)) else $fatal(1, "missing Linux kernel path");
            fd = $fopen(path, "rb");
            assert (fd != 0) else $fatal(1, "cannot open kernel %s", path);
            used = $fread(ram, fd, 'h100000, 'h100000);
            $fclose(fd);
            assert (used > 0 && used < 'h100000) else $fatal(1, "invalid Linux kernel length");
        end else begin
            for (int i = 'h400; i < 'h410; i++) ram[i] = 8'h5a;
        end

        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        for (cycles = 0; cycles < 2000000 && !unsupported && !halted && !reached; cycles++) begin
            #1 clk = 1;
            #1 clk = 0;
            if (retire) begin
                retired++;
                if ($test$plusargs("trace"))
                    $display("retire %04h:%08h -> %08h flags=%08h", cs, retire_ip, eip, eflags);
                if (linux_case && cs == 'h10 && retire_ip == 'h10021c &&
                    eip == 'h10021f && cr0[0] && io_count == 10) begin
                    assert (dut.pipeline.cr3 == 32'h0010_1000 &&
                            ram_word('h101000) == 32'h0010_2007 &&
                            ram_word('h101c00) == 32'h0010_2007 &&
                            ram_word('h102000) == 32'h0000_0007 &&
                            ram_word('h102ffc) == 32'h003f_f007)
                        else $fatal(1, "wrong page directory or initial page table");
                    loaded_cr3 = 1;
                end
                if (linux_case && cs == 'h10 && retire_ip == 'h100170 && eip == 'h10ef80) begin
                    assert (loaded_cr3 && cr0[31] && physical_ip == 'h10ef80)
                        else $fatal(1, "kernel entry missed the paging handoff");
                    reached = 1;
                end
                if (!linux_case && cs == 'hf000 && retire_ip == 'he0c6 &&
                    eip == 'h170f && io_count == 8) begin
                    for (int i = 'h400; i < 'h410; i++)
                        assert (ram[i] == 0) else $fatal(1, "POST data-area zeroing missed %h", i);
                    assert (registers[32 +: 16] == 0 && registers[128 +: 16] == 16'hfffc &&
                            registers[224 +: 16] == 16'h0500)
                        else $fatal(1, "wrong POST string or stack register");
                    reached = 1;
                end
            end
        end
        $display("%s entry probe completed after %0d cycles and %0d retirements",
                 profile, cycles, retired);
        $display("CS:EIP=%04h:%08h physical=%08h next bytes=%08h CR0=%08h EFLAGS=%08h I/O=%0d",
                 cs, eip, physical_ip, opcode_bytes, cr0, eflags, io_count);
        $display("EAX=%08h ECX=%08h EDX=%08h EBX=%08h ESP=%08h EBP=%08h ESI=%08h EDI=%08h",
                 registers[31:0], registers[63:32], registers[95:64], registers[127:96],
                 registers[159:128], registers[191:160], registers[223:192], registers[255:224]);
        assert (reached) else $fatal(1, "%s entry checkpoint not reached", profile);
        $display("PASS: %s entry checkpoint", profile);
        $finish;
    end
endmodule
