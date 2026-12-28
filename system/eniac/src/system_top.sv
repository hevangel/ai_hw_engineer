// ENIAC accumulator bank and restricted master-programmer chain.
module system_top(
    `include "ports.svh"
);
    logic [40:0] mem [0:31];
    logic [6:0] sent, passes;
    wire [40:0] patch = mem[{2'b11,pc[2:0]}];
    wire [19:0] receivers = patch[19:0];
    wire [4:0] source = patch[24:20];
    wire subtract = patch[25];
    wire [6:0] count = patch[32:26];
    wire last = patch[33];
    wire [40:0] sender = mem[source];
    wire [6:0] pass_count = mem[23][6:0];
    assign observed = 96'(mem[address[4:0]]);
    assign display = 96'({passes,sent,patch[34] ? mem[12] : mem[2]});

    function automatic logic valid_digits(input logic [39:0] value);
        valid_digits = 1;
        for (int i=0; i<10; i++)
            if (value[4*i+:4] > 9) valid_digits = 0;
    endfunction

    function automatic logic [40:0] receive_word(
        input logic [40:0] a, b, input logic invert);
        logic [4:0] sum;
        logic carry;
        // S jack sends the complement with a correction in the units column.
        carry = invert;
        for (int j=0; j<10; j++) begin
            sum = {1'b0,a[j*4+:4]} + (invert ? 5'd9 - {1'b0,b[j*4+:4]} :
                  {1'b0,b[j*4+:4]}) + 5'(carry);
            carry = sum >= 10;
            receive_word[j*4+:4] = carry ? 4'(sum-10) : sum[3:0];
        end
        receive_word[40] = a[40] ^ b[40] ^ invert ^ carry;
    endfunction

    // PX-6-311. Each pair consists of two ten-decade accumulators.
    wire multiply = patch[34];
    wire [79:0] left_pair = {mem[11][39:0],mem[12][39:0]};
    wire [79:0] right_pair = {mem[13][39:0],mem[14][39:0]};
    wire [40:0] factor = mem[9], multiplicand = mem[10];

    function automatic logic [79:0] add_pair(input logic [79:0] x, y);
        logic carry;
        logic [4:0] digit;
        carry = 0;
        for (int i=0; i<20; i++) begin
            digit = {1'b0,x[i*4+:4]} + {1'b0,y[i*4+:4]} + 5'(carry);
            carry = digit >= 10;
            add_pair[i*4+:4] = carry ? 4'(digit-10) : digit[3:0];
        end
    endfunction

    wire [3:0] multiplier_digit = factor[39 - 4*(sent < 10 ? sent : 0) -: 4];
    wire [39:0] tens, units;
    for (genvar i=0; i<10; i++) begin : digit_products
        wire [7:0] p = multiplier_digit * multiplicand[i*4+:4];
        assign tens[i*4+:4] = 4'(p / 10);
        assign units[i*4+:4] = 4'(p % 10);
    end
    wire [79:0] next_left = add_pair(sent == 0 ? 0 : left_pair << 4,{36'b0,tens,4'b0});
    wire [79:0] next_right = add_pair(sent == 0 ? 0 : right_pair << 4,{40'b0,units});
    wire [79:0] combined = add_pair(left_pair,right_pair);
    // If X is M, its value is X_digits - 10^10. Correct the upper ten digits.
    wire [40:0] correction = receive_word({1'b0,combined[79:40]},
        factor[40] ? multiplicand : 0,1);
    wire [39:0] corrected = 40'(receive_word(correction,multiplicand[40] ? factor : 0,1));
    wire negative = (factor[40] ^ multiplicand[40]) && factor != 0 && multiplicand != 0;
    wire overflow = factor == 41'h10000000000 && multiplicand == 41'h10000000000;

    wire bad_patch = patch[40:35] != 0 || mem[23] == 0 || mem[23] > 99 ||
        (pc == 7 && !last) || (multiply ? (patch[32:0] != 0 || overflow) :
        (source == 0 || source > 22 ||
        receivers == 0 || |(receivers & (20'b1 << (source-1))) ||
        count == 0 || count > 99));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            sent <= 0;
            passes <= 0;
        end else if (deposit) begin
            if (address[4:0] >= 1 && address[4:0] <= 22 && !valid_digits(data[39:0]))
                fault <= 1;
            else mem[address[4:0]] <= data[40:0];
        end else if (step && !halted && !fault) begin
            if (bad_patch) fault <= 1;
            else if (multiply && sent < 10) begin
                mem[11] <= {1'b0,next_left[79:40]};
                mem[12] <= {1'b0,next_left[39:0]};
                mem[13] <= {1'b0,next_right[79:40]};
                mem[14] <= {1'b0,next_right[39:0]};
                sent <= sent+1;
            end else begin
                if (multiply) begin
                    mem[11] <= {negative,corrected};
                    mem[12] <= {1'b0,combined[39:0]};
                    mem[13] <= 0;
                    mem[14] <= 0;
                end else begin
                    for (int i=1; i<=20; i++)
                        if (receivers[i-1]) mem[i] <= receive_word(mem[i],sender,subtract);
                end
                if (!multiply && sent+1 < count) sent <= sent+1;
                else if (!last) begin
                    sent <= 0;
                    pc <= pc+1;
                end else if (passes+1 < pass_count) begin
                    pc <= 0;
                    sent <= 0;
                    passes <= passes+1;
                end else begin
                    sent <= sent+1;
                    halted <= 1;
                end
            end
        end
    end
endmodule
