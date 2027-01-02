// Formal verification harness for SPARC V8 Appendix H Table H-6 permission matrix
// Exhaustively verifies all 64 (AT, ACC) pairs against an independent boolean formulation.
module rt620_rt625_formal_srmmu_perm (
    input logic       clk,
    input logic [2:0] at,
    input logic [2:0] acc
);
`include "rt620_rt625_defs.svh"

    logic [2:0] dut_ft;
    logic [2:0] ref_ft;

    // Independent boolean derivation from Table H-6:
    //   at[2]=is_write, at[1]=is_exec, at[0]=is_super
    //   acc=0:R, 1:RW, 2:RX, 3:RWX, 4:X, 5:R/RW, 6:none/RX, 7:none/RWX
    logic is_w, is_x, is_s;
    logic priv_ok, allow_r, allow_w, allow_x;

    always_comb begin
        dut_ft  = srmmu_check_perm(at, acc);
        is_w    = at[2];
        is_x    = at[1];
        is_s    = at[0];
        priv_ok = is_s || (acc < 3'd6);

        allow_r = (acc != 3'd4);
        allow_w = (acc == 3'd1) || (acc == 3'd3) || (is_s && (acc == 3'd5 || acc == 3'd7));
        allow_x = (acc == 3'd2) || (acc == 3'd3) || (acc == 3'd4) || (is_s && (acc == 3'd6 || acc == 3'd7));

        if (!priv_ok) begin
            ref_ft = 3'd3; // Privilege violation
        end else if (is_x && is_w) begin
            ref_ft = (allow_x && allow_w) ? 3'd0 : 3'd2;
        end else if (is_x) begin
            ref_ft = allow_x ? 3'd0 : 3'd2;
        end else if (is_w) begin
            ref_ft = allow_w ? 3'd0 : 3'd2;
        end else begin
            ref_ft = allow_r ? 3'd0 : 3'd2;
        end
    end

    always @(posedge clk) begin
        assert(dut_ft == ref_ft);
        cover(dut_ft == 3'd0);
        cover(dut_ft == 3'd2);
        cover(dut_ft == 3'd3);
        cover(at == 3'd5 && acc == 3'd5 && dut_ft == 3'd0); // super write to R/RW page
        cover(at == 3'd4 && acc == 3'd5 && dut_ft == 3'd2); // user write to R/RW page
    end
endmodule
