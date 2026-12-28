// Colossus — Paper loop. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [5:0] mem [0:255];
    assign observed = 96'(mem[address[7:0]]);
    assign display = 96'(frames);
    logic [15:0] frames;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            frames <= 0;
        end else if (deposit) begin
            mem[address[7:0]] <= data[5:0];
        end else if (step && !halted && !fault) begin
            if (mem[pc[7:0]][5]) begin
                mem[13] <= frames[5:0];
                halted <= 1;
            end else begin
                frames <= frames+1;
                pc <= pc+1;
            end
        end
    end
endmodule
