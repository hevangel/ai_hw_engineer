module tb_irq;
    logic clk = 0;
    logic rst_n = 0;
    logic intr = 0;
    logic nmi = 0;
    logic ignne_n = 1;
    logic a20m_n = 1;
    logic ferr_n;
    logic flush_n = 1;
    logic snoop_valid = 0;
    logic [31:4] snoop_addr = 0;
    logic ken_n;
    logic bs8_n = 1;
    logic bs16_n = 1;
    logic ready_n;
    logic brdy_n = 1;
    logic hold = 0;
    logic ahold = 0;
    logic eads_n = 1;
    logic [31:4] a_i = 0;
    logic boff_n = 1;
    logic [31:0] d_i;
    logic [3:0] dp_i, dp_o;
    logic dp_oe, pchk_n;
    logic hlda, breq, bus_oe, addr_oe, ads_n, blast_n, plock_n, lock_n;
    logic [31:2] a_o;
    logic [3:0] be_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o;
    logic [31:0] d_o;
    logic d_oe;
    logic retire, halted, shutdown;
    logic [1791:0] debug_state;

    logic [7:0] rom [128];
    logic [7:0] ram [512];
    logic data_pending, inta;
    int inta_cycles, line_reads;
    logic [31:0] external_line;
    int retired = 0;
    localparam int INSTRUCTIONS = 13;
    logic [31:0] expected_ip [INSTRUCTIONS] = '{0, 3, 4, 5, 'h40, 'h43, 5, 8, 'he, 'h11, 'h14, 'h18, 'h19};

    i486_reference_native32 dut (.*);

    for (genvar lane = 0; lane < 4; lane++) begin : parity_lane
        assign dp_i[lane] = ^d_i[8 * lane +: 8];
        always_ff @(posedge clk)
            if (rst_n && dp_oe)
                assert (dp_o[lane] == (^d_o[8 * lane +: 8]))
                    else $fatal(1, "invalid write parity");
    end

    assign inta = !mio_o && !dc_o && !wr_o;
    assign ready_n = !data_pending;
    assign ken_n = !(mio_o && dc_o && !wr_o && a_o[31:4] == 28'h14);
    always_comb begin
        if (inta)
            d_i = a_o[2] ? 32'h0000_0023 : 32'h0000_0040;
        else case (a_o)
            30'h3fff_fffc: d_i = 32'h0000_00ea;
            30'h3fff_fffd: d_i = 32'h0000_00f0;
            30'h0000_0050: d_i = external_line;
            30'h0000_0040: d_i = 32'hf000_0040; // IVT entry 0x40
            default: begin
                d_i = '0;
                if (a_o[31:7] == 25'h1e00)
                    for (int lane = 0; lane < 4; lane++)
                        d_i[8 * lane +: 8] = rom[{a_o[6:2], 2'(lane)}];
                if (a_o[31:9] == 0)
                    for (int lane = 0; lane < 4; lane++)
                        d_i[8 * lane +: 8] = ram[{a_o[8:2], 2'(lane)}];
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data_pending <= 0;
            inta_cycles <= 0;
            line_reads <= 0;
            external_line <= 32'h1122_3344;
        end else begin
            data_pending <= !ads_n;
            if (!eads_n)
                external_line <= 32'haabb_ccdd;
            if (!ready_n) begin
                assert (breq && bus_oe && !hlda && (!ken_n || !blast_n) && plock_n == !blast_n &&
                        pcd_o == debug_state[34*32+30] && !pwt_o)
                    else $fatal(1, "wrong pin state at the acknowledged data edge");
                if (inta) begin
                    assert (!lock_n && be_n == 4'b1110 && !d_oe &&
                            a_o == (inta_cycles == 0 ? 30'd1 : 30'd0) && inta_cycles < 2)
                        else $fatal(1, "incorrect interrupt acknowledge");
                    inta_cycles <= inta_cycles + 1;
                end
                if (!wr_o && mio_o && a_o == 30'h50)
                    line_reads <= line_reads + 1;
                if (d_oe && a_o[31:9] == 0)
                    for (int lane = 0; lane < 4; lane++)
                        if (!be_n[lane])
                            ram[{a_o[8:2], 2'(lane)}] <= d_o[8 * lane +: 8];
            end
        end
    end

    function automatic logic [31:0] state_word(input int index);
        return debug_state[32 * index +: 32];
    endfunction

    initial begin
        string image_path;
        assert ($value$plusargs("rom=%s", image_path)) else $fatal(1, "missing program path");
        $readmemh(image_path, rom);
        #1 clk = 1;
        #1 clk = 0;
        rst_n = 1;

        for (int cycle = 0; cycle < 2000 && !halted; cycle++) begin
            #1 clk = 1;
            #1 clk = 0;
            assert (!shutdown && ferr_n && pchk_n) else $fatal(1, "unexpected shutdown or FERR");
            if (retire) begin
                assert (retired < INSTRUCTIONS && state_word(8) == expected_ip[retired])
                    else $fatal(1, "wrong interrupt-path IP %08x at retirement %0d", state_word(8), retired);
                if (retired == 1)
                    intr = 1;
                if (state_word(8) == 'h14) begin
                    assert ((state_word(0) & 32'hffff) == 32'h3344)
                        else $fatal(1, "first cache read");
                    ahold = 1;
                end
                retired++;
            end
            if (!eads_n) begin
                eads_n = 1;
                ahold = 0;
            end else if (ahold && !addr_oe) begin
                a_i = 28'h14;
                eads_n = 0;
            end
            if (inta_cycles == 2)
                intr = 0;
        end

        assert (halted && retired == INSTRUCTIONS && inta_cycles == 2 &&
                state_word(3) == 32'h1234 && state_word(4) == 32'h1f0)
            else $fatal(1, "interrupt handler did not return to HLT");
        assert ({ram['h1eb], ram['h1ea]} == 16'h0005 &&
                {ram['h1ed], ram['h1ec]} == 16'hf000 && ram['h1ef][1])
            else $fatal(1, "incorrect interrupt stack frame");
        assert (state_word(1) == 32'hccdd && line_reads == 2)
            else $fatal(1, "EADS did not invalidate the cached line");
        $display("PASS: i486 hardware IRQ frame, IRET return, and AHOLD/EADS cache invalidation");
        $finish;
    end
endmodule
