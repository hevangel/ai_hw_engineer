`timescale 1ns/1ps
// KT11-D memory management, as on the PDP-11/40 (SIMH pdp11_cpu.c with
// cpu_tab "11/40": PAR mask 007777, PDR mask 077516, MMR0 mask 160557).
//
// Kernel and user each have eight page address registers (PAR, 12 bits:
// the page's base in 64-byte blocks) and eight page descriptor registers
// (PDR: page length PLF <14:8>, written W <6>, expansion direction ED <3>,
// access control ACF <2:1>: 0 or 2 non-resident, 1 read-only, 3
// read/write). With MMR0 bit 0 set, a virtual address's top three bits
// pick the page and
//     PA = PAR * 64 + VA<12:0>          (18 bits)
// and a physical address of 760000 or more is the I/O page. With
// management off the 16-bit address is used as is, 160000-177777 being the
// I/O page.
//
// A reference that its page's ACF does not allow (non-resident, or a write
// to a read-only page), or whose block number VA<12:6> lies beyond the page
// length (above PLF, or below it for a downward page), aborts the
// reference; the processor traps through 250. Unless MMR0 is frozen (any of
// its abort bits 15-13 set), the abort ORs NR <15>, PL <14>, RO <13> into
// MMR0 and records the mode and page in <6:5> and <3:1>. MMR2 holds the
// virtual address of the last instruction fetch while MMR0 is not frozen.
//
// Registers (I/O page): kernel PDR 172300-172316, kernel PAR 172340-172356,
// user PDR 177600-177616, user PAR 177640-177656, MMR0 177572, MMR2 177576.
// Writing a PAR or PDR clears the page's W bit; a write through a page sets
// it. RESET clears MMR0.
//
// ASSUMPTION A20: the KT11-D's mode decoding: modes 01 and 10 of the PSW
// (supervisor and the unused mode, absent on the 11/40) have no page
// registers, so with management on every reference in them aborts as
// non-resident; SIMH's zeroed supervisor registers do the same. MMR1
// (177574) and the D-space addresses (172320-172337, 177620-177637,
// 172360-172377, 177660-177677) are not answered: the KT11-D has no
// MMR1 and no D space.
`ifndef PDP11_KT11_SV
`define PDP11_KT11_SV

module pdp11_kt11 (
    input  logic        clk_i,          // processor clock (held with it)
    input  logic        rst_n_i,
    input  logic        mmu_i,          // KT11-D installed
    // relocation of the current reference
    input  logic [15:0] va_i,
    input  logic [1:0]  mode_i,         // 00 kernel, 11 user
    input  logic        acc_i,          // a reference this cycle
    input  logic        wr_i,           // ... and it writes
    output logic [17:0] pa_o,
    output logic        abort_o,        // the reference is not allowed
    // commit strobes (from the processor, not while held)
    input  logic        abort_commit_i, // this abort is taken
    input  logic        w_commit_i,     // a write through a page is done
    input  logic        fetch_i,        // instruction fetch: MMR2 <- VA
    input  logic        reset_i,        // RESET instruction
    // register access by physical address
    input  logic [15:0] io_addr_i,
    input  logic        io_page_i,
    output logic        hit_o,
    output logic [15:0] rdata_o,
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i
);
  localparam logic [15:0] PDR_MASK = 16'o077516;
  localparam logic [15:0] MM0_MASK = 16'o160557;
  localparam logic [15:0] MM0_WR   = 16'o171401;

  logic [11:0] par_q [0:15];            // [user, page]
  logic [15:0] pdr_q [0:15];
  logic [15:0] mmr0_q, mmr2_q;

  wire enabled = mmu_i && mmr0_q[0];
  wire frozen = (mmr0_q[15:13] != 3'd0);

  // ------------------------------------------------------------ relocation
  logic [3:0]  idx;
  logic        apr_ok;
  logic [11:0] par;
  logic [15:0] pdr;
  logic        nr, ro, pl;
  always_comb begin
    idx = {mode_i == 2'b11, va_i[15:13]};
    apr_ok = (mode_i == 2'b00) || (mode_i == 2'b11);
    par = apr_ok ? par_q[idx] : 12'd0;
    pdr = apr_ok ? pdr_q[idx] : 16'd0;
    // ACF <2:1>: 01 read-only, 11 read/write, 00 and 10 non-resident.
    nr = !pdr[1] || (wr_i && !pdr[2] && !pdr[1]);
    ro = wr_i && pdr[1] && !pdr[2];
    pl = pdr[3] ? (va_i[12:6] < pdr[14:8]) : (va_i[12:6] > pdr[14:8]);
    if (enabled) pa_o = {par, 6'd0} + {5'd0, va_i[12:0]};
    else pa_o = {(va_i[15:13] == 3'b111) ? 2'b11 : 2'b00, va_i};
  end
  assign abort_o = enabled && acc_i && (nr || ro || pl);

  // ------------------------------------------------------------ registers
  wire        kreg = io_addr_i[15:6] == 10'(16'o172300 >> 6);
  wire        ureg = io_addr_i[15:6] == 10'(16'o177600 >> 6);
  wire        apr_sel = mmu_i && io_page_i && (kreg || ureg) && !io_addr_i[4];
  wire [3:0]  ridx = {ureg, io_addr_i[3:1]};
  wire        mmr0_sel = mmu_i && io_page_i && io_addr_i[15:1] == 15'(16'o177572 >> 1);
  wire        mmr2_sel = mmu_i && io_page_i && io_addr_i[15:1] == 15'(16'o177576 >> 1);
  assign hit_o = apr_sel || mmr0_sel || mmr2_sel;

  logic [15:0] cur;
  always_comb begin
    if (apr_sel) cur = io_addr_i[5] ? {4'd0, par_q[ridx]} : pdr_q[ridx];
    else if (mmr0_sel) cur = mmr0_q & MM0_MASK;
    else cur = mmr2_q;
  end
  assign rdata_o = cur;
  wire [15:0] wval = !byte_i ? wdata_i
                   : io_addr_i[0] ? {wdata_i[7:0], cur[7:0]} : {cur[15:8], wdata_i[7:0]};

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      for (int i = 0; i < 16; i++) begin par_q[i] <= 12'd0; pdr_q[i] <= 16'd0; end
      mmr0_q <= 16'd0; mmr2_q <= 16'd0;
    end else begin
      if (fetch_i && !frozen) mmr2_q <= va_i;
      if (abort_commit_i && !frozen)
        mmr0_q <= {mmr0_q[15] | nr, mmr0_q[14] | pl, mmr0_q[13] | ro,
                   mmr0_q[12:7], mode_i, 1'b0, va_i[15:13], mmr0_q[0]};
      if (w_commit_i && enabled) pdr_q[idx] <= pdr_q[idx] | 16'o100;
      if (we_i && apr_sel) begin
        if (io_addr_i[5]) par_q[ridx] <= wval[11:0];
        else pdr_q[ridx] <= wval & PDR_MASK;
        if (io_addr_i[5]) pdr_q[ridx] <= pdr_q[ridx] & ~16'o100;
        else pdr_q[ridx] <= wval & PDR_MASK & ~16'o100;
      end
      if (we_i && mmr0_sel) mmr0_q <= (mmr0_q & ~MM0_WR) | (wval & MM0_MASK & MM0_WR);
      if (reset_i) mmr0_q <= 16'd0;
    end
  end
endmodule

`endif
