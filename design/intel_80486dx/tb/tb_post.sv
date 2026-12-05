// Bochs legacy BIOS cold POST through PIC initialization.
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
    int keyboard_command, keyboard_reads, flush_polls;
    logic [7:0] keyboard_mode;
    logic [15:0] keyboard_response;
    logic [1:0] keyboard_pending;
    logic keyboard_done, timer_done;
    localparam int KEYBOARD_COMMANDS = 9;
    // {port selects the command register, value}
    localparam logic [8:0] EXPECTED_KEYBOARD [KEYBOARD_COMMANDS] = '{
        9'h1aa, 9'h1ab, 9'h1ae, 9'h1a8, 9'h0ff, 9'h0f5, 9'h160, 9'h061, 9'h0f4
    };
    localparam int IO_EVENTS = 45;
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
        {16'he0e9, 16'h0040, 1'b1, 8'h00},
        {16'he13c, 16'h0070, 1'b1, 8'h14},
        {16'he13e, 16'h0071, 1'b0, 8'h02},
        {16'ha0a5, 16'h037a, 1'b0, 8'hff},
        {16'ha0a8, 16'h037a, 1'b1, 8'hdf},
        {16'ha0ac, 16'h0378, 1'b1, 8'haa},
        {16'ha0ad, 16'h0378, 1'b0, 8'hff},
        {16'ha0a5, 16'h027a, 1'b0, 8'hff},
        {16'ha0a8, 16'h027a, 1'b1, 8'hdf},
        {16'ha0ac, 16'h0278, 1'b1, 8'haa},
        {16'ha0ad, 16'h0278, 1'b0, 8'hff},
        {16'ha0c4, 16'h03f9, 1'b1, 8'h02},
        {16'ha0c5, 16'h03f9, 1'b0, 8'hff},
        {16'ha0c4, 16'h02f9, 1'b1, 8'h02},
        {16'ha0c5, 16'h02f9, 1'b0, 8'hff},
        {16'ha0c4, 16'h03e9, 1'b1, 8'h02},
        {16'ha0c5, 16'h03e9, 1'b0, 8'hff},
        {16'ha0c4, 16'h02e9, 1'b1, 8'h02},
        {16'ha0c5, 16'h02e9, 1'b0, 8'hff},
        {16'h96b0, 16'h0070, 1'b1, 8'h04},
        {16'h96b2, 16'h0071, 1'b0, 8'h01},
        {16'h96c3, 16'h0070, 1'b1, 8'h02},
        {16'h96c5, 16'h0071, 1'b0, 8'h02},
        {16'h96d9, 16'h0070, 1'b1, 8'h00},
        {16'h96db, 16'h0071, 1'b0, 8'h03},
        {16'ha291, 16'h0020, 1'b1, 8'h11},
        {16'ha293, 16'h00a0, 1'b1, 8'h11},
        {16'ha297, 16'h0021, 1'b1, 8'h08},
        {16'ha29b, 16'h00a1, 1'b1, 8'h70},
        {16'ha29f, 16'h0021, 1'b1, 8'h04},
        {16'ha2a3, 16'h00a1, 1'b1, 8'h02},
        {16'ha2a7, 16'h0021, 1'b1, 8'h01},
        {16'ha2a9, 16'h00a1, 1'b1, 8'h01},
        {16'ha2ad, 16'h0021, 1'b1, 8'hb8},
        {16'ha2b1, 16'h00a1, 1'b1, 8'h8f}
    };

    intel_80486dx dut (.*);

    assign address = {mem_addr, 2'b00};
    assign mem_ready = mem_valid;
    assign mem_cacheable = 1'b0;

    function automatic logic [31:0] state_word(input int index);
        return debug_state[32 * index +: 32];
    endfunction

    function automatic logic [7:0] cmos_value(input logic [7:0] index);
        // Fixed BCD time 01:02:03, equipment byte 02, cold-start status 00.
        case (index)
            8'h00: return 8'h03;
            8'h02: return 8'h02;
            8'h04: return 8'h01;
            8'h14: return 8'h02;
            default: return 8'h00;
        endcase
    endfunction

    always_comb begin
        mem_rdata = '1;
        if (mem_io) begin
            case (address)
                'h60: mem_rdata[7:0] = keyboard_response[7:0];
                'h64: mem_rdata[7:0] = {7'b0, keyboard_pending != 0};
                'h70: mem_rdata[15:8] = cmos_value(cmos_index);
                default: ;
            endcase
        end else if (address[31:16] == 16'hffff || address[31:16] == 16'h000f)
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
            keyboard_command <= 0;
            keyboard_reads <= 0;
            flush_polls <= 0;
            keyboard_pending <= 0;
            keyboard_response <= '0;
            keyboard_mode <= '0;
            keyboard_done <= 0;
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
                    if (mem_be[lane]) begin
                        case (port)
                            16'h60, 16'h64: begin
                                if (mem_write) begin
                                    assert (keyboard_pending == 0 && keyboard_command < KEYBOARD_COMMANDS &&
                                            {port == 16'h64, data} == EXPECTED_KEYBOARD[keyboard_command])
                                        else $fatal(1, "unexpected keyboard command %04x:%02x", port, data);
                                    keyboard_command <= keyboard_command + 1;
                                    case ({port == 16'h64, data})
                                        9'h1aa: begin keyboard_response <= 16'h0055; keyboard_pending <= 1; end
                                        9'h1ab: begin keyboard_response <= 16'h0000; keyboard_pending <= 1; end
                                        9'h0ff: begin keyboard_response <= 16'haafa; keyboard_pending <= 2; end
                                        9'h0f5, 9'h0f4: begin keyboard_response <= 16'h00fa; keyboard_pending <= 1; end
                                        9'h061: keyboard_mode <= data;
                                        default: ;
                                    endcase
                                end else if (port == 16'h60) begin
                                    assert (keyboard_pending != 0) else $fatal(1, "keyboard output buffer underrun");
                                    keyboard_pending <= keyboard_pending - 1'b1;
                                    keyboard_response <= {8'b0, keyboard_response[15:8]};
                                    keyboard_reads <= keyboard_reads + 1;
                                end
                            end
                            16'h80: begin
                                if (mem_write && data == 0 && keyboard_command == 0)
                                    flush_polls <= flush_polls + 1;
                                if (mem_write && data == 8'h77)
                                    keyboard_done <= 1;
                            end
                            16'h400, 16'h401, 16'h402, 16'h403: ;
                            default: begin
                                assert (io_event < IO_EVENTS &&
                                        {16'(state_word(8)), port, mem_write, data} == expected_io[io_event])
                                    else $fatal(1, "wrong POST I/O at IP=%04x port=%04x write=%b data=%02x, index=%0d",
                                                16'(state_word(8)), port, mem_write, data, io_event);
                                io_event <= io_event + 1;
                                if (port == 16'h70)
                                    cmos_index <= data;
                            end
                        endcase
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
        timer_done = 0;

        for (int cycle = 0; cycle < 12_000_000; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!halted && !shutdown && ferr_n)
                else $fatal(1, "POST stopped at IP=%08x", state_word(8));
            if (retire) begin
                if (retired == 0)
                    assert (state_word(8) == 32'he05b && state_word(17) == 32'hf0000)
                        else $fatal(1, "BIOS reset jump did not reach POST");
                retired++;
                if (state_word(8) == 32'he0eb) begin
                    assert (io_event == 11 && {ram['h23], ram['h22], ram['h21], ram['h20]} == 32'hf000_fea5 &&
                            {ram['h414], ram['h413]} == 16'h027f && ram['h470] == 0)
                        else $fatal(1, "POST did not initialize the timer vector and BIOS data area");
                    timer_done = 1;
                end
                if (state_word(8) == 32'he1f5)
                    break;
            end
        end
        assert (state_word(8) == 32'he1f5 && timer_done && io_event == IO_EVENTS)
            else $fatal(1, "POST did not complete PIC setup, last IP=%08x, I/O=%0d, keyboard polls=%0d", state_word(8), io_event, flush_polls);
        assert (keyboard_done && keyboard_command == KEYBOARD_COMMANDS && keyboard_reads == 6 &&
                keyboard_pending == 0 && keyboard_mode == 8'h61 && flush_polls == 8191)
            else $fatal(1, "incomplete keyboard initialization: commands=%0d reads=%0d polls=%0d",
                        keyboard_command, keyboard_reads, flush_polls);
        assert ({ram['h46f], ram['h46e], ram['h46d], ram['h46c]} == 32'd67782 &&
                {ram['h411], ram['h410]} == 16'h0002 &&
                {ram['h43], ram['h42], ram['h41], ram['h40]} == 32'hf000_f065)
            else $fatal(1, "wrong BIOS tick count, equipment word or video vector");
        $display("PASS: Bochs legacy BIOS reached PIC initialization, %0d retirements and %0d exact I/O events",
                 retired, io_event);
        $finish;
    end
endmodule
