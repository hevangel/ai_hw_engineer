// iAPX 43205 memory address recognition and storage array mapping
// (combinational). Sources: 172487-001 pp.C-8, C-9, C-18.
module intel_43205_addr_map (
    input  logic [23:0] bus_addr_i,      // memory bus byte address
    input  logic [7:0]  mem_start_i,     // register 09 bits 7:0
    input  logic [7:0]  mem_end_i,       // register 09 bits 15:8, inclusive
    input  logic        enable_i,        // Memory Enabled and bus state not null
    input  logic [1:0]  partial_type_i,  // register 01 bits 13:12
    input  logic [1:0]  ram_type_i,      // register 01 bits 15:14
    output logic        hit_o,
    output logic [19:0] array_addr_o,    // storage array word address
    output logic [19:0] slad_o           // the same address as driven on SLAD
);

    localparam logic [1:0] Ram256K = 2'b00;
    localparam logic [1:0] Ram64K  = 2'b01;
    localparam logic [1:0] Ram16K  = 2'b10;

    logic [7:0]  region;
    logic [19:0] word_addr;

    assign hit_o = enable_i && (bus_addr_i[23:16] >= mem_start_i)
                            && (bus_addr_i[23:16] <= mem_end_i);

    // ASSUMPTION: K5. The start address is subtracted, so the array begins at 0.
    assign region = bus_addr_i[23:16] - mem_start_i;

    // ASSUMPTION: K4. The manual's array address bits number 4-byte words.
    // An array holds at most 4 Mbytes, so region bits 7:6 are not used.
    assign word_addr = {region[5:0], bus_addr_i[15:2]};

    // Partial RAMs: XOR with the complement of the type moves the bad quarter
    // to 11, above Memory End.
    always_comb begin
        array_addr_o = word_addr;
        unique case (ram_type_i)
            Ram256K: array_addr_o[17:16] = word_addr[17:16] ^ ~partial_type_i;
            Ram64K:  array_addr_o[15:14] = word_addr[15:14] ^ ~partial_type_i;
            // ASSUMPTION: K14. No remapping is described for 16K RAMs, and RAM
            // type 11 is undefined.
            default: ;
        endcase
    end

    always_comb begin
        unique case (ram_type_i)
            Ram64K:  slad_o = {array_addr_o[17:16], array_addr_o[19], array_addr_o[15:8],
                               array_addr_o[18], array_addr_o[7:0]};
            Ram16K:  slad_o = {array_addr_o[15:14], array_addr_o[19], array_addr_o[17],
                               array_addr_o[13:7], array_addr_o[18], array_addr_o[16],
                               array_addr_o[6:0]};
            default: slad_o = array_addr_o;
        endcase
    end

    logic unused_ok;
    assign unused_ok = &{1'b0, region[7:6], bus_addr_i[1:0]};

endmodule
