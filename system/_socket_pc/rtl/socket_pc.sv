// Single master, no cache fills. RAM and ROM are supplied by the simulator.
// ISA peripherals and the diagnostic ROM use byte I/O exclusively.
module socket_pc (
    input logic clk, rst_n, ppi_enabled, adlib_enabled,
    input logic [7:0] key,
    output logic key_read,
    output logic [31:0] address,
    output logic [7:0] lanes,
    output logic [63:0] data_out,
    input logic [63:0] data_in,
    output logic valid, writing, io, retire, halted, fault,
    output logic [15:0] port,
    output logic [7:0] io_out, io_in
);
    logic [2:0] lane;
    always_comb begin
        lane = 0;
        for (int i=7; i>=0; i--) if (lanes[i]) lane = i[2:0];
    end
    assign port = address[15:0] + {13'b0,lane};
    assign io_out = data_out[lane*8 +: 8];
    wire io_cycle = valid && io;
    assign key_read = io_cycle && !writing && port == 16'h60;

    wire ppi_hit = io_cycle && ppi_enabled && port[15:2] == 14'hc0;
    wire [7:0] ppi_data, loopback, fm_data;
    wire ppi_oe, fm_oe;
    intel_8255 ppi (
        .clk, .reset(!rst_n), .cs_n(!ppi_hit), .rd_n(writing), .wr_n(!writing),
        .addr(port[1:0]), .data_i(io_out), .data_o(ppi_data), .data_oe(ppi_oe),
        .port_a_i('0), .port_a_o(loopback), .port_b_i(loopback), .port_c_i('0)
    );
    adlib_msc sound (
        .clk, .rst_n, .reset_drv_i(!adlib_enabled), .osc_ce_i(1'b1),
        .a_i({4'b0,port}), .d_i(io_out), .d_o(fm_data), .d_oe_o(fm_oe),
        .ior_n_i(!io_cycle || writing), .iow_n_i(!io_cycle || !writing),
        .aen_i(!adlib_enabled)
    );
    always_comb begin
        io_in = 8'hff;
        if (port == 16'h64) io_in = {7'b0, |key};
        else if (port == 16'h60) io_in = key;
        else if (ppi_oe) io_in = ppi_data;
        else if (fm_oe && adlib_enabled) io_in = fm_data;
    end

`ifdef P5
    logic ads_n, mem, dc, t2, unsupported, shutdown;
    logic [31:3] a;
    logic [7:0] be_n;
    // ADS# marks T1. With KEN# high every access takes just one data beat.
    always_ff @(posedge clk) t2 <= rst_n && !ads_n;
    assign address = {a,3'b0};
    assign lanes = ~be_n;
    assign io = !mem;
    assign valid = t2 && (mem || dc);
    assign fault = unsupported || shutdown;
    p5_cpu cpu (
        .clk, .rst_n, .ads_n, .m_io_n(mem), .d_c_n(dc), .w_r_n(writing),
        .a, .be_n, .d_out(data_out), .d_in(mem ? data_in : {8{io_in}}),
        .brdy_n(!t2), .ken_n(1'b1), .wb_wt_n(1'b1), .boff_n(1'b1),
        .hold('0), .ahold('0), .eads_n(1'b1), .inv('0), .a_in('0),
        .intr('0), .intr_vector_valid('0), .intr_vector('0), .nmi('0),
        .smi_n(1'b1), .init('0), .flush_n(1'b1), .a20m_n(1'b1), .ignne_n('0),
        .dp_in('0), .dp_valid('0), .ap_in('0), .pen_n(1'b1), .buschk_n(1'b1),
        .apicen('0), .apic_id('0), .apic_tx_ready(1'b1), .apic_rr_valid('0),
        .apic_tx_status('0), .apic_rr_data('0), .apic_rx_valid('0),
        .apic_rx_msg('0), .dbg_single('0), .retire, .halted, .unsupported, .shutdown
    );
`else
    logic [31:2] mem_addr;
    logic [3:0] mem_be;
    logic [31:0] mem_wdata;
    logic mem_valid, mem_write;
`ifdef DX
    logic [15:0] io_port;
    logic [31:0] io_wdata;
    logic io_write;
    // Give the separate memory channel priority over a simultaneous port request.
    logic io_valid;
    assign io = io_valid && !mem_valid;
    assign valid = mem_valid || io_valid;
    assign writing = io ? io_write : mem_write;
    assign address = io ? {16'b0,io_port} : {mem_addr,2'b0};
    assign lanes = io ? 8'h01 : {4'b0,mem_be};
    assign data_out = {32'b0,io ? io_wdata : mem_wdata};
    intel_80486dx_cached cpu (
        .flush_l1('0), .ignne_n(1'b1), .irq_ready('0), .irq_vector('0),
        .io_valid, .io_write, .io_port, .io_wdata, .io_ready(!mem_valid),
        .io_rdata({24'b0,io_in}), .unsupported(fault),
        .mem_rdata(data_in[31:0]),
`else
    logic special;
    assign valid = mem_valid && !special;
    assign writing = mem_write;
    assign address = {mem_addr,2'b0};
    assign lanes = {4'b0,mem_be};
    assign data_out = {32'b0,mem_wdata};
    `CPU_MODULE cpu (
`ifndef SX
        .ignne_n(1'b1),
`endif
        .flush('0), .nmi('0), .a20m_n(1'b1), .shutdown(fault),
        .mem_io(io), .mem_special(special),
        .mem_rdata(io ? {4{io_in}} : data_in[31:0]),
`endif
        .clk, .rst_n, .intr('0), .snoop_valid('0), .snoop_addr('0),
        .mem_valid, .mem_addr, .mem_be, .mem_wdata, .mem_write,
        .mem_ready(1'b1), .mem_cacheable('0), .retire, .halted
    );
`endif
endmodule
