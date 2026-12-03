`ifdef FORMAL
// Joint EU + BIU harness for the 8088 (PR 324 review item 4). The real shared
// EU drives the real 8088 byte-bus BIU, with the same wiring as
// intel_8088_chip. Checks use only the request fields the EU presents and the
// bus pins, so they hold whether a request starts from IDLE, from T4 after a
// CODE fill or through the lookahead handshake:
//   * a data bus cycle starts only for a request the EU presents, with the
//     status, address and (at T2) write byte of that request; a whole-word
//     request is exactly two ascending byte cycles, the second at A0 = 1,
//   * a request completes exactly once, at T4 of its last byte cycle, and the
//     fields it presents are the ones that started its first cycle,
//   * the read data returned at completion are the bytes the pins latched
//     during that request's own cycles (never a previous cycle or a replay).
// The program ROM is selected by the VARIANT parameter (one sby task each);
// CODE reads come from it, data reads and READY are free every clock.
module intel_8088_joint #(
    parameter logic [2:0] VARIANT = 3'd0,
    // GUIDE=1 (cover_rep_stos only): READY high, no HOLD or RQ/GT, minimum
    // mode, so the solver reaches the second REP element within the time
    // limit. BMC tasks never set it.
    parameter bit GUIDE = 1'b0
) (
    input logic clk
);
  logic [3:0] cycles = 0;
  logic rst_n = 0;
  always_ff @(posedge clk) begin
    if (cycles != 15) cycles <= cycles + 1;
    rst_n <= cycles >= 1;
  end
  (* anyconst *) logic min_mode;
  (* anyseq *) logic ready_free, hold_free, intr_free;
  (* anyseq *) logic [1:0] rqgt_free;
  (* anyseq *) logic [7:0] ad_free;

  // Program at the reset vector FFFF0h (ROM bytes, then HLT).
  function automatic logic [7:0] rom(input logic [19:0] a, input logic [2:0] v);
    logic [4:0] i;
    logic [7:0] b;
    begin
      i = a[4:0] - 5'h10;
      b = 8'hf4;
      if (a[19:4] == 16'hffff) case (v)
        // MOV AX,[200h]; HLT : aligned word read (two byte cycles)
        0: case (i) 0: b = 8'ha1; 1: b = 8'h00; 2: b = 8'h02; default: b = 8'hf4; endcase
        // MOV [301h],AX; HLT : odd word write (chained byte halves)
        1: case (i) 0: b = 8'ha3; 1: b = 8'h01; 2: b = 8'h03; default: b = 8'hf4; endcase
        // XCHG [201h],AX : odd read then odd write (EU read-then-write fold)
        2: case (i) 0: b = 8'h87; 1: b = 8'h06; 2: b = 8'h01; 3: b = 8'h02; default: b = 8'hf4; endcase
        // OUT 21h,AX; HLT : odd port word write (chained I/O halves)
        3: case (i) 0: b = 8'he7; 1: b = 8'h21; default: b = 8'hf4; endcase
        // STI; HLT with INTR : INTA pair, vector reads, pushes
        4: b = i == 0 ? 8'hfb : 8'hf4;
        // STI; MOV CL,2; REP STOSB; HLT with INTR : chained element writes
        // (bytes, so the second element completes within the depth),
        // REP offer withdrawn while INTR is high and offered again when it
        // drops. MOV CL takes the STI shadow, which would otherwise cover the
        // whole string (assumption A7); CH is 0 from the zero initial state.
        5: case (i)
          0: b = 8'hfb; 1: b = 8'hb1; 2: b = 8'h02; 3: b = 8'hf3; 4: b = 8'haa;
          default: b = 8'hf4;
        endcase
        // LES AX,[200h]; HLT : offset read chained into segment read
        6: case (i) 0: b = 8'hc4; 1: b = 8'h06; 2: b = 8'h00; 3: b = 8'h02; default: b = 8'hf4; endcase
        // CALL [200h] : target read chained into the IP push
        7: case (i) 0: b = 8'hff; 1: b = 8'h16; 2: b = 8'h00; 3: b = 8'h02; default: b = 8'hf4; endcase
        default: b = 8'hf4;
      endcase
      rom = b;
    end
  endfunction

  // Pin-side capture of the bus cycle and EU request in flight.
  logic [19:0] cap_addr = 0, req_addr = 0;
  logic [2:0] cap_status = 7;
  logic inflight = 0, second = 0, s_ready = 0, lat_valid = 0;
  logic [7:0] lat_first = 0, lat_second = 0;
  logic chained = 0;
  logic [1:0] cap_be = 0;
  logic cap_write = 0, cap_io = 0, cap_intack = 0;

  logic ready_i, hold_i, intr_i;
  logic [1:0] rqgt_n_i;
  logic [7:0] ad_i;
  assign ready_i = ready_free;
  assign hold_i = min_mode && hold_free;
  assign intr_i = (VARIANT == 4 || VARIANT == 5) && intr_free;
  assign rqgt_n_i = min_mode ? 2'b11 : rqgt_free;
  assign ad_i = cap_status == 4 ? rom(cap_addr, VARIANT) : ad_free;

  logic next_valid, next_write, next_io, next_intack, next_accept;
  logic [19:0] next_address;
  logic [1:0] next_be, next_segment;
  logic [15:0] next_wdata;
  logic req, writing, fetching, first, io, intack, core_ready, redirect, locked, suspend_prefetch, inhibit_arbitration;
  logic [19:0] address;
  logic [1:0] be, segment_code;
  logic [15:0] write_data, read_data;
  logic arbitration_pending, halted, fault, retire;
  logic [127:0] regs;
  logic [63:0] segs;
  logic [15:0] ip, flags;
  logic unused_hlda, unused_esc, unused_waiting;
  logic [5:0] unused_esc_opcode;
  logic [19:0] unused_esc_address, unused_esc_instruction;
  logic [7:0] unused_esc_modrm;
  intel_8086 eu (
      .clk(clk), .rst_n(rst_n), .bus_ready_i(core_ready), .bus_next_accept_i(next_accept),
      .bus_next_valid_o(next_valid), .bus_next_write_o(next_write), .bus_next_io_o(next_io),
      .bus_next_intack_o(next_intack), .bus_next_addr_o(next_address), .bus_next_be_o(next_be),
      .bus_next_segment_o(next_segment), .bus_next_wdata_o(next_wdata), .bus_rdata_i(read_data),
      .intr_i(intr_i && !arbitration_pending), .nmi_i(1'b0), .hold_i(1'b0), .test_n_i(1'b0),
      .bus_req_o(req), .bus_write_o(writing), .bus_fetch_o(fetching), .bus_first_o(first),
      .bus_io_o(io), .bus_intack_o(intack), .bus_addr_o(address), .bus_be_o(be),
      .bus_segment_o(segment_code), .bus_wdata_o(write_data), .halted_o(halted), .fault_o(fault),
      .retire_o(retire), .lock_o(locked), .hlda_o(unused_hlda), .redirect_o(redirect),
      .prefetch_suspend_o(suspend_prefetch), .arbitration_inhibit_o(inhibit_arbitration),
      .esc_valid_o(unused_esc), .esc_opcode_o(unused_esc_opcode), .esc_address_o(unused_esc_address),
      .esc_modrm_o(unused_esc_modrm), .esc_instruction_o(unused_esc_instruction),
      .waiting_o(unused_waiting), .regs_o(regs), .segs_o(segs), .ip_o(ip), .flags_o(flags));
  logic [7:0] ad_o, high_address_o;
  logic ad_oe_o, high_address_oe_o, address_status_oe_o, ss0_o, sso_oe_o, rd_n_o, wr_n_o, io_m_o;
  logic dt_r_o, den_n_o, ale_o, inta_n_o, control_oe_o, hlda_o, lock_n_o;
  logic [3:0] address_status_o;
  logic [1:0] rqgt_n_o, rqgt_oe_o, qs_o;
  logic [2:0] status_o, phase_o, queue_count_o;
  intel_8088_biu biu (
      .clk(clk), .rst_n(rst_n), .min_mode_i(min_mode), .ready_i(ready_i), .ad_i(ad_i),
      .hold_i(hold_i), .rqgt_n_i(rqgt_n_i), .eu_req_i(req), .eu_next_valid_i(next_valid),
      .eu_next_write_i(next_write), .eu_next_io_i(next_io), .eu_next_intack_i(next_intack),
      .eu_next_addr_i(next_address), .eu_next_be_i(next_be), .eu_next_segment_i(next_segment),
      .eu_next_wdata_i(next_wdata), .eu_next_accept_o(next_accept), .eu_write_i(writing),
      .eu_fetch_i(fetching), .eu_first_i(first), .eu_io_i(io), .eu_intack_i(intack),
      .eu_addr_i(address), .eu_be_i(be), .eu_segment_i(segment_code), .eu_wdata_i(write_data),
      .flush_i(redirect), .suspend_i(suspend_prefetch), .inhibit_i(inhibit_arbitration),
      .lock_i(locked), .halted_i(halted), .if_i(flags[9]), .cs_i(segs[31:16]), .ip_i(ip),
      .eu_ready_o(core_ready), .eu_rdata_o(read_data), .ad_o(ad_o), .ad_oe_o(ad_oe_o),
      .high_address_o(high_address_o), .high_address_oe_o(high_address_oe_o),
      .address_status_o(address_status_o), .address_status_oe_o(address_status_oe_o),
      .ss0_o(ss0_o), .sso_oe_o(sso_oe_o), .rd_n_o(rd_n_o), .wr_n_o(wr_n_o), .io_m_o(io_m_o),
      .dt_r_o(dt_r_o), .den_n_o(den_n_o), .ale_o(ale_o), .inta_n_o(inta_n_o),
      .control_oe_o(control_oe_o), .hlda_o(hlda_o), .rqgt_n_o(rqgt_n_o), .rqgt_oe_o(rqgt_oe_o),
      .status_o(status_o), .phase_o(phase_o), .qs_o(qs_o), .lock_n_o(lock_n_o),
      .arbitration_pending_o(arbitration_pending), .queue_count_o(queue_count_o));

  localparam [2:0] PH_T1 = 3'd1, PH_T2 = 3'd2, PH_T3 = 3'd3, PH_TW = 3'd4, PH_T4 = 3'd5;
  logic data_status;
  assign data_status = status_o == 0 || status_o == 1 || status_o == 2 || status_o == 5 || status_o == 6;
  logic [19:0] pin_addr;
  assign pin_addr = {address_status_o, high_address_o, ad_o};
  logic past_valid = 0;
  // Whether a T1 data cycle is the second byte of the request in flight.
  logic start_second;
  assign start_second = phase_o == PH_T1 && data_status && inflight;
  logic latch_now;
  assign latch_now = phase_o == PH_T3 && s_ready || phase_o == PH_TW && ready_i;

  always_ff @(posedge clk) begin
    past_valid <= 1;
    if (phase_o == PH_T2) s_ready <= ready_i;
    if (phase_o == PH_T1) begin
      cap_addr <= pin_addr; cap_status <= status_o; lat_valid <= 0;
    end
    if (latch_now) begin
      lat_valid <= 1;
      if (second) lat_second <= ad_i; else lat_first <= ad_i;
    end
    if (phase_o == PH_T1 && data_status) begin
      if (!inflight) begin
        cap_be <= be; cap_write <= writing; cap_io <= io; cap_intack <= intack;
        req_addr <= pin_addr; second <= 0;
        chained <= $past(next_accept);
      end else second <= 1;
    end
    if (!rst_n) begin inflight <= 0; second <= 0; cap_status <= 7; end
    else begin
      if (phase_o == PH_T1 && data_status) inflight <= 1;
      if (core_ready && !fetching) inflight <= 0;
    end
  end

  always_comb if (!past_valid) assume (!rst_n);
  always_comb if (GUIDE) begin assume (ready_free); assume (!hold_free); assume (rqgt_free == 2'b11); assume (min_mode); end

  // Offer history inside one transfer (PR 324 review item 5). The EU may
  // withdraw a REP element offer while the element is in flight and offer it
  // again; off_fields holds the first offer of the transfer so the checks
  // below show that every re-offer, and the offer the BIU accepts, is that one.
  logic off_seen = 0;
  logic [42:0] off_fields = 0, next_fields;
  assign next_fields = {next_address, next_be, next_segment, next_wdata, next_write, next_io, next_intack};
  always_ff @(posedge clk) begin
    if (!rst_n || core_ready) off_seen <= 0;
    else if (next_valid) begin off_seen <= 1; off_fields <= next_fields; end
  end
  always_ff @(posedge clk) if (past_valid && rst_n && off_seen && next_valid) assert (next_fields == off_fields);

  always_ff @(posedge clk) if (past_valid && rst_n && $past(rst_n)) begin
    // Start of a data request: it belongs to the request the EU presents now.
    if (phase_o == PH_T1 && data_status && !inflight) begin
      assert (req && !fetching);
      assert (writing == (status_o == 2 || status_o == 6));
      assert (io == (status_o == 1 || status_o == 2));
      assert (intack == (status_o == 0));
      if (!intack) assert (pin_addr == (address | {19'b0, be == 2'd2}));
      assert (be != 0);
    end
    // A further data cycle inside a request is the high byte of a whole word.
    if (start_second) begin
      assert (cap_be == 2'b11 && !cap_intack && !second);
      assert (pin_addr == (req_addr | 20'h1) && !req_addr[0]);
      assert (writing == (status_o == 2 || status_o == 6) && io == (status_o == 1 || status_o == 2));
    end
    // Write byte on the pins at T2 is the presented request's lane.
    if (phase_o == PH_T2 && inflight && cap_write && ad_oe_o)
      assert (ad_o == (second || cap_be == 2'b10 ? write_data[15:8] : write_data[7:0]));
    // The request stays the one that started its first cycle.
    if (inflight) begin
      assert (req && !fetching);
      assert (writing == cap_write && io == cap_io && intack == cap_intack && be == cap_be);
      if (!cap_intack) assert (req_addr == (address | {19'b0, be == 2'd2}));
    end
    // Completion: exactly once, at T4 of its last byte cycle, with its data.
    if (core_ready && !fetching) begin
      assert (phase_o == PH_T4);
      assert (inflight);
      assert (lat_valid);
      assert (second == (cap_be == 2'b11 && !cap_intack));
      if (!cap_write && !cap_intack) case (cap_be)
        2'b01: assert (read_data[7:0] == lat_first);
        2'b10: assert (read_data[15:8] == lat_first);
        default: assert (read_data == {lat_second, lat_first});
      endcase
    end
    // A hand-over starts the offered request at the next clock, and the EU
    // presents exactly that request while it is in flight.
    if ($past(next_accept)) begin
      assert (phase_o == PH_T1 && data_status && !inflight);
      assert (writing == $past(next_write) && io == $past(next_io) && intack == $past(next_intack));
      // Bit 0 of the offered address is not part of the request: the lane is
      // carried by the byte enables (the BIU forms A0 from them).
      assert (be == $past(next_be) && address[19:1] == $past(next_address[19:1]));
      assert (write_data == $past(next_wdata));
    end
  end

  // Non-vacuity, per program: the hand-over itself and a completion of a
  // cycle of the kind the program produces.
  always_ff @(posedge clk) if (past_valid && rst_n) begin
    cover (phase_o == PH_T1 && data_status);
    case (VARIANT)
      0: cover (core_ready && !fetching && !cap_write && cap_be == 2'b11);
      1: begin
        cover ($past(next_accept) && phase_o == PH_T1);
        cover (core_ready && !fetching && chained && cap_write && !cap_io);
      end
      // Read half chained into the write half of the same instruction.
      2: cover ($past(next_accept && !writing) && phase_o == PH_T1 && writing);
      3: cover (core_ready && !fetching && chained && cap_io && cap_write);
      4: cover (core_ready && !fetching && cap_intack);
      // REP STOSB: element write chained into the next element write, a REP
      // offer withdrawn while its element is in flight, and offered again.
      5: begin
        cover ($past(next_accept) && phase_o == PH_T1);
        cover (core_ready && !fetching && chained && cap_write && !cap_io);
        cover ($past(next_valid && !core_ready) && !next_valid && req && !fetching && !core_ready);
        cover (off_seen && next_valid && !$past(next_valid));
      end
      // LES: offset read chained into the segment read.
      6: cover (core_ready && !fetching && chained && !cap_write && !cap_io);
      // CALL near [m]: target read chained into the IP push.
      7: cover ($past(next_accept && !writing) && phase_o == PH_T1 && writing);
      default: ;
    endcase
  end
endmodule
`endif
