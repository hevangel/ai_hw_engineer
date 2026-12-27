// Testbench model of the VGA planar aperture used by the Windows VGA driver.
module post_vga_planes (
    input logic clk, valid, write_cycle,
    input logic [15:2] address,
    input logic [3:0] be, map_mask,
    input logic [31:0] wdata,
    input logic [3:0] set_reset, enable_set_reset, compare_color, compare_mask,
    input logic [7:0] bit_mask,
    input logic [2:0] rotate,
    input logic [1:0] operation, write_mode, read_map,
    input logic read_mode, chain_four,
    output logic [31:0] rdata
);
    logic [7:0] plane [4][65536];
    logic [7:0] latches [4];

    always_comb begin
        for (int lane = 0; lane < 4; lane++) begin
            logic [15:0] offset;
            logic [7:0] value;
            offset = {address, 2'(lane)};
            if (chain_four)
                value = plane[lane][{2'b0, address}];
            else
                value = plane[read_map][offset];
            if (read_mode && !chain_four) begin
                value = '1;
                for (int p = 0; p < 4; p++)
                    if (compare_mask[p])
                        value &= ~(plane[p][offset] ^ {8{compare_color[p]}});
            end
            rdata[8*lane +: 8] = value;
        end
    end

    always @(posedge clk) begin
        if (valid)
            for (int lane = 0; lane < 4; lane++)
                if (be[lane]) begin
                    logic [15:0] offset;
                    logic [7:0] data, rotated;
                    offset = chain_four ? {2'b0, address} : {address, 2'(lane)};
                    data = wdata[8*lane +: 8];
                    rotated = (data >> rotate) | (data << (8 - int'(rotate)));
                    for (int p = 0; p < 4; p++)
                        if (!write_cycle)
                            latches[p] <= plane[p][offset];
                        else if (map_mask[p] && (!chain_four || lane == p)) begin
                            logic [7:0] source, mask;
                            source = rotated;
                            mask = bit_mask;
                            case (write_mode)
                                0: if (enable_set_reset[p]) source = {8{set_reset[p]}};
                                2: source = {8{data[p]}};
                                3: begin
                                    source = {8{set_reset[p]}};
                                    mask &= rotated;
                                end
                                default: ;
                            endcase
                            case (operation)
                                1: source &= latches[p];
                                2: source |= latches[p];
                                3: source ^= latches[p];
                                default: ;
                            endcase
                            plane[p][offset] <= write_mode == 1 ? latches[p] :
                                               (source & mask) | (latches[p] & ~mask);
                        end
                end
    end
endmodule
