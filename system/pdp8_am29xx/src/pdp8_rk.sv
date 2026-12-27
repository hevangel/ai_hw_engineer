// RK8E / RK05 disk controller (device 074) with direct memory access.
//
//   DSKP 6741  skip on done or error     DCLR 6742  clear (AC<10:11> selects)
//   DLAG 6743  load disk address, go     DLCA 6744  load current address
//   DRST 6745  read status               DLDC 6746  load command
//   DMAN 6747  maintenance (no-op)
//
// Register layout, status bits, error handling and the half-sector and
// field-wrap rules follow SIMH PDP8/pdp8_rk.c.  Seeks complete at once and a
// transfer moves one word per clock through the core's DMA ports (a cycle
// steal that is not arbitrated against the CPU; the model is atomic like
// SIMH).  Only field 0 is addressable on this 4K machine, so a transfer with
// a non-zero memory-extension field completes without moving data.
// The medium sits behind a word port: address {drive, da13, word}.
`timescale 1ns/1ps
module pdp8_rk (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [11:0] ir_i,
    input  logic [1:0]  iot_ph_i,
    input  logic [11:0] y_i,
    output logic [11:0] iot_data_o,
    output logic        iot_data_we_o,
    output logic        iot_clr_ac_o,
    output logic        iot_skip_o,
    output logic        int_req_o,
    input  logic [3:0]  att_i,
    // DMA to core memory
    output logic        dma_we_o,
    output logic [11:0] dma_waddr_o,
    output logic [11:0] dma_wdata_o,
    output logic        dma_re_o,
    output logic [11:0] dma_raddr_o,
    input  logic [11:0] dma_rdata_i,
    // disk medium
    output logic        media_rd_o,
    output logic        media_wr_o,
    output logic [22:0] media_addr_o,
    output logic [15:0] media_wdata_o,
    input  logic [15:0] media_rdata_i
);
  localparam [11:0] S_DONE=12'o4000, S_HMOV=12'o2000, S_NRDY=12'o0200, S_BUSY=12'o0100,
                    S_WLK=12'o0020, S_STAT=12'o0002;
  localparam [11:0] S_ERR = 12'o0177;
  localparam [2:0]  F_READ=0, F_RALL=1, F_WLK=2, F_SEEK=3, F_WRITE=4, F_WALL=5;

  wire sel = (ir_i[8:3] == 6'o74);
  wire [2:0] pulse = ir_i[2:0];

  logic [11:0] cmd, ma, da, sta;
  logic        busy;
  logic [3:0]  swlk;
  logic        skip_q;
  logic [11:0] latch;

  wire [1:0] drive = cmd[2:1];
  wire [2:0] func  = cmd[11:9];

  assign int_req_o = ((sta & (S_DONE | S_ERR)) != 0) && cmd[8];

  assign iot_skip_o   = (iot_ph_i == 2'd2) && sel && skip_q;
  assign iot_clr_ac_o = (iot_ph_i == 2'd1) && sel && pulse == 3'o5;
  assign iot_data_we_o = (iot_ph_i == 2'd2) && sel && pulse == 3'o5;
  assign iot_data_o   = latch;

  // ---- transfer engine
  logic        xrun, xphase, xwrite, xhalf, xnodata;
  logic [8:0]  xi;
  logic [11:0] xma;           // starting memory address
  logic [12:0] xda;           // disk address {cyhi, da}
  logic [1:0]  xdrv;
  logic [8:0]  xcount;
  wire  [11:0] mem_addr = xma + xi[11:0];
  wire  [8:0]  xtotal = (xwrite && xhalf) ? 9'd256 : xcount;
  wire         xfill  = xnodata || xi >= xcount;

  assign media_addr_o  = {xdrv, xda, xi[7:0]};
  assign media_rd_o    = xrun && !xwrite && xi < xcount;
  assign dma_we_o      = xrun && !xwrite && !xnodata && xi < xcount;
  assign dma_waddr_o   = mem_addr;
  assign dma_wdata_o   = media_rdata_i[11:0];
  assign dma_re_o      = xrun && xwrite && !xfill && !xphase;
  assign dma_raddr_o   = mem_addr;
  assign media_wr_o    = xrun && xwrite && (xfill ? 1'b1 : xphase);
  assign media_wdata_o = xfill ? 16'd0 : {4'd0, dma_rdata_i};

  task automatic xfinish();
    xrun <= 0; busy <= 0;
    sta  <= sta | S_DONE;
    ma   <= (ma + xcount) & 12'hfff;
  endtask

  task automatic go(input [2:0] f, input [7:0] cyl, input [11:0] dav);
    logic [2:0] ff;
    ff = (f == F_RALL) ? F_READ : (f == F_WALL) ? F_WRITE : f;
    if (!att_i[drive]) sta <= sta | S_DONE | S_NRDY | S_STAT;
    else if (cyl >= 8'd203) sta <= sta | S_DONE | S_STAT;
    else if (ff == F_WRITE && swlk[drive]) sta <= sta | S_DONE | S_WLK;
    else if (ff == F_WLK) begin swlk[drive] <= 1'b1; sta <= sta | S_DONE; end
    else if (ff == F_SEEK) sta <= sta | S_DONE;
    else begin
      busy   <= 1'b1;
      xrun   <= 1'b1; xphase <= 1'b0; xi <= 0;
      xwrite <= (ff == F_WRITE);
      xhalf  <= cmd[6];
      xcount <= cmd[6] ? 9'd128 : 9'd256;
      xma    <= ma;
      xda    <= {cmd[0], dav};
      xdrv   <= drive;
      xnodata <= (cmd[5:3] != 3'd0);
    end
  endtask

  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      cmd <= 0; ma <= 0; da <= 0; sta <= 0; busy <= 0; swlk <= 0;
      skip_q <= 0; latch <= 0;
      xrun <= 0; xphase <= 0; xwrite <= 0; xhalf <= 0; xnodata <= 0;
      xi <= 0; xma <= 0; xda <= 0; xdrv <= 0; xcount <= 0;
    end else begin
      if (iot_ph_i == 2'd1 && sel) begin
        skip_q <= 1'b0;
        case (pulse)
          3'o1: skip_q <= ((sta & (S_DONE | S_ERR)) != 0);
          3'o2: begin
            sta <= 0;
            case (y_i[1:0])
              2'd0: if (busy) sta <= S_BUSY;
              2'd1: begin
                cmd <= 0; busy <= 0; ma <= 0; da <= 0; xrun <= 0;
              end
              2'd2: if (busy) sta <= S_BUSY;
                    else begin
                      // reset drive: seek to cylinder 0
                      if (!att_i[drive]) sta <= S_DONE | S_NRDY | S_STAT;
                      else sta <= S_DONE;
                    end
              default: ;
            endcase
          end
          3'o3: if (busy) sta <= sta | S_BUSY;
                else begin da <= y_i; go(func, {cmd[0], y_i[11:5]}, y_i); end
          3'o4: if (busy) sta <= sta | S_BUSY; else ma <= y_i;
          3'o5: begin
            latch <= (sta & ~(S_HMOV | S_NRDY)) | (att_i[drive] ? 12'd0 : S_NRDY);
            sta   <= (sta & ~(S_HMOV | S_NRDY)) | (att_i[drive] ? 12'd0 : S_NRDY);
          end
          3'o6: if (busy) sta <= sta | S_BUSY; else begin cmd <= y_i; sta <= 0; end
          default: ;
        endcase
      end

      // ---- DMA transfer, one word per clock (two for a write from memory)
      if (xrun && iot_ph_i == 2'd0) begin
        if (!xwrite) begin
          xi <= xi + 1;
          if (xi + 1 >= xcount) xfinish();
        end else if (xnodata || xi >= xcount) begin
          xi <= xi + 1;
          if (xi + 1 >= xtotal) xfinish();
        end else if (!xphase) begin
          xphase <= 1'b1;
        end else begin
          xphase <= 1'b0;
          xi <= xi + 1;
          if (xi + 1 >= xtotal) xfinish();
        end
      end
    end
  end
endmodule
