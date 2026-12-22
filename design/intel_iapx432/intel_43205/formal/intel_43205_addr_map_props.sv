// Properties of the 43205 address block for all inputs (combinational).
// Different words of one array must never share a storage location.
module intel_43205_addr_map_props (
    input logic        clk,
    input logic [23:0] bus_a, bus_b,
    input logic [7:0]  mem_start, mem_end,
    input logic [1:0]  partial_type, ram_type
);

    logic        hit_a, hit_b;
    logic [19:0] arr_a, arr_b, slad_a, slad_b;
    intel_43205_addr_map map_a (
        .bus_addr_i(bus_a), .mem_start_i(mem_start), .mem_end_i(mem_end), .enable_i(1'b1),
        .partial_type_i(partial_type), .ram_type_i(ram_type),
        .hit_o(hit_a), .array_addr_o(arr_a), .slad_o(slad_a));
    intel_43205_addr_map map_b (
        .bus_addr_i(bus_b), .mem_start_i(mem_start), .mem_end_i(mem_end), .enable_i(1'b1),
        .partial_type_i(partial_type), .ram_type_i(ram_type),
        .hit_o(hit_b), .array_addr_o(arr_b), .slad_o(slad_b));

    logic [7:0] span;                  // arrays hold at most 4 Mbytes
    assign span = mem_end - mem_start;

    // Checked on a clock edge because abc rejects models without registers.
    always @(posedge clk) begin
        if (span < 8'd64 && hit_a && hit_b && bus_a[23:2] != bus_b[23:2]) begin
            assert (arr_a != arr_b);
            assert (slad_a != slad_b);
        end
        cover (hit_a && hit_b && bus_a[23:2] != bus_b[23:2] && span < 8'd64
               && ram_type == 2'b01 && partial_type == 2'b10);
    end

endmodule
