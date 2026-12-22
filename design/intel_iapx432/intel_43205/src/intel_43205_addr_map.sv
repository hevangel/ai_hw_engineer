// iAPX 43205 memory address recognition (combinational).
// Sources: 172487-001 p.C-18; US 4,480,307 for the subtraction.
module intel_43205_addr_map (
    input  logic [23:0] bus_addr_i,      // memory bus byte address
    input  logic [7:0]  mem_start_i,     // register 09 bits 7:0
    input  logic [7:0]  mem_end_i,       // register 09 bits 15:8, inclusive
    input  logic        enable_i,        // Memory Enabled and bus state not null
    output logic        hit_o,
    output logic [19:0] word_addr_o      // 4-byte word within the array, from 0
);

    logic [7:0]  region;

    assign hit_o = enable_i && (bus_addr_i[23:16] >= mem_start_i)
                            && (bus_addr_i[23:16] <= mem_end_i);

    // ASSUMPTION: K5. The start address is subtracted, so the array begins at 0.
    assign region = bus_addr_i[23:16] - mem_start_i;

    // ASSUMPTION: K4. The manual's array address bits number 4-byte words.
    // An array holds at most 4 Mbytes, so region bits 7:6 are not used.
    assign word_addr_o = {region[5:0], bus_addr_i[15:2]};

    logic unused_ok;
    assign unused_ok = &{1'b0, region[7:6], bus_addr_i[1:0]};

endmodule
