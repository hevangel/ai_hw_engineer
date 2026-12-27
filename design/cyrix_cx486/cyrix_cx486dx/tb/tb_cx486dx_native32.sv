// Cx486DX pin-level boot: reset fetch, Halt special cycle and reset EDX.
module tb_cx486dx_native32;
    logic clk = 0, rst_n = 0;
    logic hlda, breq, bus_oe, addr_oe, ads_n, blast_n, plock_n, lock_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o, dp_oe, pchk_n, d_oe, ferr_n;
    logic retire, halted, shutdown;
    logic [31:2] a_o;
    logic [3:0] be_n, dp_o, dp_i;
    logic [31:0] d_o, d_i;
    logic [1791:0] debug_state;

    cyrix_cx486dx_native32 dut (
        .intr(1'b0), .nmi(1'b0), .ignne_n(1'b1), .a20m_n(1'b1), .flush_n(1'b1),
        .snoop_valid(1'b0), .snoop_addr(28'b0), .ken_n(1'b1), .bs8_n(1'b1), .bs16_n(1'b1),
        .ready_n(1'b0), .brdy_n(1'b1), .hold(1'b0), .ahold(1'b0), .eads_n(1'b1),
        .a_i(28'b0), .boff_n(1'b1), .*);

    always_comb begin
        case (a_o)
            30'h3fff_fffc: d_i = 32'h0000_00ea;
            30'h3fff_fffd: d_i = 32'h0000_00f0;
            30'h0003_c000: d_i = 32'h0000_00f4;
            default: d_i = '0;
        endcase
        dp_i = {^d_i[31:24], ^d_i[23:16], ^d_i[15:8], ^d_i[7:0]};
    end

    initial begin
        bit saw_fetch, saw_halt_cycle;
        saw_fetch = 0;
        saw_halt_cycle = 0;
        repeat (2) begin #1 clk = 1; #1 clk = 0; end
        rst_n = 1;
        for (int i = 0; i < 200 && !halted; i++) begin
            #1;
            if (!ads_n) begin
                if (!saw_fetch) begin
                    assert (a_o == 30'h3fff_fffc && pcd_o && mio_o && !dc_o)
                        else $fatal(1, "wrong reset fetch");
                    saw_fetch = 1;
                end
                if (!mio_o && !dc_o && wr_o && be_n == 4'b1011) saw_halt_cycle = 1;
            end
            #1 clk = 1;
            #1 clk = 0;
            assert (!shutdown && ferr_n && pchk_n) else $fatal(1, "unexpected package error");
        end
        assert (saw_fetch && saw_halt_cycle && halted && debug_state[2*32 +: 32] == 32'h41a)
            else $fatal(1, "Cx486DX package did not halt with the reset EDX value");
        $display("PASS: Cx486DX pin-level boot");
        $finish;
    end
endmodule
