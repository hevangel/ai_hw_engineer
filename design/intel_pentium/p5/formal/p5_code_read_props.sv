// Count remaining transfers independently of the DUT's slot indexing.
module p5_code_read_props (
    input logic clk, rst_n, req_valid, req_cacheable, brdy_n, ken_n,
    input logic [31:3] req_addr,
    input logic [63:0] data_in
);
    logic req_ready, ads_n, cache_n, done, line_valid;
    logic [31:3] addr;
    logic [7:0] be_n;
    logic [255:0] line_data;
    p5_code_read dut (.*);

    logic started = 0;
    logic pending, strobe, eligible, complete, filled;
    logic [31:3] base;
    logic [2:0] remaining;
    logic [63:0] first_word;
    always_comb begin
        if (!started) assume (!rst_n);
        if (started) begin
            assert (req_ready == !pending);
            assert (ads_n == !strobe);
            assert (done == complete);
            assert (line_valid == filled);
            if (pending || complete) begin
                assert (addr == base);
                assert (cache_n == !eligible);
                assert (be_n == 0);
            end
            if (complete)
                assert (line_data[base[4:3]*64 +: 64] == first_word);
        end
    end
    always_ff @(posedge clk) begin
        started <= 1;
        complete <= 0;
        filled <= 0;
        strobe <= 0;
        if (!rst_n) begin
            pending <= 0;
        end else if (!pending) begin
            if (req_valid) begin
                base <= req_addr;
                eligible <= req_cacheable;
                pending <= 1;
                strobe <= 1;
                remaining <= 4;
            end
        end else if (!strobe && !brdy_n) begin
            if (remaining == 4) first_word <= data_in;
            remaining <= remaining - 1'b1;
            if (remaining == 1 || (remaining == 4 && (!eligible || ken_n))) begin
                pending <= 0;
                complete <= 1;
                filled <= remaining == 1;
            end
        end
    end
endmodule
