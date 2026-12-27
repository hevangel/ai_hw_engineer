// InPort-style bus mouse of the 28800 cards (vgadoc): 23Ch selects a register
// (bit 7 resets), 23Dh reads or writes it, 23Eh reads the signature DEh/12h
// alternately; 238h-23Ah for the secondary address. Register 0 buttons and
// changes, 1 X, 2 Y, 7 mode (bit 5 hold, bit 4 timer interrupt, bits 2-0
// rate 30/50/100/200 Hz). Setting hold latches and restarts the counters.
// Behaviour is from secondary documentation (ASSUMPTION P6).
module ati_inport_mouse #(
    parameter int TICK_CLKS = 838_000      // clocks per 1/30 s
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       enable,
    input  logic       secondary,
    input  logic       io_wr,
    input  logic       io_rd,
    input  logic       aen,
    input  logic [9:0] io_addr,
    input  logic [7:0] bus_din,
    output logic [7:0] bus_dout,
    output logic       bus_dout_en,
    input  logic [1:0] xq,                 // quadrature {B, A}
    input  logic [1:0] yq,
    input  logic [2:0] button_n,           // {left, middle, right}, 0 = pressed
    output logic       irq
);
    logic [9:0] base;
    logic       hit;
    assign base = secondary ? 10'h238 : 10'h23C;
    assign hit  = enable && !aen && io_addr[9:2] == base[9:2] && io_addr[1:0] != 2'd3;

    logic [2:0]  index, buttons, buttons_h, changed;
    logic [7:0]  mode, x, y, x_h, y_h;
    logic        moved, moved_h, sig, rd_q, tick;
    logic [1:0]  xs, xp, ys, yp;
    logic [31:0] t, period;

    function automatic logic [7:0] step(input logic [1:0] prev, input logic [1:0] cur,
                                        input logic [7:0] cnt);
        unique case ({prev, cur})
            4'b0001, 4'b0111, 4'b1110, 4'b1000: step = cnt + 8'd1;
            4'b0010, 4'b1011, 4'b1101, 4'b0100: step = cnt - 8'd1;
            default: step = cnt;
        endcase
    endfunction

    assign buttons = ~button_n;            // {left, middle, right}, 1 = down
    always_comb begin
        unique case (mode[2:0])
            3'd1: period = 32'(TICK_CLKS);
            3'd2: period = 32'(TICK_CLKS * 3 / 5);
            3'd3: period = 32'(TICK_CLKS * 3 / 10);
            3'd4: period = 32'(TICK_CLKS * 3 / 20);
            default: period = 32'd0;
        endcase
    end

    logic wr_data, latch;
    assign wr_data = io_wr && hit && io_addr[1:0] == 2'd1 && index == 3'd7;
    assign latch   = wr_data && bus_din[5] && !mode[5];

    always_ff @(posedge clk) begin
        if (!rst_n || (io_wr && hit && io_addr[1:0] == 2'd0 && bus_din[7])) begin
            index <= '0; mode <= '0; x <= '0; y <= '0; x_h <= '0; y_h <= '0;
            moved <= 1'b0; moved_h <= 1'b0; buttons_h <= '0; changed <= '0;
            sig <= 1'b0; rd_q <= 1'b0; tick <= 1'b0; t <= '0;
            xs <= '0; xp <= '0; ys <= '0; yp <= '0;
        end else begin
            xs <= xq; xp <= xs; ys <= yq; yp <= ys;
            x <= step(xp, xs, x);
            y <= step(yp, ys, y);
            if (xp != xs || yp != ys) moved <= 1'b1;
            if (latch) begin
                x_h <= x; y_h <= y; x <= '0; y <= '0;
                moved_h <= moved; moved <= 1'b0;
                changed <= buttons ^ buttons_h; buttons_h <= buttons;
            end
            if (io_wr && hit && io_addr[1:0] == 2'd0) index <= bus_din[2:0];
            if (wr_data) mode <= bus_din;
            // the signature advances after each read
            rd_q <= io_rd && hit && io_addr[1:0] == 2'd2;
            if (rd_q && !(io_rd && hit && io_addr[1:0] == 2'd2)) sig <= !sig;
            tick <= 1'b0;
            if (period == 32'd0) t <= '0;
            else if (t >= period - 32'd1) begin t <= '0; tick <= 1'b1; end
            else t <= t + 32'd1;
        end
    end

    logic [7:0] reg_d;
    always_comb begin
        unique case (index)
            3'd0: reg_d = {1'b1, moved_h, changed, buttons_h};
            3'd1: reg_d = x_h;
            3'd2: reg_d = y_h;
            3'd7: reg_d = mode;
            default: reg_d = 8'h00;
        endcase
        unique case (io_addr[1:0])
            2'd0: bus_dout = {5'd0, index};
            2'd1: bus_dout = reg_d;
            default: bus_dout = sig ? 8'h12 : 8'hDE;
        endcase
    end
    assign bus_dout_en = io_rd && hit;
    assign irq = enable && mode[4] && tick;
endmodule
