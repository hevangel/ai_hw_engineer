// Port-level properties of cyrix_cx486_config, checked from a shadow of the
// I/O traffic only.
module config_props #(parameter int VARIANT = 0) (
    input logic        clk,
    input logic        rst_n,
    input logic        access,
    input logic        we,
    input logic [15:0] port,
    input logic [7:0]  wdata,
    input logic [31:0] addr,
    input logic        real_mode
);
    logic       internal, nc, a20m_en, ken_en, flush_en, barb, direct_mapped;
    logic [7:0] rdata;

    cyrix_cx486_config #(.VARIANT(VARIANT)) dut (.*);

    logic       started = 0;
    logic       selected, size_written, locked, seen;
    logic [7:0] index, held;
    (* anyconst *) logic [7:0] watched;
    wire own_index = index[7:4] == 4'hC || (VARIANT == 2 && index >= 8'hFE);
    wire smm_index = watched == 8'hC3 || (watched >= 8'hCD && watched <= 8'hCF);

    always_ff @(posedge clk) begin
        started <= 1'b1;
        if (!started) assume (!rst_n);
        if (!rst_n) begin
            selected <= 1'b0;
            size_written <= 1'b0;
            locked <= 1'b0;
            seen <= 1'b0;
            index <= 8'h00;
        end else begin
            if (access && port == 16'h0022 && we) begin
                index <= wdata;
                selected <= wdata[7:4] == 4'hC || (VARIANT == 2 && wdata >= 8'hFE);
            end
            if (access && port == 16'h0023) begin
                selected <= 1'b0;
                if (selected && we && index == 8'hC6) size_written <= 1'b1;
                if (selected && we && index == 8'hC3 && wdata[0] && VARIANT == 2) locked <= 1'b1;
            end
            // Remember what a locked SMM register reads.
            if (locked && smm_index && index == watched && !seen) begin
                seen <= 1'b1;
                held <= rdata;
            end
        end
    end

    always_comb if (started && rst_n) begin
        // Only ports 22h and 23h are ever claimed.
        if (internal) assert (port == 16'h0022 || port == 16'h0023);
        // Each port 23h access needs its own preceding on-chip index write.
        if (port == 16'h0023) assert (internal == selected);
        if (port == 16'h0022) assert (internal == (we && (wdata[7:4] == 4'hC ||
                                      (VARIANT == 2 && wdata >= 8'hFE))));
        // Until NCR1 is reprogrammed, all of memory is non-cacheable.
        if (VARIANT != 2 && !size_written) assert (nc);
        if (VARIANT == 2) assert (!nc && !a20m_en && !ken_en && !flush_en && !barb && !direct_mapped);
        // SMI_LOCK holds the SMM controls until RESET.
        if (seen && locked && index == watched) assert (rdata == held);
        if (VARIANT == 2 && locked && index == 8'hC3) assert (rdata[0]);
    end
endmodule
