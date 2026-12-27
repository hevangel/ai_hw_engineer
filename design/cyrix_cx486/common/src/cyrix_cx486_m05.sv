// Cx486SLC/DLC logic between the prefetch queue and the 386-style bus unit:
// configuration registers, non-cacheable regions, A20 masking and the cache.
module cyrix_cx486_m05 #(
    parameter int VARIANT = 0      // 0: Cx486DLC, 1: Cx486SLC
) (
    input  logic        clk,
    input  logic        rst_n,
    // Prefetch-queue side
    input  logic        req_i,
    input  logic        we_i,
    input  logic        io_i,
    input  logic        fetch_i,
    input  logic        inta_i,
    input  logic        special_i,
    input  logic        lock_i,
    input  logic [31:0] addr_i,
    input  logic [2:0]  size_i,
    input  logic [31:0] wdata_i,
    output logic        ack_o,
    output logic [31:0] rdata_o,
    // Bus-unit side
    output logic        b_req_o,
    output logic        b_we_o,
    output logic        b_io_o,
    output logic        b_fetch_o,
    output logic        b_inta_o,
    output logic        b_special_o,
    output logic        b_lock_o,
    output logic [31:0] b_addr_o,
    output logic [2:0]  b_size_o,
    output logic [31:0] b_wdata_o,
    input  logic        b_ack_i,
    input  logic [31:0] b_rdata_i,
    // One pulse per completed external read cycle, with the bytes on the pins.
    input  logic        cap_valid_i,
    input  logic [3:0]  cap_mask_i,
    input  logic [31:0] cap_data_i,
    input  logic        ken_n_i,
    // Pins and processor state
    input  logic        a20m_n_i,
    input  logic        flush_n_i,
    input  logic        hlda_i,
    input  logic        paging_i,         // CR0.PG
    input  logic        cache_disable_i,  // CR0.CD
    input  logic        real_mode_i       // CR0.PE = 0 or EFLAGS.VM
);
    logic busy, int_ack, mask_q, allocate_q, suppress, ken_miss;
    logic [3:0] cap_mask;
    logic [31:0] cap_data, int_data;

    logic fresh, memory, flush_special, config_cycle, internal, mask_a20;
    logic [31:0] phys;
    logic crossing;
    logic [3:0] lanes;
    logic [31:0] wlanes, size_mask;

    logic cfg_access, cfg_internal, nc, a20m_en, ken_en, flush_en, barb, direct_mapped;
    logic [7:0] cfg_rdata;
    logic dm_q, flush_now;

    logic tag_hit, hit, lookup;
    logic [3:0] line_valid, fill_mask;
    logic [31:0] line_data, fill_data;
    logic done, store, fill, pin_fill;

    assign fresh = req_i && !busy && !int_ack;
    assign memory = !io_i && !inta_i && !special_i;
    // INVD and WBINVD arrive as the core's special cycles at addresses 1 and
    // 3. The 386 pin interface has no flush cycle, so they end on chip.
    assign flush_special = special_i && addr_i[0];
    assign config_cycle = io_i && !inta_i && !special_i && size_i == 3'd1;

    // A20M# is honoured only when enabled and paging is off (§3.3.7).
    assign mask_a20 = busy ? mask_q : memory && a20m_en && !a20m_n_i && !paging_i;
    always_comb begin
        phys = addr_i;
        if (VARIANT == 1 && memory) phys[31:24] = 8'h00;
        if (mask_a20) phys[20] = 1'b0;
    end

    assign crossing = {2'b0, addr_i[1:0]} + {1'b0, size_i} > 4'd4;
    assign lanes = 4'((8'd1 << size_i) - 8'd1) << addr_i[1:0];
    assign wlanes = wdata_i << {addr_i[1:0], 3'b000};
    assign size_mask = 32'hFFFF_FFFF >> {3'd4 - size_i, 3'b000};

    assign cfg_access = fresh && config_cycle;
    cyrix_cx486_config #(.VARIANT(VARIANT)) config_registers (
        .clk(clk), .rst_n(rst_n), .access(cfg_access), .we(we_i), .port(addr_i[15:0]),
        .wdata(wdata_i[7:0]), .internal(cfg_internal), .rdata(cfg_rdata),
        .addr(phys), .real_mode(real_mode_i), .nc(nc), .a20m_en(a20m_en), .ken_en(ken_en),
        .flush_en(flush_en), .barb(barb), .direct_mapped(direct_mapped));

    // ASSUMPTION K2: changing the cache organization invalidates the cache.
    assign flush_now = (fresh && flush_special) || (flush_en && !flush_n_i) ||
                       (barb && hlda_i) || (dm_q != direct_mapped);

    // Locked reads and non-cacheable regions bypass the cache entirely.
    assign lookup = memory && !we_i && !lock_i && !crossing && !nc;
    // ASSUMPTION K3: a partial line hit re-reads the whole operand.
    assign hit = lookup && tag_hit && (line_valid & lanes) == lanes && !flush_now;
    assign internal = hit || flush_special || (config_cycle && cfg_internal);

    assign b_req_o = busy || (fresh && !internal);
    assign b_we_o = we_i;
    assign b_io_o = io_i;
    assign b_fetch_o = fetch_i;
    assign b_inta_o = inta_i;
    assign b_special_o = special_i;
    assign b_lock_o = lock_i;
    assign b_addr_o = phys;
    assign b_size_o = size_i;
    assign b_wdata_o = wdata_i;

    assign done = busy && b_ack_i;
    assign ack_o = int_ack || done;
    assign rdata_o = int_ack ? int_data : b_rdata_i;

    // ASSUMPTION K5: a write hit updates the line and marks its bytes valid.
    assign store = done && memory && we_i && !crossing;
    // With KEN enabled, every cycle of the read must see KEN# asserted, and
    // the line takes the bytes that were on the pins (§3.3.6.1). Without it,
    // the line takes the bytes the read asked for.
    // ASSUMPTION K4: with KEN# enabled every data transfer of the fill needs KEN#.
    assign pin_fill = ken_en && !ken_miss && cap_mask != 4'h0;
    assign fill = done && allocate_q && !suppress && !flush_now && (!ken_en || pin_fill);
    assign fill_mask = store || !pin_fill ? lanes : cap_mask;
    assign fill_data = store ? wlanes : pin_fill ? cap_data
                                      : b_rdata_i << {addr_i[1:0], 3'b000};

    cyrix_cx486_cache cache (
        .clk(clk), .rst_n(rst_n), .flush(flush_now), .direct_mapped(direct_mapped),
        .addr(phys[31:2]), .tag_hit(tag_hit), .line_valid(line_valid), .line_data(line_data),
        .touch(fresh && hit), .write(store || fill), .allocate(fill),
        .mask(fill_mask), .wdata(fill_data),
        .invalidate_pair(done && memory && we_i && crossing));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy <= 1'b0; int_ack <= 1'b0; mask_q <= 1'b0; allocate_q <= 1'b0;
            suppress <= 1'b0; ken_miss <= 1'b0; cap_mask <= 4'h0; cap_data <= '0;
            int_data <= '0; dm_q <= 1'b0;
        end else begin
            dm_q <= direct_mapped;
            int_ack <= fresh && internal;
            if (fresh && internal)
                int_data <= hit ? (line_data >> {addr_i[1:0], 3'b000}) & size_mask
                                : {24'b0, cfg_rdata};
            if (fresh && !internal) begin
                busy <= 1'b1;
                mask_q <= mask_a20;
                allocate_q <= lookup && !cache_disable_i;
                suppress <= flush_now;
                ken_miss <= 1'b0;
                cap_mask <= 4'h0;
            end else if (busy) begin
                if (flush_now) suppress <= 1'b1;
                if (cap_valid_i) begin
                    if (ken_n_i) ken_miss <= 1'b1;
                    cap_mask <= cap_mask | cap_mask_i;
                    for (int k = 0; k < 4; k++)
                        if (cap_mask_i[k]) cap_data[8 * k +: 8] <= cap_data_i[8 * k +: 8];
                end
                if (b_ack_i) busy <= 1'b0;
            end
        end
    end
endmodule
