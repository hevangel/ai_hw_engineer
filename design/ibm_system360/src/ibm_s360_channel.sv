// IBM System/360 Channel Subsystem Controller (M13).
//
// Implements the architectural S/360 channel programming model of A22-6821-7
// (pp. 75-107):
//   - Privileged I/O instructions: SIO (9C), TIO (9D), HIO (9E), TCH (9F)
//   - Channel Address Word (CAW, 0x48), Channel Status Word (CSW, 0x40),
//     Channel Command Word (CCW, 64-bit)
//   - CCW commands: Write, Read, Control, Sense, and Transfer in Channel (TIC)
//   - CCW flags: Chain Data (CD), Chain Command (CC), Suppress Length
//     Indication (SLI), Skip (SKIP), Program-Controlled Interruption (PCI)
//   - Status Modifier (SM) CCW skip (+16 vs +8), channel protection &
//     addressing checks, and pending I/O interruption status
//   - Standalone Initial Program Loading (IPL): implicit READ 24 bytes into
//     storage 0x000000 with CC|SLI, automatic CCW chaining from 0x000008
//   - Pluggable byte-stream device adapter interface.

`ifndef IBM_S360_CHANNEL_SV
`define IBM_S360_CHANNEL_SV

`timescale 1ns/1ps

module ibm_s360_channel #(
    parameter logic [23:0] MEM_SIZE_BYTES = 24'h01_0000
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        sys_reset = 1'b0,

    // CPU I/O instruction interface (SIO=0, TIO=1, HIO=2, TCH=3)
    input  logic        cpu_req,
    input  logic [1:0]  cpu_op,
    input  logic [10:0] cpu_io_addr,
    input  logic [31:0] cpu_caw,
    output logic        cpu_done,
    output logic [1:0]  cpu_cc,
    output logic        cpu_store_csw,
    output logic        cpu_csw_status_only,
    output logic [63:0] cpu_csw,

    // IPL control interface
    input  logic        ipl_start,
    input  logic [10:0] ipl_addr,
    output logic        ipl_done,
    output logic        ipl_err,

    // Pending I/O interruption interface
    output logic        io_int_pending,
    output logic [10:0] io_int_addr,
    output logic [63:0] io_int_csw,
    input  logic        io_int_ack,

    // Channel DMA storage port (cycle-steals CPU storage port when ch_mem_req=1)
    output logic        ch_mem_req,
    output logic [23:0] ch_mem_addr,
    output logic        ch_mem_we,
    output logic        ch_mem_is_write,
    output logic [31:0] ch_mem_wdata,
    output logic [3:0]  ch_mem_wbe,
    output logic [3:0]  ch_mem_key,
    input  logic [31:0] ch_mem_rdata,
    input  logic        ch_mem_prot_err,

    // Pluggable device adapter bus
    input  logic [6:0]  io_chan_present,
    input  logic        io_dev_present,
    input  logic        io_dev_ready,
    output logic [10:0] io_dev_addr,
    output logic        io_cmd_valid,
    output logic [7:0]  io_cmd_code,
    output logic        io_wr_valid,
    output logic [7:0]  io_wr_data,
    input  logic        io_wr_ready,
    output logic        io_rd_req,
    input  logic        io_rd_valid,
    input  logic [7:0]  io_rd_data,
    input  logic        io_rd_eof,
    input  logic        io_dev_done,
    input  logic [7:0]  io_dev_status,
    output logic        io_halt_req,

    output logic        busy
);

  `include "ibm_s360_defs.svh"

  localparam logic [1:0] CHOP_SIO = 2'd0;
  localparam logic [1:0] CHOP_TIO = 2'd1;
  localparam logic [1:0] CHOP_HIO = 2'd2;
  localparam logic [1:0] CHOP_TCH = 2'd3;

  typedef enum logic [2:0] {
    CH_IDLE       = 3'd0,
    CH_SIO_FETCH0 = 3'd1,
    CH_SIO_FETCH1 = 3'd2,
    CH_FETCH0     = 3'd3,
    CH_FETCH1     = 3'd4,
    CH_XFER       = 3'd5
  } ch_state_e;

  ch_state_e cstate;

  // Active channel program state
  logic        busy_q;
  logic        ipl_mode_q;
  logic [10:0] dev_addr_q;
  logic        dev_ready_q;
  logic [3:0]  key_q;
  logic [23:0] ccw_addr_q;
  logic [7:0]  cmd_q;
  logic [23:0] data_addr_q;
  logic [7:0]  flags_q;
  logic [15:0] count_q;
  logic [7:0]  ch_stat_q;
  logic        data_chain_q;
  logic        tic_seen_q;
  logic        ccw_is_tic_q;
  logic        eof_seen_q;
  logic        dev_done_latched_q;
  logic [7:0]  dev_stat_latched_q;

  // Pending I/O interruption state (single subchannel status buffer)
  logic        pend_valid_q;
  logic [10:0] pend_addr_q;
  logic [63:0] pend_csw_q;

  // Registered CPU response outputs
  logic        cpu_done_q;
  logic [1:0]  cpu_cc_q;
  logic        cpu_store_csw_q;
  logic        cpu_csw_status_only_q;
  logic [63:0] cpu_csw_q;

  // Registered IPL completion pulses
  logic        ipl_done_q;
  logic        ipl_err_q;

  // Registered device command / halt pulses
  logic        io_cmd_valid_q;
  logic [7:0]  io_cmd_code_q;
  logic        io_halt_req_q;

  // Helper: extract big-endian byte from 32-bit word
  function automatic logic [7:0] pick_byte(input logic [31:0] w, input logic [1:0] off);
    case (off)
      2'd0: pick_byte = w[31:24];
      2'd1: pick_byte = w[23:16];
      2'd2: pick_byte = w[15:8];
      default: pick_byte = w[7:0];
    endcase
  endfunction

  // Helper: byte write-enable lane for big-endian byte offset
  function automatic logic [3:0] byte_wbe(input logic [1:0] off);
    case (off)
      2'd0: byte_wbe = 4'b1000;
      2'd1: byte_wbe = 4'b0100;
      2'd2: byte_wbe = 4'b0010;
      default: byte_wbe = 4'b0001;
    endcase
  endfunction

  // Active command classification
  logic is_write_cmd;
  logic is_rdbk_cmd;
  logic is_read_cmd;
  logic is_ctrl_cmd;
  assign is_write_cmd = (cmd_q[1:0] == 2'b01);
  assign is_rdbk_cmd  = (cmd_q[3:0] == 4'hC);
  assign is_read_cmd  = (cmd_q[1:0] == 2'b10) || (cmd_q[3:0] == 4'h4) || is_rdbk_cmd;
  assign is_ctrl_cmd  = (cmd_q[1:0] == 2'b11);

  // Combinational address selection for device presence/readiness queries
  assign io_dev_addr = (cstate == CH_IDLE && cpu_req)   ? cpu_io_addr :
                       (cstate == CH_IDLE && ipl_start) ? ipl_addr    :
                                                          dev_addr_q;

  // Combinational channel memory port & device byte-transfer handshakes
  logic xfer_need_write_byte;
  logic xfer_need_read_byte;
  logic data_addr_oob;

  assign data_addr_oob        = (data_addr_q >= MEM_SIZE_BYTES);
  assign xfer_need_write_byte = (cstate == CH_XFER) && (is_write_cmd || is_ctrl_cmd) &&
                                (count_q != 16'd0) && !dev_done_latched_q && !io_dev_done;
  assign xfer_need_read_byte  = (cstate == CH_XFER) && is_read_cmd &&
                                (count_q != 16'd0) && !eof_seen_q && !dev_done_latched_q;

  always_comb begin
    ch_mem_req      = 1'b0;
    ch_mem_addr     = 24'd0;
    ch_mem_we       = 1'b0;
    ch_mem_is_write = 1'b0;
    ch_mem_wdata    = 32'd0;
    ch_mem_wbe      = 4'b0000;
    ch_mem_key      = key_q;
    io_wr_valid     = 1'b0;
    io_wr_data      = 8'd0;
    io_rd_req       = 1'b0;

    case (cstate)
      CH_SIO_FETCH0, CH_FETCH0: begin
        ch_mem_req  = 1'b1;
        ch_mem_addr = ccw_addr_q;
      end
      CH_SIO_FETCH1, CH_FETCH1: begin
        ch_mem_req  = 1'b1;
        ch_mem_addr = ccw_addr_q + 24'd4;
      end
      CH_XFER: begin
        if (xfer_need_write_byte) begin
          ch_mem_req  = !data_addr_oob;
          ch_mem_addr = data_addr_q;
          if (!data_addr_oob && !ch_mem_prot_err) begin
            io_wr_valid = 1'b1;
            io_wr_data  = pick_byte(ch_mem_rdata, data_addr_q[1:0]);
          end
        end else if (xfer_need_read_byte) begin
          io_rd_req = 1'b1;
          if (io_rd_valid && ((flags_q & CCW_SKIP) == 8'd0)) begin
            ch_mem_req      = !data_addr_oob;
            ch_mem_addr     = data_addr_q;
            ch_mem_is_write = 1'b1;
            ch_mem_we       = !data_addr_oob && !ch_mem_prot_err;
            ch_mem_wdata    = {4{io_rd_data}};
            ch_mem_wbe      = byte_wbe(data_addr_q[1:0]);
          end
        end
      end
      default: ;
    endcase
  end

  // Helper: validate CCW fields during CH_SIO_FETCH1 / CH_FETCH1
  // (word0 was latched in cmd_q / data_addr_q; word1 is ch_mem_rdata)
  logic        ccw_is_tic;
  logic        ccw_cmd_bad;
  logic        ccw_flags_bad;
  logic        ccw_count_zero;
  logic [7:0]  w1_flags;
  logic [15:0] w1_count;

  assign w1_flags       = ch_mem_rdata[31:24];
  assign w1_count       = ch_mem_rdata[15:0];
  assign ccw_is_tic     = (cmd_q[3:0] == 4'h8);
  assign ccw_cmd_bad    = (cmd_q[3:0] == 4'h0);
  assign ccw_flags_bad  = (w1_flags[2:0] != 3'b000);
  assign ccw_count_zero = (w1_count == 16'd0);

  // Channel presence check (channels 0..6 valid; channel 7 not operational)
  logic tch_ch_present;
  always_comb begin
    if (cpu_io_addr[10:8] < 3'd7) begin
      tch_ch_present = io_chan_present[cpu_io_addr[10:8]];
    end else begin
      tch_ch_present = 1'b0;
    end
  end

  // True only when HIO terminates the currently active burst operation.
  logic hio_halts_active;
  assign hio_halts_active = cpu_req && (cpu_op == CHOP_HIO) &&
                            tch_ch_present && busy_q && (dev_addr_q == cpu_io_addr);

  // Main channel FSM
  always_ff @(posedge clk) begin
    if (!rst_n || sys_reset) begin
      cstate                <= CH_IDLE;
      busy_q                <= 1'b0;
      ipl_mode_q            <= 1'b0;
      dev_addr_q            <= 11'd0;
      dev_ready_q           <= 1'b0;
      key_q                 <= 4'd0;
      ccw_addr_q            <= 24'd0;
      cmd_q                 <= 8'd0;
      data_addr_q           <= 24'd0;
      flags_q               <= 8'd0;
      count_q               <= 16'd0;
      ch_stat_q             <= 8'd0;
      data_chain_q          <= 1'b0;
      tic_seen_q            <= 1'b0;
      ccw_is_tic_q          <= 1'b0;
      eof_seen_q            <= 1'b0;
      dev_done_latched_q    <= 1'b0;
      dev_stat_latched_q    <= 8'd0;
      pend_valid_q          <= 1'b0;
      pend_addr_q           <= 11'd0;
      pend_csw_q            <= 64'd0;
      cpu_done_q            <= 1'b0;
      cpu_cc_q              <= 2'd0;
      cpu_store_csw_q       <= 1'b0;
      cpu_csw_status_only_q <= 1'b0;
      cpu_csw_q             <= 64'd0;
      ipl_done_q            <= 1'b0;
      ipl_err_q             <= 1'b0;
      io_cmd_valid_q        <= 1'b0;
      io_cmd_code_q         <= 8'd0;
      io_halt_req_q         <= 1'b0;
    end else begin
      // Default single-cycle pulses
      cpu_done_q            <= 1'b0;
      cpu_store_csw_q       <= 1'b0;
      cpu_csw_status_only_q <= 1'b0;
      ipl_done_q            <= 1'b0;
      ipl_err_q             <= 1'b0;
      io_cmd_valid_q        <= 1'b0;
      io_halt_req_q         <= 1'b0;

      // Clear pending I/O interruption on CPU acknowledge
      if (io_int_ack) begin
        pend_valid_q <= 1'b0;
        ch_stat_q    <= ch_stat_q & ~CS_PCI;
      end

      // Handle TCH, TIO, HIO, and busy-state SIO concurrently with channel DMA
      // so CPU I/O instructions never hang or drop a byte transfer (A22-6821-7 pp. 92-98).
      if (cpu_req && (cpu_op == CHOP_TCH)) begin
        cpu_done_q <= 1'b1;
        if (!tch_ch_present) begin
          cpu_cc_q <= 2'd3; // channel not operational
        end else if (busy_q && (dev_addr_q[10:8] == cpu_io_addr[10:8])) begin
          cpu_cc_q <= 2'd2; // operating in burst mode
        end else if (pend_valid_q && (pend_addr_q[10:8] == cpu_io_addr[10:8])) begin
          cpu_cc_q <= 2'd1; // interruption pending in channel
        end else begin
          cpu_cc_q <= 2'd0; // channel available
        end
      end else if (cpu_req && (cpu_op == CHOP_TIO)) begin
        cpu_done_q <= 1'b1;
        if (!tch_ch_present) begin
          cpu_cc_q <= 2'd3; // uninstalled channel -> not operational
        end else if (busy_q) begin
          cpu_cc_q <= 2'd2; // channel working -> busy
        end else if (pend_valid_q && (pend_addr_q == cpu_io_addr)) begin
          cpu_cc_q              <= 2'd1; // full CSW stored
          cpu_store_csw_q       <= 1'b1;
          cpu_csw_status_only_q <= 1'b0;
          cpu_csw_q             <= pend_csw_q;
          pend_valid_q          <= 1'b0;
        end else if (pend_valid_q && (pend_addr_q[10:8] == cpu_io_addr[10:8])) begin
          cpu_cc_q <= 2'd2; // interruption pending for another device on channel
        end else if (!io_dev_present) begin
          cpu_cc_q <= 2'd3; // not operational
        end else if (!io_dev_ready) begin
          cpu_cc_q              <= 2'd1; // unit check (intervention required)
          cpu_store_csw_q       <= 1'b1;
          cpu_csw_status_only_q <= 1'b0;
          cpu_csw_q             <= {4'd0, 4'd0, 24'd0, US_UC, 8'h00, 16'd0};
        end else begin
          cpu_cc_q <= 2'd0; // available
        end
      end else if (cpu_req && (cpu_op == CHOP_HIO)) begin
        cpu_done_q <= 1'b1;
        if (!tch_ch_present) begin
          cpu_cc_q <= 2'd3; // uninstalled channel -> not operational
        end else if (busy_q) begin
          if (dev_addr_q == cpu_io_addr) begin
            // A22-6821-7 pp. 92, 97, 110: HIO during burst returns CC 2,
            // terminates the operation, and queues an interruption with residual count.
            io_halt_req_q <= 1'b1;
            busy_q        <= 1'b0;
            ipl_mode_q    <= 1'b0;
            cstate        <= CH_IDLE;
            cpu_cc_q      <= 2'd2;
            pend_valid_q  <= 1'b1;
            pend_addr_q   <= dev_addr_q;
            pend_csw_q    <= {key_q, 4'd0, ccw_addr_q + 24'd8,
                              US_CE | US_DE, ch_stat_q, count_q};
          end else begin
            // Channel busy on another device: CC 2, active transfer undisturbed.
            cpu_cc_q <= 2'd2;
          end
        end else if (!io_dev_present) begin
          cpu_cc_q <= 2'd3; // not operational
        end else if (pend_valid_q && (pend_addr_q == cpu_io_addr)) begin
          cpu_cc_q <= 2'd0; // interruption pending in subchannel
        end else begin
          // Idle device: CC 1 with CSW status field stored as zero (pp. 92, 97, 119).
          cpu_cc_q              <= 2'd1;
          cpu_store_csw_q       <= 1'b1;
          cpu_csw_status_only_q <= 1'b1;
          cpu_csw_q             <= 64'd0;
        end
      end else if (cpu_req && (cpu_op == CHOP_SIO) && (cstate != CH_IDLE)) begin
        // SIO while channel is working: CC 3 if channel absent, else CC 2 (p. 92).
        cpu_done_q <= 1'b1;
        cpu_cc_q   <= !tch_ch_present ? 2'd3 : 2'd2;
      end

      // Always advance the channel FSM unless HIO halted the active operation.
      if (!hio_halts_active) begin
        case (cstate)
          CH_IDLE: begin
            if (ipl_start) begin
              // Standalone IPL (A22-6821-7 p. 123): implicit READ 24 bytes into 0x000000
              // with CC | SLI flags (0x60), key 0.
              if (!io_dev_present || !io_dev_ready) begin
                ipl_done_q <= 1'b1;
                ipl_err_q  <= 1'b1;
              end else begin
                busy_q             <= 1'b1;
                ipl_mode_q         <= 1'b1;
                dev_addr_q         <= ipl_addr;
                key_q              <= 4'd0;
                ccw_addr_q         <= 24'h00_0000;
                cmd_q              <= 8'h02; // READ
                data_addr_q        <= 24'h00_0000;
                flags_q            <= CCW_CC | CCW_SLI;
                count_q            <= 16'd24;
                ch_stat_q          <= 8'd0;
                data_chain_q       <= 1'b0;
                tic_seen_q         <= 1'b0;
                ccw_is_tic_q       <= 1'b0;
                eof_seen_q         <= 1'b0;
                dev_done_latched_q <= 1'b0;
                dev_stat_latched_q <= 8'd0;
                io_cmd_valid_q     <= 1'b1;
                io_cmd_code_q      <= 8'h02;
                cstate             <= CH_XFER;
              end
            end else if (cpu_req && (cpu_op == CHOP_SIO)) begin
              if (!tch_ch_present || !io_dev_present) begin
                cpu_done_q <= 1'b1;
                cpu_cc_q   <= 2'd3; // not operational
              end else if (busy_q || pend_valid_q) begin
                // Pending interruption in channel/subchannel: CC 2, preserve slot (p. 92).
                cpu_done_q <= 1'b1;
                cpu_cc_q   <= 2'd2;
              end else if (cpu_caw[27:24] != 4'd0 || cpu_caw[2:0] != 3'd0 ||
                           cpu_caw[23:0] >= MEM_SIZE_BYTES) begin
                cpu_done_q            <= 1'b1;
                cpu_cc_q              <= 2'd1;
                cpu_store_csw_q       <= 1'b1;
                cpu_csw_status_only_q <= 1'b1;
                cpu_csw_q             <= {cpu_caw[31:28], 4'd0, 24'd0, 8'h00, CS_PROG, 16'd0};
              end else begin
                // Latch readiness and fetch first CCW (Sense is allowed when not ready).
                dev_addr_q   <= cpu_io_addr;
                dev_ready_q  <= io_dev_ready;
                key_q        <= cpu_caw[31:28];
                ccw_addr_q   <= cpu_caw[23:0];
                ipl_mode_q   <= 1'b0;
                data_chain_q <= 1'b0;
                tic_seen_q   <= 1'b0;
                ccw_is_tic_q <= 1'b0;
                ch_stat_q    <= 8'd0;
                cstate       <= CH_SIO_FETCH0;
              end
            end
          end

          CH_SIO_FETCH0: begin
            if (ch_mem_prot_err) begin
              // CCW fetch protection check (A22-6821-7 pp. 93, 107).
              cpu_done_q            <= 1'b1;
              cpu_cc_q              <= 2'd1;
              cpu_store_csw_q       <= 1'b1;
              cpu_csw_status_only_q <= 1'b1;
              cpu_csw_q             <= {key_q, 4'd0, 24'd0, 8'h00, CS_PROT, 16'd0};
              cstate                <= CH_IDLE;
            end else begin
              cmd_q       <= ch_mem_rdata[31:24];
              data_addr_q <= ch_mem_rdata[23:0];
              cstate      <= CH_SIO_FETCH1;
            end
          end

          CH_SIO_FETCH1: begin
            if (ch_mem_prot_err) begin
              cpu_done_q            <= 1'b1;
              cpu_cc_q              <= 2'd1;
              cpu_store_csw_q       <= 1'b1;
              cpu_csw_status_only_q <= 1'b1;
              cpu_csw_q             <= {key_q, 4'd0, 24'd0, 8'h00, CS_PROT, 16'd0};
              cstate                <= CH_IDLE;
            end else if (ccw_is_tic || ccw_cmd_bad || ccw_flags_bad || ccw_count_zero) begin
              // First CCW cannot be TIC, invalid command, zero count, or have reserved flags.
              cpu_done_q            <= 1'b1;
              cpu_cc_q              <= 2'd1;
              cpu_store_csw_q       <= 1'b1;
              cpu_csw_status_only_q <= 1'b1;
              cpu_csw_q             <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00, CS_PROG, 16'd0};
              cstate                <= CH_IDLE;
            end else if (!dev_ready_q && (cmd_q[3:0] != 4'h4)) begin
              // Not ready: reject non-Sense commands with Unit Check (2821 p. 23).
              cpu_done_q            <= 1'b1;
              cpu_cc_q              <= 2'd1;
              cpu_store_csw_q       <= 1'b1;
              cpu_csw_status_only_q <= 1'b1;
              cpu_csw_q             <= {key_q, 4'd0, 24'd0, US_UC, 8'h00, 16'd0};
              cstate                <= CH_IDLE;
            end else begin
              flags_q            <= w1_flags;
              count_q            <= w1_count;
              ch_stat_q          <= ((w1_flags & CCW_PCI) != 8'd0) ? CS_PCI : 8'h00;
              if ((w1_flags & CCW_PCI) != 8'd0) begin
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00, CS_PCI, w1_count};
              end
              busy_q             <= 1'b1;
              eof_seen_q         <= 1'b0;
              dev_done_latched_q <= 1'b0;
              dev_stat_latched_q <= 8'd0;
              cpu_done_q         <= 1'b1;
              cpu_cc_q           <= 2'd0; // I/O initiated
              io_cmd_valid_q     <= 1'b1;
              io_cmd_code_q      <= cmd_q;
              cstate             <= CH_XFER;
            end
          end

          CH_FETCH0: begin
            if (ccw_addr_q[2:0] != 3'd0 || ccw_addr_q >= MEM_SIZE_BYTES || ch_mem_prot_err) begin
              // Program/protection check on chained CCW fetch; halt device if data-chaining.
              busy_q <= 1'b0;
              if (data_chain_q) begin
                io_halt_req_q <= 1'b1;
              end
              cstate <= CH_IDLE;
              if (ipl_mode_q) begin
                ipl_done_q <= 1'b1;
                ipl_err_q  <= 1'b1;
              end else begin
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00,
                                 ch_stat_q | (ch_mem_prot_err ? CS_PROT : CS_PROG), 16'd0};
              end
            end else begin
              // During data chaining, preserve original command even across a TIC.
              ccw_is_tic_q <= (ch_mem_rdata[27:24] == 4'h8);
              if (!data_chain_q) begin
                cmd_q <= ch_mem_rdata[31:24];
              end
              data_addr_q <= ch_mem_rdata[23:0];
              cstate      <= CH_FETCH1;
            end
          end

          CH_FETCH1: begin
            if (ch_mem_prot_err) begin
              busy_q <= 1'b0;
              if (data_chain_q) begin
                io_halt_req_q <= 1'b1;
              end
              cstate <= CH_IDLE;
              if (ipl_mode_q) begin
                ipl_done_q <= 1'b1;
                ipl_err_q  <= 1'b1;
              end else begin
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00, ch_stat_q | CS_PROT, 16'd0};
              end
            end else if (ccw_is_tic_q) begin
              if (tic_seen_q || data_addr_q[2:0] != 3'd0 || data_addr_q >= MEM_SIZE_BYTES) begin
                busy_q <= 1'b0;
                if (data_chain_q) begin
                  io_halt_req_q <= 1'b1;
                end
                cstate <= CH_IDLE;
                if (ipl_mode_q) begin
                  ipl_done_q <= 1'b1;
                  ipl_err_q  <= 1'b1;
                end else begin
                  pend_valid_q <= 1'b1;
                  pend_addr_q  <= dev_addr_q;
                  pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00, ch_stat_q | CS_PROG, 16'd0};
                end
              end else begin
                tic_seen_q <= 1'b1;
                ccw_addr_q <= data_addr_q;
                cstate     <= CH_FETCH0;
              end
            end else if ((!data_chain_q && ccw_cmd_bad) || ccw_flags_bad || ccw_count_zero) begin
              busy_q <= 1'b0;
              if (data_chain_q) begin
                io_halt_req_q <= 1'b1;
              end
              cstate <= CH_IDLE;
              if (ipl_mode_q) begin
                ipl_done_q <= 1'b1;
                ipl_err_q  <= 1'b1;
              end else begin
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00, ch_stat_q | CS_PROG, 16'd0};
              end
            end else begin
              flags_q    <= w1_flags;
              count_q    <= w1_count;
              tic_seen_q <= 1'b0;
              if ((w1_flags & CCW_PCI) != 8'd0) begin
                ch_stat_q    <= ch_stat_q | CS_PCI;
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, 8'h00, CS_PCI, w1_count};
              end
              if (!data_chain_q) begin
                eof_seen_q         <= 1'b0;
                dev_done_latched_q <= 1'b0;
                dev_stat_latched_q <= 8'd0;
                io_cmd_valid_q     <= 1'b1;
                io_cmd_code_q      <= cmd_q;
              end
              cstate <= CH_XFER;
            end
          end

          CH_XFER: begin
            // Latch device completion if it arrives while we are still active
            if (io_dev_done && !dev_done_latched_q) begin
              dev_done_latched_q <= 1'b1;
              dev_stat_latched_q <= io_dev_status;
            end

            // Check storage range / protection fault during active byte transfer
            if (xfer_need_write_byte && (data_addr_oob || ch_mem_prot_err)) begin
              busy_q        <= 1'b0;
              io_halt_req_q <= 1'b1;
              cstate        <= CH_IDLE;
              if (ipl_mode_q) begin
                ipl_done_q <= 1'b1;
                ipl_err_q  <= 1'b1;
              end else begin
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, US_CE | US_DE,
                                 ch_stat_q | (data_addr_oob ? CS_PROG : CS_PROT), count_q};
              end
            end else if (xfer_need_read_byte && io_rd_valid && ((flags_q & CCW_SKIP) == 8'd0) &&
                         (data_addr_oob || ch_mem_prot_err)) begin
              busy_q        <= 1'b0;
              io_halt_req_q <= 1'b1;
              cstate        <= CH_IDLE;
              if (ipl_mode_q) begin
                ipl_done_q <= 1'b1;
                ipl_err_q  <= 1'b1;
              end else begin
                pend_valid_q <= 1'b1;
                pend_addr_q  <= dev_addr_q;
                pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, US_CE | US_DE,
                                 ch_stat_q | (data_addr_oob ? CS_PROG : CS_PROT), count_q};
              end
            end else if (xfer_need_write_byte && io_wr_ready) begin
              data_addr_q <= data_addr_q + 24'd1;
              count_q     <= count_q - 16'd1;
            end else if (xfer_need_read_byte && io_rd_valid) begin
              data_addr_q <= is_rdbk_cmd ? (data_addr_q - 24'd1) : (data_addr_q + 24'd1);
              count_q     <= count_q - 16'd1;
            end else if (xfer_need_read_byte && io_rd_eof) begin
              eof_seen_q <= 1'b1;
            end else if (count_q == 16'd0 && ((flags_q & CCW_CD) != 8'd0) &&
                         !dev_done_latched_q && !io_dev_done) begin
              // Data chaining: fetch next CCW and continue transfer
              data_chain_q <= 1'b1;
              tic_seen_q   <= 1'b0;
              ccw_addr_q   <= ccw_addr_q + 24'd8;
              cstate       <= CH_FETCH0;
            end else if (count_q == 16'd0 && ((flags_q & CCW_CD) == 8'd0) &&
                         is_read_cmd && io_rd_valid && !io_rd_eof &&
                         !dev_done_latched_q && !io_dev_done) begin
              if ((flags_q & CCW_SLI) == 8'd0) begin
                ch_stat_q <= ch_stat_q | CS_IL;
              end
            end else if (dev_done_latched_q || io_dev_done) begin
              // Device finished command
              logic [7:0] ustat;
              logic [7:0] cstat;
              logic       il_flag;
              logic       do_chain;
              ustat   = dev_done_latched_q ? dev_stat_latched_q : io_dev_status;
              // A22-6821-7 p. 105: SLI is ignored when CD (data chaining) is set.
              il_flag = (count_q != 16'd0) &&
                        (((flags_q & CCW_SLI) == 8'd0) || ((flags_q & CCW_CD) != 8'd0)) &&
                        (is_read_cmd || is_write_cmd);
              cstat   = ch_stat_q | (il_flag ? CS_IL : 8'h00);
              do_chain = ((flags_q & CCW_CC) != 8'd0) &&
                         ((ustat & (US_UC | US_UE)) == 8'd0) &&
                         ((cstat & ~CS_PCI) == 8'd0) &&
                         ((ustat & US_DE) != 8'd0);
              if (do_chain) begin
                data_chain_q <= 1'b0;
                tic_seen_q   <= 1'b0;
                ch_stat_q    <= ch_stat_q & CS_PCI;
                ccw_addr_q   <= ccw_addr_q + ((ustat & US_SM) != 8'd0 ? 24'd16 : 24'd8);
                cstate       <= CH_FETCH0;
              end else begin
                busy_q <= 1'b0;
                cstate <= CH_IDLE;
                if (ipl_mode_q) begin
                  ipl_done_q <= 1'b1;
                  ipl_err_q  <= ((ustat & (US_UC | US_UE)) != 8'd0) ||
                                ((cstat & ~(CS_IL | CS_PCI)) != 8'd0);
                end else begin
                  pend_valid_q <= 1'b1;
                  pend_addr_q  <= dev_addr_q;
                  pend_csw_q   <= {key_q, 4'd0, ccw_addr_q + 24'd8, ustat, cstat, count_q};
                end
              end
            end
          end

          default: cstate <= CH_IDLE;
        endcase
      end
    end
  end

  assign cpu_done            = cpu_done_q;
  assign cpu_cc              = cpu_cc_q;
  assign cpu_store_csw       = cpu_store_csw_q;
  assign cpu_csw_status_only = cpu_csw_status_only_q;
  assign cpu_csw             = cpu_csw_q;
  assign ipl_done            = ipl_done_q;
  assign ipl_err             = ipl_err_q;
  assign io_int_pending      = pend_valid_q;
  assign io_int_addr         = pend_addr_q;
  assign io_int_csw          = pend_csw_q;
  assign io_cmd_valid        = io_cmd_valid_q;
  assign io_cmd_code         = io_cmd_code_q;
  assign io_halt_req         = io_halt_req_q;
  assign busy                = busy_q;

endmodule

`endif
