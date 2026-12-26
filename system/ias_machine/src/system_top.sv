// IAS machine — Control register. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [39:0] mem [0:4095];
    assign observed = 96'(mem[address[11:0]]);
    assign display = 96'(acc);
    logic [39:0] acc;
    logic [19:0] buffer;
    wire [39:0] line = mem[pc[12:1]];
    wire [19:0] op = pc[0] ? buffer : line[39:20];
    wire [11:0] addr = op[11:0];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0; buffer <= 0;
        end else if (deposit) begin
            mem[address[11:0]] <= data[39:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            if (!pc[0]) buffer <= line[19:0];
            case (op[19:12])
                1: acc <= mem[addr];
                5: acc <= acc+mem[addr];
                6: acc <= acc-mem[addr];
                13: pc <= {3'b0,addr,1'b0};
                14: begin pc <= {3'b0,addr,1'b1}; buffer <= mem[addr][19:0]; end
                33: mem[addr] <= acc;
                0: begin pc <= pc; halted <= 1; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
