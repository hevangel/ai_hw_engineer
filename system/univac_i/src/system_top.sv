// UNIVAC I — UNISERVO. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [47:0] mem [0:1023];
    assign observed = 96'(mem[address[9:0]]);
    assign display = 96'(acc);
    function automatic logic [47:0] add_decimal(input logic [47:0] x, y);
        logic [4:0] sum;
        logic carry;
        carry = 0;
        for (integer j=0; j<12; j=j+1) begin
            sum = {1'b0,x[j*4+:4]} + {1'b0,y[j*4+:4]} + 5'(carry);
            carry = sum >= 10;
            add_decimal[j*4+:4] = carry ? 4'(sum-10) : sum[3:0];
        end
    endfunction
    logic [47:0] acc;
    wire [15:0] op = mem[pc[9:0]][15:0];
    wire [9:0] addr = op[9:0];

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, op};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
        end else if (deposit) begin
            mem[address[9:0]] <= data[47:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            case (op[15:12])
                1: acc <= mem[addr];
                2: acc <= add_decimal(acc,mem[addr]);
                3: mem[addr] <= acc;
                0: begin pc <= pc; halted <= 1; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
