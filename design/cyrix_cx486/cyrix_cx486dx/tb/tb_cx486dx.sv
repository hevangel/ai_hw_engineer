module tb_cx486dx;
    logic clk = 0, rst_n = 0;
    logic intr = 0, nmi = 0, a20m_n = 1, flush = 0, snoop_valid = 0, ignne_n = 1;
    logic [31:4] snoop_addr = 0;
    logic mem_valid, mem_write, mem_io, mem_fetch, mem_inta, mem_special;
    logic mem_locked, mem_pcd, mem_pwt, mem_ready, mem_cacheable;
    logic mem_fill_first, mem_fill_follow, mem_fill_last;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic retire, halted, shutdown, ferr_n;
    logic [1791:0] debug_state;
    logic [7:0] rom [512];
    logic [7:0] ram [4096];
    int reports, fills;
    string rom_path;

    cyrix_cx486dx #(.STEPPING(8'h36)) dut (.*);

    localparam int N = 25;
    logic [31:0] expected [N] = '{
        32'h0000_041A, 32'h6000_0010, 32'h02, 32'h0D00_0000, 32'h1A, 32'h36, 32'h00, 32'hA5,
        32'hA5, 32'h1F, 32'hFE, 32'h0A, 32'h12, 32'h1A, 32'h0E, 32'h01, 32'h12, 32'hFE,
        32'h4000_0000, 32'h4433_2211, 32'h09, 32'h5566_7788, 32'hCAFE_F00D, 32'd2,
        32'h600D_C0DE};

    assign mem_ready = mem_valid;
    assign mem_cacheable = !mem_io && mem_addr[31:12] == '0;
    always_comb begin
        mem_rdata = '0;
        if (mem_io) mem_rdata = mem_addr == 30'h39 ? {2{16'(fills)}} : 32'hA5A5_A5A5;
        else if (mem_addr == 30'h3fff_fffc) mem_rdata = {rom[9'h1f3], rom[9'h1f2], rom[9'h1f1], rom[9'h1f0]};
        else if (mem_addr == 30'h3fff_fffd) mem_rdata = {rom[9'h1f7], rom[9'h1f6], rom[9'h1f5], rom[9'h1f4]};
        else if (mem_addr[31:9] == 23'h0780)
            for (int lane = 0; lane < 4; lane++) mem_rdata[8 * lane +: 8] = rom[{mem_addr[8:2], 2'(lane)}];
        else if (mem_addr[31:12] == '0)
            for (int lane = 0; lane < 4; lane++) mem_rdata[8 * lane +: 8] = ram[{mem_addr[11:2], 2'(lane)}];
    end

    always #5 clk = !clk;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            reports <= 0;
            fills <= 0;
        end else if (mem_valid && mem_ready && !mem_special) begin
            if (!mem_io && !mem_write && mem_fill_first && mem_addr == 30'h200) fills <= fills + 1;
            if (!mem_io && mem_write && mem_addr[31:12] == '0)
                for (int lane = 0; lane < 4; lane++)
                    if (mem_be[lane]) ram[{mem_addr[11:2], 2'(lane)}] <= mem_wdata[8 * lane +: 8];
            if (mem_io && mem_write && mem_addr == 30'h38) begin
                if (reports >= N) $fatal(1, "extra report %08x", mem_wdata);
                if (mem_wdata !== expected[reports])
                    $fatal(1, "report %0d: got %08x expected %08x", reports + 1, mem_wdata,
                           expected[reports]);
                reports <= reports + 1;
            end
            if (mem_io && mem_write && mem_addr == 30'h3a)
                for (int lane = 0; lane < 4; lane++) ram[12'h800 + 12'(lane)] <= mem_wdata[8 * lane +: 8];
        end
    end

    initial begin
        if (!$value$plusargs("rom=%s", rom_path)) $fatal(1, "+rom is required");
        $readmemh(rom_path, rom);
        for (int i = 0; i < 4096; i++) ram[i] = 8'h00;
        repeat (4) @(posedge clk);
        @(negedge clk) rst_n = 1;
        for (int i = 0; i < 100000 && !halted; i++) @(posedge clk);
        if (!halted || shutdown || reports != N)
            $fatal(1, "stopped with %0d of %0d reports, eip=%08x", reports, N, debug_state[8*32 +: 32]);
        $display("PASS: %0d Cx486DX reports", N);
        $finish;
    end
endmodule
