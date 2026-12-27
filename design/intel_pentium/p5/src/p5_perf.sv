// Performance monitoring, Intel 241430-004 ch. 26: two 40-bit counters
// selected by CESR (MSR 11h). CC2 counts clocks instead of events, CC1 and
// CC0 enable counting at CPL 3 and at CPL 0-2. PM1 and PM0 report an
// increment, or with the PC bit an overflow.
module p5_perf (
    input  logic clk, rst_n,
    input  logic [1:0] cpl,
    input  logic [41:0][1:0] ev,         // occurrences this clock, by event code
    input  logic we,
    input  logic [1:0] waddr,            // 1 CESR, 2 CTR0, 3 CTR1
    input  logic [39:0] wdata,
    output logic [31:0] cesr,
    output logic [1:0][39:0] ctr,
    output logic [1:0] pm
);
    logic [1:0][1:0] inc;
    logic [1:0][40:0] sum;
    always_comb begin
        for (int i = 0; i < 2; i++) begin
            logic [5:0] es;
            logic [2:0] cc;
            es = cesr[16*i +: 6];
            cc = cesr[16*i + 6 +: 3];
            inc[i] = cc[2] ? 2'd1 : es < 6'd42 ? ev[es] : 2'd0;
            if (!(cpl == 3 ? cc[1] : cc[0])) inc[i] = 0;
            sum[i] = {1'b0, ctr[i]} + {39'b0, inc[i]};
        end
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cesr <= 0;
            ctr <= '0;
            pm <= 0;
        end else begin
            for (int i = 0; i < 2; i++) begin
                ctr[i] <= sum[i][39:0];
                pm[i] <= cesr[16*i + 9] ? sum[i][40] : inc[i] != 0;
            end
            if (we) case (waddr)
                2'd1: cesr <= wdata[31:0] & 32'h03ff03ff;
                2'd2: ctr[0] <= wdata;
                2'd3: ctr[1] <= wdata;
                default: ;
            endcase
        end
    end
endmodule
