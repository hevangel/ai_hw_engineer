// For every data word: a clean word passes, any single flipped bit of the 72 is
// corrected, any two flipped bits are reported and not "corrected".
module amd640_ecc_props;
    (* anyconst *) logic [63:0] data;
    (* anyconst *) logic [6:0]  b1, b2;
    (* anyconst *) logic [1:0]  flips;
    logic [7:0]  check, rx_check;
    logic [63:0] rx_data, corrected;
    logic        sbe, dbe;
    logic [71:0] word, rx;
    assign word = {check, data};
    assign rx = word ^ (flips != 0 ? 72'h1 << b1 : 72'h0)
                     ^ (flips == 2 ? 72'h1 << b2 : 72'h0);
    assign {rx_check, rx_data} = rx;
    amd640_ecc dut (.enc_data(data), .enc_check(check), .dec_data(rx_data),
        .dec_check(rx_check), .corrected, .single_err(sbe), .double_err(dbe));
    always @* begin
        assume (b1 < 72 && b2 < 72 && b1 != b2 && flips <= 2);
        if (flips == 0) assert (corrected == data && !sbe && !dbe);
        if (flips == 1) assert (corrected == data && sbe && !dbe);
        if (flips == 2) assert (dbe && !sbe && corrected == rx_data);
        cover (flips == 1 && b1 >= 64);
        cover (flips == 2);
    end
endmodule
