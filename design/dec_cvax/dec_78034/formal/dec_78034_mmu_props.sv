// Formal property wrapper for DEC CVAX 78034 MMU (dec_78034_mmu, 28-entry TB)
module dec_78034_mmu_props (
    input logic        clk,
    input logic        rst_n,
    input logic        mapen,
    input logic [31:0] p0br,
    input logic [21:0] p0lr,
    input logic [31:0] p1br,
    input logic [21:0] p1lr,
    input logic [31:0] sbr,
    input logic [21:0] slr,
    input logic        cmd_valid,
    input logic [2:0]  cmd_op,
    input logic [31:0] cmd_va,
    input logic [1:0]  cmd_mode,
    input logic        cmd_wr,
    input logic        mem_ack,
    input logic [31:0] mem_rdata,
    input logic        mem_err
);
    logic        cmd_done;
    logic [29:0] res_pa;
    logic        res_fault;
    logic        res_is_acv;
    logic [2:0]  res_param;
    logic        res_tb_hit;
    logic        mem_req;
    logic        mem_wr;
    logic [29:0] mem_addr;
    logic [31:0] mem_wdata;

    dec_78034_mmu dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .mapen     (mapen),
        .p0br      (p0br),
        .p0lr      (p0lr),
        .p1br      (p1br),
        .p1lr      (p1lr),
        .sbr       (sbr),
        .slr       (slr),
        .cmd_valid (cmd_valid),
        .cmd_op    (cmd_op),
        .cmd_va    (cmd_va),
        .cmd_mode  (cmd_mode),
        .cmd_wr    (cmd_wr),
        .cmd_done  (cmd_done),
        .res_pa    (res_pa),
        .res_fault (res_fault),
        .res_is_acv(res_is_acv),
        .res_param (res_param),
        .res_tb_hit(res_tb_hit),
        .mem_req   (mem_req),
        .mem_wr    (mem_wr),
        .mem_addr  (mem_addr),
        .mem_wdata (mem_wdata),
        .mem_ack   (mem_ack),
        .mem_rdata (mem_rdata),
        .mem_err   (mem_err)
    );

`ifdef FORMAL
    logic [1:0] cyc;
    initial cyc = 2'd0;
    always_ff @(posedge clk) begin
        if (cyc != 2'd3) cyc <= cyc + 2'd1;
    end

    always_comb begin
        if (cyc == 2'd0) assume(!rst_n);
        else             assume(rst_n);
        assume(cmd_op <= 3'd4);
        assume(!mem_err);
        assume(p0br[1:0] == 2'b00 && p1br[1:0] == 2'b00 && sbr[1:0] == 2'b00);
    end

    always_ff @(posedge clk) begin
        if (cyc >= 2'd2) begin
            // Write M-bit update always sets bit 26
            if (mem_req && mem_wr) assert(mem_wdata[26]);
            // Alignment of PTE accesses
            if (mem_req) assert(mem_addr[1:0] == 2'b00);
            // Protocol: cmd_done never asserts with an active mem_req
            assert(!(cmd_done && mem_req));
        end
        if (cyc >= 2'd2 && $past(rst_n) && $past(cmd_valid && cmd_op == 3'd0 && !mapen)) begin
            // Cover bypass completion
            cover(cmd_done && !res_fault);
        end
        if (cyc >= 2'd2) begin
            cover(cmd_done && res_fault && res_is_acv && res_param[0]); // S1/len violation ACV
            cover(cmd_done && res_fault && !res_is_acv);                // TNV fault
            cover(cmd_done && !res_fault && mapen && res_tb_hit);       // TBCHK/hit path
            cover(mem_req && !mem_wr);                                  // PTE read walk
            cover(mem_req && mem_wr);                                   // M-bit writeback
            cover(cmd_done && !res_fault && mapen);                     // Mapped xlate success
        end
    end
`endif
endmodule
