// Length of the instruction that would start at the first byte given, with at
// most one prefix (stage IFU2). One of these stands at every byte of a packet
// (FOG 6.3). `os` and `as` are the sizes without that prefix.
module p6_len
    import p6_pkg::*;
(
    input  logic [4:0][7:0] b,
    input  logic            d32,                 // default size of the code segment
    input  logic            os_i, as_i,
    output len_t            x
);
    logic       m, im8, imz, os, as, tb;
    logic [1:0] mod;
    logic [2:0] dsz, isz, rm;
    logic [3:0][7:0] o;                          // from the opcode
    /* verilator lint_off UNUSEDSIGNAL */
    logic [1:0][7:0] r;                          // from ModR/M
    logic [7:0] mr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0] op;
    function automatic logic pre(input logic [7:0] c);
        return c inside {8'h26, 8'h2e, 8'h36, 8'h3e, [8'h64:8'h67], 8'hf0, 8'hf2, 8'hf3};
    endfunction
    always_comb begin
        logic moffs, f6, mem;
        x = '0; x.p = pre(b[0]); x.more = x.p && pre(b[1]);
        os = b[0] == 8'h66 ? !d32 : os_i;
        as = b[0] == 8'h67 ? !d32 : as_i;
        o = x.p ? b[4:1] : b[3:0];
        tb = o[0] == 8'h0f;
        op = tb ? o[1] : o[0];
        r = tb ? o[3:2] : o[2:1];
        mr = r[0]; mod = mr[7:6]; rm = mr[2:0];

        // ModR/M and immediates by opcode (V2 appendix A)
        m = 0; im8 = 0; imz = 0; moffs = 0;
        f6 = op[7:1] == 7'h7b && mr[5:4] == 0;
        if (!tb) begin
            if (op < 8'h40) begin m = !op[2]; im8 = op[2:0] == 4; imz = op[2:0] == 5; end
            else case (op) inside
                8'h62, 8'h63: m = 1;
                8'h68: imz = 1;
                8'h69: begin m = 1; imz = 1; end
                8'h6a: im8 = 1;
                8'h6b: begin m = 1; im8 = 1; end
                [8'h70:8'h7f]: im8 = 1;
                8'h80, 8'h82, 8'h83: begin m = 1; im8 = 1; end
                8'h81: begin m = 1; imz = 1; end
                [8'h84:8'h8f]: m = 1;
                8'h9a, 8'hea: imz = 1;
                [8'ha0:8'ha3]: moffs = 1;
                8'ha8: im8 = 1;
                8'ha9: imz = 1;
                [8'hb0:8'hb7]: im8 = 1;
                [8'hb8:8'hbf]: imz = 1;
                8'hc0, 8'hc1, 8'hc6: begin m = 1; im8 = 1; end
                8'hc4, 8'hc5, [8'hd0:8'hd3], [8'hd8:8'hdf], 8'hfe, 8'hff: m = 1;
                8'hc7: begin m = 1; imz = 1; end
                8'hcd, 8'hd4, 8'hd5, [8'he0:8'he7], 8'heb: im8 = 1;
                8'he8, 8'he9: imz = 1;
                8'hf6: begin m = 1; im8 = f6; end
                8'hf7: begin m = 1; imz = f6; end
                default: ;
            endcase
        end else case (op) inside
            [8'h00:8'h03], 8'h0d, [8'h10:8'h2f], [8'h40:8'h6f], [8'h74:8'h76], [8'h78:8'h7f], [8'h90:8'h9f], 8'ha3, 8'ha5, 8'hab, [8'had:8'hb9],
                [8'hbb:8'hc7], [8'hd0:8'hff]: m = 1;
            [8'h70:8'h73], 8'ha4, 8'hac, 8'hba: begin m = 1; im8 = 1; end
            [8'h80:8'h8f]: imz = 1;
            default: ;
        endcase

        mem = m && mod != 3; dsz = 0;
        if (moffs) dsz = as ? 3'd4 : 3'd2;
        else if (mem && as) begin
            dsz = mod == 1 ? 3'd1 : mod == 2 ? 3'd4 : 3'd0;
            if (mod == 0 && (rm == 4 ? r[1][2:0] == 5 : rm == 5)) dsz = 4;
        end else if (mem) begin
            dsz = mod == 1 ? 3'd1 : mod == 2 ? 3'd2 : 3'd0;
            if (mod == 0 && rm == 6) dsz = 2;
        end
        isz = im8 ? 3'd1 : imz ? (os ? 3'd4 : 3'd2) : 3'd0;
        if (!tb) case (op)
            8'hc2, 8'hca: isz = 2;
            8'hc8: isz = 3;
            8'h9a, 8'hea: isz = os ? 3'd6 : 3'd4;
            default: ;
        endcase
        x.os = os; x.as = as; x.tb = tb; x.m = m; x.moffs = moffs; x.im8 = im8; x.dsz = dsz;
        x.len = 4'(x.p) + 4'd1 + 4'(tb) + 4'(m) + 4'(mem && as && rm == 4) + 4'(dsz) + 4'(isz);
    end
endmodule
