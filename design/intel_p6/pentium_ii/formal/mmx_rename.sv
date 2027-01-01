// Compare a decoded register operation to the standalone retirement intent.
// The stack map is arbitrary, including after any number of FXCH operations.
module mmx_rename
    import p6_pkg::*, p6_ucode_pkg::*;
#(parameter int N = 4) (
    input fps_t fps,
    input logic [7:0] opcode, imm,
    input logic [2:0] rg, rm,
    output logic ok
);
    insn_t x;
    sys_t sys;
    always_comb begin
        sys = '0; sys.cs32 = 1; sys.limit[1] = '1;
        x = '0; x.v = 1; x.nla = 3; x.tb = 1; x.op = opcode;
        x.os = 1; x.as = 1; x.mod_bits = 3; x.rg = rg; x.rm = rm;
        x.imm[7:0] = imm;
    end
    uop_t [N-1:0] u;
    fps_t after;
    logic one, recognized, fp_we, gpr_we;
    logic [2:0] dst, n;
    logic [7:0] next_empty;
    p6_decode #(.N(N)) decoder (.x, .sys, .df(1'b0), .df_n(1'b0),
        .fps, .fps_n(after), .go_on(1'b0), .line(L_FAULT), .it('0), .u, .one, .n,
        .more(), .pass(), .next(), .br(), .direct(), .bt(), .tl(), .tl_ok());
    p2_mmx_exec reference (.opcode, .modrm({2'b11,rg,rm}), .imm,
        .mm('0), .gpr('0), .load_data('0), .em(1'b0), .ts(1'b0),
        .pending_mf(1'b0), .retire(1'b1), .status('0), .empty(fps.empty),
        .recognized, .fp_we, .gpr_we, .dst, .next_empty,
        .fault(), .mem_bytes(), .mem_store(), .store_we(), .write_data(), .next_status());
    always_comb begin
        ok = (u[0].op == X_MMX && u[0].port inside {P_0,P_1,P_01}) == recognized;
        if (recognized) begin
            ok &= one && n == 1 && u[0].first && u[0].last && u[0].fp_wait;
            ok &= !u[0].fault && !u[0].fp_record && u[0].fw == 0;
            ok &= after.top == 0 && after.map == fps.map && after.empty == next_empty;
            ok &= u[0].fps == after && u[0].d.v == (fp_we || gpr_we);
            // Check true dependencies as well as the lack of a false
            // dependence on an overwritten destination or shift count.
            case (opcode)
                8'h77: ok &= !u[0].a.v && !u[0].b.v;
                8'h71, 8'h72, 8'h73: begin
                    ok &= u[0].a.v && u[0].a.r == {2'b10,fps.map[rm]} && !u[0].b.v;
                    ok &= u[0].imm[16:8] == {1'b1,imm};
                end
                8'h6e: ok &= !u[0].a.v && u[0].b.v && u[0].b.r == {2'b00,rm} &&
                              u[0].b.sz == 2 && !u[0].b.hi;
                8'h6f: ok &= !u[0].a.v && u[0].b.v && u[0].b.r == {2'b10,fps.map[rm]};
                8'h7e, 8'h7f: ok &= !u[0].a.v && u[0].b.v && u[0].b.r == {2'b10,fps.map[rg]};
                default: ok &= u[0].a.v && u[0].a.r == {2'b10,fps.map[rg]} &&
                               u[0].b.v && u[0].b.r == {2'b10,fps.map[rm]};
            endcase
            if (fp_we) ok &= u[0].d.r == {2'b10,fps.map[dst]};
            if (gpr_we) ok &= u[0].d.r == {2'b00,dst} && u[0].d.sz == 2 && !u[0].d.hi;
        end
    end
endmodule
