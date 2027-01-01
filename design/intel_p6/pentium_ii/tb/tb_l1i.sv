// Fill every line, then observe both halves without permitting any refill.
// AP-485 table 9 specifies 16 KiB, four ways and 32 bytes per line.
module tb_l1i;
    logic clk, rst_n, v, cache_req, code_empty, hit, rq_v, rq_ready, rs_v, inv;
    logic [35:4] pa;
    logic [35:3] rq_pa;
    logic [127:0] d;
    logic [1:0] rs_chunk;
    logic [63:0] rs_d;
    logic [35:5] inv_pa;
    p6_icache #(.SETS(p6_pkg::IC_SETS)) dut (.*);

    task automatic tick;
        #1 clk = 1;
        #1 clk = 0;
        #1;
    endtask

    function automatic logic [63:0] word_at(input int line, chunk);
        return {32'(line), 32'(chunk)};
    endfunction

    initial begin
        clk = 0; rst_n = 0; v = 0; cache_req = 0; inv = 0; inv_pa = 0;
        rq_ready = 1; rs_v = 0; rs_chunk = 0; rs_d = 0; pa = 0;
        tick();
        rst_n = 1;
        for (int line = 0; line < 512; line++) begin
            pa = 2*line;
            v = 1;
            tick();
            if (!rq_v || rq_pa != 33'(4*line)) $fatal(1,"missing request %d",line);
            v = 0;
            tick();
            rs_v = 1;
            for (int chunk = 0; chunk < 4; chunk++) begin
                rs_chunk = 2'(chunk);
                rs_d = word_at(line,chunk);
                tick();
            end
            rs_v = 0;
            tick();
            if (!code_empty) $fatal(1,"fill incomplete");
        end
        v = 1;
        for (int half_line = 0; half_line < 1024; half_line++) begin
            pa = half_line;
            #1;
            if (!hit || d != {word_at(half_line/2,2*(half_line%2)+1),
                              word_at(half_line/2,2*(half_line%2))})
                $fatal(1,"wrong data or miss at half-line %d",half_line);
            tick();
        end
        v = 0;
        inv = 1; inv_pa = 511;
        tick();
        inv = 0;
        #1;
        if (hit) $fatal(1,"last line survived snoop");
        pa = 2*447;
        #1;
        if (!hit) $fatal(1,"snoop also removed line 447");
        cache_req = 1;
        tick();
        for (int line = 0; line < 512; line++) begin
            pa = 2*line;
            #1;
            if (hit) $fatal(1,"line %d survived flush",line);
        end
        $display("PASS 512 instruction lines, 1024 halves, snoop and flush");
        $finish;
    end
endmodule
