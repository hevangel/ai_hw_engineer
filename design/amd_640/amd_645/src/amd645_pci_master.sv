// PCI initiator of the AMD-645 for the two IDE bus masters, USB and ISA DMA.
// One dword per transaction. A DMA byte or word stalls the 8237 with its READY
// input until the PCI transfer is done.
`default_nettype none
module amd645_pci_master (
    input  wire logic        clk,
    input  wire logic        rst_n,

    input  wire logic        ide_en,
    input  wire logic [1:0]  ide_req,
    input  wire logic [1:0]  ide_we,
    input  wire logic [63:0] ide_addr,
    input  wire logic [7:0]  ide_be,
    input  wire logic [63:0] ide_wdata,
    output logic [1:0]       ide_ack,
    output logic [31:0]      ide_rdata,

    input  wire logic        usb_req,
    input  wire logic        usb_we,
    input  wire logic [31:0] usb_addr,
    input  wire logic [3:0]  usb_be,
    input  wire logic [31:0] usb_wdata,
    output logic             usb_ack,

    input  wire logic [23:0] dma_addr,
    input  wire logic        dma_memr_n,    // memory to device
    input  wire logic        dma_ior_n,     // device to memory
    input  wire logic        dma_word,
    input  wire logic        dma_done,
    output logic             dma_ready,
    input  wire logic [15:0] isa_dd_i,
    output logic [15:0]      isa_dd_o,

    output logic             preq_n,
    input  wire logic        pgnt_n,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             drive,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    input  wire logic [31:0] ad_i,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i
);
    logic dma_strobe, dma_served, dma_req;
    assign dma_strobe = !dma_memr_n || !dma_ior_n;
    assign dma_req    = dma_strobe && !dma_served;
    assign dma_ready  = !dma_req;

    typedef enum logic [2:0] {O_NONE, O_DMA, O_IDE0, O_IDE1, O_USB} owner_t;
    owner_t owner;

    logic        req, we, done;
    logic [31:0] addr, wdata, rdata;
    logic [3:0]  be;
    logic        ch;
    assign ch = owner == O_IDE1;

    always_comb begin
        req   = owner != O_NONE;
        we    = ide_we[ch];
        addr  = ide_addr[32*ch +: 32];
        be    = ide_be[4*ch +: 4];
        wdata = ide_wdata[32*ch +: 32];
        if (owner == O_USB) begin
            we = usb_we; addr = usb_addr; be = usb_be; wdata = usb_wdata;
        end
        if (owner == O_DMA) begin
            we    = !dma_ior_n;
            addr  = {8'h0, dma_addr[23:2], 2'b00};
            be    = dma_word ? (dma_addr[1] ? 4'hC : 4'h3)
                             : 4'b0001 << dma_addr[1:0];
            wdata = dma_word ? {2{isa_dd_i}} : {4{isa_dd_i[7:0]}};
        end
    end

    assign ide_ack   = {done && owner == O_IDE1, done && owner == O_IDE0};
    assign ide_rdata = rdata;
    assign usb_ack   = done && owner == O_USB;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            owner <= O_NONE; dma_served <= 1'b0; isa_dd_o <= 16'h0;
        end else begin
            if (dma_done || !dma_strobe) dma_served <= 1'b0;
            if (owner == O_NONE) begin
                if (dma_req) owner <= O_DMA;
                else if (usb_req) owner <= O_USB;
                else if (ide_en && ide_req[0]) owner <= O_IDE0;
                else if (ide_en && ide_req[1]) owner <= O_IDE1;
            end else if (done) begin
                if (owner == O_DMA) begin
                    dma_served <= 1'b1;
                    if (!we) isa_dd_o <= dma_word
                        ? (dma_addr[1] ? rdata[31:16] : rdata[15:0])
                        : {8'h0, rdata[8*dma_addr[1:0] +: 8]};
                end
                owner <= O_NONE;
            end
        end
    end

    // The same single-data-phase initiator the northbridge uses; retries are
    // repeated without limit.
    // verilator lint_off PINCONNECTEMPTY
    amd640_pci_initiator u_init (
        .clk, .rst_n, .cancel(1'b0), .retry_sel(2'b11), .retry_abort(1'b0), .req,
        .cmd({3'b011, we}), .addr, .be, .wdata, .done, .backoff(), .rdata,
        .set_mabort(), .set_tabort(), .set_retry(), .pci_req_n(preq_n),
        .pci_gnt_n(pgnt_n), .frame_n_o, .irdy_n_o, .drive, .ad_o, .ad_oe,
        .cbe_n_o, .par_o(), .par_oe(), .ad_i, .frame_n_i, .irdy_n_i,
        .devsel_n_i, .trdy_n_i, .stop_n_i
    );
    // verilator lint_on PINCONNECTEMPTY
endmodule
`default_nettype wire
