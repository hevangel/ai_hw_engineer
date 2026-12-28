// IBM 701 — Electrostatic store. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [35:0] mem [0:2047];
    assign observed = 96'(mem[address[10:0]]);
    assign display = 96'(acc);
    logic [35:0] acc;
    wire [35:0] line = mem[pc[11:1]];
    wire [17:0] op = pc[0] ? line[17:0] : line[35:18];
    wire [10:0] addr = op[11:1];

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, op};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
        end else if (deposit) begin
            mem[address[10:0]] <= data[35:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            case (op[17:12])
                42: acc <= mem[addr];
                41: acc <= acc+mem[addr];
                44: mem[addr] <= acc;
                0: begin halted <= 1; pc <= pc; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
