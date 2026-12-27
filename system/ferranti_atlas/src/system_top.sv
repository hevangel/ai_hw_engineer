// Atlas B-lines and one-level store. Address conventions in spec/spec.md.
module system_top(
    `include "ports.svh"
);
    logic [47:0] mem [0:2047];
    logic [47:0] core [0:1023];
    logic [23:0] b [0:127];
    logic [1:0] tags [0:1];
    logic [1:0] valid;
    logic [15:0] misses;
    logic [8:0] offset;
    logic copying, frame, operand;
    logic [10:0] target;
    logic [9:0] pending;
    logic [6:0] dest;

    // Freeze both request fields during a transfer, including a fetch miss.
    wire [10:0] addr = operand ? target : pc[10:0];
    wire [1:0] page = addr[10:9];
    wire hit0 = valid[0] && tags[0] == page;
    wire hit1 = valid[1] && tags[1] == page;
    wire [9:0] slot = {hit1,addr[8:0]};
    wire [47:0] word_in = core[slot];
    wire [9:0] op = operand ? pending : word_in[47:38];
    wire [6:0] ba = operand ? dest : word_in[37:31];
    wire [6:0] bm = word_in[30:24];
    wire [23:0] next_pc = 24'(pc) + 1;
    wire [23:0] lhs = ba == 127 ? next_pc : b[ba];
    wire [23:0] modifier = bm == 127 ? next_pc : b[bm];
    wire [23:0] effective = word_in[23:0] + modifier;
    wire [23:0] rhs = operand ? word_in[23:0] : effective;
    wire [47:0] stored = {word_in[47:24],lhs};
    assign observed = 96'(mem[address[10:0]]);
    assign display = 96'({misses,copying,offset,valid,tags[1],tags[0],b[3],b[6]});

    task automatic write_b(input logic [23:0] value);
        if (ba == 127) begin
            if (value >= 2048) fault <= 1;
            else pc <= value[15:0];
        end else if (ba != 0) b[ba] <= value;
    endtask

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            for (int i=0; i<128; i++) b[i] <= 0;
            tags[0] <= 0;
            tags[1] <= 0;
            valid <= 0;
            misses <= 0;
            offset <= 0;
            frame <= 0;
            copying <= 0;
            operand <= 0;
            target <= 0;
            pending <= 0;
            dest <= 0;
        end else if (deposit) begin
            mem[address[10:0]] <= data[47:0];
            valid <= 0;
            copying <= 0;
            offset <= 0;
        end else if (step && !halted && !fault) begin
            if (pc >= 2048) fault <= 1;
            else if (copying) begin
                core[{frame,offset}] <= mem[{page,offset}];
                offset <= offset+1;
                if (offset==511) begin
                    tags[frame] <= page;
                    valid[frame] <= 1;
                    copying <= 0;
                    frame <= ~frame;
                end
            end else if (!(hit0 || hit1)) begin
                valid[frame] <= 0;
                copying <= 1;
                misses <= misses+1;
            end else if (!operand && (op == 'o101 || op == 'o102 ||
                                      op == 'o104 || op == 'o113)) begin
                if (effective >= 16384 || effective[2:0] != 0) fault <= 1;
                else begin
                    target <= effective[13:3];
                    pending <= op;
                    dest <= ba;
                    operand <= 1;
                end
            end else begin
                operand <= 0;
                pc <= pc+1;
                case (op)
                    'o101, 'o121: write_b(rhs);
                    'o102, 'o122: write_b(lhs-rhs);
                    'o104, 'o124: write_b(lhs+rhs);
                    'o127: write_b(lhs & rhs);
                    'o215: if (modifier != 0) write_b(word_in[23:0]);
                    'o113: begin
                        core[slot] <= stored;
                        mem[addr] <= stored;
                    end
                    'o1117: begin halted <= 1; pc <= pc; end
                    default: begin fault <= 1; pc <= pc; end
                endcase
            end
        end
    end
endmodule
