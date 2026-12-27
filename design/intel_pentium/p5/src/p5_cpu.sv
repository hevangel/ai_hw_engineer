// Pentium P5 processor: core, data cache and bus unit behind the P5 bus
// pins (Intel 241428-003 ch. 5). The code cache is part of the core's
// prefetch stage. DBG_* signals and the retirement outputs are for benches.
module p5_cpu import p5_pkg::*; #(
    parameter bit TSC_RETIRE = 0,
    parameter bit FP_REF = 0,
    parameter bit APIC = 0               // 90 MHz and later parts: local APIC
) (
    input  logic clk, rst_n,
    // bus
    output logic ads_n, m_io_n, d_c_n, w_r_n, cache_n, lock_n, pcd, pwt,
    output logic [31:3] a,
    output logic [7:0] be_n,
    output logic [63:0] d_out,
    output logic d_oe,
    input  logic [63:0] d_in,
    input  logic brdy_n, ken_n, wb_wt_n, boff_n,
    // bus arbitration and inquiry
    input  logic hold, ahold, eads_n, inv,
    input  logic [31:5] a_in,
    output logic hlda, hit_n, hitm_n, breq,
    // interrupts: with intr_vector_valid high the vector comes with INTR and
    // no acknowledge cycles are run; systems with an 8259A tie it low.
    input  logic intr, intr_vector_valid,
    input  logic [7:0] intr_vector,
    output logic intr_ack, halted,
    input  logic nmi, smi_n, init, flush_n, a20m_n, ignne_n,
    output logic smiact_n, ferr_n,
    // parity, bus errors
    output logic [7:0] dp_out,
    input  logic [7:0] dp_in,
    input  logic dp_valid, ap_in, pen_n, buschk_n,
    output logic pchk_n, ap_out, apchk_n,
    // execution tracing (IU, IV, IBT, BT3-BT0) and performance monitoring
    output logic iu, iv, ibt,
    output logic [3:0] bt,
    output logic [1:0] pm,
    // local APIC (APIC = 1): APICEN and the ID are sampled at reset; INTR and
    // NMI become LINT0 and LINT1. Messages, see p5_apic.
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic apicen,
    input  logic [3:0] apic_id,
    output logic apic_tx_valid,
    output apic_msg_t apic_tx_msg,
    input  logic apic_tx_ready, apic_rr_valid,
    input  logic [1:0] apic_tx_status,
    input  logic [31:0] apic_rr_data,
    input  logic apic_rx_valid,
    input  apic_msg_t apic_rx_msg,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic apic_rx_hit, apic_rx_retry, apic_rx_focus,
    output logic [7:0] apic_apr,
    output logic [31:0] apic_rx_rdata,
    // bench observation
    output logic shutdown,
    input  logic dbg_single,
    output logic retire, retire2, unsupported,
    output logic [31:0] pc, next_pc,
    output logic [7:0] op,
    output logic [15:0] cs, ip, flags, ds, es, ss,
    output logic [31:0] eip_out, eflags_out,
    output logic [127:0] gpr, gpr_hi,
    output logic code32_out
);
    // Architectural state that only benches read, through the hierarchy.
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] cr0, gdtr_base, idtr_base, ldtr_base, fs_base, gs_base;
    logic [15:0] ldtr, ldtr_limit, gdtr_limit, idtr_limit;
    logic mem_split;
    logic [2:0] mem_split_index;
    logic [3:0] mem_split_bytes;
    logic mem_walk;
    /* verilator lint_on UNUSEDSIGNAL */

    logic mem_clean, mem_lock, mem_valid, mem_write, mem_word, mem_dword, mem_qword, mem_pcd, mem_pwt, mem_ready;
    logic [31:0] mem_addr;
    logic [63:0] mem_out, mem_in;
    logic io_valid, io_write, io_ready;
    logic [15:0] port;
    logic [31:0] io_out, io_in;
    logic [2:0] io_size;
    logic c_req, c_cacheable, c_pcd, c_pwt, c_done, c_line_valid, c_dirty, csnoop_hit;
    logic [31:3] c_addr;
    logic [255:0] r_line;
    logic [63:0] r_quad;
    logic [2:0] st_valid;
    logic [2:0][31:5] st_line;
    logic [1:0][31:0] p_addr, p_wdata, p_rdata;
    logic [31:0] p_whi, p_rhi;
    logic [1:0] p_wt, p_use, p_we, p_hit, p_wr_ok;
    logic [1:0][1:0] p_size;
    logic cache_off, flush_req, flush_wb, flush_done, sp_req, sp_done, lock_hold;
    logic [7:0] sp_be_n;
    logic inta_req, inta_done;
    logic [7:0] inta_vector;
    logic snp_valid, snp_inv, snp_hit, snp_mod, snp_pending;
    logic [31:5] snp_addr, s_addr;
    logic s_req, s_done;
    logic [255:0] s_wline;
    logic b_req, b_write, b_line, b_cacheable, b_lock, b_pcd, b_pwt, b_active, b_done, b_filled, b_wb;
    logic [31:3] b_addr;
    logic [7:0] b_be;
    logic [63:0] b_wdata;
    logic [255:0] b_wline;
    logic biu_busy;

    logic mc_set, bt_code32;
    logic [31:0] mc_addr, bt_target;
    logic [3:0] mc_type;
    perf_ext_t perf_ext;
    assign iu = retire;
    assign iv = retire2;
    always_comb begin
        perf_ext.rd_miss = b_req && b_done && !b_write && !mem_walk;
        perf_ext.wr_miss = b_req && b_done && b_write && !b_line && !mem_walk;
        perf_ext.write_back = s_done || (b_req && b_done && b_write && b_line);
        perf_ext.snoop = snp_valid;
        perf_ext.snoop_hit = snp_valid && snp_hit;
        perf_ext.bus_busy = biu_busy;
        perf_ext.locked_cycle = !ads_n && !lock_n;
        perf_ext.io_cycle = io_valid && io_ready;
        perf_ext.nc_read = b_req && b_done && !b_write && !b_filled;
        perf_ext.code_miss = c_done;
    end

    // Interrupt inputs of the core: the pins, or the local APIC. Data
    // accesses to page FEE00000h go to the APIC when it is enabled.
    logic core_intr, core_nmi, core_smi_n, core_init, core_vv, apic_sel, dc_ready;
    logic [7:0] core_vec;
    logic [63:0] dc_rdata;
    if (APIC) begin : g_apic
        logic en, irq, ext, sel_ext, in_ext, a_ready, a_nmi, a_smi, a_init;
        logic [7:0] a_vec;
        logic [31:0] a_rdata;
        always_ff @(posedge clk) begin
            if (!rst_n) en <= apicen;
            // The acknowledge cycles of an ExtINT outlast its request.
            if (!rst_n || inta_done || init) in_ext <= 0;
            else if (intr_ack && sel_ext && !intr_vector_valid) in_ext <= 1;
        end
        p5_apic apic (
            .clk, .rst_n, .init, .id_pins(apic_id),
            .req(apic_sel), .we(mem_write), .dword(mem_dword && !mem_qword && !mem_split), .addr(mem_addr[11:0]),
            .wdata(mem_out[31:0]), .rdata(a_rdata), .ready(a_ready),
            .lint0(intr), .lint1(nmi), .intr(irq), .extint(ext), .vector(a_vec),
            .ack(en && intr_ack && !sel_ext), .nmi(a_nmi), .smi(a_smi), .init_out(a_init),
            .tx_valid(apic_tx_valid), .tx_msg(apic_tx_msg), .tx_ready(apic_tx_ready), .tx_status(apic_tx_status),
            .rr_valid(apic_rr_valid), .rr_data(apic_rr_data),
            .rx_valid(apic_rx_valid && en), .rx_msg(apic_rx_msg), .rx_hit(apic_rx_hit), .rx_retry(apic_rx_retry),
            .rx_focus(apic_rx_focus), .apr(apic_apr), .rx_rdata(apic_rx_rdata)
        );
        assign apic_sel = en && mem_valid && !mem_walk && mem_addr[31:12] == 20'hfee00;
        assign sel_ext = !en || ext || in_ext;
        assign core_intr = en ? ext || irq : intr;
        assign core_nmi = en ? a_nmi : nmi;
        assign core_smi_n = smi_n && !a_smi;
        assign core_init = init || a_init;
        assign core_vv = (sel_ext ? intr_vector_valid : 1'b1) || inta_done;
        assign core_vec = !sel_ext ? a_vec : intr_vector_valid ? intr_vector : inta_vector;
        assign mem_ready = apic_sel ? a_ready : dc_ready;
        assign mem_in = apic_sel ? {32'b0, a_rdata} : dc_rdata;
    end else begin : g_pins
        assign apic_sel = 0;
        assign core_intr = intr;
        assign core_nmi = nmi;
        assign core_smi_n = smi_n;
        assign core_init = init;
        assign core_vv = intr_vector_valid || inta_done;
        assign core_vec = intr_vector_valid ? intr_vector : inta_vector;
        assign mem_ready = dc_ready;
        assign mem_in = dc_rdata;
        assign {apic_tx_valid, apic_tx_msg, apic_rx_hit, apic_rx_retry, apic_rx_focus, apic_apr, apic_rx_rdata} = '0;
    end

    p5_core #(.TSC_RETIRE(TSC_RETIRE), .FP_REF(FP_REF), .HAS_APIC(APIC)) core (
        .clk, .rst_n, .nmi(core_nmi), .smi_n(core_smi_n), .init(core_init), .flush_n, .a20m_n, .ignne_n, .ferr_n, .smiact_n, .shutdown,
        .mc_set, .mc_addr, .mc_type, .bt_target, .bt_code32, .ibt, .perf_ext, .pm,
        .intr(core_intr), .halted, .intr_ack, .intr_vector(core_vec), .intr_vector_valid(core_vv), .inta_req, .dbg_single,
        .c_req, .c_addr, .c_cacheable, .c_pcd, .c_pwt, .c_done, .c_line_valid, .c_line(r_line),
        .cinv({snp_valid && snp_inv, st_valid}),
        .cinv_addr({snp_addr, st_line}), .csnoop_hit,
        .p_addr, .p_wt, .p_use, .p_we, .p_size, .p_wdata, .p_whi, .p_hit, .p_wr_ok, .p_rdata, .p_rhi,
        .cache_off, .cache_flush_req(flush_req), .cache_flush_wb(flush_wb), .cache_flush_done(flush_done),
        .sp_req, .sp_be_n, .sp_done, .lock_hold,
        .io_valid, .io_write, .port, .io_out, .io_size, .io_ready, .io_in,
        .mem_clean, .mem_lock, .mem_valid, .mem_write, .mem_word, .mem_dword, .mem_qword,
        .mem_walk, .mem_split, .mem_pcd, .mem_pwt, .mem_split_index, .mem_split_bytes,
        .mem_addr, .mem_out, .mem_ready, .mem_in,
        .ds, .es, .ss, .cr0, .gdtr_base, .idtr_base, .ldtr_base, .fs_base, .gs_base,
        .ldtr, .ldtr_limit, .gdtr_limit, .idtr_limit,
        .retire, .retire2, .unsupported, .pc, .next_pc, .cs, .ip, .flags, .gpr, .gpr_hi, .op,
        .eip_out, .eflags_out, .code32_out
    );

    p5_dcache dcache (
        .clk, .rst_n, .cd(cache_off), .nw(cr0[29]),
        .p_addr, .p_wt, .p_hit, .p_wr_ok, .p_rdata, .p_rhi, .p_use, .p_we, .p_size, .p_wdata, .p_whi,
        .lock_hold, .req_clean(mem_clean), .req(mem_valid && !apic_sel), .req_write(mem_write), .req_lock(mem_lock), .req_pcd(mem_pcd), .req_pwt(mem_pwt),
        .req_bytes(mem_qword ? 4'd8 : mem_dword ? 4'd4 : mem_word ? 4'd2 : 4'd1),
        .req_addr(mem_addr), .req_wdata(mem_out), .ready(dc_ready), .rdata(dc_rdata),
        .st_valid, .st_line,
        .c_req, .c_line_addr(c_addr[31:5]), .c_dirty,
        .flush_req, .flush_wb, .flush_done,
        .snp_valid, .snp_inv, .snp_addr, .snp_hit, .snp_mod, .snp_pending, .s_req, .s_wline, .s_addr, .s_done,
        .b_req, .b_write, .b_line, .b_cacheable, .b_lock, .b_pcd, .b_pwt, .b_addr, .b_be,
        .b_wdata, .b_wline, .b_active, .b_done, .b_filled, .b_wb, .b_rdata(r_quad), .b_rline(r_line)
    );

    p5_biu biu (
        .clk, .rst_n,
        .d_req(b_req), .d_write(b_write), .d_line(b_line), .d_cacheable(b_cacheable), .d_lock(b_lock),
        .d_pcd(b_pcd), .d_pwt(b_pwt), .d_addr(b_addr), .d_be(b_be),
        .d_wdata(b_wdata), .d_wline(b_wline), .d_active(b_active), .d_done(b_done), .d_filled(b_filled), .d_wb(b_wb), .lock_hold,
        .c_req, .c_cacheable, .c_pcd, .c_pwt, .c_wait(c_dirty), .c_addr, .c_done, .c_filled(c_line_valid),
        .r_line, .r_quad,
        .io_req(io_valid), .io_write, .io_port(port), .io_bytes(io_size), .io_wdata(io_out),
        .io_done(io_ready), .io_rdata(io_in),
        .inta_req(inta_req && !intr_vector_valid), .inta_done, .inta_vector,
        .sp_req, .sp_be_n, .sp_done, .sp_addr(bt_target), .sp_code32(bt_code32), .busy(biu_busy),
        .dp_out, .dp_in, .dp_valid, .pchk_n, .ap_out, .apchk_n, .ap_in, .pen_n, .buschk_n, .bt,
        .mc_set, .mc_addr, .mc_type,
        .snp_valid, .snp_inv, .snp_addr, .snp_hit(snp_hit || csnoop_hit), .snp_mod, .snp_pending, .s_req, .s_wline, .s_addr, .s_done,
        .ads_n, .m_io_n, .d_c_n, .w_r_n, .cache_n, .lock_n, .pcd, .pwt, .a, .be_n, .d_out, .d_oe, .d_in,
        .brdy_n, .ken_n, .wb_wt_n, .boff_n, .ahold, .hold, .eads_n, .inv, .a_in, .hlda, .hit_n, .hitm_n, .breq
    );
endmodule
