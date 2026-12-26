// One owned framebuffer port. Hold the rasterizer and TMU on the same
// sample until the last enabled plane has been written.
module sst1_memory (
    input logic clk, rst_n,
    input logic [19:0] front, back, auxiliary,
    input logic triple,
    input logic [9:0] stride, y_origin,
    input logic [16:0] lfb_mode,
    input logic lfb_read,
    input logic [19:0] offset,
    output logic [31:0] read_data,
    output logic read_done,
    input logic pixel_valid, texture_ready, back_buffer,
    input logic [9:0] x, y,
    input logic [15:0] rgb, aux,
    input logic rgb_we, aux_we,
    input logic [1:0] color_mask, depth_mask,
    output logic [15:0] dst_rgb, dst_aux,
    output logic pixel_ready,
    output logic valid,
    output logic [18:0] addr,
    output logic [3:0] we,
    output logic [31:0] wdata,
    input logic ready,
    input logic [31:0] rdata
);
    typedef enum logic [2:0] {IDLE, READ_AUX, SHADE, COLOR, DEPTH} state_t;
    state_t state;
    logic [19:0] index, color_index, depth_index, read_index, read_base;
    logic [9:0] read_y;
    logic [31:0] swapped;
    assign index = 20'(y) * stride + 20'(x);
    assign color_index = (back_buffer ? back : front) + index;
    assign depth_index = auxiliary + index;
    assign read_y = lfb_mode[13] ? y_origin - offset[18:9] : offset[18:9];
    always_comb begin
        case (lfb_mode[7:6])
            0: read_base = front;
            1: read_base = back;
            default: read_base = auxiliary;
        endcase
    end
    assign read_index = read_base + 20'(read_y) * stride + {10'b0,offset[8:0],1'b0};
    assign swapped = lfb_mode[15] ? {rdata[15:0],rdata[31:16]} : rdata;
    assign read_data = lfb_mode[16] ? {swapped[7:0],swapped[15:8],swapped[23:16],swapped[31:24]} : swapped;
    assign read_done = rst_n && lfb_read && state == IDLE && ready;
    always_comb begin
        addr = color_index[19:1];
        valid = 0;
        we = 0;
        wdata = {2{rgb}};
        pixel_ready = 0;
        case (state)
            IDLE: begin
                if (lfb_read) addr = read_index[19:1];
                valid = rst_n && (pixel_valid || lfb_read);
            end
            READ_AUX: begin
                valid = rst_n;
                addr = depth_index[19:1];
            end
            SHADE: pixel_ready = texture_ready && !rgb_we && (!aux_we || triple);
            COLOR: begin
                valid = rst_n;
                we = color_index[0] ? {color_mask,2'b0} : {2'b0,color_mask};
                pixel_ready = ready && (!aux_we || triple);
            end
            DEPTH: begin
                valid = rst_n;
                addr = depth_index[19:1];
                we = depth_index[0] ? {depth_mask,2'b0} : {2'b0,depth_mask};
                wdata = {2{aux}};
                pixel_ready = ready;
            end
            default: ;
        endcase
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            dst_rgb <= 0;
            dst_aux <= 0;
        end else begin
            case (state)
                IDLE: if (pixel_valid && !lfb_read && ready) begin
                    dst_rgb <= color_index[0] ? rdata[31:16] : rdata[15:0];
                    dst_aux <= 0;
                    state <= triple ? SHADE : READ_AUX;
                end
                READ_AUX: if (ready) begin
                    dst_aux <= depth_index[0] ? rdata[31:16] : rdata[15:0];
                    state <= SHADE;
                end
                SHADE: if (texture_ready)
                    state <= rgb_we ? COLOR : (aux_we && !triple) ? DEPTH : IDLE;
                COLOR: if (ready) state <= aux_we && !triple ? DEPTH : IDLE;
                DEPTH: if (ready) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
    // Plane bases and row strides are even. The LFB read aperture mirrors.
    wire _unused = &{1'b0,read_index[0],offset[19],lfb_mode[14],lfb_mode[12:8],lfb_mode[5:0]};
endmodule
