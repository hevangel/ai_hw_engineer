// Minimal PC motherboard for Linux 1.2.13 bring-up.
module tb_linux #(
    parameter int CPU = 486,
    /* verilator lint_off UNUSEDPARAM */
    parameter logic [7:0] RESET_ID = 8'h00,
    parameter bit HAS_FPU = 1'b1,
    parameter bit FIXED_ET = 1'b0,
    parameter bit A_STEP = 1'b0,
    parameter bit AM5X86 = 1'b0,
    parameter bit WRITE_BACK = 1'b1
    /* verilator lint_on UNUSEDPARAM */
);
    // Cyrix profiles: 4861 Cx486DLC (386DX pins), 4862 Cx486SLC (386SX pins)
    // and 4863 Cx486DX. The first two keep the 386 bus handshake. 5861 is the
    // Cyrix 5x86; WRITE_BACK selects its cache mode.
    localparam bit CYRIX_386_PINS = CPU == 4861 || CPU == 4862;
    localparam bit I486 = CPU != 386 && !CYRIX_386_PINS;
    localparam int RAM_BYTES = 8 * 1024 * 1024;
    localparam int DEFAULT_TICK_PERIOD = 32768;
    logic clk = 0, rst_n = 0;
    /* verilator lint_off UNUSEDSIGNAL */
    logic core_clk = 0;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0] ram [RAM_BYTES];
    logic [7:0] rom [65536];
    logic valid, io_cycle, write_cycle, inta, inta_first, special, shutdown, halted;
    logic [31:2] word_addr;
    logic [31:0] address, wdata, rdata;
    logic [3:0] be;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [1791:0] state_data;
    /* verilator lint_on UNUSEDSIGNAL */
    logic intr;
    int identifies, sectors_read, timer_irqs, disk_irqs;
    logic ata_selected, ata_irq, unused_read_mbr;
    logic [31:0] ata_rdata;
    string disk_path;

    logic [7:0] master_mask, slave_mask, master_base, slave_base;
    logic [2:0] master_init, slave_init;
    logic [2:0] pending, in_service;
    logic last_ata_irq, keyboard_ack;
    typedef enum logic [1:0] {Timer, Disk, Keyboard} irq_source_t;
    irq_source_t irq_latched, irq_source;
    logic timer_request, disk_request, keyboard_request;
    int countdown, tick_period;
    int snoop_count, hitm_count;   // Am5x86 only
    logic timer_enabled;
    logic [6:0] rtc_index;
    logic rtc_uip;
    logic [7:0] vga_index;
    logic [7:0] crtc [256];
    bit protected_mode, paged, user_mode, trace_io;
    bit seen_port [65536];

    assign address = {word_addr, 2'b0};
    assign timer_request = pending[0] && !master_mask[0] && !in_service[0];
    assign disk_request = pending[1] && !master_mask[2] && !slave_mask[6] && !in_service[1];
    assign keyboard_request = pending[2] && !master_mask[1] && !in_service[2];
    assign intr = timer_request || keyboard_request || disk_request;
    assign irq_source = ((!I486 || AM5X86) && !inta_first) ? irq_latched :
                        timer_request ? Timer : keyboard_request ? Keyboard : Disk;

    if (!AM5X86) begin : no_snoops
        assign snoop_count = 0;
        assign hitm_count = 0;
    end
    if (CPU == 80486) begin : pipeline486
        assign {inta_first, special} = '0;
        /* verilator lint_off PINCONNECTEMPTY */
        i486_boot_bus cpu (
            .clk, .rst_n, .intr, .a20m_n(1'b1), .mem_rdata(rdata), .mem_valid(valid), .mem_inta(inta),
            .mem_write(write_cycle), .mem_io(io_cycle), .mem_fetch(), .mem_addr(word_addr),
            .mem_be(be), .mem_wdata(wdata), .io_ip(), .retire(), .halted,
            .unsupported(shutdown), .debug_state(state_data)
        );
        /* verilator lint_on PINCONNECTEMPTY */
    end else if (CPU == 5861) begin : cx5x86
        assign {inta_first, special} = '0;
        /* verilator lint_off PINCONNECTEMPTY */
        cyrix_cx5x86_boot_bus #(.WRITE_BACK(WRITE_BACK)) cpu (
            .clk, .rst_n, .intr, .a20m_n(1'b1), .mem_rdata(rdata), .mem_valid(valid), .mem_inta(inta),
            .mem_write(write_cycle), .mem_io(io_cycle), .mem_fetch(), .mem_addr(word_addr),
            .mem_be(be), .mem_wdata(wdata), .io_ip(), .retire(), .halted,
            .unsupported(shutdown), .debug_state(state_data)
        );
        /* verilator lint_on PINCONNECTEMPTY */
    end else if (AM5X86) begin : am5x86
        // Bus pins with one wait-free data edge per clock. The upper-memory
        // area is not cacheable. A second bus master snoops lines that the
        // processor used recently, half of the time with INV high.
        logic unused_smiact, unused_ferr, unused_hlda, hitm_n, unused_breq, blast_n;
        logic unused_plock, unused_lock, unused_cache, unused_pcd, unused_pwt, unused_pchk;
        logic unused_always, unused_bus, unused_addr, unused_data, unused_cache_oe, unused_hitm_oe;
        logic unused_retire, unused_grant, ads_n, mio, dc, ready;
        logic [3:0] be_n, unused_dp;
        logic ahold, eads_n, inv, cycle_parity;
        logic [31:4] snoop_line, history [16];
        logic [3:0] newest;
        logic [9:0] interval;
        assign io_cycle = !mio;
        assign inta = !mio && !dc && !write_cycle;
        assign inta_first = inta && word_addr == 1;
        assign special = !mio && !dc && write_cycle;
        assign be = ~be_n;
        assign valid = ready;
        always_ff @(posedge clk) begin
            if (!rst_n) begin
                ready <= 0;
                ahold <= 0; eads_n <= 1; inv <= 0; interval <= 0; newest <= 0;
                cycle_parity <= 0;
                snoop_line <= 0; hitm_count <= 0; snoop_count <= 0;
                for (int entry = 0; entry < 16; entry++) history[entry] <= 0;
            end else begin
                ready <= !ads_n || (ready && blast_n);
                if (!ads_n && mio && !ahold) begin
                    newest <= newest + 1;
                    history[newest] <= word_addr[31:4];
                end
                interval <= interval + 1;
                case (interval)
                    10'd1000: ahold <= 1;
                    10'd1004: begin
                        eads_n <= 0; snoop_line <= history[newest - 4'd3]; inv <= cycle_parity;
                    end
                    10'd1005: begin eads_n <= 1; cycle_parity <= !cycle_parity; end
                    10'd1007: begin
                        snoop_count <= snoop_count + 1;
                        if (!hitm_n) hitm_count <= hitm_count + 1;
                    end
                    10'd1020: ahold <= 0;
                    default: ;
                endcase
            end
        end
        amd_am5x86 cpu (
            .clk, .core_clk, .rst_n, .clkmul(1'b0), .wb_wt_n(WRITE_BACK), .up_n(1'b1), .intr, .nmi(1'b0),
            .smi_n(1'b1), .smiact_n(unused_smiact), .sreset(1'b0), .stpclk_n(1'b1),
            .ignne_n(1'b1), .ferr_n(unused_ferr), .a20m_n(1'b1), .flush_n(1'b1), .hold(1'b0),
            .ahold, .eads_n, .inv, .a_i(snoop_line), .boff_n(1'b1), .hlda(unused_hlda), .hitm_n,
            .breq(unused_breq),
            .ken_n(!(mio && address < RAM_BYTES && address[31:16] >= 16'h0010) &&
                   !(mio && address[31:16] < 16'h000a)),
            .bs8_n(1'b1), .bs16_n(1'b1), .ready_n(1'b1), .brdy_n(!ready), .d_i(rdata),
            .dp_i('0), .ads_n, .blast_n, .plock_n(unused_plock),
            .lock_n(unused_lock), .cache_n(unused_cache), .a_o(word_addr), .be_n, .mio_o(mio),
            .dc_o(dc), .wr_o(write_cycle), .pcd_o(unused_pcd), .pwt_o(unused_pwt), .d_o(wdata),
            .dp_o(unused_dp), .pchk_n(unused_pchk), .always_oe(unused_always),
            .bus_oe(unused_bus), .addr_oe(unused_addr), .d_oe(unused_data),
            .cache_oe(unused_cache_oe), .hitm_oe(unused_hitm_oe), .retire(unused_retire),
            .halted, .shutdown, .stop_grant(unused_grant), .debug_state(state_data)
        );
    end else if (CPU == 4863) begin : cxdx
        logic unused_first, unused_follow, unused_last, unused_fetch;
        logic unused_lock, unused_pcd, unused_pwt, unused_retire, unused_ferr;
        assign inta_first = 0;
        // Cache RAM below 640K and above 1M, as the board's KEN# would.
        cyrix_cx486dx cpu (
            .clk, .rst_n, .intr, .nmi(1'b0), .ignne_n(1'b1), .a20m_n(1'b1),
            .ferr_n(unused_ferr), .flush(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
            .mem_valid(valid), .mem_fill_first(unused_first),
            .mem_fill_follow(unused_follow), .mem_fill_last(unused_last), .mem_addr(word_addr),
            .mem_write(write_cycle), .mem_be(be), .mem_wdata(wdata), .mem_io(io_cycle),
            .mem_fetch(unused_fetch), .mem_locked(unused_lock), .mem_inta(inta),
            .mem_special(special), .mem_pcd(unused_pcd), .mem_pwt(unused_pwt),
            .mem_ready(valid), .mem_rdata(rdata), .mem_cacheable(address < 32'ha0000 ||
                (address >= 32'h100000 && address < RAM_BYTES)),
            .retire(unused_retire), .halted, .shutdown, .debug_state(state_data)
        );
    end else if (I486) begin : dx486
        logic unused_first, unused_follow, unused_last, unused_fetch;
        logic unused_lock, unused_pcd, unused_pwt, unused_retire, unused_ferr;
        assign inta_first = 0;
        i486_reference #(
            .RESET_ID(RESET_ID), .HAS_FPU(HAS_FPU), .FIXED_ET(FIXED_ET), .A_STEP(A_STEP)
        ) cpu (
            .clk, .rst_n, .intr, .nmi(1'b0), .ignne_n(1'b1), .a20m_n(1'b1),
            .ferr_n(unused_ferr), .flush(1'b0), .snoop_valid(1'b0), .snoop_addr('0),
            .mem_valid(valid), .mem_fill_first(unused_first),
            .mem_fill_follow(unused_follow), .mem_fill_last(unused_last), .mem_addr(word_addr),
            .mem_write(write_cycle), .mem_be(be), .mem_wdata(wdata), .mem_io(io_cycle),
            .mem_fetch(unused_fetch), .mem_locked(unused_lock), .mem_inta(inta),
            .mem_special(special), .mem_pcd(unused_pcd), .mem_pwt(unused_pwt),
            .mem_ready(valid), .mem_rdata(rdata), .mem_cacheable(1'b0),
            .retire(unused_retire), .halted, .shutdown, .debug_state(state_data)
        );
    end else if (CPU == 4861) begin : dlc
        logic ads_n, mio, dc, unused_lock, unused_doe, unused_hlda;
        int cache_hits;
        always_ff @(posedge clk)
            if (!rst_n) valid <= 0;
            else valid <= !ads_n;
        assign io_cycle = !mio;
        assign inta = !mio && !dc && !write_cycle;
        assign inta_first = inta && word_addr == 1;
        assign special = mio && !dc && write_cycle;
        logic [3:0] be_n;
        assign be = ~be_n;
        cyrix_cx486dlc cpu (
            .clk, .rst_n, .ads_n, .a_o(word_addr), .be_n, .mio_o(mio), .dc_o(dc),
            .wr_o(write_cycle), .lock_n(unused_lock), .d_o(wdata), .d_oe(unused_doe),
            .d_i(rdata), .ready_n(1'b0), .bs16_n(1'b1), .hold(1'b0), .hlda(unused_hlda),
            .ken_n(1'b1), .flush_n(1'b1), .a20m_n(1'b1), .cp_present_i(1'b0), .pereq_i(1'b0),
            .busy_n(1'b1), .error_n(1'b1), .intr_i(intr), .nmi_i(1'b0),
            .dbg_state_o(state_data), .halted_o(halted), .shutdown_o(shutdown)
        );
        always_ff @(posedge clk)
            if (!rst_n) cache_hits <= 0;
            else if (cpu.front.fresh && cpu.front.hit) cache_hits <= cache_hits + 1;
        final $display("Cx486DLC on-chip cache read hits: %0d", cache_hits);
    end else if (CPU == 4862) begin : slc
        logic ads_n, mio, dc, bhe_n, ble_n, unused_lock, unused_doe, unused_hlda;
        logic [23:1] half_addr;
        logic [15:0] half_wdata;
        int cache_hits;
        always_ff @(posedge clk)
            if (!rst_n) valid <= 0;
            else valid <= !ads_n;
        assign io_cycle = !mio;
        assign inta = !mio && !dc && !write_cycle;
        assign inta_first = inta && word_addr == 1;
        assign special = mio && !dc && write_cycle;
        // 16-bit lanes onto the 32-bit bench; the top 64K of the 24-bit
        // space is the boot ROM.
        assign word_addr = {(mio && half_addr[23:16] == 8'hff) ? 8'hff : 8'h00,
                            half_addr[23:2]};
        assign be = half_addr[1] ? {!bhe_n, !ble_n, 2'b00} : {2'b00, !bhe_n, !ble_n};
        assign wdata = {half_wdata, half_wdata};
        cyrix_cx486slc cpu (
            .clk, .rst_n, .ads_n, .a_o(half_addr), .bhe_n, .ble_n, .mio_o(mio), .dc_o(dc),
            .wr_o(write_cycle), .lock_n(unused_lock), .d_o(half_wdata), .d_oe(unused_doe),
            .d_i(half_addr[1] ? rdata[31:16] : rdata[15:0]), .ready_n(1'b0),
            .hold(1'b0), .hlda(unused_hlda),
            .ken_n(1'b1), .flush_n(1'b1), .a20m_n(1'b1), .cp_present_i(1'b0), .pereq_i(1'b0),
            .busy_n(1'b1), .error_n(1'b1), .intr_i(intr), .nmi_i(1'b0),
            .dbg_state_o(state_data), .halted_o(halted), .shutdown_o(shutdown)
        );
        always_ff @(posedge clk)
            if (!rst_n) cache_hits <= 0;
            else if (cpu.front.fresh && cpu.front.hit) cache_hits <= cache_hits + 1;
        final $display("Cx486SLC on-chip cache read hits: %0d", cache_hits);
    end else begin : dx386
        logic ads_n, mio, dc, unused_lock, unused_doe, unused_hlda, unused_boundary;
        always_ff @(posedge clk)
            if (!rst_n) valid <= 0;
            else valid <= !ads_n;
        assign io_cycle = !mio;
        assign inta = !mio && !dc && !write_cycle;
        assign inta_first = inta && word_addr == 1;
        assign special = mio && !dc && write_cycle;
        logic [3:0] be_n;
        assign be = ~be_n;
        intel_80386dx cpu (
            .clk, .rst_n, .ads_n, .a_o(word_addr), .be_n, .mio_o(mio), .dc_o(dc),
            .wr_o(write_cycle), .lock_n(unused_lock), .d_o(wdata), .d_oe(unused_doe),
            .d_i(rdata), .ready_n(1'b0), .na_n(1'b1), .bs16_n(1'b1), .hold(1'b0),
            .hlda(unused_hlda), .cp_present_i(1'b0), .pereq_i(1'b0), .busy_n(1'b1),
            .error_n(1'b1), .intr_i(intr), .nmi_i(1'b0), .rep_stop_i(1'b0),
            .dbg_load_i(1'b0), .dbg_idx_i('0), .dbg_data_i('0), .pf_flush_i(1'b0),
            .dbg_state_o(state_data), .boundary_o(unused_boundary), .halted_o(halted),
            .shutdown_o(shutdown)
        );
    end

    post_ata ata (
        .clk, .rst_n, .enabled(1'b1), .image_path(disk_path),
        .valid(valid && io_cycle && !inta && !special), .write_cycle, .address(address[15:0]),
        .be, .wdata, .selected(ata_selected), .rdata(ata_rdata),
        .identifies, .sectors_read, .read_mbr(unused_read_mbr), .irq(ata_irq)
    );

    function automatic logic [7:0] port_read(input logic [15:0] port);
        case (port)
            16'h20: return {5'b0, pending[1], pending[2], pending[0]};
            16'h21: return master_mask;
            16'ha0: return {1'b0, pending[1], 6'b0};
            16'ha1: return slave_mask;
            16'h60: return keyboard_ack ? 8'hfa : 8'h00;
            16'h61: return 0;
            16'h64: return {7'b0, keyboard_ack};
            16'h71: case (rtc_index)
                7'h07, 7'h08: return 1;
                7'h09: return 8'h95;
                7'h0a: return {rtc_uip, 7'b0100110};
                7'h0b: return 2; // BCD, 24-hour format.
                default: return 0;
            endcase
            16'h3d4: return vga_index;
            16'h3d5: return crtc[vga_index];
            default: return 8'hff;
        endcase
    endfunction

    always_comb begin
        rdata = '1;
        if (inta) begin
            if (!inta_first) begin
                case (irq_source)
                    Timer: rdata[7:0] = master_base;
                    Keyboard: rdata[7:0] = master_base + 8'd1;
                    Disk: rdata[7:0] = slave_base + 8'd6;
                    default: ;
                endcase
            end
        end else if (io_cycle && ata_selected) begin
            rdata = ata_rdata;
        end else begin
            for (int lane = 0; lane < 4; lane++) begin
                if (io_cycle)
                    rdata[8 * lane +: 8] = port_read(address[15:0] + 16'(lane));
                else if (address[31:16] == 16'hffff || address[31:16] == 16'h000f)
                    rdata[8 * lane +: 8] = rom[{address[15:2], 2'(lane)}];
                else if (address < RAM_BYTES)
                    rdata[8 * lane +: 8] = ram[{address[22:2], 2'(lane)}];
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            master_mask <= '1;
            slave_mask <= '1;
            master_base <= 8'h08;
            slave_base <= 8'h70;
            master_init <= 0;
            slave_init <= 0;
            pending <= 0;
            in_service <= 0;
            last_ata_irq <= 0;
            irq_latched <= Timer;
            keyboard_ack <= 0;
            timer_enabled <= 0;
            timer_irqs <= 0;
            disk_irqs <= 0;
            countdown <= tick_period;
            rtc_index <= 0;
            rtc_uip <= 1;
            vga_index <= 0;
        end else begin
            last_ata_irq <= ata_irq;
            if (ata_irq && !last_ata_irq)
                pending[1] <= 1;
            if (timer_enabled) begin
                countdown <= countdown - 1;
                if (countdown == 0) begin
                    countdown <= tick_period;
                    pending[0] <= 1;
                end
            end

            if (valid && io_cycle && !inta && !special && !write_cycle &&
                address[15:0] == 16'h70 && be[1] && rtc_index == 7'h0a)
                rtc_uip <= !rtc_uip;

            if (valid && io_cycle && !inta && !special && !write_cycle &&
                address[15:0] == 16'h60 && be[0])
                keyboard_ack <= 0;

            if (valid && inta) begin
                if (inta_first)
                    irq_latched <= irq_source;
                else begin
                    pending[irq_source] <= 0;
                    in_service[irq_source] <= 1;
                    if (irq_source == Timer) timer_irqs <= timer_irqs + 1;
                    if (irq_source == Disk) disk_irqs <= disk_irqs + 1;
                end
            end else if (valid && !special && write_cycle) begin
                for (int lane = 0; lane < 4; lane++) begin
                    logic [15:0] port;
                    logic [7:0] data;
                    port = address[15:0] + 16'(lane);
                    data = wdata[8 * lane +: 8];
                    if (be[lane] && io_cycle) begin
                        if (trace_io && !seen_port[port]) begin
                            $display("I/O %04x <- %02x at %08x", port, data, state_data[8*32 +: 32]);
                            seen_port[port] <= 1;
                        end
                        case (port)
                            16'h20: if (data[4]) master_init <= 1;
                                    else if (data[5]) begin
                                        if (data[6] ? data[2:0] == 0 : in_service[0])
                                            in_service[0] <= 0;
                                        else if (data[6] ? data[2:0] == 1 : in_service[2])
                                            in_service[2] <= 0;
                                    end
                            16'ha0: if (data[4]) slave_init <= 1;
                                    else if (data[5]) in_service[1] <= 0;
                            16'h21: if (master_init != 0) begin
                                        if (master_init == 1) master_base <= data;
                                        master_init <= master_init == 3 ? 0 : master_init + 1'b1;
                                    end else master_mask <= data;
                            16'ha1: if (slave_init != 0) begin
                                        if (slave_init == 1) slave_base <= data;
                                        slave_init <= slave_init == 3 ? 0 : slave_init + 1'b1;
                                    end else slave_mask <= data;
                            16'h40: timer_enabled <= 1;
                            16'h60: begin
                                keyboard_ack <= 1;
                                pending[2] <= 1;
                            end
                            16'h70: rtc_index <= data[6:0];
                            16'h3d4: vga_index <= data;
                            16'h3d5: crtc[be[0] ? wdata[7:0] : vga_index] <= data;
                            default: ;
                        endcase
                    end else if (be[lane] && address < RAM_BYTES && address[31:16] != 16'h000f)
                        ram[{address[22:2], 2'(lane)}] <= data;
                end
            end
        end
    end

    function automatic int video_address(input int row, input int col);
        return 'hb8000 + ((2*(int'({crtc[12], crtc[13]}) + row*80 + col)) & 'h7fff);
    endfunction

    function automatic bit screen_line(input int row, input string str);
        for (int col = 0; col < str.len(); col++)
            if (ram[video_address(row, col)] != str.getc(col))
                return 0;
        return 1;
    endfunction

    task automatic dump_screen;
        for (int row = 0; row < 25; row++) begin
            for (int col = 0; col < 80; col++) begin
                logic [7:0] ch;
                ch = ram[video_address(row, col)];
                $write("%c", ch >= 32 && ch <= 126 ? ch : 32);
            end
            $write("\n");
        end
    endtask

    task automatic load_ram(input string path, input int offset);
        int fd, count;
        fd = $fopen(path, "rb");
        assert (fd != 0) else $fatal(1, "cannot open %s", path);
        count = $fread(ram, fd, offset);
        assert (count > 0 && $fgetc(fd) == -1) else $fatal(1, "cannot load %s", path);
        $fclose(fd);
    endtask

    function automatic bit has_screen_line(input string str);
        for (int row = 0; row < 25; row++)
            if (screen_line(row, str))
                return 1;
        return 0;
    endfunction

    initial begin
        string directory;
        int fd, max_cycles;
        bit passed;
        assert ($value$plusargs("media=%s", directory)) else $fatal(1, "missing media directory");
        trace_io = $test$plusargs("trace_io");
        if (!$value$plusargs("tick_period=%d", tick_period)) tick_period = DEFAULT_TICK_PERIOD;
        if (!$value$plusargs("max_cycles=%d", max_cycles)) max_cycles = 120_000_000;
        load_ram({directory, "/params.bin"}, 'h90000);
        load_ram({directory, "/kernel.bin"}, 'h100000);
        fd = $fopen({directory, "/reset.bin"}, "rb");
        assert (fd != 0 && $fread(rom, fd) == $size(rom)) else $fatal(1, "cannot load reset ROM");
        $fclose(fd);
        disk_path = {directory, "/root.img"};

        repeat (2) begin
            #1 clk = 1;
            core_clk = 1;
            #1 clk = 0;
            core_clk = 0;
        end
        rst_n = 1;
        for (int cycle = 0; cycle < max_cycles; cycle++) begin
            #1 clk = 1;
            core_clk = 1;
            #1 clk = 0;
            core_clk = 0;
            // The Am5x86 core runs at four times the bus clock.
            if (AM5X86) repeat (3) begin
                #1 core_clk = 1;
                #1 core_clk = 0;
            end
            protected_mode |= state_data[34*32];
            paged |= state_data[34*32 + 31];
            user_mode |= state_data[11*32 +: 2] == 3;
            if (shutdown || (halted && !state_data[9*32 + 9]))
                break;
            if (trace_io && cycle % 1_000_000 == 0)
                $display("Clock %0d: CS=%04x EIP=%08x IF=%b IRQs=%0d/%0d ATA=%0d/%0d",
                         cycle, state_data[11*32 +: 16], state_data[8*32 +: 32],
                         state_data[9*32 + 9], timer_irqs, disk_irqs, identifies, sectors_read);
            if (cycle % 4096 == 0) begin
                if (has_screen_line("LINUX BRINGUP FAILED")) begin
                    dump_screen();
                    $fatal(1, "Linux user-space smoke tests failed");
                end
                if (has_screen_line("LINUX BRINGUP OK")) begin
                    assert (protected_mode && paged && user_mode && timer_irqs > 0 &&
                            identifies > 0 && disk_irqs > 0 && sectors_read > 0)
                        else $fatal(1, "Linux bring-up missed an architectural checkpoint");
                    assert (has_screen_line("1.2.13") && has_screen_line(CPU != 386 ? "i486" : "i386"))
                        else $fatal(1, "uname did not report Linux 1.2.13 and the expected CPU");
                    dump_screen();
                    $display("PASS: i%0d Linux 1.2.13, %0d clocks, %0d timer IRQs, %0d disk IRQs, %0d sectors",
                             CPU, cycle, timer_irqs, disk_irqs, sectors_read);
                    if (AM5X86) begin
                        assert (snoop_count > 0 && (hitm_count > 0) == WRITE_BACK)
                            else $fatal(1, "Linux bring-up missed the snoop checkpoint");
                        $display("PASS: Am5x86 %s, %0d snoops, %0d answered with HITM#",
                                 WRITE_BACK ? "write-back" : "write-through", snoop_count, hitm_count);
                    end
                    passed = 1;
                    break;
                end
            end
        end
        if (!passed) begin
            dump_screen();
            $fatal(1, "i%0d Linux boot stopped: CS=%04x EIP=%08x CR0=%08x CR2=%08x CR3=%08x IRQs=%0d/%0d ATA=%0d/%0d masks=%02x/%02x",
                   CPU, state_data[11*32 +: 16], state_data[8*32 +: 32],
                   state_data[34*32 +: 32], state_data[35*32 +: 32], state_data[36*32 +: 32],
                   timer_irqs, disk_irqs, identifies, sectors_read, master_mask, slave_mask);
        end
        $finish;
    end
endmodule
