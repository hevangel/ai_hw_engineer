// CDC 1604 — A register. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [47:0] mem [0:32767];
    assign observed = 96'(mem[address[14:0]]);
    assign display = 96'({index_reg[1],acc});
    logic [47:0] acc;
    logic [23:0] lower;
    logic [14:0] index_reg [0:7];
    wire [47:0] pair_word=mem[pc[15:1]];
    wire [23:0] op=pc[0]?lower:pair_word[47:24];
    wire [2:0] b=op[17:15];
    wire [14:0] addr=op[14:0]+index_reg[b];
    wire [47:0] operand=mem[addr];
    wire [48:0] sum={1'b0,acc}+{1'b0,(op[18]?~operand:operand)};
    wire [47:0] result=sum[47:0]+48'(sum[48]);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            lower <= 0;
            for (integer i=0;i<8;i=i+1) index_reg[i] <= 0;
        end else if (deposit) begin
            mem[address[14:0]] <= data[47:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            if (!pc[0]) lower <= pair_word[23:0];
            case (op[23:18])
                6'o50: begin
                    if (b==7) fault <= 1;
                    else if (b!=0) index_reg[b] <= op[14:0];
                end
                6'o12: acc <= operand;
                6'o13: acc <= ~operand;
                6'o14,6'o15: acc <= result==48'hffffffffffff && acc!=result ? 0 : result;
                6'o20: mem[addr] <= acc;
                6'o76: begin
                    pc <= pc;
                    if (b==0) halted <= 1;
                    else fault <= 1;
                end
                default: fault <= 1;
            endcase
        end
    end
endmodule
