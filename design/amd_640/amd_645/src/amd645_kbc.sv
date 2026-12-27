// Integrated keyboard and PS/2 mouse controller, 82C42 compatible (ports 60h
// and 64h, data sheet 21095B section 7.2.1). The keyboard and mouse links are
// byte interfaces: a byte is offered with *_valid and taken when *_ready.
// ASSUMPTION B11: commands complete in one clock, so IBF always reads 0;
// A1h/AFh return 00h, C0h returns 03h, and output port bit 0 written low
// resets the processor (the usual 8042 meaning).
`default_nettype none
module amd645_kbc (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic       wr,             // one cycle
    input  wire logic       rd,             // one cycle, after rdata is used
    input  wire logic       port64,         // else port 60h
    input  wire logic [7:0] wdata,
    output logic [7:0]      rdata,

    input  wire logic       kbd_valid,
    input  wire logic [7:0] kbd_data,
    output logic            kbd_ready,
    output logic            kbd_tx_valid,
    output logic [7:0]      kbd_tx,
    input  wire logic       mouse_valid,
    input  wire logic [7:0] mouse_data,
    output logic            mouse_ready,
    output logic            mouse_tx_valid,
    output logic [7:0]      mouse_tx,

    input  wire logic       keylock_n,      // 1 = unlocked
    output logic            irq1,
    output logic            irq12,
    output logic            a20,
    output logic            cpu_reset       // one cycle
);
    logic [7:0] ctl, obuf, pending;
    logic       obf, from_mouse, last_cmd, brk;

    // Scan code set 2 to set 1, as the 8042 translates when 20h bit 6 is set.
    function automatic logic [7:0] xlate(input logic [6:0] c);
        xlate = 8'h00;
        unique case (c[6:4])
            3'd0: xlate = 8'(128'hff43413f3d3b3c58644442403e0f2959 >> (8 * (15 - c[3:0])));
            3'd1: xlate = 8'(128'h65382a701d10025a66712c1f1e11035b >> (8 * (15 - c[3:0])));
            3'd2: xlate = 8'(128'h672e2d201205045c68392f211413065d >> (8 * (15 - c[3:0])));
            3'd3: xlate = 8'(128'h693130232215075e6a7232241608095f >> (8 * (15 - c[3:0])));
            3'd4: xlate = 8'(128'h6b332517180b0a606c34352627190c61 >> (8 * (15 - c[3:0])));
            3'd5: xlate = 8'(128'h6d7328741a0d626e3a361c1b752b6376 >> (8 * (15 - c[3:0])));
            3'd6: xlate = 8'(128'h55567778797a0e7b7c4f7d4b477e7f6f >> (8 * (15 - c[3:0])));
            default: xlate = 8'(128'h5253504c4d480145574e514a37494654 >> (8 * (15 - c[3:0])));
        endcase
    endfunction

    assign kbd_ready   = !obf && !ctl[4] && !wr;
    assign mouse_ready = !obf && !ctl[5] && !wr && !(kbd_valid && kbd_ready);
    assign irq1  = obf && !from_mouse && ctl[0];
    assign irq12 = obf && from_mouse && ctl[1];
    assign rdata = port64 ? {2'b00, obf && from_mouse, keylock_n, last_cmd,
                             ctl[2], 1'b0, obf}
                          : obuf;

    task automatic put(input logic [7:0] v, input logic mouse);
        obuf <= v; obf <= 1'b1; from_mouse <= mouse;
    endtask

    always_ff @(posedge clk) begin
        kbd_tx_valid   <= 1'b0;
        mouse_tx_valid <= 1'b0;
        cpu_reset      <= 1'b0;
        if (!rst_n) begin
            ctl <= 8'h40; obuf <= 8'h00; pending <= 8'h00; obf <= 1'b0;
            from_mouse <= 1'b0; last_cmd <= 1'b0; brk <= 1'b0;
            a20 <= 1'b1;                    // ASSUMPTION B13: port pins high
            kbd_tx <= 8'h00; mouse_tx <= 8'h00;
        end else if (wr && port64) begin
            last_cmd <= 1'b1;
            pending  <= 8'h00;
            unique case (wdata)
                8'h20: put(ctl, 1'b0);
                8'h60, 8'hD1, 8'hD2, 8'hD3, 8'hD4: pending <= wdata;
                8'hA1, 8'hAF, 8'hA9, 8'hAB: put(8'h00, 1'b0);
                8'hA4: put(8'hF1, 1'b0);                  // no password
                8'hA7: ctl[5] <= 1'b1;
                8'hA8: ctl[5] <= 1'b0;
                8'hAA: begin put(8'h55, 1'b0); ctl[2] <= 1'b1; end
                8'hAD: ctl[4] <= 1'b1;
                8'hAE: ctl[4] <= 1'b0;
                8'hC0: put(8'h03, 1'b0);
                8'hCA: put(8'h01, 1'b0);                  // PS/2 mode
                8'hD0: put({2'b11, irq12, irq1, 2'b11, a20, 1'b1}, 1'b0);
                8'hE0: put(8'h03, 1'b0);
                default:                                  // Fxh: pulse P20 low
                    if (wdata[7:4] == 4'hF) cpu_reset <= !wdata[0];
            endcase
        end else if (wr) begin
            last_cmd <= 1'b0;
            pending  <= 8'h00;
            unique case (pending)
                8'h60: ctl <= {1'b0, wdata[6:0]};
                8'hD1: begin a20 <= wdata[1]; cpu_reset <= !wdata[0]; end
                8'hD2: put(wdata, 1'b0);
                8'hD3: put(wdata, 1'b1);
                8'hD4: begin mouse_tx <= wdata; mouse_tx_valid <= 1'b1; ctl[5] <= 1'b0; end
                default: begin kbd_tx <= wdata; kbd_tx_valid <= 1'b1; ctl[4] <= 1'b0; end
            endcase
        end else if (rd && !port64) begin
            obf <= 1'b0;
        end else if (kbd_valid && kbd_ready) begin
            if (ctl[6] && kbd_data == 8'hF0)
                brk <= 1'b1;                              // break prefix
            else begin
                brk <= 1'b0;
                if (!ctl[6]) put(kbd_data, 1'b0);
                else if (kbd_data[7])
                    put(kbd_data == 8'h83 ? {brk, 7'h41}
                        : kbd_data == 8'h84 ? {brk, 7'h54} : kbd_data, 1'b0);
                else
                    put(xlate(kbd_data[6:0]) | {brk, 7'h00}, 1'b0);
            end
        end else if (mouse_valid && mouse_ready) begin
            put(mouse_data, 1'b1);
        end
    end
endmodule
`default_nettype wire
