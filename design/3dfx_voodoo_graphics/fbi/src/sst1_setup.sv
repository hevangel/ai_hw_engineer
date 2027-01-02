// Translate the two SST-1 setup banks into a shared fixed-point form.
module sst1_setup (
    input logic [31:0] word_in,
    input logic floating,
    input logic [4:0] index,
    output logic signed [47:0] converted
);
    logic [47:0] magnitude;
    logic signed [9:0] shift;
    always_comb begin
        shift = $signed({2'b00,word_in[30:23]}) - 10'sd150;
        if (index < 8) shift = shift + 4;
        else if (index[2:0] >= 5) shift = shift + 32;
        else shift = shift + 12;
        magnitude = {24'b0,1'b1,word_in[22:0]};
        if (shift < 0) magnitude = magnitude >> (-shift);
        else magnitude = magnitude << shift;
        // ASSUMPTION: out-of-range setup values wrap at destination width.
        converted = floating ? $signed(word_in[31] ? -magnitude : magnitude)
                             : 48'($signed(word_in));
        if (index >= 8) begin
            case (index[2:0])
                3: converted = 48'($signed(converted[31:0]));
                5,6: if (!floating) converted = converted <<< 14;
                7: if (!floating) converted = converted <<< 2;
                default: converted = 48'($signed(converted[23:0]));
            endcase
        end
    end
endmodule
