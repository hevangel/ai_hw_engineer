// LEO I — Orders desk. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [16:0] mem [0:1023];
    assign observed = 96'(mem[address[9:0]]);
    assign display = 96'(acc);
    logic [16:0] acc;
    wire [16:0] op = mem[pc[9:0]];
    wire [9:0] addr = op[10:1];

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, op};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
        end else if (deposit) begin
            mem[address[9:0]] <= data[16:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            case (op[16:12])
                28: acc <= acc+mem[addr];
                12: acc <= acc-mem[addr];
                5,7: begin mem[addr] <= acc; if (op[16:12]==5) acc <= 0; end
                3: if (!acc[16]) pc <= {6'b0,addr};
                27: if (acc[16]) pc <= {6'b0,addr};
                13: begin halted <= 1; pc <= pc; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
