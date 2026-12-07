module tb_variants #(
    parameter bit AMD = 1'b0
);
    logic clk = 0, rst_n = 0;
    logic intr = 0, nmi = 0, a20m_n = 1, flush = 0, snoop_valid = 0;
    logic [31:4] snoop_addr = 0;
    logic mem_valid, mem_write, mem_io, mem_fetch, mem_inta, mem_special;
    logic unused_locked, unused_pwt, unused_fill_first, unused_fill_follow, unused_fill_last;
    logic mem_pcd, mem_ready;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic retire, halted, shutdown, ferr_n;
    logic [1791:0] unused_debug_state;
    logic [7:0] rom [256];
    logic [7:0] ram [4096];
    int fetches, halt_cycles;
    localparam logic [31:0] EXPECTED_ID = AMD ? 32'h411 : 32'h420;

    if (AMD) begin : amd
        amd_am486dx dut (.ignne_n(1'b1), .ferr_n(ferr_n), .mem_locked(unused_locked),
                        .mem_pwt(unused_pwt), .mem_fill_first(unused_fill_first),
                        .mem_fill_follow(unused_fill_follow), .mem_fill_last(unused_fill_last),
                        .mem_cacheable(1'b0), .debug_state(unused_debug_state), .*);
    end else begin : sx
        intel_80486sx dut (.mem_locked(unused_locked), .mem_pwt(unused_pwt),
                          .mem_fill_first(unused_fill_first), .mem_fill_follow(unused_fill_follow),
                          .mem_fill_last(unused_fill_last), .mem_cacheable(1'b0), .debug_state(unused_debug_state), .*);
        assign ferr_n = 1'b1;
    end

    assign mem_ready = mem_valid;
    always_comb begin
        mem_rdata = '0;
        case (mem_addr)
            30'h3fff_fffc: mem_rdata = 32'h0000_00ea;
            30'h3fff_fffd: mem_rdata = 32'h0000_00f0;
            default: begin
                if (mem_addr[31:8] == 24'h0f00) begin
                    for (int lane = 0; lane < 4; lane++)
                        mem_rdata[8 * lane +: 8] = rom[{mem_addr[7:2], 2'(lane)}];
                end else if (mem_addr[31:12] == '0) begin
                    for (int lane = 0; lane < 4; lane++)
                        mem_rdata[8 * lane +: 8] = ram[{mem_addr[11:2], 2'(lane)}];
                end
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            fetches <= 0;
            halt_cycles <= 0;
        end else if (mem_ready) begin
            assert (!mem_inta && (!mem_io || mem_special))
                else $fatal(1, "unexpected interrupt acknowledge or external I/O");
            assert (AMD || mem_addr != 30'h49)
                else $fatal(1, "SX touched the faulting x87 memory operand");
            if (mem_fetch) begin
                if (fetches == 0)
                    assert (mem_addr == 30'h3fff_fffc && mem_pcd)
                        else $fatal(1, "wrong reset fetch or cache state");
                fetches <= fetches + 1;
            end
            if (mem_special) begin
                assert (mem_io && mem_write && mem_be == 4'b0100)
                    else $fatal(1, "unexpected special cycle");
                halt_cycles <= halt_cycles + 1;
            end else if (mem_write && mem_addr[31:12] == '0) begin
                for (int lane = 0; lane < 4; lane++)
                    if (mem_be[lane])
                        ram[{mem_addr[11:2], 2'(lane)}] <= mem_wdata[8 * lane +: 8];
            end
        end
    end

    function automatic logic [31:0] ram_word(input int offset);
        return {ram[offset+3], ram[offset+2], ram[offset+1], ram[offset]};
    endfunction

    initial begin
        string image_path;
        logic [15:0] cpuid_ip, wait_ip, sx_ip;
        logic [31:0] halt_ip, last_ip;
        assert ($value$plusargs("rom=%s", image_path) &&
                $value$plusargs("cpuid=%h", cpuid_ip) &&
                $value$plusargs("wait=%h", wait_ip) &&
                $value$plusargs("sx=%h", sx_ip) &&
                $value$plusargs("halt=%h", halt_ip))
            else $fatal(1, "missing ROM path or symbols");
        $readmemh(image_path, rom);
        foreach (ram[i]) ram[i] = '0;
        #1 clk = 1;
        #1 clk = 0;
        assert (unused_debug_state[2*32 +: 32] == EXPECTED_ID &&
                unused_debug_state[34*32 +: 32] == 32'h6000_0010)
            else $fatal(1, "wrong reset signature or CR0");
        rst_n = 1;

        for (int cycle = 0; cycle < 4000 && !halted; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!shutdown && ferr_n)
                else $fatal(1, "shutdown or unexpected x87 error at %08x", unused_debug_state[8*32 +: 32]);
            if (retire) last_ip = unused_debug_state[8*32 +: 32];
        end

        assert (halted && last_ip == halt_ip && halt_cycles == 1)
            else $fatal(1, "wrong HLT retirement");
        assert (ram_word('h100) == EXPECTED_ID && (ram_word('h104) & 32'h20_0000) == 0)
            else $fatal(1, "wrong software-visible signature or writable ID flag");
        assert (ram_word('h108) == 32'h4433_2211 &&
                ram_word('h10c) == 32'h6000_0010)
            else $fatal(1, "wrong BSWAP or CR0.ET result");
        assert (ram_word('h110) == {16'd1, cpuid_ip} && ram_word('h114) == {16'd1, wait_ip})
            else $fatal(1, "wrong #UD or WAIT #NM frame");
        assert (ram_word('h118) == (AMD ? 32'b0 : {16'd1, sx_ip}) &&
                ram_word('h120) == (AMD ? 32'h3f80_0000 : 32'b0))
            else $fatal(1, "wrong x87 frame or arithmetic result");
        assert (ram_word('h128) == (AMD ? 32'b0 : 32'h1234_ffff) &&
                ram_word('h12c) == (AMD ? 32'b0 : 32'hffff_ffff))
            else $fatal(1, "wrong SX FPU probe status or control word");
        $display("PASS: %s reset ROM, signature %03x, #UD at %04x, WAIT #NM at %04x, x87 %08x",
                 AMD ? "Am486DX" : "i486SX", EXPECTED_ID, cpuid_ip, wait_ip, ram_word('h120));
        $finish;
    end
endmodule
