`timescale 1ns/1ps
module tb_top_a;
    logic clk = 0;
    logic rst_n = 0, cs_n = 1, ior_n = 1, iow_n = 1;
    logic [3:0] reg_addr = 0, dreq = 0;
    logic [7:0] data_i, data_o, cpu_data = 0;
    logic data_oe, hrq, hlda = 0, ready = 1, eop_n = 1, eop_out_n;
    logic [3:0] dack;
    logic [15:0] dma_addr;
    logic addr_oe, adstb, aen, memr_n, memw_n, dma_ior_n, dma_iow_n;
    logic transfer_valid;
    logic [1:0] transfer_channel;
    amd_am9517 #(.REV_A(1'b1)) dut (.reset_i(!rst_n), .*);
    always #5 clk = ~clk;

    logic [7:0] memory [0:65535];
    int checks = 0, xfers = 0, tcs = 0;
    bit auto_hlda = 0;

    always_comb begin
        data_i = cpu_data;
        if (aen && !memr_n) data_i = memory[dma_addr];
    end

    always @(posedge clk) begin
        if (rst_n && transfer_valid) begin
            xfers++;
            if (!eop_out_n) tcs++;
        end
        if (auto_hlda) hlda <= hrq;
    end

    task automatic check(input bit condition, input string label_text);
        checks++;
        if (!condition) $fatal(1, "Am9517A check failed: %s at %0t", label_text, $time);
    endtask

    task automatic tick(input int n = 1);
        repeat (n) begin @(posedge clk); #1; end
    endtask

    task automatic reset_chip;
        @(negedge clk);
        rst_n = 0; cs_n = 1; ior_n = 1; iow_n = 1;
        dreq = 0; hlda = 0; ready = 1; eop_n = 1; cpu_data = 0;
        auto_hlda = 0; xfers = 0; tcs = 0;
        tick(2);
        @(negedge clk); rst_n = 1;
        tick();
    endtask

    task automatic wr(input logic [3:0] offset, input logic [7:0] value, input int width = 1);
        @(negedge clk);
        reg_addr = offset; cpu_data = value; cs_n = 0; iow_n = 0; ior_n = 1;
        tick(width);
        @(negedge clk); cs_n = 1; iow_n = 1;
        tick();
    endtask

    task automatic rd(input logic [3:0] offset, input logic [7:0] expected, input int width = 1);
        @(negedge clk);
        reg_addr = offset; cs_n = 0; ior_n = 0; iow_n = 1;
        #1; check(data_oe && data_o == expected,
                  $sformatf("register %h expected %h actual %h", offset, expected, data_o));
        tick(width);
        @(negedge clk); cs_n = 1; ior_n = 1;
        tick();
    endtask

    task automatic word_write(input logic [3:0] offset, input logic [15:0] value);
        wr(12, 0); wr(offset, value[7:0]); wr(offset, value[15:8]);
    endtask

    task automatic word_read(input logic [3:0] offset, input logic [15:0] expected);
        wr(12, 0); rd(offset, expected[7:0]); rd(offset, expected[15:8]);
    endtask

    task automatic program_channel(input int ch, input logic [15:0] address,
                                   input logic [15:0] count, input logic [7:0] mode);
        word_write(4'(2*ch), address); word_write(4'(2*ch+1), count);
        wr(11, (mode & 8'hfc) | 8'(ch));
    endtask

    initial begin
        for (int i = 0; i < 65536; i++) memory[i] = 8'(i);
        reset_chip();

        $display("Am9517A status bits 7:4 reflect normalized DREQ inputs (masked and disabled)");
        program_channel(1, 16'h0200, 0, 8'h88);
        wr(15, 8'h0f); // mask all
        dreq = 4'b0010; // DREQ1 asserted
        tick(2);
        rd(8, 8'h20); // masked hardware DREQ1 still reported in status bit 5
        wr(13, 8'h00); // master clear
        program_channel(1, 16'h0200, 0, 8'h88);
        wr(15, 8'h0f);
        wr(8, 8'h04); // controller disabled
        wr(10, 8'h01); // unmask ch1
        tick(2);
        rd(8, 8'h20); // controller disabled still reports DREQ1
        check(!hrq, "controller disabled inhibits HREQ");

        $display("Am9517A software request does not set status bits 7:4");
        reset_chip();
        program_channel(0, 16'h0100, 0, 8'h88);
        wr(10, 8'h00);
        dreq = 4'b0000;
        wr(9, 8'h04); // software request for channel 0
        tick(2);
        rd(8, 8'h00); // status bits 7:4 reflect DREQ inputs only
        wr(9, 8'h00);

        $display("Am9517A demand mode + autoinitialize requires active-going DREQ edge");
        reset_chip();
        program_channel(3, 16'h0400, 16'h0001, 8'h14); // demand, autoinit, write
        wr(10, 8'h03); // unmask ch3
        dreq = 4'b1000;
        auto_hlda = 1;
        tick(200);
        check(xfers == 2 && tcs == 1,
              $sformatf("demand+autoinit held DREQ expected 2 xfers/1 TC, got %0d/%0d", xfers, tcs));
        check(!hrq, "demand+autoinit does not re-raise HREQ while DREQ stays active");
        // Release DREQ and re-assert to provide active-going edge.
        @(negedge clk); dreq = 4'b0000;
        tick(2);
        @(negedge clk); dreq = 4'b1000;
        tick(40);
        check(xfers == 4 && tcs == 2,
              $sformatf("demand+autoinit after new edge expected 4 xfers/2 TCs, got %0d/%0d", xfers, tcs));
        auto_hlda = 0; hlda = 0; dreq = 4'b0000; tick(2);

        $display("Am9517A multi-clock CPU IOW/IOR strobes act once per strobe");
        for (int w = 1; w <= 3; w++) begin
            reset_chip();
            wr(12, 0); wr(0, 8'h34, w); wr(0, 8'h12, w);
            word_read(0, 16'h1234);
        end
        reset_chip();
        wr(12, 0); wr(0, 8'h34); wr(0, 8'h12); wr(12, 0);
        rd(0, 8'h34, 2); rd(0, 8'h12, 2);

        $display("Am9517A word count N-1 and FFFFh after TC");
        reset_chip();
        program_channel(2, 16'h0f00, 16'h0003, 8'h88);
        wr(10, 8'h02);
        dreq = 4'b0100;
        auto_hlda = 1;
        tick(60);
        auto_hlda = 0; hlda = 0; dreq = 4'b0000; tick(2);
        check(xfers == 4 && tcs == 1, "count 0003h gives 4 transfers and 1 TC");
        word_read(5, 16'hffff);

        $display("Am9517A register E write remains illegal (no clear-mask command)");
        reset_chip();
        wr(15, 8'h0f); // mask all
        dreq = 4'b0001;
        tick(2);
        wr(14, 8'h00); // illegal in both DS79 Figure 13 and DS80 Figure 4
        tick(2);
        check(!hrq, "illegal E write does not clear masks to enable request");

        $display("Am9517A TEST PASSED checks=%0d", checks);
        $finish;
    end

    initial begin
        #500000;
        $fatal(1, "Am9517A regression timeout");
    end
endmodule
