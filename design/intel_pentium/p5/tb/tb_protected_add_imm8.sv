module tb_protected_add_imm8;
    localparam logic [31:0] CODE_BASE = 32'h1a2c0;
    localparam logic [39:0] RESET_JUMP = 40'h00001000ea;
    localparam logic [31:0] SETUP_READS [8] =
        '{32'h500, 32'h502, 32'h618, 32'h61c, 32'h610, 32'h614, 32'h608, 32'h60c};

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
    int cycles = 0, waits = 0, transfers = 0;
    logic [66:0] pending;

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
    // Apply different backpressure to the two phases.
    assign mem_ready = waits == (mem_write ? 4 : 2);
    always_comb begin
        data_in = 0;
        if (addr == 29'h1ffffffe) data_in = {24'b0, RESET_JUMP};
        else if (addr < 32768)
            for (int lane = 0; lane < 8; lane++)
                data_in[lane*8 +: 8] = image[{addr, 3'b0} + unsigned'(lane)];
        // Write responses do not provide the original operand.
        mem_in = 32'hdeadbeef;
        if (!mem_write && mem_addr < 262141)
            for (int lane = 0; lane < 4; lane++)
                mem_in[lane*8 +: 8] = image[mem_addr + unsigned'(lane)];
    end

    task automatic tick;
        logic request, ready, write_word;
        logic [31:0] address;
        logic [15:0] data;
        logic [66:0] bus;
        request = mem_valid;
        ready = mem_ready;
        write_word = request && mem_write && ready;
        address = mem_addr;
        data = mem_out[15:0];
        bus = {mem_addr, mem_write, mem_word, mem_dword, (mem_write ? mem_out : 32'b0)};
        if (rst_n) begin
            if (io_valid || mem_lock) $fatal(1, "unexpected I/O or lock at PC %h", pc);
            if (!ads_n && (!cache_n || be_n != 0))
                $fatal(1, "unexpected fetch mode at PC %h", pc);
            if (waits == 0 && request) pending = bus;
            if (waits != 0 && (!request || bus !== pending))
                $fatal(1, "memory request changed under stall at PC %h", pc);
        end
        #5 clk = 1;
        #5 clk = 0;
        if (write_word) begin
            image[address] = data[7:0];
            image[address + 1] = data[15:8];
        end
        if (request && ready) transfers++;
        waits = request && !ready ? waits + 1 : 0;
        cycles++;
        if (cycles > 3000) $fatal(1, "timeout at PC %h", pc);
        #1;
    endtask

    initial begin
        int fd, steps, count, before_transfers, transfer;
        logic [31:0] start_pc, stop_pc, want_pc, want_next, want_addr [2];
        logic [15:0] want_flags, want_data [2];
        logic [127:0] want_gpr, want_hi;
        logic [7:0] want_op, stop_op;
        logic [303:0] before_state;
        logic want_write [2];
        string scenario, fixture;
        if (!$value$plusargs("case=%s", scenario)) $fatal(1, "missing fixture name");
        fixture = {"work/protected_add_imm8_", scenario};
        $readmemh({fixture, ".hex"}, image);
        fd = $fopen({fixture, ".trace"}, "r");
        if (fd == 0 || $fscanf(fd, "%h %h %h %h %h %h %h", steps, start_pc, stop_pc, stop_op,
                               want_flags, want_gpr, want_hi) != 7)
            $fatal(1, "missing protected ADD imm8 trace");
        tick();
        rst_n = 1;
        #1;
        while (!(retire && next_pc == start_pc)) begin
            if (unsupported) $fatal(1, "unexpected bootstrap stop at PC %h", pc);
            if (mem_valid && (transfers >= 8 || mem_addr !== SETUP_READS[transfers] ||
                              mem_dword !== (transfers != 0) || !mem_word || mem_write))
                $fatal(1, "unexpected bootstrap transfer %0d at %h", transfers, mem_addr);
            tick();
        end
        tick();
        if (transfers != 8 || cr0 !== 32'h60000011 || cs != 16'h18 ||
            ss !== 16'h10 || ds !== 16'h08 ||
            CODE_BASE + {16'b0,ip} !== start_pc ||
            {flags, gpr, gpr_hi} !== {want_flags, want_gpr, want_hi})
            $fatal(1, "protected-mode setup mismatch");

        repeat (steps) begin
            if ($fscanf(fd, "%h %h %h %h %h %h %d", want_pc, want_next,
                        want_op, want_flags, want_gpr, want_hi, count) != 7 || (count < 0 || count > 2))
                $fatal(1, "invalid protected ADD imm8 trace row");
            for (int i = 0; i < count; i++)
                if ($fscanf(fd, "%h %h %h", want_write[i], want_addr[i], want_data[i]) != 3)
                    $fatal(1, "missing memory transfer");
            before_transfers = transfers;
            before_state = {cs, ip, flags, gpr, gpr_hi};
            while (1) begin
                if (unsupported)
                    $fatal(1, "unexpected stop at PC %h op %h retire=%b mem_valid=%b",
                           pc, op, retire, mem_valid);
                if (mem_valid) begin
                    transfer = transfers - before_transfers;
                    if (transfer >= count || pc !== want_pc || !mem_word || mem_dword ||
                        {mem_write, mem_addr} !== {want_write[transfer], want_addr[transfer]} ||
                        (mem_write ? mem_out[15:0] : mem_in[15:0]) !== want_data[transfer])
                        $fatal(1, "unexpected transfer %0d at PC %h address %h", transfer, pc, mem_addr);
                end
                if (retire) break;
                tick();
                if ({cs, ip, flags, gpr, gpr_hi} !== before_state)
                    $fatal(1, "architectural state changed before retirement at PC %h", want_pc);
            end
            if ({pc, next_pc, op} !== {want_pc, want_next, want_op} ||
                mem_valid !== (count != 0) || (mem_valid && (!mem_ready || mem_write !== want_write[count - 1])))
                $fatal(1, "expected PC %h op %h next %h, got PC %h op %h next %h",
                       want_pc, want_op, want_next, pc, op, next_pc);
            tick();
            if (cs !== 16'h18 || CODE_BASE + {16'b0, ip} !== want_next ||
                {gpr, gpr_hi} !== {want_gpr, want_hi} || flags !== want_flags ||
                transfers !== before_transfers + count)
                $fatal(1, "state mismatch after %h: CS:IP %h:%h FLAGS %h expected %h",
                       want_pc, cs, ip, flags, want_flags);
        end

        before_state = {cs, ip, flags, gpr, gpr_hi};
        while (!unsupported) begin
            if (retire || mem_valid || {cs, ip, flags, gpr, gpr_hi} !== before_state)
                $fatal(1, "unexpected side effect before stop at %h", stop_pc);
            tick();
        end
        repeat (8) begin
            if (!unsupported || retire || mem_valid || pc !== stop_pc || op !== stop_op ||
                CODE_BASE + {16'b0, ip} !== stop_pc || {cs, ip, flags, gpr, gpr_hi} !== before_state)
                $fatal(1, "imprecise %s stop at PC %h, expected %h", scenario, pc, stop_pc);
            tick();
        end
        $fclose(fd);
        $display("PASS protected ADD imm8 %s: %0d checked retirements, %0d test transfers",
                 scenario, steps, transfers - 8);
        $finish;
    end
endmodule
