// Textbook IAS order format. Integer arithmetic conventions are in spec/spec.md.
module system_top(
    `include "ports.svh"
);
    logic [39:0] mem [0:4095];
    logic signed [39:0] acc, mq;
    logic [19:0] buffer;
    // The order counter selects a word and a half. A left fetch preserves
    // the right half even if the left order modifies its own store location.
    wire [39:0] line = mem[pc[12:1]];
    wire [19:0] op = pc[0] ? buffer : line[39:20];
    wire [11:0] addr = op[11:0];
    wire signed [39:0] operand = mem[addr];
    wire [39:0] magnitude = operand[39] ? -operand : operand;
    wire signed [79:0] product = mq * operand;
    assign observed = 96'(mem[address[11:0]]);
    assign display = {16'b0,mq,acc};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            mq <= 0;
            buffer <= 0;
        end else if (deposit) begin
            mem[address[11:0]] <= data[39:0];
        end else if (step && !halted && !fault) begin
            pc <= {3'b0,pc[12:0]+13'd1};
            if (!pc[0]) buffer <= line[19:0];
            case (op[19:12])
                0: begin halted <= 1; pc <= pc; end
                1: acc <= operand;
                2: acc <= -operand;
                3: acc <= magnitude;
                4: acc <= -magnitude;
                5: acc <= acc+operand;
                6: acc <= acc-operand;
                7: acc <= acc+magnitude;
                8: acc <= acc-magnitude;
                9: mq <= operand;
                10: acc <= mq;
                11: {acc,mq} <= product;
                12: begin
                    if (operand==0 || (acc==40'h8000000000 && operand==-40'sd1)) begin
                        fault <= 1;
                        pc <= pc;
                    end else begin
                        mq <= acc/operand;
                        acc <= acc%operand;
                    end
                end
                13,15: if (op[19:12]==13 || !acc[39])
                    pc <= {3'b0,addr,1'b0};
                14,16: if (op[19:12]==14 || !acc[39]) begin
                    pc <= {3'b0,addr,1'b1};
                    buffer <= operand[19:0];
                end
                // STOR M(X,8:19) and STOR M(X,28:39) in MSB-first numbering.
                18: mem[addr][31:20] <= acc[11:0];
                19: mem[addr][11:0] <= acc[11:0];
                20: acc <= acc <<< 1;
                21: acc <= acc >>> 1;
                33: mem[addr] <= acc;
                default: begin fault <= 1; pc <= pc; end
            endcase
        end
    end
endmodule
