// MIT TX-0 — Point display. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [17:0] mem [0:65535];
    assign observed = 96'(mem[address]);
    assign display = 96'({hit,plot,acc});
    logic [17:0] acc;
    logic plot,hit;
    logic [6:0] reader;
    // Maintenance words 126 and 127 represent pen coordinates and enable.
    wire [17:0] pen = mem[126];
    wire [8:0] x = acc[17:9], y = acc[8:0];
    wire [8:0] dx = x>pen[17:9] ? x-pen[17:9] : pen[17:9]-x;
    wire [8:0] dy = y>pen[8:0] ? y-pen[8:0] : pen[8:0]-y;
    wire [17:0] op = mem[pc];
    wire [15:0] addr = op[15:0];
    wire [18:0] sum = {1'b0,acc}+{1'b0,mem[addr]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 16'o177744;
            reader <= 80;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            hit <= 0;
            plot <= 0;
        end else if (deposit) begin
            mem[address] <= data[17:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            plot <= 0;
            case (op[17:16])
                0: mem[addr] <= acc;
                1: acc <= sum[17:0]+18'(sum[18]);
                2: if (acc[17]) pc <= op[15:0];
                3: case (op[15:0])
                    // The maintenance image supplies one block of R3C groups.
                    16'o163000: begin
                        if (reader>90) fault <= 1;
                        else begin
                            acc <= mem[16'(reader)];
                            reader <= reader+1;
                        end
                    end
                    16'o22000: begin
                        plot <= 1;
                        if (mem[127][0] && dx<=6 && dy<=6) hit <= 1;
                    end
                    16'o30000: begin halted <= 1; pc <= pc; end
                    16'o040: acc <= ~acc;
                    16'o140000: acc <= 0;
                    0: acc <= acc;
                    default: fault <= 1;
                endcase
            endcase
        end
    end
endmodule
