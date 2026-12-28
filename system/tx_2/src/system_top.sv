// MIT TX-2 — Lincoln Writer. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [35:0] mem [0:32767];
    assign observed = 96'(mem[address[14:0]]);
    assign display = 96'({connected,index1,print_valid,letter});
    logic [17:0] index1;
    logic [15:0] writer_pc;
    logic connected,print_valid;
    logic [5:0] letter;
    wire [35:0] op=mem[pc[14:0]];
    wire [35:0] word_data=mem[op[14:0]];
    wire [18:0] next_index={1'b0,index1}+19'(op[34:30]);
    wire _unused=&{1'b0,op,word_data};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 64;
            halted <= 0;
            fault <= 0;
            index1 <= 0;
            writer_pc <= 0;
            connected <= 0;
            print_valid <= 0;
            letter <= 0;
        end else if (deposit) begin
            mem[address[14:0]] <= data[35:0];
        end else if (step && !halted && !fault) begin
            print_valid <= 0;
            pc <= pc+1;
            case (op[29:24])
                6'o12: begin
                    case (op[23:18])
                        6'o66: writer_pc <= op[15:0];
                        1: index1 <= op[17:0];
                        default: fault <= 1;
                    endcase
                end
                6'o04: begin
                    if (op[23:18]!=6'o66) fault <= 1;
                    else if (op[17:0]==18'o30000) begin
                        connected <= 1;
                        pc <= writer_pc;
                    end else if (op[17:0]==18'o20000) connected <= 0;
                    else fault <= 1;
                end
                6'o57: begin
                    if (!connected) fault <= 1;
                    else begin
                        print_valid <= 1;
                        case (op[34:30])
                            6: letter <= word_data[32:27];
                            5: letter <= word_data[23:18];
                            4: letter <= word_data[14:9];
                            3: letter <= word_data[5:0];
                            default: fault <= 1;
                        endcase
                    end
                end
                6'o07: begin
                    // Held JNX tests the old index before adding its increment.
                    if (index1[17] && index1!=18'o777777) pc <= op[15:0];
                    index1 <= next_index[17:0]+18'(next_index[18]);
                end
                0: begin halted <= 1; pc <= pc; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
