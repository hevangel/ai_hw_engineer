// Microsoft-compatible bus mouse interface as vgadoc documents ATI's 18820:
// ports 23Ch-23Fh (or 238h-23Bh), quadrature inputs, X/Y counters read as
// nibbles, hold bit, interrupt enable. The manual (ch. 11) says the card has
// a Microsoft bus mouse compatible interface; the register behaviour is from
// secondary documentation (ASSUMPTION A14) and the interrupt rate is a
// parameter (30 Hz nominal).
module ati_vga_mouse #(
    parameter int TICK_CLKS = 838_000
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       enable,        // selected in the card configuration
    input  logic       secondary,     // 238h instead of 23Ch
    input  logic [3:0] irq_sel,       // one-hot IRQ 2..5 strap, read at port C
    input  logic       io_wr,
    input  logic       io_rd,
    input  logic       aen,
    input  logic [9:0] io_addr,
    input  logic [7:0] bus_din,
    output logic [7:0] bus_dout,
    output logic       bus_dout_en,
    input  logic [1:0] xq,            // quadrature {B, A}
    input  logic [1:0] yq,
    input  logic [2:0] button_n,      // {left, middle, right}, 0 = pressed
    output logic       irq
);
    logic [9:0] base;
    logic       hit;
    logic [1:0] port;
    assign base = secondary ? 10'h238 : 10'h23C;
    assign hit  = enable && !aen && io_addr[9:2] == base[9:2];
    assign port = io_addr[1:0];

    logic [7:0] x, y, x_h, y_h, port_b, ctrl, cfg;
    logic [1:0] xs, xp, ys, yp;
    logic       tick;
    logic [31:0] t;

    // one count per quadrature edge; A leads B counts up
    function automatic logic [7:0] step(input logic [1:0] prev, input logic [1:0] cur,
                                        input logic [7:0] cnt);
        unique case ({prev, cur})
            4'b0001, 4'b0111, 4'b1110, 4'b1000: step = cnt + 8'd1;
            4'b0010, 4'b1011, 4'b1101, 4'b0100: step = cnt - 8'd1;
            default: step = cnt;
        endcase
    endfunction

    logic hold;
    assign hold = ctrl[7];
    logic hold_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            x <= '0; y <= '0; x_h <= '0; y_h <= '0; port_b <= '0;
            ctrl <= 8'h10; cfg <= '0; t <= '0; tick <= 1'b0; hold_q <= 1'b0;
            xs <= '0; xp <= '0; ys <= '0; yp <= '0;
        end else begin
            xs <= xq; xp <= xs; ys <= yq; yp <= ys;
            x <= step(xp, xs, x);
            y <= step(yp, ys, y);
            hold_q <= hold;
            if (hold && !hold_q) begin          // latch and restart the counters
                x_h <= x; y_h <= y; x <= '0; y <= '0;
            end
            if (t >= 32'(TICK_CLKS - 1)) begin t <= '0; tick <= 1'b1; end
            else                         begin t <= t + 32'd1; tick <= 1'b0; end
            if (io_wr && hit) begin
                unique case (port)
                    2'd1: port_b <= bus_din;
                    2'd2: ctrl <= bus_din;
                    2'd3: begin
                        cfg <= bus_din;
                        // 8255 bit set/reset on port C (Microsoft bus mouse)
                        if (!bus_din[7]) ctrl[bus_din[3:1]] <= bus_din[0];
                    end
                    default: ;
                endcase
            end
        end
    end

    logic [3:0] nib;
    logic [7:0] x_v, y_v;
    assign x_v = hold ? x_h : x;
    assign y_v = hold ? y_h : y;
    always_comb begin
        unique case (ctrl[6:5])
            2'd0: nib = x_v[3:0];
            2'd1: nib = x_v[7:4];
            2'd2: nib = y_v[3:0];
            2'd3: nib = y_v[7:4];
        endcase
        unique case (port)
            2'd0: bus_dout = {button_n[2], button_n[1], button_n[0], 1'b0, nib};
            2'd1: bus_dout = port_b;
            2'd2: bus_dout = {ctrl[7:4], irq_sel};
            2'd3: bus_dout = cfg;
        endcase
    end
    assign bus_dout_en = io_rd && hit;
    assign irq = enable && !ctrl[4] && tick;
endmodule
