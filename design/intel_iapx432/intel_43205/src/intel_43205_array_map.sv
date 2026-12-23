// iAPX 43205 storage array address: partial RAM remapping, then the bit order on
// SLAD (combinational). Source: 172487-001 pp.C-8, C-9.
module intel_43205_array_map (
    input  logic [19:0] word_addr_i,     // word within the array, from 0
    input  logic [1:0]  partial_type_i,  // register 01 bits 13:12
    input  logic [1:0]  ram_type_i,      // register 01 bits 15:14
    output logic [19:0] array_addr_o,    // address sent to the array; covered by ECC
    output logic [19:0] slad_o           // the same address as driven on SLAD
);

    localparam logic [1:0] Ram256K = 2'b00;
    localparam logic [1:0] Ram64K  = 2'b01;
    localparam logic [1:0] Ram16K  = 2'b10;

    // Partial RAMs: XOR with the complement of the type moves the bad quarter
    // to 11, above Memory End.
    always_comb begin
        array_addr_o = word_addr_i;
        unique case (ram_type_i)
            Ram256K: array_addr_o[17:16] = word_addr_i[17:16] ^ ~partial_type_i;
            Ram64K:  array_addr_o[15:14] = word_addr_i[15:14] ^ ~partial_type_i;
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

endmodule
