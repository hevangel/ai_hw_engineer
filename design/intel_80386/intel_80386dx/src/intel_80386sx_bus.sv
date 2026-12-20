// Intel 386 SX bus unit: converts core transactions into 16-bit bus cycles
// (Intel386 SX datasheet 240187, section 5 "Bus functional description").
//
// One clk is one bus state (T1/T2); the CLK2 phase is not modelled. The SX
// has a 24-bit address (A23-A1 with BHE#/BLE#) and a 16-bit data bus. A
// core transaction of 1-4 bytes becomes one to three word cycles, lowest
// address first; each byte uses the lane of its address (BLE# = D7-D0 for
// even bytes, BHE# = D15-D8 for odd bytes). Cycle definitions and the INTA
// sequence are as for the 386 DX (two locked INTA cycles at byte
// addresses 4 and 0, vector on D7-D0 of the second); halt is a write cycle
// at address 2 with M/IO# = 1, D/C# = 0.
//
// Address pipelining: NA# low in a T2 whose successor word cycle (or second
// INTA cycle) is known issues the successor's address, BHE#/BLE# and ADS#
// during that T2; the successor then continues directly in T2.
//
// Across transactions, the lookahead port (nx_*: an aligned code
// doubleword read from the prefetch queue, two word cycles) is issued the
// same way during the T2 of a transaction's last cycle; READY# then
// completes the transaction and the lookahead read continues in its T2.
//
// ASSUMPTION: B1. Only the prefetch queue's next code read is known ahead;
// core data transactions are presented after the previous one ends.
// ASSUMPTION: B2. Idle states between the INTA cycles are not modelled.
module intel_80386sx_bus (
    input  logic        clk,
    input  logic        rst_n,
    // Core transaction port
    input  logic        req_i,
    input  logic        we_i,
    input  logic        io_i,
    input  logic        fetch_i,
    input  logic        inta_i,
    input  logic        special_i,
    input  logic        lock_i,
    input  logic [31:0] addr_i,
    input  logic [2:0]  size_i,
    input  logic [31:0] wdata_i,
    input  logic        nx_valid_i,
    input  logic [31:2] nx_addr_i,
    output logic        nx_take_o,
    output logic        ack_o,
    output logic [31:0] rdata_o,
    // 386 SX pins
    output logic        ads_n,
    output logic [23:1] a_o,
    output logic        bhe_n,
    output logic        ble_n,
    output logic        mio_o,
    output logic        dc_o,
    output logic        wr_o,
    output logic        lock_n,
    output logic [15:0] d_o,
    output logic        d_oe,
    input  logic [15:0] d_i,
    input  logic        ready_n,
    input  logic        na_n,
    input  logic        hold,
    output logic        hlda
);
  typedef enum logic [1:0] {B_IDLE, B_T1, B_T2, B_DONE} bstate_t;
  bstate_t st;
  logic [23:1] w_addr;       // word address of the current cycle
  logic [2:0] pos;           // bytes of the request before the current cycle
  logic [2:0] total;
  logic [31:0] acc, wbuf;
  logic inta2, is_inta, piped, xpiped, cur_doe;
  logic lo_en, hi_en;        // lanes of the current cycle

  /* verilator lint_off UNUSEDSIGNAL */
  logic [7:0] unused_hi = addr_i[31:24];
  logic [7:0] unused_nx = nx_addr_i[31:24];
  /* verilator lint_on UNUSEDSIGNAL */

  assign hlda = hold && st == B_IDLE && lock_n;
  assign d_oe = (st == B_T1 || st == B_T2) && cur_doe;

  // This cycle's bytes merged into the request image.
  logic [31:0] acc_n;
  always_comb begin
    acc_n = acc;
    if (lo_en && hi_en) acc_n[8 * pos +: 16] = d_i;
    else if (lo_en) acc_n[8 * pos +: 8] = d_i[7:0];
    else acc_n[8 * pos +: 8] = d_i[15:8];
  end

  // Successor of the current cycle: the next word (always even, BHE# only
  // if two or more bytes remain) or the second INTA cycle.
  logic [2:0] npos;
  logic has_next, nx_hi;
  always_comb begin
    npos = pos + ((lo_en && hi_en) ? 3'd2 : 3'd1);
    has_next = is_inta ? !inta2 : (npos < total);
    nx_hi = (total - npos) != 3'd1;
  end

  always_ff @(posedge clk) begin
    ack_o <= 1'b0;
    nx_take_o <= 1'b0;
    if (!rst_n) begin
      xpiped <= 1'b0; cur_doe <= 1'b0;
      st <= B_IDLE;
      ads_n <= 1'b1; a_o <= '0; bhe_n <= 1'b1; ble_n <= 1'b1;
      mio_o <= 1'b1; dc_o <= 1'b1; wr_o <= 1'b0; lock_n <= 1'b1; d_o <= '0;
      rdata_o <= '0; w_addr <= '0; pos <= 3'd0; total <= 3'd0; acc <= '0; wbuf <= '0;
      inta2 <= 1'b0; is_inta <= 1'b0; piped <= 1'b0; lo_en <= 1'b0; hi_en <= 1'b0;
    end else begin
      case (st)
        B_IDLE: begin
          if (req_i && !ack_o && (!hold || !lock_n)) begin
            acc <= '0;
            pos <= 3'd0;
            inta2 <= 1'b0;
            is_inta <= inta_i;
            piped <= 1'b0;
            xpiped <= 1'b0;
            cur_doe <= we_i && !special_i;
            ads_n <= 1'b0;
            st <= B_T1;
            lock_n <= !(inta_i || lock_i);
            if (inta_i) begin
              w_addr <= 23'd2; a_o <= 23'd2; ble_n <= 1'b0; bhe_n <= 1'b1; lo_en <= 1'b1; hi_en <= 1'b0;
              mio_o <= 1'b0; dc_o <= 1'b0; wr_o <= 1'b0; total <= 3'd1;
            end else if (special_i) begin
              // Halt (byte address 2) or shutdown (byte address 0).
              w_addr <= {22'd0, addr_i[1]}; a_o <= {22'd0, addr_i[1]};
              ble_n <= 1'b0; bhe_n <= 1'b1; lo_en <= 1'b1; hi_en <= 1'b0;
              mio_o <= 1'b1; dc_o <= 1'b0; wr_o <= 1'b1; total <= 3'd1;
            end else begin
              // Coprocessor cycles (I/O at 800000F8h-800000FFh) drive A23
              // high: the 80387SX is selected at 8000F8h (NPS2 = A23).
              w_addr <= {addr_i[23] | (io_i & addr_i[31]), addr_i[22:1]};
              a_o <= {addr_i[23] | (io_i & addr_i[31]), addr_i[22:1]};
              total <= size_i;
              wbuf <= wdata_i;
              mio_o <= !io_i; dc_o <= !fetch_i; wr_o <= we_i;
              if (addr_i[0]) begin
                ble_n <= 1'b1; bhe_n <= 1'b0; lo_en <= 1'b0; hi_en <= 1'b1;
                d_o <= {wdata_i[7:0], 8'b0};
              end else begin
                ble_n <= 1'b0; bhe_n <= (size_i == 3'd1); lo_en <= 1'b1; hi_en <= (size_i != 3'd1);
                d_o <= wdata_i[15:0];
              end
            end
          end else if (!lock_i) begin
            lock_n <= 1'b1;
          end
        end
        B_T1: begin
          ads_n <= 1'b1;
          st <= B_T2;
        end
        B_T2: begin
          ads_n <= 1'b1;
          if (!ready_n) begin
            // Collect this word's bytes into the request image.
            acc <= acc_n;
            if (has_next) begin
              if (is_inta) inta2 <= 1'b1;
              else begin
                pos <= npos;
                w_addr <= w_addr + 23'd1;
                lo_en <= 1'b1; hi_en <= nx_hi;
                d_o <= 16'(wbuf >> (8 * npos));
              end
              if (piped) piped <= 1'b0;     // address already out: stay in T2
              else begin
                if (is_inta) a_o <= 23'd0;
                else begin a_o <= w_addr + 23'd1; ble_n <= 1'b0; bhe_n <= !nx_hi; end
                ads_n <= 1'b0;
                st <= B_T1;
              end
            end else if (xpiped) begin
              // End of the transaction; the lookahead read continues.
              rdata_o <= acc_n;
              ack_o <= 1'b1;
              if (!lock_i) lock_n <= 1'b1;
              xpiped <= 1'b0;
              acc <= '0; pos <= 3'd0; total <= 3'd4; inta2 <= 1'b0; is_inta <= 1'b0; piped <= 1'b0;
              lo_en <= 1'b1; hi_en <= 1'b1; cur_doe <= 1'b0;
            end else st <= B_DONE;
          end else if (!na_n && !has_next && !xpiped && !is_inta && lock_n && nx_valid_i) begin
            // NA# at the last cycle of a transaction: issue the lookahead read.
            xpiped <= 1'b1;
            nx_take_o <= 1'b1;
            ads_n <= 1'b0;
            w_addr <= {nx_addr_i[23:2], 1'b0};
            a_o <= {nx_addr_i[23:2], 1'b0}; ble_n <= 1'b0; bhe_n <= 1'b0;
            mio_o <= 1'b1; dc_o <= 1'b0; wr_o <= 1'b0;
          end else if (!na_n && has_next && !piped) begin
            // NA#: issue the successor's address during this T2.
            piped <= 1'b1;
            ads_n <= 1'b0;
            if (is_inta) a_o <= 23'd0;
            else begin a_o <= w_addr + 23'd1; ble_n <= 1'b0; bhe_n <= !nx_hi; end
          end
        end
        default: begin
          if (!lock_i) lock_n <= 1'b1;
          ble_n <= 1'b1; bhe_n <= 1'b1;
          rdata_o <= acc;
          ack_o <= 1'b1;
          st <= B_IDLE;
        end
      endcase
    end
  end
endmodule
