// Intel 241430-004, MOV pp. 25-224–226 and ch. 11 segment limits.
// Each vector specifies instruction bytes and the expected physical bus request.
module tb_protected_es_store;
    localparam logic [31:0] CODE_BASE = 32'h1a2c0, START = 32'h1d8b0, ES_BASE = 32'h104010;
    localparam logic [15:0] ENTRY = 16'h35f0, REAL_CS = 16'h1a2c, PROTECTED_CS = 16'h0018;
    localparam logic [15:0] DS = 16'h0008, SS = 16'h0010, ES = 16'h0050;
    localparam int GDT = 'h600;
    localparam logic [127:0] HIGH_REGS = 128'h5678_1234_abcd_0000_2468_0000_0000_0000;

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
    logic [7:0] image [0:131071];
    int cycles = 0;
    int cursor;
    bit real_mode;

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
            for (int i = 0; i < 8; i++)
                data_in[i*8 +: 8] = image[{addr, 3'b0} + unsigned'(i)];

        mem_in = 32'hca53_7986;
        if (mem_addr < 32'h658)
            for (int i = 0; i < 4; i++)
                mem_in[i*8 +: 8] = image[mem_addr + unsigned'(i)];
    end

    task automatic tick;
        if (rst_n && (io_valid || mem_lock || (!ads_n && (!cache_n || be_n != 0))))
            $fatal(1, "unexpected bus control at %h", pc);
        #5 clk = 1;
        #5 clk = 0;
        cycles++;
        if (cycles > 3000) $fatal(1, "timeout at %h op %h", pc, op);
        #1;
    endtask

    task automatic emit(input logic [55:0] bytes, input int count);
        for (int i = 0; i < count; i++) begin
            image[cursor] = bytes[i*8 +: 8];
            cursor++;
        end
    endtask

    task automatic descriptor(input int address, input logic [31:0] segment_base,
                              input logic [15:0] limit, input logic [7:0] access, config_byte);
        cursor = address;
        emit({32'b0, segment_base[7:0], limit}, 3);
        emit({16'b0, segment_base[31:24], config_byte, access, segment_base[23:8]}, 5);
    endtask

    task automatic load_segments;
        emit(56'hd08e0010b8, 5); // MOV AX,SS selector; MOV SS,AX
        emit(56'hd88e0008b8, 5); // MOV AX,DS selector; MOV DS,AX
        emit(56'hc08e0050b8, 5); // MOV AX,ES selector; MOV ES,AX
    endtask

    task automatic jump_far(input logic [15:0] selector, target_ip);
        emit({16'b0, selector, target_ip, 8'hea}, 5);
    endtask

    task automatic check_state(input logic [15:0] expected_ip, cx);
        if ({cs, ip, ds, ss, es, cr0, flags, gpr_hi, gpr} !==
            {real_mode ? REAL_CS : PROTECTED_CS, expected_ip, DS, SS, ES,
             real_mode ? 32'h60000010 : 32'h60000011, 16'h00d7, HIGH_REGS,
             16'h0040, 16'hfff8, 16'h0200, 16'h0000, 16'h0010, 16'h0517, cx, ES})
            $fatal(1, "unexpected architectural state CS:IP=%h:%h FLAGS=%h GPR=%h HI=%h CR0=%h",
                   cs, ip, flags, gpr, gpr_hi, cr0);
    endtask

    task automatic check_store(input logic [31:0] address, expected_next,
                               input bit word_store, input logic [15:0] value);
        while (!mem_valid) begin
            if (unsupported || retire)
                $fatal(1, "before store PC=%h op=%h unsupported=%b retire=%b mem_valid=%b",
                       pc, op, unsupported, retire, mem_valid);
            check_state(ENTRY, 0);
            tick();
        end
        for (int i = 0; i <= 4; i++) begin
            mem_ready = i == 4;
            #1;
            check_state(ENTRY, 0);
            if (!mem_valid || unsupported || !mem_write || mem_dword || mem_word !== word_store ||
                {pc, op, next_pc, mem_addr, mem_out} !== {START, 8'h26, expected_next, address, 16'b0, value} ||
                retire !== mem_ready)
                $fatal(1, "bad store at %h next=%h addr=%h word=%b data=%h ready=%b retire=%b",
                       pc, next_pc, mem_addr, mem_word, mem_out, mem_ready, retire);
            tick();
        end
    endtask

    task automatic check_stop(input logic [31:0] stop_pc, input logic [7:0] stop_op,
                              input logic [15:0] cx);
        while (!unsupported) begin
            if (mem_valid || retire) $fatal(1, "side effect before stop at %h", stop_pc);
            check_state(16'(stop_pc - CODE_BASE), cx);
            tick();
        end
        repeat (8) begin
            if (!unsupported || mem_valid || retire || pc !== stop_pc || op !== stop_op)
                $fatal(1, "imprecise stop at %h op %h, expected %h op %h", pc, op, stop_pc, stop_op);
            check_state(16'(stop_pc - CODE_BASE), cx);
            tick();
        end
    endtask

    initial begin
        string scenario;
        logic [55:0] packet;
        int length;
        logic [31:0] address, following;
        logic [15:0] value, limit;
        bit word_store, stop, flat_es;
        if (!$value$plusargs("case=%s", scenario)) $fatal(1, "missing case");

        packet = 56'h01_07_c6_26; // 26 C6 07 01
        length = 4;
        address = 32'h104020;
        value = 16'h0001;
        limit = 16'hffff;
        real_mode = scenario == "real_byte" || scenario == "real_word";
        case (scenario)
            "doom": ;
            "byte_direct": begin // ES:[0330h]
                packet = 56'ha9_03_30_06_c6_26; length = 6; address = 32'h104340; value = 16'h00a9;
            end
            "byte_disp8": begin // ES:[BP-10h]
                packet = 56'h9d_f0_46_c6_26; length = 5; address = 32'h104200; value = 16'h009d;
            end
            "word_nodisp": begin // ES:[DI]
                packet = 56'h7b_d4_05_c7_26; length = 5; address = 32'h104050; value = 16'h7bd4;
            end
            "word_disp8": begin // ES:[BP+SI-1Ch]
                packet = 56'ha5_78_e4_42_c7_26; length = 6; address = 32'h1041ec; value = 16'ha578;
            end
            "word_direct": begin // ES:[1234h], seven bytes
                packet = 56'hc3_5a_12_34_06_c7_26; length = 7; address = 32'h105244; value = 16'hc35a;
            end
            "word_disp16", "real_word": begin // ES:[BX+SI+FFF9h], wrapped offset 0001h
                packet = 56'hbe_ef_ff_f9_80_c7_26; length = 7;
                address = real_mode ? 32'h501 : 32'h104011; value = 16'hbeef;
            end
            "last_byte", "byte_past": begin
                limit = scenario == "last_byte" ? 16'h0010 : 16'h000f;
                stop = scenario == "byte_past";
            end
            "last_word", "word_past": begin // ES:[BX]
                packet = 56'h46_e2_07_c7_26; length = 5; value = 16'h46e2;
                limit = scenario == "last_word" ? 16'h0011 : 16'h0010;
                stop = scenario == "word_past";
            end
            "word_end", "flat_es": begin // ES:[FFFFh], the second byte is at offset 10000h
                packet = 56'h0f_5e_ff_ff_06_c7_26; length = 7; address = 32'h11400f; value = 16'h0f5e;
                flat_es = scenario == "flat_es";
                stop = !flat_es;
            end
            "byte_ext": begin packet = 56'h01_0f_c6_26; stop = 1; end
            "word_ext": begin packet = 56'hbc_ab_3f_c7_26; length = 5; stop = 1; end
            "byte_reg": begin packet = 56'h99_c3_c6_26; stop = 1; end
            "word_reg": begin packet = 56'hbc_ab_c3_c7_26; length = 5; stop = 1; end
            "real_byte": address = 32'h510;
            default: $fatal(1, "unknown case %s", scenario);
        endcase
        word_store = packet[15:8] == 8'hc7;
        following = START + unsigned'(length);

        descriptor(GDT + int'(DS), 32'h5000, 16'hffff, 8'h93, 0);
        descriptor(GDT + int'(SS), 32'h8000, 16'hffff, 8'h93, 0);
        descriptor(GDT + int'(PROTECTED_CS), CODE_BASE, 16'hffff, 8'h9b, 0);
        descriptor(GDT + int'(ES), ES_BASE, limit, 8'h93, flat_es ? 8'h8f : 8'h00);
        cursor = 'h500;
        emit(56'h000006000057, 6); // GDTR limit 0057h, base 0600h
        cursor = 'h1000;
        emit(56'h24680010bb66, 6); // MOV EBX,24680010h
        emit(56'habcd0200bd66, 6); // MOV EBP,ABCD0200h
        emit(56'h1234fff8be66, 6); // MOV ESI,1234FFF8h
        emit(56'h56780040bf66, 6); // MOV EDI,56780040h
        emit(56'h9ed700b8, 4);     // MOV AX,D700h; SAHF
        if (real_mode) begin
            load_segments();
            jump_far(REAL_CS, ENTRY);
        end else begin
            emit(56'h050016010f66, 6); // LGDT [0500h]
            emit(56'hf0010f0001b8, 6); // MOV AX,0001h; LMSW AX
            jump_far(PROTECTED_CS, 16'h3500);
            cursor = int'(CODE_BASE) + 'h3500;
            load_segments();
            emit(56'h00dee9, 3); // JMP 35F0h
        end
        cursor = int'(START);
        emit(packet, length);
        emit(56'hccdef0b9, 4); // MOV CX,DEF0h; INT3 (stop sentinel)

        tick();
        rst_n = 1;
        mem_ready = 1;
        #1;
        while (!(retire && next_pc == START)) begin
            if (unsupported || (mem_valid && mem_write))
                $fatal(1, "unexpected stop or write during bootstrap at %h", pc);
            tick();
        end
        tick();
        check_state(ENTRY, 0);
        if (stop) check_stop(START, 8'h26, 0);
        else begin
            mem_ready = 0;
            #1;
            check_store(address, following, word_store, value);
            while (!retire) begin
                if (mem_valid || unsupported) $fatal(1, "expected next MOV CX,imm16 at %h", following);
                check_state(16'(following - CODE_BASE), 0);
                tick();
            end
            if (mem_valid || {pc, op, next_pc} !== {following, 8'hb9, following + 32'd3})
                $fatal(1, "incorrect instruction after store at %h", pc);
            check_state(16'(following - CODE_BASE), 0);
            tick();
            check_stop(following + 32'd3, 8'hcc, 16'hdef0);
        end
        $display("PASS ES immediate store %s (%0d accepted writes)", scenario, stop ? 0 : 1);
        $finish;
    end
endmodule
