// AMD-645 PCI configuration space, functions 0 (PCI-ISA bridge), 1 (IDE),
// 2 (USB) and 3 (power management). Source: data sheet 21095B chapters 6, 7.
`default_nettype none
module amd645_cfg #(
    parameter logic [7:0] REVISION = 8'h00   // 00h = first silicon
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        req,          // one-cycle configuration access
    input  wire logic        we,
    input  wire logic [2:0]  func,
    input  wire logic [7:2]  regnum,
    input  wire logic [3:0]  be,
    input  wire logic [31:0] wdata,
    output logic [31:0]      rdata,
    output logic             present,      // the function answers (DEVSEL#)
    // function n, offset o (00h-6Fh, and C0h-C1h constant) at [8*(256n+o)]
    output logic [8191:0]    cfg
);
    // ASSUMPTION entries are listed in spec/spec.md.
    function automatic logic [7:0] rst_val(input logic [1:0] f, input logic [7:0] o);
        rst_val = 8'h00;
        unique case (o)
            8'h00: rst_val = 8'h06;
            8'h01: rst_val = 8'h11;
            8'h08: rst_val = REVISION;
            default: ;
        endcase
        unique case (f)
            2'd0: unique case (o)
                8'h02: rst_val = 8'h86;  8'h03: rst_val = 8'h05;   // 0586h
                8'h04: rst_val = 8'h0F;  8'h07: rst_val = 8'h02;
                8'h0A: rst_val = 8'h01;  8'h0B: rst_val = 8'h06;
                8'h0E: rst_val = 8'h80;                           // multifunction
                8'h48: rst_val = 8'h01;  8'h4A: rst_val = 8'h04;
                8'h4F: rst_val = 8'h03;  8'h50: rst_val = 8'h24;
                8'h59: rst_val = 8'h04;                           // ASSUMPTION: B2
                default: ;
            endcase
            2'd1: unique case (o)
                8'h02: rst_val = 8'h71;  8'h03: rst_val = 8'h05;   // 0571h
                8'h04: rst_val = 8'h80;
                8'h06: rst_val = 8'h80;  8'h07: rst_val = 8'h02;
                8'h09: rst_val = 8'h8A;
                8'h0A: rst_val = 8'h01;  8'h0B: rst_val = 8'h01;
                8'h0D: rst_val = 8'h20;
                8'h10: rst_val = 8'hF1;  8'h11: rst_val = 8'h01;
                8'h14: rst_val = 8'hF5;  8'h15: rst_val = 8'h03;
                8'h18: rst_val = 8'h71;  8'h19: rst_val = 8'h01;
                8'h1C: rst_val = 8'h75;  8'h1D: rst_val = 8'h03;
                8'h20: rst_val = 8'h01;  8'h21: rst_val = 8'hCC;
                8'h3C: rst_val = 8'h0E;
                8'h40: rst_val = 8'h04;  8'h41: rst_val = 8'h02;
                8'h42: rst_val = 8'h09;  8'h43: rst_val = 8'h3A;
                8'h44: rst_val = 8'h68;  8'h46: rst_val = 8'hC0;
                8'h48, 8'h49, 8'h4A, 8'h4B: rst_val = 8'hA8;
                8'h4C, 8'h4E, 8'h4F: rst_val = 8'hFF;
                8'h50, 8'h51, 8'h52, 8'h53: rst_val = 8'h03;
                8'h58, 8'h59, 8'h5A, 8'h5B,
                8'h5C, 8'h5D, 8'h5E, 8'h5F: rst_val = 8'hA8;
                8'h61, 8'h69: rst_val = 8'h02;
                default: ;
            endcase
            2'd2: unique case (o)
                8'h02: rst_val = 8'h38;  8'h03: rst_val = 8'h30;   // 3038h
                8'h07: rst_val = 8'h02;
                8'h0A: rst_val = 8'h03;  8'h0B: rst_val = 8'h0C;
                8'h0D: rst_val = 8'h16;
                8'h20: rst_val = 8'h01;  8'h21: rst_val = 8'h03;   // ASSUMPTION: B3
                8'h3D: rst_val = 8'h04;
                8'h44: rst_val = 8'hC2;
                8'h47: rst_val = 8'h0C;
                8'h60: rst_val = 8'h10;
                default: ;
            endcase
            default: unique case (o)
                8'h02: rst_val = 8'h40;  8'h03: rst_val = 8'h30;   // 3040h
                8'h06: rst_val = 8'h80;  8'h07: rst_val = 8'h02;
                8'h0D: rst_val = 8'h16;
                8'h20: rst_val = 8'h01;
                8'h40: rst_val = 8'hC0;
                default: ;
            endcase
        endcase
    endfunction

    function automatic logic [7:0] rw_mask(input logic [1:0] f, input logic [7:0] o);
        rw_mask = 8'h00;
        unique case (f)
            2'd0: begin
                unique case (o)
                    8'h04: rw_mask = 8'h08;
                    8'h40: rw_mask = 8'hFF;  8'h41: rw_mask = 8'h28;
                    8'h42: rw_mask = 8'h8F;  8'h43: rw_mask = 8'hFF;
                    8'h44: rw_mask = 8'h08;  8'h45: rw_mask = 8'hFF;
                    8'h46: rw_mask = 8'h13;  8'h47: rw_mask = 8'hF7;
                    8'h48: rw_mask = 8'h0F;  8'h4A: rw_mask = 8'hCF;
                    8'h4C, 8'h4D, 8'h4E, 8'h4F: rw_mask = 8'hFF;
                    8'h54: rw_mask = 8'h0F;
                    8'h55, 8'h56, 8'h57: rw_mask = 8'hFF;
                    8'h58: rw_mask = 8'h0F;  8'h59: rw_mask = 8'h07;
                    8'h5B: rw_mask = 8'h02;
                    default: ;
                endcase
                // distributed DMA base/enable, channels 0-3 and 5-7
                if (o >= 8'h60 && o <= 8'h6F && o[3:1] != 3'd4)
                    rw_mask = o[0] ? 8'hFF : 8'hF8;
            end
            2'd1: unique case (o)
                8'h04: rw_mask = 8'h05;
                8'h09: rw_mask = 8'h05;
                8'h0D: rw_mask = 8'hFF;
                8'h10, 8'h18: rw_mask = 8'hF8;
                8'h14, 8'h1C: rw_mask = 8'hFC;
                8'h11, 8'h15, 8'h19, 8'h1D, 8'h21: rw_mask = 8'hFF;
                8'h20: rw_mask = 8'hF0;
                8'h3C: rw_mask = 8'hFF;
                8'h40: rw_mask = 8'h03;
                8'h41, 8'h43, 8'h44, 8'h45, 8'h46: rw_mask = 8'hFF;
                8'h48, 8'h49, 8'h4A, 8'h4B, 8'h4C, 8'h4D, 8'h4E, 8'h4F,
                8'h50, 8'h51, 8'h52, 8'h53: rw_mask = 8'hFF;
                8'h60, 8'h68: rw_mask = 8'hFF;
                8'h61, 8'h69: rw_mask = 8'h0F;
                default: ;
            endcase
            2'd2: unique case (o)
                8'h04: rw_mask = 8'h97;  8'h0D: rw_mask = 8'hFF;
                8'h20: rw_mask = 8'hE0;  8'h21: rw_mask = 8'hFF;
                8'h3C: rw_mask = 8'hFF;  8'h3D: rw_mask = 8'hFF;
                8'h40, 8'h41: rw_mask = 8'hFF;
                default: ;
            endcase
            default: unique case (o)
                8'h04: rw_mask = 8'h01;  8'h0D: rw_mask = 8'hFF;
                8'h21: rw_mask = 8'hFF;
                8'h40: rw_mask = 8'hC0;  8'h41: rw_mask = 8'hFF;
                8'h42: rw_mask = 8'h0F;
                8'h44, 8'h45, 8'h46, 8'h47,
                8'h50, 8'h51, 8'h52, 8'h53: rw_mask = 8'hFF;
                8'h61, 8'h62, 8'h63: rw_mask = 8'hFF;
                default: ;
            endcase
        endcase
    endfunction

    function automatic logic [7:0] w1c_mask(input logic [1:0] f, input logic [7:0] o);
        w1c_mask = 8'h00;
        if (o == 8'h07) unique case (f)
            2'd0: w1c_mask = 8'h90;
            2'd1: w1c_mask = 8'hF1;
            2'd2: w1c_mask = 8'h78;
            default: ;
        endcase
    endfunction

    // Functions 1 and 2 disappear when 48h bits 1 and 2 are set.
    logic ide_off, usb_off;
    assign ide_off = cfg[8*'h48 + 1];
    assign usb_off = cfg[8*'h48 + 2];
    assign present = !func[2] && !(func[1:0] == 2'd1 && ide_off)
                     && !(func[1:0] == 2'd2 && usb_off);

    for (genvar f = 0; f < 4; f++) begin : g_func
        for (genvar i = 0; i < 256; i++) begin : g_reg
            localparam logic [1:0] FN  = f[1:0];
            localparam logic [7:0] OFF = i[7:0];
            localparam logic [7:0] RV  = rst_val(FN, OFF);
            localparam logic [7:0] RW  = rw_mask(FN, OFF);
            localparam logic [7:0] WC  = w1c_mask(FN, OFF);
            if (RW == 8'h00 && WC == 8'h00) begin : g_const
                // C0h-C1h of function 2 is the legacy support register.
                assign cfg[8*(256*f+i) +: 8] = (f == 2 && i == 193) ? 8'h20 : RV;
            end else begin : g_flop
                logic       sel;
                logic [7:0] wd, q;
                assign sel = req && we && present && func[1:0] == FN
                             && regnum == OFF[7:2] && be[OFF[1:0]];
                assign wd = wdata[8*OFF[1:0] +: 8];
                always_ff @(posedge clk) begin
                    if (!rst_n) q <= RV;
                    else if (sel) q <= ((q & ~RW) | (wd & RW)) & ~(wd & WC);
                end
                assign cfg[8*(256*f+i) +: 8] = q;
            end
        end
    end

    // Offsets 61h-63h of function 3 are write-only values that appear at
    // 09h-0Bh.
    logic [31:0] raw;
    assign raw = cfg[{func[1:0], regnum, 5'b0} +: 32];
    always_comb begin
        rdata = raw;
        if (!present) rdata = 32'hFFFF_FFFF;
        else if (func[1:0] == 2'd3 && regnum == 6'h02)
            rdata = {cfg[8*('h300+'h61) +: 24], raw[7:0]};
        else if (func[1:0] == 2'd3 && regnum == 6'h18)
            rdata = {24'h0, raw[7:0]};
    end
endmodule
`default_nettype wire
