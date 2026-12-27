module tb_bus32;
    logic clk = 0;
    logic rst_n = 0;
    logic mem_valid = 0;
    logic mem_fill_first = 0;
    logic mem_fill_follow = 0;
    logic mem_fill_last = 0;
    logic [31:2] mem_addr = 'h100;
    logic [3:0] mem_be = '1;
    logic [31:0] mem_wdata = 32'h12345678;
    logic mem_write = 0;
    logic mem_io = 0;
    logic mem_fetch = 1;
    logic mem_locked = 0;
    logic mem_inta = 0;
    logic mem_special = 0;
    logic mem_pcd = 0;
    logic mem_pwt = 0;
    logic mem_ready, mem_cacheable;
    logic [31:0] mem_rdata;
    logic ken_n = 1;
    logic bs8_n = 1;
    logic bs16_n = 1;
    logic ready_n = 1;
    logic brdy_n = 1;
    logic hold = 0;
    logic ahold = 0;
    logic boff_n = 1;
    logic [31:0] d_i = 32'h44332211;
    logic [3:0] dp_i = 0, dp_o;
    logic dp_oe, pchk_n;
    logic hlda, breq, bus_oe, addr_oe, ads_n, blast_n, plock_n, lock_n;
    logic [31:2] a_o;
    logic [3:0] be_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o;
    logic [31:0] d_o;
    logic d_oe;

    i486_reference_bus32 dut (.*);

    task automatic tick;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic status(input logic ads, input logic blast,
                          input logic ack, input logic cacheable);
        #1;
        if (dut.pin_ready)
            assert (plock_n == !blast_n) else $fatal(1, "wrong PLOCK on data edge");
        assert ({ads_n, blast_n, mem_ready, mem_cacheable} == {ads, blast, ack, cacheable})
            else $fatal(1, "ADS#/BLAST#/ack/KEN %b%b%b%b vs %b%b%b%b",
                        ads_n, blast_n, mem_ready, mem_cacheable, ads, blast, ack, cacheable);
    endtask

    initial begin
        tick();
        rst_n = 1;

        // First word is cacheable. RDY wins when RDY and BRDY arrive together.
        mem_valid = 1;
        mem_fill_first = 1;
        tick();
        status(0, 1, 0, 0);
        assert (a_o == 'h100 && be_n == 4'b0000 && mio_o && !dc_o && !wr_o && !d_oe);
        ken_n = 0;
        tick();
        status(1, 1, 0, 1);
        ready_n = 0;
        brdy_n = 0;
        ken_n = 1;
        status(1, 1, 1, 1);
        assert (mem_rdata == d_i);
        hold = 1;
        tick();

        // The second word gets a fresh ADS. BRDY then continues without ADS.
        mem_fill_first = 0;
        mem_fill_follow = 1;
        mem_addr = 'h101;
        ready_n = 1;
        brdy_n = 1;
        status(0, 1, 0, 0);
        assert (!hlda && a_o == 'h101);
        tick();
        status(1, 1, 0, 0);
        brdy_n = 0;
        status(1, 1, 1, 0);
        tick();

        mem_addr = 'h102;
        status(1, 1, 1, 0);
        ken_n = 0;
        tick();

        mem_addr = 'h103;
        mem_fill_last = 1;
        status(1, 0, 1, 1);
        assert (!hlda);
        tick();
        mem_valid = 0;
        mem_fill_follow = 0;
        mem_fill_last = 0;
        brdy_n = 1;
        ken_n = 1;
        tick();
        assert (hlda && !bus_oe && !d_oe && ads_n);
        hold = 0;
        tick();

        // Locked write drives byte enables and cannot yield to HOLD.
        mem_locked = 1;
        mem_write = 1;
        mem_fetch = 0;
        mem_be = 4'b0101;
        mem_pcd = 1;
        mem_pwt = 1;
        mem_valid = 1;
        hold = 1;
        tick();
        status(0, 1, 0, 0);
        assert (bus_oe && !hlda && !lock_n && wr_o && dc_o && mio_o &&
                d_oe && d_o == mem_wdata && be_n == 4'b1010 && pcd_o && pwt_o);
        tick();
        status(1, 0, 0, 0);
        ready_n = 0;
        status(1, 0, 1, 0);
        tick();
        mem_valid = 0;
        mem_locked = 0;
        tick();
        assert (hlda && !bus_oe);
        hold = 0;
        ready_n = 1;
        tick();

        // A word at lanes 1–3 starts as an 8-bit cycle. Both size pins
        // low must select byte mode. The slave switches to 16 bits on beat 2.
        mem_valid = 1;
        mem_write = 0;
        mem_be = 4'b1110;
        bs8_n = 0;
        bs16_n = 0;
        tick();
        status(0, 1, 0, 0);
        assert (be_n == 4'b0001);
        tick();
        ready_n = 0;
        d_i = 32'hdead_22ff;
        dp_i = 4'b1101; // Bad parity only on unaccepted lanes.
        status(1, 1, 0, 0);
        bs8_n = 1;
        tick();
        ready_n = 1;
        status(0, 1, 0, 0);
        assert (be_n == 4'b0011 && a_o == mem_addr && pchk_n);
        tick();
        // Back off on the same edge as RDY. The narrow half already
        // accepted stays latched, while this half restarts with a fresh ADS.
        ready_n = 0;
        boff_n = 0;
        d_i = 32'hffff_0000;
        dp_i = 4'b1100;
        status(1, 0, 0, 0);
        tick();
        assert (!bus_oe && !d_oe && !hlda && breq && ads_n && pchk_n);
        tick();
        boff_n = 1;
        ready_n = 1;
        tick();
        status(0, 1, 0, 0);
        assert (be_n == 4'b0011 && a_o == mem_addr);
        tick();
        ready_n = 0;
        d_i = 32'h4433_ffff;
        dp_i = 4'b0100; // Accepted lane 2 reports bad parity.
        status(1, 0, 1, 0);
        assert (mem_rdata[31:8] == 24'h443322) else $fatal(1, "wrong mixed-width read");
        tick();
        ready_n = 1;
        assert (!pchk_n);

        // Writes stay on their original lanes. BRDY skips a second ADS.
        mem_be = '1;
        mem_write = 1;
        tick();
        status(0, 1, 0, 0);
        tick();
        brdy_n = 0;
        status(1, 1, 0, 0);
        assert (d_o == 32'h12345678 && be_n == 0 && d_oe);
        assert (dp_o == 4'b0100 && dp_oe && pchk_n);
        tick();
        status(1, 0, 1, 0);
        assert (d_o == 32'h12345678 && be_n == 4'b0011 && d_oe);
        tick();
        brdy_n = 1;

        // KEN on the first read beat expands the operand to a complete word.
        // Deasserting KEN halfway through that word does not cancel the fill.
        mem_write = 0;
        mem_fill_first = 1;
        mem_be = 4'b0100;
        ken_n = 0;
        tick();
        status(0, 1, 0, 1);
        assert (be_n == 4'b1011);
        tick();
        d_i = 32'hdead_beef;
        ken_n = 1;
        brdy_n = 0;
        status(1, 1, 0, 1);
        tick();
        assert (be_n == 4'b0011);
        d_i = 32'hcafe_dead;
        status(1, 1, 1, 1);
        assert (mem_rdata == 32'hcafebeef);
        tick();

        // The last word uses KEN from its final subcycle.
        mem_fill_first = 0;
        mem_fill_follow = 1;
        mem_fill_last = 1;
        mem_be = '1;
        ken_n = 0;
        d_i = 32'hffff_5678;
        status(1, 1, 0, 0);
        tick();
        d_i = 32'h1234_ffff;
        status(1, 0, 1, 1);
        assert (mem_rdata == 32'h12345678);
        tick();
        mem_fill_follow = 0;
        mem_fill_last = 0;
        ken_n = 1;
        bs16_n = 1;
        brdy_n = 1;
        mem_write = 1;
        mem_valid = 0;
        tick();

        // Special cycles carry active-low byte encoding and no data drive.
        mem_valid = 1;
        mem_special = 1;
        mem_io = 1;
        mem_be = 4'b0010;
        tick();
        status(0, 1, 0, 0);
        assert (!mio_o && !dc_o && wr_o && be_n == 4'b1101 && !d_oe);
        tick();
        ready_n = 0;
        tick();
        ready_n = 1;

        // AHOLD floats addresses only. The current data phase completes,
        // while a second non-burst word waits to drive its address.
        mem_special = 0;
        mem_io = 0;
        mem_write = 0;
        mem_be = '1;
        bs16_n = 0;
        tick();
        status(0, 1, 0, 0);
        ahold = 1;
        tick();
        assert (!addr_oe && bus_oe && !hlda);
        ready_n = 0;
        d_i = 32'hffff_8765;
        status(1, 1, 0, 0);
        tick();
        status(1, 1, 0, 0);
        assert (!addr_oe && bus_oe && breq);
        tick();
        ahold = 0;
        ready_n = 1;
        tick();
        status(0, 1, 0, 0);
        assert (addr_oe && be_n == 4'b0011);
        tick();
        ready_n = 0;
        d_i = 32'h4321_ffff;
        status(1, 0, 1, 0);
        assert (mem_rdata == 32'h43218765);
        tick();
        ready_n = 1;
        bs16_n = 1;

        // INTA is a locked pair with four idle clocks. The first
        // acknowledgement ignores data and cannot complete the CPU request.
        mem_inta = 1;
        tick();
        status(0, 1, 0, 0);
        assert (a_o == 1 && be_n == 4'b1110 && !mio_o && !dc_o && !wr_o && !lock_n);
        tick();
        hold = 1;
        ready_n = 0;
        d_i = 32'hffff_ff23;
        status(1, 0, 0, 0);
        tick();
        ready_n = 1;
        repeat (4) begin
            status(1, 1, 0, 0);
            assert (!lock_n && !hlda);
            tick();
        end
        status(0, 1, 0, 0);
        assert (a_o == 0 && be_n == 4'b1110 && !lock_n);
        tick();
        brdy_n = 0;
        d_i = 32'hffff_ff40;
        status(1, 0, 1, 0);
        assert (mem_rdata[7:0] == 8'h40);
        tick();
        mem_valid = 0;
        mem_inta = 0;
        brdy_n = 1;
        tick();
        assert (hlda && !bus_oe && !addr_oe);
        $display("PASS: native 32/16/8-bit ADS, BLAST, KEN, READY/BRDY, HOLD, LOCK, BOFF, AHOLD, INTA, parity and PLOCK");
        $finish;
    end
endmodule
