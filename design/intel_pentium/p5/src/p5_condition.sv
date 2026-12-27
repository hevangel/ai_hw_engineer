// Intel 241430-004, Jcc. Adjacent condition codes are complements.
module p5_condition (
    input logic [3:0] code,
    input logic oflag, sf, zf, pf, cf,
    output logic take
);
    logic positive;
    always_comb begin
        case (code[3:1])
            0: positive = oflag;
            1: positive = cf;
            2: positive = zf;
            3: positive = cf || zf;
            4: positive = sf;
            5: positive = pf;
            6: positive = sf != oflag;
            7: positive = zf || (sf != oflag);
        endcase
        take = positive ^ code[0];
    end
endmodule
