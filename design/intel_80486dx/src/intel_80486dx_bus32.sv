// 32-bit native transfer sequencer for Intel 240440-002 §§7.2.1–7.2.4.
module intel_80486dx_bus32 (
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
    input  logic        ready_n,
    input  logic        brdy_n,
    input  logic        hold,
    input  logic [31:0] d_i,
    output logic        hlda,
    output logic        bus_oe,
    output logic        ads_n,
    output logic        blast_n,
    output logic        lock_n,
    output logic [31:2] a_o,
    output logic [3:0]  be_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        pcd_o,
    output logic        pwt_o,
    output logic [31:0] d_o,
    output logic        d_oe
);
    typedef enum logic [1:0] {IDLE, T1, T2, BUS_HOLD} state_t;
    state_t state;
    logic ken_sample, more_words, active;

    // ASSUMPTION: A transaction stays stable until its accepted data edge.
    // The controller presents any continuation beat by the next clock.
    assign active = state == T1 || state == T2;
    assign more_words = (mem_fill_first && ken_sample) || (mem_fill_follow && !mem_fill_last);
    assign mem_ready = rst_n && state == T2 && mem_valid && (!ready_n || !brdy_n);
    assign mem_rdata = d_i;
    assign mem_cacheable = ken_sample;

    assign hlda = rst_n && state == BUS_HOLD;
    assign bus_oe = rst_n && !hlda;
    assign ads_n = !(rst_n && mem_valid && (state == T1));
    assign blast_n = !(rst_n && state == T2 && mem_valid && !more_words);
    assign lock_n = !(bus_oe && (mem_locked || mem_inta));
    assign a_o = mem_addr;
    assign be_n = ~mem_be;
    assign mio_o = !mem_io && !mem_inta && !mem_special;
    assign dc_o = !mem_fetch && !mem_inta && !mem_special;
    assign wr_o = mem_write;
    assign pcd_o = mem_pcd;
    assign pwt_o = mem_pwt;
    assign d_o = mem_wdata;
    assign d_oe = bus_oe && active && mem_valid && mem_write && !mem_special;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            ken_sample <= 1'b0;
        end else begin
            ken_sample <= !ken_n;
            case (state)
                IDLE: begin
                    if (hold && !mem_locked && !mem_inta)
                        state <= BUS_HOLD;
                    else if (mem_valid)
                        state <= T1;
                end
                T1: state <= T2;
                T2: if (mem_ready) begin
                    if (more_words)
                        state <= ready_n ? T2 : T1;
                    else
                        state <= IDLE;
                end
                BUS_HOLD: if (!hold)
                    state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
`ifdef FORMAL_BUS32
    logic past_valid = 1'b0;
    logic previous_reset, previous_hold, previous_burst, previous_repeat;
    always_ff @(posedge clk) begin
        past_valid <= 1'b1;
        previous_reset <= !rst_n;
        previous_hold <= hlda && hold;
        previous_burst <= mem_ready && more_words && ready_n;
        previous_repeat <= mem_ready && more_words && !ready_n;
    end

    always_comb begin
        if (!past_valid)
            assume (!rst_n);
        assert (!past_valid || !hlda || (!bus_oe && !d_oe && !mem_ready && ads_n));
        assert (!mem_ready || (ads_n && bus_oe));
        if (past_valid && rst_n) begin
            if (previous_reset)
                assert (state == IDLE);
            if (previous_hold)
                assert (hlda);
            if (previous_burst)
                assert (state == T2);
            if (previous_repeat)
                assert (state == T1);
        end
    end
`endif
endmodule
