// Native transfer sequencer for Intel 240440-002 §§7.1.3, 7.1.5 and 7.2.5.
module i486_reference_bus32 (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        mem_valid,
    input  logic        mem_fill_first,
    input  logic        mem_fill_follow,
    input  logic        mem_fill_last,
    input  logic [31:2] mem_addr,
    input  logic [3:0]  mem_be,
    input  logic [31:0] mem_wdata,
    input  logic        mem_write,
    input  logic        mem_io,
    input  logic        mem_fetch,
    input  logic        mem_locked,
    input  logic        mem_inta,
    input  logic        mem_special,
    input  logic        mem_pcd,
    input  logic        mem_pwt,
    output logic        mem_ready,
    output logic [31:0] mem_rdata,
    output logic        mem_cacheable,

    input  logic        ken_n,
    input  logic        bs8_n,
    input  logic        bs16_n,
    input  logic        ready_n,
    input  logic        brdy_n,
    input  logic        hold,
    input  logic        ahold,
    input  logic        boff_n,
    input  logic [31:0] d_i,
    input  logic [3:0]  dp_i,
    output logic        hlda,
    output logic        breq,
    output logic        bus_oe,
    output logic        addr_oe,
    output logic        ads_n,
    output logic        blast_n,
    output logic        plock_n,
    output logic        lock_n,
    output logic [31:2] a_o,
    output logic [3:0]  be_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        pcd_o,
    output logic        pwt_o,
    output logic [31:0] d_o,
    output logic [3:0]  dp_o,
    output logic        dp_oe,
    output logic        pchk_n,
    output logic        d_oe
);
    typedef enum logic [2:0] {IDLE, T1, T2, BUS_HOLD, BACKOFF, ADDRESS_WAIT, INTA_GAP} state_t;
    state_t state, backoff_resume;
    logic ken_sample, bs8_sample, bs16_sample;
    logic pin_ready, active, partial, fill_started, more_data, address_held;
    logic inta_second, inta_first;
    logic [1:0] inta_wait;
    logic [3:0] pending, requested, transfer_mask, remaining;
    logic [3:0] first_lane, width_mask;
    logic [31:0] read_latched, read_merged;
    logic [3:0] parity_mismatch;
    logic check_parity;

    // ASSUMPTION: A word transaction stays stable until mem_ready.
    assign active = state == T1 || state == T2;
    assign pin_ready = rst_n && boff_n && state == T2 && mem_valid && (!ready_n || !brdy_n);
    // At the first cacheable data edge, the slave treats all byte lanes as
    // requested even though the initial BE# pins still indicate the operand.
    assign requested = partial ? pending : (mem_fill_first && ken_sample ? 4'b1111 : mem_be);
    assign first_lane = requested & (4'b0 - requested);
    assign width_mask = mem_special || mem_inta ? 4'b1111 :
                        bs8_sample ? first_lane :
                        bs16_sample ? (|requested[1:0] ? 4'b0011 : 4'b1100) : 4'b1111;
    assign transfer_mask = requested & width_mask;
    assign remaining = requested & ~transfer_mask;
    assign more_data = (|remaining) ||
                       (mem_fill_first && (partial ? fill_started : ken_sample)) ||
                       (mem_fill_follow && !mem_fill_last);
    assign inta_first = mem_inta && !inta_second;
    assign mem_ready = pin_ready && remaining == 4'b0 && !inta_first;
    assign mem_cacheable = mem_fill_first && partial ? fill_started : ken_sample;
    assign mem_rdata = partial ? read_merged : d_i;

    always_comb begin
        read_merged = partial ? read_latched : '0;
        // 486 uses the addressed physical lanes even on 8- and 16-bit buses.
        for (int lane = 0; lane < 4; lane++)
            if (transfer_mask[lane])
                read_merged[8 * lane +: 8] = d_i[8 * lane +: 8];
    end

    assign hlda = rst_n && state == BUS_HOLD;
    assign breq = rst_n && mem_valid;
    assign bus_oe = rst_n && !hlda && state != BACKOFF;
    assign addr_oe = bus_oe && !address_held;
    assign ads_n = !(rst_n && mem_valid && (state == T1));
    // Intel 240440-002 §7.2.7. Cache fills and bus-sized retries
    // share the same continuation as BLAST#, with opposite polarity.
    assign plock_n = !(bus_oe && state == T2 && mem_valid && more_data);
    assign blast_n = !(rst_n && state == T2 && mem_valid && !more_data);
    assign lock_n = !(bus_oe && (mem_locked || mem_inta));
    assign a_o = mem_inta ? {29'b0, !inta_second} : mem_addr;
    assign be_n = mem_inta ? 4'b1110 : ~(partial ? pending : mem_be);
    assign mio_o = !mem_io && !mem_inta && !mem_special;
    assign dc_o = !mem_fetch && !mem_inta && !mem_special;
    assign wr_o = mem_write;
    assign pcd_o = mem_pcd;
    assign pwt_o = mem_pwt;
    assign d_o = mem_wdata;
    assign d_oe = bus_oe && active && mem_valid && mem_write && !mem_special && !mem_inta;

    // Intel 240440-002 §6.2.4. Each parity bit gives even parity for
    // its physical byte lane. A bad read only drives PCHK#.
    for (genvar lane = 0; lane < 4; lane++) begin : parity_lane
        assign dp_o[lane] = ^d_o[8 * lane +: 8];
        assign parity_mismatch[lane] = dp_i[lane] ^ (^d_i[8 * lane +: 8]);
    end
    assign dp_oe = d_oe;
    assign check_parity = pin_ready && !mem_write && !mem_inta && !mem_special;

    always_ff @(posedge clk) begin
        pchk_n <= !(check_parity && |(parity_mismatch & transfer_mask));
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            ken_sample <= 1'b0;
            bs8_sample <= 1'b0;
            bs16_sample <= 1'b0;
            partial <= 1'b0;
            fill_started <= 1'b0;
            pending <= '0;
            read_latched <= '0;
            backoff_resume <= IDLE;
            address_held <= 1'b0;
            inta_second <= 1'b0;
            inta_wait <= '0;
        end else begin
            address_held <= ahold;
            ken_sample <= !ken_n;
            bs8_sample <= !bs8_n;
            bs16_sample <= !bs16_n;
            // BOFF# suppresses the current data edge. Earlier subcycles
            // stay committed, so restart with the same pending byte mask.
            if (!boff_n) begin
                if (state != BACKOFF)
                    backoff_resume <= (active || state == ADDRESS_WAIT) ? ADDRESS_WAIT : state == INTA_GAP ? INTA_GAP : IDLE;
                state <= BACKOFF;
            end else case (state)
                IDLE: begin
                    if (hold && !mem_locked && !mem_inta)
                        state <= BUS_HOLD;
                    else if (mem_valid && !ahold)
                        state <= T1;
                end
                T1: state <= T2;
                T2: if (pin_ready) begin
                    partial <= |remaining;
                    if (!partial)
                        fill_started <= mem_fill_first && ken_sample;
                    pending <= remaining;
                    read_latched <= read_merged;
                    if (inta_first) begin
                        // Intel §7.2.10: discard the first byte and leave
                        // four idle clocks before the second locked cycle.
                        inta_second <= 1'b1;
                        inta_wait <= '0;
                        state <= INTA_GAP;
                    end else if (more_data) begin
                        state <= ready_n ? T2 : ahold ? ADDRESS_WAIT : T1;
                    end else begin
                        inta_second <= 1'b0;
                        state <= IDLE;
                    end
                end
                BUS_HOLD: if (!hold)
                    state <= IDLE;
                ADDRESS_WAIT: if (!ahold)
                    state <= T1;
                INTA_GAP: begin
                    inta_wait <= inta_wait + 2'd1;
                    if (inta_wait == 2'd3)
                        state <= ahold ? ADDRESS_WAIT : T1;
                end
                BACKOFF: begin
                    if (backoff_resume == ADDRESS_WAIT && !ahold)
                        state <= T1;
                    else
                        state <= backoff_resume;
                end
                default: state <= IDLE;
            endcase
        end
    end
`ifdef FORMAL_BUS32
    logic past_valid = 1'b0;
    logic previous_reset, previous_hold, previous_burst, previous_repeat, previous_backoff;
    logic previous_address_hold, previous_ack_first, previous_address_wait, previous_check_parity;
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        previous_check_parity <= check_parity;
        previous_reset <= !rst_n;
        previous_hold <= hlda && hold && boff_n;
        previous_backoff <= rst_n && !boff_n;
        previous_address_hold <= rst_n && ahold;
        previous_ack_first <= pin_ready && inta_first;
        previous_address_wait <= pin_ready && !inta_first && more_data && !ready_n && ahold;
        previous_burst <= pin_ready && !inta_first && more_data && ready_n;
        previous_repeat <= pin_ready && !inta_first && more_data && !ready_n && !ahold;
    end

    always_comb begin
        if (!past_valid)
            assume (!rst_n);
        assert (!past_valid || !hlda || (!bus_oe && !d_oe && !mem_ready && ads_n));
        if (past_valid && !previous_check_parity)
            assert (pchk_n);
        assert (!mem_ready || (ads_n && bus_oe && remaining == 0));
        if (past_valid && rst_n && partial) begin
            assert (pending != 0);
            assert (!hlda);
        end
        if (past_valid && rst_n) begin
            if (previous_reset)
                assert (state == IDLE);
            if (previous_backoff)
                assert (!bus_oe && !d_oe && !hlda && ads_n && !mem_ready);
            if (previous_hold)
                assert (hlda);
            if (previous_address_hold)
                assert (!addr_oe);
            if (previous_ack_first)
                assert (state == INTA_GAP && inta_second);
            if (previous_address_wait)
                assert (state == ADDRESS_WAIT);
            if (previous_burst)
                assert (state == T2);
            if (previous_repeat)
                assert (state == T1);
        end
    end
`endif
endmodule
