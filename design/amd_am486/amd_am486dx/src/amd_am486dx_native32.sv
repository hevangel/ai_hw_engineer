// PGA-style Am486DX Bx interface. Board wiring uses the explicit enables.
module amd_am486dx_native32 (
    input  logic         clk,
    input  logic         reset,
    input  logic         intr,
    input  logic         nmi,
    input  logic         ignne_n,
    input  logic         a20m_n,
    output logic         ferr_n,
    input  logic         flush_n,
    input  logic         ken_n,
    input  logic         bs8_n,
    input  logic         bs16_n,
    input  logic         ready_n,
    input  logic         brdy_n,
    input  logic         hold,
    input  logic         ahold,
    input  logic         eads_n,
    input  logic [31:2]  a_i,
    input  logic         boff_n,
    input  logic [31:0]  d_i,
    input  logic [3:0]   dp_i,
    input  logic         tck,
    input  logic         por_n,
    input  logic         tms,
    input  logic         tdi,
    output logic         tdo,
    output logic         tdo_oe,
    output logic         misc_oe,
    output logic         hlda,
    output logic         breq,
    output logic         bus_oe,
    output logic         addr_oe,
    output logic         ads_n,
    output logic         blast_n,
    output logic         plock_n,
    output logic         lock_n,
    output logic [31:2]  a_o,
    output logic [3:0]   be_n,
    output logic         mio_o,
    output logic         dc_o,
    output logic         wr_o,
    output logic         pcd_o,
    output logic         pwt_o,
    output logic [31:0]  d_o,
    output logic [3:0]   dp_o,
    output logic         dp_oe,
    output logic         pchk_n,
    output logic         d_oe,
    output logic         retire,
    output logic         halted,
    output logic         shutdown,
    output logic [1791:0] debug_state
);
    // Packed in manual §8.5.5 order, TDI (MSB) to TDO (LSB).
    typedef struct packed {
        logic wrctl, abusctl, busctl, miscctl;
        logic ads_n, blast_n, plock_n, lock_n, pchk_n;
        logic brdy_n, boff_n, bs16_n, bs8_n, ready_n, ken_n;
        logic hold, ahold, clk, hlda, wr, breq, be0_n;
        logic be1_n, be2_n, be3_n;
        logic mio, dc, pwt, pcd;
        logic eads_n, a20m_n, reset, flush_n, intr, nmi;
        logic ferr_n, ignne_n;
        logic [7:0] d31_24;
        logic dp3;
        logic [7:0] d23_16;
        logic dp2;
        logic [7:0] d15_8;
        logic dp1;
        logic [7:0] d7_0;
        logic dp0;
        logic [31:6] a31_6;
        logic reserved;
        logic [5:2] a5_2;
    } boundary_t;

    boundary_t captured;
    // Input-only cells share the scan latch but have no pin drivers.
    /* verilator lint_off UNUSEDSIGNAL */
    boundary_t scanned;
    /* verilator lint_on UNUSEDSIGNAL */
    logic extest_active;
    logic rst_n, flush, snoop_valid;
    logic [31:4] snoop_addr;
    logic mem_valid, mem_fill_first, mem_fill_follow, mem_fill_last;
    logic mem_write, mem_io, mem_fetch, mem_locked, mem_inta, mem_special, mem_pcd, mem_pwt;
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata, mem_rdata;
    logic mem_ready, mem_cacheable;

    logic core_addr_oe, core_bus_oe, core_data_oe, core_parity_oe;
    logic core_hlda, core_breq, core_pchk_n, core_ferr_n;
    logic core_ads_n, core_blast_n, core_plock_n, core_lock_n;
    logic core_mio, core_dc, core_wr, core_pcd, core_pwt;
    logic [31:2] core_address, sampled_address;
    logic [31:0] core_data, sampled_data;
    logic [3:0] core_be_n, core_parity, sampled_parity;

    assign rst_n = !reset;
    assign flush = !flush_n;
    assign snoop_valid = !eads_n && !extest_active;
    assign snoop_addr = core_addr_oe ? core_address[31:4] : a_i[31:4];

    amd_am486dx processor (.ferr_n(core_ferr_n), .*);
    i486_reference_bus32 bus (
        .boff_n(boff_n && !extest_active),
        .hlda(core_hlda), .breq(core_breq), .bus_oe(core_bus_oe), .addr_oe(core_addr_oe),
        .ads_n(core_ads_n), .blast_n(core_blast_n), .plock_n(core_plock_n), .lock_n(core_lock_n),
        .a_o(core_address), .be_n(core_be_n), .mio_o(core_mio), .dc_o(core_dc), .wr_o(core_wr),
        .pcd_o(core_pcd), .pwt_o(core_pwt), .d_o(core_data), .dp_o(core_parity),
        .d_oe(core_data_oe), .dp_oe(core_parity_oe), .pchk_n(core_pchk_n), .*
    );

    // Boundary muxes keep the normal core signals and scan latches independent.
    assign addr_oe = extest_active ? !scanned.abusctl : core_addr_oe;
    assign bus_oe = extest_active ? !scanned.busctl : core_bus_oe;
    assign misc_oe = !extest_active || !scanned.miscctl;
    assign d_oe = extest_active ? !scanned.wrctl : core_data_oe;
    assign dp_oe = extest_active ? !scanned.wrctl : core_parity_oe;
    assign a_o = extest_active ? {scanned.a31_6, scanned.a5_2} : core_address;
    assign d_o = extest_active ? {scanned.d31_24, scanned.d23_16, scanned.d15_8, scanned.d7_0}
                               : core_data;
    assign dp_o = extest_active ? {scanned.dp3, scanned.dp2, scanned.dp1, scanned.dp0} : core_parity;
    assign be_n = extest_active ? {scanned.be3_n, scanned.be2_n, scanned.be1_n, scanned.be0_n} : core_be_n;
    assign ads_n = extest_active ? scanned.ads_n : core_ads_n;
    assign blast_n = extest_active ? scanned.blast_n : core_blast_n;
    assign plock_n = extest_active ? scanned.plock_n : core_plock_n;
    assign lock_n = extest_active ? scanned.lock_n : core_lock_n;
    assign mio_o = extest_active ? scanned.mio : core_mio;
    assign dc_o = extest_active ? scanned.dc : core_dc;
    assign wr_o = extest_active ? scanned.wr : core_wr;
    assign pcd_o = extest_active ? scanned.pcd : core_pcd;
    assign pwt_o = extest_active ? scanned.pwt : core_pwt;
    assign breq = extest_active ? scanned.breq : core_breq;
    assign hlda = extest_active ? scanned.hlda : core_hlda;
    assign pchk_n = extest_active ? scanned.pchk_n : core_pchk_n;
    assign ferr_n = extest_active ? scanned.ferr_n : core_ferr_n;

    assign sampled_address = addr_oe ? a_o : a_i;
    assign sampled_data = d_oe ? d_o : d_i;
    assign sampled_parity = dp_oe ? dp_o : dp_i;
    assign captured = '{
        wrctl: !d_oe, abusctl: !addr_oe, busctl: !bus_oe, miscctl: !misc_oe,
        ads_n: ads_n, blast_n: blast_n, plock_n: plock_n, lock_n: lock_n, pchk_n: pchk_n,
        brdy_n: brdy_n, boff_n: boff_n, bs16_n: bs16_n, bs8_n: bs8_n,
        ready_n: ready_n, ken_n: ken_n,
        hold: hold, ahold: ahold, clk: clk, hlda: hlda, wr: wr_o, breq: breq, be0_n: be_n[0],
        be1_n: be_n[1], be2_n: be_n[2], be3_n: be_n[3], mio: mio_o, dc: dc_o, pwt: pwt_o, pcd: pcd_o,
        eads_n: eads_n, a20m_n: a20m_n, reset: reset, flush_n: flush_n, intr: intr, nmi: nmi,
        ferr_n: ferr_n, ignne_n: ignne_n,
        d31_24: sampled_data[31:24], dp3: sampled_parity[3],
        d23_16: sampled_data[23:16], dp2: sampled_parity[2],
        d15_8: sampled_data[15:8], dp1: sampled_parity[1],
        d7_0: sampled_data[7:0], dp0: sampled_parity[0],
        a31_6: sampled_address[31:6], reserved: 1'b0, a5_2: sampled_address[5:2]
    };

    amd_am486dx_tap #(.BOUNDARY_BITS($bits(boundary_t))) tap (
        .capture_pins(captured), .drive_pins(scanned), .*
    );
endmodule
