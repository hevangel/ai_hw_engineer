// Host address to multiplexed memory address, data sheet 21090C table 7-6.
// ASSUMPTION A9: the 64 Mbit SDRAM map is the table's "Rev D" row.
`default_nettype none
module amd640_ma_map (
    input  wire logic        sdram,
    input  wire logic [2:0]  map_type,     // 58h/59h bank pair map field
    // verilator lint_off UNUSEDSIGNAL
    input  wire logic [29:0] a,
    // verilator lint_on UNUSEDSIGNAL
    input  wire logic        precharge_all,
    output logic [13:0]      row,
    output logic [13:0]      col
);
    always_comb begin
        row = 14'h0;
        col = 14'h0;
        if (!sdram) begin
            row[8:0]  = a[20:12];
            col[7:0]  = a[10:3];
            unique case (map_type)
                3'b000: row[12:9] = {a[23], a[22], a[21], a[11]};
                3'b001: begin row[12:9] = a[24:21]; col[8]    = a[11]; end
                3'b010: begin row[12:9] = {a[25:23], a[21]};
                              col[9:8]  = {a[22], a[11]}; end
                3'b011: begin row[12:9] = {a[26:25], a[23], a[21]};
                              col[10:8] = {a[24], a[22], a[11]}; end
                default: begin row[12:9] = {a[27], a[25], a[23], a[21]};
                               col[11:8] = {a[26], a[24], a[22], a[11]}; end
            endcase
        end else if (!map_type[2]) begin           // 16 Mbit SDRAM
            row[11:0] = {a[11], a[22:12]};
            col[11:0] = {a[11], precharge_all, a[24:23], a[10:3]};
        end else begin                             // 64 Mbit SDRAM
            row = {a[25], a[12], a[13], a[22:14], a[24:23]};
            col = {a[25], a[12], a[13], precharge_all, a[26], a[11:3]};
        end
    end
endmodule
`default_nettype wire
