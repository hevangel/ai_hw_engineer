// AMD-640 system controller: transaction-level host interface in front of the
// configuration space, address decoder, L2 cache controller, DRAM controller
// (with refresh and ECC), the processor-to-PCI path and the PCI target that
// gives other initiators access to DRAM.
//
// The host port is one 64-bit transfer per request with byte enables; it is
// not the pin level Socket 7 bus; amd640_socket7 adds that.
`default_nettype none
module amd640_top #(
    parameter logic [7:0] REVISION = 8'h04
) (
    input  wire logic        clk,
    input  wire logic        rst_n,

    // host (processor) port
    input  wire logic        host_req,      // held until host_ack
    input  wire logic        host_io,       // 1 = I/O cycle
    input  wire logic        host_we,
    input  wire logic [31:3] host_addr,
    input  wire logic [7:0]  host_be,
    input  wire logic [63:0] host_wdata,
    input  wire logic        smiact_n,
    output logic             host_ack,
    output logic             host_boff,     // with host_ack: cycle not done
    output logic [63:0]      host_rdata,

    // decode of the current host address
    output logic             dec_dram,
    output logic             dec_cacheable,
    output logic             dec_wp,

    // DRAM pins
    output logic [13:0]      ma,
    output logic [5:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             sras_n,
    output logic             scas_n,
    output logic             we_n,
    output logic [63:0]      md_o,
    output logic [7:0]       md_check_o,
    output logic             md_oe,
    input  wire logic [63:0] md_i,
    input  wire logic [7:0]  md_check_i,
    output logic             serr_n,

    // L2 tag and data SRAM (synchronous write, combinational read)
    output logic [15:0]      l2_tag_index,
    output logic             l2_tag_we,
    output logic [15:0]      l2_tag_wdata,
    input  wire logic [15:0] l2_tag_rdata,
    output logic [17:0]      l2_data_index,
    output logic [7:0]       l2_data_we,
    output logic [63:0]      l2_data_wdata,
    input  wire logic [63:0] l2_data_rdata,

    // L1 snoop: before a PCI initiator reads or writes cacheable DRAM the
    // request is held until snoop_done. host_boff_req asks for a processor
    // cycle that is still waiting for the PCI bus to be backed off.
    output logic             snoop_valid,
    output logic             snoop_inv,
    output logic [31:5]      snoop_addr,
    input  wire logic        snoop_done,
    input  wire logic        host_boff_req,
    // PCI
    input  wire logic [4:0]  pci_req_n,     // REQ1-4#, PREQ#
    output logic [4:0]       pci_gnt_n,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             pci_drive,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             par_o,
    output logic             par_oe,
    input  wire logic [31:0] ad_i,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [3:0]  cbe_n_i,
    // PCI target side
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic [31:0]      tgt_ad_o,
    output logic             tgt_ad_oe
);
    logic [1023:0] cfg;
    logic          set_retry, set_mabort, set_tabort, set_sbe, set_mbe;

    // ---- host cycle split into two dwords -------------------------
    logic        hi;                          // dword being worked on
    logic [3:0]  dw_be;
    logic [31:0] dw_wdata, dw_addr;
    assign dw_be    = hi ? host_be[7:4] : host_be[3:0];
    assign dw_wdata = hi ? host_wdata[63:32] : host_wdata[31:0];
    assign dw_addr  = {host_addr, hi, 2'b00};

    logic        cfg_io_valid, cfg_claim, cfg_fwd;
    logic [31:0] cfg_rdata, cfg_addr;
    amd640_cfg #(.REVISION(REVISION)) u_cfg (
        .clk, .rst_n,
        .io_valid(cfg_io_valid), .io_we(host_we), .io_addr(dw_addr[15:2]),
        .io_be(dw_be), .io_wdata(dw_wdata), .io_rdata(cfg_rdata),
        .io_claim(cfg_claim), .cfg_fwd, .cfg_addr,
        .set_retry, .set_mabort, .set_tabort, .set_sbe, .set_mbe,
        .err_bank(mbank), .cfg
    );

    logic [29:0] dram_addr;
    logic [2:0]  bank;
    amd640_decode u_decode (
        .cfg, .addr({host_addr, 3'b000}), .we(host_we), .smiact_n,
        .to_dram(dec_dram), .dram_addr, .bank,
        .cacheable(dec_cacheable), .write_protect(dec_wp)
    );

    // ---- DRAM -----------------------------------------------------
    logic        ref_req, ref_done;
    logic [2:0]  ref_pending;
    amd640_refresh u_refresh (
        .clk, .rst_n, .interval(cfg[8*'h6A +: 8]), .burst(cfg[8*'h6B + 6]),
        .done(ref_done), .req(ref_req), .pending(ref_pending)
    );

    // ---- PCI target (other initiators to DRAM) --------------------
    logic        t_req, t_we, t_ack, t_dec_we, t_dram, t_cacheable;
    logic [31:0] t_addr, t_wdata;
    logic [3:0]  t_be;
    logic [63:0] l2_rdata;
    logic [29:0] t_dram_addr;
    logic        l2_ack;
    amd640_pci_target u_target (
        .clk, .rst_n, .own_cycle(pci_drive), .frame_n_i, .irdy_n_i, .ad_i,
        .cbe_n_i, .devsel_n_o, .trdy_n_o, .stop_n_o, .ad_o(tgt_ad_o),
        .ad_oe(tgt_ad_oe), .dec_addr(t_addr), .dec_we(t_dec_we),
        .dec_dram(t_dram), .req(t_req), .we(t_we), .be(t_be), .wdata(t_wdata),
        .ack(t_ack), .rdata(t_addr[2] ? l2_rdata[63:32] : l2_rdata[31:0])
    );
    // verilator lint_off PINCONNECTEMPTY
    amd640_decode u_tdecode (
        .cfg, .addr(t_addr), .we(t_dec_we), .smiact_n(1'b1), .to_dram(t_dram),
        .dram_addr(t_dram_addr), .bank(), .cacheable(t_cacheable),
        .write_protect()
    );
    // verilator lint_on PINCONNECTEMPTY

    // ---- L2 and DRAM ----------------------------------------------
    // One owner of the L2 at a time; the PCI initiator wins a tie so that the
    // bus is not held while the processor runs.
    typedef enum logic [1:0] {M_IDLE, M_CPU, M_PCI} mown_t;
    mown_t owner;
    logic  cpu_mreq;
    always_ff @(posedge clk) begin
        if (!rst_n) owner <= M_IDLE;
        else unique case (owner)
            M_IDLE: if (t_req && (snooped || !t_cacheable)) owner <= M_PCI;
                    else if (cpu_mreq) owner <= M_CPU;
            default: if (l2_ack) owner <= M_IDLE;
        endcase
    end
    assign t_ack = owner == M_PCI && l2_ack;
    assign snoop_valid = t_req && t_cacheable && !snooped;
    assign snoop_inv   = t_we;
    assign snoop_addr  = t_addr[31:5];
    logic snooped;
    always_ff @(posedge clk) begin
        if (!rst_n || t_ack) snooped <= 1'b0;
        else if (snoop_valid && snoop_done) snooped <= 1'b1;
    end

    logic        mem_req, mem_we, mem_ack;
    logic [31:0] mem_addr;
    logic [7:0]  mem_be;
    logic [63:0] mem_wdata, mem_rdata;
    amd640_l2 u_l2 (
        .clk, .rst_n, .cfg, .req(owner != M_IDLE),
        .we(owner == M_PCI ? t_we : host_we),
        .cacheable(owner == M_PCI ? t_cacheable : dec_cacheable),
        .write_protect(owner == M_CPU && dec_wp), .no_alloc(owner == M_PCI),
        .addr({2'b00, owner == M_PCI ? t_dram_addr[29:3] : dram_addr[29:3], 3'b000}),
        .be(owner == M_PCI ? (t_addr[2] ? {t_be, 4'h0} : {4'h0, t_be}) : host_be),
        .wdata(owner == M_PCI ? {2{t_wdata}} : host_wdata),
        .ack(l2_ack), .rdata(l2_rdata),
        .tag_index(l2_tag_index), .tag_we(l2_tag_we), .tag_wdata(l2_tag_wdata),
        .tag_rdata(l2_tag_rdata), .data_index(l2_data_index),
        .data_we(l2_data_we), .data_wdata(l2_data_wdata),
        .data_rdata(l2_data_rdata), .mem_req, .mem_we, .mem_addr, .mem_be,
        .mem_wdata, .mem_ack, .mem_rdata
    );

    logic        dram_req, dram_we, dram_ack;
    logic [29:0] maddr;
    logic [2:0]  mbank;
    logic [7:0]  dram_be, wcheck, rcheck;
    logic [63:0] dram_wdata, dram_rdata;
    amd640_mem_if u_memif (
        .clk, .rst_n, .cfg, .req(mem_req), .we(mem_we), .addr(mem_addr),
        .be(mem_be), .wdata(mem_wdata), .ack(mem_ack), .rdata(mem_rdata),
        .set_sbe, .set_mbe, .bank(mbank), .dram_req, .dram_we,
        .dram_addr(maddr), .dram_be, .dram_wdata, .dram_wcheck(wcheck),
        .dram_ack, .dram_rdata, .dram_rcheck(rcheck)
    );
    amd640_dram_ctrl u_dram (
        .clk, .rst_n, .cfg,
        .req(dram_req), .we(dram_we), .addr(maddr), .bank(mbank), .be(dram_be),
        .wdata(dram_wdata), .wcheck, .ack(dram_ack), .rdata(dram_rdata),
        .rcheck, .ref_req, .ref_done, .ma, .ras_n, .cas_n, .sras_n, .scas_n,
        .we_n, .md_o, .md_check_o, .md_oe, .md_i, .md_check_i
    );
    // 6Eh bits 5 and 4: SERR# on multi-bit and single-bit errors.
    assign serr_n = !((set_mbe && cfg[8*'h6E + 5]) || (set_sbe && cfg[8*'h6E + 4]));

    // ---- PCI ------------------------------------------------------
    logic        pci_req_int, pci_done, pci_backoff;
    logic [3:0]  pci_cmd;
    logic [31:0] pci_addr, pci_rdata;
    logic        cpu_req_n;
    logic [5:0]  gnt;

    // Configuration cycles for other devices: type 0 on bus 0 (IDSEL is
    // AD[11 + device]; AD11 is the AMD-640 itself), type 1 for other buses.
    logic [31:0] cfg_pci_addr;
    always_comb begin
        if (cfg_addr[23:16] == 8'h00) begin
            cfg_pci_addr = {21'h0, cfg_addr[10:2], 2'b00};
            if (cfg_addr[15:11] <= 5'd20)
                cfg_pci_addr |= 32'h800 << cfg_addr[15:11];
        end else
            cfg_pci_addr = {8'h0, cfg_addr[23:2], 2'b01};
    end

    always_comb begin
        if (cfg_fwd_q) begin
            pci_cmd  = {3'b101, host_we};                     // config R/W
            pci_addr = cfg_pci_addr;
        end else if (host_io) begin
            pci_cmd  = {3'b001, host_we};                     // I/O R/W
            pci_addr = {dw_addr[31:2], first_lane(dw_be[2:0])};
        end else begin
            pci_cmd  = {3'b011, host_we};                     // memory R/W
            pci_addr = dw_addr;
        end
    end

    function automatic logic [1:0] first_lane(input logic [2:0] b);
        first_lane = b[0] ? 2'd0 : b[1] ? 2'd1 : b[2] ? 2'd2 : 2'd3;
    endfunction

    amd640_pci_initiator u_pci (
        .clk, .rst_n,
        .cancel(host_boff_req), .retry_sel(cfg[8*'h72 + 4 +: 2]), .retry_abort(cfg[8*'h72 + 6]),
        .req(pci_req_int), .cmd(pci_cmd), .addr(pci_addr), .be(dw_be),
        .wdata(dw_wdata), .done(pci_done), .backoff(pci_backoff),
        .rdata(pci_rdata), .set_mabort, .set_tabort, .set_retry,
        .pci_req_n(cpu_req_n), .pci_gnt_n(!gnt[5]),
        .frame_n_o, .irdy_n_o, .drive(pci_drive), .ad_o, .ad_oe, .cbe_n_o,
        .par_o, .par_oe, .ad_i, .frame_n_i, .irdy_n_i, .devsel_n_i,
        .trdy_n_i, .stop_n_i
    );

    amd640_arbiter u_arb (
        .clk, .rst_n, .r75(cfg[8*'h75 +: 8]), .r76(cfg[8*'h76 +: 8]),
        .req({!cpu_req_n, ~pci_req_n}), .bus_idle(frame_n_i && irdy_n_i),
        .gnt
    );
    assign pci_gnt_n = ~gnt[4:0];

    // ---- host sequencer -------------------------------------------
    typedef enum logic [2:0] {H_IDLE, H_IO, H_PCI, H_DRAM, H_ACK} hstate_t;
    hstate_t hstate;
    logic    cfg_fwd_q;

    assign cfg_io_valid = hstate == H_IO && dw_be != 4'h0;
    assign pci_req_int  = hstate == H_PCI;
    assign cpu_mreq     = hstate == H_DRAM;
    assign host_ack     = hstate == H_ACK;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            hstate <= H_IDLE; hi <= 1'b0; host_rdata <= 64'h0;
            host_boff <= 1'b0; cfg_fwd_q <= 1'b0;
        end else unique case (hstate)
            H_IDLE: if (host_req) begin
                host_boff  <= 1'b0;
                cfg_fwd_q  <= 1'b0;
                host_rdata <= 64'h0;
                hi         <= host_be[3:0] == 4'h0;
                if (host_io) hstate <= H_IO;
                else if (!dec_dram) hstate <= H_PCI;
                else hstate <= H_DRAM;
            end
            H_IO: begin
                if (dw_be != 4'h0 && cfg_claim) begin
                    host_rdata[32*hi +: 32] <= cfg_rdata;
                    if (!hi && host_be[7:4] != 4'h0) hi <= 1'b1;
                    else hstate <= H_ACK;
                end else begin
                    cfg_fwd_q <= cfg_fwd;
                    hstate <= H_PCI;
                end
            end
            H_PCI: if (pci_done) begin
                host_rdata[32*hi +: 32] <= pci_rdata;
                host_boff <= pci_backoff;
                cfg_fwd_q <= 1'b0;
                if (!pci_backoff && !hi && host_be[7:4] != 4'h0) begin
                    hi <= 1'b1;
                    hstate <= host_io ? H_IO : H_PCI;
                end else hstate <= H_ACK;
            end
            H_DRAM: if (owner == M_CPU && l2_ack) begin
                if (!host_we) host_rdata <= l2_rdata;
                hstate <= H_ACK;
            end
            H_ACK: hstate <= H_IDLE;
            default: hstate <= H_IDLE;
        endcase
    end

    logic unused;
    assign unused = &{1'b0, ref_pending, cfg_addr[31:24], cfg_addr[1:0], bank,
                      t_dram_addr[2:0], dram_addr[2:0]};
endmodule
`default_nettype wire
