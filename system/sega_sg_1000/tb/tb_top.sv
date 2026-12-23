// SG-1000 board decode checks: RAM and I/O mirrors, open bus, joypad bit
// mapping, cartridge write protection and the PSG WAIT stall.
module tb_top;
  logic clk = 1'b0;
  logic rst_n = 1'b0;
  logic cart_we = 1'b0;
  logic [15:0] cart_waddr = 16'd0;
  logic [7:0] cart_wdata = 8'd0;
  logic [5:0] pad1 = 6'd0, pad2 = 6'd0;
  logic pause = 1'b0;
  logic fault;
  int errors = 0;

  always #5 clk = !clk;

  sega_sg_1000 dut (
      .clk(clk), .rst_n(rst_n), .cart_we_i(cart_we), .cart_waddr_i(cart_waddr),
      .cart_wdata_i(cart_wdata), .pad1_i(pad1), .pad2_i(pad2), .pause_i(pause),
      .pix_valid_o(), .hpos_o(), .vpos_o(), .active_o(), .color_o(),
      .frame_o(), .audio_o(), .cpu_fault_o(fault));

  // The program leaves its results at C100.. (RAM offset 100).
  localparam int PROG_LEN = 58;
  logic [7:0] prog [PROG_LEN] = '{
      8'h31, 8'hF0, 8'hC3,                     // LD SP,C3F0
      8'h3E, 8'h5A, 8'h32, 8'h00, 8'hC0,       // (C000) = 5A
      8'h3A, 8'h00, 8'hC4, 8'h32, 8'h00, 8'hC1,  // C100 = (C400), 1 KiB mirror
      8'h3A, 8'h00, 8'hFC, 8'h32, 8'h01, 8'hC1,  // C101 = (FC00), top mirror
      8'h32, 8'h10, 8'h00,                     // write to cartridge space
      8'h3A, 8'h10, 8'h00, 8'h32, 8'h02, 8'hC1,  // C102 = (0010), unchanged
      8'hDB, 8'hC0, 8'h32, 8'h03, 8'hC1,       // C103 = IN (C0), pads
      8'hDB, 8'hFF, 8'h32, 8'h04, 8'hC1,       // C104 = IN (FF), odd mirror
      8'hDB, 8'h3F, 8'h32, 8'h05, 8'hC1,       // C105 = IN (3F), open bus
      8'h3E, 8'h9F, 8'hD3, 8'h7F, 8'hD3, 8'h40,  // two PSG writes, both mirrors
      8'h3E, 8'h01, 8'h32, 8'h06, 8'hC1,       // C106 = done
      8'h76, 8'h00, 8'h00};                    // HALT

  task automatic check(input int offset, input logic [7:0] want, input string what);
    if (dut.u_mem.ram[offset] !== want) begin
      $display("FAIL %s: %02h, expected %02h", what, dut.u_mem.ram[offset], want);
      errors++;
    end
  endtask

  int psg_stall = 0;
  always @(posedge clk) if (rst_n && !dut.psg_ready) psg_stall++;

  initial begin
    for (int i = 0; i < PROG_LEN; i++) begin
      @(negedge clk);
      cart_we = 1'b1;
      cart_waddr = 16'(i);
      cart_wdata = prog[i];
    end
    @(negedge clk);
    cart_we = 1'b0;
    pad1 = 6'b010001;                 // up, button 1
    pad2 = 6'b100110;                 // down, left, button 2
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    repeat (4000) @(negedge clk);

    check('h100, 8'h5A, "RAM mirror at C400");
    check('h101, 8'h5A, "RAM mirror at FC00");
    check('h102, prog[16], "cartridge is read-only");
    // DC: {P2 down, P2 up, P1 b2, b1, right, left, down, up}, active low.
    check('h103, 8'b01_101110, "joypad port DC");
    // DD: {1111, P2 b2, b1, right, left}.
    check('h104, 8'b1111_0110, "joypad port DD");
    check('h105, 8'hFF, "unused port");
    check('h106, 8'h01, "program finished");
    // Two writes, each 32 chip clocks of three master clocks.
    if (psg_stall < 180 || psg_stall > 198) begin
      $display("FAIL PSG stall: %0d master clocks", psg_stall);
      errors++;
    end
    if (fault) begin
      $display("FAIL CPU fault");
      errors++;
    end
    if (errors == 0) $display("PASS: SG-1000 board decode");
    else $fatal(1, "%0d errors", errors);
    $finish;
  end
endmodule
