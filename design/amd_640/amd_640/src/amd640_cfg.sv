// AMD-640 PCI configuration mechanism #1 and configuration register file.
// Source: AMD-640 System Controller Data Sheet 21090C, chapter 7.
// The host side is one aligned I/O dword with byte enables.
`default_nettype none
module amd640_cfg #(
    parameter logic [7:0] REVISION = 8'h04   // 04h = silicon revision F
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        io_valid,       // one-cycle I/O strobe
    input  wire logic        io_we,
    input  wire logic [15:2] io_addr,
    input  wire logic [3:0]  io_be,
    input  wire logic [31:0] io_wdata,
    output logic [31:0]      io_rdata,
    output logic             io_claim,       // handled here: do not forward to PCI
    output logic             cfg_fwd,        // CFCh access for another device
    output logic [31:0]      cfg_addr,       // latched CF8h contents
    // hardware status events
    input  wire logic        set_retry,      // 72h bit 7
    input  wire logic        set_mabort,     // status bit 13
    input  wire logic        set_tabort,     // status bit 12
    input  wire logic        set_sbe,        // 6Fh bit 3
    input  wire logic        set_mbe,        // 6Fh bit 7
    input  wire logic [2:0]  err_bank,
    // registers 00h-7Fh, byte n at cfg[8n +: 8]
    output logic [1023:0]    cfg
);
    // ---------------------------------------------------------------
    // Per-offset reset value, read/write mask and write-1-to-clear mask.
    // ASSUMPTION entries are listed in spec/spec.md.
    // ---------------------------------------------------------------
    function automatic logic [7:0] rst_val(input logic [6:0] o);
        unique case (o)
            7'h00: rst_val = 8'h06;  7'h01: rst_val = 8'h11;   // vendor 1106h
            7'h02: rst_val = 8'h95;  7'h03: rst_val = 8'h15;   // device 1595h
            7'h04: rst_val = 8'h17;                            // ASSUMPTION: A1
            7'h06: rst_val = 8'hA0;  7'h07: rst_val = 8'h02;
            7'h08: rst_val = REVISION;
            7'h0B: rst_val = 8'h06;                            // host bridge
            7'h50: rst_val = 8'h20;                            // ASSUMPTION: A2
            7'h52: rst_val = 8'h02;
            7'h58: rst_val = 8'h40;
            7'h59: rst_val = 8'h05;                            // ASSUMPTION: A3
            7'h5A, 7'h5B, 7'h5C, 7'h5D, 7'h5E, 7'h5F: rst_val = 8'h01;
            7'h64: rst_val = 8'hAB;
            7'h71: rst_val = 8'h20;                            // ASSUMPTION: A2
            default: rst_val = 8'h00;
        endcase
    endfunction

    function automatic logic [7:0] rw_mask(input logic [6:0] o);
        unique case (o)
            7'h04: rw_mask = 8'h40;
            7'h05: rw_mask = 8'h03;
            7'h0D: rw_mask = 8'hF8;
            7'h50: rw_mask = 8'hFB;
            7'h51: rw_mask = 8'h2B;
            7'h52: rw_mask = 8'hF7;
            7'h53: rw_mask = 8'hF8;
            7'h54, 7'h55, 7'h56, 7'h57: rw_mask = 8'hFF;
            7'h58: rw_mask = 8'hEE;
            7'h59: rw_mask = 8'hE7;
            7'h5A, 7'h5B, 7'h5C, 7'h5D, 7'h5E, 7'h5F: rw_mask = 8'hFF;
            7'h60: rw_mask = 8'h3F;
            7'h61, 7'h62, 7'h63, 7'h64: rw_mask = 8'hFF;
            7'h65: rw_mask = 8'hF9;
            7'h66: rw_mask = 8'h87;
            7'h67, 7'h68, 7'h69, 7'h6A: rw_mask = 8'hFF;
            7'h6B: rw_mask = 8'hC0;
            7'h6C: rw_mask = 8'hEF;
            7'h6D: rw_mask = 8'hFF;
            7'h6E: rw_mask = 8'hBF;
            7'h70: rw_mask = 8'hE3;
            7'h71: rw_mask = 8'hDF;
            7'h72: rw_mask = 8'h7F;
            7'h73: rw_mask = 8'hEF;
            7'h74: rw_mask = 8'hC0;
            7'h75: rw_mask = 8'hCF;
            7'h76: rw_mask = 8'hB0;
            default: rw_mask = 8'h00;
        endcase
    endfunction

    function automatic logic [7:0] w1c_mask(input logic [6:0] o);
        unique case (o)
            7'h07: w1c_mask = 8'h30;                           // ASSUMPTION: A4
            7'h6F: w1c_mask = 8'hFF;
            7'h72: w1c_mask = 8'h80;
            default: w1c_mask = 8'h00;
        endcase
    endfunction

    // ---------------------------------------------------------------
    logic [31:0] addr_q;
    logic        sel_cf8, sel_cfc, enabled, self;

    // CF8h is a dword register: byte and word accesses at CF8h-CFBh pass to
    // PCI, as PCI Local Bus Specification 2.1 mechanism #1 requires.
    assign sel_cf8 = (io_addr == 14'h033E) && (io_be == 4'hF);   // 0CF8h
    assign sel_cfc = (io_addr == 14'h033F);                      // 0CFCh
    assign enabled = addr_q[31];
    assign self    = (addr_q[23:16] == 8'h00) && (addr_q[15:11] == 5'h00)
                     && (addr_q[10:8] == 3'h0);
    assign cfg_addr = addr_q;
    assign cfg_fwd  = io_valid && sel_cfc && enabled && !self;
    assign io_claim = sel_cf8 || (sel_cfc && enabled && self);

    always_ff @(posedge clk) begin
        if (!rst_n) addr_q <= 32'h0;
        else if (io_valid && io_we && sel_cf8)
            addr_q <= io_wdata & 32'h80FF_FFFC;
    end

    logic cfg_write;
    assign cfg_write = io_valid && io_we && sel_cfc && enabled && self;

    for (genvar i = 0; i < 128; i++) begin : g_reg
        localparam logic [6:0] OFF = i[6:0];
        localparam logic [7:0] RV  = rst_val(OFF);
        localparam logic [7:0] RW  = rw_mask(OFF);
        localparam logic [7:0] WC  = w1c_mask(OFF);
        logic       we;
        logic [7:0] wd;
        assign we = cfg_write && !OFF[6] == !addr_q[6] && (addr_q[7] == 1'b0)
                    && (addr_q[5:2] == OFF[5:2]) && io_be[OFF[1:0]];
        assign wd = io_wdata[8*OFF[1:0] +: 8];
        if (i == 111) begin : g_ecc                      // 6Fh error status
            always_ff @(posedge clk) begin
                if (!rst_n) cfg[8*i +: 8] <= 8'h00;
                else begin
                    logic [7:0] v;
                    v = cfg[8*i +: 8];
                    if (we) v = v & ~wd;
                    // The bank field latches the first error until cleared.
                    if (set_sbe && !v[3]) v[3:0] = {1'b1, err_bank};
                    if (set_mbe && !v[7]) v[7:4] = {1'b1, err_bank};
                    cfg[8*i +: 8] <= v;
                end
            end
        end else begin : g_std
            logic [7:0] hw_set;
            assign hw_set = (i == 7)   ? {2'b00, set_mabort, set_tabort, 4'h0}
                          : (i == 114) ? {set_retry, 7'h0} : 8'h00;
            always_ff @(posedge clk) begin
                if (!rst_n) cfg[8*i +: 8] <= RV;
                else cfg[8*i +: 8] <=
                    ((we ? ((cfg[8*i +: 8] & ~RW) | (wd & RW)) : cfg[8*i +: 8])
                     & ~(we ? (wd & WC) : 8'h00)) | hw_set;
            end
        end
    end

    // Offsets 80h-FFh read as 00h (data sheet table 7-5, "Reserved").
    always_comb begin
        io_rdata = 32'hFFFF_FFFF;
        if (sel_cf8) io_rdata = addr_q;
        else if (sel_cfc && enabled && self)
            io_rdata = addr_q[7] ? 32'h0 : cfg[{addr_q[6:2], 5'b0} +: 32];
    end
endmodule
`default_nettype wire
