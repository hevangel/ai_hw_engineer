// Bochs legacy BIOS cold POST and optional VGA and FreeDOS boot.
module tb_post;
    logic clk = 0;
    logic rst_n = 0;
    logic intr, nmi = 0, ignne_n = 1, a20m_n;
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
    logic [7:0] vga_rom [32768];
    logic vga_present;
    logic [7:0] vga_seq [32], vga_crtc [32], vga_gc [32], vga_attr [32];
    logic [4:0] seq_index, crtc_index, gc_index, attr_index;
    logic [7:0] vga_misc, vga_mask;
    logic vga_attr_data, vga_retrace;
    int vga_writes;
    logic pic_done, vga_entered, banner_done, int19_entered, boot_sector_entered;
    logic disk_present, ata_selected, read_mbr, unused_ata_irq;
    logic [31:0] ata_rdata;
    int identifies, sectors_read;
    string disk_path;
    logic [7:0] pic_mask;
    logic timer_in_service;
    int timer_divider, timer_irqs;
    // Scale time for the simulator while leaving room to service each tick.
    localparam int PIT_CLOCKS_PER_IRQ = 50_000;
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

    post_ata ata (
        .clk, .rst_n, .enabled(disk_present), .image_path(disk_path),
        .valid(mem_ready && mem_io), .write_cycle(mem_write), .address(address[15:0]),
        .be(mem_be), .wdata(mem_wdata), .selected(ata_selected), .rdata(ata_rdata),
        .identifies, .sectors_read, .read_mbr, .irq(unused_ata_irq)
    );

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
            8'h3d: return disk_present ? 8'h02 : 8'h00; // Hard disk first.
            8'h3f: return disk_present ? 8'h01 : 8'h00; // Skip the boot menu delay.
            default: return 8'h00;
        endcase
    endfunction

    function automatic logic [7:0] io_read(input logic [15:0] port);
        case (port)
            16'h21: return pic_mask;
            16'h60: return keyboard_response[7:0];
            16'h64: return {7'b0, keyboard_pending != 0};
            16'h71: return cmos_value(cmos_index);
            16'h92: return {6'b0, a20m_n, 1'b0};
            16'h3c1: return vga_attr[attr_index];
            16'h3c5: return vga_seq[seq_index];
            16'h3c6: return vga_mask;
            16'h3cc: return vga_misc;
            16'h3cf: return vga_gc[gc_index];
            16'h3b5, 16'h3d5: return vga_crtc[crtc_index];
            16'h3ba, 16'h3da: return {4'b0, vga_retrace, 2'b0, vga_retrace};
            default: return 8'hff;
        endcase
    endfunction

    always_comb begin
        mem_rdata = '1;
        if (mem_inta)
            mem_rdata[7:0] = 8'h08;
        else for (int lane = 0; lane < 4; lane++) begin
            if (mem_io)
                mem_rdata[8 * lane +: 8] = ata_selected && disk_present ?
                    ata_rdata[8 * lane +: 8] : io_read(address[15:0] + 16'(lane));
            else if (address[31:16] == 16'hffff || address[31:16] == 16'h000f)
                mem_rdata[8 * lane +: 8] = rom[{address[15:2], 2'(lane)}];
            else if (vga_present && address[31:15] == 17'h18)
                mem_rdata[8 * lane +: 8] = vga_rom[{address[14:2], 2'(lane)}];
            else if (address[31:20] == 0)
                mem_rdata[8 * lane +: 8] = ram[{address[19:2], 2'(lane)}];
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            intr <= 0;
            timer_in_service <= 0;
            timer_divider <= 0;
            timer_irqs <= 0;
        end else begin
            if (boot_sector_entered) begin
                if (timer_divider == PIT_CLOCKS_PER_IRQ - 1) begin
                    timer_divider <= 0;
                    if (!pic_mask[0] && !timer_in_service)
                        intr <= 1;
                end else begin
                    timer_divider <= timer_divider + 1;
                end
            end
            if (mem_ready && mem_inta) begin
                assert (boot_sector_entered && intr && !timer_in_service && !mem_write &&
                        mem_be == 4'b0001 && address == 0)
                    else $fatal(1, "unexpected PIC interrupt acknowledge");
                intr <= 0;
                timer_in_service <= 1;
                timer_irqs <= timer_irqs + 1;
            end
            if (boot_sector_entered && mem_ready && mem_io && !mem_inta &&
                address == 32'h20 && mem_be[0]) begin
                assert (mem_write && mem_wdata[7:0] == 8'h20 && timer_in_service)
                    else $fatal(1, "unexpected PIC EOI");
                timer_in_service <= 0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            io_event <= 0;
            cmos_index <= '0;
            a20m_n <= 1;
            pic_mask <= '1;
            keyboard_command <= 0;
            keyboard_reads <= 0;
            flush_polls <= 0;
            keyboard_pending <= 0;
            keyboard_response <= '0;
            keyboard_mode <= '0;
            keyboard_done <= 0;
            seq_index <= '0;
            crtc_index <= '0;
            gc_index <= '0;
            attr_index <= '0;
            vga_misc <= '0;
            vga_mask <= '1;
            vga_attr_data <= 0;
            vga_retrace <= 0;
            vga_writes <= 0;
            for (int i = 0; i < 32; i++) begin
                vga_seq[i] <= '0;
                vga_crtc[i] <= '0;
                vga_gc[i] <= '0;
                vga_attr[i] <= '0;
            end
        end else if (mem_ready && !mem_inta) begin
            assert (!mem_special && !mem_locked && !mem_pwt &&
                    !mem_fill_follow && !mem_fill_last && (!mem_pcd || !mem_fill_first))
                else $fatal(1, "unexpected bus cycle at %08x", state_word(8));
            if (mem_io && disk_present && banner_done && ata_selected) begin
                assert (address[15:0] != 16'h3f4 || mem_be == 4'b0100)
                    else $fatal(1, "unexpected I/O at ATA device control");
            end else if (mem_io) begin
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
                            16'h92: begin
                                assert (disk_present && banner_done)
                                    else $fatal(1, "unexpected A20 access");
                                if (mem_write) begin
                                    assert (!data[0]) else $fatal(1, "unexpected system reset");
                                    a20m_n <= data[1];
                                end
                            end
                            16'h80: begin
                                if (mem_write && data == 0 && keyboard_command == 0)
                                    flush_polls <= flush_polls + 1;
                                if (mem_write && data == 8'h77)
                                    keyboard_done <= 1;
                            end
                            16'h3b0, 16'h3b1, 16'h3b2, 16'h3b3, 16'h3b4, 16'h3b5,
                            16'h3ba, 16'h3c0, 16'h3c1, 16'h3c2, 16'h3c3, 16'h3c4,
                            16'h3c5, 16'h3c6, 16'h3c7, 16'h3c8, 16'h3c9, 16'h3ca,
                            16'h3cc, 16'h3ce, 16'h3cf, 16'h3d4, 16'h3d5, 16'h3da: begin
                                assert (vga_present && pic_done) else $fatal(1, "unexpected VGA access");
                                if (mem_write) begin
                                    vga_writes <= vga_writes + 1;
                                    // OUTW can select an index and write its data in the same transfer.
                                    case (port)
                                        16'h3c0: begin
                                            if (vga_attr_data) vga_attr[attr_index] <= data;
                                            else attr_index <= data[4:0];
                                            vga_attr_data <= !vga_attr_data;
                                        end
                                        16'h3c2: vga_misc <= data;
                                        16'h3c4: seq_index <= data[4:0];
                                        16'h3c5: vga_seq[mem_be[0] ? mem_wdata[4:0] : seq_index] <= data;
                                        16'h3c6: vga_mask <= data;
                                        16'h3ce: gc_index <= data[4:0];
                                        16'h3cf: vga_gc[mem_be[2] ? mem_wdata[20:16] : gc_index] <= data;
                                        16'h3b4, 16'h3d4: crtc_index <= data[4:0];
                                        16'h3b5, 16'h3d5:
                                            vga_crtc[mem_be[0] ? mem_wdata[4:0] : crtc_index] <= data;
                                        default: ;
                                    endcase
                                end else if (port == 16'h3ba || port == 16'h3da) begin
                                    vga_attr_data <= 0;
                                    vga_retrace <= !vga_retrace;
                                end
                            end
                            // Without a PCI IRQ router, POST only clears the ELCRs.
                            16'h4d0, 16'h4d1:
                                assert (vga_present && pic_done && mem_write && data == 0)
                                    else $fatal(1, "unexpected PIC edge/level control access");
                            // The virtual board has no PCI controller or Bochs VBE extension.
                            16'hcf8, 16'hcf9, 16'hcfa, 16'hcfb,
                            16'hcfc, 16'hcfd, 16'hcfe, 16'hcff,
                            16'h1ce, 16'h1cf, 16'h1d0, 16'h1d1:
                                assert (vga_present && pic_done) else $fatal(1, "unexpected expansion I/O");
                            16'h0a, 16'h170, 16'h171, 16'h172, 16'h173,
                            16'h174, 16'h175, 16'h176, 16'h177, 16'h376,
                            16'h1e8, 16'h1e9, 16'h1ea, 16'h1eb,
                            16'h1ec, 16'h1ed, 16'h1ee, 16'h1ef, 16'h3e6,
                            16'h168, 16'h169, 16'h16a, 16'h16b,
                            16'h16c, 16'h16d, 16'h16e, 16'h16f, 16'h366:
                                assert (disk_present && banner_done)
                                    else $fatal(1, "unexpected disk probe at %04x", port);
                            16'h400, 16'h401, 16'h402, 16'h403: ;
                            16'h500:
                                assert (vga_present && vga_entered && mem_write && state_word(17) == 32'hc0000)
                                    else $fatal(1, "unexpected VGA debug console access");
                            default: begin
                                if (boot_sector_entered && port == 16'h20) begin
                                    // IRQ0 end of interrupt is checked by the timer model.
                                end else if (boot_sector_entered && port == 16'h21) begin
                                    if (mem_write)
                                        pic_mask <= data;
                                end else if (disk_present && banner_done && (port == 16'h70 || port == 16'h71)) begin
                                    if (port == 16'h70 && mem_write)
                                        cmos_index <= data;
                                end else begin
                                    assert (io_event < IO_EVENTS &&
                                            {16'(state_word(8)), port, mem_write, data} == expected_io[io_event])
                                        else $fatal(1, "wrong POST I/O at IP=%04x port=%04x write=%b data=%02x, index=%0d",
                                                    16'(state_word(8)), port, mem_write, data, io_event);
                                    io_event <= io_event + 1;
                                    if (port == 16'h70)
                                        cmos_index <= data;
                                    if (port == 16'h21)
                                        pic_mask <= data;
                                end
                            end
                        endcase
                    end
                end
            end else if (mem_write && address[31:20] == 0 && address[19:16] != 4'hf &&
                         !(vga_present && address[31:15] == 17'h18)) begin
                for (int lane = 0; lane < 4; lane++)
                    if (mem_be[lane])
                        ram[{address[19:2], 2'(lane)}] <= mem_wdata[8 * lane +: 8];
            end
            if (mem_fetch && state_word(8) == 32'hfff0)
                assert (address[31:4] == 28'hfffffff) else $fatal(1, "wrong high reset alias");
        end
    end

    function automatic bit text_contains(input string banner, input int stride = 1);
        // A mode 3 text cell is a character byte followed by its attribute.
        for (int i = 0; i <= 80 * 25 - banner.len(); i += stride) begin
            bit banner_match;
            banner_match = 1;
            for (int j = 0; j < banner.len(); j++) begin
                if (ram['hb8000 + 2*(i+j)] != banner.getc(j)) begin
                    banner_match = 0;
                    break;
                end
            end
            if (banner_match)
                return 1;
        end
        return 0;
    endfunction

    initial begin
        string image_path, vga_path;
        assert ($value$plusargs("rom=%s", image_path)) else $fatal(1, "missing BIOS path");
        $readmemh(image_path, rom);
        vga_present = $value$plusargs("vga=%s", vga_path);
        if (vga_present)
            $readmemh(vga_path, vga_rom);
        disk_present = $value$plusargs("disk=%s", disk_path);
        assert (!disk_present || vga_present) else $fatal(1, "ATA boot requires VGA");
        ram['h470] = 8'hff;
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;
        retired = 0;
        timer_done = 0;
        pic_done = 0;
        vga_entered = 0;
        banner_done = 0;
        int19_entered = 0;
        boot_sector_entered = 0;

        for (int cycle = 0; cycle < (disk_present ? 100_000_000 : 30_000_000); cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!halted && !shutdown && ferr_n)
                else $fatal(1, "POST stopped at %08x:%08x, HLT=%b shutdown=%b, retired=%0d, sectors=%0d",
                            state_word(17), state_word(8), halted, shutdown, retired, sectors_read);
            if (retire) begin
                if (retired == 0)
                    assert (state_word(8) == 32'he05b && state_word(17) == 32'hf0000)
                        else $fatal(1, "BIOS reset jump did not reach POST");
                retired++;
                if (state_word(17) == 32'hf0000 && state_word(8) == 32'he0eb) begin
                    assert (io_event == 11 && {ram['h23], ram['h22], ram['h21], ram['h20]} == 32'hf000_fea5 &&
                            {ram['h414], ram['h413]} == 16'h027f && ram['h470] == 0)
                        else $fatal(1, "POST did not initialize the timer vector and BIOS data area");
                    timer_done = 1;
                end
                if (state_word(17) == 32'hc0000 && state_word(8) == 32'h3)
                    vga_entered = 1;
                if (state_word(17) == 32'hf0000 && state_word(8) == 32'he1f5) begin
                    assert ({ram['h46f], ram['h46e], ram['h46d], ram['h46c]} == 32'd67782 &&
                            {ram['h411], ram['h410]} == 16'h0002 &&
                            {ram['h43], ram['h42], ram['h41], ram['h40]} == 32'hf000_f065)
                        else $fatal(1, "wrong BIOS tick count, equipment word or video vector at PIC setup");
                    pic_done = 1;
                    if (!vga_present)
                        break;
                end
                if (vga_present && state_word(17) == 32'hf0000 && state_word(8) == 32'he232) begin
                    assert (vga_entered && vga_writes > 0 &&
                            {ram['h43], ram['h42], ram['h41], ram['h40]} == 32'hc000_0147 &&
                            ram['h449] == 8'h03 && {ram['h44b], ram['h44a]} == 16'd80 &&
                            text_contains("Bochs 3.1.devel BIOS - build:"))
                        else $fatal(1, "VGA POST incomplete");
                    banner_done = 1;
                    if (!disk_present)
                        break;
                end
                if (disk_present && state_word(17) == 32'hf0000 && state_word(8) == 32'he6f2) begin
                    assert (banner_done && identifies == 1 && ram['h475] == 1)
                        else $fatal(1, "POST reached INT 19h without identifying the ATA disk");
                    int19_entered = 1;
                    $display("Bochs POST completed at INT 19h after %0d retirements", retired);
                end
                if (disk_present && state_word(17) == 0 && state_word(8) == 32'h7c00 && !boot_sector_entered) begin
                    assert (int19_entered && read_mbr && {ram['h7dff], ram['h7dfe]} == 16'haa55 &&
                            8'(state_word(2)) == 8'h80)
                        else $fatal(1, "incorrect BIOS boot-sector handoff");
                    boot_sector_entered = 1;
                    $display("BIOS handed drive 80h to the MBR at 0000:7C00");
                end
                if (boot_sector_entered && retired % 1024 == 0 && text_contains("I486 DOS BOOT OK", 80))
                    break;
            end
        end
        assert (pic_done && timer_done && io_event == IO_EVENTS)
            else $fatal(1, "POST did not complete PIC setup, last IP=%08x, I/O=%0d, keyboard polls=%0d", state_word(8), io_event, flush_polls);
        assert (keyboard_done && keyboard_command == KEYBOARD_COMMANDS && keyboard_reads == 6 &&
                keyboard_pending == 0 && keyboard_mode == 8'h61 && flush_polls == 8191)
            else $fatal(1, "incomplete keyboard initialization: commands=%0d reads=%0d polls=%0d",
                        keyboard_command, keyboard_reads, flush_polls);
        if (disk_present) begin
            assert (boot_sector_entered && text_contains("I486 DOS BOOT OK", 80)) else begin
                for (int row = 0; row < 25; row++) begin
                    for (int col = 0; col < 80; col++) begin
                        logic [7:0] ch;
                        ch = ram['hb8000 + 2*(row*80 + col)];
                        $write("%c", ch >= 32 && ch <= 126 ? ch : 8'h20);
                    end
                    $write("\n");
                end
                $fatal(1, "DOS boot incomplete at %08x:%08x, retired=%0d, sectors=%0d, timer IRQs=%0d, ticks=%0d, PIC mask=%02x",
                       state_word(17), state_word(8), retired, sectors_read, timer_irqs,
                       {ram['h46f], ram['h46e], ram['h46d], ram['h46c]}, pic_mask);
            end
            assert (timer_irqs > 0 && {ram['h46f], ram['h46e], ram['h46d], ram['h46c]} > 32'd67782)
                else $fatal(1, "DOS boot did not use the emulated PIT interrupt");
            $display("PASS: Bochs POST and FreeDOS shell booted, %0d retirements, %0d ATA sectors and %0d timer IRQs",
                     retired, sectors_read, timer_irqs);
        end else if (vga_present) begin
            assert (banner_done) else $fatal(1, "VGA POST timed out");
            $display("PASS: Bochs BIOS and VGA option ROM returned after banner, %0d retirements", retired);
        end else begin
            $display("PASS: Bochs legacy BIOS reached PIC initialization, %0d retirements and %0d exact I/O events",
                     retired, io_event);
        end
        $finish;
    end
endmodule
