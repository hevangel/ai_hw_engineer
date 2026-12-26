// Formal property wrapper for DEC CVAX 78034 1 KB 2-way write-through cache (dec_78034_cache)
module dec_78034_cache_props (
    input logic        clk,
    input logic        rst_n,
    input logic [7:0]  cadr,
    input logic        cpu_req,
    input logic        cpu_wr,
    input logic        cpu_lock,
    input logic        cpu_is_ifetch,
    input logic [29:0] cpu_addr,
    input logic [31:0] cpu_wdata,
    input logic [3:0]  cpu_be,
    input logic        ext_ack,
    input logic [31:0] ext_rdata,
    input logic        ext_err
);
    logic        cpu_ack;
    logic [31:0] cpu_rdata;
    logic        cpu_err;
    logic        ext_req;
    logic        ext_wr;
    logic        ext_lock;
    logic [29:0] ext_addr;
    logic [31:0] ext_wdata;
    logic [3:0]  ext_be;
    logic [31:0] hit_count;
    logic [31:0] miss_count;

    dec_78034_cache #(.NUM_SETS(4)) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .cadr          (cadr),
        .cpu_req       (cpu_req),
        .cpu_wr        (cpu_wr),
        .cpu_lock      (cpu_lock),
        .cpu_is_ifetch (cpu_is_ifetch),
        .cpu_addr      (cpu_addr),
        .cpu_wdata     (cpu_wdata),
        .cpu_be        (cpu_be),
        .cpu_ack       (cpu_ack),
        .cpu_rdata     (cpu_rdata),
        .cpu_err       (cpu_err),
        .ext_req       (ext_req),
        .ext_wr        (ext_wr),
        .ext_lock      (ext_lock),
        .ext_addr      (ext_addr),
        .ext_wdata     (ext_wdata),
        .ext_be        (ext_be),
        .ext_ack       (ext_ack),
        .ext_rdata     (ext_rdata),
        .ext_err       (ext_err),
        .hit_count     (hit_count),
        .miss_count    (miss_count)
    );

`ifdef FORMAL
    logic [2:0] cyc;
    logic       saw_miss_fill;
    logic       saw_rd_hit;
    logic       saw_wr_hit;
    logic [29:0] last_fill_addr;
    logic [31:0] last_fill_w0;
    logic [31:0] last_wr_data;
    logic        wrote_after_fill;

    initial begin
        cyc              = 3'd0;
        saw_miss_fill    = 1'b0;
        saw_rd_hit       = 1'b0;
        saw_wr_hit       = 1'b0;
        last_fill_addr   = 30'd0;
        last_fill_w0     = 32'd0;
        last_wr_data     = 32'd0;
        wrote_after_fill = 1'b0;
    end

    always_comb begin
        if (cyc == 3'd0) assume(!rst_n);
        else             assume(rst_n);
        assume(cpu_addr[1:0] == 2'b00);
        // Keep ext_ack deasserted when no request is pending
        if (!ext_req) assume(!ext_ack);
    end

    always_ff @(posedge clk) begin
        if (cyc != 3'd7) cyc <= cyc + 3'd1;

        if (!rst_n) begin
            saw_miss_fill    <= 1'b0;
            saw_rd_hit       <= 1'b0;
            saw_wr_hit       <= 1'b0;
            last_fill_addr   <= 30'd0;
            last_fill_w0     <= 32'd0;
            last_wr_data     <= 32'd0;
            wrote_after_fill <= 1'b0;
        end else begin
            // Track miss-fill -> read-hit coherence on word 0
            if (miss_count > 32'd0 && ext_req && !ext_wr && ext_ack && !ext_err && ext_addr[2] == 1'b0 && !saw_miss_fill) begin
                saw_miss_fill  <= 1'b1;
                last_fill_addr <= ext_addr;
                last_fill_w0   <= ext_rdata;
            end

            if (saw_miss_fill && cpu_req && cpu_wr && cpu_addr == last_fill_addr && cpu_be == 4'b1111 && ext_ack && !ext_err && !cpu_lock && (cadr[7] || cadr[6]) && (cpu_is_ifetch ? cadr[5] : cadr[4])) begin
                saw_wr_hit       <= 1'b1;
                wrote_after_fill <= 1'b1;
                last_wr_data     <= cpu_wdata;
            end

            if (cpu_req && !cpu_wr && cpu_ack && !ext_req) begin
                saw_rd_hit <= 1'b1;
            end

            // Synchronous CPU DAL contract: hold request signals stable until cpu_ack
            if (cyc >= 3'd1 && $past(rst_n && cpu_req && !cpu_ack)) begin
                assume(cpu_req);
                assume(cpu_wr        == $past(cpu_wr));
                assume(cpu_lock      == $past(cpu_lock));
                assume(cpu_is_ifetch == $past(cpu_is_ifetch));
                assume(cpu_addr      == $past(cpu_addr));
                assume(cpu_wdata     == $past(cpu_wdata));
                assume(cpu_be        == $past(cpu_be));
            end

            // Wrapper safety assertions
            if (cyc >= 3'd1) begin
                // Bypass when both sets disabled (CADR[7:6]==00) or stream disabled or locked
                if (cpu_req && (cpu_lock || cadr[7:6] == 2'b00 || (cpu_is_ifetch ? !cadr[5] : !cadr[4]))) begin
                    // Never serve a hit without ext_req (unless already busy in fill)
                    if (miss_count == $past(miss_count) && cpu_ack && !ext_req) begin
                        assert(1'b0);
                    end
                end
                // Write-through: any completed CPU write must have driven ext_req && ext_wr
                if (cpu_req && cpu_wr && cpu_ack) begin
                    assert(ext_req && ext_wr);
                    assert(ext_wdata == cpu_wdata);
                    assert(ext_be == cpu_be);
                end
            end

            // Covers
            if (cyc >= 3'd2) begin
                cover(saw_miss_fill && cpu_req && !cpu_wr && cpu_ack && !ext_req && !cpu_err);
                cover(saw_wr_hit && cpu_req && !cpu_wr && cpu_ack && !ext_req && cpu_addr == last_fill_addr && cpu_rdata == last_wr_data);
                cover(cpu_req && cpu_wr && ext_req && ext_wr && ext_ack && !saw_miss_fill);
                cover(cpu_req && cpu_lock && ext_req && ext_lock);
                cover(cpu_req && cadr[7:6] == 2'b00 && ext_req);
                cover(hit_count >= 32'd1 && miss_count >= 32'd2);
            end
        end
    end
`endif
endmodule
