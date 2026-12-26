// ATI EGA Wonder (1987, board P/N 16892 rev 1) gate-array functions that
// BIOS v4.03 relies on: the ATI register file at 2C8h/2C9h, snooping of the
// EGA's write-only index registers, and SoftSense (trap of CGA/MDA/Hercules
// port writes into a capture FIFO, signalled by NMI).
//
// Spec: design/ati/ega_wonder/spec/spec.md sections 5.8-5.12. No ATI or
// gate-array document has been found; every behaviour below is recovered
// from how ROM v4.03 uses the registers. Rules the ROM does not pin down are
// marked ASSUMPTION with their ledger number (spec section 7).
//
// Not modelled here: the Chips & Technologies EGA chips (CRTC, sequencer,
// graphics and attribute controllers), video memory, the scan converter and
// the clock generator. ega_wr_block and clk_sel2 are the hooks to them.
module ati_egaw_gate (
    input  logic       clk,
    input  logic       rst_n,         // synchronous, active low
    input  logic       base_3xx,      // jumper P6: 0 = 2C8h/2C9h, 1 = 3C8h/3C9h
    // ISA I/O, transaction level: one strobe cycle per byte transfer
    input  logic       io_wr,
    input  logic       io_rd,
    input  logic       aen,           // DMA cycle: ignore the address
    input  logic [9:0] io_addr,
    input  logic [7:0] bus_din,
    output logic [7:0] bus_dout,
    output logic       bus_dout_en,
    output logic       ega_wr_block,  // this io_wr is trapped: the EGA must not see it
    output logic       nmi,           // to the ISA I/O channel check (NMI) line, high = asserted
    output logic       clk_sel2       // ATI 01h bit 6, third clock-select bit (A11)
);
    localparam int NREGS      = 48;   // indices 00h-2Fh
    localparam int FIFO_DEPTH = 6;    // entries at 20h/21h ... 2Ah/2Bh (spec 5.8)

    logic [7:0] index;
    logic [7:0] regs [NREGS];
    logic [2:0] fifo_cnt;             // 0 = empty ... 6 = full

    // ---------------------------------------------------------------------
    // Decode
    // ---------------------------------------------------------------------
    logic [9:0] base;
    logic       sel_index, sel_data, cga_port, trap_en, trap_wr, rearm;
    logic       cpu_reg_wr, crtc_idx_snoop;

    assign base      = base_3xx ? 10'h3C8 : 10'h2C8;
    assign sel_index = !aen && io_addr == base;
    assign sel_data  = !aen && io_addr == base + 10'd1;
    // 3B0h-3BFh and 3D0h-3DFh, the MDA/Hercules and CGA windows
    assign cga_port  = !aen && (io_addr[9:4] == 6'h3B || io_addr[9:4] == 6'h3D);
    // ASSUMPTION A8: 00h bit 3 enables the trap; 01h bit 2 (set by the BIOS
    // while it replays the FIFO) masks it. Every write in both windows is
    // trapped while enabled.
    assign trap_en   = regs[6'h00][3] && !regs[6'h01][2];
    assign trap_wr   = io_wr && cga_port && trap_en;
    assign ega_wr_block = trap_wr;

    assign cpu_reg_wr = io_wr && sel_data;
    // 01h bit 0 written 1 -> 0 re-arms: FIFO emptied, NMI released (spec 5.8)
    assign rearm      = cpu_reg_wr && index == 8'h01 && regs[6'h01][0] && !bus_din[0];

    // ASSUMPTION A12: 08h holds the last 6845 index written. Trapped index
    // writes to 3x0/3x2/3x4/3x6 (the 6845's partial decode on CGA/MDA) and
    // untrapped writes to 3B4h/3D4h both update it.
    assign crtc_idx_snoop = io_wr && cga_port && !io_addr[3] && !io_addr[0]
                            && (trap_wr || io_addr[2:0] == 3'd4);

    logic [5:0] slot_val, slot_code;  // FIFO entry n: value at 20h+2n, port code at 21h+2n
    assign slot_val  = 6'h20 + {2'b00, fifo_cnt, 1'b0};
    assign slot_code = slot_val + 6'd1;

    logic fifo_full;
    assign fifo_full = fifo_cnt == 3'(FIFO_DEPTH);

    // ---------------------------------------------------------------------
    // Registers
    // ---------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            index    <= 8'h00;
            fifo_cnt <= 3'd0;
            nmi      <= 1'b0;
            for (int i = 0; i < NREGS; i++) regs[i] <= 8'h00;
        end else begin
            if (io_wr && sel_index) index <= bus_din;

            for (int i = 0; i < NREGS; i++) begin
                // CPU write. 0Ah, 2Ch and 2Eh are read-only aliases/status.
                if (cpu_reg_wr && index == 8'(i) && i != 'h0A && i != 'h2C && i != 'h2E)
                    regs[i] <= bus_din;
                // Trap capture: port code = 10h | A3-A0 (spec 5.8)
                if (trap_wr && !fifo_full && 6'(i) == slot_val)  regs[i] <= bus_din;
                if (trap_wr && !fifo_full && 6'(i) == slot_code) regs[i] <= {4'h1, io_addr[3:0]};
                if (crtc_idx_snoop && i == 'h08) regs[i] <= bus_din;
                // ASSUMPTION A12: snoops of the EGA's write-only index registers
                if (io_wr && !aen && io_addr == 10'h3C4 && i == 'h09) regs[i] <= bus_din;
                if (io_wr && !aen && io_addr == 10'h3CE && i == 'h06) regs[i] <= bus_din;
            end

            if (trap_wr) begin
                nmi <= 1'b1;
                if (!fifo_full) fifo_cnt <= fifo_cnt + 3'd1;
            end
            if (rearm) begin
                nmi      <= 1'b0;
                fifo_cnt <= 3'd0;
            end
        end
    end

    // ---------------------------------------------------------------------
    // Read path
    // ---------------------------------------------------------------------
    logic [7:0] reg_rd;
    always_comb begin
        reg_rd = 8'h00;                               // undecoded index
        if (index < 8'(NREGS)) reg_rd = regs[index[5:0]];
        unique case (index)
            8'h0A:   reg_rd = regs[6'h03];            // ASSUMPTION A9: read-back of 03h
            8'h2C:   reg_rd = {5'b0, fifo_cnt - 3'd1};// entries - 1; 07h = empty
            8'h2E:   reg_rd = regs[6'h01];            // read-back of 01h (spec 5.8)
            default: ;
        endcase
    end

    assign bus_dout_en = io_rd && (sel_index || sel_data);
    assign bus_dout    = sel_index ? index : reg_rd;
    assign clk_sel2    = regs[6'h01][6];

`ifdef FORMAL
    // ---------------------------------------------------------------------
    // Properties (plans/formal_plan.md)
    // ---------------------------------------------------------------------
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;
    always_comb if (!f_past_valid) assume (!rst_n);
    // One bus transfer per cycle
    always_comb assume (!(io_wr && io_rd));

    always_ff @(posedge clk) if (f_past_valid && $past(rst_n)) begin
        // FIFO never holds more than six entries
        assert (fifo_cnt <= 3'(FIFO_DEPTH));
        // NMI rises only on a trapped write
        if (nmi && !$past(nmi)) assert ($past(trap_wr));
        // NMI is released only by the re-arm pulse
        if (!nmi && $past(nmi)) assert ($past(rearm));
        // re-arm empties the FIFO and releases NMI
        if ($past(rearm)) assert (fifo_cnt == 3'd0 && !nmi);
        // a trapped write is stored at the next free entry with its port code
        if ($past(trap_wr) && !$past(fifo_full)) begin
            assert (regs[$past(slot_val)]  == $past(bus_din));
            assert (regs[$past(slot_code)] == {4'h1, $past(io_addr[3:0])});
            assert (fifo_cnt == $past(fifo_cnt) + 3'd1);
        end
        // a full FIFO keeps its count and entries
        if ($past(trap_wr) && $past(fifo_full)) assert (fifo_cnt == 3'(FIFO_DEPTH));
        // no trap while disabled or during replay
        if (!$past(regs[6'h00][3]) || $past(regs[6'h01][2])) assert (fifo_cnt == $past(fifo_cnt) || $past(rearm));
    end
    always_comb if (f_past_valid && rst_n) begin
        // only a CGA/MDA-window write can be blocked from the EGA
        if (ega_wr_block) assert (io_wr && !aen && (io_addr[9:4] == 6'h3B || io_addr[9:4] == 6'h3D));
        // the card drives the bus only for its two ports
        if (bus_dout_en) assert (io_rd && !aen && (io_addr == base || io_addr == base + 10'd1));
        // 2Ch reads the entry count minus one
        if (io_rd && sel_data && index == 8'h2C) assert (bus_dout == {5'b0, fifo_cnt - 3'd1});
    end
    always_ff @(posedge clk) if (f_past_valid && rst_n) begin
        cover (fifo_full);
        cover ($past(trap_wr) && $past(fifo_full));
        cover ($past(nmi) && !nmi);
        cover (bus_dout_en && base_3xx);
        cover (regs[6'h06] != 8'h00 && regs[6'h09] != 8'h00 && regs[6'h08] != 8'h00);
    end
`endif
endmodule
