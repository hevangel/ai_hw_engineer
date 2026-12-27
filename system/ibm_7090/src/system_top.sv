// IBM 7090 — Index console. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [35:0] mem [0:32767];
    assign observed = 96'(mem[address[14:0]]);
    assign display = 96'({x4,x2,x1,acc});
    logic [35:0] acc;
    logic [14:0] x1,x2,x4;
    wire [35:0] op = mem[pc[14:0]];
    wire [2:0] tag = op[17:15];
    wire [14:0] xr = (tag[0]?x1:0)|(tag[1]?x2:0)|(tag[2]?x4:0);
    wire [14:0] addr = op[14:0]-xr;

    wire [36:0] logical_sum = {1'b0,acc}+{1'b0,mem[addr]};
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 100;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            x1 <= 0;
            x2 <= 0;
            x4 <= 0;
        end else if (deposit) begin
            mem[address[14:0]] <= data[35:0];
        end else if (step && !halted && !fault) begin
            pc <= pc+1;
            if (op[35:33]==2) begin
                if (xr>op[32:18]) begin
                    if (tag[0]) x1 <= xr-op[32:18];
                    if (tag[1]) x2 <= xr-op[32:18];
                    if (tag[2]) x4 <= xr-op[32:18];
                    pc <= {1'b0,op[14:0]};
                end
            end else case (op[35:24])
                12'o774: begin
                    if (tag[0]) x1 <= op[14:0];
                    if (tag[1]) x2 <= op[14:0];
                    if (tag[2]) x4 <= op[14:0];
                end
                12'o760: begin
                    if (op[23:0]==0) acc <= 0;
                    else fault <= 1;
                end
                12'o361: acc <= logical_sum[35:0]+36'(logical_sum[36]);
                12'o602: mem[addr] <= acc;
                12'o534: begin
                    if (tag[0]) x1 <= mem[op[14:0]][14:0];
                    if (tag[1]) x2 <= mem[op[14:0]][14:0];
                    if (tag[2]) x4 <= mem[op[14:0]][14:0];
                end
                12'o500: acc <= mem[addr];
                12'o400: acc <= acc+mem[addr];
                12'o402: acc <= acc-mem[addr];
                12'o601: mem[addr] <= acc;
                12'o020: pc <= {1'b0,addr};
                0: begin halted <= 1; pc <= pc; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
