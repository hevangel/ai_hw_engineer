// Am5x86 32-bit bus sequencer (AMD 19751C sections 4.8 to 4.10).
//
// Two transfer contexts share the pins: context 0 carries processor cycles
// and copy-backs, context 1 the write-back that a snoop demands. Context 1
// wins whenever no cycle is running, including after BOFF# and between the
// cycles of a transfer that AHOLD suspended; context 0 then resumes at the
// doubleword (or byte lanes) that it had reached.
//
// The module runs on the core clock. bus_en marks the core clock that ends at
// a rising edge of the CLK pin; only there are pins sampled and pin state
// changed, and only there does a ready reach the cache controller.
module amd_am5x86_bus (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        bus_en,
    input  logic        write_back,

    input  logic        mem_valid,
    input  logic        mem_stall,     // keep the next processor cycle back
    input  logic        mem_fill_first,
    input  logic        mem_fill_follow,
    input  logic        mem_fill_last,
    input  logic        mem_copy_back,
    input  logic        mem_snooped,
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
    output logic        mem_exclusive,
    output logic        mem_awaiting,

    input  logic        wb_valid,
    input  logic        wb_last,
    input  logic [31:2] wb_addr,
    input  logic [31:0] wb_data,
    output logic        wb_ready,
    input  logic        hitm,

    input  logic        ken_n,
    input  logic        wb_wt_n,
    input  logic        bs8_n,
    input  logic        bs16_n,
    input  logic        ready_n,
    input  logic        brdy_n,
    input  logic        hold,
    input  logic        ahold,
    input  logic        boff_n,
    input  logic [31:0] d_i,
    input  logic [3:0]  dp_i,
    input  logic        eads_n,
    input  logic        inv,
    input  logic [31:4] a_i,
    // Snoop request for the cache: pending for the whole clock after EADS#,
    // valid in its last core clock so that HITM# changes with CLK.
    output logic        snoop_pending,
    output logic        snoop_valid,
    output logic [31:4] snoop_addr,
    output logic        snoop_invalidate,
    output logic        hlda,
    output logic        breq,
    output logic        bus_oe,
    output logic        addr_oe,
    output logic        ads_n,
    output logic        blast_n,
    output logic        plock_n,
    output logic        lock_n,
    output logic        cache_n,
    output logic [31:2] a_o,
    output logic [3:0]  be_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        pcd_o,
    output logic        pwt_o,
    output logic [31:0] d_o,
    output logic [3:0]  dp_o,
    output logic        d_oe,
    output logic        pchk_n
);
    typedef enum logic [2:0] {IDLE, T1, T2, BUS_HOLD, BACKOFF, INTA_GAP} state_t;
    state_t state;

    logic sel;                    // context of the running cycle
    logic busy;                   // context 0 transfer in progress
    logic started, wb_started;    // first data edge seen
    logic partial, fill_started, exclusive_q;
    logic [3:0] pending;
    logic [31:0] read_latched, read_merged;
    logic inta_second, inta_first, gap_pending;
    logic [1:0] inta_wait;
    logic address_held, drive_address, lock_begun, ads_recent, breq_q;
    logic ken_sample, bs8_sample, bs16_sample;

    logic active, cycle_valid, pin_ready, more_data, whole_line;
    logic [3:0] requested, first_lane, width_mask, transfer_mask, remaining;
    logic start_wb, start_mem, start_hold, choosing, snoop_window;
    logic [3:0] parity_mismatch;
    logic check_parity;

    assign active = state == T1 || state == T2;
    assign cycle_valid = sel ? wb_valid : mem_valid;
    assign pin_ready = rst_n && bus_en && boff_n && state == T2 && cycle_valid && (!ready_n || !brdy_n);

    // BS8#/BS16# do not apply to copy-backs and write-backs (section 3).
    assign whole_line = sel || mem_copy_back;
    // At the first data edge of a line fill all byte lanes are wanted, even
    // though BE# still shows the operand.
    assign requested = whole_line ? 4'b1111 :
                       partial ? pending :
                       (mem_fill_first && ken_sample ? 4'b1111 : mem_be);
    assign first_lane = requested & (4'b0 - requested);
    assign width_mask = whole_line || mem_special || mem_inta ? 4'b1111 :
                        bs8_sample ? first_lane :
                        bs16_sample ? (|requested[1:0] ? 4'b0011 : 4'b1100) : 4'b1111;
    assign transfer_mask = requested & width_mask;
    assign remaining = requested & ~transfer_mask;
    assign more_data = sel ? !wb_last :
                       (|remaining) ||
                       (mem_fill_first && (started ? fill_started : ken_sample)) ||
                       (mem_fill_follow && !mem_fill_last);
    assign inta_first = !sel && mem_inta && !inta_second;
    assign mem_ready = pin_ready && !sel && remaining == 4'b0 && !inta_first;
    assign wb_ready = pin_ready && sel;
    assign mem_cacheable = mem_fill_first && started ? fill_started : ken_sample;
    assign mem_exclusive = started ? exclusive_q : wb_wt_n;
    assign mem_awaiting = state == T2 && !sel && !started;
    assign mem_rdata = partial ? read_merged : d_i;

    always_comb begin
        read_merged = partial ? read_latched : '0;
        for (int lane = 0; lane < 4; lane++)
            if (transfer_mask[lane])
                read_merged[8 * lane +: 8] = d_i[8 * lane +: 8];
    end

    // Arbitration at a cycle boundary. A copy-back that a snoop waits for may
    // start under AHOLD like a write-back. HOLD waits for the end of a
    // transfer, of a locked sequence and of a demanded write-back.
    assign choosing = state == IDLE || (state == BACKOFF && !gap_pending) ||
                      (state == INTA_GAP && inta_wait == 2'd3);
    assign start_hold = state == IDLE && hold && !busy && !hitm && !mem_locked && !mem_inta;
    assign start_wb = choosing && !start_hold && wb_valid;
    assign start_mem = choosing && !start_hold && !wb_valid && mem_valid && !mem_stall &&
                       (!ahold || mem_snooped);

    assign hlda = rst_n && state == BUS_HOLD;
    assign breq = rst_n && breq_q;
    assign bus_oe = rst_n && !hlda && state != BACKOFF;
    // Section 4.8.5.2: the processor drives the address of a demanded
    // write-back while AHOLD stays asserted.
    assign addr_oe = bus_oe && (!address_held || (active && drive_address));
    assign ads_n = !(rst_n && cycle_valid && state == T1);
    assign plock_n = write_back || !(bus_oe && state == T2 && cycle_valid && more_data);
    assign blast_n = !(rst_n && state == T2 && cycle_valid && !more_data);
    // A line write ahead of the first locked cycle is not itself locked. One
    // that interrupts a locked sequence leaves LOCK# low.
    // Between cycles LOCK# keeps its level until the next CLK edge.
    assign lock_n = !(bus_oe && (lock_begun ||
                                 (active && !whole_line && (mem_inta || mem_locked))));
    assign cache_n = !(write_back && active && cycle_valid &&
                       (sel ? !wb_started : !started && (mem_fill_first || mem_copy_back)));
    assign a_o = sel ? wb_addr : mem_inta ? {29'b0, !inta_second} : mem_addr;
    assign be_n = whole_line ? 4'b0000 : mem_inta ? 4'b1110 : ~(partial ? pending : mem_be);
    assign mio_o = whole_line || (!mem_io && !mem_inta && !mem_special);
    assign dc_o = whole_line || (!mem_fetch && !mem_inta && !mem_special);
    assign wr_o = sel || mem_write;
    // ASSUMPTION: A14. PCD and PWT are low in write-back and copy-back cycles.
    assign pcd_o = !whole_line && mem_pcd;
    assign pwt_o = !whole_line && mem_pwt;
    assign d_o = sel ? wb_data : mem_wdata;
    // Write data is driven from the second clock of the cycle.
    assign d_oe = bus_oe && state == T2 && cycle_valid && wr_o && (whole_line || !mem_special);

    // Section 3, EADS# and Table 2: recognized in bus hold, address hold and
    // back-off, but not while HITM# is active, in the clock after ADS# or in
    // the clock after another valid EADS#. HITM# follows two clocks after
    // EADS#. Write-through mode keeps the 486 rule (any clock).
    assign snoop_window = !write_back ||
                          ((hlda || address_held || state == BACKOFF) &&
                           !hitm && !ads_recent && !snoop_pending);
    assign snoop_valid = snoop_pending && bus_en;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            snoop_pending <= 1'b0;
        end else if (bus_en) begin
            snoop_pending <= !eads_n && snoop_window;
            snoop_addr <= addr_oe ? a_o[31:4] : a_i;
            snoop_invalidate <= inv;
        end
    end

    for (genvar lane = 0; lane < 4; lane++) begin : parity_lane
        assign dp_o[lane] = ^d_o[8 * lane +: 8];
        assign parity_mismatch[lane] = dp_i[lane] ^ (^d_i[8 * lane +: 8]);
    end
    assign check_parity = pin_ready && !wr_o && !mem_inta && !mem_special;

    always_ff @(posedge clk) begin
        if (!rst_n)
            pchk_n <= 1'b1;
        else if (bus_en)
            pchk_n <= !(check_parity && |(parity_mismatch & transfer_mask));
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            sel <= 1'b0;
            busy <= 1'b0;
            started <= 1'b0;
            wb_started <= 1'b0;
            partial <= 1'b0;
            fill_started <= 1'b0;
            exclusive_q <= 1'b0;
            pending <= '0;
            read_latched <= '0;
            inta_second <= 1'b0;
            inta_wait <= '0;
            gap_pending <= 1'b0;
            address_held <= 1'b0;
            drive_address <= 1'b0;
            lock_begun <= 1'b0;
            ads_recent <= 1'b0;
            ken_sample <= 1'b0;
            bs8_sample <= 1'b0;
            bs16_sample <= 1'b0;
            breq_q <= 1'b0;
        end else if (bus_en) begin
            breq_q <= (mem_valid && !(mem_ready && !more_data)) ||
                      (wb_valid && !(wb_ready && wb_last));
            address_held <= ahold;
            ads_recent <= state == T1;
            ken_sample <= !ken_n;
            bs8_sample <= !bs8_n;
            bs16_sample <= !bs16_n;
            if (!mem_locked && !mem_inta)
                lock_begun <= 1'b0;
            else if (state == T1 && !whole_line)
                lock_begun <= 1'b1;

            // BOFF# overrides a data edge in the same clock. Data already
            // taken stays, so the cycle restarts where it left off.
            if (!boff_n) begin
                state <= BACKOFF;
                if (state == INTA_GAP)
                    gap_pending <= 1'b1;
            end else if (start_hold) begin
                state <= BUS_HOLD;
            end else if (start_wb || start_mem) begin
                state <= T1;
                sel <= start_wb;
                drive_address <= start_wb || mem_snooped;
                if (start_mem)
                    busy <= 1'b1;
            end else case (state)
                T1: state <= T2;
                T2: if (pin_ready && sel) begin
                    wb_started <= !wb_last;
                    if (wb_last)
                        state <= IDLE;
                    else if (!ready_n)
                        state <= T1;
                end else if (pin_ready) begin
                    started <= more_data;
                    if (!started) begin
                        fill_started <= mem_fill_first && ken_sample;
                        exclusive_q <= wb_wt_n;
                    end
                    partial <= |remaining;
                    pending <= remaining;
                    read_latched <= read_merged;
                    busy <= more_data || inta_first;
                    if (inta_first) begin
                        // 486 behaviour: four idle clocks between the two
                        // locked interrupt acknowledge cycles.
                        inta_second <= 1'b1;
                        inta_wait <= '0;
                        state <= INTA_GAP;
                    end else if (more_data) begin
                        if (!ready_n) begin
                            state <= ahold && !mem_snooped ? IDLE : T1;
                            drive_address <= mem_snooped;
                        end
                    end else begin
                        inta_second <= 1'b0;
                        state <= IDLE;
                    end
                end
                BUS_HOLD: if (!hold)
                    state <= IDLE;
                INTA_GAP: if (inta_wait != 2'd3)
                    inta_wait <= inta_wait + 2'd1;
                BACKOFF: begin
                    gap_pending <= 1'b0;
                    state <= gap_pending ? INTA_GAP : IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
`ifdef FORMAL_BUS
    logic past_valid = 1'b0;
    logic previous_reset, previous_hold, previous_burst, previous_backoff, previous_wb_choice;
    logic previous_address_hold, previous_demand;
    // Processor-side contract, followed on every core clock
    logic owed_mem, owed_line, owed_wb, owed_snooped;
    logic [47:0] request, previous_request;
    assign request = {mem_copy_back, mem_fill_first, mem_fill_follow, mem_fill_last, mem_write,
                      mem_io, mem_fetch, mem_locked, mem_inta, mem_special, mem_addr, mem_be,
                      mem_pcd, mem_pwt, 2'b0};
    always_ff @(posedge clk) begin
        owed_mem <= rst_n && mem_valid && !mem_ready;
        owed_line <= rst_n && mem_valid && mem_ready && mem_copy_back && !mem_fill_last;
        owed_wb <= rst_n && wb_valid && !(wb_ready && wb_last);
        owed_snooped <= rst_n && mem_snooped && !(mem_ready && mem_fill_last);
        previous_request <= request;
    end
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        if (!rst_n || bus_en) begin
        previous_reset <= !rst_n;
        previous_hold <= rst_n && hlda && hold && boff_n;
        previous_backoff <= rst_n && !boff_n;
        previous_address_hold <= rst_n && ahold;
        previous_demand <= rst_n && (wb_valid || mem_snooped);
        previous_burst <= rst_n && pin_ready && !inta_first && more_data && ready_n;
        previous_wb_choice <= rst_n && state == IDLE && wb_valid && boff_n;
        end
    end

    always_comb begin
        if (!past_valid)
            assume (!rst_n);
        // Controller contract.
        assume (!owed_mem || (mem_valid && request == previous_request));
        assume (!owed_line || (mem_valid && mem_copy_back));
        assume (!owed_wb || wb_valid);
        assume (!owed_snooped || mem_snooped);
        assume (hitm == (wb_valid || mem_snooped));
        assume (!mem_snooped || (mem_copy_back && !wb_valid));
        assume (!mem_copy_back || (mem_valid && mem_fill_follow && mem_write && !mem_fill_first
                                   && !mem_io && !mem_special && !mem_inta));
        assume (!sel || !active || wb_valid);
        assume (!busy || mem_valid);
        assert (!hlda || (!bus_oe && !d_oe && !mem_ready && !wb_ready && ads_n));
        assert (!(mem_ready && wb_ready));
        assert (!d_oe || state == T2);
        if (past_valid && rst_n) begin
            if (previous_reset)
                assert (state == IDLE);
            if (previous_backoff)
                assert (!bus_oe && !d_oe && !hlda && ads_n && !mem_ready && !wb_ready);
            if (previous_hold)
                assert (hlda);
            // Under AHOLD the address is driven only for a demanded write-back.
            if (previous_address_hold && addr_oe)
                assert (sel || mem_copy_back);
            // HLDA is never granted while a write-back is demanded.
            if (hlda && !previous_hold && previous_demand)
                assert (0);
            if (previous_burst)
                assert (state == T2);
            if (previous_wb_choice)
                assert (state == T1 && sel && addr_oe);
        end
    end
`endif
endmodule
