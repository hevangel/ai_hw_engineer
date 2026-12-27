// Manchester Transistor Computer — Drum track. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [43:0] mem [0:63];
    assign observed = 96'(mem[address[5:0]]);
    assign display = 96'({waiting,slot,acc});
    logic [43:0] acc,ir;
    logic [5:0] slot;
    logic waiting;
    wire _unused=&{1'b0,ir};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            slot <= 0;
            ir <= 0;
            waiting <= 0;
        end else if (deposit) begin
            mem[address[5:0]] <= data[43:0];
        end else if (step && !halted && !fault) begin
            slot <= slot+1;
            if (!waiting && slot==pc[5:0]) begin
                ir <= mem[slot];
                if (mem[slot][43:33]==0) halted <= 1;
                else waiting <= 1;
            end else if (waiting && slot==ir[27:22]) begin
                case (ir[43:33])
                    1: acc <= mem[slot];
                    2: acc <= acc+mem[slot];
                    3: acc <= acc-mem[slot];
                    4: mem[slot] <= acc;
                    default: fault <= 1;
                endcase
                waiting <= 0;
                pc <= {10'b0,ir[16:11]};
            end
        end
    end
endmodule
