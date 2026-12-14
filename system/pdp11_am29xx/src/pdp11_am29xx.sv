`timescale 1ns/1ps
// DEC PDP-11/20 (KA11 processor) reconstructed from four Am2901 slices and
// one Am2910 microsequencer. See spec/spec.md for the sourced contract and
// the assumption ledger.
//
// Clocking. One microcycle is one period of clk_i. The Am2901 latches its
// A/B operands while the clock is high and writes its register file while it
// is low; the Am2910, the control-store pipeline and all glue registers
// advance on the rising edge. The glue samples falling-edge copies of Y and
// of the carry, overflow and shift-out pins (y_q ...), and a value that
// feeds back from Y into D goes through the rising-edge copy y_p (the race
// rule of the PDP-10 reconstruction, which uses the same slice model).
//
// Slice registers: R0-R7 (R6 = SP, R7 = PC), SRC, DST and six temporaries.
// Q holds the constant 2 from power-up on, so an instruction fetch can add
// 2 to the PC while the D bus carries the instruction word.
//
// Bus aborts. A microword that reads (D = MEM/MEMX) or writes memory checks
// the address in the same cycle: a word access to an odd address, or an
// I/O-page address with no device, is an abort. The abort suppresses every
// write of that microword (slice RAM and Q, glue registers, memory, device
// registers), latches the trap request and forces the next microaddress to
// the abort word, which restarts the fetch/trap loop with a cleared Am2910
// stack. Condition codes are committed in the same microword as the result
// write, so an aborted write leaves them unchanged.
`ifndef PDP11_AM29XX_SV
`define PDP11_AM29XX_SV

module pdp11_am29xx (
    input  logic         clk_i,
    input  logic         rst_n_i,
    input  logic [15:0]  sw_i,          // console switch register (177570)
    input  logic         start_i,       // console START at start_addr_i
    input  logic [15:0]  start_addr_i,
    input  logic         halt_i,        // console HALT (level)
    input  logic         cont_i,        // console CONTINUE (pulse)
    input  logic         tick_i,        // line-frequency clock tick
    input  logic         tty_fast_i,
    input  logic         kbd_valid_i,
    input  logic [7:0]   kbd_data_i,
    output logic         kbd_pop_o,
    output logic [7:0]   tty_data_o,
    output logic         tty_stb_o,
    // PC11 paper tape: reader input and punch output (host side).
    input  logic         ptr_attached_i,
    input  logic         ptr_valid_i,
    input  logic [7:0]   ptr_data_i,
    output logic         ptr_pop_o,
    input  logic         ptp_attached_i,
    output logic [7:0]   ptp_data_o,
    output logic         ptp_stb_o,
    input  logic         lpt_attached_i,   // LP11 has paper (host file)
    output logic [6:0]   lpt_data_o,
    output logic         lpt_stb_o,
    // Installed memory in bytes (at most 0160000, 28K words, without the
    // KT11-D; up to 0760000 with it).
    input  logic [17:0]  mem_bytes_i,
    // KT11-D memory management installed (11/40-style kernel and user
    // modes, MFPI/MTPI); without it the processor is a plain 11/20.
    input  logic         mmu_i,
    input  logic         kj11_i,      // KJ11-A stack limit register (11/40 build)
    input  logic         eis_i,       // KE11-E EIS: MUL, DIV, ASH, ASHC (11/40 build)
    input  logic         fis_i,       // KE11-F FIS: FADD, FSUB, FMUL, FDIV (11/40 build)
    // RF11 and RK11 disk surfaces (host side): a read is answered on
    // dsk_rdata_i in the next cycle.
    input  logic         rf_attached_i,
    input  logic         rk_attached_i,
    output logic         dsk_unit_o,
    output logic [21:0]  dsk_addr_o,
    output logic         dsk_rd_o,
    output logic         dsk_we_o,
    output logic [15:0]  dsk_wdata_o,
    input  logic [15:0]  dsk_rdata_i,
    // Terminals on the DC11 lines (host side).
    input  logic [7:0]   dcl_conn_i,
    input  logic         dcl_rx_stb_i,
    input  logic [2:0]   dcl_rx_line_i,
    input  logic [7:0]   dcl_rx_data_i,
    output logic [7:0]   dcl_tx_stb_o,
    output logic [63:0]  dcl_tx_data_o,
    output logic         dcl_hup_stb_o,
    output logic [2:0]   dcl_hup_line_o,
    // DECtape images (TC11 units 0-1); a read is answered on tap_rdata_i
    // in the next cycle.
    input  logic [7:0]   dt_att_i,
    output logic [2:0]   tap_unit_o,
    output logic [17:0]  tap_addr_o,
    output logic         tap_rd_o,
    output logic         tap_we_o,
    output logic [17:0]  tap_wdata_o,
    input  logic [17:0]  tap_rdata_i,
    // Architectural state for the panel and the oracle.
    output logic [15:0]  ir_o,
    output logic [15:0]  mar_o,
    output logic [15:0]  psw_o,
    output logic [15:0]  dr_o,          // display register (177570 write)
    output logic         halted_o,
    output logic [9:0]   microaddr_o,
    output logic [15:0]  y_o,
    output logic [127:0] regs_o,        // R0-R7 (simulation view)
    // Instruction trace, SIMH history order: PC, SP and PSW at the fetch.
    output logic         trace_o,
    output logic [15:0]  trace_pc_o,
    output logic [15:0]  trace_sp_o,
    output logic [15:0]  trace_psw_o,
    output logic [15:0]  trace_ir_o,
    // Host access to memory (word address).
    input  logic [16:0]  host_addr_i,
    input  logic [15:0]  host_wdata_i,
    input  logic         host_we_i,
    output logic [15:0]  host_rdata_o
);

  `include "pdp11_defs.svh"

  // Processor hold: a disk controller stops the processor clock while it
  // moves a block (NPR, ASSUMPTION A13), and the KE11-A while it steps
  // through an operation (ASSUMPTION A12), and the TC11 while it acts on a
  // command or a tape event. The holds change only just
  // after a rising edge of clk_i, while clk_i is high, so cpu_clk has no
  // glitch: it stays high for the held cycles and the processor's next edge
  // is the first one after.
  logic hold, dk_hold, ke_hold, tc_hold;
  assign hold = dk_hold | ke_hold | tc_hold;
  wire  cpu_clk = clk_i | hold;

  pdp11_uc_pkg::pdp11_uc_t uc, uc_rom;
  logic [9:0] micro_addr;

  // ------------------------------------------------------------ state
  logic [15:0] ir_q, mar_q, start_addr_q, dr_q;
  logic [15:0] psw_q;                 // {CM, PM, 0000, IPL[2:0], T, N, Z, V, C}
  logic [3:0]  ccp_q;                 // pending N Z V C
  logic        shc_q;                 // captured shift-out
  logic [11:0] trq_q;                 // trap requests, highest priority first
  logic [7:0]  vec_q;
  logic        yel_svc_q, halted_q, start_req_q, init_done_q;

  // Trap request bits (SIMH TRAP_V_* order among the 11/20's traps and the
  // KT11-D's abort).
  localparam int TR_ODD = 0, TR_NXM = 1, TR_MME = 2, TR_PRV = 3, TR_ILL = 4,
                 TR_BPT = 5, TR_IOT = 6, TR_EMT = 7, TR_TRAP = 8, TR_TRC = 9,
                 TR_YEL = 10, TR_FPE = 11;

  // Processor modes (KT11-D): current and previous mode from the PSW; R6
  // is banked, the user SP living in slice register T4 (the KD11-A also
  // kept it in its scratchpad). A word's space field picks the mode of
  // its memory reference and of R6: current, previous (MFPI/MTPI) or
  // kernel (trap vectors).
  wire [1:0]  cm = psw_q[15:14];
  wire [1:0]  pm = psw_q[13:12];
  wire        mode_user = (cm == 2'b11);
  wire [15:0] psw_mask = mmu_i ? 16'o170377 : 16'o000377;

  // ------------------------------------------------------------ datapath
  logic [15:0] y_bus, y_q, y_p, d_val;
  logic        cy_w, cy_b, ovr_w, ovr_b, shout;
  logic        cy_w_q, cy_b_q, ovr_w_q, ovr_b_q, shout_q;
  logic        cn, cond, kill, byte_eff, ir_byte;
  logic [3:0]  a_addr, b_addr;
  logic [255:0] slice_regs;

  wire [15:0] ir_map = uc.ir_load ? d_val : ir_q;   // dispatch from the word being loaded

  // MFPD/MTPD (1065, 1066) are word instructions.
  assign ir_byte = ir_q[15] && (ir_q[14:12] != 3'o6) &&
                   (ir_q[14:6] != 9'o065) && (ir_q[14:6] != 9'o066);
  always_comb begin
    unique case (uc.bm)
      BM_IR:   byte_eff = ir_byte;
      BM_BYTE: byte_eff = 1'b1;
      default: byte_eff = 1'b0;
    endcase
  end

  logic [1:0] reg_mode, ref_mode;
  always_comb begin
    unique case (uc.space)
      SPACE_PREV: begin reg_mode = pm; ref_mode = pm; end
      SPACE_KERN: begin reg_mode = cm; ref_mode = 2'b00; end
      default:    begin reg_mode = cm; ref_mode = cm; end
    endcase
    unique case (uc.asel)
      RS_IRS:  a_addr = {1'b0, ir_q[8:6]};
      RS_IRD:  a_addr = {1'b0, ir_q[2:0]};
      RS_IRS1: a_addr = {1'b0, ir_q[8:7], 1'b1};   // EIS: R|1
      default: a_addr = uc.a;
    endcase
    unique case (uc.bsel)
      RS_IRS:  b_addr = {1'b0, ir_q[8:6]};
      RS_IRD:  b_addr = {1'b0, ir_q[2:0]};
      RS_IRS1: b_addr = {1'b0, ir_q[8:7], 1'b1};
      default: b_addr = uc.b;
    endcase
    if (mmu_i && reg_mode == 2'b11) begin
      if (a_addr == 4'd6) a_addr = 4'd14;
      if (b_addr == 4'd6) b_addr = 4'd14;
    end
  end

  always_comb begin
    unique case (uc.cn)
      CN_ZERO: cn = 1'b0;
      CN_ONE:  cn = 1'b1;
      CN_C:    cn = psw_q[0];
      CN_NOTC: cn = !psw_q[0];
      CN_QB:   cn = qb_q;                          // EIS: carry of an earlier word
      CN_CY:   cn = cy_q;                          // FIS: carry of the low word
      CN_NSTK: cn = !stky_q;                       // FIS: borrow of the bits shifted out
      default: cn = 1'b0;
    endcase
  end

  pdp11_datapath datapath (
      .clk_i(cpu_clk),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .kill_i(kill),
      .a_i(a_addr),
      .b_i(b_addr),
      .d_i(d_val),
      .cn_i(cn),
      .byte_i(byte_eff),
      .c_i(psw_q[0]),
      .qb_i(qb_q),
      .shc_i(shc_q),
      .y_o(y_bus),
      .cy_w_o(cy_w),
      .cy_b_o(cy_b),
      .ovr_w_o(ovr_w),
      .ovr_b_o(ovr_b),
      .shout_o(shout),
      .regs_o(slice_regs)
  );

  always_ff @(negedge cpu_clk or negedge rst_n_i) begin
    if (!rst_n_i) begin
      y_q <= 16'd0;
      cy_w_q <= 1'b0; cy_b_q <= 1'b0; ovr_w_q <= 1'b0; ovr_b_q <= 1'b0; shout_q <= 1'b0;
    end else begin
      y_q <= y_bus;
      cy_w_q <= cy_w; cy_b_q <= cy_b; ovr_w_q <= ovr_w; ovr_b_q <= ovr_b; shout_q <= shout;
    end
  end

  always_ff @(posedge cpu_clk or negedge rst_n_i) begin
    if (!rst_n_i) y_p <= 16'd0;
    else y_p <= y_q;
  end

  // ------------------------------------------------------------ bus
  logic        rd_acc, wr_acc, word_acc, mem_sel, io_page, io_hit, psw_sel, sr_sel;
  logic        odd_abort, nxm_abort, red_abort;
  logic [15:0] mem_rdata, dev_rdata, io_rdata, rd16;
  logic        dev_hit, ke_hit, dc_hit, dk_hit, tc_hit;
  logic [15:0] ke_rdata, dc_rdata, dk_rdata, tc_rdata;
  logic [14:0] dma_addr, dk_dma_addr, tc_dma_addr;
  logic [15:0] dma_wdata, dma_rdata, dk_dma_wdata, tc_dma_wdata;
  logic        dma_we, dk_dma_we, tc_dma_we;
  // One NPR memory port: the disks or the TC11, whichever holds the
  // processor (the TC11 waits while a disk transfers, and a disk waits
  // while the TC11 works).
  assign dma_addr = tc_hold ? tc_dma_addr : dk_dma_addr;
  assign dma_we = tc_hold ? tc_dma_we : dk_dma_we;
  assign dma_wdata = tc_hold ? tc_dma_wdata : dk_dma_wdata;
  // Bus strobes to devices, held off while the processor is held.
  wire bus_rd = rd_acc && io_page && !kill && !hold;
  wire bus_we = wr_acc && io_page && !kill && !hold;
  wire bus_byte = wr_acc ? ((uc.mem == MEM_WRX) && byte_eff) : (uc.d == D_MEMX && byte_eff);
  wire bus_count = uc.cnt && !kill && !hold;

  assign rd_acc = (uc.d == D_MEM) || (uc.d == D_MEMX);
  assign wr_acc = (uc.mem != MEM_NONE);
  assign word_acc = (rd_acc && (uc.d == D_MEM || !byte_eff)) ||
                    (wr_acc && (uc.mem == MEM_WRW || !byte_eff));
  // Relocation (KT11-D, ASSUMPTION A20): the 16-bit virtual address in MAR
  // becomes an 18-bit physical address; 760000 and up is the I/O page, and
  // the devices decode its low 16 bits as before. Without management (or
  // the KT11-D) 160000-177777 is the I/O page, as on the 11/20.
  logic [17:0] pa;
  logic [15:0] pa16;
  logic        mme_raw, mme_abort, kt_hit;
  logic [15:0] kt_rdata;
  assign pa16 = pa[15:0];
  assign io_page = (pa[17:13] == 5'h1f);
  assign mem_sel = !io_page && (pa < mem_bytes_i);
  // The 11/20 PSW answers at 177776 only: a byte reference to 177777 times
  // out (ASSUMPTION A3, from MAINDEC-CQKC's processor-type check).
  // ASSUMPTION A3: the 11/20 answers the PSW only at 177776; the 11/40
  // answers a byte reference to 177777 as well (its high byte).
  assign psw_sel = io_page && (mmu_i ? (pa16[15:1] == 15'(16'o177776 >> 1))
                                     : (pa16 == 16'o177776));
  assign sr_sel = io_page && (pa16[15:1] == 15'(16'o177570 >> 1));
  // KJ11-A stack limit register at 177774 (11/40 build with the option):
  // the high byte holds the limit, the low byte reads 0.
  wire   slr_sel = mmu_i && kj11_i && io_page && (pa16[15:1] == 15'(16'o177774 >> 1));
  // ASSUMPTION A10: any other I/O-page address times out.
  assign io_hit = psw_sel || sr_sel || slr_sel || dev_hit || ke_hit || dc_hit || dk_hit || tc_hit || kt_hit;
  // Order of the checks (SIMH ReadW/WriteW): odd address, relocation,
  // then the physical reference.
  assign odd_abort = (rd_acc || wr_acc) && word_acc && mar_q[0];
  assign mme_abort = !odd_abort && mme_raw;
  // ASSUMPTION A23: with the KJ11-A, a kernel stack write (the A22 class
  // or a JSR/MFPI push) below the limit + 340 is a red-zone abort: the
  // write does not happen and the processor traps through 4 with SP = 4.
  wire   stk_wr = wr_acc && cm == 2'b00 &&
                  (stk_q || (uc.mem == MEM_WRX && ir_q[2:0] == 3'd6 &&
                   (ir_q[5:3] == 3'd1 || ir_q[5:3] == 3'd2 || ir_q[5:3] == 3'd4 || ir_q[5:3] == 3'd6)));
  assign red_abort = mmu_i && kj11_i && stk_wr && !odd_abort && !mme_abort &&
                     (mar_q[15:8] < slr_q || (mar_q[15:8] == slr_q && mar_q[7:0] < 8'o340));
  assign nxm_abort = (rd_acc || wr_acc) && !odd_abort && !mme_abort && !red_abort &&
                     (io_page ? !io_hit : !mem_sel);
  assign kill = rst_n_i && (odd_abort || mme_abort || red_abort || nxm_abort);


  always_comb begin
    io_rdata = dev_rdata;
    if (ke_hit) io_rdata = ke_rdata;
    if (dc_hit) io_rdata = dc_rdata;
    if (dk_hit) io_rdata = dk_rdata;
    if (tc_hit) io_rdata = tc_rdata;
    if (kt_hit) io_rdata = kt_rdata;
    if (psw_sel) io_rdata = psw_q;
    if (sr_sel) io_rdata = sw_i;
    if (slr_sel) io_rdata = {slr_q, 8'd0};
  end
  assign rd16 = mem_sel ? mem_rdata : io_rdata;

  logic [1:0] mem_be;
  always_comb begin
    mem_be = 2'b00;
    if (wr_acc && mem_sel && !kill && !hold) begin
      if (uc.mem == MEM_WRW || !byte_eff) mem_be = 2'b11;
      else mem_be = mar_q[0] ? 2'b10 : 2'b01;
    end
  end
  wire wr_byte = (uc.mem == MEM_WRX) && byte_eff;

  pdp11_memory memory (
      .clk_i(clk_i),
      .cpu_addr_i(pa[17:1] < 17'(18'o760000 >> 1) ? pa[17:1] : 17'd0),
      .cpu_wdata_i(wr_byte ? {y_q[7:0], y_q[7:0]} : y_q),
      .cpu_be_i(mem_be),
      .cpu_rdata_o(mem_rdata),
      .dma_addr_i({2'b00, dma_addr}),
      .dma_wdata_i(dma_wdata),
      .dma_we_i(dma_we),
      .dma_rdata_o(dma_rdata),
      .host_addr_i(host_addr_i),
      .host_wdata_i(host_wdata_i),
      .host_we_i(host_we_i),
      .host_rdata_o(host_rdata_o)
  );

  // ------------------------------------------------------------ devices
  logic [2:0] irq_level, io_level;
  logic [7:0] slr_q;                  // KJ11-A limit, bits 15:8 of 177774
  logic       red_q;                  // red-zone abort being serviced
  logic       stk_q;                  // the next write is a JSR/MFPI push
  logic       qb_q;                   // EIS: carry kept from a compare step
  logic       vacc_q;                 // EIS: a left shift changed the sign
  logic       cy_q;                   // FIS: carry kept from a low word
  logic       stky_q;                 // FIS: a 1 was shifted out of the aligned fraction
  logic [7:0] irq_vec, io_vec;
  logic       int_ok, int_ack, bus_reset;
  logic       rk_req, rf_req, dci_req, dco_req, tc_req;
  logic [7:0] dci_vec, dco_vec;
  logic [2:0] irq_src;          // 0 io, 1 rk, 2 rf, 3 dci, 4 dco, 5 tc

  // Request priority (SIMH's order): the clock, then the TC11 at BR6; RK
  // then RF at BR5;
  // the console and paper tape, then the DC11 receivers and transmitters,
  // at BR4.
  always_comb begin
    irq_level = io_level; irq_vec = io_vec; irq_src = 3'd0;
    if (io_level != 3'd6) begin
      if (tc_req) begin irq_level = 3'd6; irq_vec = 8'o214; irq_src = 3'd5; end
      else if (rk_req) begin irq_level = 3'd5; irq_vec = 8'o220; irq_src = 3'd1; end
      else if (rf_req) begin irq_level = 3'd5; irq_vec = 8'o204; irq_src = 3'd2; end
      else if (io_level == 3'd0) begin
        if (dci_req) begin irq_level = 3'd4; irq_vec = dci_vec; irq_src = 3'd3; end
        else if (dco_req) begin irq_level = 3'd4; irq_vec = dco_vec; irq_src = 3'd4; end
      end
    end
  end

  assign int_ok = (irq_level > psw_q[7:5]);
  assign int_ack = (uc.misc == MISC_TRAPACK) && (trq_q == 12'd0) && !kill && !hold;
  assign bus_reset = ((uc.misc == MISC_RESET) || (uc.misc == MISC_STARTED)) && !kill && !hold;

  pdp11_io io (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .bus_reset_i(bus_reset),
      .addr_i(pa16),
      .rd_i(bus_rd),
      .we_i(bus_we),
      .byte_i(bus_byte),
      .wdata_i(y_q),
      .rdata_o(dev_rdata),
      .hit_o(dev_hit),
      .irq_level_o(io_level),
      .irq_vec_o(io_vec),
      .int_ack_i(int_ack && irq_src == 3'd0),
      .count_i(bus_count),
      .tick_i(tick_i),
      .tty_fast_i(tty_fast_i),
      .kbd_valid_i(kbd_valid_i),
      .kbd_data_i(kbd_data_i),
      .kbd_pop_o(kbd_pop_o),
      .tty_data_o(tty_data_o),
      .tty_stb_o(tty_stb_o),
      .ptr_attached_i(ptr_attached_i),
      .ptr_valid_i(ptr_valid_i),
      .ptr_data_i(ptr_data_i),
      .ptr_pop_o(ptr_pop_o),
      .ptp_attached_i(ptp_attached_i),
      .ptp_data_o(ptp_data_o),
      .ptp_stb_o(ptp_stb_o),
      .lpt_attached_i(lpt_attached_i),
      .lpt_data_o(lpt_data_o),
      .lpt_stb_o(lpt_stb_o)
  );

  pdp11_ke11 ke11 (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .bus_reset_i(bus_reset),
      .addr_i(pa16),
      .we_i(bus_we),
      .byte_i(bus_byte),
      .wdata_i(y_q),
      .rdata_o(ke_rdata),
      .hit_o(ke_hit),
      .hold_o(ke_hold)
  );

  pdp11_dc11 dc11 (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .bus_reset_i(bus_reset),
      .addr_i(pa16),
      .rd_i(bus_rd),
      .we_i(bus_we),
      .byte_i(bus_byte),
      .wdata_i(y_q),
      .rdata_o(dc_rdata),
      .hit_o(dc_hit),
      .count_i(bus_count),
      .dci_req_o(dci_req),
      .dco_req_o(dco_req),
      .dci_vec_o(dci_vec),
      .dco_vec_o(dco_vec),
      .dci_ack_i(int_ack && irq_src == 3'd3),
      .dco_ack_i(int_ack && irq_src == 3'd4),
      .conn_i(dcl_conn_i),
      .rx_stb_i(dcl_rx_stb_i),
      .rx_line_i(dcl_rx_line_i),
      .rx_data_i(dcl_rx_data_i),
      .tx_stb_o(dcl_tx_stb_o),
      .tx_data_o(dcl_tx_data_o),
      .hup_stb_o(dcl_hup_stb_o),
      .hup_line_o(dcl_hup_line_o)
  );

  pdp11_disk disk (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .bus_reset_i(bus_reset),
      .addr_i(pa16),
      .we_i(bus_we),
      .byte_i(bus_byte),
      .wdata_i(y_q),
      .rdata_o(dk_rdata),
      .hit_o(dk_hit),
      .count_i(bus_count),
      .mem_bytes_i(mem_bytes_i),
      .rk_req_o(rk_req),
      .rf_req_o(rf_req),
      .rk_ack_i(int_ack && irq_src == 3'd1),
      .rf_ack_i(int_ack && irq_src == 3'd2),
      .defer_i(tc_hold),
      .hold_o(dk_hold),
      .dma_addr_o(dk_dma_addr),
      .dma_we_o(dk_dma_we),
      .dma_wdata_o(dk_dma_wdata),
      .dma_rdata_i(dma_rdata),
      .rf_attached_i(rf_attached_i),
      .rk_attached_i(rk_attached_i),
      .dsk_unit_o(dsk_unit_o),
      .dsk_addr_o(dsk_addr_o),
      .dsk_rd_o(dsk_rd_o),
      .dsk_we_o(dsk_we_o),
      .dsk_wdata_o(dsk_wdata_o),
      .dsk_rdata_i(dsk_rdata_i)
  );

  pdp11_tc11 tc11 (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .bus_reset_i(bus_reset),
      .addr_i(pa16),
      .rd_i(bus_rd),
      .we_i(bus_we),
      .byte_i(bus_byte),
      .wdata_i(y_q),
      .rdata_o(tc_rdata),
      .hit_o(tc_hit),
      .count_i(bus_count),
      .svc_i(uc.cc == CC_SERVICE),
      .req_o(tc_req),
      .ack_i(int_ack && irq_src == 3'd5),
      .defer_i(dk_hold),
      .hold_o(tc_hold),
      .mem_bytes_i(mem_bytes_i),
      .dma_addr_o(tc_dma_addr),
      .dma_we_o(tc_dma_we),
      .dma_wdata_o(tc_dma_wdata),
      .dma_rdata_i(dma_rdata),
      .att_i(dt_att_i),
      .tap_unit_o(tap_unit_o),
      .tap_addr_o(tap_addr_o),
      .tap_rd_o(tap_rd_o),
      .tap_we_o(tap_we_o),
      .tap_wdata_o(tap_wdata_o),
      .tap_rdata_i(tap_rdata_i)
  );

  // ------------------------------------------------------------ KT11-D
  pdp11_kt11 kt11 (
      .clk_i(cpu_clk),
      .rst_n_i(rst_n_i),
      .mmu_i(mmu_i),
      .va_i(mar_q),
      .mode_i(ref_mode),
      .acc_i(rd_acc || wr_acc),
      .wr_i(wr_acc),
      .pa_o(pa),
      .abort_o(mme_raw),
      .abort_commit_i(mme_abort && rst_n_i),
      .w_commit_i(wr_acc && !odd_abort && !mme_abort),
      .fetch_i(uc.trace),
      .reset_i(bus_reset),
      .io_addr_i(pa16),
      .io_page_i(io_page),
      .hit_o(kt_hit),
      .rdata_o(kt_rdata),
      .we_i(wr_acc && io_page && !kill),
      .byte_i(bus_byte),
      .wdata_i(wr_byte ? {y_q[7:0], y_q[7:0]} : y_q)
  );

  // ------------------------------------------------------------ traps
  logic [3:0]  trap_sel;      // index of the highest trap request
  logic [7:0]  trap_vec;
  logic [11:0] trap_clr;
  // Taking a trap clears it and the requests it supersedes (SIMH
  // trap_clear): an abort clears the lower aborts, the yellow-zone and
  // trace traps; an instruction trap clears itself and the trace trap.
  always_comb begin
    trap_sel = 4'd15;
    for (int i = 11; i >= 0; i--) if (trq_q[i]) trap_sel = 4'(i);
    unique case (trap_sel)
      4'(TR_ODD):  begin trap_vec = 8'o004; trap_clr = 12'b0110_0000_0111; end
      4'(TR_NXM):  begin trap_vec = 8'o004; trap_clr = 12'b0110_0000_0110; end
      4'(TR_MME):  begin trap_vec = 8'o250; trap_clr = 12'b0110_0000_0100; end
      4'(TR_PRV):  begin trap_vec = 8'o004; trap_clr = 12'b0010_0000_1000; end
      4'(TR_ILL):  begin trap_vec = 8'o010; trap_clr = 12'b0010_0001_0000; end
      4'(TR_BPT):  begin trap_vec = 8'o014; trap_clr = 12'b0010_0010_0000; end
      4'(TR_IOT):  begin trap_vec = 8'o020; trap_clr = 12'b0010_0100_0000; end
      4'(TR_EMT):  begin trap_vec = 8'o030; trap_clr = 12'b0010_1000_0000; end
      4'(TR_TRAP): begin trap_vec = 8'o034; trap_clr = 12'b0011_0000_0000; end
      4'(TR_TRC):  begin trap_vec = 8'o014; trap_clr = 12'b0010_0000_0000; end
      4'(TR_YEL):  begin trap_vec = 8'o004; trap_clr = 12'b0100_0000_0000; end
      4'(TR_FPE):  begin trap_vec = 8'o244; trap_clr = 12'b1000_0000_0000; end
      default:     begin trap_vec = 8'o000; trap_clr = 12'd0; end
    endcase
  end

  // ------------------------------------------------------------ D bus
  logic [3:0] step_reg;
  assign step_reg = (uc.asel == RS_IRS) ? {1'b0, ir_q[8:6]} : {1'b0, ir_q[2:0]};

  always_comb begin
    unique case (uc.d)
      D_ZERO:  d_val = 16'd0;
      D_IMM:   d_val = uc.imm;
      D_MEM:   d_val = rd16;
      D_MEMX:  d_val = byte_eff ? {8'd0, mar_q[0] ? rd16[15:8] : rd16[7:0]} : rd16;
      D_PSW:   d_val = psw_q;
      D_STEP:  d_val = (byte_eff && step_reg < 4'd6) ? 16'd1 : 16'd2;
      D_VEC:   d_val = {8'd0, vec_q};
      D_IRBR:  d_val = {{7{ir_q[7]}}, ir_q[7:0], 1'b0};
      D_YSXB:  d_val = {{8{y_p[7]}}, y_p[7:0]};
      D_YSWAB: d_val = {y_p[7:0], y_p[15:8]};
      D_MAR:   d_val = mar_q;
      D_START: d_val = start_addr_q;
      D_YLO:   d_val = {8'd0, y_p[7:0]};
      D_IRX:   d_val = {9'd0, ir_q[5:0], 1'b0};      // MARK and SOB offsets
      D_NSXT:  d_val = {16{psw_q[3]}};               // SXT: N copied
      D_YSXW:  d_val = {16{y_p[15]}};                // MUL: sign of the low word
      default: d_val = 16'd0;
    endcase
  end

  // ------------------------------------------------------------ conditions
  logic n_f, z_f, v_f, c_f, br_c;
  assign n_f = psw_q[3];
  assign z_f = psw_q[2];
  assign v_f = psw_q[1];
  assign c_f = psw_q[0];
  always_comb begin
    // Branches: bits 15 and 10-8 pick the test, bit 8 of a pair inverts it.
    unique case ({ir_q[15], ir_q[10:9]})
      3'b000: br_c = 1'b1;                       // BR (and the 0004xx-0007xx group)
      3'b001: br_c = !z_f;                       // BNE / BEQ
      3'b010: br_c = !(n_f ^ v_f);               // BGE / BLT
      3'b011: br_c = !(z_f | (n_f ^ v_f));       // BGT / BLE
      3'b100: br_c = !n_f;                       // BPL / BMI
      3'b101: br_c = !(c_f | z_f);               // BHI / BLOS
      3'b110: br_c = !v_f;                       // BVC / BVS
      default: br_c = !c_f;                      // BCC / BCS
    endcase
    // BR is 0004xx-0007xx: bit 8 is part of the opcode there.
    if (!({ir_q[15], ir_q[10:9]} == 3'b000)) br_c = br_c ^ ir_q[8];
  end

  always_comb begin
    unique case (uc.cc)
      CC_FALSE:    cond = 1'b0;
      CC_TRUE:     cond = 1'b1;
      CC_SERVICE:  cond = (trq_q != 12'd0) || int_ok || halt_i;
      CC_TRAPPEND: cond = (trq_q != 12'd0) || int_ok;
      CC_SRCREG:   cond = (ir_q[11:9] == 3'd0);
      CC_DSTREG:   cond = (ir_q[5:3] == 3'd0);
      CC_SDSD:     cond = (ir_q[11:9] == 3'd0) && (ir_q[5:3] != 3'd0);
      CC_BRANCH:   cond = br_c;
      // JMP (R)+ and JSR R,(R)+ use the incremented register on the 11/20
      // only (SIMH CPUT_05|CPUT_20).
      CC_DMODE2:   cond = (ir_q[5:3] == 3'd2) && !mmu_i;
      CC_DREG6:    cond = (ir_q[2:0] == 3'd6);
      CC_DREG7:    cond = (ir_q[2:0] == 3'd7);
      CC_RUN:      cond = !halted_q;
      CC_START:    cond = start_req_q;
      CC_INIT:     cond = init_done_q;
      CC_BYTE:     cond = ir_byte;
      CC_Y_ZERO:   cond = (y_q == 16'd0);
      CC_HALTREQ:  cond = halt_i;
      CC_KERNEL:   cond = (cm == 2'b00);
      CC_MMU:      cond = mmu_i;
      CC_RED:      cond = red_q;
      CC_CARRY:    cond = cy_w_q;
      CC_YNEG:     cond = y_q[15];
      CC_EIS:      cond = mmu_i && eis_i;
      // ASSUMPTION A25: the KE11-F's FADD/FSUB/FMUL/FDIV (07500R-07503R);
      // 07504R-07507R are reserved, as SIMH.
      CC_FIS:      cond = mmu_i && fis_i && !ir_q[5];
      CC_IR4:      cond = ir_q[4];
      CC_IR3:      cond = ir_q[3];
      default:     cond = 1'b0;
    endcase
  end

  // ------------------------------------------------------------ sequencer
  pdp11_microseq seq (
      .clk_i(cpu_clk),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .cond_i(cond),
      .abort_i(kill),
      .ir_i(ir_map),
      .cnt_i(y_q[5:0]),
      .uc_o(uc_rom),
      .addr_o(micro_addr)
  );

  // Control-word pipeline register. Reset loads all zeros, which decodes as
  // JZ (jump to word 0, clear the stack) with no side effects.
  always_ff @(posedge cpu_clk or negedge rst_n_i) begin
    if (!rst_n_i) uc <= '0;
    else uc <= uc_rom;
  end

  // ------------------------------------------------------------ condition codes
  logic       cy_e, ovr_e, n_e, z_e;
  logic [3:0] cc_new;
  assign cy_e = byte_eff ? cy_b_q : cy_w_q;
  assign ovr_e = byte_eff ? ovr_b_q : ovr_w_q;
  assign n_e = byte_eff ? y_q[7] : y_q[15];
  assign z_e = byte_eff ? (y_q[7:0] == 8'd0) : (y_q == 16'd0);
  always_comb begin
    unique case (uc.ccop)
      CCOP_NZ0:   cc_new = {n_e, z_e, 1'b0, c_f};
      CCOP_NZ00:  cc_new = {n_e, z_e, 1'b0, 1'b0};
      CCOP_NZ01:  cc_new = {n_e, z_e, 1'b0, 1'b1};
      CCOP_ADD:   cc_new = {n_e, z_e, ovr_e, cy_e};
      CCOP_SUB:   cc_new = {n_e, z_e, ovr_e, !cy_e};
      CCOP_NZV:   cc_new = {n_e, z_e, ovr_e, c_f};
      CCOP_SHIFT: cc_new = {n_e, z_e, n_e ^ shc_q, shc_q};
      // SWAB: N and Z from the new low byte, C cleared, V unchanged on the
      // 11/20 (SIMH; MAINDEC-CQKC "11/20 SWAB does not change V"), cleared
      // on the 11/40.
      CCOP_SWAB:  cc_new = {y_q[7], y_q[7:0] == 8'd0, v_f && !mmu_i, 1'b0};
      // SXT: N kept, Z = !N, V cleared, C kept.
      CCOP_SXT:   cc_new = {n_f, !n_f, 1'b0, c_f};
      CCOP_SCC:   cc_new = ir_q[4] ? (psw_q[3:0] | ir_q[3:0]) : (psw_q[3:0] & ~ir_q[3:0]);
      // EIS. ZAND: N from this word, Z of this word and the pending Z.
      // MULC: C when the high word is not the low word's sign. ASH/ASHC:
      // V from the left-shift sign changes, C the last bit out (ASHC: Z
      // over both words). NV1: an overflowed divide. IMM: constant codes.
      CCOP_ZAND:  cc_new = {n_e, z_e && ccp_q[2], ccp_q[1], ccp_q[0]};
      CCOP_MULC:  cc_new = {ccp_q[3], ccp_q[2], 1'b0, !z_e};
      CCOP_ASH:   cc_new = {n_e, z_e, vacc_q, shc_q};
      CCOP_ASHC:  cc_new = {n_e, z_e && ccp_q[2], vacc_q, shc_q};
      CCOP_NV1:   cc_new = {n_e, 1'b0, 1'b1, 1'b0};
      CCOP_IMM:   cc_new = uc.imm[3:0];
      default:    cc_new = ccp_q;
    endcase
  end

  // ------------------------------------------------------------ glue registers
  wire        psw_bus_we = wr_acc && psw_sel && !kill;
  // Yellow zone: below the limit + 400 (ASSUMPTION A23: KJ11-A limit
  // register; without it the limit is 0).
  wire        y_low = (y_q[15:8] <= slr_q);

  always_ff @(posedge cpu_clk or negedge rst_n_i) begin
    if (!rst_n_i) begin
      ir_q <= 16'd0; mar_q <= 16'd0; start_addr_q <= 16'd0; dr_q <= 16'd0;
      psw_q <= 16'd0; ccp_q <= 4'd0; shc_q <= 1'b0; trq_q <= 12'd0; vec_q <= 8'd0;
      yel_svc_q <= 1'b0; slr_q <= 8'd0; red_q <= 1'b0; stk_q <= 1'b0; qb_q <= 1'b0; vacc_q <= 1'b0; cy_q <= 1'b0; stky_q <= 1'b0; halted_q <= 1'b1; start_req_q <= 1'b0; init_done_q <= 1'b0;
    end else begin
      // ASSUMPTION A7: the microcode honours START only from the halted idle
      // loop; CONTINUE with HALT down runs one instruction (FETCHC).
      if (start_i) begin
        start_req_q <= 1'b1;
        start_addr_q <= start_addr_i;
      end
      if (cont_i) halted_q <= 1'b0;

      // ASSUMPTION A2: an aborted write never reaches its ccw word, so the
      // condition codes keep their old values (MAINDEC-CQKC; SIMH differs).
      if (kill) begin
        trq_q[odd_abort ? TR_ODD : mme_abort ? TR_MME : TR_NXM] <= 1'b1;
        if (red_abort) red_q <= 1'b1;
        stk_q <= 1'b0;
      end else begin
        if (uc.ma) mar_q <= y_q;
        if (uc.ir_load) ir_q <= d_val;
        if (uc.shcap) shc_q <= shout_q;
        if (uc.ccop != CCOP_NONE && uc.ccop != CCOP_PSW && uc.ccop != CCOP_TRAPPSW &&
            uc.ccop != CCOP_RTI) ccp_q <= cc_new;

        // PSW: bus writes take priority over the instruction's own codes.
        // A byte write reaches its byte (177777 times out on the 11/20, A3);
        // the 11/40 keeps T on an explicit write (SIMH HAS_EXPT), the 11/20
        // does not.
        if (psw_bus_we) begin
          logic [15:0] v;
          v = !bus_byte ? (y_q & psw_mask)
            // the high byte alone (11/40): the instruction's codes still
            // land in the low byte
            : pa16[0] ? ({y_q[7:0], psw_q[7:4], uc.ccw ? cc_new : psw_q[3:0]} & psw_mask)
            : {psw_q[15:8], y_q[7:0]};
          if (mmu_i) v[4] = psw_q[4];
          psw_q <= v;
        end
        else if (uc.ccop == CCOP_PSW) psw_q <= y_q & psw_mask;
        // Trap entry: the vector's PSW with the old current mode as the
        // previous mode.
        else if (uc.ccop == CCOP_TRAPPSW)
          psw_q <= mmu_i ? {y_q[15:14], cm, 4'd0, y_q[7:0]} : {8'd0, y_q[7:0]};
        // RTI outside kernel mode can only add mode bits, not lower them
        // or change the priority (SIMH put_PSW with prot).
        else if (uc.ccop == CCOP_RTI) begin
          if (mmu_i && cm != 2'b00)
            psw_q <= {cm | y_q[15:14], pm | y_q[13:12], 4'd0, psw_q[7:5], y_q[4:0]};
          else psw_q <= y_q & psw_mask;
        end
        else if (uc.ccw) psw_q[3:0] <= cc_new;

        if (wr_acc && sr_sel) dr_q <= y_q;
        // KJ11-A: a word write or a write to the high byte (177775) sets
        // the limit; RESET and power-up clear it (SIMH STKLIM).
        if (wr_acc && slr_sel && (!bus_byte || pa16[0])) slr_q <= bus_byte ? y_q[7:0] : y_q[15:8];
        if (wr_acc) stk_q <= 1'b0;
        if (bus_reset) slr_q <= 8'd0;

        // ASSUMPTION A22: the 11/40's stack limit checks the destination
        // write of an instruction whose destination is R6 in mode 1, 2, 4
        // or 6 (not reads, not deferred modes, not a source autodecrement),
        // as MAINDEC-CQKC's 11/40 overflow test requires; pushes (JSR, MFPI,
        // traps) are checked as on the 11/20. SIMH applies the 11/20 rule.
        if (mmu_i && wr_acc && uc.mem == MEM_WRX && cm == 2'b00 && ir_q[2:0] == 3'd6 &&
            (ir_q[5:3] == 3'd1 || ir_q[5:3] == 3'd2 || ir_q[5:3] == 3'd4 || ir_q[5:3] == 3'd6) &&
            mar_q[15:8] <= slr_q)
          trq_q[TR_YEL] <= 1'b1;

        unique case (uc.misc)
          MISC_TBIT:    if (psw_q[4]) trq_q[TR_TRC] <= 1'b1;
          MISC_TRAPIR: begin
            if (ir_q == 16'o000003) trq_q[TR_BPT] <= 1'b1;
            else if (ir_q == 16'o000004) trq_q[TR_IOT] <= 1'b1;
            else if (ir_q[8]) trq_q[TR_TRAP] <= 1'b1;
            else trq_q[TR_EMT] <= 1'b1;
          end
          MISC_ILL:     trq_q[TR_ILL] <= 1'b1;
          MISC_PRV:     trq_q[TR_PRV] <= 1'b1;
          MISC_TRAPACK: begin
            if (trq_q != 12'd0) begin
              vec_q <= trap_vec;
              trq_q <= trq_q & ~trap_clr;
              yel_svc_q <= (trap_sel == 4'(TR_YEL)) || red_q;
            end else begin
              vec_q <= irq_vec;
              yel_svc_q <= 1'b0;
            end
          end
          // Yellow-zone checks apply to the kernel stack only (SIMH). On the
          // 11/20, any SP autodecrement (modes 4 and 5, source or
          // destination) is checked; the 11/40 checks at the write instead
          // (below, A22).
          MISC_YELS:    if (!mmu_i && ir_q[8:6] == 3'd6 && y_low && cm == 2'b00) trq_q[TR_YEL] <= 1'b1;
          MISC_YELD:    if (!mmu_i && ir_q[2:0] == 3'd6 && y_low && cm == 2'b00) trq_q[TR_YEL] <= 1'b1;
          MISC_YEL:     begin
                          if (y_low && cm == 2'b00) trq_q[TR_YEL] <= 1'b1;
                          stk_q <= 1'b1;
                        end
          MISC_YELTRAP: begin
                          if (y_low && !yel_svc_q && cm == 2'b00) trq_q[TR_YEL] <= 1'b1;
                          red_q <= 1'b0;
                        end
          // EIS step state.
          MISC_SETQB:   qb_q <= cy_w_q;
          MISC_VACC:    vacc_q <= vacc_q | (y_q[15] ^ y_q[14]);
          MISC_VCLR:    begin vacc_q <= 1'b0; shc_q <= 1'b0; stky_q <= 1'b0; end
          // FIS step state and the floating-point trap (244, the lowest
          // priority; ASSUMPTION A25: overflow, underflow, divide by zero).
          MISC_SETCY:   cy_q <= cy_w_q;
          MISC_STKY:    stky_q <= stky_q | shout_q;
          MISC_FPE:     trq_q[TR_FPE] <= 1'b1;
          // RTI setting T traps at once on the 11/40 (SIMH HAS_RTT).
          MISC_RTIT:    if (mmu_i && y_q[4]) trq_q[TR_TRC] <= 1'b1;
          MISC_HALT:    halted_q <= 1'b1;
          MISC_STARTED: begin
            start_req_q <= 1'b0;
            halted_q <= 1'b0;
            trq_q <= 12'd0;
          end
          MISC_INITDONE: init_done_q <= 1'b1;
          MISC_CLRHALT: halted_q <= 1'b0;
          default: ;
        endcase
      end
    end
  end

  // ------------------------------------------------------------ outputs
  assign ir_o = ir_q;
  assign mar_o = mar_q;
  assign psw_o = psw_q;
  assign dr_o = dr_q;
  assign halted_o = halted_q;
  assign microaddr_o = micro_addr;
  assign y_o = y_q;
  assign regs_o = slice_regs[127:0];

  assign trace_o = uc.trace && !kill && !hold;
  assign trace_pc_o = y_q;
  assign trace_sp_o = (mmu_i && mode_user) ? slice_regs[14*16 +: 16] : slice_regs[6*16 +: 16];
  assign trace_psw_o = psw_q;
  assign trace_ir_o = d_val;

endmodule

`endif
