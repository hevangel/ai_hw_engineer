module dec_cmctl_ecc_props (
    input logic [31:0] data_in,
    input logic [38:0] err_mask
);
    logic [6:0]  enc_chk;
    logic [38:0] cw_clean, cw_corrupt;
    logic [31:0] dec_data;
    logic [6:0]  syn;
    logic        sbe, dbe;

    assign cw_clean   = {enc_chk, data_in};
    assign cw_corrupt = cw_clean ^ err_mask;

    dec_cmctl_ecc u_dut (
        .enc_data_in  (data_in),
        .enc_chk_out  (enc_chk),
        .dec_data_in  (cw_corrupt[31:0]),
        .dec_chk_in   (cw_corrupt[38:32]),
        .dec_data_out (dec_data),
        .dec_syndrome (syn),
        .dec_sbe      (sbe),
        .dec_dbe      (dbe)
    );

    // Popcount over 39-bit error mask
    logic [5:0] flips;
    always_comb begin
        flips = 6'd0;
        for (int i = 0; i < 39; i++) begin
            flips = flips + {5'd0, err_mask[i]};
        end
    end

    always_comb begin
        assume (flips <= 6'd2);

        if (flips == 6'd0) begin
            assert (!sbe && !dbe);
            assert (syn == 7'd0);
            assert (dec_data == data_in);
        end else if (flips == 6'd1) begin
            assert (sbe && !dbe);
            assert (dec_data == data_in);
        end else begin
            assert (dbe && !sbe);
        end

        cover (flips == 6'd0 && !sbe && !dbe);
        cover (flips == 6'd1 && err_mask[31:0] != 32'd0 && sbe && dec_data == data_in);
        cover (flips == 6'd1 && err_mask[38:32] != 7'd0 && sbe && dec_data == data_in);
        cover (flips == 6'd2 && dbe && !sbe);
    end
endmodule
