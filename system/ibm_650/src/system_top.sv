// IBM 650 — decimal drum and two-word card punch exercise.
module system_top(
    `include "ports.svh"
);
    logic [39:0] mem [0:1999];
    logic [39:0] upper, lower, ir;
    logic [5:0] slot;
    logic punch;
    logic [79:0] card;
    typedef enum logic [1:0] {FETCH, OPERAND, MULTIPLY, PUNCH_SECOND} phase_t;
    phase_t phase;
    assign observed = 96'(mem[address[10:0]]);
    assign display = punch ? 96'({1'b1,card}) : 96'({upper,lower});

    // BCD carry propagation through both ten-digit halves.
    function automatic logic [79:0] add_decimal(input logic [79:0] x, y);
        logic [4:0] sum;
        logic carry;
        carry = 0;
        for (integer j=0; j<20; j=j+1) begin
            sum = {1'b0,x[j*4+:4]} + {1'b0,y[j*4+:4]} + 5'(carry);
            carry = sum >= 10;
            add_decimal[j*4+:4] = carry ? 4'(sum-10) : sum[3:0];
        end
    endfunction
    function automatic logic [15:0] unpack_addr(input logic [15:0] x);
        unpack_addr = x[15:12]*16'd1000+x[11:8]*16'd100+x[7:4]*16'd10+16'(x[3:0]);
    endfunction
    wire [15:0] addr = unpack_addr(ir[31:16]);
    wire [15:0] next_pc = unpack_addr(ir[15:0]);
    wire [39:0] operand = addr==8002 ? lower : mem[addr[10:0]];
    wire [10:0] second_addr = addr[10:0] + 11'd1;
    wire [39:0] second_word = mem[second_addr];
    wire [39:0] instruction = mem[pc[10:0]];
    logic [39:0] multiplier;
    logic [79:0] multiplicand;
    wire [79:0] total = {upper,lower};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            upper <= 0;
            lower <= 0;
            slot <= 0;
            phase <= FETCH;
            ir <= 0;
            punch <= 0;
            card <= 0;
            multiplier <= 0;
            multiplicand <= 0;
        end else if (deposit) begin
            mem[address[10:0]] <= data[39:0];
        end else if (step && !halted && !fault) begin
            slot <= slot==49 ? 0 : slot+1;
            punch <= 0;
            case (phase)
                FETCH: begin
                    if (pc>=2000) fault <= 1;
                    else if (16'(slot)==pc%50) begin
                        case (instruction[39:32])
                            8'h00: pc <= unpack_addr(instruction[15:0]);
                            8'h01: halted <= 1;
                            8'h44: pc <= upper!=0 ? unpack_addr(instruction[31:16])
                                                  : unpack_addr(instruction[15:0]);
                            default: begin
                                ir <= instruction;
                                phase <= OPERAND;
                            end
                        endcase
                    end
                end
                OPERAND: begin
                    if (addr>=2000 && !(addr==8002 && ir[39:32]==8'h60))
                        fault <= 1;
                    else if (addr==8002 || 16'(slot)==addr%50) begin
                        phase <= FETCH;
                        pc <= next_pc;
                        case (ir[39:32])
                            8'h60: {upper,lower} <= {operand,40'b0};
                            8'h65: {upper,lower} <= {40'b0,operand};
                            8'h15: {upper,lower} <= add_decimal(total,{40'b0,operand});
                            8'h10: {upper,lower} <= add_decimal(total,{operand,40'b0});
                            // Ten's complement suffices for the NZU loop comparison.
                            8'h11: {upper,lower} <= add_decimal(total,
                                add_decimal({40'h9999999999-operand,40'b0},80'h10000000000));
                            8'h19: begin
                                multiplier <= upper;
                                multiplicand <= {40'b0,operand};
                                upper <= 0;
                                phase <= MULTIPLY;
                            end
                            8'h20: mem[addr[10:0]] <= lower;
                            8'h21: mem[addr[10:0]] <= upper;
                            8'h71: begin
                                if (addr>=1999) fault <= 1;
                                else begin
                                    card[79:40] <= operand;
                                    phase <= PUNCH_SECOND;
                                end
                            end
                            default: fault <= 1;
                        endcase
                    end
                end
                PUNCH_SECOND: begin
                    // The adjacent drum word arrives one word time later.
                    card[39:0] <= second_word;
                    punch <= 1;
                    phase <= FETCH;
                end
                MULTIPLY: begin
                    // Consume one digit at a time while the drum keeps moving.
                    if (multiplier==0) phase <= FETCH;
                    else if (multiplier[3:0]==0) begin
                        multiplicand <= multiplicand << 4;
                        multiplier <= multiplier >> 4;
                    end else begin
                        {upper,lower} <= add_decimal(total,multiplicand);
                        multiplier <= multiplier-1;
                    end
                end
                default: fault <= 1;
            endcase
        end
    end
endmodule
