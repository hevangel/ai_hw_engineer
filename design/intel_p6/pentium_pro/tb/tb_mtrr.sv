// V3 tables 11-4 and 11-5. Use the full page number to check the
// boundaries of every fixed range and the full 36-bit address width.
module tb_mtrr import p6_pkg::*; ;
    logic clk = 0, rst_n = 0, writing = 0, commit_wr = 0, selected, invalid;
    logic [31:0] index;
    logic [63:0] data, value;
    mtrr_t cfg;
    p6_mtrr #(.POWER_ON(1)) dut (.*);
    task automatic tick;
        #1; clk = 1; #1; clk = 0; #1;
    endtask
    task automatic program_reg(input logic [31:0] n, input logic [63:0] bits);
        index = n; data = bits; writing = 1; #1;
        if (!selected || invalid) $fatal(1, "write %h to %h", data, index);
        commit_wr = 1; tick(); commit_wr = 0; writing = 0; #1;
        if (value != bits) $fatal(1, "read %h from %h expected %h", value, index, bits);
    endtask
    task automatic check(input logic [35:12] page, input logic [1:0] bits, input logic [2:0] expected);
        if (memory_type(cfg, page, bits) != expected)
            $fatal(1, "page %h PCD/PWT %b: expected %h", page, bits, expected);
    endtask
    initial begin
        tick(); rst_n = 1;
        check('h100, 0, MT_UC);
        program_reg('h2ff, 'hc06);
        for (int i = 0; i < 88; i++) begin
            int n;
            n = i < 8 ? 'h250 : i < 24 ? 'h258 + (i-8)/8 : 'h268 + (i-24)/8;
            program_reg(n, 64'd5 << ((i%8)*8));
            for (int page = 0; page < 256; page++) begin
                int slot;
                slot = page < 128 ? page/16 : page < 192 ? 8 + (page-128)/4 : 24 + page-192;
                check(24'(page), 0, slot == i ? MT_WP : MT_UC);
            end
            program_reg(n, 0);
        end
        check('h100, 0, MT_WB); check('h100, 1, MT_WT); check('h100, 2, MT_UC);
        for (int i = 0; i < 8; i++) begin
            program_reg('h200 + 2*i, 64'h800000001 + (64'(i) << 12));
            program_reg('h201 + 2*i, 64'hffffff800);
            check(24'h800000 + 24'(i), 0, MT_WC);
            check(24'h800000 + 24'(i), 2, MT_WC);
            check(24'h800000 + 24'(i), 3, MT_UC);
        end
        check('h800008, 0, MT_WB);
        program_reg('h200, 64'h800000006);
        program_reg('h202, 64'h800000000);
        check('h800000, 0, MT_UC);
        $display("PASS: 88 fixed and 8 variable memory ranges, overlap, PCD and PWT");
        $finish;
    end
endmodule
