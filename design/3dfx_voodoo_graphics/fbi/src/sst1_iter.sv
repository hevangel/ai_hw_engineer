// Nine planes including independent FBI and TMU W. One shared origin calculation per setup cycle.
module sst1_iter (
    input logic clk, rst_n, load, start, advance, row_end, adjust,
    input logic [4:0] index,
    input logic [1:0] targets,
    input logic signed [47:0] data,
    input logic [9:0] xmin, ymin,
    input logic signed [15:0] ax, ay,
    output logic preparing,
    output logic [31:0] rgba,
    output logic [15:0] z, w_depth,
    output logic signed [47:0] s, t, w,
    output logic signed [47:0] dsdx, dtdx, dsdy, dtdy
);
    // RGBA and Z have 12 fractional bits. STW have 32.
    logic signed [47:0] base [0:8], dx [0:8], dy [0:8];
    logic signed [47:0] origin [0:8], value [0:8];
    logic [3:0] plane;
    logic signed [47:0] fbi_w;
    assign fbi_w = value[8];
    logic signed [16:0] ox, oy;
    logic signed [64:0] delta;
    logic signed [47:0] first;
    always_comb begin
        ox = $signed({2'b00,xmin,adjust ? 4'd8 : ax[3:0]}) - ax;
        oy = $signed({2'b00,ymin,adjust ? 4'd8 : ay[3:0]}) - ay;
        delta = ox * dx[plane] + oy * dy[plane];
        first = base[plane] + 48'(delta >>> 4);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            preparing <= 0;
            plane <= 0;
        end else if (start) begin
            preparing <= 1;
            plane <= 0;
        end else if (preparing) begin
            plane <= plane == 8 ? 0 : plane + 1'b1;
            if (plane == 8) preparing <= 0;
        end
    end

    for (genvar i = 0; i < 9; i++) begin : planes
        localparam logic [2:0] SLOT = i == 8 ? 3'd7 : 3'(i);
        logic selected;
        assign selected = targets == 0 || ((i >= 5 && i <= 7) ? targets[1] : targets[0]);
        always_ff @(posedge clk) begin
            if (!rst_n) begin
                base[i] <= 0;
                dx[i] <= 0;
                dy[i] <= 0;
            end else if (load && selected) begin
                if (index == {2'd1,SLOT})  base[i] <= data;
                if (index == {2'd2,SLOT}) dx[i] <= data;
                if (index == {2'd3,SLOT}) dy[i] <= data;
            end
            if (preparing && plane == i) begin
                origin[i] <= first;
                value[i] <= first;
            end else if (advance) begin
                if (row_end) begin
                    origin[i] <= origin[i] + dy[i];
                    value[i] <= origin[i] + dy[i];
                end else
                    value[i] <= value[i] + dx[i];
            end
        end
    end

    // SST-1 pseudo-clamp catches just the two adjacent overflow values.
    function automatic [7:0] channel(input logic [11:0] v);
        channel = v == 'hfff ? 0 : v == 'h100 ? 8'hff : v[7:0];
    endfunction
    assign rgba = {channel(value[4][23:12]),channel(value[0][23:12]),
                   channel(value[1][23:12]),channel(value[2][23:12])};
    assign z = value[3][31:12] == 'hfffff ? 0 :
               value[3][31:12] == 'h10000 ? 16'hffff : value[3][27:12];
    assign s = value[5];
    assign t = value[6];
    assign w = value[7];
    assign dsdx = dx[5];
    assign dtdx = dx[6];
    assign dsdy = dy[5];
    assign dtdy = dy[6];

    // A normalized reciprocal W encodes a four-bit exponent and inverted
    // twelve-bit mantissa. Negative W and W >= 1 select the near limit.
    always_comb begin
        w_depth = 16'hffff;
        for (int n = 0; n < 16; n++)
            if (fbi_w[16+n])
                w_depth = {4'(15-n), ~fbi_w[4+n +: 12]} + 1'b1;
        if (|fbi_w[47:32]) w_depth = 0;
    end
endmodule
