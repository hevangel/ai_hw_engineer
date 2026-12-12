`timescale 1ns/1ps
// DC11 asynchronous line interfaces, 8 lines at 174000-174077, vectors
// 300-374 (receiver 300+010*n, transmitter 304+010*n), BR4. First Edition
// UNIX addresses its dial-up lines here. Register behaviour follows SIMH
// pdp11_dc.c with no line connected (SIMH "set dci en", not attached): no
// carrier and no input ever arrive, and a character written to a
// transmitter completes after 100 counts (SERIAL_OUT_WAIT) and is dropped.
//
// ASSUMPTION A15: the lines have no terminals; the modem-control paths
// that need a connection (ring, carrier) are never exercised.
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
    input  logic        dco_ack_i
);
  localparam logic [15:0] DCI_RD = 16'o173777, DCI_WR = 16'o003533,
                          DCO_RD = 16'o100737, DCO_WR = 16'o000535;
  localparam logic [15:0] DCI_ALLERR = 16'o070000, DCI_ERR = 16'o100000;

  logic [15:0] dci_csr [8];
  logic [7:0]  dci_buf [8];
  logic [15:0] dco_csr [8];
  logic [7:0]  dco_buf [8];
  logic [7:0]  dci_ireq, dco_ireq, dco_busy;
  logic [31:0] dco_due [8];
  logic [31:0] now_q;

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
    end else begin
      now_q <= now_q + {31'd0, count_i};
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
        end
      end
      if (rd_i && hit_o && rsel == 2'd0)
        dci_csr[ln] <= dci_csr[ln] & ~(16'o200 | DCI_ALLERR | DCI_ERR);
      if (rd_i && hit_o && rsel == 2'd1) dci_ireq[ln] <= 1'b0;
      if (we_i && hit_o) begin
        unique case (rsel)
          2'd0: begin
            logic [15:0] d;
            d = merge(dci_csr[ln], wdata_i, byte_i, addr_i[0]);
            if (!d[6]) dci_ireq[ln] <= 1'b0;
            else if (dci_csr[ln][7] && !dci_csr[ln][6]) dci_ireq[ln] <= 1'b1;
            // Clearing DTR with no connection clears carrier and ring.
            if (!d[0] && dci_csr[ln][0])
              dci_csr[ln] <= ((dci_csr[ln] & ~16'o020004) & ~DCI_WR) | (d & DCI_WR);
            else dci_csr[ln] <= (dci_csr[ln] & ~DCI_WR) | (d & DCI_WR);
            if (!d[0] && dci_csr[ln][0]) dco_csr[ln] <= dco_csr[ln] & ~16'o000002;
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
