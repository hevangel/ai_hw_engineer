// Pentium Pro package at the transaction boundary. RESET follows V3 table
// 8-1. The L2 tag sweep completes before the first reset-vector fetch.
module p6_chip
    import p6_pkg::*;
#(parameter int L2_KB = DEFAULT_L2_KB, parameter int IOQ = 4) (
`ifdef PENTIUM_II
    output logic bus_tick, l2_tick,
`endif
    output logic lock_req,                       // exclusive access until deasserted
    input  logic lock_grant,
    // Non-allocating memory cycle. The agent supplies the addressed bytes
    // and accepts masked writes only in a clock with nc_v and nc_grant.
    output logic nc_v, nc_write,
    output logic [2:0] nc_type,
    output logic [35:5] nc_pa,
    output logic [31:0] nc_be,
    output logic [255:0] nc_wdata,
    input  logic nc_grant,
    input  logic [255:0] nc_rdata,
    input  logic elect, application_processor,   // run MP election or use external role on RESET
    input  logic mp_error,                       // agent broadcasts boot protocol errors
    output logic mp_shutdown,
    input  logic [3:0] apic_id,
    output logic tx_valid, rx_hit, rx_retry, rx_focus, apic_smi, apic_init,
    output apic_msg_t tx_msg,
    input  logic tx_ready, rr_valid, rx_valid,
    input  logic [1:0] tx_status,
    input  logic [31:0] rr_data,
    input  apic_msg_t rx_msg,
    output logic [7:0] apr,
    output logic [31:0] rx_rdata,
    output logic berr, binit,
    input  logic mc_valid, mc_uc, mc_pcc,
    input  logic [2:0] mc_bank,
    input  logic [35:0] mc_addr,
    input  logic [15:0] mc_code,
    input  logic clk, rst_n,
    input  logic intr, nmi, init_pin,
    input  logic          inta_ready,            // intr_vec valid on inta && inta_ready
    input  logic [7:0] intr_vec,
    input  logic ignne_n,
    output logic inta, ferr_n, halted,
    output logic [31:0] vector, vector_eip, cr2,
    output logic [3:0] pf_err,
    output logic io_v, io_write,
    output logic [15:0] io_port,
    output logic [1:0] io_size,
    output logic [31:0] io_wdata,
    input  logic io_ready,
    input  logic [31:0] io_rdata,
    output logic req, own, write_line,
    output logic [2:0] id,
    output logic [35:3] pa,
    input  logic grant, rsp, shared_line,
    input  logic [1:0] response,
    input  logic [2:0] rid,
    input  logic [63:0] data_in,
    input  logic snoop, invalidate,
    input  logic [35:5] snoop_pa,
    output logic snoop_ready, snoop_done, hit, hitm, data_v, intervention,
    output logic [1:0] beat,
    output logic [63:0] data_out,
    input  logic data_ready
);
    // The boot protocol owns the APIC message port until the final
    // broadcast. The local APIC then listens even while an AP waits.
    logic bsp, active, mp_tx, mp_hit, local_tx, local_hit, local_retry;
    apic_msg_t mp_msg, local_msg;
    p6_mp mp (.*, .tx_valid(mp_tx), .tx_msg(mp_msg), .rx_hit(mp_hit));
    assign tx_valid = active ? mp_tx : local_tx;
    assign tx_msg = active ? mp_msg : local_msg;
    assign rx_hit = active ? mp_hit : local_hit;
    assign rx_retry = !active && local_retry;

    // A SIPI can arrive before the L2 tag sweep completes. Hold reset
    // an extra clock after it to install the selected CS and hidden base.
    // INIT reuses the elected role. Wait for the current instruction
    // and senior stores before resetting the execution pipeline.
    logic started, page_valid, init_pending, init_done, init_q, warm;
    always_ff @(posedge clk) begin
        init_q <= init_pin;
        if (!rst_n || active) begin init_pending <= 0; warm <= 0; end
        else if (init_done) begin init_pending <= 0; warm <= 1; end
        else begin
            if (started) warm <= 0;
            if (started && (apic_init || (init_pin && !init_q))) init_pending <= 1;
        end
    end
    logic [7:0] start_page;
    always_ff @(posedge clk) begin
        if (!rst_n || active || init_done) begin
            started <= 0;
            page_valid <= 0;
            start_page <= 0;
        end else begin
            if ((bsp || page_valid) && !init_pin) started <= 1;
            if (!bsp && !page_valid && rx_hit && !rx_retry &&
                rx_msg.mode == 3'b110 && !rx_msg.trig) begin
                start_page <= rx_msg.vector;
                page_valid <= 1;
            end
        end
    end
    sys_t rst_sys;
    always_comb begin
        rst_sys = '0;
        rst_sys.efl = 2; rst_sys.fcw = 16'h037f;
        rst_sys.sel[1] = bsp ? 16'hf000 : {start_page, 8'b0};
        rst_sys.base[1] = bsp ? 32'hffff0000 : {12'b0, start_page, 12'b0};
        for (int i = 0; i < 6; i++) begin
            rst_sys.limit[i] = 32'hffff;
            rst_sys.attr[i] = 4'b0011;
        end
    end
    logic ready;
    logic rq_v, rq_own, rq_ready, rs_v, rs_shared, ev_v, ev_ready;
    logic sn_v, sn_inv, sn_hit, sn_hitm, irq_v, irq_ready, irs_v, iinv_v;
    logic [1:0] rq_id, rs_id, rs_chunk, irs_chunk;
    logic [35:3] rq_pa, irq_pa;
    logic [35:5] ev_pa, sn_pa, iinv_pa;
    logic [63:0] rs_d, irs_d;
    logic [255:0] ev_d, sn_d;
    logic bus_error;
    logic [35:3] bus_error_pa;
    logic [5:0] bus_error_type;
    logic wb_idle, cache_done, cache_wb, l2_flush;
    logic brq_v, brq_own, brq_ready, brs_v, brs_shared, bwb_v, bwb_ready;
    logic [2:0] brq_id, brs_id;
    logic [35:3] brq_pa;
    logic [1:0] brs_chunk;
    logic [63:0] brs_d;
    logic [35:5] bwb_pa, bsn_pa;
    logic [255:0] bwb_d, bsr_d;
    logic bsn_v, bsn_inv, bsn_ready, bsr_v, bsr_hit, bsr_hitm;

