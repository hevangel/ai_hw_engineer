// Manchester Mark 1 — B-line store. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [39:0] mem [0:1023];
    assign observed = 96'(mem[address[9:0]]);
    assign display = 96'({b,acc});
    logic [39:0] acc;
    logic [9:0] b;
    wire [39:0] line = mem[pc[10:1]];
    wire [19:0] op = pc[0] ? line[39:20] : line[19:0];
    wire [9:0] effective = op[9:0]+(op[15] ? b : 0);

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, op};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0; b <= 0;
        end else if (deposit) begin
            mem[address[9:0]] <= data[39:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            case (op[19:16])
                1: b <= op[9:0];
                2: acc <= acc+mem[effective];
                3: mem[effective] <= acc;
                0: begin pc <= pc; halted <= 1; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
