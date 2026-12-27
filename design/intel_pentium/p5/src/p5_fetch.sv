// Physical code supply. Intel 241428-003 §§3.7.1, 3.7.3, 4.3.
module p5_fetch (
    input  logic clk, rst_n,
    input  logic redirect,
    input  logic [31:0] target,
    input  logic fill_we, fill_enable,
    output logic byte_valid,
    input  logic byte_ready,
    output logic [31:0] byte_addr,
    output logic [7:0] byte_data,
    output logic ads_n, cache_n,
    output logic [31:3] addr,
    output logic [7:0] be_n,
    input  logic brdy_n, ken_n,
    input  logic [63:0] data_in,
    // Linear-to-physical translation (p5_mmu code port). byte_addr is
    // linear; the bus address uses the translated page. The default
    // tie-offs (xlate_ok high, xlate_ppn equal to the page) keep the
    // untranslated behavior for benches without an MMU.
    output logic xlate_req,
    output logic [19:0] xlate_vpn,
    input  logic xlate_ok, xlate_fault,
    input  logic [19:0] xlate_ppn,
    input  logic flush,             // translation change: drop the cache and translation
    output logic fetch_fault        // the byte at byte_addr could not be translated
);
    typedef enum logic [2:0] {LOOKUP, MISS, DELIVER, XLATE, FAULTED} state_t;
    state_t state;
    logic fills, req_ready, done, line_valid;
    logic [255:0] line_data;
    logic [63:0] buffer;
    logic [127:0] valid0, valid1, lru;
    logic [19:0] tags0 [128], tags1 [128];
    logic [255:0] lines0 [128], lines1 [128];
    logic [6:0] idx;
    logic [19:0] tag;
    logic hit0, hit1, victim, request;
    logic [255:0] hit_line;

    assign idx = byte_addr[11:5];
    assign tag = byte_addr[31:12];
    assign hit0 = valid0[idx] && tags0[idx] == tag;
    assign hit1 = valid1[idx] && tags1[idx] == tag;
    assign hit_line = hit0 ? lines0[idx] : lines1[idx];
    // ASSUMPTION: prefer invalid ways, breaking ties in favor of way zero.
    assign victim = valid0[idx] && (!valid1[idx] || lru[idx]);
    assign byte_valid = rst_n && !redirect && state == DELIVER;
    assign byte_data = buffer[byte_addr[2:0]*8 +: 8];
    // One-entry translation of the current code page.
    logic tvalid;
    logic [19:0] tvpn, tppn;
    logic have_xlate;
    logic [19:0] ppn;
    assign have_xlate = tvalid && tvpn == byte_addr[31:12] && !flush;
    // A translation available in the same cycle (no paging or a TLB hit)
    // adds no fetch latency.
    assign ppn = have_xlate ? tppn : xlate_ppn;
    assign request = rst_n && !redirect && state == LOOKUP && !hit0 && !hit1 && (have_xlate || xlate_ok);
    assign xlate_req = rst_n && !redirect && !have_xlate && (state == XLATE || (state == LOOKUP && !hit0 && !hit1));
    assign xlate_vpn = byte_addr[31:12];
    assign fetch_fault = state == FAULTED;

    p5_code_read bus (
        .clk, .rst_n, .req_valid(request), .req_ready,
        .req_addr({ppn, byte_addr[11:3]}), .req_cacheable(fills),
        .ads_n, .cache_n, .addr, .be_n, .brdy_n, .ken_n, .data_in,
        .done, .line_valid, .line_data
    );

    // ASSUMPTION: one buffered quadword. Redirect abandons ownership of
    // the miss, leaving the bus to drain. Only MISS consumes a completion.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= LOOKUP;
            byte_addr <= 32'hffff0000 + 32'hfff0;
            fills <= 0;
            valid0 <= '0;
            valid1 <= '0;
            lru <= '0;
            tvalid <= 0;
            tvpn <= 0;
            tppn <= 0;
        end else begin
            if (fill_we) fills <= fill_enable;
            if (flush) begin
                // The code cache is linearly tagged.
                valid0 <= '0;
                valid1 <= '0;
                tvalid <= 0;
            end
            if (redirect) begin
                tvalid <= 0;             // the privilege level may have changed
                byte_addr <= target;
                state <= LOOKUP;
            end else case (state)
                LOOKUP: begin
                    if (hit0 || hit1) begin
                        buffer <= hit_line[byte_addr[4:3]*64 +: 64];
                        lru[idx] <= hit0;
                        state <= DELIVER;
                    end else if (!have_xlate && !xlate_ok) state <= XLATE;
                    else if (req_ready) begin
                        if (!have_xlate) begin
                            tvalid <= 1;
                            tvpn <= byte_addr[31:12];
                            tppn <= xlate_ppn;
                        end
                        state <= MISS;
                    end
                end
                XLATE: begin
                    if (xlate_ok) state <= LOOKUP;
                    else if (xlate_fault) state <= FAULTED;
                end
                FAULTED: ;
                MISS: if (done) begin
                    buffer <= line_data[byte_addr[4:3]*64 +: 64];
                    state <= DELIVER;
                    if (line_valid) begin
                        lru[idx] <= !victim;
                        if (victim) begin
                            lines1[idx] <= line_data;
                            tags1[idx] <= tag;
                            valid1[idx] <= 1;
                        end else begin
                            lines0[idx] <= line_data;
                            tags0[idx] <= tag;
                            valid0[idx] <= 1;
                        end
                    end
                end
                DELIVER: if (byte_ready) begin
                    byte_addr <= byte_addr + 1'b1;
                    if (&byte_addr[2:0]) state <= LOOKUP;
                end
                default: state <= LOOKUP;
            endcase
        end
    end
endmodule
