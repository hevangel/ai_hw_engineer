// Manchester Baby / SSEM — Williams tube. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [31:0] mem [0:31];
    assign observed = 96'(mem[address[4:0]]);
    assign display = 96'(acc);
    logic [31:0] acc;
    wire [15:0] order_word = mem[pc[4:0]][15:0];
    wire [4:0] addr = order_word[4:0];
    wire [31:0] operand = mem[addr];

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, order_word};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 1;
            halted <= 0;
            fault <= 0;
            acc <= 0;
        end else if (deposit) begin
            mem[address[4:0]] <= data[31:0];
        end else if (step && !halted && !fault) begin
            // pc is the next line to fetch, i.e. CI + 1 modulo 32.
            pc <= {11'b0,pc[4:0]+5'd1};
            case (order_word[15:13])
                0: pc <= {11'b0,operand[4:0]+5'd1};
                1: pc <= {11'b0,pc[4:0]+operand[4:0]+5'd1};
                2: acc <= -operand;
                3: mem[addr] <= acc;
                4,5: acc <= acc-operand;
                6: if (acc[31]) pc <= {11'b0,pc[4:0]+5'd2};
                7: begin halted <= 1; pc <= pc; end
            endcase
        end
    end
endmodule
