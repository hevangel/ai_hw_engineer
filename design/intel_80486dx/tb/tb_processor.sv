module tb_processor;
    logic clk = 0;
    logic rst_n = 0;
    logic intr = 0;
    logic nmi = 0;
    logic ignne_n = 1;
    logic ferr_n;
    logic flush = 0;
    logic snoop_valid = 0;
    logic [31:4] snoop_addr = 0;
    logic mem_valid, mem_write, mem_io, mem_fetch, mem_locked, mem_inta;
    logic mem_fill_first, mem_fill_follow, mem_fill_last;
    logic mem_special, mem_pcd, mem_pwt, mem_ready, mem_cacheable;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic retire, halted, shutdown;
    logic [1791:0] debug_state;
    logic [7:0] rom [128];
    logic [7:0] ram [512];
    logic use_native = 0;
    logic pin_ready, pin_cacheable, hlda, bus_oe, ads_n, blast_n, lock_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o, d_oe;
    logic [31:2] a_o, memory_addr;
    logic [3:0] be_n, memory_be;
    logic [31:0] d_o, d_to_core, memory_data, memory_write_data;
    int retired = 0;
    int special_cycles;
    int ram_writes;
    int locked_reads;
    int fetch_cycles;
    localparam int INSTRUCTIONS = 33;
    logic [31:0] expected_ip [INSTRUCTIONS] = '{
        'h0, 'h3, 'h9, 'hc, 'h12, 'h15, 'h1b, 'h1f, 'h23, 'h28,
        'h2e, 'h30, 'h32, 'h37, 'h39, 'h3e, 'h42, 'h44, 'h46, 'h48,
        'h4a, 'h4c, 'h4e, 'h52, 'h54, 'h5a, 'h5e, 'h60, 'h62, 'h64,
        'h65, 'h67, 'h68
    };

    intel_80486dx #(.STEPPING(8'h03)) dut (.*);

    intel_80486dx_bus32 pin_bus (
        .clk(clk), .rst_n(rst_n), .mem_valid(use_native && mem_valid),
        .mem_fill_first(mem_fill_first), .mem_fill_follow(mem_fill_follow),
        .mem_fill_last(mem_fill_last), .mem_addr(mem_addr), .mem_be(mem_be),
        .mem_wdata(mem_wdata), .mem_write(mem_write), .mem_io(mem_io), .mem_fetch(mem_fetch),
        .mem_locked(mem_locked), .mem_inta(mem_inta), .mem_special(mem_special),
        .mem_pcd(mem_pcd), .mem_pwt(mem_pwt), .mem_ready(pin_ready), .mem_rdata(d_to_core),
        .mem_cacheable(pin_cacheable), .ken_n(!mio_o), .ready_n(!(mem_valid && (!mio_o || wr_o))),
        .brdy_n(!(mem_valid && mio_o && !wr_o)), .hold(1'b0), .d_i(memory_data),
        .hlda(hlda), .bus_oe(bus_oe), .ads_n(ads_n), .blast_n(blast_n), .lock_n(lock_n),
        .a_o(a_o), .be_n(be_n), .mio_o(mio_o), .dc_o(dc_o), .wr_o(wr_o),
        .pcd_o(pcd_o), .pwt_o(pwt_o), .d_o(d_o), .d_oe(d_oe)
    );
    assign mem_ready = use_native ? pin_ready : mem_valid;
    assign mem_cacheable = use_native ? pin_cacheable : !mem_io && !mem_inta && !mem_special;
    assign mem_rdata = use_native ? d_to_core : memory_data;
    assign memory_addr = use_native ? a_o : mem_addr;
    assign memory_be = use_native ? ~be_n : mem_be;
    assign memory_write_data = use_native ? d_o : mem_wdata;

    always_comb begin
        memory_data = '0;
        case (memory_addr)
            30'h3fff_fffc: memory_data = 32'h0000_00ea;
            30'h3fff_fffd: memory_data = 32'h0000_00f0;
            default: begin
                if (memory_addr[31:7] == 25'h1e00) begin
                    for (int lane = 0; lane < 4; lane++)
                        memory_data[8 * lane +: 8] = rom[{memory_addr[6:2], 2'(lane)}];
                end else if (memory_addr[31:9] == 23'b0) begin
                    for (int lane = 0; lane < 4; lane++)
                        memory_data[8 * lane +: 8] = ram[{memory_addr[8:2], 2'(lane)}];
                end
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            special_cycles <= 0;
            ram_writes <= 0;
            locked_reads <= 0;
            fetch_cycles <= 0;
        end else if (mem_ready) begin
            if (use_native) begin
                assert (!hlda && bus_oe && ads_n && !mem_inta &&
                        lock_n == !mem_locked && mio_o == (!mem_io && !mem_special) &&
                        dc_o == (!mem_fetch && !mem_special) &&
                        wr_o == mem_write && d_oe == (mem_write && !mem_special) &&
                        pcd_o == mem_pcd && pwt_o == mem_pwt &&
                        (!mem_fill_last || !blast_n))
                    else $fatal(1, "unexpected native pin levels on completion");
            end
            assert (!mem_fill_last || mem_fill_follow) else $fatal(1, "wrong fill marker");
            assert (!(mem_fill_first && mem_fill_follow)) else $fatal(1, "overlapping fill markers");
            assert (!mem_inta && !mem_pwt) else $fatal(1, "unexpected INTA or PWT");
            assert (!mem_io || mem_special)
                else $fatal(1, "internal FPU transaction appeared on the external bus");
            if (mem_special) begin
                assert (mem_io && mem_write) else $fatal(1, "wrong special cycle type");
                case (special_cycles)
                    0, 2: assert (mem_be == 4'b0010) else $fatal(1, "expected Flush cycle");
                    1: assert (mem_be == 4'b1000) else $fatal(1, "expected Write Back cycle");
                    3: assert (mem_be == 4'b0100) else $fatal(1, "expected Halt cycle");
                    default: $fatal(1, "unexpected special cycle");
                endcase
                special_cycles <= special_cycles + 1;
            end else if (mem_write && memory_addr[31:9] == 23'b0) begin
                ram_writes <= ram_writes + 1;
                for (int lane = 0; lane < 4; lane++)
                    if (memory_be[lane])
                        ram[{memory_addr[8:2], 2'(lane)}] <= memory_write_data[8 * lane +: 8];
                if (ram_writes == 2)
                    assert (mem_locked && mem_be == 4'b1000)
                        else $fatal(1, "missing locked XADD write");
            end
            if (mem_locked && !mem_write)
                locked_reads <= locked_reads + 1;
            if (mem_fetch) begin
                fetch_cycles <= fetch_cycles + 1;
                if (fetch_cycles == 0)
                    assert (mem_pcd && mem_addr == 30'h3fff_fffc)
                        else $fatal(1, "wrong reset fetch or cache control");
            end
        end
    end

    function automatic logic [31:0] state_word(input int index);
        return debug_state[32 * index +: 32];
    endfunction

    initial begin
        string image_path;
        int error_wait_cycles;
        error_wait_cycles = 0;
        use_native = $test$plusargs("native");
        assert ($value$plusargs("rom=%s", image_path)) else $fatal(1, "missing program path");
        $readmemh(image_path, rom);
        #1 clk = 1;
        #1 clk = 0;
        assert (state_word(2) == 32'h403 && state_word(34) == 32'h60000000)
            else $fatal(1, "wrong reset signature or CR0");
        rst_n = 1;

        for (int cycle = 0; cycle < 3000 && !halted; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!shutdown) else $fatal(1, "processor shut down at %08x", state_word(8));
            if (state_word(8) == 'h64 && !ferr_n && ignne_n) begin
                error_wait_cycles++;
                if (error_wait_cycles == 16)
                    ignne_n = 0;
            end
            if (retire) begin
                assert (retired < INSTRUCTIONS && state_word(8) == expected_ip[retired])
                    else $fatal(1, "wrong post-instruction IP %08x at retirement %0d",
                                state_word(8), retired);
                case (state_word(8))
                    'h15: assert (state_word(0) == 32'h44332211) else $fatal(1, "BSWAP");
                    'h1f: assert (state_word(0) == 32'h44332218 && state_word(1) == 32'h44332211)
                        else $fatal(1, "register XADD");
                    'h28: assert (state_word(3) == 32'h44332218) else $fatal(1, "unaligned load/store");
                    'h2e: assert (state_word(1) == 32'h44332218 && ram['h103] == 8'h29)
                        else $fatal(1, "locked memory XADD");
                    'h37: assert ((state_word(9) & 32'h40) != 0 && ram['h103] == 8'haa)
                        else $fatal(1, "CMPXCHG equal");
                    'h3e: assert ((state_word(9) & 32'h40) == 0 && (state_word(0) & 32'hff) == 32'haa)
                        else $fatal(1, "CMPXCHG unequal");
                    'h65: assert (error_wait_cycles == 16) else $fatal(1, "WAIT did not stall for FERR");
                    default: ;
                endcase
                retired++;
            end
        end

        assert (halted && retired == INSTRUCTIONS && special_cycles == 4)
            else $fatal(1, "program did not reach HLT after %0d retirements", INSTRUCTIONS);
        assert (state_word(3) == 32'h443322aa && ram_writes == 10 && locked_reads == 1 && ferr_n)
            else $fatal(1, "wrong final value or bus transactions");
        assert ({ram['h112], ram['h111], ram['h110], ram['h10f],
                 ram['h10e], ram['h10d], ram['h10c], ram['h10b]} == 64'h40000000_00000000
                && (state_word(0) & 32'h0000_38ff) == 0)
            else $fatal(1, "wrong x87 arithmetic result or final status");
        assert (fetch_cycles < 70) else $fatal(1, "instruction cache produced no hits");
        $display("PASS: i486 reset program via %s bus, %0d exact retirements and %0d instruction bus words",
                 use_native ? "native 32-bit" : "transaction", retired, fetch_cycles);
        $finish;
    end
endmodule
