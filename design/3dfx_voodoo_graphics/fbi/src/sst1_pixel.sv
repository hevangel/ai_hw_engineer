// Combinational fragment path. Operand reads and writeback are sequenced
// by the framebuffer controller. Fast fill bypasses tests and blending.
module sst1_pixel (
    input logic triangle, stipple_pass,
    input logic [1:0] x, y,
    input logic [31:0] iter, texel, c0, c1,
    input logic [15:0] z, w_depth, dst_rgb, dst_aux,
    input logic [25:0] path,
    input logic [20:0] mode,
    input logic [31:0] alpha,
    input logic [5:0] fog,
    input logic [23:0] fog_color, chroma,
    input logic [15:0] za_depth,
    input logic [7:0] za_alpha,
    output logic [5:0] fog_index,
    input logic [15:0] fog_entry,
    output logic [15:0] rgb, aux,
    output logic rgb_we, aux_we,
    output logic z_fail, chroma_fail, alpha_fail
);
    function automatic logic compare(input logic [2:0] mask,
                                     input logic [15:0] a, b);
        compare = a < b ? mask[0] : a == b ? mask[1] : mask[2];
    endfunction
    function automatic [15:0] biased(input logic [15:0] v);
        logic signed [17:0] n;
        begin
            n = $signed({2'b0,v}) + 18'($signed(za_depth));
            biased = !mode[16] ? v : n < 0 ? 0 : n > 65535 ? 16'hffff : n[15:0];
        end
    endfunction
    function automatic [7:0] sat(input logic signed [19:0] v);
        sat = v < 0 ? 0 : v > 255 ? 8'hff : v[7:0];
    endfunction

    logic [15:0] depth, fog_depth;
    logic [31:0] other_argb, local_argb, combined;
    assign depth = biased(mode[3] ? w_depth : z);
    assign fog_depth = biased(w_depth);
    assign fog_index = fog_depth[15:10];
    always_comb begin
        case (path[1:0])
            1: other_argb[23:0] = texel[23:0];
            2: other_argb[23:0] = c1[23:0];
            default: other_argb[23:0] = iter[23:0];
        endcase
        case (path[3:2])
            1: other_argb[31:24] = texel[31:24];
            2: other_argb[31:24] = c1[31:24];
            default: other_argb[31:24] = iter[31:24];
        endcase
        local_argb[23:0] = (path[7] ? texel[31] : path[4]) ? c0[23:0] : iter[23:0];
        case (path[6:5])
            1: local_argb[31:24] = c0[31:24];
            2: local_argb[31:24] = z[15:8];
            default: local_argb[31:24] = iter[31:24];
        endcase
    end
    sst1_combine combine (
        .local_argb, .other_argb, .m4(texel[31:24]), .m5(texel[23:0]),
        .rgb_op(path[16:8]), .alpha_op(path[25:17]), .result(combined)
    );

    logic pass;
    assign z_fail = triangle && stipple_pass && mode[4] &&
                    !compare(mode[7:5], mode[20] ? za_depth : depth, dst_aux);
    assign chroma_fail = triangle && stipple_pass && !z_fail && mode[1] &&
                         other_argb[23:0] == chroma;
    assign alpha_fail = triangle && stipple_pass && !z_fail && !chroma_fail &&
                        ((mode[13] && !other_argb[24]) ||
                         (alpha[0] && !compare(alpha[3:1], {8'b0,combined[31:24]},
                                                            {8'b0,alpha[31:24]})));
    assign pass = !triangle || (stipple_pass && !z_fail && !chroma_fail && !alpha_fail);
    assign rgb_we = pass && mode[9];
    assign aux_we = pass && mode[10];

    logic [7:0] sa, da, out_alpha;
    assign sa = combined[31:24];
    assign da = mode[18] ? dst_aux[7:0] : 8'hff;
    assign out_alpha = alpha[4] ? sat((alpha[19:16] == 4 ? 20'(sa) : 0) +
                                       (alpha[23:20] == 4 ? 20'(da) : 0)) : sa;
    assign aux = mode[18] ? {8'b0,triangle ? out_alpha : za_alpha} :
                            (triangle ? depth : za_depth);

    // Hardware dither equations and matrix order from MAME dither_helper.
    localparam logic [63:0] D4 = 64'h5d7f91b36e4ca280;
    localparam logic [15:0] D2 = 16'h9ba8;
    logic [3:0] dither;
    logic [23:0] dst;
    assign dither = mode[11] ? D2[{y[0],x[0],2'b00} +: 4] :
                               D4[{y,x,2'b00} +: 4];
    assign dst = {dst_rgb[15:11],3'b0,dst_rgb[10:5],2'b0,
                  dst_rgb[4:0],3'b0};

    function automatic [8:0] scale(input logic [3:0] code,
                                   input logic [7:0] opposite, prefog,
                                   input logic source);
        case (code)
            1: scale = 9'd1 + sa;
            2: scale = 9'd1 + opposite;
            3: scale = 9'd1 + da;
            4: scale = 256;
            5: scale = 9'd256 - sa;
            6: scale = 9'd256 - opposite;
            7: scale = 9'd256 - da;
            15: scale = source ? 9'd1 + (9'(sa) < 9'd256-da ? 9'(sa) : 9'd256-da)
                               : 9'd1 + prefog;
            default: scale = 0;
        endcase
    endfunction
    logic [9:0] fog_factor;
    logic [15:0] fog_delta;
    assign fog_delta = fog_entry[7:0] * fog_depth[9:2];
    always_comb begin
        case (fog[4:3])
            1: fog_factor = 10'd1 + 10'(iter[31:24]);
            2: fog_factor = 10'd1 + 10'(z[15:8]);
            default: fog_factor = 10'd1 + 10'(fog_entry[15:8]) + 10'(fog_delta >> 10);
        endcase
    end

    for (genvar i = 0; i < 3; i++) begin : lane
        logic [7:0] raw, fc, src, dest, color;
        logic signed [19:0] base_color, fog_diff;
        logic [15:0] src_part, dst_part;
        logic [9:0] quant;
        assign raw = combined[i*8 +: 8];
        assign fc = fog_color[i*8 +: 8];
        always_comb begin
            base_color = fog[2] ? 0 : $signed({12'b0,raw});
            fog_diff = (fog[1] ? 0 : $signed({12'b0,fc})) - base_color;
            if (!fog[0]) src = raw;
            else if (fog[5]) src = sat(base_color + $signed({12'b0,fc}));
            else src = sat(base_color + ((fog_diff * $signed({1'b0,fog_factor})) >>> 8));
            dest = dst[i*8 +: 8];
            if (mode[19] && mode[8])
                dest = sat(20'(dest) + ((20'd15 - 20'(dither)) >> (i == 1 ? 2 : 1)));
            src_part = src * scale(alpha[11:8],dest,raw,1);
            dst_part = dest * scale(alpha[15:12],src,raw,0);
            color = !triangle ? c1[i*8 +: 8] :
                    !alpha[4] ? src : sat(20'(src_part >> 8) + 20'(dst_part >> 8));
            if (i == 1)
                quant = (10'(color) << 2) - 10'(color[7:4]) + 10'(color[7:6]) + 10'(dither);
            else
                quant = (10'(color) << 1) - 10'(color[7:4]) + 10'(color[7]) + 10'(dither);
        end
        if (i == 1) begin : green
            assign rgb[10:5] = mode[8] ? 6'(quant >> 4) : color[7:2];
        end else begin : rb
            assign rgb[(i == 0 ? 0 : 11) +: 5] = mode[8] ? 5'(quant >> 4) : color[7:3];
        end
    end
    // Addressing, stipple and reserved bits are outside the pixel ALU.
    wire _unused = &{1'b0,mode[17],mode[15:14],mode[12],mode[2],mode[0],
                     alpha[7:5],fog_depth[1:0]};
endmodule
