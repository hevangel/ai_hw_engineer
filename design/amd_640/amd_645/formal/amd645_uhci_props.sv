// Environment for the UHCI engine; its invariants are inside the module
// (`ifdef FORMAL). Memory, device and control inputs are unconstrained.
module amd645_uhci_props (input logic clk);
    (* anyseq *) logic        hc_reset, run, sof, mem_ack, tx_ready, rx_valid, resp_valid;
    (* anyseq *) logic [10:0] frame;
    (* anyseq *) logic [19:0] base;
    (* anyseq *) logic [1:0]  ports, resp;
    (* anyseq *) logic [31:0] mem_rdata;
    (* anyseq *) logic [7:0]  rx_data;
    logic        rst_n = 1'b0, past = 1'b0;
    logic        set_ioc, set_short, set_error, set_process, idle;
    logic        mem_req, mem_we, usb_req, toggle, tx_valid, rx_ready;
    logic [31:0] mem_addr, mem_wdata;
    logic [3:0]  mem_be, endp;
    logic [7:0]  pid, tx_data;
    logic [6:0]  dev;
    logic [10:0] len;
    amd645_uhci dut (.clk, .rst_n, .hc_reset, .run, .sof, .frame, .base,
        .ports, .set_ioc, .set_short, .set_error, .set_process, .idle,
        .mem_req, .mem_we, .mem_addr, .mem_be, .mem_wdata, .mem_ack,
        .mem_rdata, .usb_req, .usb_pid(pid), .usb_dev(dev), .usb_endp(endp),
        .usb_toggle(toggle), .usb_len(len), .usb_tx_valid(tx_valid),
        .usb_tx_data(tx_data), .usb_tx_ready(tx_ready),
        .usb_rx_valid(rx_valid), .usb_rx_data(rx_data),
        .usb_rx_ready(rx_ready), .usb_resp_valid(resp_valid), .usb_resp(resp));
    always @(posedge clk) begin
        rst_n <= 1'b1;
        past  <= rst_n;
        // at most one kind of status at a time, and only after a transfer
        if (past) assert (!(set_process && (set_ioc || set_short || set_error)));
        if (past && mem_req && $past(mem_req) && !$past(mem_ack)
            && !$past(hc_reset)) assert ($stable(mem_we));
        cover (past && set_ioc);
        cover (past && set_error);
        cover (past && usb_req);
    end
endmodule
