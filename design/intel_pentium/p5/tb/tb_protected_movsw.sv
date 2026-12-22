// Intel 241430-004, pp. 25-230–231 (MOVS) and ch. 11 (segment limits).
// Expected physical addresses and index results are explicit test vectors.
module tb_protected_movsw;
    localparam logic [31:0] CODE_BASE = 32'h1a2c0;
    localparam logic [15:0] ENTRY = 16'h345f;
    localparam logic [31:0] START = CODE_BASE + {16'b0, ENTRY};
    localparam logic [31:0] DS_BASE = 32'h100010, ES_BASE = 32'h15f30;
    localparam logic [31:0] GDT = 32'h600;
    localparam logic [127:0] HIGH_REGS = 128'h5678_1234_0000_0000_0000_0000_abcd_0000;

    logic clk = 0, rst_n = 0;
    logic ads_n, cache_n, brdy_n;
    logic [31:3] addr;
    logic [7:0] be_n, op;
    logic [63:0] data_in;
    logic io_valid, retire, unsupported;
    logic mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_ready;
    logic [31:0] mem_addr, mem_in, mem_out, pc, next_pc, cr0;
    logic [15:0] cs, ip, ss, ds, es, flags;
    logic [127:0] gpr, gpr_hi;
    logic [7:0] image [0:32'h11001f];
    int cycles = 0;
    int cursor;

    /* verilator lint_off PINCONNECTEMPTY */
    p5_scalar dut (
        .clk, .rst_n, .intr(1'b0), .intr_vector(8'b0), .halted(), .intr_ack(),
        .ads_n, .cache_n, .addr, .be_n, .brdy_n, .ken_n(1'b1), .data_in,
        .io_valid, .io_write(), .port(), .io_out(), .io_size(), .io_ready(1'b0), .io_in(32'b0),
        .mem_lock, .mem_valid, .mem_write, .mem_word, .mem_dword, .mem_addr, .mem_out, .mem_ready, .mem_in,
        .ds, .es, .ss, .cr0, .gdtr_base(), .idtr_base(), .ldtr_base(),
        .fs_base(), .gs_base(), .ldtr(), .ldtr_limit(), .gdtr_limit(), .idtr_limit(),
        .retire, .unsupported, .pc, .next_pc, .cs, .ip, .flags, .gpr, .gpr_hi, .op
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign brdy_n = cycles % 3 != 0;

    always_comb begin
        data_in = 0;
        if (addr == 29'h1ffffffe) data_in = 64'h00000000001000ea; // JMP 0000:1000
        else if (addr < 29'h4000)
            for (int lane = 0; lane < 8; lane++)
                data_in[lane*8 +: 8] = image[{addr, 3'b0} + unsigned'(lane)];
        mem_in = 0;
        if (mem_addr <= 32'h11001c)
            for (int lane = 0; lane < 4; lane++)
                mem_in[lane*8 +: 8] = image[mem_addr + unsigned'(lane)];
    end

    task automatic tick;
        if (rst_n) begin
            if (io_valid || mem_lock) $fatal(1, "unexpected I/O or lock at %h", pc);
            if (!ads_n && (!cache_n || be_n != 0)) $fatal(1, "unexpected fetch mode at %h", pc);
        end
        #5 clk = 1;
        #5 clk = 0;
        cycles++;
        if (cycles > 3000) $fatal(1, "timeout at %h op %h", pc, op);
        #1;
    endtask

    task automatic emit(input logic [7:0] value);
        image[cursor] = value;
        cursor++;
    endtask

    task automatic put_word(input logic [31:0] address, input logic [15:0] word_value);
        {image[address + 1], image[address]} = word_value;
    endtask

    task automatic descriptor(input logic [31:0] address, segment_base,
                              input logic [15:0] limit, input logic [7:0] access, config_byte);
        put_word(address, limit);
        put_word(address + 2, segment_base[15:0]);
        {image[address + 7], image[address + 6], image[address + 5], image[address + 4]} =
            {segment_base[31:24], config_byte, access, segment_base[23:16]};
    endtask

    task automatic mov_imm(input logic [7:0] opcode, input logic [15:0] value);
        emit(opcode);
        emit(value[7:0]);
        emit(value[15:8]);
    endtask

    task automatic mov_imm32(input logic [7:0] opcode, input logic [31:0] value);
        emit(8'h66);
        mov_imm(opcode, value[15:0]);
        emit(value[23:16]);
        emit(value[31:24]);
    endtask

    task automatic check_state(input logic [15:0] want_ip, want_si, want_di, want_cx, want_flags, want_bx);
        if ({cs, ip, ds, es, ss, cr0, flags, gpr_hi, gpr} !==
            {16'h0018, want_ip, 16'h0008, 16'h0020, 16'h0010, 32'h60000011, want_flags,
             HIGH_REGS, want_di, want_si, 32'b0, want_bx, 16'h0517, want_cx, 16'h0020})
            $fatal(1, "state mismatch CS:IP=%h:%h FLAGS=%h GPR=%h GPR_HI=%h", cs, ip, flags, gpr, gpr_hi);
    endtask

    task automatic check_stop(input logic [31:0] stop_pc, input logic [7:0] stop_op);
        while (!unsupported) begin
            if (mem_valid || retire) $fatal(1, "side effect before stop at %h", stop_pc);
            tick();
        end
        repeat (8) begin
            if (!unsupported || mem_valid || retire || pc !== stop_pc || op !== stop_op)
                $fatal(1, "imprecise stop at %h op %h, expected %h op %h", pc, op, stop_pc, stop_op);
            tick();
        end
    endtask

    task automatic check_transfer(input logic [15:0] want_ip, si, di, cx, want_flags,
                                  input logic write_transfer, input logic [31:0] address,
                                  input logic [15:0] value, input int stall_cycles);
        while (!mem_valid) begin
            if (unsupported || retire)
                $fatal(1, "before %s: PC %h op %h unsupported=%b retire=%b mem_valid=%b",
                       write_transfer ? "write" : "read", pc, op, unsupported, retire, mem_valid);
            check_state(want_ip, si, di, cx, want_flags, 0);
            tick();
        end
        for (int i = 0; i <= stall_cycles; i++) begin
            mem_ready = i == stall_cycles;
            #1;
            check_state(want_ip, si, di, cx, want_flags, 0);
            if (!mem_valid || unsupported || !mem_word || mem_dword || mem_write !== write_transfer ||
                mem_addr !== address || pc !== CODE_BASE + {16'b0, want_ip} || op !== 8'ha5 ||
                (write_transfer ? mem_out[15:0] : mem_in[15:0]) !== value)
                $fatal(1, "unexpected transfer at %h: write=%b address=%h word=%b dword=%b data=%h",
                       pc, mem_write, mem_addr, mem_word, mem_dword, write_transfer ? mem_out : mem_in);
            if (retire !== (write_transfer && mem_ready) ||
                (retire && next_pc !== pc + 32'd1))
                $fatal(1, "unexpected retirement at %h (next %h)", pc, next_pc);
            tick();
        end
        if (write_transfer) put_word(address, value);
        mem_ready = 0;
        #1;
    endtask

    initial begin
        string scenario;
        logic [15:0] si, di, cx, want_flags, ds_limit, es_limit, want_ip;
        logic [15:0] next_si [4], next_di [4], words [4];
        logic [31:0] source [4], destination [4];
        logic [31:0] stop_pc;
        logic [7:0] stop_op;
        int copies;
        bit backward, flat_es, updated_es;
        if (!$value$plusargs("case=%s", scenario)) $fatal(1, "missing case");
        si = 16'h0080;
        di = 16'h11e4;
        cx = 16'h4321;
        ds_limit = 16'hffff;
        es_limit = 16'hffff;
        copies = 0;
        case (scenario)
            "doom", "data_dpl", "ss_dpl": begin
                copies = 4;
                cx = 0;
                source = '{32'h100090, 32'h100092, 32'h100094, 32'h100096};
                destination = '{32'h17114, 32'h17116, 32'h17118, 32'h1711a};
                words = '{16'h5e3f, 16'h0000, 16'h9a00, 16'h05e4};
                next_si = '{16'h0082, 16'h0084, 16'h0086, 16'h0088};
                next_di = '{16'h11e6, 16'h11e8, 16'h11ea, 16'h11ec};
            end
            "backward": begin
                copies = 2;
                backward = 1;
                si = 0;
                di = 0;
                source = '{32'h100010, 32'h11000e, 0, 0};
                destination = '{32'h15f30, 32'h25f2e, 0, 0};
                words = '{16'h91ef, 16'h12c4, 0, 0};
                next_si = '{16'hfffe, 16'hfffc, 0, 0};
                next_di = '{16'hfffe, 16'hfffc, 0, 0};
            end
            "last_word", "flat_es": begin
                copies = 1;
                flat_es = scenario == "flat_es";
                ds_limit = flat_es ? 16'hffff : 16'h0081;
                es_limit = flat_es ? 16'hffff : 16'h11e5;
                if (flat_es) begin
                    si = 16'hfffe;
                    di = 16'hffff;
                end
                source[0] = flat_es ? 32'h11000e : 32'h100090;
                destination[0] = flat_es ? 32'h25f2f : 32'h17114;
                words[0] = 16'hb6d2;
                next_si[0] = flat_es ? 16'h0000 : 16'h0082;
                next_di[0] = flat_es ? 16'h0001 : 16'h11e6;
            end
            "ds_limit": ds_limit = 16'h0080;
            "es_limit": es_limit = 16'h11e4;
            "ds_ffff": si = 16'hffff;
            "es_ffff": di = 16'hffff;
            "movsb", "repne", "operand_prefix", "address_prefix", "segment_prefix": ;
            default: $fatal(1, "unknown case %s", scenario);
        endcase
        want_flags = backward ? 16'h04d7 : 16'h00d7;
        want_ip = ENTRY;

        descriptor(GDT + 8, DS_BASE, ds_limit, scenario == "data_dpl" ? 8'hb3 : 8'h93, 0);
        descriptor(GDT + 16, 32'h8000, 16'hffff, scenario == "ss_dpl" ? 8'hf3 : 8'h93, 0);
        descriptor(GDT + 24, CODE_BASE, 16'hffff, 8'h9b, 0);
        descriptor(GDT + 32, ES_BASE, es_limit, scenario == "data_dpl" ? 8'hf2 : 8'h93, flat_es ? 8'h8f : 8'h00);
        put_word(32'h500, 16'd39);
        put_word(32'h502, GDT[15:0]);

        cursor = 'h1000;
        mov_imm32(8'hb9, {16'habcd, cx});
        mov_imm32(8'hbe, {16'h1234, si});
        mov_imm32(8'hbf, {16'h5678, di});
        mov_imm(8'hb8, 16'hd700);
        emit(8'h9e); // SAHF
        emit(backward ? 8'hfd : 8'hfc);
        // LGDT [0500], LMSW AX, JMP 0018:3400.
        foreach_setup: begin
            static logic [7:0] setup [17] = '{8'h66, 8'h0f, 8'h01, 8'h16, 8'h00, 8'h05,
                8'hb8, 8'h01, 8'h00, 8'h0f, 8'h01, 8'hf0, 8'hea, 8'h00, 8'h34, 8'h18, 8'h00};
            foreach (setup[i]) emit(setup[i]);
        end

        cursor = int'(CODE_BASE) + 'h3400;
        mov_imm(8'hb8, 16'h0010);
        emit(8'h8e); emit(8'hd0);
        mov_imm(8'hb8, 16'h0008);
        emit(8'h8e); emit(8'hd8);
        mov_imm(8'hb8, 16'h0020);
        emit(8'h8e); emit(8'hc0);
        emit(8'he9);
        emit(8'h4d); emit(8'h00); // JMP to 0018:345F

        cursor = int'(START);
        if (copies != 0) begin
            for (int i = 0; i < copies; i++) begin
                emit(8'ha5);
                put_word(source[i], words[i]);
                put_word(destination[i], 16'hdead);
            end
            mov_imm(8'hbb, 16'hcafe);
            stop_pc = unsigned'(cursor);
            stop_op = 8'hcc;
            emit(stop_op);
        end else begin
            stop_pc = START;
            case (scenario)
                "movsb": stop_op = 8'ha4;
                "repne": stop_op = 8'hf2;
                // Single 66 A5 MOVSD is supported; REP MOVSD stays outside the subset.
                "operand_prefix": stop_op = 8'hf3;
                "address_prefix": stop_op = 8'h67;
                "segment_prefix": stop_op = 8'h36;
                default: stop_op = 8'ha5;
            endcase
            emit(stop_op);
            if (scenario == "operand_prefix") emit(8'h66);
            if (stop_op != 8'ha4 && stop_op != 8'ha5) emit(8'ha5);
        end

        tick();
        rst_n = 1;
        mem_ready = 1;
        #1;
        while (!(retire && next_pc == START)) begin
            if (unsupported && scenario == "ss_dpl" && pc == CODE_BASE + 'h3403) begin
                if (retire || ss != 0 || mem_write) $fatal(1, "accepted nonzero DPL stack");
                tick();
                check_stop(CODE_BASE + 'h3403, 8'h8e);
                $display("PASS protected MOVSW ss_dpl (stack rejected)");
                $finish;
            end
            if (unsupported) $fatal(1, "unexpected stop during bootstrap at %h", pc);
            if (mem_valid && mem_write) begin
                if (scenario != "data_dpl" || updated_es || !mem_dword ||
                    mem_addr != GDT + 36 || mem_out != 32'h0000f301)
                    $fatal(1, "unexpected descriptor write at %h data=%h", mem_addr, mem_out);
                updated_es = 1;
                image[GDT + 37] = 8'hf3;
            end
            tick();
        end
        if (scenario == "ss_dpl") $fatal(1, "nonzero DPL stack was loaded");
        if (scenario == "data_dpl" && !updated_es) $fatal(1, "missing ES accessed write");
        tick();
        mem_ready = 0;
        #1;
        check_state(want_ip, si, di, cx, want_flags, 0);

        for (int i = 0; i < copies; i++) begin
            check_transfer(want_ip, si, di, cx, want_flags, 0, source[i], words[i], i % 2 == 1 ? 1 : 4);
            check_transfer(want_ip, si, di, cx, want_flags, 1, destination[i], words[i], i % 2 == 1 ? 5 : 2);
            want_ip++;
            si = next_si[i];
            di = next_di[i];
            check_state(want_ip, si, di, cx, want_flags, 0);
        end
        if (copies != 0) begin
            while (!retire) begin
                if (unsupported || mem_valid) $fatal(1, "expected following MOV BX,imm16 at %h", pc);
                check_state(want_ip, si, di, cx, want_flags, 0);
                tick();
            end
            if (mem_valid || {pc, next_pc, op} !== {stop_pc - 32'd3, stop_pc, 8'hbb})
                $fatal(1, "incorrect following instruction at %h", pc);
            tick();
            want_ip += 16'd3;
        end
        mem_ready = 1;
        #1;
        check_stop(stop_pc, stop_op);
        check_state(want_ip, si, di, cx, want_flags, copies != 0 ? 16'hcafe : 16'h0000);
        $display("PASS protected MOVSW %s (%0d copies, %0d copy transfers)", scenario, copies, 2 * copies);
        $finish;
    end
endmodule
