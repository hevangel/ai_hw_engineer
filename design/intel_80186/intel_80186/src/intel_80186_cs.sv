`timescale 1ns / 1ps
// Intel 80186/80188 Chip-Select & Wait-State/Ready Generation Unit.
// PCB offsets A0h (UMCS), A2h (LMCS), A4h (PACS), A6h (MMCS), A8h (MPCS).
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_cs (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    // PCB register interface
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    output logic [15:0] umcs_o,
    output logic [15:0] lmcs_o,
    output logic [15:0] pacs_o,
    output logic [15:0] mmcs_o,
    output logic [15:0] mpcs_o,
    // Active bus cycle information (covers both CPU and DMA cycles; inactive on INTA & HOLD)
    input  logic        bus_active_i,
    input  logic        bus_latch_t1_i,
    input  logic        bus_ready_sample_i, // True on T2 and TW when BIU advances READY/wait counter
    input  logic [19:0] bus_addr_i,
    input  logic        bus_io_i,
    input  logic        bus_intack_i,
    input  logic        ext_ready_i,
    output logic        cs_ready_o,
    // Chip-select pins (active-low)
    output logic        ucs_n_o,
    output logic        lcs_n_o,
    output logic [3:0]  mcs_n_o,
    output logic [4:0]  pcs_n_o,
    output logic        pcs5_a1_o,
    output logic        pcs6_a2_o
);

  logic [15:0] umcs, lmcs, pacs, mmcs, mpcs;
  logic lmcs_en, pacs_wr, mmcs_wr, mpcs_wr;
  logic latched_a1, latched_a2;
  logic [1:0] wait_cnt;
  logic active_use_ext;

  logic mem_cycle, io_cycle;
  logic ucs_hit, lcs_hit;
  logic [3:0] mcs_hit;
  logic [6:0] pcs_hit;
  logic any_mcs_hit, any_pcs_hit, any_cs_hit;
  logic [2:0] selected_r;
  logic pcs5_n, pcs6_n;

  function automatic logic [15:0] merge_bytes(
      input logic [15:0] old_val,
      input logic [15:0] new_val,
      input logic [1:0]  be
  );
    merge_bytes = {be[1] ? new_val[15:8] : old_val[15:8], be[0] ? new_val[7:0] : old_val[7:0]};
  endfunction

  assign umcs_o = umcs;
  assign lmcs_o = lmcs;
  assign pacs_o = pacs;
  assign mmcs_o = mmcs;
  assign mpcs_o = mpcs;

  assign mem_cycle = bus_active_i && !bus_intack_i && !bus_io_i;
  assign io_cycle  = bus_active_i && !bus_intack_i &&  bus_io_i;

  always_comb begin
    ucs_hit = mem_cycle && (bus_addr_i[19:10] >= umcs[15:6]);
    lcs_hit = mem_cycle && lmcs_en && (bus_addr_i[19:10] <= {2'b00, lmcs[13:6]});

    mcs_hit = 4'b0000;
    if (mem_cycle && mmcs_wr && mpcs_wr) begin
      case (1'b1)
        mpcs[8]:  if (bus_addr_i[19:13] == mmcs[15:9]) mcs_hit[bus_addr_i[12:11]] = 1'b1; // 8KB (4x2K)
        mpcs[9]:  if (bus_addr_i[19:14] == mmcs[15:10]) mcs_hit[bus_addr_i[13:12]] = 1'b1; // 16KB (4x4K)
        mpcs[10]: if (bus_addr_i[19:15] == mmcs[15:11]) mcs_hit[bus_addr_i[14:13]] = 1'b1; // 32KB (4x8K)
        mpcs[11]: if (bus_addr_i[19:16] == mmcs[15:12]) mcs_hit[bus_addr_i[15:14]] = 1'b1; // 64KB (4x16K)
        mpcs[12]: if (bus_addr_i[19:17] == mmcs[15:13]) mcs_hit[bus_addr_i[16:15]] = 1'b1; // 128KB (4x32K)
        mpcs[13]: if (bus_addr_i[19:18] == mmcs[15:14]) mcs_hit[bus_addr_i[17:16]] = 1'b1; // 256KB (4x64K)
        mpcs[14]: if (bus_addr_i[19]    == mmcs[15])    mcs_hit[bus_addr_i[18:17]] = 1'b1; // 512KB (4x128K)
        default: ;
      endcase
    end

    pcs_hit = 7'b0000000;
    if (pacs_wr && mpcs_wr && !bus_intack_i && bus_active_i) begin
      if ((mpcs[6] && mem_cycle && (bus_addr_i[19:10] == pacs[15:6])) ||
          (!mpcs[6] && io_cycle && (bus_addr_i[15:10] == pacs[11:6]))) begin
        if (bus_addr_i[9:7] <= (mpcs[7] ? 3'd6 : 3'd4)) pcs_hit[bus_addr_i[9:7]] = 1'b1;
      end
    end

    any_mcs_hit = |mcs_hit;
    any_pcs_hit = |pcs_hit;
    any_cs_hit  = ucs_hit || lcs_hit || any_mcs_hit || any_pcs_hit;

    // ASSUMPTION A8: Non-overlapping ranges required; fixed precedence arbitrates overlaps.
    if (ucs_hit)              selected_r = umcs[2:0];
    else if (lcs_hit)         selected_r = lmcs[2:0];
    else if (any_mcs_hit)     selected_r = mmcs[2:0];
    else if (|pcs_hit[3:0])   selected_r = pacs[2:0];
    else if (|pcs_hit[6:4])   selected_r = mpcs[2:0];
    else                      selected_r = 3'b000;
  end

  assign ucs_n_o  = ~ucs_hit;
  assign lcs_n_o  = ~lcs_hit;
  assign mcs_n_o  = ~mcs_hit;
  assign pcs_n_o  = ~pcs_hit[4:0];
  assign pcs5_n   = ~pcs_hit[5];
  assign pcs6_n   = ~pcs_hit[6];
  assign pcs5_a1_o = (mpcs_wr && mpcs[7]) ? pcs5_n : latched_a1;
  assign pcs6_a2_o = (mpcs_wr && mpcs[7]) ? pcs6_n : latched_a2;

  // Ready contribution: completes once internal wait counter reaches 0 AND
  // either external READY is ignored (R2=1 with CS hit) or ext_ready_i is HIGH.
  assign cs_ready_o = (wait_cnt == 2'd0) && (!active_use_ext || ext_ready_i);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      umcs           <= RST_UMCS;
      lmcs           <= 16'h0000;
      pacs           <= 16'h0000;
      mmcs           <= 16'h0000;
      mpcs           <= 16'h0000;
      lmcs_en        <= 1'b0;
      pacs_wr        <= 1'b0;
      mmcs_wr        <= 1'b0;
      mpcs_wr        <= 1'b0;
      latched_a1     <= 1'b0;
      latched_a2     <= 1'b0;
      wait_cnt       <= 2'd0;
      active_use_ext <= 1'b1;
    end else if (clk_en) begin
      if (pcb_wr_i) begin
        case (pcb_word_addr_i)
          PCB_W_UMCS: umcs <= merge_bytes(umcs, pcb_wdata_i, pcb_be_i) | 16'hC038;
          PCB_W_LMCS: begin
            lmcs <= (merge_bytes(lmcs, pcb_wdata_i, pcb_be_i) & 16'h3FFF) | 16'h0038;
            lmcs_en <= 1'b1;
          end
          PCB_W_PACS: begin
            pacs <= merge_bytes(pacs, pcb_wdata_i, pcb_be_i) | 16'h0038;
            pacs_wr <= 1'b1;
          end
          PCB_W_MMCS: begin
            mmcs <= merge_bytes(mmcs, pcb_wdata_i, pcb_be_i) | 16'h01F8;
            mmcs_wr <= 1'b1;
          end
          PCB_W_MPCS: begin
            mpcs <= merge_bytes(mpcs, pcb_wdata_i, pcb_be_i) | 16'h8038;
            mpcs_wr <= 1'b1;
          end
          default: ;
        endcase
      end

      if (bus_latch_t1_i) begin
        latched_a1 <= bus_addr_i[1];
        latched_a2 <= bus_addr_i[2];
        wait_cnt <= any_cs_hit ? selected_r[1:0] : 2'd0;
        active_use_ext <= !any_cs_hit || !selected_r[2];
      end else if (bus_ready_sample_i && (wait_cnt != 2'd0)) begin
        wait_cnt <= wait_cnt - 2'd1;
      end
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic [4:0] unused_cs_addr;
  assign unused_cs_addr = {bus_addr_i[6:3], bus_addr_i[0]};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
