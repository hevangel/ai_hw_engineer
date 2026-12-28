// EDVAC — Delay tanks. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [43:0] mem [0:1023];
    assign observed = 96'(mem[address[9:0]]);
    assign display = 96'(acc);
    logic [43:0] acc;
    wire [43:0] op = mem[pc[9:0]];
    wire [43:0] x = mem[op[39:30]], y = mem[op[29:20]];
    wire [43:0] value = op[43:40]==1 ? x+y : x-y;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
        end else if (deposit) begin
            mem[address[9:0]] <= data[43:0];
        end else if (step && !halted && !fault) begin
            case (op[43:40])
                1,2: begin
                    mem[op[19:10]] <= value;
                    acc <= value;
                    pc <= {6'b0,op[9:0]};
                end
                0: halted <= 1;
                default: fault <= 1;
            endcase
        end
    end
endmodule