`ifdef PENTIUM_II
    // ASSUMPTION: integer sampling of 3.5:1 on core edges 0,3,7,10,...
    logic [2:0] phase;
    logic odd;
    assign bus_tick = rst_n && (phase == 0 || phase == 3);
    assign l2_tick = rst_n && !odd;
    always_ff @(posedge clk) begin
        phase <= !rst_n || phase == 6 ? 0 : phase + 1'b1;
        odd <= rst_n && !odd;
    end

    // The bus queue runs on the core clock. A return on an odd edge
    // waits one clock for L2. No second beat can arrive that soon.
    logic held, held_shared, probe_done, report_due;
    logic [2:0] held_id;
    logic [1:0] held_chunk;
    logic [63:0] held_d;
    always_ff @(posedge clk) begin
        held <= rst_n && brs_v && !l2_tick;
        if (brs_v && !l2_tick)
            {held_id, held_chunk, held_shared, held_d} <= {brs_id, brs_chunk, brs_shared, brs_d};
        // L2 keeps hit/hitm stable until the next probe.
        report_due <= rst_n && !bus_tick && (report_due || probe_done);
    end
    assign snoop_done = bus_tick && (report_due || probe_done);
`else
    localparam bit bus_tick = 1, l2_tick = 1;
`endif

    /* verilator lint_off PINCONNECTEMPTY */
    p6_core #(.POWER_ON(1), .L2_KB(L2_KB)) core (.*, .nc_grant(nc_grant && bus_tick),
        .io_ready(io_ready && bus_tick), .warm(warm && rst_n && !started), .apic_rst_n(rst_n && !active),
        .tx_valid(local_tx), .tx_msg(local_msg), .tx_ready(tx_ready && !active),
        .rx_valid(rx_valid && !active), .rx_hit(local_hit), .rx_retry(local_retry),
        .rst_n(rst_n && ready && started), .rst_eip(bsp ? 32'hfff0 : 32'd0));
    /* verilator lint_on PINCONNECTEMPTY */
    p6_l2 #(.SETS(L2_KB * 8)) l2 (.*, .advance(l2_tick)
`ifdef PENTIUM_II
        , .brs_v(held || brs_v), .brs_id(held ? held_id : brs_id),
        .brs_chunk(held ? held_chunk : brs_chunk), .brs_shared(held ? held_shared : brs_shared),
        .brs_d(held ? held_d : brs_d)
`endif
    );
    p6_bus #(.IOQ(IOQ)) bus (.*, .grant(bus_tick && grant), .rsp(bus_tick && rsp),
        .data_ready(bus_tick && data_ready), .snoop(bus_tick && snoop)
`ifdef PENTIUM_II
        , .snoop_done(probe_done)
`endif
    );
endmodule
