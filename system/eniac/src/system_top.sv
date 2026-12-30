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
    logic [10:0] hopper [0:6799];
    logic [40:0] constants [0:7];
    logic [6:0] deck_size, cards_read;
    wire replace_input = patch[39], punch_product = patch[40] && !patch[32];
    wire printing = patch[40] && patch[32];
    logic print_strobe, correction_in;
    logic [1:0] output_half;
    logic [40:0] output_word;
    logic [35:0] magnitude;
    logic minus;
    wire reading = patch[37], unloading = patch[38];
    wire [40:0] sender = source >= 23 ? constants[3'(source-23)] : mem[source];
    wire [6:0] pass_count = mem[23][6:0];
    logic [24:0] switches [0:623];
    logic punched, busy;
    logic [3:0] trial;
    logic [6:0] punched_row;
    logic punched_bank;
    logic [1:0] punched_table;
    wire [1:0] table_id = patch[6:5];
    wire lookup = patch[35];
    wire paired = patch[4];
    wire [2:0] offset = paired ? (sent[0] ? 4 : 0) : patch[3:1];
    wire [6:0] argument = 7'(mem[1][7:4])*7'd10 + 7'(mem[1][3:0]);
    wire [6:0] row = argument + 7'(offset);
    // A and B each have 104 rows, addressed from -2 to 101.
    wire [9:0] switch_addr = 10'd208*table_id + 10'(row) + (patch[0] ? 10'd104 : 0);
    wire [24:0] entry = switches[switch_addr];
    wire [9:0] addr = address[9:0];
    assign observed = address < 32 ? 96'(mem[addr[4:0]]) :
                      address < 656 ? 96'(switches[addr-32]) :
                      address == 663 ? 96'(deck_size) :
                      address >= 664 && address < 672 ? 96'(constants[addr[2:0]]) :
                      address >= 672 && address < 7472 ? 96'(hopper[13'(address-672)]) : 0;
    assign display = 96'({print_strobe,output_half,deck_size,cards_read,punched_table,busy,trial,punched, punched_bank, punched_row, passes,sent,
                          output_half != 0 || print_strobe ? output_word :
                          patch[34] && !punched ? mem[12] :
                          patch[36] && patch[5] && !punched ? mem[5] : mem[2]});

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

    // Fixed reader plugboard. Row 11 shares the leading digit column.
    wire [12:0] column = 13'd80*cards_read + 13'(sent);
    wire [10:0] holes = hopper[column];
    wire [9:0] rows = holes[9:0];
    wire [3:0] place = 4'(sent % 10);
    wire [2:0] group_index = 3'(sent / 10);
    wire bad_column = (rows & (rows-1'b1)) != 0 || (holes[10] && place != 0);
    logic [3:0] digit_in;
    always_comb begin
        digit_in = 0;
        for (int i=1; i<10; i++)
            if (rows[i]) digit_in = 4'(i);
    end
    wire [40:0] transmitted = receive_word(0,{1'b0,magnitude,digit_in},minus);

    // PX-12-301, original static connections. Group 1 shows the pass.
    wire [19:0] groups [0:15];
    wire [15:0] group_minus;
    wire [15:0] joins = {1'b0,patch[30:16]};
    wire [15:0] linked_left = {patch[30:16],1'b0};
    wire [6:0] pass_number = passes+1;
    assign groups[0] = {12'b0,4'(pass_number/10),4'(pass_number%10)};
    assign group_minus[0] = 0;
    for (genvar k=1; k<16; k++) begin : printer_inputs
        localparam integer acc = k <= 7 ? 13+(k-1)/2 : 17+(k-8)/2;
        localparam integer shift = (k<7 ? k%2 : 1-k%2)*20;
        assign groups[k] = mem[acc][shift+:20];
        assign group_minus[k] = linked_left[k] ? group_minus[k-1] : mem[acc][40];
    end
    // Work back from the units column. A coupled boundary passes
    // the correction even when its output magnets are switched off.
    wire [3:0] slot = 4'd15 - 4'(sent/5);
    wire [2:0] position_in_group = 3'(sent%5);
    wire [3:0] raw_digit = groups[slot][{position_in_group,2'b00}+:4];
    wire add_one = position_in_group==0 && !joins[slot] ? 1'b1 : correction_in;
    wire [3:0] comp_digit = 4'd9 - raw_digit + 4'(add_one);
    wire [3:0] print_digit = !group_minus[slot] ? raw_digit :
                             comp_digit==10 ? 0 : comp_digit;
    wire sign_punch = group_minus[slot] && !linked_left[slot] && position_in_group==4;
    wire [10:0] magnets = patch[6'(slot)] ? {sign_punch,10'b1 << print_digit} : 0;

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

    // PX-10-301 / PX-10-307. Fractional mode with a leading guard decade.
    wire divide_unit = patch[36];
    wire root_mode = patch[5];
    wire round_off = patch[4];
    wire [3:0] places = patch[3:0];
    logic [34:0] residual;
    logic [29:0] prefix;
    logic [63:0] pairs;
    logic [29:0] divisor;
    logic quotient_minus;
    logic [39:0] accepted;

    function automatic logic [33:0] unpack_decimal(input logic [39:0] digits);
        unpack_decimal = 0;
        for (int i=9; i>=0; i--)
            unpack_decimal = 10*unpack_decimal + 34'(digits[4*i+:4]);
    endfunction

    function automatic logic [39:0] pack_residual(input logic [30:0] value);
        pack_residual = 0;
        for (int i=30; i>=0; i--) begin
            for (int j=0; j<10; j++)
                if (pack_residual[4*j+:4] >= 5)
                    pack_residual[4*j+:4] = pack_residual[4*j+:4]+3;
            pack_residual = {pack_residual[38:0],value[i]};
        end
    endfunction

    wire [33:0] raw_n = unpack_decimal(mem[3][39:0]);
    wire [33:0] raw_d = unpack_decimal(mem[5][39:0]);
    wire [33:0] n_mag = mem[3][40] ? 34'd10000000000-raw_n : raw_n;
    wire [33:0] d_mag = mem[5][40] ? 34'd10000000000-raw_d : raw_d;
    wire bad_inputs = n_mag >= 1000000000 || (root_mode ? mem[3][40] :
                      (d_mag >= 1000000000 || n_mag >= d_mag));
    wire bad_divide = multiply || lookup || patch[32:6] != 0 ||
                      !(places==4 || (places>=7 && places<=10)) ||
                      (!busy && bad_inputs);
    // (10p + t + 1)^2 - (10p + t)^2 = 20p + 2t + 1.
    wire [34:0] cost = root_mode ? 35'd20*prefix + 35'd2*trial + 1 : 35'(divisor);
    wire take_trial = residual >= cost;
    wire [29:0] new_prefix = 30'd10*prefix + 30'(trial);
    wire [6:0] pair_in = 7'd10*pairs[63:60] + 7'(pairs[59:56]);
    wire final_digit = sent+2 == 7'(places);
    // At a half digit the square is p^2 + p + 0.25. Even unconsumed
    // radicand pairs matter when the integer residual equals p.
    wire root_up = residual > 35'(new_prefix) ||
                   (residual == 35'(new_prefix) && pair_in >= 25);
    wire round_up = final_digit && round_off &&
        (root_mode ? root_up : residual*2 >= 35'(divisor));
    wire [5:0] position = 6'd32 - 6'(sent)*6'd4;
    wire [40:0] partial = {1'b0,accepted} | (41'(trial) << position);
    wire [40:0] rounded = receive_word(partial,41'(round_up) << position,0);
    wire [40:0] answer = root_mode ? receive_word(rounded,rounded,0) :
                         quotient_minus ? receive_word(0,rounded,1) : rounded;

    wire bad_lookup = multiply || table_id == 3 || patch[25:7] != 0 || count == 0 || count > 99 ||
        patch[3:1] > 4 || (paired && (count[0] || patch[3:1] != 0));
    wire bad_reader = (reading && unloading) || patch[36:34] != 0 || patch[32:0] != 0 ||
        (reading ? (cards_read >= deck_size || bad_column) : cards_read == 0);
    wire bad_print = patch[39:34] != 0 || patch[31];
    wire bad_output = patch[39:34] != 0 || patch[32:0] != 0 || mem[12][40];
    wire bad_replace = replace_input && (patch[38:34] != 0 || subtract || count != 1);
    wire bad_patch = bad_replace || (busy && !divide_unit) || mem[23] == 0 || mem[23] > 99 ||
        (pc == 7 && !last) || (printing ? bad_print : punch_product ? bad_output : reading || unloading ? bad_reader : divide_unit ? bad_divide : lookup ? bad_lookup : multiply ? (patch[32:0] != 0 || overflow) :
        (source == 0 || source == 31 || (source >= 23 && cards_read == 0) ||
        receivers == 0 || |(receivers & (20'b1 << (source-1))) ||
        count == 0 || count > 99));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            output_half <= 0;
            print_strobe <= 0;
            correction_in <= 0;
            output_word <= 0;
            cards_read <= 0;
            deck_size <= 0;
            magnitude <= 0;
            minus <= 0;
            for (int i=0; i<8; i++) constants[i] <= 0;
            pc <= 0;
            halted <= 0;
            fault <= 0;
            sent <= 0;
            passes <= 0;
            busy <= 0;
            trial <= 0;
            prefix <= 0;
            accepted <= 0;
            residual <= 0;
            pairs <= 0;
            divisor <= 0;
            quotient_minus <= 0;
            punched <= 0;
            punched_row <= 0;
            punched_bank <= 0;
            punched_table <= 0;
        end else if (deposit) begin
            if (address >= 672 && address < 7472 && data <= 2047)
                hopper[13'(address-672)] <= data[10:0];
            else if (address == 663 && data <= 85) deck_size <= data[6:0];
            else if (address >= 656) fault <= 1;
            else if (addr >= 32) begin
                if (data[40:25] != 0 || !valid_digits({16'b0,data[23:0]}))
                    fault <= 1;
                else switches[addr-32] <= data[24:0];
            end else if (address[4:0] >= 1 && address[4:0] <= 22 && !valid_digits(data[39:0]))
                fault <= 1;
            else mem[address[4:0]] <= data[40:0];
        end else if (step && !halted && !fault) begin
            punched <= 0;
            output_half <= 0;
            print_strobe <= 0;
            if (bad_patch) fault <= 1;
            else if (divide_unit && !busy) begin
                busy <= 1;
                trial <= 0;
                prefix <= 0;
                accepted <= 0;
                quotient_minus <= mem[3][40] ^ mem[5][40];
                divisor <= d_mag[29:0];
                pairs <= {mem[3][27:0],36'b0};
                if (root_mode) begin
                    residual <= 35'd10*mem[3][35:32]+35'(mem[3][31:28]);
                    mem[5] <= 0;
                end else begin
                    residual <= 35'd10*n_mag;
                    mem[2] <= 0;
                end
            end else if (divide_unit && take_trial) begin
                residual <= residual-cost;
                trial <= trial+1;
            end else if (divide_unit && !final_digit) begin
                if (root_mode) mem[5] <= answer;
                else mem[2] <= answer;
                accepted <= partial[39:0];
                prefix <= new_prefix;
                residual <= root_mode ? residual*100 + 35'(pair_in) : residual*10;
                pairs <= pairs << 8;
                trial <= 0;
                sent <= sent+1;
            end
            else if (multiply && sent < 10) begin
                mem[11] <= {1'b0,next_left[79:40]};
                mem[12] <= {1'b0,next_left[39:0]};
                mem[13] <= {1'b0,next_right[79:40]};
                mem[14] <= {1'b0,next_right[39:0]};
                sent <= sent+1;
            end else begin
                if (printing) begin
                    print_strobe <= 1;
                    output_word <= {23'b0,7'd79-sent,magnets};
                    correction_in <= comp_digit==10;
                end else if (punch_product) begin
                    output_half <= sent == 0 ? 1 : 2;
                    output_word <= sent == 0 ? mem[11] : mem[12];
                end else if (reading) begin
                    if (place == 0) minus <= holes[10];
                    magnitude <= {magnitude[31:0],digit_in};
                    if (place == 9) constants[group_index] <= transmitted;
                    if (sent == 79) cards_read <= cards_read+1;
                end else if (unloading) begin
                    mem[5'(sent)+1] <= constants[sent[2:0]];
                end else if (divide_unit) begin
                    busy <= 0;
                    trial <= 0;
                    mem[3] <= {1'b0,pack_residual(residual[30:0])};
                    if (root_mode) mem[5] <= answer;
                    else mem[2] <= answer;
                end else if (lookup) begin
                    punched <= 1;
                    punched_row <= row;
                    punched_bank <= patch[0];
                    punched_table <= table_id;
                    mem[2] <= receive_word(0,{17'b0,entry[23:0]},entry[24]);
                    if (!paired || sent[0]) mem[1] <= receive_word(mem[1],41'd1,0);
                end else if (multiply) begin
                    mem[11] <= {negative,corrected};
                    mem[12] <= {1'b0,combined[39:0]};
                    mem[13] <= 0;
                    mem[14] <= 0;
                end else begin
                    for (int i=1; i<=20; i++)
                        if (receivers[i-1]) mem[i] <= replace_input ? sender : receive_word(mem[i],sender,subtract);
                end
                if (printing || reading ? sent < 79 : punch_product ? sent == 0 : unloading ? sent < 7 : (!multiply && !divide_unit && sent+1 < count)) sent <= sent+1;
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
