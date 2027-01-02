// TI RT620_RT625 (hyperSPARC) windowed register file (3R1W)
// NWINDOWS=8 -> 8 globals + 8*16 windowed = 136 32-bit registers.
// No async reset on mem[] so Yosys infers a compact $mem_v2 block.

module rt620_rt625_regfile #(
    parameter int NWINDOWS = 8
) (
    input  logic        clk,
    input  logic [4:0]  r_cwp,
    input  logic [4:0]  r1,
    input  logic [4:0]  r2,
    input  logic [4:0]  r3,
    output logic [31:0] rdata1,
    output logic [31:0] rdata2,
    output logic [31:0] rdata3,

    input  logic        we,
    input  logic [4:0]  w_cwp,
    input  logic [4:0]  w_reg,
    input  logic [31:0] wdata
);
    localparam int NUM_REGS = 8 + NWINDOWS * 16;
    localparam int ADDR_W   = $clog2(NUM_REGS);
    localparam int DEPTH    = (1 << ADDR_W);

    logic [31:0] mem [0:DEPTH-1];

`ifndef SYNTHESIS
    integer init_i;
    initial begin
        for (init_i = 0; init_i < DEPTH; init_i = init_i + 1)
            mem[init_i] = 32'd0;
    end
`endif

    function automatic logic [ADDR_W-1:0] map_reg(
        input logic [4:0] r,
        input logic [4:0] cur_cwp
    );
        integer idx;
        integer next_cwp;
        begin
            if (r < 5'd8) begin
                idx = {27'd0, r};
            end else if (r < 5'd24) begin
                idx = 8 + ({27'd0, cur_cwp} * 16) + ({27'd0, r} - 8);
            end else begin
                next_cwp = ({27'd0, cur_cwp} == (NWINDOWS - 1)) ? 0 : ({27'd0, cur_cwp} + 1);
                idx = 8 + (next_cwp * 16) + ({27'd0, r} - 24);
            end
            map_reg = idx[ADDR_W-1:0];
        end
    endfunction

    logic [ADDR_W-1:0] raddr1, raddr2, raddr3, waddr;
    assign raddr1 = map_reg(r1, r_cwp);
    assign raddr2 = map_reg(r2, r_cwp);
    assign raddr3 = map_reg(r3, r_cwp);
    assign waddr  = map_reg(w_reg, w_cwp);

    assign rdata1 = (r1 == 5'd0) ? 32'd0 : mem[raddr1];
    assign rdata2 = (r2 == 5'd0) ? 32'd0 : mem[raddr2];
    assign rdata3 = (r3 == 5'd0) ? 32'd0 : mem[raddr3];

    always_ff @(posedge clk) begin
        if (we && (w_reg != 5'd0))
            mem[waddr] <= wdata;
    end

endmodule
