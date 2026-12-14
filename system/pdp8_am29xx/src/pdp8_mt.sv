// TM8E / TU10 magnetic-tape controller (devices 070, 071, 072), one drive.
//
//   070: LWCR 6701  LCAR 6703  LCMR 6705  LFGR 6706  LDBR 6707
//        (CWCR 6702 and CCAR 6704 clear the register and keep AC)
//   071: RWCR 6711  CLT 6712  RCAR 6713  RMSR 6714  RCMR 6715  RFSR 6716  RDBR 6717
//   072: SKEF 6721  SKCB 6722  SKJD 6723  SKTR 6724  CLF 6725
//
// Register behaviour, status bits and the record-level semantics (packed
// 6-bit and unpacked 8-bit modes, the pre-incremented memory address, length
// errors, tape marks, space and rewind) follow SIMH PDP8/pdp8_mt.c.  The
// tape medium is a record-oriented host port: bytes of a record are staged
// through tape_addr/tape_wdata/tape_rdata and a command with a response code
// moves a whole record, so the SIMH .tap container is kept out of the RTL.
`timescale 1ns/1ps
module pdp8_mt (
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
    input  logic        att_i,            // unit 0 on line
    input  logic        wrp_i,            // unit 0 write-protected
    // DMA to core memory
    output logic        dma_we_o,
    output logic [11:0] dma_waddr_o,
    output logic [11:0] dma_wdata_o,
    output logic        dma_re_o,
    output logic [11:0] dma_raddr_o,
    input  logic [11:0] dma_rdata_i,
    // tape medium
    output logic        tape_go_o,
    output logic [2:0]  tape_cmd_o,       // 1 read 2 write 3 tapemark 4 space-f 5 space-r 6 rewind
    output logic [15:0] tape_len_o,       // record length for write
    input  logic        tape_ack_i,
    input  logic [2:0]  tape_res_i,       // 0 ok 1 tapemark 2 end of medium 3 BOT 4 record error 5 bad length
    input  logic [15:0] tape_rlen_i,
    input  logic        tape_eot_i,
    output logic [15:0] tape_addr_o,
    output logic [7:0]  tape_wdata_o,
    output logic        tape_we_o,
    input  logic [7:0]  tape_rdata_i
);
  localparam [11:0] ST_ERR=12'o4000, ST_REW=12'o2000, ST_BOT=12'o1000, ST_REM=12'o0400,
                    ST_PAR=12'o0200, ST_EOF=12'o0100, ST_RLE=12'o0040, ST_EOT=12'o0010,
                    ST_WLK=12'o0004, ST_CPE=12'o0002, ST_ILL=12'o0001;
  localparam [11:0] ST_DYN = ST_REW | ST_BOT | ST_REM | ST_EOF | ST_EOT | ST_WLK;
  localparam [2:0]  FN_UNLOAD=0, FN_REWIND=1, FN_READ=2, FN_CMPARE=3, FN_WRITE=4,
                    FN_WREOF=5, FN_SPACEF=6, FN_SPACER=7;

  wire [5:0] dev = ir_i[8:3];
  wire [2:0] pulse = ir_i[2:0];
  wire sel70 = (dev == 6'o70), sel71 = (dev == 6'o71), sel72 = (dev == 6'o72);
  wire sel = sel70 | sel71 | sel72;

  logic [11:0] cu, fn, ca, wc, db, sta, ust;
  logic [5:0]  sta_lo;
  logic        done;
  logic        skip_q;
  logic [11:0] latch;
  wire  [2:0]  unit = cu[11:9];
  wire  [2:0]  fnc  = fn[11:9];
  wire         unit_att = (unit == 3'd0) && att_i;

  // ---- engine
  typedef enum logic [4:0] {
    E_IDLE, E_REWT, E_TAPE_WAIT, E_RD_COPY0, E_RD_COPY1, E_RD_COPY2, E_RD_STORE,
    E_WR_FETCH, E_WR_GET, E_WR_PUT, E_WR_PUT2, E_WR_DONE, E_SP_ISSUE, E_SP_WAIT,
    E_FINISH
  } estate_t;
  estate_t es;
  logic        busy;                 // a tape operation (not rewind) is active
  logic [14:0] xma;
  logic [12:0] wcnt;                 // words remaining (up to 4096)
  logic [12:0] widx;
  logic [15:0] tp;                   // tape byte pointer
  logic [15:0] tbc;                  // bytes in the record
  logic [11:0] cword;
  logic [7:0]  c1;
  logic [3:0]  rew_cnt;
  logic        passed_eot;
  logic        is_cmp;
  logic        unloading;
  logic        ack_q;                 // tape acknowledge held until the engine runs
  wire         ack_w = ack_q | tape_ack_i;
  wire  [15:0] exp_bytes = unpack ? {3'd0, wcnt} : {2'd0, wcnt, 1'b0};

  wire unpack = cu[0];
  wire [14:0] xma_next = (fn[5] ? ((xma == 15'h7fff) ? xma : xma + 15'd1)
                                : {xma[14:12], xma[11:0] + 12'd1});

  assign int_req_o = ((sta & ST_ERR) != 0 && cu[7]) || (done && cu[6]);

  // IOT interface
  assign iot_skip_o = (iot_ph_i == 2'd2) && sel72 && skip_q;
  assign iot_data_o = latch;
  assign iot_data_we_o = (iot_ph_i == 2'd2) && sel71 &&
                         (pulse == 3'o1 || pulse == 3'o3 || pulse == 3'o4 ||
                          pulse == 3'o5 || pulse == 3'o6 || pulse == 3'o7);
  // L-type loads clear AC (return 0); read-type replace it.
  assign iot_clr_ac_o = (iot_ph_i == 2'd1) && ((sel70 && pulse != 3'o2 && pulse != 3'o4) ||
                         (sel71 && pulse != 3'o2));

  // DMA and tape port wiring
  assign dma_we_o    = (es == E_RD_STORE) && !is_cmp && (xma[14:12] == 3'd0);
  assign dma_waddr_o = xma[11:0];
  assign dma_wdata_o = cword;
  assign dma_re_o    = (es == E_WR_GET) && (xma[14:12] == 3'd0);
  assign dma_raddr_o = xma[11:0];
  assign tape_addr_o = tp;
  assign tape_wdata_o = (es == E_WR_PUT) ? (unpack ? dma_rdata_i[7:0] : {2'b00, dma_rdata_i[11:6]})
                                         : {2'b00, cword[5:0]};
  assign tape_we_o   = (es == E_WR_PUT) || (es == E_WR_PUT2);

  wire [11:0] mem_cmp = dma_rdata_i;

  task automatic set_done();
    done <= 1'b1;
    fn   <= fn & ~12'o0340;            // clear CRC, GO, INC (FN_CRC|FN_GO|FN_INC)
  endtask

  task automatic updcsta(input [11:0] sta_in, input [11:0] ust_in);
    sta <= (sta_in & ~ST_DYN) | (ust_in & ST_DYN);
  endtask

  task automatic issue(input [2:0] c, input [15:0] len);
    tape_cmd_o <= c; tape_len_o <= len; tape_go_o <= 1'b1; ack_q <= 1'b0;
  endtask

  // Finish the active operation: update EOT, memory address, done, status.
  task automatic finish_op(input [11:0] sta_in, input [11:0] ust_in);
    logic [11:0] u;
    u = ust_in;
    if (!passed_eot && tape_eot_i) u = u | ST_EOT;
    ust  <= u;
    cu   <= (cu & ~12'o0070) | {6'd0, xma[14:12], 3'd0};
    ca   <= xma[11:0];
    set_done();
    sta  <= (sta_in & ~ST_DYN) | (u & ST_DYN);
    busy <= 1'b0;
    es   <= E_IDLE;
  endtask

  logic [11:0] sta_w, ust_w;         // working copies during an operation
  logic [2:0]  pend_res;

  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      cu <= 0; fn <= 0; ca <= 0; wc <= 0; db <= 0; sta <= 0; sta_lo <= 0;
      ust <= ST_BOT; done <= 0; skip_q <= 0; latch <= 0;
      es <= E_IDLE; busy <= 0; xma <= 0; wcnt <= 0; widx <= 0; tp <= 0; tbc <= 0;
      cword <= 0; c1 <= 0; rew_cnt <= 0; passed_eot <= 0; is_cmp <= 0; unloading <= 0; ack_q <= 0;
      tape_go_o <= 0; tape_cmd_o <= 0; tape_len_o <= 0; sta_w <= 0; ust_w <= 0; pend_res <= 0;
    end else begin
      tape_go_o <= 1'b0;
      if (tape_ack_i) ack_q <= 1'b1;
      // ---------------------------------------------------- IOT strobe
      if (iot_ph_i == 2'd1 && sel) begin
        skip_q <= 1'b0;
        if (sel70) begin
          case (pulse)
            3'o1: wc <= y_i;
            3'o2: wc <= 0;
            3'o3: ca <= y_i;
            3'o4: ca <= 0;
            3'o5: begin
              cu <= y_i;
              sta <= (sta & ~ST_DYN) | (ust & ST_DYN) | (busy ? (ST_ILL | ST_ERR) : 12'd0);
            end
            3'o6: begin
              fn <= y_i;
              if (!y_i[6]) begin
                sta <= (sta & ~ST_DYN) | (ust & ST_DYN) | (busy ? (ST_ILL | ST_ERR) : 12'd0);
              end else if (!unit_att || busy || rew_cnt != 0 ||
                           ((y_i[11:9] == FN_WRITE || y_i[11:9] == FN_WREOF) && wrp_i) ||
                           ((y_i[11:9] == FN_SPACER || y_i[11:9] == FN_REWIND) && (ust & ST_BOT) != 0)) begin
                done <= 1'b1;
                fn   <= y_i & ~12'o0340;
                sta  <= (sta & ~ST_DYN) | (ust & ST_DYN) | ST_ILL | ST_ERR;
              end else begin
                ust <= ust & ST_WLK;
                if (y_i[11:9] == FN_UNLOAD) begin
                  ust <= ST_REW | ST_REM; done <= 1'b1; fn <= y_i & ~12'o0340;
                  sta <= (sta & ~ST_DYN) | ST_REW | ST_REM;
                  rew_cnt <= 4'd4; unloading <= 1'b1;
                end else if (y_i[11:9] == FN_REWIND) begin
                  ust <= (ust & ST_WLK) | ST_REW; done <= 1'b1; fn <= y_i & ~12'o0340;
                  sta <= (sta & ~ST_DYN) | (ust & ST_WLK) | ST_REW;
                  rew_cnt <= 4'd4;
                end else begin
                  done <= 1'b0;
                  sta <= (sta & ~ST_DYN) | (ust & ST_WLK);
                  busy <= 1'b1;
                  // start the operation
                  xma <= {cu[5:3], ca};
                  wcnt <= (wc == 0) ? 13'd4096 : (13'd4096 - {1'b0, wc});
                  widx <= 0; tp <= 0;
                  sta_w <= (sta & ~ST_DYN) | (ust & ST_WLK);
                  ust_w <= ust & ST_WLK;
                  passed_eot <= tape_eot_i;
                  is_cmp <= (y_i[11:9] == FN_CMPARE);
                  case (y_i[11:9])
                    FN_READ, FN_CMPARE: begin issue(3'd1, 0); es <= E_TAPE_WAIT; end
                    FN_WRITE:  begin es <= E_WR_FETCH; end
                    FN_WREOF:  begin issue(3'd3, 0); es <= E_TAPE_WAIT; end
                    FN_SPACEF, FN_SPACER: es <= E_SP_ISSUE;
                    default: ;
                  endcase
                end
              end
            end
            3'o7: begin
              db <= y_i; done <= 1'b1;
              if (busy) sta <= sta | ST_ILL | ST_ERR;
              fn <= fn & ~12'o0340;
            end
            default: ;
          endcase
        end
        if (sel71) begin
          case (pulse)
            3'o1: latch <= wc;
            3'o2: begin   // CLT: reset everything
              cu <= 0; fn <= 0; wc <= 0; ca <= 0; db <= 0; sta <= 0; sta_lo <= 0; done <= 0;
              busy <= 0; es <= E_IDLE;
              ust <= att_i ? (ST_BOT | (wrp_i ? ST_WLK : 12'd0)) : ST_REM;
            end
            3'o3: latch <= ca;
            3'o4: begin sta <= (sta & ~ST_DYN) | (ust & ST_DYN); latch <= (sta & ~ST_DYN) | (ust & ST_DYN); end
            3'o5: latch <= cu;
            3'o6: begin
              sta <= (sta & ~ST_DYN) | (ust & ST_DYN);
              latch <= (fn & 12'o7700) | {6'd0, sta_lo};
            end
            3'o7: latch <= db;
            default: ;
          endcase
        end
        if (sel72) begin
          case (pulse)
            3'o1: skip_q <= (sta & ST_ERR) != 0;
            3'o2: skip_q <= !busy;
            3'o3: skip_q <= done;
            3'o4: skip_q <= !busy && rew_cnt == 0 && unit_att;
            3'o5: begin
              if (!busy) begin
                cu <= 0; fn <= 0; wc <= 0; ca <= 0; db <= 0; sta <= 0; sta_lo <= 0; done <= 0;
                ust <= att_i ? (ST_BOT | (wrp_i ? ST_WLK : 12'd0)) : ST_REM;
              end else begin
                sta <= 0; done <= 0;
              end
            end
            default: ;
          endcase
        end
      end

      // ---------------------------------------------------- rewind timer
      if (rew_cnt != 0 && iot_ph_i == 2'd0) begin
        rew_cnt <= rew_cnt - 1;
        if (rew_cnt == 1) begin
          if (unloading) begin
            ust <= ST_REM;
            sta <= (sta & ~ST_DYN) | ST_REM;
          end else begin
            ust <= (ust & ST_WLK) | ST_BOT;
            sta <= (sta & ~ST_DYN) | (ust & ST_WLK) | ST_BOT;
            issue(3'd6, 0);
          end
          done <= 1'b1;
          fn <= fn & ~12'o0340;
          unloading <= 1'b0;
        end
      end

      // ---------------------------------------------------- operation engine
      if (iot_ph_i == 2'd0) begin
        case (es)
          E_TAPE_WAIT: if (ack_w) begin
            ack_q <= 1'b0;
            pend_res <= tape_res_i;
            tbc      <= tape_rlen_i;
            case (fnc)
              FN_READ, FN_CMPARE: begin
                if (tape_res_i == 3'd4) begin
                  sta_w <= sta_w | ST_PAR | ST_ERR;
                  es <= E_RD_COPY0;
                end else if (tape_res_i == 3'd1)
                  finish_op(sta_w | ST_ERR | ST_RLE, ust_w | ST_EOF);
                else if (tape_res_i != 0)
                  finish_op(sta_w | ST_PAR | ST_ERR | ST_RLE, ust_w);
                else es <= E_RD_COPY0;
              end
              FN_WRITE: begin
                if (tape_res_i == 0) begin wc <= 0; finish_op(sta_w, ust_w); end
                else finish_op(sta_w | ST_PAR | ST_ERR, ust_w);
              end
              FN_WREOF: finish_op(tape_res_i == 0 ? sta_w : (sta_w | ST_PAR | ST_ERR), ust_w);
              default: finish_op(sta_w, ust_w);
            endcase
          end
          // ---- read: size check
          E_RD_COPY0: begin
            // expected byte count
            if (tbc != exp_bytes) sta_w <= sta_w | ST_RLE | ST_ERR;
            if (tbc < exp_bytes) wcnt <= unpack ? tbc[12:0] : ((tbc[12:0] + 13'd1) >> 1);
            widx <= 0; tp <= 0;
            es <= E_RD_COPY1;
          end
          E_RD_COPY1: begin
            if (widx >= wcnt) finish_op(sta_w, ust_w);
            else begin
              xma <= xma_next;
              if (fn[5] && xma == 15'h7fff) begin sta_w <= sta_w | ST_ERR; sta_lo <= sta_lo | 6'o10; end
              wc <= wc + 12'd1;
              if (unpack) begin cword <= {4'd0, tape_rdata_i}; tp <= tp + 1; es <= E_RD_STORE; end
              else begin c1 <= {2'd0, tape_rdata_i[5:0]}; tp <= tp + 1; es <= E_RD_COPY2; end
            end
          end
          E_RD_COPY2: begin
            cword <= {c1[5:0], tape_rdata_i[5:0]}; tp <= tp + 1; es <= E_RD_STORE;
          end
          E_RD_STORE: begin
            // compare: the memory word is fetched through the DMA read port
            widx <= widx + 1;
            es <= E_RD_COPY1;
          end
          // ---- write
          E_WR_FETCH: begin
            if (widx >= wcnt) es <= E_WR_DONE;
            else begin
              xma <= xma_next;
              if (fn[5] && xma == 15'h7fff) sta_lo <= sta_lo | 6'o10;
              es <= E_WR_GET;
            end
          end
          E_WR_GET: es <= E_WR_PUT;      // dma_re asserted in E_WR_FETCH; data valid now
          E_WR_PUT: begin
            if (unpack) begin tp <= tp + 1; widx <= widx + 1; es <= E_WR_FETCH; end
            else begin cword <= dma_rdata_i; tp <= tp + 1; es <= E_WR_PUT2; end
          end
          E_WR_PUT2: begin tp <= tp + 1; widx <= widx + 1; es <= E_WR_FETCH; end
          E_WR_DONE: begin
            issue(3'd2, unpack ? wcnt : {wcnt[14:0], 1'b0});
            es <= E_TAPE_WAIT;
          end
          // ---- space
          E_SP_ISSUE: begin
            wc <= wc + 12'd1;
            issue(fnc == FN_SPACEF ? 3'd4 : 3'd5, 0);
            es <= E_SP_WAIT;
          end
          E_SP_WAIT: if (ack_w) begin
            ack_q <= 1'b0;
            if (tape_res_i != 0) begin
              case (tape_res_i)
                3'd1: finish_op(sta_w | ST_ERR, ust_w | ST_EOF);
                3'd3: finish_op(sta_w | ST_ERR, ust_w | ST_BOT);
                default: finish_op(sta_w | ST_PAR | ST_ERR, ust_w);
              endcase
            end else if (wc == 12'd0) finish_op(sta_w, ust_w);
            else if (fnc == FN_SPACEF && !passed_eot && tape_eot_i) finish_op(sta_w, ust_w);
            else es <= E_SP_ISSUE;
          end
          default: ;
        endcase
      end
    end
  end
endmodule
