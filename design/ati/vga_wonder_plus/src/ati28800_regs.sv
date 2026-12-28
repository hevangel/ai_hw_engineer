// ATI 28800 extended registers at 1CEh (index) / 1CFh (data). Bit meanings
// are from vgadoc and the BIOS; no 28800 datasheet has been found.
//
// Indices A0h-BFh are read/write storage except: AAh reads the chip revision;
// B0h bits 4-3 read the memory size (10b 512 KB, 01b 1 MB, 00b 256 KB); B7h
// bit 3 reads the 93C46 DO pin. B3h drives the EEPROM (bit 3 CS, bit 1 SK,
// bit 0 DI). Other indices read FFh.
module ati28800_regs #(
    parameter logic [7:0] CHIP_ID = 8'h05
) (
    input  logic        clk,
    input  logic        rst_n,        // synchronous, active low
    input  logic        io_wr,        // one pulse per byte write
    input  logic        io_rd,
    input  logic        aen,
    input  logic [15:0] io_addr,
    input  logic [7:0]  bus_din,
    output logic [7:0]  bus_dout,
    output logic        bus_dout_en,
    input  logic [1:0]  mem_size,     // 0: 256 KB, 1: 512 KB, 2: 1 MB
    output logic        ee_cs,
    output logic        ee_sk,
    output logic        ee_di,
    input  logic        ee_do,
    output logic [7:0]  r_a3,         // bit 4 display start bit 17
    output logic [7:0]  r_b0,         // bit 5 256 colour, bit 6 start bit 16
    output logic [7:0]  r_b2,         // banks
    output logic [7:0]  r_b3,         // EEPROM; bit 6 planar 16-dot fetch
    output logic [7:0]  r_b4,         // emulation and write protects
    output logic [7:0]  r_b5,         // bits 1-0 blanking select and invert
    output logic [7:0]  r_b6,         // bits 4-3 16-dot characters
    output logic [7:0]  r_b8,         // bits 7-6 clock divide
    output logic [7:0]  r_b9,         // bit 1 clock select 3
    output logic [7:0]  r_be          // bit 1 interlace, 3 dual bank, 4 clock select 2
);
    logic [7:0] index;
    logic [7:0] regs [32];            // A0h-BFh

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
        if (index == 8'hAA) rd = CHIP_ID;
        if (index == 8'hB0) rd[4:3] = mem_size == 2'd2 ? 2'b01 : mem_size == 2'd1 ? 2'b10 : 2'b00;
        if (index == 8'hB7) rd[3] = ee_do;
    end

    assign bus_dout_en = io_rd && (sel_index || sel_data);
    assign bus_dout    = sel_index ? index : rd;

    assign r_a3 = regs[5'h03];
    assign r_b0 = regs[5'h10];
    assign r_b2 = regs[5'h12];
    assign r_b3 = regs[5'h13];
    assign r_b4 = regs[5'h14];
    assign r_b5 = regs[5'h15];
    assign r_b6 = regs[5'h16];
    assign r_b8 = regs[5'h18];
    assign r_b9 = regs[5'h19];
    assign r_be = regs[5'h1E];
    assign ee_cs = r_b3[3];
    assign ee_sk = r_b3[1];
    assign ee_di = r_b3[0];

`ifdef FORMAL
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;
    always_comb if (!f_past_valid) assume (!rst_n);
    always_comb assume (!(io_wr && io_rd));

    always_ff @(posedge clk) if (f_past_valid && $past(rst_n) && rst_n) begin
        if (!$past(io_wr && sel_data)) begin
            assert ($stable(r_b2) && $stable(r_b3) && $stable(r_b4) && $stable(r_be));
        end
    end
    always_comb if (f_past_valid && rst_n) begin
        if (bus_dout_en) assert (io_rd && !aen && (io_addr == 16'h01CE || io_addr == 16'h01CF));
        if (bus_dout_en && sel_data && index == 8'hAA) assert (bus_dout == CHIP_ID);
        if (bus_dout_en && sel_data && index == 8'hB0 && mem_size == 2'd2) assert (bus_dout[4:3] == 2'b01);
        if (bus_dout_en && sel_data && index == 8'hB7) assert (bus_dout[3] == ee_do);
        if (bus_dout_en && sel_data && !in_range) assert (bus_dout == 8'hFF);
        cover (ee_cs && ee_sk && ee_di);
        cover (r_b2[4:1] == 4'hF);
        cover (bus_dout_en && index == 8'hB7 && bus_dout[3]);
    end
`endif
endmodule
