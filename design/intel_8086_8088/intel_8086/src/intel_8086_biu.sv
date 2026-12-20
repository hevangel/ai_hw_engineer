`timescale 1ns / 1ps
// Six-byte prefetch BIU and digital minimum/maximum-mode bus protocol.
module intel_8086_biu (
    input logic clk,
    rst_n,
    min_mode_i,
    ready_i,
    input logic [15:0] ad_i,
    input logic hold_i,
    input logic [1:0] rqgt_n_i,
    input logic eu_req_i,
    eu_next_valid_i,
    eu_next_write_i,
    eu_next_io_i,
    eu_next_intack_i,
    input logic [19:0] eu_next_addr_i,
    input logic [1:0] eu_next_be_i,
    eu_next_segment_i,
    input logic [15:0] eu_next_wdata_i,
    output logic eu_next_accept_o,
    input logic eu_write_i,
    eu_fetch_i,
    eu_first_i,
    eu_io_i,
    eu_intack_i,
    input logic [19:0] eu_addr_i,
    input logic [1:0] eu_be_i,
    eu_segment_i,
    input logic [15:0] eu_wdata_i,
    input logic flush_i, suspend_i, inhibit_i,
    lock_i,
    halted_i,
    if_i,
    input logic [15:0] cs_i,
    ip_i,
    output logic eu_ready_o,
    output logic [15:0] eu_rdata_o,
    output logic [15:0] ad_o,
    output logic ad_oe_o,
    output logic [3:0] address_status_o,
    output logic address_status_oe_o,
    bhe_status_n_o,
    bhe_oe_o,
    output logic rd_n_o,
    wr_n_o,
    m_io_o,
    dt_r_o,
    den_n_o,
    ale_o,
    inta_n_o,
    output logic control_oe_o,
    hlda_o,
    output logic [1:0] rqgt_n_o,
    rqgt_oe_o,
    output logic [2:0] status_o,
    phase_o,
    output logic [1:0] qs_o,
    output logic lock_n_o,
    arbitration_pending_o,
    output logic [2:0] queue_count_o
);
  typedef enum logic [2:0] {
    IDLE,
    T1,
    T2,
    T3,
    TW,
    T4
  } phase_t;
  phase_t phase;
  logic [7:0] queue[0:5];
  logic [2:0] head, tail, count;
  logic [15:0] queue_cs, head_ip, fetch_ip;
  logic cycle_discard;
  logic [19:0] cycle_addr;
  logic [1:0] cycle_be, cycle_segment;
  logic [15:0] cycle_wdata, response_data;
  logic cycle_write, cycle_io, cycle_intack, cycle_prefetch, sampled_ready, cycle_grant_allowed;
  logic [1:0] prefetch_bytes;
  logic queue_pop, prefetch_finish, data_phase, owned, lock_delayed;
  logic [1:0] pending, rqgt_previous, grant_pulse, release_delay;
  logic held, owner;
  logic request_hold, request_grant, release_request;
  logic halt_announced, halt_indicate;
  integer index;
  // Next-transfer selection shared by IDLE and T4 (direct T4->T1). At T4 the
  // level request eu_req_i still belongs to the EU transfer that is completing
  // (eu_ready_o), so it is never re-accepted. A distinct EU request can only
  // follow through the explicit lookahead channel eu_next_*: eu_next_valid_i
  // is a request the EU has fully determined, eu_next_accept_o is the single
  // clock in which the BIU takes it (the EU consumes it on that edge). After
  // a CODE cycle any level EU data request is a distinct pending one.
  logic start_window, eu_data_ok, eu_chain, inta_hold;
  logic inta_gap;
  logic [2:0] next_count;
  logic [15:0] next_fetch_ip;
  // Intel 8086 Family User's Manual (Oct 1979) App. A fig. 3E2 and text: the
  // two INTA bus cycles are separated by two idle clock states (chapter 4
  // fig. 4-19 note: "several (3 typical)"; the 8088 runs them back to back).
  // The first INTA (BE=3 from the EU) therefore never starts a cycle at T4 and
  // blocks starts for the following IDLE clock, so a second INTA cannot
  // begin earlier than two idle clocks after the first T4.
  // ASSUMPTION (spec A10): exactly two idle clocks (AP-67), not the
  // "3 typical" of fig. 4-19; not validated against silicon.
  assign inta_hold = (phase == T4 && cycle_intack && cycle_be == 2'd3) || inta_gap;
  assign start_window = (phase == IDLE || phase == T4) && owned && !flush_i && !inta_hold &&
      ((!request_hold && !request_grant) || lock_i || lock_delayed || inhibit_i);
  assign eu_data_ok = phase == IDLE || cycle_prefetch;
  assign eu_chain = phase == T4 && !cycle_prefetch && !eu_next_intack_i &&
      eu_req_i && !eu_fetch_i && eu_next_valid_i;
  assign eu_next_accept_o = start_window && eu_chain;
  assign next_count = count + {1'b0, (prefetch_finish ? prefetch_bytes : 2'b0)} - {2'b0, queue_pop};
  assign next_fetch_ip = fetch_ip + {14'b0, (prefetch_finish ? prefetch_bytes : 2'b0)};
  function automatic logic [2:0] advance(input logic [2:0] pointer, input logic [1:0] amount);
    logic [3:0] sum;
    begin
      sum = {1'b0, pointer} + {2'b0, amount};
      advance = 3'(sum >= 6 ? sum - 4'd6 : sum);
    end
  endfunction
  function automatic logic [19:0] physical(input logic [15:0] base, offset_value);
    physical = {base, 4'b0} + {4'b0, offset_value};
  endfunction
  assign queue_pop = eu_req_i && eu_fetch_i && count != 0 && !flush_i && eu_addr_i == (physical(
      queue_cs, head_ip
  ) & 20'hffffe) && eu_be_i == (head_ip[0] ? 2'b10 : 2'b01);
  assign prefetch_finish=phase==T4 && cycle_prefetch && !cycle_discard && !flush_i;
  assign eu_ready_o=rst_n && (queue_pop || phase==T4 && !cycle_prefetch && eu_req_i && !eu_fetch_i);
  assign eu_rdata_o=eu_fetch_i ? (eu_be_i==2 ? {queue[head],8'b0}:{8'b0,queue[head]}) : response_data;
  assign request_hold = min_mode_i && hold_i;
  assign request_grant = !min_mode_i && (pending != 0 || ((rqgt_previous & ~rqgt_n_i) != 0));
  assign release_request=held && (min_mode_i ? !hold_i :
      (rqgt_previous[owner] && !rqgt_n_i[owner] && !grant_pulse[owner]));
  assign arbitration_pending_o = request_hold || request_grant || held || release_delay != 0;
  assign owned = rst_n && !held && release_delay == 0;
  assign data_phase = phase == T2 || phase == T3 || phase == TW;
  assign phase_o = phase;
  assign queue_count_o = count;
  assign hlda_o = min_mode_i && held;
  assign rqgt_n_o = ~grant_pulse;
  assign rqgt_oe_o = min_mode_i ? 2'b00 : grant_pulse;
  assign ad_o = phase == T1 ? cycle_addr[15:0] : cycle_wdata;
  assign ad_oe_o = owned && !cycle_intack && (phase == T1 || (data_phase || phase == T4) && cycle_write);
  assign address_status_o = phase == T1 ? cycle_addr[19:16] : {1'b0, if_i, cycle_segment};
  assign address_status_oe_o = owned;
  assign bhe_status_n_o = phase == T1 ? !cycle_be[1] : 1'b1;
  assign bhe_oe_o = owned;
  assign control_oe_o = owned;
  assign rd_n_o = !(owned && data_phase && !cycle_write && !cycle_intack);
  assign wr_n_o = !(owned && min_mode_i && data_phase && cycle_write);
  assign m_io_o = !cycle_io && !cycle_intack;
  assign dt_r_o = cycle_write;
  assign den_n_o = !(owned && min_mode_i && (data_phase || phase == T4));
  // HALT entry (Intel 1979 8086 datasheet p. B-7; AP-67 p. A-39): minimum
  // mode issues one ALE with no qualifying bus strobes; maximum mode drives
  // a one-clock passive-to-HALT status (S2:S0=011) so the 8288 issues one
  // ALE. The indication is reissued when the bus returns after HOLD/RQ-GT.
  assign halt_indicate = owned && phase == IDLE && halted_i && !halt_announced && !flush_i &&
      !(eu_req_i && !eu_fetch_i) &&
      ((!request_hold && !request_grant) || lock_i || lock_delayed || inhibit_i);
  assign ale_o = owned && min_mode_i && (phase == T1 || halt_indicate);
  assign inta_n_o = !(owned && min_mode_i && data_phase && cycle_intack);
  assign lock_n_o = !(rst_n && !min_mode_i && lock_delayed);
  always_comb begin
    status_o = 3'b111;
    // The 8288 must see the active status through an extended cycle, until
    // READY permits the T3/Tw completion (Intel datasheet STATUS pin table).
    if (owned && (phase == T1 || phase == T2 || phase == T3 && !sampled_ready ||
                  phase == TW && !ready_i)) begin
      if (cycle_intack) status_o = 0;
      else if (cycle_io) status_o = cycle_write ? 3'b010 : 3'b001;
      else if (cycle_prefetch) status_o = 3'b100;
      else status_o = cycle_write ? 3'b110 : 3'b101;
    end else if (halt_indicate) status_o = 3'b011;
  end
  always_ff @(posedge clk) begin
    qs_o <= 0;
    grant_pulse <= 0;
    lock_delayed <= lock_i;
    rqgt_previous <= rqgt_n_i;
    inta_gap <= phase == T4 && cycle_intack && cycle_be == 2'd3;
    if (!rst_n) begin
      inta_gap <= 0;
      phase <= IDLE;
      head <= 0;
      tail <= 0;
      count <= 0;
      queue_cs <= 16'hffff;
      head_ip <= 0;
      fetch_ip <= 0;
      cycle_discard <= 0;
      cycle_addr <= 0;
      cycle_be <= 0;
      cycle_segment <= 2;
      cycle_wdata <= 0;
      response_data <= 0;
      cycle_write <= 0;
      cycle_io <= 0;
      cycle_intack <= 0;
      cycle_prefetch <= 0;
      sampled_ready <= 0;
      cycle_grant_allowed <= 0;
      prefetch_bytes <= 0;
      pending <= 0;
      rqgt_previous <= 3;
      held <= 0;
      owner <= 0;
      release_delay <= 0;
      lock_delayed <= 0;
      halt_announced <= 0;
      for (index = 0; index < 6; index = index + 1) queue[index] <= 0;
    end else begin
      if (!halted_i || !owned) halt_announced <= 0;
      else if (halt_indicate) halt_announced <= 1;
      if (!min_mode_i) begin
        for (index = 0; index < 2; index = index + 1)
        if(rqgt_previous[index] && !rqgt_n_i[index] && !grant_pulse[index] &&
             !(held && owner==1'(index)))
          pending[index] <= 1;
      end
      if (release_delay != 0) release_delay <= release_delay - 2'd1;
      if (release_request) begin
        held <= 0;
        release_delay <= 2;
      end
      if(!held && release_delay==0 && (phase==IDLE || phase==T4 && cycle_grant_allowed) &&
         !lock_i && !lock_delayed && !inhibit_i && (request_hold || request_grant)) begin
        held <= 1;
        if (!min_mode_i) begin
          if (pending[0] || rqgt_previous[0] && !rqgt_n_i[0]) begin
            owner <= 0;
            grant_pulse <= 1;
            pending[0] <= 0;
          end else begin
            owner <= 1;
            grant_pulse <= 2;
            pending[1] <= 0;
          end
        end
      end
      if (flush_i) begin
        queue_cs <= cs_i;
        head_ip <= ip_i;
        fetch_ip <= ip_i;
        head <= 0;
        tail <= 0;
        count <= 0;
        // Sticky for the entire bus cycle: a second redirect must not make
        // the response from an abandoned fetch valid again.
        cycle_discard <= 1;
        qs_o <= 2'b10;
      end else begin
        if (queue_pop) begin
          head <= advance(head, 1);
          head_ip <= head_ip + 16'd1;
          qs_o <= eu_first_i ? 1 : 3;
        end
        if (prefetch_finish) begin
          queue[tail] <= cycle_be == 2 ? response_data[15:8] : response_data[7:0];
          if (prefetch_bytes == 2) queue[advance(tail, 1)] <= response_data[15:8];
          tail <= advance(tail, prefetch_bytes);
          fetch_ip <= fetch_ip + {14'b0, prefetch_bytes};
        end
        if (queue_pop || prefetch_finish)
          count <= count + {1'b0, (prefetch_finish ? prefetch_bytes : 2'b0)} - {2'b0, queue_pop};
      end
      case (phase)
        IDLE: ;
        T1: phase <= T2;
        T2: begin
          sampled_ready <= ready_i;
          cycle_grant_allowed <= request_hold || request_grant;
          phase <= T3;
        end
        T3:
        if (sampled_ready) begin
          response_data <= ad_i;
          phase <= T4;
        end else phase <= TW;
        TW:
        if (ready_i) begin
          response_data <= ad_i;
          phase <= T4;
        end
        T4: phase <= IDLE;
        default: phase <= IDLE;
      endcase
      // Same selection from IDLE and from T4 (overrides the T4 default above).
      if (start_window) begin
          if (eu_chain) begin
            cycle_addr <= eu_next_addr_i | {19'b0, eu_next_be_i == 2};
            cycle_be <= eu_next_be_i;
            cycle_segment <= eu_next_segment_i;
            cycle_wdata <= eu_next_wdata_i;
            cycle_write <= eu_next_write_i;
            cycle_io <= eu_next_io_i;
            cycle_intack <= eu_next_intack_i;
            cycle_prefetch <= 0;
            phase <= T1;
          end else if (eu_req_i && !eu_fetch_i && eu_data_ok) begin
            cycle_addr <= eu_addr_i | {19'b0, eu_be_i == 2};
            cycle_be <= eu_be_i;
            cycle_segment <= eu_segment_i;
            cycle_wdata <= eu_wdata_i;
            cycle_write <= eu_write_i;
            cycle_io <= eu_io_i;
            cycle_intack <= eu_intack_i;
            cycle_prefetch <= 0;
            phase <= T1;
          end else if (next_count <= 4 && !halted_i && !suspend_i && !inhibit_i) begin
            cycle_addr <= physical(queue_cs, next_fetch_ip);
            cycle_be <= next_fetch_ip[0] ? 2'b10 : 2'b11;
            cycle_segment <= 2;
            cycle_wdata <= 0;
            cycle_write <= 0;
            cycle_io <= 0;
            cycle_intack <= 0;
            cycle_prefetch <= 1;
            prefetch_bytes <= next_fetch_ip[0] ? 1 : 2;
            cycle_discard <= 0;
            phase <= T1;
          end
        end
    end
  end
`ifdef FORMAL
  logic past_valid = 0;
  // Independent monitor: any redirect abandons the active prefetch until it
  // finishes, even if several redirects occur while READY is held low.
  logic [1:0] redirects_during_fetch;
  // T4->T1 verification state (independent of the selection logic).
  // Independently written post-completion occupancy for the legal-IDLE property.
  logic [3:0] expected_count;
  assign expected_count = {1'b0, count} + {2'b0, (prefetch_finish ? prefetch_bytes : 2'b0)} - {3'b0, queue_pop};
  logic had_wait = 0;
  always_ff @(posedge clk) begin
    if (phase == TW) had_wait <= 1;
    else if (phase == T1) had_wait <= 0;
  end
  always_ff @(posedge clk) begin
    past_valid <= 1;
    if (!rst_n || phase == IDLE || phase == T4) redirects_during_fetch <= 0;
    else if (cycle_prefetch && flush_i && redirects_during_fetch != 2)
      redirects_during_fetch <= redirects_during_fetch + 2'd1;
    if (!past_valid) assume (!rst_n);
    if (past_valid && rst_n && $past(rst_n)) begin
      assert (count <= 6 && head < 6 && tail < 6);
      if ($past(phase == TW && !ready_i)) begin
        assert (phase == TW);
        assert ($stable({cycle_addr, cycle_be, cycle_wdata, cycle_write, cycle_io, cycle_intack}));
      end
      if (held || release_delay != 0) assert (!ad_oe_o && !address_status_oe_o && !control_oe_o);
      if (ad_oe_o && phase != T1) assert (cycle_write);
      if (cycle_intack) assert (!ad_oe_o);
      if (owned && phase == TW && !ready_i) assert (status_o != 3'b111);
      if ($past(inhibit_i && !held)) assert (!held);
      if (eu_ready_o && eu_fetch_i) assert (count != 0 && !flush_i);
      if (redirects_during_fetch != 0) assert (!prefetch_finish);
      assert (!(grant_pulse[0] && grant_pulse[1]));
      // T4->T1 contract. Request ownership: the EU transfer that completed at
      // T4 is never re-accepted, only a background CODE fill may follow it.
      if ($past(phase == T4 && !cycle_prefetch) && phase == T1) assert (cycle_prefetch || $past(eu_next_accept_o));
      // A data response is only ever delivered at T4, and never on two
      // consecutive clocks: one accepted request completes exactly once.
      assert (!(eu_ready_o && !eu_fetch_i && phase != T4));
      // Handshake: the lookahead request is accepted only together with the
      // completion of the current one, and starts at once as a EU cycle that
      // carries exactly the offered fields (no replay of the completed one).
      if (eu_next_accept_o) assert (eu_ready_o && phase == T4 && !cycle_prefetch);
      if ($past(eu_next_accept_o)) begin
        assert (phase == T1 && !cycle_prefetch);
        assert (cycle_addr[19:1] == $past(eu_next_addr_i[19:1]));
        assert (cycle_be == $past(eu_next_be_i) && cycle_write == $past(eu_next_write_i) &&
                cycle_io == $past(eu_next_io_i) && cycle_intack == $past(eu_next_intack_i) &&
                cycle_wdata == $past(eu_next_wdata_i) && cycle_segment == $past(eu_next_segment_i));
      end
      // INTA spacing (1979 Family User's Manual, 8086): two idle clock states
      // separate the two INTA cycles, and an INTA is never taken from the
      // lookahead channel.
      if (eu_next_accept_o) assert (!eu_next_intack_i);
      if ($past(phase == T4 && cycle_intack && cycle_be == 2'd3)) assert (phase == IDLE);
      if ($past(rst_n, 2) && $past(phase == T4 && cycle_intack && cycle_be == 2'd3, 2)) assert (phase == IDLE);
      // A distinct EU request that follows a CODE cycle starts with no bubble.
      if ($past(phase == T4 && cycle_prefetch && owned && !flush_i && !request_hold && !request_grant && eu_req_i && !eu_fetch_i)) assert (phase == T1 && !cycle_prefetch);
      // Queue scoreboard: the next fetch pointer and the tail always equal the
      // consumed pointer advanced by the occupancy (no loss, duplicate or skip).
      assert (fetch_ip == 16'(head_ip + {13'b0, count}));
      assert ({1'b0, tail} % 6 == ({1'b0, head} + {1'b0, count}) % 6);
      // Legal IDLE: with a CODE fill eligible and no competing event the bus
      // must not bubble after T4 (eligibility restated from pins and counters).
      if ($past(phase == T4 && owned && !flush_i && !request_hold && !request_grant &&
                !halted_i && !suspend_i && !inhibit_i && !(eu_req_i && !eu_fetch_i) &&
                !(cycle_intack && cycle_be == 2'd3) &&
                expected_count <= 4 && rst_n))
        assert (phase == T1);
      // Arbitration is granted only at an idle/T4 boundary and never while the
      // bus is locked or inhibited, nor between the bytes of an 8088 word.
      if (held && !$past(held)) begin
        assert ($past(phase == IDLE || phase == T4));
        assert (!$past(lock_i || lock_delayed || inhibit_i));

      end
      // HALT status/ALE is a single-clock indication with no bus strobes.
      if ($past(status_o == 3'b011)) assert (status_o != 3'b011);
      if (status_o == 3'b011) assert (phase == IDLE && rd_n_o && wr_n_o && den_n_o && inta_n_o);
      if (ale_o && phase != T1) assert (min_mode_i && status_o == 3'b011 && phase == IDLE);
    end
    cover (past_valid && status_o == 3'b011);
    cover (past_valid && min_mode_i && ale_o && phase == IDLE);
    cover (past_valid && phase == TW);
    cover (past_valid && count == 6);
    cover (past_valid && queue_pop && prefetch_finish);
    cover (past_valid && held);
    cover (past_valid && grant_pulse[0]);
    cover (past_valid && grant_pulse[1]);
    cover (past_valid && flush_i && cycle_prefetch && phase == T3);
    cover (past_valid && redirects_during_fetch == 2 && phase == T4 && !flush_i);
    cover (past_valid && $past(phase == T4 && cycle_prefetch) && phase == T1 && cycle_prefetch);
    cover (past_valid && $past(phase == T4 && cycle_prefetch) && phase == T1 && !cycle_prefetch);
    cover (past_valid && $past(phase == T4 && !cycle_prefetch) && phase == T1 && cycle_prefetch);
    cover (past_valid && $past(eu_next_accept_o) && phase == T1 && !cycle_prefetch);
    cover (past_valid && $past(eu_next_accept_o && eu_next_write_i) && phase == T1);
    cover (past_valid && $past(eu_next_accept_o && !eu_next_write_i && !eu_next_intack_i) && phase == T1);
    cover (past_valid && $past(eu_next_accept_o && eu_next_io_i) && phase == T1);
    cover (past_valid && $past(phase == T4 && cycle_prefetch && eu_req_i && !eu_fetch_i) && phase == T1 && !cycle_prefetch);
    cover (past_valid && eu_next_valid_i && phase == T4 && eu_ready_o && !eu_next_accept_o);
    cover (past_valid && $past(phase == T4 && queue_pop && prefetch_finish) && phase == T1);
    cover (past_valid && $past(phase == IDLE && count > 4) && phase == T1);
    cover (past_valid && $past(phase == T4) && phase == T1 && had_wait);
    cover (past_valid && $past(phase == T4 && cycle_discard) && phase == T1 && cycle_prefetch && !cycle_discard);
    cover (past_valid && phase == T1 && cycle_intack);
    cover (past_valid && $past(phase == IDLE, 1) && $past(phase == IDLE, 2) && $past(phase == T4 && cycle_intack && cycle_be == 2'd3, 3) && phase == T1 && cycle_intack);
    cover (past_valid && held && !$past(held) && $past(phase == T4));
    cover (past_valid && $past(phase == T4 && cycle_prefetch && count == 0) && phase == T1);
  end
`endif
endmodule
