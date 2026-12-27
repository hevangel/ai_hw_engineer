// AMD Am5x86 (AMD-X5-133) at its synchronous bus pins, AMD 19751C.
//
// Pins keep the names of the data sheet, lower case, with _n for active-low
// signals. Bidirectional pins are split into _i, _o and an output enable.
// rst_n is the inverse of the active-high RESET pin.
//
// The core, x87 unit and cache run on core_clk, four times CLK (133 MHz from a
// 33 MHz bus) or three times CLK as CLKMUL selects. core_clk is not a package
// pin: it is the output of the on-chip phase-locked loop, which is analogue
// and not modelled. ASSUMPTION: A1. Its edges align with those of CLK.
module amd_am5x86 #(
    // ASSUMPTION: A3. The data sheet does not state the stepping digit.
    parameter logic [3:0] STEPPING = 4'h4
) (
    input  logic         clk,        // CLK pin, bus rate
    input  logic         core_clk,   // multiplied clock from the PLL
    input  logic         rst_n,
    input  logic         clkmul,     // high or open 3x, low 4x
    input  logic         wb_wt_n,    // high write-back, low or open write-through
    input  logic         up_n,       // Upgrade Present
    // Interrupts and power management
    input  logic         intr,
    input  logic         nmi,
    input  logic         smi_n,
    output logic         smiact_n,
    input  logic         sreset,
    input  logic         stpclk_n,
    input  logic         ignne_n,
    output logic         ferr_n,
    input  logic         a20m_n,
    input  logic         flush_n,
    // Snoop and arbitration
    input  logic         hold,
    input  logic         ahold,
    input  logic         eads_n,
    input  logic         inv,
    input  logic [31:4]  a_i,
    input  logic         boff_n,
    output logic         hlda,
    output logic         hitm_n,
    output logic         breq,
    // Data edges and sizing
    input  logic         ken_n,
    input  logic         bs8_n,
    input  logic         bs16_n,
    input  logic         ready_n,
    input  logic         brdy_n,
    input  logic [31:0]  d_i,
    input  logic [3:0]   dp_i,
    // Cycle definition
    output logic         ads_n,
    output logic         blast_n,
    output logic         plock_n,
    output logic         lock_n,
    output logic         cache_n,
    output logic [31:2]  a_o,
    output logic [3:0]   be_n,
    output logic         mio_o,
    output logic         dc_o,
    output logic         wr_o,
    output logic         pcd_o,
    output logic         pwt_o,
    output logic [31:0]  d_o,
    output logic [3:0]   dp_o,
    output logic         pchk_n,
    // Output enables
    output logic         always_oe,  // FERR#, HLDA, BREQ, PCHK#, SMIACT#
    output logic         bus_oe,     // cycle definition pins
    output logic         addr_oe,    // A31-A2
    output logic         d_oe,       // D31-D0 and DP3-DP0
    output logic         cache_oe,
    output logic         hitm_oe,
    // Observation, not package pins
    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic         stop_grant,
    output logic [1791:0] debug_state
);
    logic write_back_q, tripled_q, disabled;
    logic write_back, tripled;
    logic core_rst_n, bus_en;
    logic intr_q, nmi_q, smi_q, sreset_q, stpclk_q, ignne_n_q, a20m_n_q, flush_q;
    logic ferr_core_n, ferr_q;
    logic snoop_pending, snoop_valid, snoop_invalidate, hitm;
    logic [31:4] snoop_addr;
    logic smiact, smiact_q, smiact_dropped, mem_stall, driving, address_driving, data_driving;

    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last, mem_copy_back, mem_snooped;
    logic mem_write, mem_io, mem_fetch, mem_locked, mem_inta, mem_special, mem_pcd, mem_pwt;
    logic mem_ready, mem_cacheable, mem_exclusive, mem_awaiting;
    logic [31:2] mem_addr, wb_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata, wb_data;
    logic wb_valid, wb_last, wb_ready;

    // Straps are taken from the last clock of RESET. UP# low there, or FLUSH#
    // low (Tri-state Test mode), floats every output until the next RESET.
    assign write_back = rst_n ? write_back_q : wb_wt_n;
    assign tripled = rst_n ? tripled_q : clkmul;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            write_back_q <= wb_wt_n;
            tripled_q <= clkmul;
            disabled <= !up_n || !flush_n;
        end
    end

    amd_am5x86_clock clocks (
        .clk(clk), .core_clk(core_clk), .rst_n(rst_n), .tripled(tripled),
        .core_rst_n(core_rst_n), .bus_en(bus_en)
    );

    // ASSUMPTION: A11. An SMI# that waited for RSM can start the next SMM entry within a few
    // core clocks. SMIACT# is then still high for one CLK, before any cycle.
    assign mem_stall = smiact && smiact_q && smiact_dropped;

    // Requests are sampled, and slow status pins change, at CLK edges.
    always_ff @(posedge core_clk) begin
        if (!core_rst_n) begin
            {intr_q, nmi_q, smi_q, sreset_q, stpclk_q, flush_q, smiact_q} <= '0;
            {ignne_n_q, a20m_n_q, ferr_q} <= '1;
            smiact_dropped <= 1'b0;
        end else if (!bus_en) begin
            smiact_dropped <= smiact_dropped || !smiact;
        end else begin
            smiact_dropped <= 1'b0;
            intr_q <= intr;
            nmi_q <= nmi;
            smi_q <= !smi_n;
            sreset_q <= sreset;
            stpclk_q <= !stpclk_n;
            flush_q <= !flush_n && !disabled;
            ignne_n_q <= ignne_n;
            a20m_n_q <= a20m_n;
            smiact_q <= smiact && !mem_stall;
            ferr_q <= ferr_core_n;
        end
    end

    amd_am5x86_unit unit (
        .clk(core_clk), .rst_n(core_rst_n),
        .cpu_id(amd_am5x86_pkg::signature(tripled, write_back, STEPPING)),
        .intr(intr_q), .nmi(nmi_q), .smi(smi_q), .sreset(sreset_q), .stpclk(stpclk_q),
        .flush(flush_q), .ignne_n(ignne_n_q), .a20m_n(a20m_n_q), .ferr_n(ferr_core_n),
        .*
    );
    amd_am5x86_bus bus (
        .clk(core_clk), .rst_n(core_rst_n),
        .bus_oe(driving), .addr_oe(address_driving), .d_oe(data_driving), .*
    );

    assign ferr_n = ferr_q;
    assign smiact_n = !smiact_q;
    assign hitm_n = !hitm;
    // The outputs float until the straps have been taken once.
    assign always_oe = !disabled;
    assign bus_oe = driving && !disabled;
    assign addr_oe = address_driving && !disabled;
    assign d_oe = data_driving && !disabled;
    assign cache_oe = bus_oe && write_back;
    assign hitm_oe = !disabled && write_back;
endmodule
