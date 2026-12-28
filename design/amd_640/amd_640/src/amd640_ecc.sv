// 72/64 single-error-correct, double-error-detect code for ECC banks.
// ASSUMPTION A11: the data sheet names SEC-DED but gives no check matrix;
// this is an extended Hamming code chosen for the model, so stored check bits
// are not compatible with real silicon.
`default_nettype none
module amd640_ecc (
    input  wire logic [63:0] enc_data,
    output logic [7:0]       enc_check,
    input  wire logic [63:0] dec_data,
    input  wire logic [7:0]  dec_check,
    output logic [63:0]      corrected,
    output logic             single_err,
    output logic             double_err
);
    // Data bit i sits at the i-th Hamming position that is not a power of two.
    function automatic logic [6:0] pos(input int i);
        int p, n;
        pos = 7'd0;
        n = 0;
        for (p = 3; p < 72; p++)
            if ((p & (p - 1)) != 0) begin
                if (n == i) pos = 7'(p);
                n++;
            end
    endfunction

    logic [6:0] enc_h, dec_h, syn;
    logic       parity;
    logic [63:0] flip;

    always_comb begin
        enc_h = 7'd0;
        dec_h = 7'd0;
        for (int i = 0; i < 64; i++) begin
            if (enc_data[i]) enc_h ^= pos(i);
            if (dec_data[i]) dec_h ^= pos(i);
        end
    end
    assign enc_check = {^{enc_data, enc_h}, enc_h};

    assign syn    = dec_h ^ dec_check[6:0];
    assign parity = ^{dec_data, dec_check};
    always_comb
        for (int i = 0; i < 64; i++) flip[i] = parity && (syn == pos(i));
    assign corrected  = dec_data ^ flip;
    // Odd parity of the 72-bit word: one bit flipped (data or check).
    assign single_err = parity && syn < 7'd72;
    assign double_err = (!parity && syn != 7'd0) || (parity && syn >= 7'd72);
endmodule
`default_nettype wire
