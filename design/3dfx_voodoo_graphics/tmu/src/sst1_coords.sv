// Normalize W during footprint calculation, then project S and T in turn.
// A shared square unit computes the footprint during the first four cycles.
module sst1_coords (
    input logic clk, rst_n, start, perspective, clamp_w,
    input logic signed [47:0] s, t, w, dsdx, dtdx, dsdy, dtdy,
    output logic done,
    output logic signed [31:0] u, v,
    output logic signed [15:0] lod
);
    function automatic [47:0] magnitude(input logic signed [47:0] n);
        magnitude = n < 0 ? -n : n;
    endfunction
    // log2(1 + i/128), rounded to 8 fractional bits.
    function automatic [7:0] fraction(input logic [6:0] i);
        case (i)
            0: fraction = 0;
            1: fraction = 3;
            2: fraction = 6;
            3: fraction = 9;
            4: fraction = 11;
            5: fraction = 14;
            6: fraction = 17;
            7: fraction = 20;
            8: fraction = 22;
            9: fraction = 25;
            10: fraction = 28;
            11: fraction = 30;
            12: fraction = 33;
            13: fraction = 36;
            14: fraction = 38;
            15: fraction = 41;
            16: fraction = 44;
            17: fraction = 46;
            18: fraction = 49;
            19: fraction = 51;
            20: fraction = 54;
            21: fraction = 56;
            22: fraction = 59;
            23: fraction = 61;
            24: fraction = 63;
            25: fraction = 66;
            26: fraction = 68;
            27: fraction = 71;
            28: fraction = 73;
            29: fraction = 75;
            30: fraction = 78;
            31: fraction = 80;
            32: fraction = 82;
            33: fraction = 85;
            34: fraction = 87;
            35: fraction = 89;
            36: fraction = 92;
            37: fraction = 94;
            38: fraction = 96;
            39: fraction = 98;
            40: fraction = 100;
            41: fraction = 103;
            42: fraction = 105;
            43: fraction = 107;
            44: fraction = 109;
            45: fraction = 111;
            46: fraction = 113;
            47: fraction = 116;
            48: fraction = 118;
            49: fraction = 120;
            50: fraction = 122;
            51: fraction = 124;
            52: fraction = 126;
            53: fraction = 128;
            54: fraction = 130;
            55: fraction = 132;
            56: fraction = 134;
            57: fraction = 136;
            58: fraction = 138;
            59: fraction = 140;
            60: fraction = 142;
            61: fraction = 144;
            62: fraction = 146;
            63: fraction = 148;
            64: fraction = 150;
            65: fraction = 152;
            66: fraction = 154;
            67: fraction = 155;
            68: fraction = 157;
            69: fraction = 159;
            70: fraction = 161;
            71: fraction = 163;
            72: fraction = 165;
            73: fraction = 167;
            74: fraction = 169;
            75: fraction = 170;
            76: fraction = 172;
            77: fraction = 174;
            78: fraction = 176;
            79: fraction = 178;
            80: fraction = 179;
            81: fraction = 181;
            82: fraction = 183;
            83: fraction = 185;
            84: fraction = 186;
            85: fraction = 188;
            86: fraction = 190;
            87: fraction = 192;
            88: fraction = 193;
            89: fraction = 195;
            90: fraction = 197;
            91: fraction = 198;
            92: fraction = 200;
            93: fraction = 202;
            94: fraction = 203;
            95: fraction = 205;
            96: fraction = 207;
            97: fraction = 208;
            98: fraction = 210;
            99: fraction = 212;
            100: fraction = 213;
            101: fraction = 215;
            102: fraction = 216;
            103: fraction = 218;
            104: fraction = 220;
            105: fraction = 221;
            106: fraction = 223;
            107: fraction = 224;
            108: fraction = 226;
            109: fraction = 228;
            110: fraction = 229;
            111: fraction = 231;
            112: fraction = 232;
            113: fraction = 234;
            114: fraction = 235;
            115: fraction = 237;
            116: fraction = 238;
            117: fraction = 240;
            118: fraction = 241;
            119: fraction = 243;
            120: fraction = 244;
            121: fraction = 246;
            122: fraction = 247;
            123: fraction = 249;
            124: fraction = 250;
            125: fraction = 252;
            126: fraction = 253;
            127: fraction = 255;
        endcase
    endfunction
    function automatic signed [15:0] log2_fixed(input logic [51:0] n);
        logic [6:0] exp;
        logic [14:0] frac;
        logic [8:0] lo, hi;
        logic [16:0] mix;
        begin
            exp = 0;
            for (int j = 0; j < 52; j++)
                if (n[j]) exp = 7'(j);
            frac = 15'(({15'b0,n} << 15) >> exp);
            lo = {1'b0,fraction(frac[14:8])};
            hi = &frac[14:8] ? 9'd256 : {1'b0,fraction(frac[14:8]+1'b1)};
            mix = (17'(hi)-17'(lo))*frac[7:0] + 17'd128;
            log2_fixed = $signed({1'b0,exp,8'b0}) + 16'(lo) + 16'(mix >> 8);
        end
    endfunction

    logic [2:0] count;
    logic [67:0] sum_x, sum_y, square;
    logic [51:0] footprint;
    logic signed [33:0] reduced;
    logic signed [47:0] gradient;
    logic signed [15:0] w_log;
    logic running;
    always_comb begin
        case (count[1:0])
            0: gradient = dsdx;
            1: gradient = dtdx;
            2: gradient = dsdy;
            default: gradient = dtdy;
        endcase
        // Square in 28.36, then truncate the larger length squared to 20 fractional bits.
        reduced = 34'(gradient >>> 14);
        square = reduced * reduced;
        footprint = sum_x > sum_y ? sum_x[67:16] : sum_y[67:16];
        w_log = perspective && w > 0 ? log2_fixed({4'b0,w}) - 16'sd8192 : 0;
        lod = footprint == 0 ? -16'sd16384 : ((log2_fixed(footprint) - 16'sd5120) >>> 1) - w_log;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count <= 0;
            running <= 0;
            done <= 0;
        end else if (start) begin
            count <= 0;
            running <= 1;
            done <= 0;
        end else begin
            done <= 0;
            if (running) begin
                case (count)
                    0: sum_x <= square;
                    1: sum_x <= sum_x + square;
                    2: sum_y <= square;
                    3: sum_y <= sum_y + square;
                    default: ;
                endcase
                count <= count + 1'b1;
                if (count == (perspective ? 5 : 3)) begin
                    done <= 1;
                    running <= 0;
                end
            end
        end
    end

    // Each entry is floor(2^22 / (1 + i/512)). These divisions are
    // constants. The two reads include the endpoint of the final interval.
    wire [22:0] reciprocal [0:512];
    for (genvar i=0; i<=512; i++) begin : table_entries
        assign reciprocal[i] = 23'(32'h80000000 / (512+i));
    end

    logic [47:0] mag;
    logic [5:0] leading, exponent;
    logic [16:0] fraction_w;
    logic [8:0] interval;
    logic [7:0] weight;
    logic [22:0] lo, hi, interp, scale;
    logic [30:0] weighted;
    logic [5:0] discard;
    always_comb begin
        mag = magnitude(w);
        leading = 0;
        for (int n=0;n<48;n++)
            if (mag[n]) leading = 6'(n);
        fraction_w = 17'(({mag,17'b0} >> leading));
        weighted = (31'(lo)-31'(hi))*weight + 31'd255;
        interp = lo - 23'(weighted >> 8);
        discard = exponent > 25 ? exponent - 25 : 0;
    end

    logic signed [47:0] component;
    logic signed [71:0] product;
    logic signed [31:0] projected;
    assign component = count == 4 ? s : t;
    assign product = component * $signed({1'b0,scale});
    assign projected = (w == 0 || (w < 0 && clamp_w)) ? 0 :
                       32'((w < 0 ? -product : product) >>> (exponent + 6'd14));
    always_ff @(posedge clk) begin
        if (start) begin
            exponent <= leading;
            interval <= fraction_w[16:8];
            weight <= fraction_w[7:0];
            u <= w < 0 && clamp_w ? 0 : 32'(s >>> 24);
            v <= w < 0 && clamp_w ? 0 : 32'(t >>> 24);
        end else if (running && perspective) begin
            case (count)
                0: begin
                    lo <= reciprocal[{1'b0,interval}];
                    hi <= reciprocal[{1'b0,interval}+10'd1];
                end
                1: scale <= (interp >> discard) << discard;
                4: u <= projected;
                5: v <= projected;
                default: ;
            endcase
        end
    end
endmodule
