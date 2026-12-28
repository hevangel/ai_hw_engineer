// IBM 1401 — 1403 line printer. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [6:0] mem [0:4095];
    assign observed = 96'(mem[address[11:0]]);
    assign display = 96'({card_index,line_end,printing,output_code});
    typedef enum logic [2:0] {FETCH,COPY,CLEAR,READ_CARD,WRITE_LINE} phase_t;
    phase_t phase;
    logic [11:0] src,dst;
    logic [1:0] card_index;
    logic [5:0] output_code;
    logic printing,line_end;
    wire [11:0] pos=pc[11:0];
    wire [6:0] cell0=mem[pos];
    function automatic logic [11:0] digit(input logic [3:0] d);
        digit = d==10 ? 0 : 12'(d);
    endfunction
    function automatic logic [11:0] decode(input logic [3:0] x,y,z);
        decode = 100*digit(x)+10*digit(y)+digit(z);
    endfunction
    wire [11:0] a=decode(mem[pos+1][3:0],mem[pos+2][3:0],mem[pos+3][3:0]);
    wire [11:0] b=decode(mem[pos+4][3:0],mem[pos+5][3:0],mem[pos+6][3:0]);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 1;
            halted <= 0;
            fault <= 0;
            phase <= FETCH;
            src <= 0;
            dst <= 0;
            printing <= 0;
            line_end <= 0;
            output_code <= 0;
            card_index <= 0;
        end else if (deposit) begin
            mem[address[11:0]] <= data[6:0];
        end else if (step && !halted && !fault) begin
            printing <= 0;
            line_end <= 0;
            case (phase)
                FETCH: begin
                    if (!cell0[6]) fault <= 1;
                    else case (cell0[5:0])
                        6'o33: begin // Set two word marks, including the next opcode.
                            mem[a][6] <= 1;
                            mem[b][6] <= 1;
                            pc <= pc+7;
                        end
                        6'o43: begin // Load characters and marks, right to left.
                            src <= a;
                            dst <= b;
                            phase <= COPY;
                        end
                        6'o21: begin
                            // Chained clear uses the B register left by LCA.
                            if (mem[pos+1][6]) begin
                                pc <= pc+1;

                            end else begin
                                dst <= b;
                                pc <= {4'b0,a};

                            end
                            phase <= CLEAR;
                        end
                        1: begin
                            if (card_index==3) halted <= 1;
                            else begin
                                src <= 12'd100 + 12'(card_index)*12'd1000;
                                dst <= 1;
                                phase <= READ_CARD;
                            end
                        end
                        2: begin
                            src <= 201;
                            phase <= WRITE_LINE;
                        end
                        default: fault <= 1;
                    endcase
                end
                COPY: begin
                    mem[dst] <= mem[src];
                    src <= src-1;
                    dst <= dst-1;
                    if (mem[src][6]) begin
                        phase <= FETCH;
                        pc <= pc+7;
                    end else if (src==0 || dst==0) fault <= 1;
                end
                CLEAR: begin
                    mem[dst] <= 0;
                    if (dst%100==0) phase <= FETCH;
                    dst <= dst-1;
                end
                READ_CARD: begin
                    mem[dst][5:0] <= mem[src][5:0];
                    src <= src+1;
                    dst <= dst+1;
                    if (dst==80) begin
                        card_index <= card_index+1;
                        phase <= FETCH;
                        pc <= pc+1;
                    end
                end
                WRITE_LINE: begin
                    output_code <= mem[src][5:0];
                    printing <= 1;
                    src <= src+1;
                    if (src==332) begin
                        line_end <= 1;
                        phase <= FETCH;
                        pc <= {4'b0,a};
                    end
                end
                default: fault <= 1;
            endcase
        end
    end
endmodule
