`timescale 1ns / 1ps
// Intel 80188 Native 8-bit Bus Interface Unit (BIU).
// - 4-byte prefetch queue (1-byte fetch when count <= 3)
// - Non-multiplexed A15:8 held T1..T4; AD7:0 multiplexes A7:0 in T1 and data T2..T4
// - S7 always HIGH when owned; S6=1 during DMA cycles; S5:3 = 3'b000
// - 16-bit CPU word transfers (including internal PCB words) split cleanly into
//   2 ascending byte bus cycles without inter-byte HOLD/DMA preemption
// - DMA executes byte-only transfers (BUS_16BIT=0 in intel_80186_dma)
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80188_biu (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        clkout_i,
    input  logic        rst_n,
    input  logic        qsmd_i,
    input  logic        ext_ready_i,
    input  logic [7:0]  ad_i,
    input  logic        hold_i,
    // EU channel
    input  logic        eu_req_i,
    input  logic        eu_write_i,
    input  logic        eu_fetch_i,
    input  logic        eu_first_i,
    input  logic        eu_io_i,
    input  logic        eu_intack_i,
    input  logic [19:0] eu_addr_i,
    input  logic [1:0]  eu_be_i,
    input  logic [15:0] eu_wdata_i,
    input  logic        flush_i,
    input  logic        suspend_i,
    input  logic        inhibit_i,
    input  logic        lock_i,
    input  logic        halted_i,
    input  logic [15:0] cs_i,
    input  logic [15:0] ip_i,
    output logic        eu_ready_o,
    output logic [15:0] eu_rdata_o,
    // DMA channel
    input  logic        dma_req_i,
    input  logic        dma_write_i,
    input  logic        dma_io_i,
    input  logic [19:0] dma_addr_i,
    input  logic [1:0]  dma_be_i,
    input  logic [15:0] dma_wdata_i,
    output logic        dma_ack_o,
    output logic [15:0] dma_rdata_o,
    // Internal PCB & Chip Select coupling
    input  logic        pcb_hit_i,
    input  logic [15:0] pcb_rdata_i,
    input  logic        cs_ready_i,
    output logic [19:0] dec_addr_o,
    output logic        dec_io_o,
    output logic        dec_is_dma_o,
    output logic        cs_bus_active_o,
    output logic        cs_latch_t1_o,
    output logic        cs_ready_sample_o,
    output logic        cs_bus_intack_o,
    output logic        pcb_rd_pulse_o,
    output logic        pcb_wr_o,
    output logic [6:0]  pcb_word_addr_o,
    output logic [15:0] pcb_wdata_o,
    output logic [1:0]  pcb_be_o,
    // Cascade interrupt select
    input  logic        slave_mode_i,
    input  logic        cascade_sel_i,
    // Native 80188 bus pins
    output logic [7:0]  ad_o,
    output logic        ad_oe_o,
    output logic [7:0]  a_high_o,
    output logic        a_high_oe_o,
    output logic [3:0]  a_s_o,
    output logic        a_s_oe_o,
    output logic        s7_o,
    output logic        s7_oe_o,
    output logic [2:0]  s_n_o,
    output logic        s_oe_o,
    output logic        ale_qs0_o,
    output logic        rd_n_o,
    output logic        rd_oe_o,
    output logic        wr_qs1_n_o,
    output logic        wr_oe_o,
    output logic        den_n_o,
    output logic        den_oe_o,
    output logic        dt_r_o,
    output logic        dt_r_oe_o,
    output logic        lock_n_o,
    output logic        lock_oe_o,
    output logic        hlda_o,
    output logic [1:0]  inta_n_o,
    output logic [1:0]  inta_oe_o,
    // Observability
    output logic [2:0]  phase_o,
    output logic [2:0]  queue_count_o
);

  typedef enum logic [2:0] { IDLE, T1, T2, T3, TW, T4 } phase_t;
  phase_t phase;

  logic [7:0]  queue[0:3];
  logic [1:0]  head, tail;
  logic [2:0]  count;
  logic [15:0] queue_cs, head_ip, fetch_ip;

  logic        cycle_discard;
  logic [19:0] cycle_addr;
  logic [1:0]  cycle_be;
  logic [15:0] cycle_wdata, response_data, pcb_latch_rdata;
  logic        cycle_write, cycle_io, cycle_intack, cycle_prefetch, cycle_is_dma, cycle_pcb;
  logic        cycle_word, cycle_second, cycle_lane_high;
  logic        sampled_ready, cycle_grant_allowed;
  logic        held, lock_delayed, halt_announced;
  logic [1:0]  release_delay;
  logic [1:0]  qs_q;

  logic        owned, data_phase, queue_pop, prefetch_finish;
  logic        word_split_pending, start_window, eu_data_ok, cycle_ready, halt_indicate;
  logic [2:0]  next_count;
  logic [15:0] next_fetch_ip;
  logic        next_start_io, next_start_is_dma;
  logic [19:0] next_start_addr;

  function automatic logic [1:0] adv4(input logic [1:0] ptr);
    adv4 = ptr + 2'd1;
  endfunction

  function automatic logic [19:0] physical(input logic [15:0] base, input logic [15:0] off);
    physical = {base, 4'b0000} + {4'b0000, off};
  endfunction

  assign owned              = rst_n && !held && (release_delay == 2'd0);
  assign data_phase         = (phase == T2) || (phase == T3) || (phase == TW);
  assign word_split_pending = (phase == T4) && cycle_word && !cycle_second;
  assign cycle_lane_high    = cycle_second || ((cycle_be == 2'b10) && !cycle_prefetch);

  assign queue_pop       = eu_req_i && eu_fetch_i && (count != 3'd0) && !flush_i &&
                           (eu_addr_i == (physical(queue_cs, head_ip) & 20'hFFFFE)) &&
                           (eu_be_i == (head_ip[0] ? 2'b10 : 2'b01));
  assign prefetch_finish = (phase == T4) && cycle_prefetch && !cycle_discard && !flush_i;
  assign next_count      = count + {2'b00, prefetch_finish} - {2'b00, queue_pop};
  assign next_fetch_ip   = fetch_ip + {15'd0, prefetch_finish};

  assign eu_data_ok   = (phase == IDLE) || cycle_prefetch || cycle_is_dma;
  assign start_window = (phase == IDLE || phase == T4) && owned && (!flush_i || word_split_pending) &&
                        (word_split_pending || !hold_i || lock_i || lock_delayed || inhibit_i);

  always_comb begin
    next_start_addr   = 20'd0;
    next_start_io     = 1'b0;
    next_start_is_dma = 1'b0;
    if (start_window) begin
      if (word_split_pending) begin
        next_start_addr   = cycle_addr + 20'd1;
        next_start_io     = cycle_io;
        next_start_is_dma = 1'b0;
      end else if (dma_req_i && !((phase == T4) && cycle_is_dma) && !lock_i && !lock_delayed && !inhibit_i && !(eu_req_i && eu_intack_i)) begin
        next_start_addr   = dma_addr_i;
        next_start_io     = dma_io_i;
        next_start_is_dma = 1'b1;
      end else if (eu_req_i && !eu_fetch_i && eu_data_ok) begin
        next_start_addr   = eu_addr_i | {19'd0, eu_be_i == 2'b10};
        next_start_io     = eu_io_i;
        next_start_is_dma = 1'b0;
      end else if ((next_count <= 3'd3) && !halted_i && !suspend_i && !inhibit_i && !lock_i) begin
        next_start_addr   = physical(queue_cs, next_fetch_ip);
        next_start_io     = 1'b0;
        next_start_is_dma = 1'b0;
      end
    end
  end

  assign dec_addr_o        = (phase == IDLE || phase == T4) ? next_start_addr   : cycle_addr;
  assign dec_io_o          = (phase == IDLE || phase == T4) ? next_start_io     : cycle_io;
  assign dec_is_dma_o      = (phase == IDLE || phase == T4) ? next_start_is_dma : cycle_is_dma;
  assign cs_bus_active_o   = (phase != IDLE) && owned;
  assign cs_latch_t1_o     = (phase == T1);
  assign cs_ready_sample_o = (phase == T2) || (phase == TW);
  assign cs_bus_intack_o   = cycle_intack;

  assign cycle_ready = cycle_pcb ? 1'b1 : (cycle_intack ? ext_ready_i : cs_ready_i);

  assign eu_ready_o = rst_n && (queue_pop ||
      ((phase == T4) && !cycle_prefetch && !cycle_is_dma && eu_req_i && !eu_fetch_i && (!cycle_word || cycle_second)));
  assign eu_rdata_o = eu_fetch_i ?
      ((eu_be_i == 2'b10) ? {queue[head], 8'h00} : {8'h00, queue[head]}) :
      (cycle_pcb ? pcb_latch_rdata : response_data);

  assign dma_ack_o   = rst_n && (phase == T4) && cycle_is_dma;
  assign dma_rdata_o = response_data;

  // Atomic PCB read/write strobes once whole EU request completes (single cycle or byte 1 of word)
  assign pcb_rd_pulse_o  = rst_n && clk_en && (phase == T4) && cycle_pcb && !cycle_write && !cycle_is_dma && (!cycle_word || cycle_second);
  assign pcb_wr_o        = rst_n && clk_en && (phase == T4) && cycle_pcb &&  cycle_write && !cycle_is_dma && (!cycle_word || cycle_second);
  assign pcb_word_addr_o = cycle_addr[7:1];
  assign pcb_wdata_o     = cycle_wdata;
  assign pcb_be_o        = cycle_be;

  assign halt_indicate = owned && (phase == IDLE) && halted_i && !halt_announced && !flush_i &&
                         !(eu_req_i && !eu_fetch_i) && !dma_req_i &&
                         (!hold_i || lock_i || lock_delayed || inhibit_i);

  // Pin outputs
  assign phase_o       = phase;
  assign queue_count_o = count;
  assign hlda_o        = held;
  assign ad_o          = (phase == T1) ? cycle_addr[7:0] :
                         (cycle_lane_high ? cycle_wdata[15:8] : cycle_wdata[7:0]);
  assign ad_oe_o       = owned && !cycle_intack &&
                         ((phase == T1) || ((data_phase || phase == T4) && cycle_write));
  assign a_high_o      = cycle_addr[15:8];  // Address-only A15:8 valid T1..T4
  assign a_high_oe_o   = owned;
  assign a_s_o         = (phase == T1) ? cycle_addr[19:16] : {cycle_is_dma, 3'b000};
  assign a_s_oe_o      = owned;
  assign s7_o          = 1'b1;              // Always HIGH during normal operation (272430-002 p.6)
  assign s7_oe_o       = owned;
  assign s_oe_o        = owned;

  assign rd_n_o        = !(owned && data_phase && !cycle_write && !cycle_intack);
  assign rd_oe_o       = owned && !qsmd_i;
  assign wr_qs1_n_o    = qsmd_i ? qs_q[1] : !(owned && data_phase && cycle_write);
  assign wr_oe_o       = owned || qsmd_i;
  assign ale_qs0_o     = qsmd_i ? qs_q[0] : (owned && (((phase == T1) && !clkout_i) || halt_indicate));
  assign den_n_o       = !(owned && (data_phase || phase == T4));
  assign den_oe_o      = owned;
  assign dt_r_o        = (phase != IDLE) ? (cycle_write && !cycle_intack) : 1'b0;
  assign dt_r_oe_o     = owned;
  assign lock_n_o      = !(lock_i || lock_delayed);
  assign lock_oe_o     = owned;

  assign inta_n_o[0]   = !(owned && data_phase && cycle_intack && !slave_mode_i && !cascade_sel_i);
  assign inta_n_o[1]   = !(owned && data_phase && cycle_intack && !slave_mode_i &&  cascade_sel_i);
  assign inta_oe_o[0]  = !slave_mode_i && !halt_indicate;
  assign inta_oe_o[1]  = !slave_mode_i && !halt_indicate;

  always_comb begin
    s_n_o = STAT_PASSIVE;
    if (owned && ((phase == T1) || (phase == T2) || (phase == T3 && !sampled_ready) ||
                  (phase == TW && !cycle_ready))) begin
      if (cycle_intack)        s_n_o = STAT_INTA;
      else if (cycle_io)       s_n_o = cycle_write ? STAT_IO_WR  : STAT_IO_RD;
      else if (cycle_prefetch) s_n_o = STAT_FETCH;
      else                     s_n_o = cycle_write ? STAT_MEM_WR : STAT_MEM_RD;
    end else if (halt_indicate) begin
      s_n_o = STAT_HALT;
    end
  end

  function automatic logic [15:0] assemble_byte(input logic [7:0] d);
    if (cycle_word && cycle_second)                    assemble_byte = {d, response_data[7:0]};
    else if (!cycle_word && (cycle_be == 2'b10) && !cycle_prefetch) assemble_byte = {d, 8'h00};
    else                                               assemble_byte = {8'h00, d};
  endfunction

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      phase               <= IDLE;
      head                <= 2'd0;
      tail                <= 2'd0;
      count               <= 3'd0;
      queue_cs            <= 16'hFFFF;
      head_ip             <= 16'h0000;
      fetch_ip            <= 16'h0000;
      cycle_discard       <= 1'b0;
      cycle_addr          <= 20'd0;
      cycle_be            <= 2'b01;
      cycle_wdata         <= 16'h0000;
      response_data       <= 16'h0000;
      pcb_latch_rdata     <= 16'h0000;
      cycle_write         <= 1'b0;
      cycle_io            <= 1'b0;
      cycle_intack        <= 1'b0;
      cycle_prefetch      <= 1'b0;
      cycle_is_dma        <= 1'b0;
      cycle_pcb           <= 1'b0;
      cycle_word          <= 1'b0;
      cycle_second        <= 1'b0;
      sampled_ready       <= 1'b0;
      cycle_grant_allowed <= 1'b0;
      held                <= 1'b0;
      lock_delayed        <= 1'b0;
      halt_announced      <= 1'b0;
      release_delay       <= 2'd0;
      qs_q                <= QS_NOP;
      for (int i = 0; i < 4; i++) queue[i] <= 8'h00;
    end else if (clk_en) begin
      qs_q         <= QS_NOP;
      lock_delayed <= lock_i;

      if (!halted_i || !owned) halt_announced <= 1'b0;
      else if (halt_indicate)  halt_announced <= 1'b1;

      if (release_delay != 2'd0) release_delay <= release_delay - 2'd1;
      if (held && !hold_i) begin
        held          <= 1'b0;
        release_delay <= 2'd2;
      end
      if (!held && (release_delay == 2'd0) && ((phase == IDLE) || ((phase == T4) && cycle_grant_allowed)) &&
          !word_split_pending && !lock_i && !lock_delayed && !inhibit_i && hold_i) begin
        held <= 1'b1;
      end

      if (flush_i) begin
        queue_cs      <= cs_i;
        head_ip       <= ip_i;
        fetch_ip      <= ip_i;
        head          <= 2'd0;
        tail          <= 2'd0;
        count         <= 3'd0;
        cycle_discard <= 1'b1;
        qs_q          <= QS_EMPTY;
      end else begin
        if (queue_pop) begin
          head    <= adv4(head);
          head_ip <= head_ip + 16'd1;
          qs_q    <= eu_first_i ? QS_FIRST : QS_SUBSQ;
        end
        if (prefetch_finish) begin
          queue[tail] <= response_data[7:0];
          tail        <= adv4(tail);
          fetch_ip    <= fetch_ip + 16'd1;
        end
        if (queue_pop || prefetch_finish) count <= next_count;
      end

      case (phase)
        IDLE: ;
        T1: phase <= T2;
        T2: begin
          sampled_ready       <= cycle_ready;
          cycle_grant_allowed <= hold_i;
          phase               <= T3;
        end
        T3: begin
          if (sampled_ready) begin
            response_data <= assemble_byte(ad_i);
            if (cycle_pcb && !cycle_second) pcb_latch_rdata <= pcb_rdata_i;
            phase <= T4;
          end else begin
            phase <= TW;
          end
        end
        TW: begin
          if (cycle_ready) begin
            response_data <= assemble_byte(ad_i);
            if (cycle_pcb && !cycle_second) pcb_latch_rdata <= pcb_rdata_i;
            phase <= T4;
          end
        end
        T4: phase <= IDLE;
        default: phase <= IDLE;
      endcase

      if (start_window) begin
        if (word_split_pending) begin
          // Continue byte 1 of 16-bit EU/PCB word transfer seamlessly without release
          cycle_addr   <= cycle_addr + 20'd1;
          cycle_second <= 1'b1;
          phase        <= T1;
        end else if (dma_req_i && !((phase == T4) && cycle_is_dma) && !lock_i && !lock_delayed && !inhibit_i && !(eu_req_i && eu_intack_i)) begin
          cycle_addr     <= dma_addr_i;
          cycle_be       <= dma_be_i;
          cycle_wdata    <= dma_wdata_i;
          cycle_write    <= dma_write_i;
          cycle_io       <= dma_io_i;
          cycle_intack   <= 1'b0;
          cycle_prefetch <= 1'b0;
          cycle_is_dma   <= 1'b1;
          cycle_pcb      <= 1'b0;
          cycle_word     <= 1'b0;
          cycle_second   <= 1'b0;
          cycle_discard  <= 1'b0;
          phase          <= T1;
        end else if (eu_req_i && !eu_fetch_i && eu_data_ok) begin
          cycle_addr     <= eu_addr_i | {19'd0, eu_be_i == 2'b10};
          cycle_be       <= eu_be_i;
          cycle_wdata    <= eu_wdata_i;
          cycle_write    <= eu_write_i;
          cycle_io       <= eu_io_i;
          cycle_intack   <= eu_intack_i;
          cycle_prefetch <= 1'b0;
          cycle_is_dma   <= 1'b0;
          cycle_pcb      <= !eu_intack_i && pcb_hit_i;
          // Physical INTA is always 2 EU cycles even though eu_be_i==3 on INTA #1
          cycle_word     <= !eu_intack_i && (eu_be_i == 2'b11);
          cycle_second   <= 1'b0;
          cycle_discard  <= 1'b0;
          phase          <= T1;
        end else if ((next_count <= 3'd3) && !halted_i && !suspend_i && !inhibit_i && !lock_i) begin
          cycle_addr     <= physical(queue_cs, next_fetch_ip);
          cycle_be       <= 2'b01;
          cycle_wdata    <= 16'h0000;
          cycle_write    <= 1'b0;
          cycle_io       <= 1'b0;
          cycle_intack   <= 1'b0;
          cycle_prefetch <= 1'b1;
          cycle_is_dma   <= 1'b0;
          cycle_pcb      <= 1'b0;
          cycle_word     <= 1'b0;
          cycle_second   <= 1'b0;
          cycle_discard  <= 1'b0;
          phase          <= T1;
        end
      end
    end
  end

`ifdef FORMAL
  logic past_valid = 1'b0;
  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!rst_n);
    if (past_valid && rst_n && $past(rst_n) && clk_en && $past(clk_en)) begin
      assert (count <= 3'd4);
      assert ((fetch_ip == head_ip + {13'd0, count}) || flush_i);
      if (s7_oe_o) assert (s7_o == 1'b1);
      if (hlda_o)  assert (!ad_oe_o && !a_high_oe_o && !s_oe_o && !s7_oe_o && !rd_oe_o && !den_oe_o && !dt_r_oe_o && !lock_oe_o);
      if ($past(phase == T4 && cycle_word && !cycle_second && !flush_i)) begin
        assert (!hlda_o);  // Inter-byte word atomicity
      end
      if ((phase == T2 || phase == T3 || phase == TW || phase == T4) && $past(phase != IDLE) &&
          !(phase == T1)) begin
        assert ($stable(a_high_o));
      end
    end
    cover (past_valid && rst_n && count == 3'd4);
    cover (past_valid && rst_n && phase == T4 && cycle_word && cycle_second);
    cover (past_valid && rst_n && phase == T1 && cycle_is_dma);
    cover (past_valid && rst_n && hlda_o);
  end
`endif
endmodule
