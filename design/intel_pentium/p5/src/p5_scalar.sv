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
    logic [2:0] src, dst;
    logic [7:0] mov_byte;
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
    assign retire = rst_n && valid && (!io_valid || io_ready);
    assign sequential = ip + {13'b0, length};
    always_comb begin
        next_ip = sequential;
        taken = 1;
        case (op)
            8'hea: next_ip = operand[15:0];
            8'he9: next_ip = sequential + operand[15:0];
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
    assign diff = {1'b0,gpr[7:0]} - {1'b0,operand[7:0]};
    assign byte_index = {1'b0, dst[1:0], dst[2], 3'b0};
    assign src_index = {1'b0, src[1:0], src[2], 3'b0};
    assign mov_byte = op == 8'h88 ? gpr[src_index +: 8] : operand[7:0];

    // ASSUMPTION: serialize register updates at packet acceptance.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cs <= 16'hf000;
            base <= 32'hffff0000;
            ip <= 16'hfff0;
            flags <= 2;
            gpr <= 128'h0000_0000_0000_0000_0000_0517_0000_0000;
        end else if (retire) begin
            ip <= next_ip;
            case (op)
                8'hea: begin
                    cs <= operand[31:16];
                    base <= {12'b0,operand[31:16],4'b0};
                end
                8'hfa: flags[9] <= 0;
                8'he4: gpr[7:0] <= io_in;
                8'h88: gpr[byte_index +: 8] <= mov_byte;
                8'h89: gpr[dst*16 +: 16] <= gpr[src*16 +: 16];
                8'h31: begin
                    gpr[dst*16 +: 16] <= result;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]}
                        <= {1'b0,result[15],result == 0,1'b0,~^result[7:0],1'b0};
                end
                8'h3c: begin
                    flags[11] <= (gpr[7] ^ operand[7]) && (gpr[7] ^ diff[7]);
                    flags[7] <= diff[7];
                    flags[6] <= diff[7:0] == 0;
                    flags[4] <= gpr[3:0] < operand[3:0];
                    flags[2] <= ~^diff[7:0];
                    flags[0] <= diff[8];
                end
                default: if (op[7:4] == 4'hb) begin
                    if (op[3]) gpr[dst*16 +: 16] <= operand[15:0];
                    else gpr[byte_index +: 8] <= mov_byte;
                end
            endcase
        end
    end
endmodule
