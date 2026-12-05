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
    logic ready_n = 1;
    logic brdy_n = 1;
    logic hold = 0;
    logic [31:0] d_i = 32'h44332211;
    logic hlda, bus_oe, ads_n, blast_n, lock_n;
    logic [31:2] a_o;
    logic [3:0] be_n;
    logic mio_o, dc_o, wr_o, pcd_o, pwt_o;
    logic [31:0] d_o;
    logic d_oe;

    intel_80486dx_bus32 dut (.*);

    task automatic tick;
        #1 clk = 1;
        #1 clk = 0;
    endtask

    task automatic status(input logic ads, input logic blast,
                          input logic ack, input logic cacheable);
        #1;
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

        // Special cycles carry active-low byte encoding and no data drive.
        mem_valid = 1;
        mem_special = 1;
        mem_io = 1;
        mem_be = 4'b0010;
        tick();
        status(0, 1, 0, 0);
        assert (!mio_o && !dc_o && wr_o && be_n == 4'b1101 && !d_oe);
        $display("PASS: native 32-bit ADS, BLAST, KEN, READY/BRDY, HOLD and LOCK");
        $finish;
    end
endmodule
