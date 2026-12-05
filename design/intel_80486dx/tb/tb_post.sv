// Bochs legacy BIOS cold POST through PIT channel 0 initialization.
module tb_post;
    logic clk = 0;
    logic rst_n = 0;
    logic intr = 0, nmi = 0, ignne_n = 1, a20m_n = 1;
    logic ferr_n, flush = 0, snoop_valid = 0;
    logic [31:4] snoop_addr = 0;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last;
    logic [31:2] mem_addr;
    logic mem_write;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic mem_io, mem_fetch, mem_locked, mem_inta, mem_special, mem_pcd, mem_pwt;
    logic mem_ready, mem_cacheable;
    logic retire, halted, shutdown;
    logic [1791:0] debug_state;

    logic [7:0] rom [65536];
    logic [7:0] ram [1048576];
    logic [31:0] address;
    logic [7:0] cmos_index;
    int io_event, retired;
    localparam int IO_EVENTS = 11;
    // {instruction offset, port, write, value}, from the pinned BIOS.
    logic [40:0] expected_io [IO_EVENTS] = '{
        {16'he05d, 16'h000d, 1'b1, 8'h00},
        {16'he05f, 16'h00da, 1'b1, 8'h00},
        {16'he063, 16'h00d6, 1'b1, 8'hc0},
        {16'he067, 16'h00d4, 1'b1, 8'h00},
        {16'he06b, 16'h0070, 1'b1, 8'h0f},
        {16'he06d, 16'h0071, 1'b0, 8'h00},
        {16'he073, 16'h0070, 1'b1, 8'h0f},
        {16'he077, 16'h0071, 1'b1, 8'h00},
        {16'he0e3, 16'h0043, 1'b1, 8'h34},
        {16'he0e7, 16'h0040, 1'b1, 8'h00},
        {16'he0e9, 16'h0040, 1'b1, 8'h00}
    };

    intel_80486dx dut (.*);

    assign address = {mem_addr, 2'b00};
    assign mem_ready = mem_valid;
    assign mem_cacheable = 1'b0;

    function automatic logic [31:0] state_word(input int index);
        return debug_state[32 * index +: 32];
    endfunction

    always_comb begin
        mem_rdata = '1;
        if (mem_io)
            mem_rdata = address == 'h70 && cmos_index == 8'h0f ? 32'hffff_00ff : '1;
        else if (address[31:16] == 16'hffff || address[31:16] == 16'h000f)
            for (int lane = 0; lane < 4; lane++)
                mem_rdata[8 * lane +: 8] = rom[{address[15:2], 2'(lane)}];
        else if (address[31:20] == 0)
            for (int lane = 0; lane < 4; lane++)
                mem_rdata[8 * lane +: 8] = ram[{address[19:2], 2'(lane)}];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            io_event <= 0;
            cmos_index <= '0;
        end else if (mem_ready) begin
            assert (!mem_inta && !mem_special && !mem_locked && !mem_pwt &&
                    !mem_fill_follow && !mem_fill_last && (!mem_pcd || !mem_fill_first))
                else $fatal(1, "unexpected bus cycle at %08x", state_word(8));
            if (mem_io) begin
                for (int lane = 0; lane < 4; lane++) begin
                    logic [15:0] port;
                    logic [7:0] data;
                    port = address[15:0] + 16'(lane);
                    data = mem_write ? mem_wdata[8 * lane +: 8] : mem_rdata[8 * lane +: 8];
                    if (mem_be[lane] && (port < 16'h400 || port > 16'h403)) begin
                        assert (io_event < IO_EVENTS &&
                                {16'(state_word(8)), port, mem_write, data} == expected_io[io_event])
                            else $fatal(1, "wrong POST I/O at IP=%04x port=%04x write=%b data=%02x, index=%0d",
                                        16'(state_word(8)), port, mem_write, data, io_event);
                        io_event <= io_event + 1;
                        if (port == 16'h70)
                            cmos_index <= data;
                    end
                end
            end else if (mem_write && address[31:20] == 0 && address[19:16] != 4'hf) begin
                for (int lane = 0; lane < 4; lane++)
                    if (mem_be[lane])
                        ram[{address[19:2], 2'(lane)}] <= mem_wdata[8 * lane +: 8];
            end
            if (mem_fetch && state_word(8) == 32'hfff0)
                assert (address[31:4] == 28'hfffffff) else $fatal(1, "wrong high reset alias");
        end
    end

    initial begin
        string image_path;
        assert ($value$plusargs("rom=%s", image_path)) else $fatal(1, "missing BIOS path");
        $readmemh(image_path, rom);
        ram['h470] = 8'hff;
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        retired = 0;

        for (int cycle = 0; cycle < 200000; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!halted && !shutdown && ferr_n)
                else $fatal(1, "POST stopped at IP=%08x", state_word(8));
            if (retire) begin
                if (retired == 0)
                    assert (state_word(8) == 32'he05b && state_word(17) == 32'hf0000)
                        else $fatal(1, "BIOS reset jump did not reach POST");
                retired++;
                if (state_word(8) == 32'he0eb)
                    break;
            end
        end
        assert (state_word(8) == 32'he0eb)
            else $fatal(1, "POST did not reach PIT, last IP=%08x", state_word(8));
        assert (io_event == IO_EVENTS && {ram['h23], ram['h22], ram['h21], ram['h20]} == 32'hf000_fea5 &&
                {ram['h414], ram['h413]} == 16'h027f && ram['h470] == 0)
            else $fatal(1, "POST did not initialize the timer vector and BIOS data area");
        $display("PASS: Bochs legacy BIOS reached PIT initialization, %0d retirements and %0d matched I/O events",
                 retired, io_event);
        $finish;
    end
endmodule
