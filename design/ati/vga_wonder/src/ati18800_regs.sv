// ATI 18800 extended registers at 1CEh (index) / 1CFh (data), as BIOS
// V3-1.02 uses them (design/ati/vga_wonder spec section 3). No 18800
// datasheet has been found; bit meanings are from the manual (BBh), vgadoc
// and the ROM.
//
// Modelled behaviour: indices A0h-BFh are read/write storage; B3h drives the
// 93C46 pins (bit 3 CS, bit 1 SK, bit 0 DI, ASSUMPTION A1); B7h bit 3 reads
// the EEPROM DO pin; BBh bit 5 reads the memory-size strap; B2h bits 4-1 are
// the 64 KB page (manual App. B; 512 KB needs three bits). Other indices read
// FFh.
module ati18800_regs (
    input  logic       clk,
    input  logic       rst_n,          // synchronous, active low
    input  logic       io_wr,          // one pulse per byte write
    input  logic       io_rd,
    input  logic       aen,
    input  logic [15:0] io_addr,
    input  logic [7:0] bus_din,
    output logic [7:0] bus_dout,
    output logic       bus_dout_en,
    input  logic       mem_512k,       // 1: 512 KB fitted
    output logic       ee_cs,
    output logic       ee_sk,
    output logic       ee_di,
    input  logic       ee_do,
    output logic [7:0] r_b0,           // 256-colour enables, 512K addressing, start 17:16
    output logic [7:0] r_b2,           // bit 0 interlace, bits 3-1 page, bit 6 clock select
    output logic [7:0] r_b4,           // emulation enables and write protects
    output logic [7:0] r_b6,           // bits 4-3 16-dot characters
    output logic [7:0] r_b8,           // bits 7-6 clock divide
    output logic [7:0] r_be            // bit 4 clock select
);
    logic [7:0] index;
    logic [7:0] regs [32];             // A0h-BFh

    // ASSUMPTION A5: 1CEh/1CFh are decoded on A15-A0 (the ROM stores 1CEh
    // as a word at C000:0010h, above the 10-bit ISA range aliases)
    logic sel_index, sel_data, in_range;
    assign sel_index = !aen && io_addr == 16'h01CE;
    assign sel_data  = !aen && io_addr == 16'h01CF;
    assign in_range  = index[7:5] == 3'b101;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            index <= 8'h00;
            for (int i = 0; i < 32; i++) regs[i] <= 8'h00;
        end else begin
            if (io_wr && sel_index) index <= bus_din;
            if (io_wr && sel_data && in_range) regs[index[4:0]] <= bus_din;
        end
    end

    logic [7:0] rd;
    always_comb begin
        rd = in_range ? regs[index[4:0]] : 8'hFF;
        if (index == 8'hB7) rd[3] = ee_do;
        if (index == 8'hBB) rd[5] = mem_512k;
    end

    assign bus_dout_en = io_rd && (sel_index || sel_data);
    assign bus_dout    = sel_index ? index : rd;
    assign ee_cs = regs[5'h13][3];     // B3h
    assign ee_sk = regs[5'h13][1];
    assign ee_di = regs[5'h13][0];
    assign r_b0 = regs[5'h10];
    assign r_b2 = regs[5'h12];
    assign r_b4 = regs[5'h14];
    assign r_b6 = regs[5'h16];
    assign r_b8 = regs[5'h18];
    assign r_be = regs[5'h1E];

`ifdef FORMAL
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;
    always_comb if (!f_past_valid) assume (!rst_n);
    always_comb assume (!(io_wr && io_rd));

    always_ff @(posedge clk) if (f_past_valid && $past(rst_n) && rst_n) begin
        // EEPROM pins and page change only on a data-port write
        if (!$past(io_wr && sel_data)) begin
            assert ($stable(ee_cs) && $stable(ee_sk) && $stable(ee_di) && $stable(r_b2) && $stable(r_b4));
        end
    end
    always_comb if (f_past_valid && rst_n) begin
        if (bus_dout_en) assert (io_rd && !aen && (io_addr == 16'h01CE || io_addr == 16'h01CF));
        if (bus_dout_en && sel_data && index == 8'hB7) assert (bus_dout[3] == ee_do);
        if (bus_dout_en && sel_data && index == 8'hBB) assert (bus_dout[5] == mem_512k);
        if (bus_dout_en && sel_data && !in_range) assert (bus_dout == 8'hFF);
        cover (ee_cs && ee_sk && ee_di);
        cover (r_b2[3:1] == 3'h7);
        cover (bus_dout_en && index == 8'hB7 && bus_dout[3]);
    end
`endif
endmodule
