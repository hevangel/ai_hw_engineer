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
    input  logic [63:0] data_in
);
    typedef enum logic [1:0] {LOOKUP, MISS, DELIVER} state_t;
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
    assign request = rst_n && !redirect && state == LOOKUP && !hit0 && !hit1;

    p5_code_read bus (
        .clk, .rst_n, .req_valid(request), .req_ready,
        .req_addr(byte_addr[31:3]), .req_cacheable(fills),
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
        end else begin
            if (fill_we) fills <= fill_enable;
            if (redirect) begin
                byte_addr <= target;
                state <= LOOKUP;
            end else case (state)
                LOOKUP: begin
                    if (hit0 || hit1) begin
                        buffer <= hit_line[byte_addr[4:3]*64 +: 64];
                        lru[idx] <= hit0;
                        state <= DELIVER;
                    end else if (req_ready) state <= MISS;
                end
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
