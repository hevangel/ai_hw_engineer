// EDSAC — Teleprinter. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [16:0] mem [0:1023];
    assign observed = 96'(mem[address[9:0]]);
    assign display = 96'({printing,printer,acc[70:54]});
    logic [70:0] acc;
    logic signed [16:0] multiplier;
    logic [4:0] printer;
    logic printing;
    wire [16:0] order_word = mem[pc[9:0]];
    wire [4:0] op = order_word[16:12];
    wire [9:0] addr = order_word[10:1];
    wire signed [16:0] operand = mem[addr];
    wire [70:0] aligned = {operand,54'b0};
    wire signed [33:0] product = multiplier * operand;
    logic [3:0] shift;
    always_comb begin
        shift = 13;
        for (integer j=11; j>=0; j=j-1)
            if (order_word[j]) shift = 4'(j+1);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 31;
            halted <= 0;
            fault <= 0;
            acc <= 0; multiplier <= 0; printer <= 0; printing <= 0;
        end else if (deposit) begin
            mem[address[9:0]] <= data[16:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            printing <= op == 9;
            case (op)
                28: acc <= acc+aligned;
                12: acc <= acc-aligned;
                5,7: begin mem[addr] <= acc[70:54]; if (op==5) acc <= 0; end
                21: multiplier <= operand;
                31: acc <= acc + {product,37'b0} + {product,37'b0};
                25: acc <= acc << shift;
                4: acc <= $signed(acc) >>> shift;
                3: if (!acc[70]) pc <= {6'b0,addr};
                27: if (acc[70]) pc <= {6'b0,addr};
                9: printer <= operand[16:12];
                13: begin halted <= 1; pc <= pc; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
