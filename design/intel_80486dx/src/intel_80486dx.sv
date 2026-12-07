// Intel i486DX fetch, D1 decode, D2 address generation, EX, and WB.
module intel_80486dx #(
    parameter logic [7:0] STEPPING = 8'h00
) (
    input  logic         clk,
    input  logic         rst_n,

    output logic         fetch_valid,
    output logic [31:0]  fetch_addr,
    input  logic         fetch_ready,
    input  logic [31:0]  fetch_rdata,

    output logic         data_valid,
    output logic         data_write,
    output logic [31:0]  data_addr,
    output logic [2:0]   data_size,
    output logic [31:0]  data_wdata,
    input  logic         data_ready,
    input  logic [31:0]  data_rdata,

    output logic         retire,
    output logic [31:0]  retire_ip,
    output logic         halted,
    output logic         unsupported,
    output logic         agi_stall,
    output logic [31:0]  eip,
    output logic [15:0]  cs,
    output logic [31:0]  eflags,
    output logic [31:0]  cr0,
    output logic [255:0] registers
);
    typedef enum logic [3:0] {
        INVALID, NOP, MOV_IMM, MOV_REG, LOAD, STORE, ADD, XOR_REG,
        JMP_SHORT, JMP_FAR, HALT, READ_CR0, WRITE_CR0
    } operation_t;

    typedef struct packed {
        operation_t op;
        logic operand32, address32;
        logic [2:0] src, dst, base, index;
        logic writes_reg, uses_base, uses_index;
        logic [1:0] scale;
        logic [31:0] displacement, immediate, ip, next_ip;
        logic [15:0] segment;
    } decoded_t;

    typedef struct packed {
        operation_t op;
        logic operand32, writes_reg;
        logic [2:0] dst;
        logic [31:0] source, destination, address, ip, next_ip;
        logic [15:0] segment;
    } execute_t;

    typedef struct packed {
        operation_t op;
        logic writes_reg, writes_flags;
        logic [2:0] dst;
        logic [31:0] result, flags, ip, next_ip;
        logic [15:0] segment;
    } writeback_t;

    logic [31:0] gpr [8];
    logic [31:0] fetch_ip, cs_base;
    logic [127:0] window;
    logic [5:0] queued_bytes;
    logic [4:0] consume;
    logic [4:0] length;
    logic [7:0] opcode;
    logic operand32, address32, two_byte, has_modrm, too_long;
    logic lock_prefix;
    logic [1:0] rep_prefix, modrm_mode, scale;
    logic [2:0] reg_field, rm_field, base_reg, index_reg;
    logic base_valid, index_valid;
    logic [31:0] displacement, immediate;
    logic [15:0] immediate2;
    logic seg_override, unused_default_ss;
    logic [2:0] unused_segment;
    logic [3:0] unused_prefix_len;

    decoded_t decode, d1;
    execute_t ex;
    writeback_t wb, ex_result;
    logic d1_valid, ex_valid, wb_valid;
    logic memory_op, ex_done, ex_writes, control_retire, redirect, stop_fetch;
    logic data_request_ready, write_buffer_empty, serializing, bad_cr0;
    logic advance_d1, accept_decode;
    logic [31:0] redirect_addr, d2_address, d2_source, d2_destination;
    logic [63:0] alu_result;

    assign registers = {gpr[7], gpr[6], gpr[5], gpr[4], gpr[3], gpr[2], gpr[1], gpr[0]};

    intel_80486dx_prefetch prefetch (
        .enable(rst_n && !halted && !unsupported && !stop_fetch),
        .*
    );

    // D1 determines instruction format. D2 reads registers and forms the
    // effective address independently of the execute-stage arithmetic.
    intel_80386_decode #(.I486_PROFILE(1'b1)) format_decode (
        .window_i(window), .code32_i(1'b0), .prefix_len_o(unused_prefix_len),
        .seg_override_o(seg_override), .seg_o(unused_segment),
        .opsize32_o(operand32), .addrsize32_o(address32), .lock_o(lock_prefix),
        .rep_o(rep_prefix), .two_byte_o(two_byte), .opcode_o(opcode),
        .has_modrm_o(has_modrm), .mod_o(modrm_mode), .reg_o(reg_field), .rm_o(rm_field),
        .base_valid_o(base_valid), .base_o(base_reg), .index_valid_o(index_valid),
        .index_o(index_reg), .scale_o(scale), .disp_o(displacement),
        .default_ss_o(unused_default_ss), .imm1_o(immediate), .imm2_o(immediate2),
        .length_o(length), .too_long_o(too_long)
    );

    always_comb begin
        decode = '0;
        decode.operand32 = operand32;
        decode.address32 = address32;
        decode.ip = fetch_ip;
        decode.next_ip = {16'b0, fetch_ip[15:0] + 16'(length)};
        decode.segment = immediate2;
        decode.immediate = immediate;
        decode.displacement = displacement;
        decode.base = base_reg;
        decode.index = index_reg;
        decode.scale = scale;
        decode.uses_base = base_valid;
        decode.uses_index = index_valid;
        if (two_byte && !too_long && !lock_prefix && !seg_override && rep_prefix == 0 &&
            modrm_mode == 2'b11 && reg_field == 0) begin
            case (opcode)
                8'h20: begin
                    decode.op = READ_CR0;
                    decode.operand32 = 1'b1;
                    decode.dst = rm_field;
                    decode.writes_reg = 1'b1;
                end
                8'h22: begin
                    decode.op = WRITE_CR0;
                    decode.operand32 = 1'b1;
                    decode.src = rm_field;
                end
                default: ;
            endcase
        end else if (!two_byte && !too_long && !lock_prefix && !seg_override && rep_prefix == 0) begin
            casez (opcode)
                8'h90: decode.op = NOP;
                8'b10111???: begin
                    decode.op = MOV_IMM;
                    decode.dst = opcode[2:0];
                    decode.writes_reg = 1'b1;
                end
                8'h89, 8'h8b: begin
                    decode.src = opcode[1] ? rm_field : reg_field;
                    decode.dst = opcode[1] ? reg_field : rm_field;
                    if (has_modrm && modrm_mode == 2'b11) begin
                        decode.op = MOV_REG;
                        decode.writes_reg = 1'b1;
                    end else if (opcode[1]) begin
                        decode.op = LOAD;
                        decode.writes_reg = 1'b1;
                    end else decode.op = STORE;
                end
                8'ha1, 8'ha3: begin
                    decode.op = opcode[1] ? STORE : LOAD;
                    decode.displacement = immediate;
                    decode.writes_reg = !opcode[1];
                end
                8'h01, 8'h03, 8'h31, 8'h33: begin
                    if (has_modrm && modrm_mode == 2'b11) begin
                        decode.op = opcode[4] ? XOR_REG : ADD;
                        decode.src = opcode[1] ? rm_field : reg_field;
                        decode.dst = opcode[1] ? reg_field : rm_field;
                        decode.writes_reg = 1'b1;
                    end
                end
                8'heb: begin
                    decode.op = JMP_SHORT;
                    decode.next_ip = {16'b0, decode.next_ip[15:0] + {{8{immediate[7]}}, immediate[7:0]}};
                end
                8'hea: if (!operand32) begin
                    decode.op = JMP_FAR;
                    decode.next_ip = {16'b0, immediate[15:0]};
                end
                8'hf4: decode.op = HALT;
                default: ;
            endcase
        end
    end

    assign memory_op = ex.op == LOAD || ex.op == STORE;
    intel_80486dx_write_buffer write_buffer (
        .request_valid(ex_valid && memory_op), .request_write(ex.op == STORE),
        .request_addr(ex.address), .request_size(ex.operand32 ? 3'd4 : 3'd2),
        .request_wdata(ex.source), .request_ready(data_request_ready),
        .empty(write_buffer_empty), .*
    );

    assign serializing = ex.op == READ_CR0 || ex.op == WRITE_CR0;
    // This real-address subset implements the cache controls in CR0.
    assign bad_cr0 = ex.op == WRITE_CR0 &&
                     ((ex.source & ~32'h6000_0000) != 0 || ex.source[30:29] == 2'b01);
    assign ex_done = ex_valid && (!memory_op || data_request_ready) &&
                     ((ex.op != HALT && !serializing) || write_buffer_empty);
    assign ex_writes = ex_done && ex.writes_reg;

    assign redirect = ex_valid && (ex.op == JMP_SHORT || ex.op == JMP_FAR ||
                                   (serializing && write_buffer_empty && !bad_cr0));
    assign redirect_addr = (ex.op == JMP_FAR ? ({16'b0, ex.segment} << 4) : cs_base) + ex.next_ip;
    assign stop_fetch = (ex_valid && (ex.op == HALT || ex.op == INVALID || bad_cr0)) ||
                        (wb_valid && (wb.op == HALT || wb.op == INVALID));
    assign control_retire = redirect || stop_fetch;

    // Address operands from the immediately preceding EX stage interlock.
    // Ordinary register operands forward from EX and WB.
    assign agi_stall = d1_valid && ex_valid && ex.writes_reg &&
                       ((d1.uses_base && d1.base == ex.dst) || (d1.uses_index && d1.index == ex.dst));
    assign advance_d1 = d1_valid && (!ex_valid || ex_done) && !agi_stall && !control_retire;
    assign accept_decode = (!d1_valid || advance_d1) && !control_retire &&
                           !halted && !unsupported && queued_bytes >= {1'b0, length} &&
                           queued_bytes != 0;
    assign consume = accept_decode ? length : 5'b0;

    function automatic logic [31:0] read_wb(input logic [2:0] reg_index);
        if (wb_valid && wb.writes_reg && wb.dst == reg_index) return wb.result;
        return gpr[reg_index];
    endfunction

    function automatic logic [31:0] read_forwarded(input logic [2:0] reg_index);
        if (ex_writes && ex.dst == reg_index) return ex_result.result;
        return read_wb(reg_index);
    endfunction

    always_comb begin
        d2_source = read_forwarded(d1.src);
        d2_destination = read_forwarded(d1.dst);
        d2_address = d1.displacement;
        if (d1.uses_base) d2_address += read_wb(d1.base);
        if (d1.uses_index) d2_address += read_wb(d1.index) << d1.scale;
        if (!d1.address32) d2_address = {16'b0, d2_address[15:0]};
    end

    always_comb begin
        alu_result = intel_80386_pkg::alu(
            ex.op == ADD ? intel_80386_pkg::ALU_ADD : intel_80386_pkg::ALU_XOR,
            ex.operand32 ? 2'd2 : 2'd1, ex.destination, ex.source, 1'b0
        );
        ex_result = '0;
        ex_result.op = bad_cr0 ? INVALID : ex.op;
        ex_result.writes_reg = ex.writes_reg;
        ex_result.writes_flags = ex.op == ADD || ex.op == XOR_REG;
        ex_result.flags = alu_result[63:32];
        ex_result.dst = ex.dst;
        ex_result.ip = ex.ip;
        ex_result.next_ip = ex.next_ip;
        ex_result.segment = ex.segment;
        case (ex.op)
            MOV_REG: ex_result.result = ex.source;
            MOV_IMM: ex_result.result = ex.address;
            LOAD: ex_result.result = data_rdata;
            READ_CR0: ex_result.result = cr0;
            default: ex_result.result = alu_result[31:0];
        endcase
        if (!ex.operand32)
            ex_result.result[31:16] = ex.destination[31:16];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            d1_valid <= 1'b0;
            ex_valid <= 1'b0;
            wb_valid <= 1'b0;
            d1 <= '0;
            ex <= '0;
            wb <= '0;
            fetch_ip <= 32'h0000_fff0;
            eip <= 32'h0000_fff0;
            cs <= 16'hf000;
            cs_base <= 32'hffff_0000;
            eflags <= 32'h0000_0002;
            cr0 <= 32'h6000_0000;
            for (int i = 0; i < 8; i++) gpr[i] <= '0;
            gpr[2] <= {24'h000004, STEPPING};
            halted <= 1'b0;
            unsupported <= 1'b0;
            retire <= 1'b0;
            retire_ip <= '0;
        end else begin
            retire <= wb_valid && wb.op != INVALID;
            if (wb_valid) begin
                retire_ip <= wb.ip;
                if (wb.writes_reg) gpr[wb.dst] <= wb.result;
                if (wb.writes_flags)
                    eflags <= (eflags & ~intel_80386_pkg::STATUS_FLAGS) |
                              (wb.flags & intel_80386_pkg::STATUS_FLAGS);
                if (wb.op != INVALID) eip <= wb.next_ip;
                if (wb.op == JMP_FAR) cs <= wb.segment;
                if (wb.op == HALT) halted <= 1'b1;
                if (wb.op == INVALID) unsupported <= 1'b1;
            end

            wb_valid <= ex_done;
            if (ex_done) wb <= ex_result;
            if (ex_done) ex_valid <= 1'b0;
            if (advance_d1) begin
                ex_valid <= 1'b1;
                ex <= '{op: d1.op, operand32: d1.operand32, writes_reg: d1.writes_reg,
                        dst: d1.dst, source: d2_source, destination: d2_destination,
                        address: d1.op == MOV_IMM ? d1.immediate : d2_address,
                        ip: d1.ip, next_ip: d1.next_ip, segment: d1.segment};
                d1_valid <= 1'b0;
            end
            if (accept_decode) begin
                d1 <= decode;
                d1_valid <= 1'b1;
                fetch_ip <= {16'b0, fetch_ip[15:0] + 16'(length)};
            end
            if (control_retire) d1_valid <= 1'b0;
            if (redirect) begin
                fetch_ip <= ex.next_ip;
                if (ex.op == WRITE_CR0) cr0 <= ex.source;
                if (ex.op == JMP_FAR) cs_base <= {12'b0, ex.segment, 4'b0};
            end
        end
    end
endmodule
