// Intel 243007-002, chapter 5. Operands have already been read.
module p2_mmx_alu (
    input  logic [7:0] opcode,
    input  logic [63:0] a, b,
    output logic valid,
    output logic [63:0] result
);
    function automatic integer clamp(input integer x, lo, hi);
        return x < lo ? lo : x > hi ? hi : x;
    endfunction

    logic [127:0] pair_data;
    logic signed [31:0] product [4];
    for (genvar i = 0; i < 4; i++) begin : g_mul
        assign product[i] = $signed(a[16*i+:16]) * $signed(b[16*i+:16]);
    end
    assign pair_data = {b, a};

    // Preserve the high count bits without building a 64-stage shifter.
    logic [6:0] count;
    assign count = {|b[63:6], b[5:0]};

    always_comb begin
        valid = 1;
        result = 0;
        case (opcode)
            8'hdb: result = a & b;
            8'hdf: result = ~a & b;
            8'heb: result = a | b;
            8'hef: result = a ^ b;
            8'hd3: result = a >> count;
            8'hf3: result = a << count;
            8'h60, 8'h68, 8'h63, 8'h67, 8'h64, 8'h74,
            8'hfc, 8'hf8, 8'hdc, 8'hd8, 8'hec, 8'he8:
                for (int i = 0; i < 8; i++) begin
                    automatic logic [7:0] x, y;
                    automatic integer sx, sy, ux, uy, w;
                    x = a[8*i+:8];
                    y = b[8*i+:8];
                    sx = int'($signed(x));
                    sy = int'($signed(y));
                    ux = int'(x);
                    uy = int'(y);
                    w = int'($signed(pair_data[16*i+:16]));
                    case (opcode)
                        8'h60, 8'h68: result[8*i+:8] = pair_data[64*(i%2)+32*int'(opcode[3])+8*(i/2)+:8];
                        8'h63: result[8*i+:8] = 8'(clamp(w,-128,127));
                        8'h67: result[8*i+:8] = 8'(clamp(w,0,255));
                        8'h64: result[8*i+:8] = {8{sx > sy}};
                        8'h74: result[8*i+:8] = {8{x == y}};
                        8'hfc: result[8*i+:8] = x + y;
                        8'hf8: result[8*i+:8] = x - y;
                        8'hdc: result[8*i+:8] = 8'(clamp(ux+uy,0,255));
                        8'hd8: result[8*i+:8] = 8'(clamp(ux-uy,0,255));
                        8'hec: result[8*i+:8] = 8'(clamp(sx+sy,-128,127));
                        default: result[8*i+:8] = 8'(clamp(sx-sy,-128,127));
                    endcase
                end
            8'h61, 8'h69, 8'h6b, 8'h65, 8'h75, 8'hfd, 8'hf9, 8'hdd,
            8'hd9, 8'hed, 8'he9, 8'hd5, 8'he5, 8'hd1, 8'he1, 8'hf1:
                for (int i = 0; i < 4; i++) begin
                    automatic logic [15:0] x, y;
                    automatic integer sx, sy, ux, uy;
                    x = a[16*i+:16];
                    y = b[16*i+:16];
                    sx = int'($signed(x));
                    sy = int'($signed(y));
                    ux = int'(x);
                    uy = int'(y);
                    case (opcode)
                        8'h61, 8'h69: result[16*i+:16] = pair_data[64*(i%2)+32*int'(opcode[3])+16*(i/2)+:16];
                        8'h6b: result[16*i+:16] = 16'(clamp($signed(pair_data[32*i+:32]),-32768,32767));
                        8'h65: result[16*i+:16] = {16{sx > sy}};
                        8'h75: result[16*i+:16] = {16{x == y}};
                        8'hfd: result[16*i+:16] = x + y;
                        8'hf9: result[16*i+:16] = x - y;
                        8'hdd: result[16*i+:16] = 16'(clamp(ux+uy,0,65535));
                        8'hd9: result[16*i+:16] = 16'(clamp(ux-uy,0,65535));
                        8'hed: result[16*i+:16] = 16'(clamp(sx+sy,-32768,32767));
                        8'he9: result[16*i+:16] = 16'(clamp(sx-sy,-32768,32767));
                        8'hd5: result[16*i+:16] = product[i][15:0];
                        8'he5: result[16*i+:16] = product[i][31:16];
                        8'hd1: result[16*i+:16] = x >> count;
                        8'he1: result[16*i+:16] = $signed(x) >>> count;
                        default: result[16*i+:16] = x << count;
                    endcase
                end
            8'h62, 8'h6a, 8'h66, 8'h76, 8'hfe, 8'hfa, 8'hf5, 8'hd2, 8'he2, 8'hf2:
                for (int i = 0; i < 2; i++) begin
                    automatic logic [31:0] x, y;
                    x = a[32*i+:32];
                    y = b[32*i+:32];
                    case (opcode)
                        8'h62, 8'h6a: result[32*i+:32] = pair_data[64*i+32*int'(opcode[3])+:32];
                        8'h66: result[32*i+:32] = {32{$signed(x) > $signed(y)}};
                        8'h76: result[32*i+:32] = {32{x == y}};
                        8'hfe: result[32*i+:32] = x + y;
                        8'hfa: result[32*i+:32] = x - y;
                        8'hf5: result[32*i+:32] = product[2*i] + product[2*i+1];
                        8'hd2: result[32*i+:32] = x >> count;
                        8'he2: result[32*i+:32] = $signed(x) >>> count;
                        default: result[32*i+:32] = x << count;
                    endcase
                end
            default: valid = 0;
        endcase
    end
endmodule
