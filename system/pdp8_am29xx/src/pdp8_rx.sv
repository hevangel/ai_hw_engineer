// RX8E / RX01 floppy-disk controller (device 075), single density.
//
//   LCD 6751  load command        XDR 6752  transfer data register
//   STR 6753  skip on transfer ready   SER 6754  skip on error
//   SDN 6755  skip on done        INTR 6756  interrupt enable = AC<11>
//   INIT 6757 initialise
//
// State machine and status codes follow SIMH PDP8/pdp8_rx.c (RX8E mode,
// 12-bit and 8-bit transfers).  Seek and transfer delays are not modelled:
// each scheduled step runs on the first cycle outside an IOT.  The disk
// medium lives behind a byte-wide host port (media_*): address is
// ((drive*77 + track)*26 + sector-1)*128 + byte.
`timescale 1ns/1ps
module pdp8_rx (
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
    input  logic [1:0]  att_i,
    output logic        media_rd_o,
    output logic        media_wr_o,
    output logic [18:0] media_addr_o,
    output logic [7:0]  media_wdata_o,
    input  logic [7:0]  media_rdata_i
);
  localparam [3:0] IDLE=0, CMD8=1, RWDS=2, RWDT=3, RWXFR=4, FILL=5, EMPTY=6,
                   SDCNF=7, SDXFR=8, CMD_COMPLETE=9, INIT_COMPLETE=10;
  localparam [2:0] F_FILL=0, F_EMPTY=1, F_WRITE=2, F_READ=3, F_WRDEL=6;
  localparam [11:0] ES_ID = 12'o0004, ES_DD = 12'o0100, ES_DRDY = 12'o0200;

  wire [5:0] dev = ir_i[8:3];
  wire [2:0] pulse = ir_i[2:0];
  wire sel = (dev == 6'o75);

  logic [3:0]  st;
  logic [11:0] csr, dbr, esr;
  logic [7:0]  ecode, track, sector;
  logic [7:0]  cur_trk0, cur_trk1;
  logic        tr, err, done, en, svc;
  logic [7:0]  bptr;
  logic [7:0]  buffer [0:127];
  // media transfer engine
  logic        xrun, xwrite, xinit;
  logic [7:0]  xi;
  logic        xsetup;          // address register loaded, waiting one cycle
  logic [18:0] xbase;

  wire       drv  = csr[4];
  wire [2:0] func = csr[3:1];
  wire       mode8 = csr[6];

  assign int_req_o = done & en;

  // ---------------------------------------------------------- IOT interface
  logic [11:0] latch;
  wire st_data_valid = !(st == CMD8 || st == RWDS || st == RWDT || st == FILL || st == SDCNF);
  assign iot_data_we_o = (iot_ph_i == 2'd2) && sel && pulse == 3'o2 && st_data_valid;
  assign iot_data_o    = latch;
  assign iot_clr_ac_o  = (iot_ph_i == 2'd1) && sel &&
      ((pulse == 3'o1 && st == IDLE) || (pulse == 3'o2 && st_data_valid && !mode8));
  logic skip_q;   // skip decision latched in the strobe cycle, consumed in the next
  assign iot_skip_o    = (iot_ph_i == 2'd2) && sel && skip_q;

  // The 12-bit buffer word n occupies bytes 3n/2 and 3n/2+1.
  function automatic [7:0] bptr3(input [7:0] n);
    bptr3 = (n + n + n) >> 1;
  endfunction

  // Media addressing for the current transfer.
  wire [18:0] sec_index = (({18'd0, drv} * 77 + {11'd0, track}) * 26 + {11'd0, sector} - 1);
  assign media_addr_o   = xinit ? ((26 * 1 + 0) * 128 + {11'd0, xi}) :
                          ((sec_index * 128) + {11'd0, xi});
  assign media_rd_o     = xrun && !xwrite;
  assign media_wr_o     = xrun && xwrite;
  assign media_wdata_o  = buffer[xi[6:0]];

  task automatic finish(input [11:0] flags, input [8:0] new_ecode);
    // new_ecode == 9'h1ff: do not update the error code or the data register
    logic [11:0] e;
    e = (esr | flags) & ~ES_DRDY;
    if (att_i[drv]) e = e | ES_DRDY;
    st   <= IDLE;
    done <= 1'b1;
    esr  <= e;
    if (new_ecode != 9'h1ff) begin
      if (new_ecode != 0) err <= 1'b1;
      ecode <= new_ecode[7:0];
      dbr   <= e;
    end
  endtask

  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      st <= IDLE; csr <= 0; dbr <= 0; esr <= 0; ecode <= 0;
      track <= 0; sector <= 0; cur_trk0 <= 8'd1; cur_trk1 <= 0;
      tr <= 0; err <= 0; done <= 0; en <= 0; svc <= 0; bptr <= 0;
      xrun <= 0; xwrite <= 0; xinit <= 0; xi <= 0; xsetup <= 0; latch <= 0; skip_q <= 0;
    end else begin
      // ---- strobe cycle of an IOT to this device
      if (iot_ph_i == 2'd1 && sel) begin
        latch <= dbr;
        case (pulse)
          3'o1: if (st == IDLE) begin                       // LCD
              done <= 0; tr <= 0; err <= 0; bptr <= 0;
              dbr <= y_i; csr <= y_i;
              case (y_i[3:1])
                F_FILL:  begin st <= FILL; tr <= 1; esr <= esr & ES_ID; end
                F_EMPTY: begin st <= EMPTY; esr <= esr & ES_ID; svc <= 1; end
                F_READ, F_WRITE, F_WRDEL:
                         begin st <= RWDS; tr <= 1; esr <= esr & ES_ID; end
                default: begin st <= CMD_COMPLETE; svc <= 1; end
              endcase
            end
          3'o2: begin                                      // XDR
            case (st)
              EMPTY: begin
                svc <= 1;
                latch <= mode8 ? {4'd0, dbr[7:0]} : dbr;
              end
              RWDS, RWDT, FILL: begin dbr <= y_i; svc <= 1; end
              CMD8, SDCNF: ;
              default: latch <= mode8 ? {4'd0, dbr[7:0]} : dbr;
            endcase
          end
          3'o6: en <= y_i[0];                              // INTR
          3'o7: begin                                      // INIT
            dbr <= 0; csr <= 0; esr <= 0; ecode <= 0; tr <= 0; err <= 0;
            track <= 0; sector <= 0; done <= 0; en <= 0; bptr <= 0;
            if (att_i[0]) begin st <= INIT_COMPLETE; svc <= 1; end
            else begin
              st <= IDLE; done <= 1; esr <= ES_ID; err <= 1; ecode <= 8'o10; dbr <= ES_ID;
            end
          end
          default: ;
        endcase
      end
      if (iot_ph_i == 2'd1 && sel) begin
        skip_q <= 1'b0;
        if (pulse == 3'o3 && tr)   begin tr   <= 0; skip_q <= 1'b1; end
        if (pulse == 3'o4 && err)  begin err  <= 0; skip_q <= 1'b1; end
        if (pulse == 3'o5 && done) begin done <= 0; skip_q <= 1'b1; end
      end

      // ---- scheduled service, only outside an IOT and not mid-transfer
      if (iot_ph_i == 2'd0 && !xrun && !xsetup) begin
        if (svc) begin
          svc <= 0;
          case (st)
            EMPTY: begin
              if (mode8) begin
                if (bptr >= 128) finish(0, 0);
                else begin dbr <= {4'd0, buffer[bptr[6:0]]}; bptr <= bptr + 1; tr <= 1; end
              end else begin
                if (bptr >= 64) finish(0, 0);
                else begin
                  dbr <= bptr[0]
                       ? {buffer[bptr3(bptr)][3:0], buffer[bptr3(bptr)+1]}
                       : {buffer[bptr3(bptr)], buffer[bptr3(bptr)+1][7:4]};
                  bptr <= bptr + 1; tr <= 1;
                end
              end
            end
            FILL: begin
              if (mode8) begin
                buffer[bptr[6:0]] <= dbr[7:0];
                bptr <= bptr + 1;
                if (bptr + 1 < 128) tr <= 1; else finish(0, 0);
              end else begin
                if (bptr[0]) begin
                  buffer[bptr3(bptr)]   <= {buffer[bptr3(bptr)][7:4], dbr[11:8]};
                  buffer[bptr3(bptr)+1] <= dbr[7:0];
                end else begin
                  buffer[bptr3(bptr)]   <= dbr[11:4];
                  buffer[bptr3(bptr)+1] <= {dbr[3:0], 4'd0};
                end
                bptr <= bptr + 1;
                if (bptr + 1 < 64) tr <= 1;
                else begin
                  for (int k = 96; k < 128; k++) buffer[k] <= 8'd0;
                  finish(0, 0);
                end
              end
            end
            RWDS: begin sector <= dbr[7:0]; tr <= 1; st <= RWDT; end
            RWDT: begin track <= dbr[7:0]; st <= RWXFR; svc <= 1; end
            RWXFR: begin
              if (!att_i[drv]) finish(0, 9'o110);
              else if (track >= 77) finish(0, 9'o040);
              else if (sector == 0 || sector > 26) begin
                if (drv) cur_trk1 <= track; else cur_trk0 <= track;
                finish(0, 9'o070);
              end else begin
                if (drv) cur_trk1 <= track; else cur_trk0 <= track;
                if (func == F_WRDEL) esr <= esr | ES_DD;
                xwrite <= (func != F_READ);
                xinit <= 0; xi <= 0; xsetup <= 1;
              end
            end
            CMD_COMPLETE: begin
              if (func == 3'o7) begin dbr <= {4'd0, ecode}; finish(0, 9'h1ff); end
              else finish(0, 0);
            end
            INIT_COMPLETE: begin
              cur_trk0 <= 8'd1; cur_trk1 <= 0;
              xwrite <= 0; xinit <= 1; xi <= 0; xsetup <= 1;
            end
            default: ;
          endcase
        end
      end

      // ---- sector transfer engine (one byte per cycle)
      if (xsetup) begin xsetup <= 0; xrun <= 1; end
      else if (xrun) begin
        if (!xwrite) buffer[xi[6:0]] <= media_rdata_i;
        xi <= xi + 1;
        if (xi == 8'd127) begin
          xrun <= 0;
          if (xinit) begin
            xinit <= 0;
            finish(ES_ID, 0);
            if (!att_i[1]) ecode <= 8'o20;
          end else finish(0, 0);
        end
      end
    end
  end
endmodule
