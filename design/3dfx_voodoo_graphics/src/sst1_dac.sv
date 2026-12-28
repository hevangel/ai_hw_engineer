// Indexed ICS PLL register path. Frequency generation is external.
module sst1_dac (
    input logic clk, rst_n, access, read,
    input logic [2:0] addr,
    input logic [7:0] data,
    output logic [7:0] result
);
    logic [7:0] direct [0:7];
    logic [7:0] pll [0:31];
    logic [4:0] wr, rd;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            result <= 0; wr <= 0; rd <= 0;
            for (int i=0; i<8; i++) direct[i] <= 0;
            for (int j=0; j<32; j++) begin
                case (j)
                    2: pll[j] <= 'h55;
                    14: pll[j] <= 'h71;
                    22: pll[j] <= 'h79;
                    default: pll[j] <= 0;
                endcase
            end
        end else if (access) begin
            if (read) begin
                result <= addr == 5 ? pll[rd] : direct[addr];
                if (addr == 5) rd <= rd + 1'b1;
            end else begin
                direct[addr] <= data;
                case (addr)
                    4: wr <= {data[3:0],1'b0};
                    5: begin pll[wr] <= data; wr <= wr + 1'b1; end
                    7: rd <= {data[3:0],1'b0};
                    default: ;
                endcase
            end
        end
    end
endmodule
