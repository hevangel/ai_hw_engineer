// EDSAC — Teleprinter. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [16:0] mem [0:1023];
    // Maintenance addresses 1024..2047 feed the reader. Bit 5 marks end of tape.
    logic [5:0] tape [0:1023];
    logic [9:0] head;
    wire [5:0] frame = tape[head];
    assign observed = 96'(mem[address[9:0]]);
    logic [9:0] tape_length;
    assign display = 96'({tape_length,head,printing,printer,acc[70:54]});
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
            pc <= 0;
            head <= 0;
            tape_length <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0; multiplier <= 0; printer <= 0; printing <= 0;
        end else if (deposit) begin
            if (address[10]) begin
                tape[address[9:0]] <= data[5:0];
                if (data[5]) tape_length <= address[9:0];
            end
            else mem[address[9:0]] <= data[16:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            printing <= op == 9;
            case (op)
                28: acc <= acc+aligned;
                12: acc <= acc-aligned;
                5,7: begin
                    // Long transfers put the more significant word at the odd
                    // address. The sandwich digit between halves is not stored.
                    if (order_word[0]) begin
                        mem[{addr[9:1],1'b0}] <= acc[52:36];
                        mem[{addr[9:1],1'b1}] <= acc[70:54];
                    end else mem[addr] <= acc[70:54];
                    if (op==5) acc <= 0;
                end
                8: begin
                    if (frame[5]) begin
                        fault <= 1;
                        pc <= pc;
                    end else begin
                        mem[addr] <= {12'b0,frame[4:0]};
                        head <= head+1;
                    end
                end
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
