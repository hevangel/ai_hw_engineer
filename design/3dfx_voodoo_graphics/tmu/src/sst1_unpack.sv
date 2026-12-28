// Decode packed pixels after selecting the byte/halfword lane.
module sst1_unpack (
    input logic clk, load, table_select,
    input logic [4:0] index,
    input logic [31:0] data,
    input logic [3:0] fmt,
    input logic [15:0] raw,
    output logic [31:0] argb
);
    logic [23:0] palette [0:255];
    logic [31:0] ncc [0:23];
    always_ff @(posedge clk) begin
        if (load) begin
            if (index >= 4 && index < 12 && data[31])
                palette[{data[30:24],index[0]}] <= data[23:0];
            else ncc[index] <= data;
        end
    end
    logic [23:0] yiq, rgb332, pal;
    logic [4:0] bank;
    logic [7:0] luminance;
    logic [26:0] ich, qch;
    assign bank = table_select ? 12 : 0;
    assign luminance = ncc[bank+5'(raw[7:6])][{raw[5:4],3'b0} +: 8];
    assign ich = 27'(ncc[bank+4+5'(raw[3:2])]);
    assign qch = 27'(ncc[bank+8+5'(raw[1:0])]);
    for (genvar i = 0; i < 3; i++) begin : yiq_channel
        logic signed [10:0] sum;
        assign sum = $signed({3'b0,luminance}) +
                     11'($signed(ich[9*i +: 9])) + 11'($signed(qch[9*i +: 9]));
        assign yiq[8*i +: 8] = sum < 0 ? 0 : sum > 255 ? 255 : sum[7:0];
    end
    assign rgb332 = {{2{raw[7:5]}},raw[7:6],{2{raw[4:2]}},raw[4:3],{4{raw[1:0]}}};
    assign pal = palette[raw[7:0]];
    always_comb begin
        case (fmt)
            0,8: argb = {fmt[3] ? raw[15:8] : 8'hff, rgb332};
            1,9: argb = {fmt[3] ? raw[15:8] : 8'hff, yiq};
            2: argb = {4{raw[7:0]}};
            3,13: argb = {fmt[3] ? raw[15:8] : 8'hff,{3{raw[7:0]}}};
            4: argb = {{2{raw[7:4]}},{6{raw[3:0]}}};
            5,14: argb = {fmt[3] ? raw[15:8] : 8'hff,pal};
            6: argb = {pal[23:18],pal[23:22],pal[17:12],pal[17:16],
                       pal[11:6],pal[11:10],pal[5:0],pal[5:4]};
            10: argb = {8'hff,raw[15:11],raw[15:13],raw[10:5],raw[10:9],raw[4:0],raw[4:2]};
            11: argb = {{8{raw[15]}},raw[14:10],raw[14:12],raw[9:5],raw[9:7],raw[4:0],raw[4:2]};
            12: argb = {{2{raw[15:12]}},{2{raw[11:8]}},{2{raw[7:4]}},{2{raw[3:0]}}};
            default: argb = 0;
        endcase
    end
endmodule
