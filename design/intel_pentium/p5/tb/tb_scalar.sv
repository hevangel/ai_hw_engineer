module tb_scalar;
    logic intr = 0, intr_ack, halted;
    logic [7:0] intr_vector = 0;
    logic clk = 0, rst_n = 0;
    logic ads_n, cache_n, brdy_n = 1, ken_n = 0;
    logic [31:3] addr;
    logic [15:0] port, out_port;
    logic [7:0] be_n, op;
    logic [31:0] io_out, io_in, out_value;
    logic [2:0] io_size, expected_size;
    logic [63:0] data_in;
    logic io_valid, io_write, io_ready = 0, retire, unsupported;
    logic [31:0] pc, next_pc;
    logic [15:0] cs, ip, flags;
    logic [127:0] gpr, gpr_hi;
    logic [7:0] rom [65536];
    logic mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_ready = 0;
    logic [31:0] mem_addr, mem_out;
    logic [31:0] mem_in;
    logic [15:0] ds, es, ss;
    logic [31:0] cr0, gdtr_base, idtr_base;
    logic [31:0] ldtr_base, fs_base, gs_base;
    logic [15:0] ldtr, ldtr_limit;
    logic [15:0] gdtr_limit, idtr_limit;
    localparam int DISK_RAM = 16 * 1024 * 1024;
    localparam int EXT_KIB = DISK_RAM / 1024 - 1024;
    logic [7:0] ram [0:DISK_RAM-1];
    localparam logic [8:0] COMMANDS [9] = '{
        9'h1aa, 9'h1ab, 9'h1ae, 9'h1a8, 9'h0ff, 9'h0f5, 9'h160, 9'h061, 9'h0f4
    };
    localparam logic [15:0] PIC [10] = '{
        16'h2011, 16'ha011, 16'h2108, 16'ha170, 16'h2104,
        16'ha102, 16'h2101, 16'ha101, 16'h21b8, 16'ha18f
    };
    `include "tb/ata.svh"
    p5_scalar dut (.*);

    function automatic logic [31:0] ram32(input int a);
        return {ram[a+3],ram[a+2],ram[a+1],ram[a]};
    endfunction

    // Physical 512-byte regions used by the disk boot path.
    function automatic logic dos_code_sector(input logic [31:9] region_id);
        return region_id inside {
            23'h3, 23'h4, 23'h6, 23'h7, [23'h8:23'hb], [23'hf:23'h11], 23'h14,
            [23'h17:23'h1e], [23'h1f:23'h24], 23'h28, 23'h29, [23'h2c:23'h38],
            [23'h3a:23'h3c], [23'h3e:23'h42], [23'h43:23'h4c],
            [23'ha8:23'haa], [23'hae:23'hb1], 23'hb5, 23'hba, [23'hc2:23'hc5], [23'hc7:23'hcb],
            [23'hcd:23'he0], [23'he8:23'hf4],
            [23'hf7:23'hf9], 23'hfc, [23'h111:23'h113], 23'h11f, 23'h122, 23'h123, 23'h129, 23'h12a,
            // Additional regions fetched by the 1,501,890-row DOS/16M reference.
            23'he1, [23'he3:23'he6], 23'hfd, 23'h101, 23'h104, 23'h10c, 23'h116,
            23'h121, 23'h12f, [23'h132:23'h133], [23'h139:23'h13a],
            // Additional instruction regions in the 1,700,000-row archive.
            23'hfe, [23'h114:23'h115], 23'h11a, 23'h128,
            23'h130, [23'h828:23'h82a], 23'h82c, [23'h834:23'h835],
            [23'h837:23'h83a], [23'h83d:23'h83f], 23'h842, [23'h845:23'h849],
            [23'h84b:23'h84e], [23'h850:23'h851], [23'h853:23'h855], 23'h857,
            [23'h865:23'h866], 23'h874, [23'h895:23'h896], [23'h8a1:23'h8a4],
            23'h8ab, 23'h8ad, [23'h8f4:23'h8fa], 23'h8fc,
            [23'h901:23'h904], [23'h906:23'h90b], 23'h90d, [23'h90f:23'h914],
            [23'h916:23'h917],
            [23'h4d7:23'h4dd],
            [23'h4e3:23'h4e6], [23'h4e9:23'h4ec], [23'h4f0:23'h4fc]
        };
    endfunction

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    task automatic check_line(input int row, input string line, input logic [7:0] color);
        for (int col=0; col<80; col++) begin
            int cell_addr;
            logic [15:0] expected;
            cell_addr = 32'hb8000 + 160*row + 2*col;
            expected = col < line.len() ? {color,line[col]} : 16'h0720;
            if ({ram[cell_addr+1],ram[cell_addr]} != expected)
                $fatal(1,"unexpected VGA cell at row %d column %d",row,col);
        end
    endtask

    task automatic run(input string name, input logic [7:0] response);
        integer fd, count, cycles, stalled, mfd, transactions, expected_count;
        integer owner, size, waits;
        logic write_mem;
        logic [31:0] location;
        logic [31:0] value;
        logic [15:0] mask, expected_ds, expected_es, expected_ss;
        logic [31:0] expected_pc, expected_next, stop;
        logic [15:0] expected_cs, expected_ip, expected_flags;
        logic [127:0] expected_gpr, expected_high;
        logic [7:0] opcode, stop_op;
        logic [1:0] event_type;
        logic [15:0] replies;
        logic [7:0] cmos_index, rtc_a, rtc_b;
        integer resident_reads, device_requests, block_requests, name_checks;
        logic [15:0] device_sp, dpmi_sp;
        int dpmi_returns;
        logic [31:0] expected_gdt;
        bit memory_reported, top_read, allocation_seen, clear_seen;
        integer rtc_writes, mbr_checks, partition_slots;
        logic [7:0] diskette_table [11];
        logic copied_table;
        integer pending, commands, pic_count, attributes, dac_bytes, cells, font_bytes, checksum_reads;
        logic fpu_seen, doom_entered, shell_entered, configured, tables_ready, with_vga, vga_returned, disk;
        integer selections, wakes, eois, bio_entries, serial_calls, printer_calls, dos_eois;
        logic [15:0] ide_ports [4];
        dpmi_sp = 0;
        dpmi_returns = 0;
        expected_gdt = 'h167f0;
        allocation_seen = 0;
        clear_seen = 0;
        memory_reported = 0;
        top_read = 0;
        bio_entries = 0;
        serial_calls = 0;
        printer_calls = 0;
        dos_eois = 0;
        wakes = 0;
        eois = 0;
        ide_ports = '{16'h1f6,16'h176,16'h1ee,16'h16e};
        selections = 0;
        vga_returned = 0;
        disk = name == "disk";
        fpu_seen = 0;
        doom_entered = 0;
        shell_entered = 0;
        configured = 0;
        tables_ready = 0;
        if (disk) ata_reset();
        with_vga = disk || $test$plusargs("vga") && (name == "cold" || name == "warm");
        attributes = 0;
        dac_bytes = 0;
        cells = 0;
        font_bytes = 0;
        checksum_reads = 0;
        for (int i=1048576; i<(disk ? DISK_RAM : 1114112); i++) ram[i] = 0;
        for (int i=0; i<983040; i++) ram[i] = 0;
        $readmemh({"work/",name,".hex"}, rom);
        for (int i=0; i<65536; i++) ram[983040+i] = rom[i];
        fd = $fopen({"work/",name,".trace"}, "r");
        if (fd == 0 || $fscanf(fd,"%d %h %h",count,stop,stop_op) != 3)
            $fatal(1, "missing trace %s", name);
        mfd = $fopen({"work/",name,".mem"}, "r");
        if (mfd == 0) $fatal(1, "missing memory trace");
        pending = 0;
        commands = 0;
        pic_count = 0;
        replies = 0;
        cmos_index = 0;
        rtc_a = 0;
        rtc_b = 0;
        resident_reads = 0;
        device_requests = 0;
        block_requests = 0;
        name_checks = 0;
        device_sp = 0;
        rtc_writes = 0;
        mbr_checks = 0;
        partition_slots = 0;
        copied_table = 0;
        if (with_vga)
            $readmemh("work/vga.hex", ram, 786432, 819199);
        transactions = 0;
        waits = 0;
        mem_ready = 0;
        rst_n = 0;
        tick();
        if (halted || intr_ack) $fatal(1,"reset did not clear halt");
        rst_n = 1;
        io_in = {24'b0,response};
        cycles = 0;
        stalled = 0;
        for (int n=0; n<=count; n++) begin
            while (!retire && !unsupported) begin
                cycles++;
                if (cycles > 16000000) $fatal(1, "timeout %s %d", name,n);
                if (!ads_n && (!cache_n || be_n != 0 ||
                    (addr[31:16] != 16'hffff && addr[31:16] != 16'h000f && addr[31:15] != 17'h18 &&
                     !(disk && dos_code_sector(addr[31:9])))))
                    $fatal(1, "bad fetch at %h PC %h", {addr,3'b0},pc);
                for (int i=0; i<8; i++)
                    data_in[8*i +: 8] = addr[31:16] == 16'hffff ? rom[{addr[15:3],i[2:0]}] : ram[{addr[23:3],i[2:0]}];
                brdy_n = cycles % 3 == 0;
                if (mem_lock != (mem_valid && (op == 8'h87 || op == 8'h86 ||
                    (op == 8'h26 && ram[pc[23:0]+1] == 8'h87) ||
                    ((op == 8'h36 || op == 8'h26) && ram[pc[23:0]+1] == 8'h86))))
                    $fatal(1,"XCHG lock at %h",pc);
                if (mem_valid) begin
                    if (mem_addr > (disk ? DISK_RAM : 1114112) - (mem_dword ? 4 : mem_word ? 2 : 1))
                        $fatal(1,"RAM access out of range at %h",mem_addr);
                    if (waits == 0 && $fscanf(mfd,"%h %h %h %h %h",owner,write_mem,
                        location,size,value) != 5) $fatal(1,"%s step %d extra data request at %h PC %h",name,n,mem_addr,pc);
                    if (owner != n || mem_write != write_mem || location != mem_addr ||
                        size != (mem_dword ? 4 : mem_word ? 2 : 1) || (write_mem && value != mem_out))
                        $fatal(1,"%s step %d write=%b dword=%b word=%b data %h expected %h at %h expected %h",
                               name,n,mem_write,mem_dword,mem_word,mem_out,value,mem_addr,location);
                    waits++;
                    if (waits == 3) begin
                        mem_ready = 1;
                        if (write_mem) begin
                            if (with_vga && mem_addr >= 32'ha0000 && mem_addr < 32'hb0000) begin
                                if (mem_addr != 32'ha0000 + (font_bytes/16)*32 + font_bytes%16 ||
                                    size != 1 || mem_out[7:0] != ram[32'hc258a + font_bytes])
                                    $fatal(1,"bad glyph byte %d at %h",font_bytes,mem_addr);
                                font_bytes++;
                            end
                            if (with_vga && cells < 16384 && mem_addr >= 32'hb8000 && mem_addr < 32'hc0000) begin
                                if (mem_addr != 32'hb8000 + cells*2 || size != 2 || mem_out != 32'h720)
                                    $fatal(1,"bad text clear at %h",mem_addr);
                                cells++;
                            end
                            if (mem_dword) begin
                                ram[mem_addr[23:0]+2] = mem_out[23:16];
                                ram[mem_addr[23:0]+3] = mem_out[31:24];
                            end
                            ram[mem_addr[23:0]] = mem_out[7:0];
                            if (mem_word) ram[mem_addr[23:0]+1] = mem_out[15:8];
                        end else begin
                            mem_in = {mem_dword ? ram[mem_addr[23:0]+3] : 8'b0,
                                      mem_dword ? ram[mem_addr[23:0]+2] : 8'b0,
                                      mem_word ? ram[mem_addr[23:0]+1] : 8'b0,
                                      ram[mem_addr[23:0]]};
                            if (pc == 32'hfa0fc) begin
                                if (mem_addr != 32'hc0000 + checksum_reads || size != 1)
                                    $fatal(1,"checksum address %h",mem_addr);
                                checksum_reads++;
                            end
                            if (disk && mem_addr == DISK_RAM-13 && pc == 'h194c4 &&
                                ram32(DISK_RAM-16) == 32'h5af00fa5)
                                top_read = 1;
                            if (mem_in != value) $fatal(1,"RAM read mismatch %h",mem_addr);
                        end
                        transactions++;
                        waits = 0;
                    end
                end else if (waits != 0) $fatal(1,"request dropped");
                if (io_valid) begin
                    if (disk && (port[15:3] == 13'h3e || port == 16'h3f6))
                        io_in = {16'b0,ata_input(port)};
                    else case (port)
                        16'hcfc: io_in = io_size == 4 ? 32'hffffffff : io_size == 2 ? 32'hffff : 32'hff;
                        16'h64: io_in = {31'b0, pending != 0};
                        16'h60: io_in = {24'b0,replies[7:0]};
                        16'h71: case (cmos_index)
                            23, 48: io_in = disk ? EXT_KIB & 255 : 0;
                            24, 49: io_in = disk ? EXT_KIB >> 8 : 0;
                            61: io_in = disk ? 2 : 0;
                            63: io_in = disk ? 1 : 0;
                            10: io_in = {24'b0,rtc_a};
                            11: io_in = {24'b0,rtc_b};
                            50: io_in = disk ? 32'h19 : 0;
                            9: io_in = disk ? 32'h94 : 0;
                            8: io_in = disk ? 32'h12 : 0;
                            7: io_in = disk ? 32'h31 : 0;
                            15: io_in = {24'b0,response};
                            4: io_in = 32'h12;
                            2: io_in = 32'h34;
                            0: io_in = 32'h56;
                            default: io_in = 0;
                        endcase
                        default: io_in = 0;
                    endcase
                    stalled++;
                    if (stalled == 3) io_ready = 1;
                end
                #1;
                if (!retire) begin
                    if (io_valid && io_ready) begin
                        if (!disk || op != 8'hf3 || port != 16'h1f0 || io_size != 2 ||
                            io_write || ata_command == 0 || stalled != 3)
                            $fatal(1,"invalid PIO transfer");
                        finish_word();
                        stalled = 0;
                    end
                    tick();
                    io_ready = 0;
                    mem_ready = 0;
                    #1;
                end
            end
            if (n == count) begin
                if (disk) begin
                    if (!configured || !tables_ready || !shell_entered || !doom_entered || !fpu_seen)
                        $fatal(1,"DOS allocation incomplete");
                    if (!memory_reported || !top_read || dpmi_returns != 6)
                        $fatal(1,"extended memory or DPMI checks incomplete");
                    if (reads != 54 || pio_words != 607*256 || ata_command != 0)
                        $fatal(1,"incomplete ATA transfers");
                    if (!allocation_seen || !clear_seen) $fatal(1,"extender checkpoints missing");
                    check_line(6,"DOOM BOOT START",7);
                    $fclose(disk_fd);
                end
                if (stop_op == 8'hf4) begin
                    if (!retire || op != stop_op || pc != stop || unsupported)
                        $fatal(1,"missing terminal HLT %s at %h",name,pc);
                    tick();
                    intr = name == "wake";
                    repeat (4) begin
                        #1;
                        if (!halted || retire || intr_ack || mem_valid || io_valid ||
                            ip != stop[15:0] + 16'd1) $fatal(1,"halt changed %s",name);
                        tick();
                    end
                    intr = 0;
                    break;
                end
                if (!unsupported || retire || pc != stop || op != stop_op)
                    $fatal(1, "%s incorrect stop at %h op=%h", name,pc,op);
                if ((name == "es_zero" || name == "mem_zero" || name == "mem_overflow") &&
                    (transactions != expected_count + 1 || mem_valid))
                    $fatal(1,"missing or repeated faulting read");
                repeat (3) tick();
                if (!unsupported || retire || pc != stop) $fatal(1,"stop not sticky");
                break;
            end
            if ($fscanf(fd,"%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h",expected_pc,opcode,
                expected_next,expected_cs,expected_ip,expected_gpr,expected_flags,
                event_type,out_port,out_value,expected_ds,expected_es,expected_ss,
                expected_count,expected_high,mask,expected_size) != 17) $fatal(1,"short trace");
            if (!retire || unsupported || pc != expected_pc || next_pc != expected_next ||
                op != opcode) $fatal(1,"%s step %d PC %h opcode %h next %h retire=%b unsupported=%b",
                                     name,n,pc,op,next_pc,retire,unsupported);
            if (io_valid != (event_type != 0) ||
                (io_valid && (io_write != (event_type == 2) || port != out_port || io_size != expected_size ||
                 (io_write ? io_out : io_in) != out_value || stalled != 3)))
                $fatal(1,"I/O mismatch %h port %h",pc,port);
            if (disk && pc == 'h1e367 && cs == 'h182b) begin
                if (flags[0] || gpr[15:0] != EXT_KIB[15:0])
                    $fatal(1,"extended memory query");
                memory_reported = 1;
            end
            if (disk && cs == 'h70 && (pc == 'h253c9 || pc == 'h253cf))
                dpmi_sp = gpr[79:64];
            if (disk && cs == 'h70 && (pc == 'h253cb || pc == 'h253d1)) begin
                if (flags[0] || gpr[79:64] != dpmi_sp)
                    $fatal(1,"DPMI return status or stack");
                dpmi_returns++;
            end
            if (disk && pc == 'h1d9aa && !allocation_seen) begin
                if (ram32('h100000) != 'h10038 || ram32('h16850) != 'h5f30ffff ||
                    ram32('h16854) != 'h9301 || ram32('h15fd4) != 'h000effc8 ||
                    {ram['h1746b],ram['h1746a]} != 16'h70)
                    $fatal(1,"extended allocation, selector or shifted argument");
                allocation_seen = 1;
            end
            if (disk && pc == 'h1e9d3 && !clear_seen) begin
                if (!allocation_seen || es != 'h60 || gpr[127:112] != 'h2ff || gpr[31:16] != 0)
                    $fatal(1,"extended clear indices");
                for (int i=0; i<'h2ff; i++)
                    if (ram['h100010+i] != 0) $fatal(1,"extended clear byte %d",i);
                clear_seen = 1;
            end
            // Snapshot LGDT's base operand before the extender reuses the
            // pseudo-descriptor for another table. Both tables have limit 02FFh.
            if (disk && allocation_seen && pc == 'h185cf) begin
                expected_gdt = ram32('h168a6);
                if (!(expected_gdt inside {'h167f0,'h100010}))
                    $fatal(1,"unexpected GDT location");
            end
            if (disk && pc == 'h1ab2f && cs == 'h18) begin
                if (fs_base != 'h15f30 || gs_base != 'h15f30)
                    $fatal(1,"protected FS/GS reload");
                for (int i=0; i<17; i++) begin
                    if (!(ram32('h241a5+i*28) inside {'h51b0,'h51b7}) ||
                        ram['h241a9+i*28] != 'h70 || ram['h241aa+i*28] != 0 ||
                        (ram['h241b3+i*28] & 8'h1f) != i[7:0])
                        $fatal(1,"invalid handler entry %d",i);
                end
                if (ldtr != 'h68 || ldtr_base != (allocation_seen ? 'h100010 : 0) || ldtr_limit != (allocation_seen ? 'h2ff : 'hffff) ||
                    cr0 != 'h60000011 || gdtr_base != expected_gdt || gdtr_limit != 'h2ff ||
                    idtr_base != 'h15ff0 || idtr_limit != 'h7ff)
                    $fatal(1,"protected-mode transition %d GDT %h/%h LDT %h/%h",n,gdtr_base,gdtr_limit,ldtr_base,ldtr_limit);
            end
            if (disk && pc == 'h18497 && cs == 'h182b &&
                (cr0 != 'h60000010 || ss != 'h15f3 || ds != 'h15f3 ||
                 idtr_base != 0 || idtr_limit != 'hffff))
                $fatal(1,"real-mode return");
            if (disk && pc == 'h253d1 && cs == 'h70 &&
                (ram32('h16850) != 'hffc0ffff || ram32('h16854) != 'h9301))
                $fatal(1,"DPMI set segment base failed");
            if (disk && pc == 'h253cb && cs == 'h70 && gpr[47:16] != 32'hffc00001)
                $fatal(1,"DPMI get segment base failed");
            if (disk && !configured && pc == 'h9f5c0) begin
                if (identifies != 1 || reads != 31 || pio_words != 237*256 ||
                    ata_command != 0 || bio_entries != 2 || cs != 16'h9dc4 || ip != 16'h1980)
                    $fatal(1,"incomplete DOS dispatch");
                if (block_requests != 5 || ram32('h9802) != 'h02030200 ||
                    ram32('h980b) != 'h28a60073 || ram['h980f] != 41 ||
                    {ram['h9811],ram['h9810]} != 83 || ram['h9816] != 'hf8)
                    $fatal(1,"rebuilt drive parameters");
                if (resident_reads != 5) $fatal(1,"missing resident transfers");
                if (ram32('h80) != 'h023a143f || ram32('h84) != 'h023a1460 ||
                    ram32('h2710) != 'h9fc020cd || ram32('h2744) != 'h02710018 ||
                    {ram['h2762],ram['h2761],ram['h2760]} != 'hcb21cd)
                    $fatal(1,"DOS vectors or initial PSP");
                if (ram32('h9820) != 'h3d9db45a || ram['h9824] != 'h96 ||
                    {ram['h9847],ram['h9846]} != 'h0271 || ram32('h9864) != 'h09830018)
                    $fatal(1,"DOS MCB or PSP parent and handle table");
                for (int k=0; k<20; k++)
                    if (ram['h9848+k] != (k<3 ? 8'h00 : 8'hff))
                        $fatal(1,"inherited handle %d",k);
                if (ram32('hbc) != 'h0070180c || ram32('h1fd8) != 'h023a172f ||
                    {ram['h267f],ram['h267e]} != 'h9db4 ||
                    ram32('h9db74) != 'h9db40018)
                    $fatal(1,"INT 2Fh chain or INT 21h PSP switch");
                if (ram32('h90) != 'h9dc41c09 || {ram['h9e49c],ram['h9e49b]} != 'h983 ||
                    {ram['h9e498],ram['h9e497]} != 'h983)
                    $fatal(1,"INT 24h vector or allocated DOS segment");
                if ({ram32('h288e),ram32('h288a),ram32('h2886)} != 96'h0053595320204749464e4f43 ||
                    {ram32('h2709),ram32('h2705),ram32('h2701)} != 96'h5359532e4749464e4f435c3a ||
                    ram['h2700] != "C" || ram['h270d] != 0)
                    $fatal(1,"DOS padded name or absolute path");
                if (ram32('h9e48f) != 'h000a0000 || ram['h9e451] != 30 ||
                    {ram['h9e450],ram['h9e44f]} != 80)
                    $fatal(1,"CONFIG.SYS token cursor, FILES or BUFFERS");
                configured = 1;
            end
            if (disk && pc == 'h150c0 && !shell_entered) begin
                if (cs != 'h14fc || ip != 'h100 || ds != cs || es != cs || ss != cs ||
                    gpr[79:64] != 'hfffe || {ram['h14fc1],ram['h14fc0]} != 'h20cd)
                    $fatal(1,"COMMAND.COM entry or PSP");
                compare_disk(236,'h150c0,49);
                shell_entered = 1;
            end
            if (disk && shell_entered && pc == 'h161e && gpr[15:0] == 121) begin
                if (flags[0] || es != 'h15f3) $fatal(1,"DOOM.EXE load address");
                compare_disk(3317,'h15f30,121);
            end
            if (disk && pc == 'h19e72 && !doom_entered) begin
                string args;
                args = " -warp 1 1 -skill 2 -nosound -nomouse -nojoy";
                if (cs != 'h17b0 || ip != 'h2372 || ds != 'h15e3 || es != ds ||
                    ss != 'h1714 || gpr[79:64] != 'h340 || ram['h15eb0] != 44 ||
                    ram['h15edd] != 13) $fatal(1,"DOOM.EXE entry or PSP");
                for (int j=0; j<args.len(); j++)
                    if (ram['h15eb1+j] != args[j]) $fatal(1,"DOOM argument byte %d",j);
                doom_entered = 1;
            end
            if (disk && pc == 'h1e12d &&
                (gpr[63:0] != 64'h000001bf00000517 || gpr_hi[63:0] != 0))
                $fatal(1,"DOS extender CPUID leaf 1");
            if (disk && pc == 'h1ba1b) begin
                if (!doom_entered || gpr[15:0] != 1) $fatal(1,"extender x87 detection");
                fpu_seen = 1;
            end
            if (disk && pc == 'h9e985) begin
                if (ram32('h2438) != 'h09830000 || {ram['h9831],ram['h9830]} != 'hffff ||
                    {ram['h9835],ram['h9834]} != 25 || ram32('h23d8) != 'h13f30000)
                    $fatal(1,"DOS file table extension or buffer head");
                for (int k=0; k<79; k++) begin
                    int buffer_addr;
                    buffer_addr = 'h13f30 - k*528;
                    if (ram32(buffer_addr) != (k == 78 ? 32'h095b0000 : ((buffer_addr-528)<<12)) ||
                        ram[buffer_addr+4] != 'hff)
                        $fatal(1,"DOS buffer link %d",k);
                end
                tables_ready = 1;
            end
            if (disk && !configured && pc == 'h9e5eb) begin
                if (ram32('h23dc) != 'h9da30000 || ram['h23e7] != 3 ||
                    ram['h9e459] != "A") $fatal(1,"DOS directory table");
                for (int drive=0; drive<3; drive++) begin
                    int a;
                    a = 'h9da30 + drive*81;
                    if (ram32(a) != 'h005c3a41 + drive ||
                        {ram[a+68],ram[a+67]} != 'h4000 ||
                        ram32(a+69) != 'h023a7420 + drive*32 ||
                        ram32(a+73) != 'hffffffff || ram32(a+77) != 'h0002ffff)
                        $fatal(1,"DOS directory entry %d",drive);
                end
            end
            if (disk && !configured && pc == 'h6ec5 && ram32('h9db1b) != 'hffff0000)
                $fatal(1,"drive C root directory cluster");
            if (disk && !configured && pc == 'h6dcd) begin
                if (flags[6] || (gpr[31:16] != 3 && gpr[31:16] != 2))
                    $fatal(1,"unexpected DOS device name match or count");
                name_checks++;
            end
            if (disk && !configured && pc == 'h6f41 && (name_checks != 12 || !flags[0] ||
                gpr[15:0] != 'hffff || next_pc != 'h6f76))
                $fatal(1,"device name scan or filesystem fallback");
            if (disk && !configured && pc == 'h9321 && (next_pc != 'h5a1a || gpr[63:48] != 'h367a ||
                gpr[111:96] != 'hd3 || ds != 'h23a))
                $fatal(1,"DOS open dispatch or system file table pointer");
            if (disk && !configured && pc == 'h92e4 && (ram32('h28d6) != 'h023a00d3 ||
                ram32('h28e6) != 'h9db4001b || ram['h9db5b] != 1 ||
                {ram['h2474],ram['h2473]} != 'hffff || ram32('h24a2) != 'h9db40000))
                $fatal(1,"DOS file table reservation");
            if (disk && !configured && pc == 'h212c && (next_pc != 'h3acf || gpr[15:0] != 'h1123))
                $fatal(1,"INT 2Fh redirector chain");
            if (disk && !configured && pc == 'h8d3c && (!flags[0] || gpr[15:0] != 1))
                $fatal(1,"DOS redirector fallback");
            if (disk && !configured && pc == 'h9e637 && (ram['h2684] != 2 || gpr[7:0] != 3 ||
                ram32('h28da) != 'h9da300a2))
                $fatal(1,"DOS default drive C");
            if (disk && !configured && pc == 'h9edd2 && (ram['h9e45e] != "/" || gpr[15:0] != 'h3d00 ||
                ds != 'h9dc4 || gpr[47:32] != 'h1c2c ||
                {ram32('h9f874),ram32('h9f870),ram32('h9f86c)} != 96'h005359532e4749464e4f435c))
                $fatal(1,"DOS switch character or CONFIG.SYS open request");
            if (disk && !configured && pc == 'h9e61d && (!flags[0] || gpr[15:0] != 8 ||
                gpr[63:48] != 'h963d || ram32('h9820) != 'h3d00005a))
                $fatal(1,"DOS maximum allocation probe");
            if (disk && !configured && pc == 'h9e621 && (flags[0] || gpr[15:0] != 'h983 ||
                ram32('h9820) != 'h3d9db45a))
                $fatal(1,"DOS allocation retry");
            if (disk && !configured && pc == 'h40c5) begin
                for (int k=0; k<256; k++)
                    if (ram['h9830+k] != ram['h2710+k]) $fatal(1,"PSP copy at %h",k);
            end
            if (disk && !configured && pc == 'h597f) begin
                if (ram32('h28d6) != 'h023a009e || ram32('h2445) != 'h0070016e ||
                    ram['h2728] != 0 || es != 'h23a || gpr[127:112] != 'h9e)
                    $fatal(1,"first inherited handle or device pointer");
            end
            if (disk && !configured && pc == 'h96f0) begin
                if (device_requests != 12 || ram['h23e6] != 3 ||
                    {ram['h23d7],ram['h23d6]} != 512)
                    $fatal(1,"driver count, units or maximum sector size");
                for (int unit=0; unit<3; unit++) begin
                    int a;
                    a = 'h9946 + unit*32;
                    if (ram[a] != unit[7:0] || ram[a+1] != unit[7:0] ||
                        {ram[a+3],ram[a+2]} != 512 || ram32(a+18) != 'h007001b6)
                        $fatal(1,"invalid drive parameter block %d",unit);
                end
                if (ram['h998a] != 3 || ram['h998b] != 2 ||
                    {ram['h9992],ram['h9991]} != 115 || ram['h9995] != 41 ||
                    {ram['h9997],ram['h9996]} != 83)
                    $fatal(1,"hard disk parameter block");
                if ({ram['h995f],ram['h995e]} != 'h7440 ||
                    {ram['h997f],ram['h997e]} != 'h7460 ||
                    {ram['h999f],ram['h999e]} != 'hffff)
                    $fatal(1,"drive parameter links");
            end
            if (disk && !configured && pc == 'h981c && device_requests == 0) begin
                    if (ss != 'h23a || gpr[79:64] != 'h75a2 || ram32('ha8) != 'h023a7210 ||
                        ram32('h23e8) != 'h0070016e || ram32('h2808) != 'h9dc40966)
                        $fatal(1,"kernel stack, vector or loader pointers");
            end
            if (disk && !configured && pc == 'h71b2) begin
                device_sp = gpr[79:64];
                if (es != 'h23a || gpr[63:48] != 'h306 || next_pc != 'hcdc || ram['h26aa] != 0)
                    $fatal(1,"device strategy call");
                if (device_requests < 12) begin
                    if (ram32('h26a6) != 'h1a) $fatal(1,"device initialization packet");
                end else if (block_requests == 0) begin
                    if (ram32('h26a6) != 'h0001020f || ram['h26b3] != 'hf8)
                        $fatal(1,"C drive media check packet");
                end else begin
                    if (ram['h26b3] != 'hf8 || ram32('h26b4) != 'h095b0010)
                        $fatal(1,"C drive media or buffer");
                    case (block_requests)
                        1: if (ram32('h26a6) != 'h00040216 || ram32('h26b8) != 'h00010001)
                               $fatal(1,"C drive FAT read packet");
                        2: if (ram32('h26a6) != 'h00020216)
                               $fatal(1,"C drive build BPB packet");
                        3: if (ram32('h26a6) != 'h00040216 || ram32('h26b8) != 'h00530001)
                               $fatal(1,"C drive root directory packet");
                        4: if (ram32('h26a6) != 'h00040216 || ram32('h26b8) != 'h32530001)
                               $fatal(1,"CONFIG.SYS data packet");
                        default: $fatal(1,"unexpected block request");
                    endcase
                end
            end
            if (disk && !configured && pc == 'h71be && ram32('h7b8) != 'h023a0306)
                $fatal(1,"strategy did not save request pointer");
            if (disk && !configured && pc == 'h71c3) begin
                if (gpr[79:64] != device_sp || {ram['h26aa],ram['h26a9]} !=
                    (device_requests == 12 && (block_requests == 0 || block_requests == 2) ? 16'h102 : 16'h100))
                    $fatal(1,"device status or SP");
                if (device_requests == 4 && (ram['h26b3] != 3 || ram32('h26b8) != 'h007018a4))
                    $fatal(1,"DOS block driver initialization");
                if (device_requests < 12) device_requests++;
                else begin
                    if (block_requests == 0 && ram['h26b4] != 1) $fatal(1,"hard disk media changed");
                    if (block_requests == 2 && ram32('h26b8) != 'h00701b60)
                        $fatal(1,"returned BPB pointer");
                    block_requests++;
                end
            end
            if (disk && !configured && pc == 'h9e582) begin
                for (int j=0; j<'h1fb6; j++)
                    if (ram['h9dc40+j] != ram['h3b90+j]) $fatal(1,"loader relocation %h",j);
            end
            if (disk && !configured && pc == 'h23a0) begin
                if (cs != 'h23a || ip != 0 || next_pc != 'h95b1 ||
                    ram32('h9e5a6) != 'h9dc4096f) $fatal(1,"IBMDOS.COM entry");
                compare_disk(176,'h23a0,60);
            end
            // The next volume read overwrites the original table at 7C2Bh.
            if (disk && !configured && pc == 'h32d5) begin
                for (int j=0; j<11; j++) begin
                    diskette_table[j] = ram['h7c2b+j];
                    if (ram['h522+j] != diskette_table[j]) $fatal(1,"diskette table copy");
                end
                copied_table = 1;
            end
            if (disk && !configured && pc == 'h9edee && (flags[0] || gpr[47:32] != 0 ||
                gpr[15:0] != 22 || ram32('h2488) != 22)) $fatal(1,"CONFIG.SYS seek end");
            if (disk && !configured && pc == 'h9edf8 && (flags[0] || gpr[47:32] != 0 ||
                gpr[15:0] != 0 || ram32('h2488) != 0)) $fatal(1,"CONFIG.SYS rewind");
            if (disk && !configured && pc == 'h9ee1f && (gpr[15:8] != 'h3f ||
                gpr[63:16] != 48'h000300000016 || ds != 'h9db1))
                $fatal(1,"CONFIG.SYS read request");
            if (disk && !configured && pc == 'h9edd4) begin
                if (flags[0] || gpr[15:0] != 3 || ram32('h2484) != 22 ||
                    ram32('h2488) != 0 || {ram['h247f],ram['h247e]} != 'hc7a ||
                    ram['h2492] != 3)
                    $fatal(1,"CONFIG.SYS handle, size, position, cluster or directory index");
                for (int k=0; k<11; k++)
                    if (ram['h2493+k] != ram['h9620+k]) $fatal(1,"CONFIG.SYS SFT name");
            end
            if (disk && !configured && pc == 'h9ee21) begin
                if (flags[0] || gpr[15:0] != 22 || ram32('h2488) != 22)
                    $fatal(1,"CONFIG.SYS read result");
                for (int k=0; k<22; k++)
                    if (ram['h9db10+k] != ram['h95c0+k]) $fatal(1,"CONFIG.SYS byte %d",k);
            end
            if (disk && !configured && pc == 'h9ee45 && (gpr[15:8] != 'h3e || gpr[63:48] != 3))
                $fatal(1,"CONFIG.SYS close request");
            if (disk && !configured && pc == 'h9ee47 && (flags[0] || ram['h9db5b] != 'hff ||
                {ram['h2474],ram['h2473]} != 0)) $fatal(1,"CONFIG.SYS close result");
            if (disk && !configured && pc == 'h9f55b && (ram32('h9e48f) != 10 ||
                ram32('h9db10) != 'h00303346 || ram32('h9db15) != 'h00303842 ||
                ram['h9db14] != 10 || ram['h9db19] != 10))
                $fatal(1,"CONFIG.SYS FILES and BUFFERS tokens");
            if (disk && !configured && pc == 'h161c) begin
                if (resident_reads == 4 && (gpr[63:0] != 64'h00100280bd0f0201 || es != 'h95b))
                    $fatal(1,"expected CONFIG.SYS from CHS 189/2/15");
                if (resident_reads == 3 && (gpr[63:0] != 64'h0010018001100201 || es != 'h95b))
                    $fatal(1,"expected root directory from CHS 1/1/16");
                if (resident_reads == 2 && (gpr[63:0] != 64'h0010018000020201 || es != 'h95b))
                    $fatal(1,"expected first FAT sector from CHS 0/1/2");
                if (resident_reads == 0 && (gpr[63:0] != 64'h0000018000020229 || es != 'h9aa0))
                    $fatal(1,"expected 41 FAT sectors from CHS 0/1/2");
                if (resident_reads == 1 && (gpr[63:0] != 64'h000002800207023c || es != 'h5b9))
                    $fatal(1,"expected 60 kernel sectors from CHS 2/2/7");
            end
            if (disk && !configured && pc == 'h161e) begin
                if (flags[0] || gpr[15:0] != (resident_reads == 0 ? 41 : resident_reads == 1 ? 60 : 1))
                    $fatal(1,"resident disk read failed");
                resident_reads++;
                if (resident_reads == 1) begin
                    if (ram32('h7b0) != 'hf000e3fe || ram32('h7b4) != 'hf000e3fe ||
                        ram32('h1f66) != 'hf000e6f2 || ram32('h64) != 'h007018e0 ||
                        ram32('h78) != 'h522) $fatal(1,"incorrect DOS vectors");
                    for (int j=0; j<11; j++)
                        if (!copied_table || ram['h522+j] != diskette_table[j]) $fatal(1,"diskette table copy");
                    if (ram['h3108] != rom['he6f7] || ram['h3109] != rom['he6f8] ||
                        serial_calls != 4 || printer_calls != 3 || dos_eois != 1)
                        $fatal(1,"DOS BIOS configuration");
                    if (rtc_writes != 2 || rtc_a != 8'h26 || rtc_b != 0 ||
                        ram32('h2238) != 32'h1f0c5e13 || ram['hfb0] != 1)
                        $fatal(1,"RTC setup or DOS binary date");
                    // 15 full years, four leap days, one day before 1995.
                    if ({ram['h2255],ram['h2254]} != 15*365+4-1 ||
                        {ram['hcdb],ram['hcda]} != 15*365+4-1)
                        $fatal(1,"DOS day count since 1980");
                    if (ram['h2257] != 1 || ram['hbad] != 40 ||
                        ram32('hbbc) != 32'h00020009)
                        $fatal(1,"disk count or floppy fallback geometry");
                    if (ram['hbab] != 'h30 || ram['hbfd] != 'h10 || ram['hbd9] != 1 ||
                        ram['hbff] != 40 || ram32('hc0e) != 32'h00020009)
                        $fatal(1,"DOS floppy entries");
                    if (ram['h225e] != 'h80 || ram['h225f] != 2 ||
                        ram['h226f] != 4 || ram['h226d] != 17 ||
                        ram['h7fc2] != 4 || ram32('h7fc6) != 17)
                        $fatal(1,"DOS disk entry or FAT16 partition");
                    if (ram['h2262] != ram['h7c0d] || ram32('h2266) != ram32('h7c11) ||
                        ram32('h226b) != ram32('h7c16) || ram32('h226f) != ram32('h7c1a))
                        $fatal(1,"DOS drive table disagrees with the volume BPB");
                    if (ram32('h94c) != 'h00700482 || ram32('hb82) != 'h007004d4 ||
                        ram32('hbd4) != 'h00701b5a || {ram['h225b],ram['h225a]} != 'hffff ||
                        ram['h8c0] != 3 || mbr_checks != 2 || partition_slots != 4)
                        $fatal(1,"drive chain or partition scan");
                    compare_disk(18,'h9aa00,41);
                    // The second root entry starts at 0520h, before buffer reuse.
                    if (ram32('h53a) != 'h75cf000d || {ram['h53f],ram['h53e]} != 0)
                        $fatal(1,"IBMDOS.COM cluster or file size");
                    for (int c=13; c<=27; c++)
                        if ({ram['h9aa01+2*c],ram['h9aa00+2*c]} != (c == 27 ? 16'hffff : 16'(c+1)))
                            $fatal(1,"unexpected IBMDOS.COM chain at %d",c);
                end else if (resident_reads == 2) compare_disk(176,'h5b90,60);
                else if (resident_reads == 3) compare_disk(18,'h95c0,1);
                else if (resident_reads == 4) compare_disk(100,'h95c0,1);
                else compare_disk(12900,'h95c0,1);
            end
            if (disk && !configured && pc == 'h3758 &&
                ({gpr[47:32],gpr[15:0]} != ram32('h7fc6) + ram32('h7fca) - 1 ||
                 {gpr[47:32],gpr[15:0]} >= 41820))
                $fatal(1,"FAT16 end outside disk or wrong last sector");
            if (disk && !configured && pc == 'h37a2 &&
                (gpr[63:0] != 64'h0000018000010201 || es != 'h7c0))
                $fatal(1,"expected CHS 0/1/1 volume request");
            if (disk && !configured && pc == 'h37a4) begin
                if (reads != 25 || flags[0]) $fatal(1,"DOS volume read");
                compare_disk(17,'h7c00,1);
            end
            if (disk && !configured && pc == 'h36e2) begin
                if (reads != 24 + 2*mbr_checks || flags[0] || es != 'h7c0) $fatal(1,"DOS MBR read");
                compare_disk(0,'h7e00,1);
                mbr_checks++;
            end
            if (disk && !configured && pc == 'h3a17) begin
                if (es != 'h7c0 || int'(gpr[63:48]) != 'h3c2 + 16*partition_slots)
                    $fatal(1,"unexpected partition slot");
                partition_slots++;
            end
            if (disk && !configured && pc == 'h338d && (next_pc != 'h167a || gpr[15:8] != 8 || gpr[39:32] != 'h80))
                $fatal(1,"DOS INT 13h geometry request");
            if (disk && !configured && pc == 'h16aa && next_pc != 'hfe3fe) $fatal(1,"BIOS chaining");
            if (disk && !configured && pc == 'h338f && (gpr[79:64] != 'h700 ||
                ram32('h1668) != 32'h03016691 || ram32('h1672) != 32'h00700070))
                $fatal(1,"saved BIOS geometry, segment registers or SP");
            if (disk && !configured && pc == 'h338f && (flags[0] || gpr[15:8] != 0 ||
                {gpr[23:22],gpr[31:24]} != 614 || gpr[21:16] != 17 ||
                gpr[47:40] != 3 || gpr[39:32] != 1)) $fatal(1,"expected one 615/4/17 drive");
            if (disk && !configured && pc == 'h2f5c && (flags[0] || gpr[47:16] != 32'h12311994))
                $fatal(1,"INT 1Ah BCD date");
            if (disk && !configured && pc == 'h32ea && gpr[15:0] != 639) $fatal(1,"INT 12h memory size");
            if (disk && !configured && pc == 'h3af5 && (flags[0] || gpr[47:16] != 32'h56000034 ||
                {ram['h439d],ram['h439c]} != 16'h9fc0)) $fatal(1,"INT 1Ah or top of memory");
            if (disk && !configured && pc == 'h31c0 &&
                (ram32('h4c) != 'hf000e3fe || ram32('h64) != 'hf000e6f2))
                $fatal(1,"unexpected original BIOS vectors");
            if (disk && !configured && pc == 'h3982 && next_pc == 'hfe739) serial_calls++;
            if (disk && !configured && pc == 'h3979 && next_pc == 'hfefd2) printer_calls++;
            if (disk && !configured && pc == 32'h7c00) begin
                if (reads == 1 && pio_words == 512) compare_disk(0,32'h7c00,1);
                else if (reads == 2 && pio_words == 768) compare_disk(17,32'h7c00,1);
                else $fatal(1,"unexpected boot sector entry");
            end
            if (disk && !configured && pc == 32'h700) begin
                if (cs != 16'h70 || ip != 0 || gpr[39:32] != 8'h80)
                    $fatal(1,"bad IBMBIO entry");
                if (bio_entries == 0) begin
                    if (reads != 7 || pio_words != 48*256 || op != 8'hfa)
                        $fatal(1,"missing volume handoff");
                    compare_disk(100,32'h500,1);
                    compare_disk(132,32'h700,44);
                end else begin
                    if (op != 8'he9) $fatal(1,"stale IBMBIO entry");
                    compare_disk(132,32'h700,44,495);
                end
                bio_entries++;
            end
            if (disk && pc == 32'h61d) compare_disk(0,32'h600,1);
            if (with_vga && pc == 32'hc0146) begin
                if (vga_returned || next_pc != 32'hfa209 || cells != 16384 ||
                    attributes != 43 || dac_bytes != 768 || font_bytes != 4096)
                    $fatal(1,"incomplete VGA option ROM return");
                vga_returned = 1;
                cells = 0;
                attributes = 0;
                dac_bytes = 0;
                font_bytes = 0;
                check_line(0,"Bochs VGABios (PCI) 0.9d 07 Aug 2026",11);
                check_line(1,"This VGA/VBE Bios is released under the GNU LGPL",11);
                check_line(2,"",7);
                check_line(3,"Please visit :",11);
                check_line(4," . https://bochs.sourceforge.io",11);
                check_line(5," . https://www.nongnu.org/vgabios",11);
                check_line(6,"",7);
                check_line(7,"NO Bochs VBE Support available!",12);
            end
            if (io_valid && io_write) begin
                if (disk && (port[15:3] == 13'h3e || port == 16'h3f6))
                    ata_output(port,io_out[7:0]);
                else case (port)
                    16'h1f6,16'h176,16'h1ee,16'h16e: begin
                        if (!disk && (selections >= 8 || port != ide_ports[selections[2:1]] ||
                            io_size != 1 || io_out != (selections[0] ? 32'hb0 : 32'ha0)))
                            $fatal(1,"bad ATA selection %d", selections);
                        selections++;
                    end
                    16'h3c0: attributes++;
                    16'h3c9: begin
                        if (io_size != 1) $fatal(1,"expected byte DAC write");
                        dac_bytes++;
                    end
                    16'h70: cmos_index = io_out[7:0] & 8'h7f;
                    16'h71: if (cmos_index == 10 || cmos_index == 11) begin
                        if (cmos_index == 10) rtc_a = {1'b0,io_out[6:0]};
                        else rtc_b = io_out[7:0];
                        rtc_writes++;
                    end
                    16'h60, 16'h64: begin
                        if (pending != 0 || commands >= 9 ||
                            COMMANDS[commands] != {port[2],io_out[7:0]})
                            $fatal(1,"unexpected keyboard command %h at %h",io_out,pc);
                        case (commands)
                            0: begin replies = 16'h55; pending = 1; end
                            1: begin replies = 0; pending = 1; end
                            4: begin replies = 16'haafa; pending = 2; end
                            5,8: begin replies = 16'hfa; pending = 1; end
                            default: ;
                        endcase
                        commands++;
                    end
                    16'h20, 16'h21, 16'ha0, 16'ha1: begin
                        if (port == 16'h20 && io_out == 32'h20 && pic_count == 10) begin
                            if (disk && pc == 'h324f) dos_eois++;
                            else begin
                                if (wakes != eois + 1) $fatal(1,"unexpected timer EOI");
                                eois++;
                            end
                        end else begin
                            if (pic_count >= 10 || PIC[pic_count] != {port[7:0],io_out[7:0]})
                                $fatal(1,"unexpected PIC write %h:%h",port,io_out);
                            pic_count++;
                        end
                    end
                    default: ;
                endcase
            end else if (io_valid && port == 16'h60) begin
                if (pending == 0) $fatal(1,"keyboard response underflow");
                pending--;
                replies = replies >> 8;
            end
            tick();
            mem_ready = 0;
            io_ready = 0;
            if (opcode == 8'hf4) begin
                repeat (4) begin
                    if (!halted || retire || mem_valid || io_valid || intr_ack)
                        $fatal(1,"HLT did not quiesce");
                    tick();
                end
                intr_vector = name == "wake" ? 8'h31 : 8'h08;
                intr = 1;
                #1;
                if (!intr_ack) $fatal(1,"no interrupt acknowledgment");
                tick();
                intr = 0;
                intr_vector = 8'hff;
                #1;
                if (intr_ack || halted || retire) $fatal(1,"invalid IRQ entry");
                wakes++;
            end
            if (ds != expected_ds || es != expected_es || ss != expected_ss ||
                transactions != expected_count || waits != 0)
                $fatal(1,"%s step %d segments or data count mismatch", name,n);
            stalled = 0;
            if (cs != expected_cs || ip != expected_ip || gpr != expected_gpr ||
                gpr_hi != expected_high || ((flags ^ expected_flags) & mask) != 0)
                $fatal(1,"%s step %d CS:IP %h:%h GPR %h FLAGS %h",name,n,cs,ip,gpr,flags);
        end
        if ((name == "cold" || name == "warm") &&
            (commands != 9 || pending != 0 || pic_count != 10))
            $fatal(1,"incomplete keyboard or PIC initialization");
        if (wakes != (with_vga && !disk ? 55 : name == "wake" ? 1 : 0) ||
            eois != (with_vga && !disk ? 55 : 0)) $fatal(1,"incorrect interrupt count");
        if (with_vga && !disk && {ram[1135],ram[1134],ram[1133],ram[1132]} != 32'h000c95a0)
            $fatal(1,"BIOS tick not incremented");
        if (with_vga && (checksum_reads != 32768 || attributes != 43 ||
            {ram[67], ram[66], ram[65], ram[64]} != 32'hc0000147))
            $fatal(1,"missing checksum, INT 10h vector or attribute writes");
        if (with_vga && (dac_bytes != 768 || cells != 16384 ||
            ram[24'h449] != 3 || {ram[24'h44b],ram[24'h44a]} != 80))
            $fatal(1,"bad mode %h columns %h DAC %d cells %d",
                   ram[24'h449],ram[24'h44a],dac_bytes,cells);
        if (with_vga) begin
            if (!vga_returned || selections != (disk ? 6 : 8) ||
                ram32('h4c) != (disk ? 32'h00700f7a : 32'hf000e3fe))
                $fatal(1,"missing VGA return, ATA probes or INT 13h");
            check_line(0,"Bochs 3.1.devel BIOS - build: 11/28/26",7);
            check_line(1,"Options: apmbios pcibios pnpbios eltorito",7);
            if (!disk) check_line(4,"Press F12 for boot menu.",7);
            if (!disk) check_line(6,"FATAL: No bootable device.",7);
        end
        if (with_vga && font_bytes != 4096) $fatal(1,"font length %d",font_bytes);
        $fclose(fd);
        $fclose(mfd);
        $display("PASS %s: %0d retirements, stopped at %h opcode %h",name,count,stop,stop_op);
    endtask
    initial begin
        string cases [68];
        cases = '{"cold", "warm", "directed", "stack", "address", "conditions",
                  "arithmetic", "frames", "palette", "font", "scan", "probe",
                  "wake", "delay", "vectors", "clock", "link", "driver", "devices", "dpb", "psp", "handles", "directories", "far_call", "exchange", "allocate", "drive", "file_slot", "media", "buffer", "bpb", "pathname", "dispatch", "compare_words", "root", "file_read", "file_close", "dec_word", "tables", "shell", "extender", "identify", "frames32", "protected", "cross_gate", "protected_carry", "ds_limit", "les_limit", "movsd_limit", "shift_flags", "word_shift", "word_carry", "word_sub", "imul16", "jump_reg", "es_zero", "kernel", "partition", "bounds", "calendar", "cleanup", "volume", "mem_zero", "mem_overflow",
                  "byte_zero", "byte_overflow", "divide_zero", "divide_overflow"};
        if ($value$plusargs("disk=%s",disk_path)) run("disk",0);
        else foreach (cases[i]) run(cases[i], cases[i] == "warm" ? 8'd13 : 8'd0);
        $finish;
    end
endmodule
