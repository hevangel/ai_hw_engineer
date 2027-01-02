// Decode one of the two possible pixel lanes in a 32-bit PCI transfer.
module sst1_lfb (
    input logic [31:0] data,
    input logic [3:0] be, fmt,
    input logic second, bgr, alpha_last, alpha_plane, swap_bytes, swap_words,
    input logic [7:0] default_a,
    input logic [15:0] default_z,
    output logic pair, legal,
    output logic [31:0] argb,
    output logic [15:0] depth,
    output logic [1:0] rgb_mask, aux_mask
);
    logic [31:0] bytes, word_in;
    logic [3:0] lanes, mask;
    logic [1:0] enable;
    logic [15:0] halfword;
    logic [14:0] rgb555;
    logic [7:0] a, r, g, b;
    logic has_alpha, has_depth;
    assign bytes = swap_bytes ? {data[7:0],data[15:8],data[23:16],data[31:24]} : data;
    assign lanes = swap_bytes ? {be[0],be[1],be[2],be[3]} : be;
    assign word_in = swap_words ? {bytes[15:0],bytes[31:16]} : bytes;
    assign mask = swap_words ? {lanes[1:0],lanes[3:2]} : lanes;
    assign pair = fmt <= 2 || fmt == 15;
    assign legal = pair || fmt == 4 || fmt == 5 || fmt >= 12;
    assign halfword = second ? word_in[31:16] : word_in[15:0];
    assign enable = second ? mask[3:2] : mask[1:0];
    assign rgb555 = alpha_last ? halfword[15:1] : halfword[14:0];
    assign has_alpha = fmt == 2 || fmt == 5 || fmt == 14;
    assign has_depth = fmt >= 12;
    always_comb begin
        a = default_a;
        if (fmt == 4 || fmt == 5) begin
            {r,g,b} = alpha_last ? word_in[31:8] : word_in[23:0];
            if (has_alpha) a = alpha_last ? word_in[7:0] : word_in[31:24];
        end else if (fmt == 0 || fmt == 12) begin
            r = {halfword[15:11],halfword[15:13]};
            g = {halfword[10:5],halfword[10:9]};
            b = {halfword[4:0],halfword[4:2]};
        end else begin
            r = {rgb555[14:10],rgb555[14:12]};
            g = {rgb555[9:5],rgb555[9:7]};
            b = {rgb555[4:0],rgb555[4:2]};
            if (has_alpha) a = {8{alpha_last ? halfword[0] : halfword[15]}};
        end
        argb = bgr ? {a,b,g,r} : {a,r,g,b};
        depth = fmt == 15 ? halfword : has_depth ? word_in[31:16] : default_z;
        rgb_mask = fmt == 15 ? 0 : fmt == 4 || fmt == 5 ? {2{|mask}} : enable;
        if (alpha_plane) aux_mask = has_alpha ? {2{|rgb_mask}} : 0;
        else aux_mask = fmt == 15 ? enable : has_depth ? mask[3:2] : 0;
    end
endmodule
