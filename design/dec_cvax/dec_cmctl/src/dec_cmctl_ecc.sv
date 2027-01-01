// ASSUMPTION: Uses standard systematic Hamming(38,32)+overall-parity (39,32) SEC-DED
// matrix; SIMH models CMCTL CSRs without physical ECC arrays, and exact silicon check-bit
// XOR permutations inside DC357/DC557 are not pinned by the public emulator.
module dec_cmctl_ecc (
    input  logic [31:0] enc_data_in,
    output logic [6:0]  enc_chk_out,

    input  logic [31:0] dec_data_in,
    input  logic [6:0]  dec_chk_in,
    output logic [31:0] dec_data_out,
    output logic [6:0]  dec_syndrome,
    output logic        dec_sbe,
    output logic        dec_dbe
);
    import dec_cmctl_pkg::*;

    // Encoder: compute 6 Hamming check bits + 1 overall even parity bit
    always_comb begin
        logic [5:0] c_ham;
        logic [5:0] pos;
        c_ham = 6'd0;
        for (int b = 0; b < 6; b++) begin
            for (int i = 0; i < 32; i++) begin
                pos = ecc_data_pos(i);
                if (pos[b]) begin
                    c_ham[b] = c_ham[b] ^ enc_data_in[i];
                end
            end
        end
        enc_chk_out[5:0] = c_ham;
        enc_chk_out[6]   = (^enc_data_in) ^ (^c_ham);
    end

    // Decoder: compute syndrome + overall parity error, correct any 1-bit error, flag any 2-bit error
    always_comb begin
        logic [5:0] c_exp;
        logic [5:0] pos;
        logic [5:0] syn_ham;
        logic       par_err;

        c_exp = 6'd0;
        for (int b = 0; b < 6; b++) begin
            for (int i = 0; i < 32; i++) begin
                pos = ecc_data_pos(i);
                if (pos[b]) begin
                    c_exp[b] = c_exp[b] ^ dec_data_in[i];
                end
            end
        end

        syn_ham      = c_exp ^ dec_chk_in[5:0];
        par_err      = (^dec_data_in) ^ (^dec_chk_in);
        dec_syndrome = {par_err, syn_ham};

        dec_sbe      = par_err;
        dec_dbe      = (!par_err) && (syn_ham != 6'd0);
        dec_data_out = dec_data_in;

        if (dec_sbe && (syn_ham != 6'd0)) begin
            for (int i = 0; i < 32; i++) begin
                if (syn_ham == ecc_data_pos(i)) begin
                    dec_data_out[i] = ~dec_data_in[i];
                end
            end
        end
    end

endmodule
