// First functional U-path subset. See spec/spec.md for exclusions.
module p5_scalar (
    input logic clk, rst_n,
    output logic ads_n, cache_n,
    output logic [31:3] addr,
    output logic [7:0] be_n,
    input logic brdy_n, ken_n,
    input logic [63:0] data_in,
    output logic io_valid, io_write,
    output logic [7:0] port, io_out,
    input logic io_ready,
    input logic [7:0] io_in,
    output logic mem_valid, mem_write, mem_word,
    output logic [31:0] mem_addr,
    output logic [15:0] mem_out,
    input logic mem_ready,
    input logic [15:0] mem_in,
    output logic [15:0] ds, es, ss,
    output logic retire, unsupported,
    output logic [31:0] pc, next_pc,
    output logic [15:0] cs, ip, flags,
    output logic [127:0] gpr,
    output logic [7:0] op
);
    logic byte_valid, byte_ready, valid, redirect;
    logic [7:0] byte_data;
    logic [31:0] byte_addr, operand, base;
    logic [2:0] length;
    logic [15:0] sequential, next_ip, result;
    logic [8:0] diff;
    logic [15:0] add_lhs, add_rhs, segment_value, rm_word;
    logic [16:0] sum;
    logic segment_mov;
    logic [2:0] src, dst;
    logic [7:0] lhs, rhs;
    logic [31:0] ea;
    logic [15:0] sp, cx, di, stack_offset;
    logic push, pop, string_store, memory_mov;
    logic taken;
    logic [6:0] byte_index, src_index;

    p5_fetch fetch (
        .clk, .rst_n, .redirect, .target(next_pc),
        .fill_we(1'b0), .fill_enable(1'b0),
        .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .ads_n, .cache_n, .addr, .be_n, .brdy_n, .ken_n, .data_in
    );
    p5_decode decode (
        .clk, .rst_n, .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .valid, .unsupported, .accept(retire), .pc, .op, .operand, .length
    );

    assign io_valid = rst_n && valid && (op == 8'he4 || op == 8'he6);
    assign io_write = op == 8'he6;
    assign port = operand[7:0];
    assign io_out = gpr[7:0];
    assign sp = gpr[79:64];
    assign cx = gpr[31:16];
    assign di = gpr[127:112];
    assign push = op[7:3] == 5'b01010 || op == 8'he8 || op == 8'h1e;
    assign pop = op[7:3] == 5'b01011 || op == 8'hc3;
    assign stack_offset = push ? sp - 16'd2 : sp;
    assign string_store = op == 8'hf3;
    assign segment_mov = op == 8'h8c || op == 8'h8e;
    assign memory_mov = (op[7:2] == 6'b100010 || segment_mov) && operand[7:6] != 3;
    assign rm_word = memory_mov ? mem_in : gpr[dst*16 +: 16];
    always_comb begin
        case (src)
            0: segment_value = es;
            1: segment_value = cs;
            2: segment_value = ss;
            default: segment_value = ds;
        endcase
    end
    assign add_lhs = gpr[dst*16 +: 16];
    assign add_rhs = {{8{operand[15]}}, operand[15:8]};
    assign sum = {1'b0, add_lhs} + {1'b0, add_rhs};
    p5_ea16 addressing (
        .mode(operand[7:6]), .rm(dst), .disp(operand[23:8]),
        .bx(gpr[63:48]), .bp(gpr[95:80]), .si(gpr[111:96]), .di, .ds, .ss,
        .address(ea)
    );

    // ASSUMPTION: one outstanding logical data access, separate from fetch.
    assign mem_valid = rst_n && valid &&
        (push || pop || memory_mov || (string_store && cx != 0));
    assign mem_word = !memory_mov || segment_mov || op[0];
    assign mem_write = push || string_store || (memory_mov && !op[1]);
    always_comb begin
        if (push || pop) begin
            mem_addr = {12'b0, ss, 4'b0} + {16'b0, stack_offset};
            mem_out = op == 8'he8 ? sequential :
                      op == 8'h1e ? ds : gpr[op[2:0]*16 +: 16];
        end else if (string_store) begin
            mem_addr = {12'b0, es, 4'b0} + {16'b0, di};
            mem_out = gpr[15:0];
        end else begin
            mem_addr = ea;
            mem_out = segment_mov ? segment_value :
                      op[0] ? gpr[src*16 +: 16] : {8'b0, gpr[src_index +: 8]};
        end
    end
    assign retire = rst_n && valid && (!io_valid || io_ready) &&
                    (!mem_valid || mem_ready) && (!string_store || cx <= 1);
    assign sequential = ip + {13'b0, length};
    always_comb begin
        next_ip = sequential;
        taken = 1;
        case (op)
            8'hea: next_ip = operand[15:0];
            8'hc3: next_ip = mem_in;
            8'he8, 8'he9: next_ip = sequential + operand[15:0];
            8'heb, 8'h73, 8'h74, 8'h75: begin
                taken = op == 8'heb || (op == 8'h73 && !flags[0]) ||
                        (op == 8'h74 && flags[6]) || (op == 8'h75 && !flags[6]);
                if (taken) next_ip = sequential + {{8{operand[7]}}, operand[7:0]};
            end
            default: taken = 0;
        endcase
    end
    assign next_pc = (op == 8'hea ? {12'b0, operand[31:16], 4'b0} : base)
                     + {16'b0, next_ip};
    assign redirect = retire && taken;
    assign src = operand[5:3];
    assign dst = op[7:4] == 4'hb ? op[2:0] : operand[2:0];
    assign result = gpr[dst*16 +: 16] ^ gpr[src*16 +: 16];
    assign lhs = op == 8'h80 ? gpr[byte_index +: 8] : gpr[7:0];
    assign rhs = op == 8'h80 ? operand[15:8] : operand[7:0];
    assign diff = {1'b0,lhs} - {1'b0,rhs};
    assign byte_index = {1'b0, dst[1:0], dst[2], 3'b0};
    assign src_index = {1'b0, src[1:0], src[2], 3'b0};

    // ASSUMPTION: serialize register updates at packet acceptance.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cs <= 16'hf000;
            base <= 32'hffff0000;
            ip <= 16'hfff0;
            flags <= 2;
            ds <= 0;
            es <= 0;
            ss <= 0;
            gpr <= 128'h0000_0000_0000_0000_0000_0517_0000_0000;
        end else if (string_store && mem_valid && mem_ready) begin
            gpr[31:16] <= cx - 1'b1;
            gpr[127:112] <= flags[10] ? di - 16'd2 : di + 16'd2;
            if (retire) ip <= sequential;
        end else if (retire) begin
            ip <= next_ip;
            case (op)
                8'hea: begin
                    cs <= operand[31:16];
                    base <= {12'b0,operand[31:16],4'b0};
                end
                8'hfa: flags[9] <= 0;
                8'he4: gpr[7:0] <= io_in;
                8'hfc, 8'hfd: flags[10] <= op[0];
                8'h83: begin
                    gpr[dst*16 +: 16] <= sum[15:0];
                    flags[11] <= !(add_lhs[15] ^ add_rhs[15]) && (sum[15] ^ add_lhs[15]);
                    flags[7] <= sum[15];
                    flags[6] <= sum[15:0] == 0;
                    flags[4] <= sum[4] ^ add_lhs[4] ^ add_rhs[4];
                    flags[2] <= ~^sum[7:0];
                    flags[0] <= sum[16];
                end
                8'h8c: if (!memory_mov) gpr[dst*16 +: 16] <= segment_value;
                8'h8e: case (src)
                    0: es <= rm_word;
                    2: ss <= rm_word;
                    3: ds <= rm_word;
                    default: ;
                endcase
                8'h88: if (!memory_mov) gpr[byte_index +: 8] <= gpr[src_index +: 8];
                8'h89: if (!memory_mov) gpr[dst*16 +: 16] <= gpr[src*16 +: 16];
                8'h8a: gpr[src_index +: 8] <= memory_mov ? mem_in[7:0] : gpr[byte_index +: 8];
                8'h8b: gpr[src*16 +: 16] <= rm_word;
                8'he8: gpr[79:64] <= stack_offset;
                8'hc3: gpr[79:64] <= sp + 16'd2;
                8'h31: begin
                    gpr[dst*16 +: 16] <= result;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]}
                        <= {1'b0,result[15],result == 0,1'b0,~^result[7:0],1'b0};
                end
                8'h3c, 8'h80: begin
                    flags[11] <= (lhs[7] ^ rhs[7]) && (lhs[7] ^ diff[7]);
                    flags[7] <= diff[7];
                    flags[6] <= diff[7:0] == 0;
                    flags[4] <= lhs[3:0] < rhs[3:0];
                    flags[2] <= ~^diff[7:0];
                    flags[0] <= diff[8];
                end
                default: if (op[7:4] == 4'hb) begin
                    if (op[3]) gpr[dst*16 +: 16] <= operand[15:0];
                    else gpr[byte_index +: 8] <= operand[7:0];
                end else if (push) begin
                    gpr[79:64] <= stack_offset;
                end else if (pop) begin
                    if (op[2:0] != 4) gpr[79:64] <= sp + 16'd2;
                    gpr[op[2:0]*16 +: 16] <= mem_in;
                end
            endcase
        end
    end
endmodule
