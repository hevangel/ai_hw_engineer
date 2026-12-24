// AMD-640 system controller: transaction-level host interface in front of the
// configuration space, address decoder, DRAM controller (with refresh and
// ECC) and the processor-to-PCI path.
//
// The host port is one 64-bit transfer per request with byte enables; it is
// not a pin model of the Socket 7 bus (no ADS#/BRDY# bursts or pipelining).
// PCI initiators' accesses to DRAM and the L2 cache are not connected here.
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
    input  wire logic        stop_n_i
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
        .err_bank(bank), .cfg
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

    logic        dram_req, dram_we, dram_ack;
    logic [63:0] dram_rdata, dram_wdata;
    logic [7:0]  dram_rcheck, enc_check;
    amd640_dram_ctrl u_dram (
        .clk, .rst_n, .cfg,
        .req(dram_req), .we(dram_we), .addr(dram_addr), .bank, .be(dram_be),
        .wdata(dram_wdata), .wcheck(enc_check), .ack(dram_ack),
        .rdata(dram_rdata), .rcheck(dram_rcheck), .ref_req, .ref_done,
        .ma, .ras_n, .cas_n, .sras_n, .scas_n, .we_n, .md_o, .md_check_o,
        .md_oe, .md_i, .md_check_i
    );

    // 6Eh bit 7 selects ECC; bits 2-0 enable it per bank pair. Partial writes
    // to an ECC bank are done as read-modify-write so the check bits stay
    // valid.
    logic        ecc_on, rmw_needed;
    logic [63:0] corrected, merged_q;
    logic        single_err, double_err;
    logic [7:0]  dram_be;
    assign ecc_on     = cfg[8*'h6E + 7] && cfg[{7'h6E, 1'b0, bank[2:1]}];
    assign rmw_needed = ecc_on && host_we && host_be != 8'hFF;

    amd640_ecc u_ecc (
        .enc_data(dram_wdata), .enc_check, .dec_data(dram_rdata),
        .dec_check(dram_rcheck), .corrected, .single_err, .double_err
    );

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
        .retry_sel(cfg[8*'h72 + 4 +: 2]), .retry_abort(cfg[8*'h72 + 6]),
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
    typedef enum logic [2:0] {H_IDLE, H_IO, H_PCI, H_DRAM, H_RMW, H_ACK} hstate_t;
    hstate_t hstate;
    logic    cfg_fwd_q;

    assign cfg_io_valid = hstate == H_IO && dw_be != 4'h0;
    assign pci_req_int  = hstate == H_PCI;
    assign dram_req     = hstate == H_DRAM || hstate == H_RMW;
    assign dram_we      = hstate == H_DRAM && host_we;
    // H_DRAM of a read-modify-write writes the merged quadword.
    assign dram_wdata   = rmw_needed ? merged_q : host_wdata;
    assign dram_be      = rmw_needed ? 8'hFF : host_be;
    assign host_ack     = hstate == H_ACK;

    logic read_ok;
    assign read_ok = dram_ack && ecc_on && !dram_we;
    assign set_sbe = read_ok && single_err;
    assign set_mbe = read_ok && double_err;
    // 6Eh bits 5 and 4: SERR# on multi-bit and single-bit errors.
    assign serr_n  = !((set_mbe && cfg[8*'h6E + 5]) || (set_sbe && cfg[8*'h6E + 4]));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            hstate <= H_IDLE; hi <= 1'b0; host_rdata <= 64'h0;
            host_boff <= 1'b0; cfg_fwd_q <= 1'b0; merged_q <= 64'h0;
        end else unique case (hstate)
            H_IDLE: if (host_req) begin
                host_boff  <= 1'b0;
                cfg_fwd_q  <= 1'b0;
                host_rdata <= 64'h0;
                hi         <= host_be[3:0] == 4'h0;
                if (host_io) hstate <= H_IO;
                else if (!dec_dram) hstate <= H_PCI;
                else hstate <= rmw_needed ? H_RMW : H_DRAM;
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
            H_RMW: if (dram_ack) begin
                for (int i = 0; i < 8; i++)
                    merged_q[8*i +: 8] <= host_be[i] ? host_wdata[8*i +: 8]
                        : (ecc_on ? corrected[8*i +: 8] : dram_rdata[8*i +: 8]);
                hstate <= H_DRAM;
            end
            H_DRAM: if (dram_ack) begin
                if (!host_we) host_rdata <= ecc_on ? corrected : dram_rdata;
                hstate <= H_ACK;
            end
            H_ACK: hstate <= H_IDLE;
            default: hstate <= H_IDLE;
        endcase
    end

    logic unused;
    assign unused = &{1'b0, ref_pending, cfg_addr[31:24], cfg_addr[1:0]};
endmodule
`default_nettype wire
