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
// ASSUMPTION: B1. NA# (address pipelining) is ignored.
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
    input  logic [31:0] addr_i,
    input  logic [2:0]  size_i,
    input  logic [31:0] wdata_i,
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
  logic [23:1] w_addr;       // current word address
  logic [2:0] pos;           // bytes of the request transferred so far
  logic [2:0] total;
  logic [31:0] acc, wbuf;
  logic odd_start, inta2, is_inta;

  /* verilator lint_off UNUSEDSIGNAL */
  logic unused_na = na_n;
  logic [7:0] unused_hi = addr_i[31:24];
  /* verilator lint_on UNUSEDSIGNAL */

  assign hlda = hold && st == B_IDLE;
  assign d_oe = (st == B_T1 || st == B_T2) && wr_o && !(mio_o && !dc_o);

  // Byte lanes used by the current word cycle.
  logic lo_en, hi_en;
  logic [2:0] npos;          // bytes done after the current word
  always_comb begin
    lo_en = !ble_n;
    hi_en = !bhe_n;
    npos = pos + ((lo_en && hi_en) ? 3'd2 : 3'd1);
  end

  always_ff @(posedge clk) begin
    ack_o <= 1'b0;
    if (!rst_n) begin
      st <= B_IDLE;
      ads_n <= 1'b1; a_o <= '0; bhe_n <= 1'b1; ble_n <= 1'b1;
      mio_o <= 1'b1; dc_o <= 1'b1; wr_o <= 1'b0; lock_n <= 1'b1; d_o <= '0;
      rdata_o <= '0; w_addr <= '0; pos <= 3'd0; total <= 3'd0; acc <= '0; wbuf <= '0;
      odd_start <= 1'b0; inta2 <= 1'b0; is_inta <= 1'b0;
    end else begin
      case (st)
        B_IDLE: begin
          if (req_i && !ack_o && !hold) begin
            acc <= '0;
            pos <= 3'd0;
            inta2 <= 1'b0;
            is_inta <= inta_i;
            ads_n <= 1'b0;
            st <= B_T1;
            if (inta_i) begin
              a_o <= 23'd2; ble_n <= 1'b0; bhe_n <= 1'b1;
              mio_o <= 1'b0; dc_o <= 1'b0; wr_o <= 1'b0; lock_n <= 1'b0; total <= 3'd1;
              odd_start <= 1'b0;
            end else if (special_i) begin
              a_o <= 23'd1; ble_n <= 1'b0; bhe_n <= 1'b1;
              mio_o <= 1'b1; dc_o <= 1'b0; wr_o <= 1'b1; total <= 3'd1; odd_start <= 1'b0;
            end else begin
              w_addr <= addr_i[23:1];
              a_o <= addr_i[23:1];
              odd_start <= addr_i[0];
              total <= size_i;
              wbuf <= wdata_i;
              mio_o <= !io_i; dc_o <= !fetch_i; wr_o <= we_i;
              if (addr_i[0]) begin
                ble_n <= 1'b1; bhe_n <= 1'b0;
                d_o <= {wdata_i[7:0], 8'b0};
              end else begin
                ble_n <= 1'b0; bhe_n <= (size_i == 3'd1);
                d_o <= wdata_i[15:0];
              end
            end
          end
        end
        B_T1: begin
          ads_n <= 1'b1;
          st <= B_T2;
        end
        B_T2: begin
          if (!ready_n) begin
            // Collect this word's bytes into the request image.
            if (lo_en && hi_en) begin
              acc[8 * pos +: 16] <= d_i;
            end else if (lo_en) acc[8 * pos +: 8] <= d_i[7:0];
            else acc[8 * pos +: 8] <= d_i[15:8];
            if (is_inta && !inta2) begin
              inta2 <= 1'b1;
              a_o <= 23'd0;
              ads_n <= 1'b0;
              st <= B_T1;
            end else if (npos < total) begin
              // Next word: always starts even.
              pos <= npos;
              w_addr <= w_addr + 23'd1;
              a_o <= w_addr + 23'd1;
              ble_n <= 1'b0;
              bhe_n <= (total - npos) == 3'd1;
              d_o <= 16'(wbuf >> (8 * npos));
              ads_n <= 1'b0;
              st <= B_T1;
            end else st <= B_DONE;
          end
        end
        default: begin
          lock_n <= 1'b1;
          ble_n <= 1'b1; bhe_n <= 1'b1;
          rdata_o <= acc;
          ack_o <= 1'b1;
          st <= B_IDLE;
        end
      endcase
    end
  end
  /* verilator lint_off UNUSEDSIGNAL */
  logic unused_odd = odd_start;
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
