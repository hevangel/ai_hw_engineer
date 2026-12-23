// iAPX 43205 storage array error correction (combinational).
//
// Seven check bits cover the 32 data bits and the 20-bit storage array address
// (172487-001 p.5-10). The code comes from the syndromes in Table 7-3, p.7-16:
// row i below (row 6 first) holds the data and address bits whose syndrome has bit i set.
module intel_43205_ecc #(
    // ASSUMPTION: K3. The manual does not give the polarity of the stored check
    // bits. A 1 here stores that check bit inverted.
    parameter logic [6:0] CheckInvert = 7'h00
) (
    // Write side
    input  logic [31:0] wr_data_i,
    input  logic [19:0] wr_addr_i,
    input  logic        force_bad_i,   // Force Bad ECC: complement every check bit
    output logic [6:0]  wr_check_o,
    // Read side
    input  logic [31:0] rd_data_i,
    input  logic [6:0]  rd_check_i,
    input  logic [19:0] rd_addr_i,
    input  logic        correct_en_i,  // 0: Diagnostic bit 8, disable ECC correction
    output logic [31:0] rd_data_o,
    output logic [6:0]  syndrome_o,
    output logic        correctable_o,
    output logic        uncorrectable_o
);

    // ASSUMPTION: K13. Address bits A19..A0 are the storage array address after
    // partial-RAM remapping and before the RAM-type reordering on SLAD.
    localparam logic [7*32-1:0] DataRow = {
        32'h01BBCD23, 32'h0F1E3C78, 32'hDC993366, 32'hBA55AA55,
        32'hF1F0F0F0, 32'hCCCDCDCC, 32'hAAABAAAB
    };
    localparam logic [7*20-1:0] AddrRow = {
        20'h737DD, 20'hEC387, 20'hD3366, 20'hBAE55, 20'h0F1F1, 20'h0CDCC, 20'h0AAAB
    };

    logic [31:0] flip;
    logic        check_bit_error;

    always_comb begin
        for (int i = 0; i < 7; i++) begin
            wr_check_o[i] = ^(wr_data_i & DataRow[i*32 +: 32]) ^ ^(wr_addr_i & AddrRow[i*20 +: 20])
                          ^ CheckInvert[i] ^ force_bad_i;
        end
    end

    // Separate from the write side, so that corrected data can feed it.
    always_comb begin
        for (int i = 0; i < 7; i++) begin
            syndrome_o[i] = ^(rd_data_i & DataRow[i*32 +: 32]) ^ ^(rd_addr_i & AddrRow[i*20 +: 20])
                          ^ CheckInvert[i] ^ rd_check_i[i];
        end
    end

    // A single wrong bit gives that bit's column of the check matrix.
    always_comb begin
        for (int b = 0; b < 32; b++) begin
            flip[b] = syndrome_o == {DataRow[6*32+b], DataRow[5*32+b], DataRow[4*32+b], DataRow[3*32+b],
                                     DataRow[2*32+b], DataRow[1*32+b], DataRow[0*32+b]};
        end
        check_bit_error = (syndrome_o != 7'h00) && ((syndrome_o & (syndrome_o - 7'h01)) == 7'h00);
    end

    // A wrong address bit, forced bad ECC (7F) and multiple errors are all
    // uncorrectable (pp.5-10, 9-4).
    assign correctable_o   = (|flip) || check_bit_error;
    assign uncorrectable_o = (syndrome_o != 7'h00) && !correctable_o;
    assign rd_data_o       = correct_en_i ? rd_data_i ^ flip : rd_data_i;

endmodule
