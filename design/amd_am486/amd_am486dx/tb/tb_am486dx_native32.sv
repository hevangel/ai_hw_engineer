module tb_am486dx_native32;
    logic clk = 0, reset = 1, por_n = 0;
    logic tck = 0, tms = 1, tdi = 0, tdo, tdo_oe;
    logic booting = 0;
    logic misc_oe, hlda, breq, bus_oe, addr_oe, ads_n, blast_n, plock_n, lock_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o, dp_oe, pchk_n, d_oe, ferr_n;
    logic retire, halted, shutdown;
    logic [31:2] a_o;
    logic [3:0] be_n, dp_o, dp_i;
    logic [31:0] d_o, d_i;
    logic [1791:0] unused_debug_state;
    logic [103:0] unused_scan_out, preload;
    localparam logic [31:2] INPUT_ADDRESS = 30'h1234_5678;
    localparam logic [31:0] INPUT_DATA = 32'ha7c3_9e25;

    amd_am486dx_native32 dut (
        .intr(1'b0), .nmi(1'b0), .ignne_n(1'b1), .a20m_n(1'b1),
        .flush_n(1'b1), .ken_n(1'b1), .bs8_n(1'b1), .bs16_n(1'b1),
        .ready_n(!booting), .brdy_n(1'b1), .hold(1'b0), .ahold(1'b0),
        .eads_n(1'b1), .a_i(INPUT_ADDRESS), .boff_n(1'b1),
        .debug_state(unused_debug_state), .*
    );

    always_comb begin
        d_i = INPUT_DATA;
        if (booting) begin
            case (a_o)
                30'h3fff_fffc: d_i = 32'h0000_00ea;
                30'h3fff_fffd: d_i = 32'h0000_00f0;
                30'h0003_c000: d_i = 32'h0000_00f4;
                default: d_i = '0;
            endcase
        end
        dp_i = {^d_i[31:24], ^d_i[23:16], ^d_i[15:8], ^d_i[7:0]};
    end

    task automatic jtag_clock(input bit mode, input bit data);
        tms = mode;
        tdi = data;
        #1 tck = 1;
        #1 tck = 0;
        #1;
    endtask

    task automatic select_ir(input logic [3:0] opcode);
        jtag_clock(1, 0);
        jtag_clock(1, 0);
        jtag_clock(0, 0);
        jtag_clock(0, 0);
        for (int i = 0; i < 4; i++) begin
            assert (tdo_oe && tdo == (i == 0))
                else $fatal(1, "capture IR bit %0d did not match 0001", i);
            jtag_clock(i == 3, opcode[i]);
        end
        jtag_clock(1, 0);
        jtag_clock(0, 0);
        assert (!tdo_oe) else $fatal(1, "TDO driven in idle");
    endtask

    task automatic scan_dr(input int length, input logic [103:0] data,
                           output logic [103:0] reply, input bit pause_scan = 0);
        reply = '0;
        jtag_clock(1, 0);
        jtag_clock(0, 0);
        jtag_clock(0, 0);
        for (int i = 0; i < length; i++) begin
            assert (tdo_oe) else $fatal(1, "TDO floated during shift");
            reply[i] = tdo;
            jtag_clock(i == length - 1 || (pause_scan && i == 10), data[i]);
            if (pause_scan && i == 10) begin
                jtag_clock(0, 0);
                jtag_clock(0, 0);
                assert (!tdo_oe) else $fatal(1, "TDO driven in pause");
                jtag_clock(1, 0);
                jtag_clock(0, 0);
            end
        end
        jtag_clock(1, 0);
        jtag_clock(0, 0);
        assert (!tdo_oe) else $fatal(1, "TDO driven after DR scan");
    endtask

    task automatic cpu_clock;
        #1 clk = 1;
        #1 clk = 0;
        #1;
    endtask

    initial begin
        bit saw_fetch, saw_halt_cycle, saw_halt_retire;
        saw_fetch = 0;
        saw_halt_cycle = 0;
        saw_halt_retire = 0;
        cpu_clock();
        por_n = 1;
        repeat (5) jtag_clock(1, 0);
        jtag_clock(0, 0);

        scan_dr(32, '1, unused_scan_out, 1);
        assert (unused_scan_out[31:0] == 32'h0041_1013)
            else $fatal(1, "wrong Bx default IDCODE %08x", unused_scan_out[31:0]);
        scan_dr(32, '0, unused_scan_out);
        assert (unused_scan_out[31:0] == 32'h0041_1013)
            else $fatal(1, "IDCODE data was writable");

        select_ir(4'hf);
        scan_dr(4, 104'b0011, unused_scan_out);
        assert (unused_scan_out[3:0] == 4'b0110) else $fatal(1, "BYPASS is not a one-bit path");
        select_ir(4'h3);
        scan_dr(4, '1, unused_scan_out);
        assert (unused_scan_out[3:0] == 0) else $fatal(1, "private instruction drove nonzero data");
        select_ir(4'h8);
        scan_dr(1, '0, unused_scan_out);
        assert (unused_scan_out[0]) else $fatal(1, "unimplemented BIST reported pass");

        // Boundary offsets are transcribed independently from manual §8.5.5.
        preload = '0;
        preload[3:0] = 4'h3;
        preload[30:5] = 26'h3217_abc;
        preload[39:32] = 8'h5a;
        preload[48:41] = 8'h69;
        preload[57:50] = 8'h96;
        preload[66:59] = 8'ha5;
        {preload[58], preload[49], preload[40], preload[31]} = 4'h9;
        {preload[79], preload[80], preload[81], preload[82]} = 4'h6;
        preload[98] = 1; // BLAST#
        preload[97] = 1; // PLOCK#
        preload[83] = 1; // BREQ
        preload[84] = 1; // W/R#
        preload[78] = 1; // M/IO#
        preload[76] = 1; // PWT
        preload[95] = 1; // PCHK#
        preload[68] = 1; // FERR#

        select_ir(4'h1);
        scan_dr(104, preload, unused_scan_out, 1);
        assert ({unused_scan_out[30:5], unused_scan_out[3:0]} == INPUT_ADDRESS && unused_scan_out[4] == 0 &&
                {unused_scan_out[66:59], unused_scan_out[57:50], unused_scan_out[48:41], unused_scan_out[39:32]} == INPUT_DATA &&
                {unused_scan_out[58], unused_scan_out[49], unused_scan_out[40], unused_scan_out[31]} == dp_i &&
                unused_scan_out[103:100] == 4'b1110 && unused_scan_out[72] && unused_scan_out[67])
            else $fatal(1, "SAMPLE captured the wrong pin values or scan order");
        assert (!addr_oe && !bus_oe && !d_oe && !dp_oe && misc_oe)
            else $fatal(1, "SAMPLE interfered with pins");

        select_ir(4'h0);
        assert (addr_oe && bus_oe && d_oe && dp_oe && misc_oe &&
                a_o == {preload[30:5], preload[3:0]} &&
                d_o == 32'ha596_695a && dp_o == 4'h9 && be_n == 4'h6 &&
                !ads_n && blast_n && plock_n && !lock_n && pchk_n && ferr_n &&
                mio_o && !dc_o && wr_o && !pcd_o && pwt_o && breq && !hlda)
            else $fatal(1, "EXTEST failed to drive preloaded pins");
        scan_dr(104, '1, unused_scan_out);
        assert ({unused_scan_out[30:5], unused_scan_out[3:0]} == {preload[30:5], preload[3:0]})
            else $fatal(1, "EXTEST did not capture the driven address");
        assert (!addr_oe && !bus_oe && !d_oe && !dp_oe && !misc_oe)
            else $fatal(1, "EXTEST control cells failed to release their pins");

        repeat (5) jtag_clock(1, 0);
        jtag_clock(0, 0);
        cpu_clock();
        booting = 1;
        reset = 0;
        for (int i = 0; i < 200 && !halted; i++) begin
            if (!ads_n) begin
                assert (addr_oe && bus_oe && breq && !d_oe && !hlda)
                    else $fatal(1, "wrong native pin enables");
                if (!saw_fetch) begin
                    assert (a_o == 30'h3fff_fffc && pcd_o && mio_o && !dc_o)
                        else $fatal(1, "wrong Am486DX reset fetch");
                    saw_fetch = 1;
                end
                if (!mio_o && !dc_o && wr_o && be_n == 4'b1011) saw_halt_cycle = 1;
            end
            cpu_clock();
            if (retire && unused_debug_state[8*32 +: 32] == 32'h1) saw_halt_retire = 1;
            assert (!shutdown && ferr_n && pchk_n) else $fatal(1, "unexpected package error");
        end
        assert (saw_fetch && saw_halt_cycle && saw_halt_retire && halted &&
                unused_debug_state[2*32 +: 32] == 32'h411 &&
                unused_debug_state[34*32 +: 32] == 32'h6000_0010)
            else $fatal(1, "Am486DX package did not retire HLT with Bx reset state");

        select_ir(4'hf);
        reset = 1;
        cpu_clock();
        scan_dr(4, 104'b0011, unused_scan_out);
        assert (unused_scan_out[3:0] == 4'b0110) else $fatal(1, "CPU RESET reset the TAP");
        $display("PASS: Am486DX native boot, Bx IDCODE, 104-cell SAMPLE/EXTEST, and TAP isolation");
        $finish;
    end
endmodule
