// IBM 650 — Magnetic drum. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [39:0] mem [0:2047];
    assign observed = 96'(mem[address[10:0]]);
    assign display = 96'(acc);
    function automatic logic [39:0] add_decimal(input logic [39:0] x, y);
        logic [4:0] sum;
        logic carry;
        carry = 0;
        for (integer j=0; j<10; j=j+1) begin
            sum = {1'b0,x[j*4+:4]} + {1'b0,y[j*4+:4]} + 5'(carry);
            carry = sum >= 10;
            add_decimal[j*4+:4] = carry ? 4'(sum-10) : sum[3:0];
        end
    endfunction
    function automatic logic [15:0] unpack_addr(input logic [15:0] x);
        unpack_addr = x[15:12]*16'd1000+x[11:8]*16'd100+x[7:4]*16'd10+16'(x[3:0]);
    endfunction
    logic [39:0] acc, ir;
    logic [5:0] slot;
    logic waiting;
    wire [15:0] addr = unpack_addr(ir[31:16]);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0; slot <= 0; waiting <= 0; ir <= 0;
        end else if (deposit) begin
            mem[address[10:0]] <= data[39:0];
        end else if (step && !halted && !fault) begin
            slot <= slot==49 ? 0 : slot+1;
            if (!waiting && 16'(slot)==pc%50) begin
                ir <= mem[pc[10:0]];
                if (mem[pc[10:0]][39:32]==1) halted <= 1;
                else waiting <= 1;
            end else if (waiting && 16'(slot)==addr%50) begin
                case (ir[39:32])
                    8'h65: acc <= mem[addr[10:0]];
                    8'h15: acc <= add_decimal(acc,mem[addr[10:0]]);
                    8'h20: mem[addr[10:0]] <= acc;
                    default: fault <= 1;
                endcase
                pc <= unpack_addr(ir[15:0]);
                waiting <= 0;
            end
        end
    end
endmodule
