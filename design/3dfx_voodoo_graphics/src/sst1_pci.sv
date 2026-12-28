// Conventional 32-bit PCI target. Separate pad inputs, outputs and enables
// keep the design portable. One data phase per selection, disconnect on
// bursts and retry a fenced request instead of blocking the initiator.
module sst1_pci (
    input logic clk, rst_n,
    input logic frame_n, irdy_n, idsel,
    input logic [31:0] ad_in,
    input logic [3:0] cbe_n,
    output logic devsel_n, trdy_n, stop_n, target_oe,
    output logic [31:0] ad_out,
    output logic ad_oe, parity_out, parity_oe,
    input logic parity_in,
    output logic perr_n, perr_oe, serr_n,
    output logic fault, busy,
    output logic fb_valid,
    output logic [18:0] fb_addr,
    output logic [3:0] fb_we,
    output logic [31:0] fb_wdata,
    input logic fb_ready,
    input logic [31:0] fb_rdata,
    output logic tex_valid, tex_write,
    output logic [20:0] tex_addr,
    output logic [31:0] tex_wdata,
    input logic tex_ready,
    input logic [15:0] tex_rdata,
    input logic pixel_ce,
    output logic refresh, fetch,
    output logic [17:0] fetch_addr,
    output logic [19:0] scan_word,
    input logic [15:0] scan_pixel,
    output logic [23:0] rgb,
    output logic de, hsync, vsync, vga_passthrough
);
    typedef enum logic [2:0] {IDLE, TURN, DATA, RETRY, RELEASE_BUS, IGNORE} state_t;
    state_t state;
    logic valid, cfg, wr, ready, hit;
    logic [31:0] address, rdata;
    logic [3:0] waits;
    logic memory_cycle, config_cycle, address_phase;
    // A fast back-to-back address may overlap release of the target signals.
    assign address_phase = state == IDLE || (state == RELEASE_BUS && irdy_n);
    assign memory_cycle = cbe_n == 6 || cbe_n == 7 || cbe_n == 'hc ||
                          cbe_n == 'he || cbe_n == 'hf;
    assign config_cycle = idsel && (cbe_n == 'ha || cbe_n == 'hb) &&
                          ad_in[10:8] == 0 && ad_in[1:0] == 0;
    assign valid = rst_n && state == DATA && !irdy_n;
    assign target_oe = rst_n && (state == TURN || state == DATA ||
                                state == RETRY || state == RELEASE_BUS);
    assign devsel_n = !target_oe || state == RELEASE_BUS;
    assign trdy_n = !(valid && ready);
    assign stop_n = !rst_n || !(state == RETRY || (!frame_n && !trdy_n));
    // Input parity trails its address or data phase by one clock.
    // Separate the received bits from the registered read parity driver.
    logic expect_par, check_address, check_data, bad_address, bad_data;
    logic parity_enable, serr_enable, detected, signalled, release_perr;
    logic command_write, command_access;
    assign command_access = cfg && address[7:0] == 4;
    assign command_write = command_access && valid && ready && wr;
    assign bad_address = check_address && expect_par != parity_in;
    assign bad_data = check_data && expect_par != parity_in;
    assign ad_out = !command_access ? rdata :
                    rdata | {detected,signalled,21'b0,serr_enable,1'b0,parity_enable,6'b0};
    assign perr_oe = rst_n && (!perr_n || release_perr);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            parity_enable <= 0; serr_enable <= 0;
            detected <= 0; signalled <= 0;
            expect_par <= 0; check_address <= 0; check_data <= 0;
            perr_n <= 1; serr_n <= 1; release_perr <= 0;
        end else begin
            check_address <= address_phase && !frame_n &&
                             (config_cycle || (memory_cycle && hit));
            check_data <= valid && ready && wr;
            expect_par <= ^{ad_in,cbe_n};
            perr_n <= !(bad_data && parity_enable);
            release_perr <= !perr_n;
            serr_n <= !(bad_address && parity_enable && serr_enable);
            if (command_write) begin
                if (!cbe_n[0]) parity_enable <= ad_in[6];
                if (!cbe_n[1]) serr_enable <= ad_in[8];
                if (!cbe_n[3] && ad_in[31]) detected <= 0;
                if (!cbe_n[3] && ad_in[30]) signalled <= 0;
            end
            if (bad_address || bad_data) detected <= 1;
            if (bad_address && parity_enable && serr_enable) signalled <= 1;
        end
    end
    assign ad_oe = !wr && !trdy_n;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            cfg <= 0; wr <= 0; address <= 0;
            parity_oe <= 0; parity_out <= 0; waits <= 0;
        end else begin
            parity_oe <= ad_oe;
            parity_out <= ^{ad_out,cbe_n};
            case (state)
                IDLE, RELEASE_BUS: if (address_phase && !frame_n) begin
                    address <= {ad_in[31:2],2'b0};
                    cfg <= config_cycle;
                    wr <= cbe_n[0];
                    waits <= 0;
                    if (config_cycle || (memory_cycle && hit))
                        state <= cbe_n[0] ? DATA : TURN;
                    else state <= IGNORE;
                end else if (frame_n && irdy_n) state <= IDLE;
                TURN: state <= DATA;
                DATA: if (!irdy_n) begin
                    if (ready) state <= RELEASE_BUS;
                    else if (waits == 7 && busy) state <= RETRY;
                    else if (waits < 7) waits <= waits + 1'b1;
                end
                RETRY: if (frame_n) state <= RELEASE_BUS;
                IGNORE: if (frame_n && irdy_n) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
    sst1_card card (
        .clk, .rst_n, .host_valid(valid), .host_cfg(!address_phase && cfg),
        .host_write(wr), .host_addr(address_phase ? ad_in : address),
        .host_wdata(ad_in), .host_be(~cbe_n), .host_hit(hit), .host_ready(ready),
        .host_rdata(rdata), .fault, .busy, .fb_valid, .fb_addr, .fb_we,
        .fb_wdata, .fb_ready, .fb_rdata, .tex_valid, .tex_write, .tex_addr,
        .tex_wdata, .tex_ready, .tex_rdata, .pixel_ce, .refresh, .fetch, .fetch_addr, .scan_word, .scan_pixel,
        .rgb, .de, .hsync, .vsync, .vga_passthrough
    );
endmodule
