module tb_word_shifts;
    localparam logic [31:0] START = 32'h0001aa40;
    localparam logic [39:0] RESET_JUMP = 40'h182b2790ea;

    logic clk = 0, rst_n = 0, brdy_n = 1;
    logic ads_n, cache_n, halted, retire, unsupported, mem_valid, io_valid;
    logic [31:3] addr;
    logic [7:0] be_n, op;
    logic [63:0] data_in;
    logic [31:0] pc, next_pc;
    logic [15:0] cs, ip, flags;
    logic [127:0] gpr, gpr_hi;
    logic [7:0] rom [0:16383];

    /* verilator lint_off PINCONNECTEMPTY */
    p5_scalar dut (
        .clk, .rst_n, .intr(1'b0), .intr_vector(8'b0), .halted, .intr_ack(),
        .ads_n, .cache_n, .addr, .be_n, .brdy_n, .ken_n(1'b1), .data_in,
        .io_valid, .io_write(), .port(), .io_out(), .io_size(), .io_ready(1'b0), .io_in(32'b0),
        .mem_lock(), .mem_valid, .mem_write(), .mem_word(), .mem_dword(),
        .mem_addr(), .mem_out(), .mem_ready(1'b0), .mem_in(32'b0),
        .ds(), .es(), .ss(), .cr0(), .gdtr_base(), .idtr_base(), .ldtr_base(),
        .fs_base(), .gs_base(), .ldtr(), .ldtr_limit(), .gdtr_limit(), .idtr_limit(),
        .retire, .unsupported, .pc, .next_pc, .cs, .ip, .flags, .gpr, .gpr_hi, .op
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_comb begin
        if (addr == 29'h1ffffffe) data_in = {24'b0, RESET_JUMP};
        else begin
            data_in = 0;
            for (int i = 0; i < 8; i++) begin
                if ({addr, 3'b0} >= START && {addr, 3'b0} < START + 16384)
                    data_in[i*8 +: 8] = rom[{addr, 3'b0} - START + unsigned'(i)];
            end
        end
    end

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    initial begin
        int fd, steps, cycles;
        logic [31:0] want_pc, want_next;
        logic [15:0] want_cs, want_ip, want_flags, mask;
        logic [127:0] want_gpr, want_hi;
        logic [7:0] want_op;
        $readmemh("work/word_shifts.hex", rom);
        fd = $fopen("work/word_shifts.trace", "r");
        if (fd == 0) $fatal(1, "missing word shift trace");
        tick();
        rst_n = 1;
        #1;
        steps = 0;
        cycles = 0;
        do begin
            if ($fscanf(fd, "%h %h %h %h %h %h %h %h %h", want_pc, want_next,
                        want_op, want_cs, want_ip, want_flags, mask, want_gpr, want_hi) != 9)
                $fatal(1, "missing trace row %0d", steps);
            while (!retire) begin
                if (unsupported || mem_valid || io_valid || halted)
                    $fatal(1, "unexpected stop or request at %h op %h", pc, op);
                if (!ads_n && (!cache_n || be_n != 0))
                    $fatal(1, "unexpected fetch signals at %h", {addr, 3'b0});
                if (++cycles > 200000) $fatal(1, "timeout waiting for %h", want_pc);
                brdy_n = cycles % 3 != 0;
                tick();
            end
            if ({pc, next_pc, op} !== {want_pc, want_next, want_op} ||
                unsupported || mem_valid || io_valid)
                $fatal(1, "step %0d PC %h op %h next %h, expected %h %h %h",
                       steps, pc, op, next_pc, want_pc, want_op, want_next);
            tick();
            if ({cs, ip, gpr, gpr_hi} !== {want_cs, want_ip, want_gpr, want_hi} ||
                (flags & mask) !== (want_flags & mask))
                $fatal(1, "PC %h: CS:IP %h:%h GPR %h:%h FLAGS %h, expected %h:%h %h:%h %h mask %h",
                       want_pc, cs, ip, gpr_hi, gpr, flags,
                       want_cs, want_ip, want_hi, want_gpr, want_flags, mask);
            steps++;
        end while (want_op != 8'hf4);
        if (!halted || retire || $fscanf(fd, "%h", want_pc) == 1)
            $fatal(1, "expected final HLT and end of trace");
        $fclose(fd);
        $display("PASS word shifts: %0d retirements", steps);
        $finish;
    end
endmodule
