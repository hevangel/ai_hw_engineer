module tb_fetch;
    logic clk = 0, rst_n = 0, redirect = 0, fill_we = 0, fill_enable = 0;
    logic byte_ready = 0, brdy_n = 1, ken_n = 1;
    logic [31:0] target, byte_addr;
    logic [63:0] data_in;
    logic [31:3] addr;
    logic [7:0] be_n, byte_data;
    logic byte_valid, ads_n, cache_n;
    // No translation in this bench: each code page maps to itself.
    /* verilator lint_off UNUSEDSIGNAL */
    logic xlate_req, fetch_fault;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [19:0] xlate_vpn, xlate_ppn;
    logic xlate_ok = 1, xlate_fault = 0, flush = 0;
    assign xlate_ppn = xlate_vpn;
    p5_fetch dut (.*);

    localparam int ORDER [4][4] = '{
        '{0,1,2,3}, '{1,0,3,2}, '{2,3,0,1}, '{3,2,1,0}
    };
    localparam logic [31:0] A = 32'h1000_0fe0, B = A+4096, C = B+4096;
    function automatic logic [7:0] rom(input logic [31:0] p);
        return p[7:0] ^ p[15:8] ^ p[23:16] ^ p[31:24] ^ 8'h5a;
    endfunction
    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask
    task automatic jump(input logic [31:0] p, input bit enable);
        redirect = 1;
        target = p;
        fill_we = 1;
        fill_enable = enable;
        byte_ready = 1;
        #1;
        if (byte_valid) $fatal(1, "stale byte during redirect");
        tick();
        redirect = 0;
        fill_we = 0;
        byte_ready = 0;
    endtask
    task automatic check_byte(input logic [31:0] p);
        repeat (2) begin
            if (!ads_n || !byte_valid || byte_addr != p || byte_data != rom(p))
                $fatal(1, "expected %h at %h, got %h at %h valid=%b ADS#=%b",
                       rom(p), p, byte_data, byte_addr, byte_valid, ads_n);
            tick(); // consumer stalled
        end
    endtask
    task automatic hit(input logic [31:0] p);
        tick();
        check_byte(p);
    endtask
    task automatic start_read(input logic [31:0] p, input bit eligible);
        tick();
        if (ads_n || addr != p[31:3] || cache_n != !eligible || be_n != 0 || byte_valid)
            $fatal(1, "expected bus read at %h", p);
        tick();
        tick(); // wait in T2
        if (!ads_n || byte_valid) $fatal(1, "bad wait");
    endtask
    task automatic transfer(input logic [31:0] p, input logic [1:0] n, input bit allow);
        int offset;
        offset = ORDER[p[4:3]][n]*8;
        for (int i=0; i<8; i++)
            data_in[8*i +: 8] = rom((p & ~31) + offset + i);
        ken_n = !allow;
        brdy_n = 0;
        tick();
        brdy_n = 1;
        if (byte_valid) $fatal(1, "premature delivery");
    endtask
    task automatic miss(input logic [31:0] p, input bit eligible, input bit allow);
        start_read(p, eligible);
        for (int i=0; i<(eligible && allow ? 4 : 1); i++)
            transfer(p, i[1:0], allow);
        tick();
        check_byte(p);
    endtask
    task automatic advance;
        byte_ready = 1;
        tick();
        byte_ready = 0;
    endtask

    initial begin
        tick();
        rst_n = 1;
        miss(32'hfffffff0, 0, 1);
        for (int i=1; i<8; i++) begin
            advance();
            check_byte(32'hfffffff0+i);
        end
        advance();
        miss(32'hfffffff8, 0, 1);
        jump(A+23, 1);
        miss(A+23, 1, 1);
        advance();
        hit(A+24);
        for (int i=25; i<32; i++) begin
            advance();
            check_byte(A+i);
        end
        advance();
        miss(A+32, 1, 1); // set 127 to set 0
        jump(B, 1);
        miss(B, 1, 1);
        jump(A+5, 0);
        hit(A+5); // CD inhibits allocation, not hits. B now LRU.
        jump(C, 1);
        miss(C, 1, 1);
        jump(A+8, 1);
        hit(A+8);
        jump(B, 1);
        miss(B, 1, 0);
        jump(B, 1);
        miss(B, 1, 1); // KEN# denial did not install B
        jump(C, 1);
        start_read(C, 1);
        transfer(C, 0, 1);
        jump(A, 1);
        jump(C+64, 1); // newest target wins while the old burst drains
        for (int i=1; i<4; i++) transfer(C, i[1:0], 1);
        miss(C+64, 1, 1);
        jump(C, 1);
        start_read(C, 1); // discarded fill must miss again
        for (int i=0; i<4; i++) transfer(C, i[1:0], 1);
        jump(C+64, 1); // redirect on completion
        hit(C+64);
        jump(C, 1);
        miss(C, 1, 1);
        rst_n = 0;
        tick();
        rst_n = 1;
        miss(32'hfffffff0, 0, 1);
        jump(C, 0);
        miss(C, 0, 1);
        jump(C, 1);
        miss(C, 1, 1);
        $display("PASS P5 reset, byte stream, LRU, fill policy, redirects and invalidation");
        $finish;
    end
endmodule
