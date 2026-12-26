// DEC CVAX 78034 (DC341 / DC580) 1 KB On-Chip Physical Write-Through I/D Cache
// Matches Fox et al., DTJ No. 7 (Aug 1988), pp. 95-106:
//   - 1,024 bytes: 64 sets x 2 ways x 8-byte (quadword) blocks
//   - Physical-addressed, write-through, no-write-allocate
//   - CADR (IPR 37): bit 7=S2E (way 1), bit 6=S1E (way 0), bit 5=ISE, bit 4=DSE
//   - Bypassed on dal_lock (atomic interlock), uncached access, or disabled stream/sets
//   - Flushes all tags on reset or CADR enable transition (0->1 on S1E/S2E)
// Synchronous active-low reset (rst_n).

module dec_78034_cache #(
    parameter int NUM_SETS = 64
) (
    input  logic        clk,
    input  logic        rst_n,

    // Cache control from CADR (IPR 37)
    input  logic [7:0]  cadr,

    // CPU-side synchronous DAL port
    input  logic        cpu_req,
    input  logic        cpu_wr,
    input  logic        cpu_lock,
    input  logic        cpu_is_ifetch,
    input  logic [29:0] cpu_addr,      // longword-aligned PA ([1:0] ignored)
    input  logic [31:0] cpu_wdata,
    input  logic [3:0]  cpu_be,
    output logic        cpu_ack,
    output logic [31:0] cpu_rdata,
    output logic        cpu_err,

    // External CVAX pin-bus DAL port
    output logic        ext_req,
    output logic        ext_wr,
    output logic        ext_lock,
    output logic [29:0] ext_addr,
    output logic [31:0] ext_wdata,
    output logic [3:0]  ext_be,
    input  logic        ext_ack,
    input  logic [31:0] ext_rdata,
    input  logic        ext_err,

    // Observability counters
    output logic [31:0] hit_count,
    output logic [31:0] miss_count
);
    // Default 64 sets: Tag=PA[29:9] (21b), Set=PA[8:3] (6b), Word=PA[2] (1b)
    localparam int SET_W = $clog2(NUM_SETS);
    localparam int TAG_W = 27 - SET_W;

    logic             valid0   [0:NUM_SETS-1];
    logic             valid1   [0:NUM_SETS-1];
    logic [TAG_W-1:0] tag0     [0:NUM_SETS-1];
    logic [TAG_W-1:0] tag1     [0:NUM_SETS-1];
    logic [31:0]      data0_lo [0:NUM_SETS-1];
    logic [31:0]      data0_hi [0:NUM_SETS-1];
    logic [31:0]      data1_lo [0:NUM_SETS-1];
    logic [31:0]      data1_hi [0:NUM_SETS-1];
    logic [NUM_SETS-1:0] rr_way; // round-robin replacement pointer per set

    // CADR bits: S2E=7 (way 1), S1E=6 (way 0), ISE=5, DSE=4
    logic s2e, s1e, ise, dse;
    logic prev_s2e, prev_s1e;
    logic stream_en;
    logic bypass;

    logic [SET_W-1:0] req_set;
    logic [TAG_W-1:0] req_tag;
    logic             req_hi;
    logic             hit0, hit1, rd_hit, wr_hit;
    logic [31:0]      hit_data;

    typedef enum logic [1:0] {
        CS_IDLE     = 2'd0,
        CS_FILL_W0  = 2'd1,
        CS_FILL_W1  = 2'd2,
        CS_PASS     = 2'd3
    } cstate_e;

    cstate_e          cstate;
    logic             fill_way;
    logic [SET_W-1:0] fill_set;
    logic [TAG_W-1:0] fill_tag;
    logic             fill_req_hi;
    logic [31:0]      fill_w0;
    logic             _unused_cache;

    always_comb begin
        s2e = cadr[7];
        s1e = cadr[6];
        ise = cadr[5];
        dse = cadr[4];
        _unused_cache = (|cadr[3:0]) | (|cpu_addr[1:0]);

        stream_en = cpu_is_ifetch ? ise : dse;
        bypass    = cpu_lock || !stream_en || (!s1e && !s2e);

        req_set  = cpu_addr[2+SET_W:3];
        req_tag  = cpu_addr[29:3+SET_W];
        req_hi   = cpu_addr[2];

        hit0     = s1e && valid0[req_set] && (tag0[req_set] == req_tag);
        hit1     = s2e && valid1[req_set] && (tag1[req_set] == req_tag);
        rd_hit   = !bypass && !cpu_wr && (hit0 || hit1);
        wr_hit   = !bypass &&  cpu_wr && (hit0 || hit1);
        hit_data = hit0 ? (req_hi ? data0_hi[req_set] : data0_lo[req_set])
                        : (req_hi ? data1_hi[req_set] : data1_lo[req_set]);
    end

    // Output muxing
    always_comb begin
        cpu_ack   = 1'b0;
        cpu_rdata = 32'd0;
        cpu_err   = 1'b0;
        ext_req   = 1'b0;
        ext_wr    = 1'b0;
        ext_lock  = cpu_lock;
        ext_addr  = {cpu_addr[29:2], 2'b00};
        ext_wdata = cpu_wdata;
        ext_be    = cpu_be;

        case (cstate)
            CS_IDLE: begin
                if (cpu_req) begin
                    if (rd_hit) begin
                        cpu_ack   = 1'b1;
                        cpu_rdata = hit_data;
                        cpu_err   = 1'b0;
                    end else if (cpu_wr || bypass) begin
                        // Write-through or bypassed transaction goes directly to ext bus
                        ext_req   = 1'b1;
                        ext_wr    = cpu_wr;
                        ext_addr  = {cpu_addr[29:2], 2'b00};
                        ext_wdata = cpu_wdata;
                        ext_be    = cpu_be;
                        cpu_ack   = ext_ack;
                        cpu_rdata = ext_rdata;
                        cpu_err   = ext_err;
                    end else begin
                        // Read miss: start filling word 0 (even) of quadword block
                        ext_req  = 1'b1;
                        ext_wr   = 1'b0;
                        ext_addr = {cpu_addr[29:3], 3'b000};
                        ext_be   = 4'b1111;
                        if (ext_ack && ext_err) begin
                            cpu_ack = 1'b1;
                            cpu_err = 1'b1;
                        end
                    end
                end
            end

            CS_FILL_W0: begin
                ext_req  = 1'b1;
                ext_wr   = 1'b0;
                ext_addr = {fill_tag, fill_set, 3'b000};
                ext_be   = 4'b1111;
                if (ext_err && ext_ack) begin
                    cpu_ack = 1'b1;
                    cpu_err = 1'b1;
                end
            end

            CS_FILL_W1: begin
                ext_req  = 1'b1;
                ext_wr   = 1'b0;
                ext_addr = {fill_tag, fill_set, 3'b100};
                ext_be   = 4'b1111;
                if (ext_ack) begin
                    cpu_ack   = 1'b1;
                    cpu_rdata = fill_req_hi ? ext_rdata : fill_w0;
                    cpu_err   = ext_err;
                end
            end

            default: begin
                ext_req   = cpu_req;
                ext_wr    = cpu_wr;
                cpu_ack   = ext_ack;
                cpu_rdata = ext_rdata;
                cpu_err   = ext_err;
            end
        endcase
    end

    function automatic logic [31:0] merge_be(
        input logic [31:0] old_w,
        input logic [31:0] new_w,
        input logic [3:0]  be
    );
        logic [31:0] r;
        r = old_w;
        if (be[0]) r[7:0]   = new_w[7:0];
        if (be[1]) r[15:8]  = new_w[15:8];
        if (be[2]) r[23:16] = new_w[23:16];
        if (be[3]) r[31:24] = new_w[31:24];
        merge_be = r;
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cstate      <= CS_IDLE;
            fill_way    <= 1'b0;
            fill_set    <= '0;
            fill_tag    <= '0;
            fill_req_hi <= 1'b0;
            fill_w0     <= 32'd0;
            prev_s2e    <= 1'b0;
            prev_s1e    <= 1'b0;
            rr_way      <= '0;
            hit_count   <= 32'd0;
            miss_count  <= 32'd0;
            for (int s = 0; s < NUM_SETS; s = s + 1) begin
                valid0[s]   <= 1'b0;
                valid1[s]   <= 1'b0;
                tag0[s]     <= '0;
                tag1[s]     <= '0;
                data0_lo[s] <= 32'd0;
                data0_hi[s] <= 32'd0;
                data1_lo[s] <= 32'd0;
                data1_hi[s] <= 32'd0;
            end
        end else begin
            prev_s2e <= s2e;
            prev_s1e <= s1e;

            // Invalidate way tags when CADR re-enables a set (0->1 transition)
            if (s1e && !prev_s1e) begin
                for (int s = 0; s < NUM_SETS; s = s + 1) valid0[s] <= 1'b0;
            end
            if (s2e && !prev_s2e) begin
                for (int s = 0; s < NUM_SETS; s = s + 1) valid1[s] <= 1'b0;
            end

            case (cstate)
                CS_IDLE: begin
                    if (cpu_req) begin
                        if (rd_hit) begin
                            hit_count <= hit_count + 32'd1;
                        end else if (cpu_wr) begin
                            // Write-through: update matching cache way(s) on write ack
                            if (ext_ack && !ext_err && wr_hit) begin
                                if (hit0) begin
                                    if (req_hi) data0_hi[req_set] <= merge_be(data0_hi[req_set], cpu_wdata, cpu_be);
                                    else        data0_lo[req_set] <= merge_be(data0_lo[req_set], cpu_wdata, cpu_be);
                                end
                                if (hit1) begin
                                    if (req_hi) data1_hi[req_set] <= merge_be(data1_hi[req_set], cpu_wdata, cpu_be);
                                    else        data1_lo[req_set] <= merge_be(data1_lo[req_set], cpu_wdata, cpu_be);
                                end
                            end
                        end else if (!bypass) begin
                            // Read miss: choose enabled way via round-robin
                            miss_count  <= miss_count + 32'd1;
                            fill_set    <= req_set;
                            fill_tag    <= req_tag;
                            fill_req_hi <= req_hi;
                            if (s1e && !s2e)      fill_way <= 1'b0;
                            else if (!s1e && s2e) fill_way <= 1'b1;
                            else                  fill_way <= rr_way[req_set];

                            if (ext_ack) begin
                                if (ext_err) begin
                                    cstate <= CS_IDLE;
                                end else begin
                                    fill_w0 <= ext_rdata;
                                    cstate  <= CS_FILL_W1;
                                end
                            end else begin
                                cstate <= CS_FILL_W0;
                            end
                        end
                    end
                end

                CS_FILL_W0: begin
                    if (ext_ack) begin
                        if (ext_err) begin
                            cstate <= CS_IDLE;
                        end else begin
                            fill_w0 <= ext_rdata;
                            cstate  <= CS_FILL_W1;
                        end
                    end
                end

                CS_FILL_W1: begin
                    if (ext_ack) begin
                        if (!ext_err) begin
                            if (!fill_way && s1e) begin
                                valid0[fill_set]   <= 1'b1;
                                tag0[fill_set]     <= fill_tag;
                                data0_lo[fill_set] <= fill_w0;
                                data0_hi[fill_set] <= ext_rdata;
                                rr_way[fill_set]   <= 1'b1;
                            end else if (fill_way && s2e) begin
                                valid1[fill_set]   <= 1'b1;
                                tag1[fill_set]     <= fill_tag;
                                data1_lo[fill_set] <= fill_w0;
                                data1_hi[fill_set] <= ext_rdata;
                                rr_way[fill_set]   <= 1'b0;
                            end
                        end
                        cstate <= CS_IDLE;
                    end
                end

                default: cstate <= CS_IDLE;
            endcase
        end
    end

`ifdef FORMAL
    always_comb begin
        if (rst_n) begin
            // Bypass guarantee: disabled stream/sets or locked access NEVER hits or suppresses ext_req
            if (cstate == CS_IDLE && cpu_req && bypass) begin
                assert(ext_req);
                assert(ext_wr == cpu_wr);
            end
            // Write-through guarantee: writes always forward to external pin bus
            if (cstate == CS_IDLE && cpu_req && cpu_wr) begin
                assert(ext_req && ext_wr);
            end
            // Read-hit serves in 1 cycle with zero external bus traffic
            if (cstate == CS_IDLE && cpu_req && rd_hit) begin
                assert(!ext_req);
                assert(cpu_ack);
                assert(cpu_rdata == hit_data);
            end
            // Fill accesses are always 4-byte aligned reads
            if (cstate == CS_FILL_W0 || cstate == CS_FILL_W1) begin
                assert(ext_req && !ext_wr && ext_be == 4'b1111 && ext_addr[1:0] == 2'b00);
            end
        end
    end
`endif
endmodule
