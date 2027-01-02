// Single TMU with a blocking texture-memory port. Accept one request in
// IDLE and keep the FBI attributes stable until result_valid is consumed.
module sst1_tmu (
    input logic clk, rst_n,
    input logic reg_write,
    input logic [9:0] reg_addr,
    input logic [31:0] data,
    input logic upload,
    input logic [20:0] upload_addr,
    output logic upload_ready,
    input logic request, consume,
    input logic [1:0] x, y,
    input logic signed [47:0] s, t, w, dsdx, dtdx, dsdy, dtdy,
    output logic result_valid,
    output logic [31:0] texel,
    output logic mem_valid, mem_write,
    output logic [20:0] mem_addr,
    output logic [31:0] mem_wdata,
    input logic mem_ready,
    input logic [15:0] mem_rdata
);
    typedef enum logic [1:0] {IDLE, PROJECT, FETCH, OUTPUT_TEXEL} state_t;
    state_t state;
    logic [31:0] mode;
    logic [26:0] lod_reg;
    logic [16:0] detail;
    logic [17:0] bases [0:3];
    logic wr;
    assign wr = reg_write && state == IDLE && rst_n;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mode <= 0; lod_reg <= 0; detail <= 0;
            for (int i=0; i<4; i++) bases[i] <= 0;
        end else if (wr) begin
            case (reg_addr)
                'h300: mode <= data;
                'h304: lod_reg <= data[26:0];
                'h308: detail <= data[16:0];
                'h30c: bases[0] <= data[17:0];
                'h310: bases[1] <= data[17:0];
                'h314: bases[2] <= data[17:0];
                'h318: bases[3] <= data[17:0];
                default: ;
            endcase
        end
    end

    logic launch, projected;
    logic signed [31:0] u, v;
    logic signed [15:0] footprint;
    assign launch = state == IDLE && request && !upload && !reg_write && rst_n;
    sst1_coords project (
        .clk, .rst_n, .start(launch), .perspective(mode[0]), .clamp_w(mode[3]),
        .s, .t, .w, .dsdx, .dtdx, .dsdy, .dtdy, .done(projected),
        .u, .v, .lod(footprint)
    );

    localparam logic [63:0] D4 = 64'h5d7f91b36e4ca280;
    logic signed [15:0] biased, minimum, maximum, selected, detail_delta;
    logic [7:0] lod_frac, detail_factor;
    logic [3:0] level;
    logic [1:0] bank;
    logic filter;
    always_comb begin
        minimum = $signed({4'b0,lod_reg[5:0],6'b0});
        maximum = $signed({4'b0,lod_reg[11:6],6'b0});
        if (maximum > 2048) maximum = 2048;
        biased = footprint + (16'($signed(lod_reg[17:12])) <<< 6);
        if (mode[4]) biased = biased + $signed({8'b0,D4[{y,x,2'b0} +: 4],4'b0});
        selected = biased < minimum ? minimum : biased;
        if (selected > maximum) selected = maximum;
        filter = selected == minimum ? mode[2] : mode[1];
        lod_frac = lod_reg[23] ? 0 : selected[7:0];
        detail_delta = (16'($signed(detail[13:8])) <<< 8) - selected;
        detail_factor = detail_delta <= 0 ? 0 : 8'((detail_delta <<< detail[16:14]) >>> 8);
        if (detail_factor > detail[7:0]) detail_factor = detail[7:0];
        level = selected[11:8];
        if (lod_reg[19] && level[0] != lod_reg[18])
            level = level == 8 ? 7 : level + 1'b1;
        if (mem_write) level = upload_addr[20:17];
        bank = !lod_reg[24] ? 0 : level > 2 ? 3 : level[1:0];
    end

    logic [1:0] tap;
    logic [7:0] us, vt, xmask, ymask;
    logic signed [31:0] sample_u, sample_v;
    logic [4:0] fu, fv, wu, wv;
    logic [9:0] weight;
    function automatic [7:0] index_coord(input logic signed [31:0] c,
                     input logic next_tap, clamp, input logic [7:0] mask);
        logic signed [31:0] n;
        begin
            n = (c >>> 8) + (next_tap ? 1 : 0);
            index_coord = clamp && n < 0 ? 0 :
                          clamp && n > $signed({24'b0,mask}) ? mask : n[7:0] & mask;
        end
    endfunction
    assign sample_u = (u >>> level) - (filter ? 128 : 0);
    assign sample_v = (v >>> level) - (filter ? 128 : 0);
    assign fu = !filter ? 0 : {1'b0,sample_u[7:4]};
    assign fv = !filter ? 0 : {1'b0,sample_v[7:4]};
    assign wu = tap[0] ? fu : 5'd16-fu;
    assign wv = tap[1] ? fv : 5'd16-fv;
    assign weight = wu * wv;
    assign us = mem_write ? (mode[31] && !mode[11] ? {upload_addr[7:2],2'b00} :
                             {upload_addr[8:2],1'b0}) :
                index_coord(sample_u,tap[0],mode[6],xmask);
    assign vt = mem_write ? upload_addr[16:9] : index_coord(sample_v,tap[1],mode[7],ymask);

    sst1_mip mip (
        .level, .u(us), .v(vt), .wide(lod_reg[20]), .split(lod_reg[19]),
        .odd(lod_reg[18]), .two_bytes(mode[11]), .aspect(lod_reg[22:21]),
        .base(bases[bank]), .address(mem_addr), .xmask, .ymask
    );
    logic [31:0] swizzled, unpacked_color;
    assign swizzled = lod_reg[25] ? {data[7:0],data[15:8],data[23:16],data[31:24]} : data;
    assign mem_wdata = lod_reg[26] ? {swizzled[15:0],swizzled[31:16]} : swizzled;
    assign mem_write = rst_n && state == IDLE && upload && upload_addr[20:17] <= 8;
    assign mem_valid = rst_n && (state == FETCH || mem_write);
    assign upload_ready = rst_n && state == IDLE && (mem_ready || upload_addr[20:17] > 8);
    sst1_unpack unpacker (
        .clk, .load(wr && reg_addr >= 'h324 && reg_addr <= 'h380),
        .index(5'((reg_addr-10'h324) >> 2)), .data, .table_select(mode[5]),
        .fmt(mode[11:8]), .raw(mem_rdata), .argb(unpacked_color)
    );
    logic [31:0] filtered;
    for (genvar i=0; i<4; i++) begin : lanes
        logic [15:0] accum;
        always_ff @(posedge clk) begin
            if (state == FETCH && mem_ready)
                accum <= (tap == 0 ? 16'd0 : accum) + weight * unpacked_color[8*i +: 8];
        end
        assign filtered[8*i +: 8] = accum[15:8];
    end
    sst1_combine combine (
        .local_argb(filtered), .other_argb(32'b0), .m4(detail_factor), .m5({3{lod_frac}}),
        .rgb_op(mode[20:12]), .alpha_op(mode[29:21]), .result(texel)
    );
    assign result_valid = rst_n && state == OUTPUT_TEXEL;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            tap <= 0;
        end else begin
            case (state)
                IDLE: if (launch) state <= PROJECT;
                PROJECT: if (projected) begin state <= FETCH; tap <= 0; end
                FETCH: if (mem_ready) begin
                    if (!filter || tap == 3) state <= OUTPUT_TEXEL;
                    else tap <= tap + 1'b1;
                end
                OUTPUT_TEXEL: if (consume) state <= IDLE;
            endcase
        end
    end
    // Single TMU uses programmed split and fraction factors for multipass.
    wire _unused = &{1'b0,mode[30],upload_addr[1:0]};
endmodule
