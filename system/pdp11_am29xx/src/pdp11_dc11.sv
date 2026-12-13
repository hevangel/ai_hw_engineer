`timescale 1ns/1ps
// DC11 asynchronous line interfaces, 8 lines at 174000-174077, vectors
// 300-374 (receiver 300+010*n, transmitter 304+010*n), BR4. First Edition
// UNIX addresses its dial-up lines here. Register behaviour follows SIMH
// pdp11_dc.c with modem control (its default):
//   * A terminal connects or disconnects on conn_i. Connecting rings the
//     line (RNG), or raises carrier (CDT, CCH) if the program already set
//     DTR; setting DTR on a ringing line answers it. Clearing DTR hangs
//     the line up (hup_stb_o; the host then drops conn_i).
//   * A received character (rx_stb_i) sets DONE, or OVR if DONE was still
//     set; PAR reports odd parity of the received byte. The terminal side
//     supplies the parity bit (SIMH's default terminal sends even parity).
//   * A character written to a transmitter completes 100 counts later
//     (SERIAL_OUT_WAIT) and goes out on tx_stb_o if the line is connected.
//
// ASSUMPTION A15: host-side terminals are always ready to accept output
// (SIMH's transmit flow control never stalls a line), and characters
// arrive at a pace the host chooses, not on SIMH's polling schedule.
`ifndef PDP11_DC11_SV
`define PDP11_DC11_SV

module pdp11_dc11 (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        bus_reset_i,
    input  logic [15:0] addr_i,
    input  logic        rd_i,
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i,
    output logic [15:0] rdata_o,
    output logic        hit_o,
    input  logic        count_i,
    output logic        dci_req_o,
    output logic        dco_req_o,
    output logic [7:0]  dci_vec_o,
    output logic [7:0]  dco_vec_o,
    input  logic        dci_ack_i,
    input  logic        dco_ack_i,
    // Host side: terminals on the lines.
    input  logic [7:0]  conn_i,          // terminal connected, per line
    input  logic        rx_stb_i,        // character from a terminal
    input  logic [2:0]  rx_line_i,
    input  logic [7:0]  rx_data_i,
    output logic [7:0]  tx_stb_o,        // character to a terminal, per line
    output logic [63:0] tx_data_o,       // line n in [8n+7:8n]
    output logic        hup_stb_o,       // the program hung a line up
    output logic [2:0]  hup_line_o
);
  localparam logic [15:0] DCI_RD = 16'o173777, DCI_WR = 16'o003533,
                          DCO_RD = 16'o100737, DCO_WR = 16'o000535;
  localparam logic [15:0] DCI_ALLERR = 16'o070000, DCI_ERR = 16'o100000;
  localparam logic [15:0] DCI_DTR = 16'o000001, DCI_CDT = 16'o000004, DCI_PAR = 16'o000040,
                          DCI_OVR = 16'o010000, DCI_RNG = 16'o020000, DCI_CCH = 16'o040000,
                          DCO_CTS = 16'o000002;

  logic [15:0] dci_csr [8];
  logic [7:0]  dci_buf [8];
  logic [15:0] dco_csr [8];
  logic [7:0]  dco_buf [8];
  logic [7:0]  dci_ireq, dco_ireq, dco_busy;
  logic [31:0] dco_due [8];
  logic [31:0] now_q;
  logic [7:0]  conn_q;
  // Host events wait while the processor accesses the unit, so they never
  // update a register in the same cycle as a processor read or write.
  logic        rxp_q;
  logic [2:0]  rxp_line_q;
  logic [7:0]  rxp_data_q;
  wire         cpu_acc = (rd_i || we_i) && hit_o;

  assign hit_o = (addr_i[15:6] == 10'(16'o174000 >> 6));
  wire [2:0] ln = addr_i[5:3];
  wire [1:0] rsel = addr_i[2:1];

  logic [15:0] dci_csr_rd;
  always_comb begin
    dci_csr_rd = dci_csr[ln];
    if ((dci_csr_rd & DCI_ALLERR) != 16'd0) dci_csr_rd |= DCI_ERR;
    else dci_csr_rd &= ~DCI_ERR;
    unique case (rsel)
      2'd0: rdata_o = dci_csr_rd & DCI_RD;
      2'd1: rdata_o = {8'd0, dci_buf[ln]};
      2'd2: rdata_o = dco_csr[ln] & DCO_RD;
      default: rdata_o = {8'd0, dco_buf[ln]};
    endcase
  end

  // Lowest line first (SIMH dci_iack/dco_iack).
  always_comb begin
    dci_vec_o = 8'o300; dco_vec_o = 8'o304;
    for (int i = 7; i >= 0; i--) begin
      if (dci_ireq[i]) dci_vec_o = 8'o300 + 8'(i * 8);
      if (dco_ireq[i]) dco_vec_o = 8'o304 + 8'(i * 8);
    end
  end
  assign dci_req_o = (dci_ireq != 8'd0);
  assign dco_req_o = (dco_ireq != 8'd0);

  function automatic logic [15:0] merge(input logic [15:0] old, input logic [15:0] d,
                                        input logic bw, input logic odd);
    if (!bw) merge = d;
    else if (odd) merge = {d[7:0], old[7:0]};
    else merge = {old[15:8], d[7:0]};
  endfunction

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      for (int i = 0; i < 8; i++) begin
        dci_csr[i] <= 16'd0; dci_buf[i] <= 8'd0; dco_csr[i] <= 16'o200;
        dco_buf[i] <= 8'd0; dco_due[i] <= 32'd0;
      end
      dci_ireq <= 8'd0; dco_ireq <= 8'd0; dco_busy <= 8'd0; now_q <= 32'd0;
      conn_q <= 8'd0; tx_stb_o <= 8'd0; tx_data_o <= 64'd0;
      rxp_q <= 1'b0; rxp_line_q <= 3'd0; rxp_data_q <= 8'd0;
      hup_stb_o <= 1'b0; hup_line_o <= 3'd0;
    end else begin
      now_q <= now_q + {31'd0, count_i};
      tx_stb_o <= 8'd0;
      hup_stb_o <= 1'b0;
      if (rx_stb_i) begin
        rxp_q <= 1'b1; rxp_line_q <= rx_line_i; rxp_data_q <= rx_data_i;
      end
      if (!cpu_acc) conn_q <= conn_i;
      // Terminal connects and disconnects (SIMH dci_svc, modem control).
      for (int i = 0; i < 8; i++) begin
        if (!cpu_acc && conn_i[i] && !conn_q[i]) begin
          if ((dci_csr[i] & DCI_DTR) != 16'd0) dci_csr[i] <= dci_csr[i] | DCI_CDT | DCI_CCH | DCI_ERR;
          else dci_csr[i] <= dci_csr[i] | DCI_RNG | DCI_ERR;
          if (dci_csr[i][6]) dci_ireq[i] <= 1'b1;
        end else if (!cpu_acc && !conn_i[i] && conn_q[i]) begin
          if (dci_csr[i][2]) begin
            dci_csr[i] <= (dci_csr[i] | DCI_CCH | DCI_ERR) & ~(DCI_CDT | DCI_RNG);
            if (dci_csr[i][6]) dci_ireq[i] <= 1'b1;
          end else dci_csr[i] <= dci_csr[i] & ~(DCI_CDT | DCI_RNG);
          dco_csr[i] <= dco_csr[i] & ~DCO_CTS;
        end
      end
      // A received character.
      if (rxp_q && !cpu_acc && !rx_stb_i) begin
        rxp_q <= 1'b0;
        if (conn_i[rxp_line_q]) begin
          logic [15:0] c;
          c = dci_csr[rxp_line_q];
          c = c[7] ? (c | DCI_OVR) : (c | 16'o200);
          c = (^rxp_data_q) ? (c | DCI_PAR) : (c & ~DCI_PAR);
          dci_csr[rxp_line_q] <= c;
          dci_buf[rxp_line_q] <= rxp_data_q;
          if (c[6]) dci_ireq[rxp_line_q] <= 1'b1;
        end
      end
      if (dci_ack_i) begin
        logic done;
        done = 1'b0;
        for (int i = 0; i < 8; i++) if (!done && dci_ireq[i]) begin
          dci_ireq[i] <= 1'b0; done = 1'b1;
        end
      end
      if (dco_ack_i) begin
        logic done;
        done = 1'b0;
        for (int i = 0; i < 8; i++) if (!done && dco_ireq[i]) begin
          dco_ireq[i] <= 1'b0; done = 1'b1;
        end
      end
      // Transmitter completion (SIMH dco_svc with no connection).
      for (int i = 0; i < 8; i++) begin
        if (dco_busy[i] && now_q >= dco_due[i]) begin
          dco_busy[i] <= 1'b0;
          dco_csr[i] <= dco_csr[i] | 16'o200;
          if (dco_csr[i][6]) dco_ireq[i] <= 1'b1;
          if (conn_i[i]) begin
            tx_stb_o[i] <= 1'b1;
            tx_data_o[i*8 +: 8] <= dco_buf[i];
          end
        end
      end
      if (rd_i && hit_o && rsel == 2'd0)
        dci_csr[ln] <= dci_csr[ln] & ~(16'o200 | DCI_ALLERR | DCI_ERR);
      if (rd_i && hit_o && rsel == 2'd1) dci_ireq[ln] <= 1'b0;
      if (we_i && hit_o) begin
        unique case (rsel)
          2'd0: begin
            logic [15:0] d, c;
            d = merge(dci_csr[ln], wdata_i, byte_i, addr_i[0]);
            c = dci_csr[ln];
            if (!d[6]) dci_ireq[ln] <= 1'b0;
            else if (c[7] && !c[6]) dci_ireq[ln] <= 1'b1;
            if (d[0] && !c[0]) begin                  // setting DTR
              if (conn_i[ln]) begin                   // answer the ringing line
                c = (c & ~DCI_RNG) | DCI_CDT | DCI_CCH | DCI_ERR;
                dco_csr[ln] <= dco_csr[ln] | DCO_CTS;
                if (d[6]) dci_ireq[ln] <= 1'b1;
              end
            end else if (!d[0] && c[0]) begin         // clearing DTR: hang up
              if (conn_i[ln]) begin
                hup_stb_o <= 1'b1;
                hup_line_o <= ln;
                if (c[2]) begin
                  c = c | DCI_CCH | DCI_ERR;
                  if (d[6]) dci_ireq[ln] <= 1'b1;
                end
              end
              c = c & ~(DCI_CDT | DCI_RNG);
              dco_csr[ln] <= dco_csr[ln] & ~DCO_CTS;
            end
            dci_csr[ln] <= (c & ~DCI_WR) | (d & DCI_WR);
          end
          2'd1: ;
          2'd2: begin
            logic [15:0] d;
            d = merge(dco_csr[ln], wdata_i, byte_i, addr_i[0]);
            if (!d[6]) dco_ireq[ln] <= 1'b0;
            else if (dco_csr[ln][7] && !dco_csr[ln][6]) dco_ireq[ln] <= 1'b1;
            dco_csr[ln] <= (dco_csr[ln] & ~DCO_WR) | (d & DCO_WR);
          end
          default: begin
            if (!(byte_i && addr_i[0])) dco_buf[ln] <= wdata_i[7:0];
            dco_csr[ln] <= dco_csr[ln] & ~16'o200;
            dco_ireq[ln] <= 1'b0;
            // SIMH sim_activate leaves an output already in progress alone.
            dco_busy[ln] <= 1'b1;
            if (!dco_busy[ln]) dco_due[ln] <= now_q + 32'd100;
          end
        endcase
      end
      if (bus_reset_i) begin
        for (int i = 0; i < 8; i++) begin
          dci_csr[i] <= 16'd0; dci_buf[i] <= 8'd0; dco_csr[i] <= 16'o200;
          dco_buf[i] <= 8'd0;
        end
        dci_ireq <= 8'd0; dco_ireq <= 8'd0; dco_busy <= 8'd0;
      end
    end
  end
endmodule

`endif
