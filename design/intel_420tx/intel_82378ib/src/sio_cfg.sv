// 82378IB PCI configuration space (data book section 4.1). Reads are
// combinational; reserved locations read zero.
`default_nettype none
module sio_cfg #(
    parameter logic [7:0] REVISION = 8'h00   // ASSUMPTION A1: not documented
) (
    input  wire logic          clk,
    input  wire logic          rst_n,        // PCIRST#
    input  wire logic          we,
    input  wire logic [7:2]    addr,         // dword offset
    input  wire logic [3:0]    be,           // active high
    input  wire logic [31:0]   wdata,
    output logic [31:0]        rdata,
    // status events (06h-07h)
    input  wire logic          set_mabort,   // bit 13
    input  wire logic          set_rtabort,  // bit 12
    input  wire logic          set_stabort,  // bit 11
    output logic [1023:0]      cfg,          // offsets 00h-7Fh
    output logic [15:0]        timer_base    // 80h-81h
);
    function automatic logic [7:0] rst_val(input int o);
        unique case (o)
            'h00: rst_val = 8'h86;  'h01: rst_val = 8'h80;
            'h02: rst_val = 8'h84;  'h03: rst_val = 8'h04;
            'h04: rst_val = 8'h07;  'h07: rst_val = 8'h02;
            'h08: rst_val = REVISION;
            'h40: rst_val = 8'h20;  'h42: rst_val = 8'h04;
            'h45: rst_val = 8'h10;  'h46: rst_val = 8'h0F;
            'h48: rst_val = 8'h01;
            'h4A: rst_val = 8'h10;  'h4B: rst_val = 8'h0F;
            'h4C: rst_val = 8'h56;  'h4D: rst_val = 8'h40;
            'h4E: rst_val = 8'h07;  'h4F: rst_val = 8'h4F;
            'h57: rst_val = 8'h04;
            default: rst_val = 8'h00;
        endcase
    endfunction

    function automatic logic [7:0] wr_mask(input int o);
        unique case (o)
            'h40: wr_mask = 8'h3F;  'h41: wr_mask = 8'h1F;
            'h42: wr_mask = 8'h77;  'h44: wr_mask = 8'h1F;
            'h45, 'h46, 'h47, 'h48, 'h49, 'h4A, 'h4B: wr_mask = 8'hFF;
            'h4C, 'h4D: wr_mask = 8'h7F;
            'h4E, 'h4F, 'h54, 'h55, 'h56, 'h57: wr_mask = 8'hFF;
            default: wr_mask = 8'h00;
        endcase
    endfunction

    // The BIOS timer base address (80h-81h) lies above the dense block.
    logic [15:0] r80;
    assign timer_base = r80;
    logic [7:0]  status_hi;       // 07h: bits 13, 12, 11 are sticky

    for (genvar o = 0; o < 128; o++) begin : g_reg
        if (wr_mask(o) != 8'h00) begin : g_rw
            logic [7:0] q;
            always_ff @(posedge clk) begin
                if (!rst_n) q <= rst_val(o);
                else if (we && addr == 6'(o / 4) && be[o % 4])
                    q <= (rst_val(o) & ~wr_mask(o))
                         | (wdata[8*(o % 4) +: 8] & wr_mask(o));
            end
            assign cfg[8*o +: 8] = q;
        end else if (o == 'h07) begin : g_status
            assign cfg[8*o +: 8] = status_hi;
        end else begin : g_ro
            assign cfg[8*o +: 8] = rst_val(o);
        end
    end

    // ASSUMPTION A2: all three error bits are cleared by writing one; the data
    // book says so for bits 13 and 12 only.
    logic [7:0] clr, set;
    assign clr = (we && addr == 6'h01 && be[3]) ? wdata[31:24] : 8'h00;
    assign set = {2'b00, set_mabort, set_rtabort, set_stabort, 3'b000};
    always_ff @(posedge clk) begin
        if (!rst_n) status_hi <= 8'h02;
        else status_hi <= 8'h02 | (((status_hi & ~clr) | set) & 8'h38);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) r80 <= 16'h0078;
        else if (we && addr == 6'h20) begin
            if (be[0]) r80[7:0]  <= wdata[7:0] & 8'hFD;
            if (be[1]) r80[15:8] <= wdata[15:8];
        end
    end

    always_comb begin
        rdata = 32'h0;
        if (!addr[7]) rdata = cfg[32 * addr[6:2] +: 32];
        else if (addr == 6'h20) rdata = {16'h0, r80};
    end
endmodule
`default_nettype wire
