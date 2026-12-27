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
    assign display = 96'({passes,sent,mem[2]});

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

    wire bad_patch = patch[40:34] != 0 || source == 0 || source > 22 ||
        receivers == 0 || |(receivers & (20'b1 << (source-1))) ||
        count == 0 || count > 99 || mem[23] == 0 || mem[23] > 99 ||
        (pc == 7 && !last);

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
            else begin
                for (int i=1; i<=20; i++)
                    if (receivers[i-1]) mem[i] <= receive_word(mem[i],sender,subtract);
                if (sent+1 < count) sent <= sent+1;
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
