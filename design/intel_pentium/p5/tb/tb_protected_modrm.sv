// One protected-mode instruction per fixture, compared with Unicorn.
// The instruction under test must retire with the exact transfers and
// state from the reference, or stop precisely saved_state any transfer.
module tb_protected_modrm;
    /* verilator lint_off UNUSEDSIGNAL */
    logic clk = 0, rst_n = 0;
    logic ads_n, cache_n, brdy_n;
    logic [31:3] addr;
    logic [7:0] be_n, op;
    logic [63:0] data_in;
    logic io_valid, retire, unsupported;
    logic mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_ready;
    logic [31:0] mem_addr, mem_in, mem_out, pc, next_pc, cr0;
    logic [15:0] cs, ip, ss, ds, flags;
    logic [127:0] gpr, gpr_hi;
    logic [7:0] image [0:262143];
    int cycles = 0, waits = 0;
    logic [66:0] pending;
    /* verilator lint_on UNUSEDSIGNAL */

    /* verilator lint_off PINCONNECTEMPTY */
    p5_scalar dut (
        .clk, .rst_n, .intr(1'b0), .intr_vector(8'b0), .halted(), .intr_ack(),
        .ads_n, .cache_n, .addr, .be_n, .brdy_n, .ken_n(1'b1), .data_in,
        .io_valid, .io_write(), .port(), .io_out(), .io_size(), .io_ready(1'b0), .io_in(32'b0),
        .mem_lock, .mem_valid, .mem_write, .mem_word, .mem_dword, .mem_addr, .mem_out, .mem_ready, .mem_in,
        .ds, .es(), .ss, .cr0, .gdtr_base(), .idtr_base(), .ldtr_base(),
        .fs_base(), .gs_base(), .ldtr(), .ldtr_limit(), .gdtr_limit(), .idtr_limit(),
        .retire, .unsupported, .pc, .next_pc, .cs, .ip, .flags, .gpr, .gpr_hi, .op
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign brdy_n = cycles % 3 != 0;
    assign mem_ready = waits == (mem_write ? 3 : 1);
    always_comb begin
        data_in = 0;
        if (addr == 29'h1ffffffe) data_in = {24'b0, 40'h00001000ea};
        else if (addr < 32768)
            for (int lane = 0; lane < 8; lane++)
                data_in[lane*8 +: 8] = image[{addr, 3'b0} + unsigned'(lane)];
        mem_in = 32'hdeadbeef;
        if (!mem_write && mem_addr < 262141)
            for (int lane = 0; lane < 4; lane++)
                mem_in[lane*8 +: 8] = image[mem_addr + unsigned'(lane)];
    end

    task automatic tick;
        logic request, ready, write;
        logic [31:0] address, data;
        logic [1:0] size;
        logic [66:0] bus;
        request = mem_valid;
        ready = mem_ready;
        write = request && mem_write && ready;
        address = mem_addr;
        data = mem_out;
        size = mem_dword ? 2'd3 : mem_word ? 2'd1 : 2'd0;
        bus = {mem_addr, mem_write, mem_word, mem_dword, (mem_write ? mem_out : 32'b0)};
        if (rst_n) begin
            if (io_valid) $fatal(1, "unexpected I/O at PC %h", pc);
            if (waits == 0 && request) pending = bus;
            if (waits != 0 && (!request || bus !== pending))
                $fatal(1, "memory request changed under stall at PC %h", pc);
        end
        #5 clk = 1;
        #5 clk = 0;
        if (write)
            for (int lane = 0; lane <= int'(size); lane++)
                image[address + unsigned'(lane)] = data[lane*8 +: 8];
        waits = request && !ready ? waits + 1 : 0;
        cycles++;
        if (cycles > 20000) $fatal(1, "timeout at PC %h", pc);
        #1;
    endtask

    initial begin
        int fd, count, index;
        logic [31:0] test_pc, want_next, want_addr [8];
        logic [31:0] want_data [8];
        logic [1:0] want_size [8];
        logic want_write [8];
        logic [15:0] want_flags, flag_mask;
        logic [127:0] want_gpr, want_hi;
        logic [303:0] saved_state;
        int must_stop;
        string fixture;
        if (!$value$plusargs("fixture=%s", fixture)) $fatal(1, "missing fixture");
        for (int a = 0; a < 262144; a++) image[a] = 8'((a * 37) ^ (a >> 8));
        $readmemh({fixture, ".hex"}, image);
        fd = $fopen({fixture, ".trace"}, "r");
        if (fd == 0 || $fscanf(fd, "%h %d %h %h %h %h %h %h", test_pc, must_stop, want_next,
                               want_flags, flag_mask, want_gpr, want_hi, count) != 8 || count > 8)
            $fatal(1, "invalid fixture header");
        for (int i = 0; i < count; i++)
            if ($fscanf(fd, "%h %h %h %h", want_addr[i], want_data[i], want_size[i], want_write[i]) != 4)
                $fatal(1, "invalid transfer");
        $fclose(fd);
        tick();
        rst_n = 1;
        #1;
        // Setup code is checked only for completion.
        while (!(pc == test_pc && cr0[0] && !retire)) begin
            if (unsupported) $fatal(1, "setup stop at PC %h op %h", pc, op);
            tick();
        end
        while (!(pc == test_pc && (mem_valid || retire || unsupported))) tick();
        saved_state = {cs, ip, flags, gpr, gpr_hi};
        index = 0;
        while (1) begin
            if (unsupported) begin
                if (index != 0 || retire || mem_valid || pc !== test_pc ||
                    {cs, ip, flags, gpr, gpr_hi} !== saved_state)
                    $fatal(1, "imprecise stop at %h after %0d transfers", pc, index);
                $display("STOP %h %0d", op, must_stop);
                $finish;
            end
            if (must_stop != 0) $fatal(1, "limit violation was not stopped at %h", pc);
            if (mem_valid && mem_ready) begin
                automatic logic [1:0] size = mem_dword ? 2'd3 : mem_word ? 2'd1 : 2'd0;
                automatic logic [31:0] mask = size == 3 ? 32'hffffffff : size == 1 ? 32'hffff : 32'hff;
                if (index >= count || mem_addr !== want_addr[index] || mem_write !== want_write[index] ||
                    size !== want_size[index] || (mem_write && (mem_out & mask) !== want_data[index]))
                    $fatal(1, "transfer %0d at %h write %b size %0d data %h, expected %h %b %0d %h",
                           index, mem_addr, mem_write, size, mem_out & mask, want_addr[index],
                           want_write[index], want_size[index], want_data[index]);
                index++;
            end
            if (retire) break;
            tick();
            if ({cs, ip, flags, gpr, gpr_hi} !== saved_state)
                $fatal(1, "state changed saved_state retirement at %h", pc);
        end
        if (next_pc !== want_next) $fatal(1, "next PC %h expected %h", next_pc, want_next);
        tick();
        if (index != count || {gpr, gpr_hi} !== {want_gpr, want_hi} ||
            (flags & flag_mask) !== (want_flags & flag_mask))
            $fatal(1, "state mismatch: %0d/%0d transfers FLAGS %h/%h mask %h GPR %h:%h expected %h:%h",
                   index, count, flags, want_flags, flag_mask, gpr_hi, gpr, want_hi, want_gpr);
        $display("PASS %h", op);
        $finish;
    end
endmodule
