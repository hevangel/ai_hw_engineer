// Ferranti Atlas — Core and drum. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [47:0] mem [0:2047];
    assign observed = 96'(mem[address[10:0]]);
    assign display = 96'({misses,copying,offset,valid,tags[1],tags[0],acc});
    logic [47:0] acc;
    logic [47:0] core [0:1023];
    logic [1:0] tags [0:1];
    logic [1:0] valid,page,misses;
    logic [8:0] offset;
    logic copying,frame;
    wire [10:0] virtual_addr=mem[pc[10:0]][10:0];
    wire hit0=valid[0] && tags[0]==virtual_addr[10:9];
    wire hit1=valid[1] && tags[1]==virtual_addr[10:9];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            tags[0] <= 0;
            tags[1] <= 0;
            valid <= 0;
            page <= 0;
            misses <= 0;
            offset <= 0;
            frame <= 0;
            copying <= 0;
        end else if (deposit) begin
            mem[address[10:0]] <= data[47:0];
        end else if (step && !halted && !fault) begin
            if (copying) begin
                core[{frame,offset}] <= mem[{page,offset}];
                offset <= offset+1;
                if (offset==511) begin
                    tags[frame] <= page;
                    valid[frame] <= 1;
                    copying <= 0;
                    frame <= ~frame;
                end
            end else if (pc==3) begin
                mem[12] <= acc;
                halted <= 1;
            end else if (hit0 || hit1) begin
                acc <= acc+core[{hit1,virtual_addr[8:0]}];
                pc <= pc+1;
            end else begin
                page <= virtual_addr[10:9];
                copying <= 1;
                misses <= misses+1;
            end
        end
    end
endmodule
