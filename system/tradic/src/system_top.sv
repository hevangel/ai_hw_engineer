// TRADIC Phase One storage organization with teaching plugboard codes.
module system_top(
    `include "ports.svh"
);
    logic [15:0] mem [0:63];
    logic [15:0] acc;
    logic [3:0] phase;
    logic carry;
    wire [15:0] row = mem[{1'b1,pc[4:0]}];
    wire [7:0] op = row[15:8];
    wire [4:0] line_id = row[4:0];
    wire subtract = op == 3;
    wire a = op != 1 && acc[0];
    wire b = mem[{1'b0,line_id}][phase] ^ subtract;
    wire cin = phase == 0 ? subtract : carry;
    wire [1:0] sum = {1'b0,a} + {1'b0,b} + {1'b0,cin};
    assign observed = 96'(mem[address[5:0]]);
    assign display = 96'({row,phase,carry,acc});

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            phase <= 0;
            carry <= 0;
        end else if (deposit) begin
            mem[address[5:0]] <= data[15:0];
        end else if (step && !halted && !fault) begin
            if (row[7:5] != 0) fault <= 1;
            else case (op)
                0: halted <= 1;
                1,2,3,4: begin
                    if (line_id == 31 || (op == 4 && line_id >= 18)) fault <= 1;
                    else begin
                        // The delay line presents one successive bit per pulse.
                        if (op == 4) begin
                            mem[{1'b0,line_id}][phase] <= acc[0];
                            acc <= {acc[0],acc[15:1]};
                        end
                        else acc <= {sum[0],acc[15:1]};
                        carry <= op != 4 && phase != 15 && sum[1];
                        phase <= phase+1;
                        if (phase == 15) pc <= (pc+1) & 31;
                    end
                end
                5: pc <= acc != 0 ? 16'(line_id) : (pc+1) & 31;
                default: fault <= 1;
            endcase
        end
    end
endmodule
