// Whirlwind 1950 order subset. QD strobes the scope with the last QH and AC.
module system_top(
    `include "ports.svh"
);
    logic [15:0] mem [0:2047];
    logic [15:0] acc, horizontal;
    logic plot;
    assign observed = 96'(mem[address[10:0]]);
    assign display = 96'({plot,horizontal,acc});
    wire [15:0] op = mem[pc[10:0]];
    wire [10:0] addr = op[10:0];
    wire [15:0] operand = mem[addr];

    function automatic logic [15:0] add(input logic [15:0] a,b);
        logic [16:0] sum;
        sum = {1'b0,a}+{1'b0,b};
        add = sum[15:0]+16'(sum[16]);
    endfunction

    function automatic logic [14:0] magnitude(input logic [15:0] x);
        magnitude = x[15] ? ~x[14:0] : x[14:0];
    endfunction

    wire [29:0] product = magnitude(acc)*magnitude(operand);
    wire [15:0] fraction = 16'(product >> 15);
    wire [15:0] sum = add(acc,operand);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 32;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            horizontal <= 0;
            plot <= 0;
        end else if (deposit) begin
            mem[address[10:0]] <= data[15:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            plot <= 0;
            case (op[15:11])
                6: begin horizontal <= acc; mem[addr] <= acc; end // QH
                7: begin plot <= 1; mem[addr] <= acc; end // QD
                8: mem[addr] <= acc;
                14: if (acc[15]) pc <= {5'b0,addr};
                15: pc <= {5'b0,addr};
                16: acc <= operand;
                17: acc <= ~operand;
                18: begin
                    if (!acc[15] && !operand[15] && sum[15]) begin
                        halted <= 1;
                        pc <= pc;
                    end else acc <= sum;
                end
                19: acc <= add(acc,~operand);
                22: begin
                    acc <= add(operand,1);
                    mem[addr] <= add(operand,1);
                end
                25: acc <= acc[15]^operand[15] ? ~fraction : fraction;
                default: fault <= 1;
            endcase
        end
    end
endmodule
