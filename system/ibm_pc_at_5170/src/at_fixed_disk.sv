// Fixed-disk function of the IBM Personal Computer AT Fixed Disk and
// Diskette Drive Adapter (WD1003-compatible task file at 1F0h-1F7h, fixed
// disk control at 3F6h, drive address bits 6-0 at 3F7h, IRQ 14, -I/O CS16
// on 1F0h).
//
// Source: IBM PC AT Technical Reference 1502494 (March 1984), section
// "Fixed Disk and Diskette Adapter": Task File 1F0h-1F7h, Fixed Disk
// Register 3F6h (bit 3 head select 3 enable, bit 2 reset, bit 1 -IRQ enable),
// Digital Input Register 3F7h bits 6-0, and IBM AT REV1 BIOS DISK_SETUP /
// INT 13h / INT 76h.
//
// ASSUMPTION AT37 (updated): when hd_present_i == 2'b00 (no drive fitted),
// the adapter preserves the idle task-file contract (1F7h reads 00h, 1F1h
// reads 01h, 1F2h-1F6h read back what was written, 3F7h[6:0] reads 7Fh,
// IRQ 14 stays 0). When at least one drive is attached (|hd_present_i), the
// full WD1003 command state machine runs against the host decoded-sector
// media interface (ASSUMPTION AT3).
module at_fixed_disk #(
    parameter int unsigned CMD_DELAY_CLKS = 64
) (
    input  logic        clk_i,
    input  logic        reset_drv_i,
    // I/O channel slot.
    input  logic [19:0] a_i,
    input  logic [7:0]  d_i,
    output logic [7:0]  d_o,
    output logic        d_oe_o,
    input  logic [15:0] d16_i,
    output logic [15:0] d16_o,
    output logic        d16_oe_o,
    input  logic        ior_n_i,
    input  logic        iow_n_i,
    input  logic        aen_i,
    output logic        irq14_o,
    output logic [6:0]  hd_dir_o,
    // Decoded-sector media interface (2 drives: 0 = C:, 1 = D:).
    input  logic [1:0]  hd_present_i,
    input  logic [1:0]  hd_ro_i,
    input  logic [10:0] hd0_cyls_i,
    input  logic [10:0] hd1_cyls_i,
    input  logic [4:0]  hd0_heads_i,
    input  logic [4:0]  hd1_heads_i,
    input  logic [7:0]  hd0_spt_i,
    input  logic [7:0]  hd1_spt_i,
    output logic        hd_media_rd_o,
    output logic        hd_media_wr_o,
    output logic        hd_media_drive_o,
    output logic [23:0] hd_media_lba_o,
    output logic [8:0]  hd_media_byte_o,
    output logic [7:0]  hd_media_wdata_o,
    input  logic [7:0]  hd_media_rdata_i,
    input  logic        hd_media_err_i
);
    // Error register bits (1F1h read).
    localparam logic [7:0] ERR_DIAG_OK = 8'h01;
    localparam logic [7:0] ERR_ABRT    = 8'h04;
    localparam logic [7:0] ERR_IDNF    = 8'h10;
    localparam logic [7:0] ERR_UNC     = 8'h40;

    // Status register bits (1F7h read).
    localparam logic [7:0] STS_ERR  = 8'h01;
    localparam logic [7:0] STS_DRQ  = 8'h08;
    localparam logic [7:0] STS_DSC  = 8'h10;
    localparam logic [7:0] STS_DRDY = 8'h40;
    localparam logic [7:0] STS_BSY  = 8'h80;

    typedef enum logic [4:0] {
        ST_IDLE,
        ST_SRST,
        ST_DELAY,
        ST_CALC1,
        ST_CALC2,
        ST_MEDIA_RD,
        ST_PIO_RD,
        ST_PIO_WR,
        ST_MEDIA_WR,
        ST_VERIFY,
        ST_FMT_PREP,
        ST_PIO_FMT,
        ST_FMT_CALC1,
        ST_FMT_CALC2,
        ST_FMT_WR,
        ST_PIO_RBUF,
        ST_PIO_WBUF
    } state_t;

    state_t state;
    logic [7:0] reg_err, reg_sc, reg_sn, reg_cl, reg_ch, reg_dh, reg_cmd, reg_status;
    logic [7:0] ctl;
    logic       irq_pending, write_next_irq;
    logic       ior_q, iow_q;

    // Logical geometry set by Set Drive Parameters (91h).
    logic [1:0] drv_param_set;
    logic [4:0] drv_heads [0:1];
    logic [7:0] drv_spt   [0:1];

    // Sector buffer (512 bytes as even/odd 256-byte banks for 16-bit 1F0h).
    logic [7:0] buf_lo [0:255];
    logic [7:0] buf_hi [0:255];

    logic [7:0]  pio_idx;
    logic [8:0]  byte_idx;
    logic [8:0]  rem_sec;
    logic [7:0]  fmt_sec;
    logic [15:0] delay_cnt;
    logic [23:0] lba_cyl_h, cur_lba;
    logic [7:0]  held8;

    // Address decode (AEN low).
    logic sel_data, sel_tf, sel_ctl;
    assign sel_data = !aen_i && a_i[9:0] == 10'h1f0;
    assign sel_tf   = !aen_i && a_i[9:3] == 7'h3e && a_i[2:0] != 3'd0;
    assign sel_ctl  = !aen_i && a_i[9:0] == 10'h3f6;

    logic ior_fall, ior_rise, iow_fall;
    assign ior_fall = ior_q && !ior_n_i;
    assign ior_rise = !ior_q && ior_n_i;
    assign iow_fall = iow_q && !iow_n_i;

    logic ctl_nien, ctl_srst, ctl_hs3;
    assign ctl_nien = ctl[1];
    assign ctl_srst = ctl[2];
    assign ctl_hs3  = ctl[3];

    logic       any_present, cur_drive, cur_present, cur_ro;
    logic [10:0] cur_cyls;
    logic [4:0]  phys_heads, cur_heads;
    logic [7:0]  phys_spt, cur_spt;
    assign any_present = |hd_present_i;
    assign cur_drive   = reg_dh[4];
    assign cur_present = hd_present_i[cur_drive];
    assign cur_ro      = hd_ro_i[cur_drive];
    assign cur_cyls    = cur_drive ? hd1_cyls_i  : hd0_cyls_i;
    assign phys_heads  = cur_drive ? hd1_heads_i : hd0_heads_i;
    assign phys_spt    = cur_drive ? hd1_spt_i   : hd0_spt_i;
    assign cur_heads   = drv_param_set[cur_drive] ? drv_heads[cur_drive] : phys_heads;
    assign cur_spt     = drv_param_set[cur_drive] ? drv_spt[cur_drive]   : phys_spt;

    logic [3:0]  eff_head;
    logic [10:0] cyl;
    assign eff_head = ctl_hs3 ? reg_dh[3:0] : {1'b0, reg_dh[2:0]};
    assign cyl      = {reg_ch[2:0], reg_cl};

    logic cyl_valid, chs_valid;
    assign cyl_valid = (reg_ch[7:3] == 5'd0) && (cyl < cur_cyls);
    assign chs_valid = cyl_valid &&
                       ({1'b0, eff_head} < phys_heads) &&
                       (reg_sn != 8'd0) && (reg_sn <= phys_spt);

    logic [7:0] ready_status;
    assign ready_status = cur_present ? (STS_DRDY | STS_DSC) : 8'h00;

    // Next sector helpers.
    logic [8:0]  rem_sec_next;
    logic [7:0]  next_sn;
    logic [3:0]  next_hd;
    logic [15:0] next_cyl;
    assign rem_sec_next = rem_sec - 9'd1;
    always_comb begin
        next_sn  = reg_sn;
        next_hd  = eff_head;
        next_cyl = {reg_ch, reg_cl};
        if (reg_sn < cur_spt) begin
            next_sn = reg_sn + 8'd1;
        end else begin
            next_sn = 8'd1;
            if ({1'b0, eff_head} + 5'd1 < cur_heads) begin
                next_hd = eff_head + 4'd1;
            end else begin
                next_hd  = 4'd0;
                next_cyl = {reg_ch, reg_cl} + 16'd1;
            end
        end
    end

    // Status and task-file 8-bit read mux.
    logic [7:0] live8;
    always_comb begin
        live8 = 8'h00;
        if (!any_present) begin
            case (a_i[2:0])
                3'd1:    live8 = 8'h01;
                3'd2:    live8 = reg_sc;
                3'd3:    live8 = reg_sn;
                3'd4:    live8 = reg_cl;
                3'd5:    live8 = reg_ch;
                3'd6:    live8 = reg_dh;
                3'd7:    live8 = 8'h00;
                default: live8 = 8'h00;
            endcase
        end else if (reg_status[7]) begin
            live8 = reg_status;
        end else begin
            case (a_i[2:0])
                3'd1:    live8 = reg_err;
                3'd2:    live8 = reg_sc;
                3'd3:    live8 = reg_sn;
                3'd4:    live8 = reg_cl;
                3'd5:    live8 = reg_ch;
                3'd6:    live8 = reg_dh;
                3'd7:    live8 = reg_status;
                default: live8 = 8'h00;
            endcase
        end
    end

    assign d_o    = ior_q ? live8 : held8;
    assign d_oe_o = !ior_n_i && sel_tf;

    logic pio_read_active, pio_write_active;
    assign pio_read_active  = (state == ST_PIO_RD) || (state == ST_PIO_RBUF);
    assign pio_write_active = (state == ST_PIO_WR) || (state == ST_PIO_FMT) ||
                              (state == ST_PIO_WBUF);
    assign d16_o    = {buf_hi[pio_idx], buf_lo[pio_idx]};
    assign d16_oe_o = !ior_n_i && sel_data;

    assign irq14_o = irq_pending && !ctl_nien && !ctl_srst;

    // Digital Input Register (3F7h) bits 6-0: active-low write gate, head,
    // and one-hot drive select.
    assign hd_dir_o = !cur_present ? 7'h7f
                                   : {!(state == ST_MEDIA_WR || state == ST_FMT_WR),
                                      ~reg_dh[3:0], !cur_drive, cur_drive};

    // Host media bus outputs.
    assign hd_media_rd_o    = (state == ST_MEDIA_RD);
    assign hd_media_wr_o    = (state == ST_MEDIA_WR) || (state == ST_FMT_WR);
    assign hd_media_drive_o = cur_drive;
    assign hd_media_lba_o   = cur_lba;
    assign hd_media_byte_o  = byte_idx;
    assign hd_media_wdata_o = (state == ST_FMT_WR) ? 8'hf6
                            : (byte_idx[0] ? buf_hi[byte_idx[8:1]] : buf_lo[byte_idx[8:1]]);

    task automatic fail_cmd(input logic [7:0] err_val);
        begin
            reg_err     <= err_val;
            reg_status  <= ready_status | STS_ERR;
            irq_pending <= 1'b1;
            state       <= ST_IDLE;
        end
    endtask

    /* verilator lint_off MULTIDRIVEN */
    always_ff @(posedge clk_i) begin
        ior_q <= ior_n_i;
        iow_q <= iow_n_i;
        if (ior_fall) held8 <= live8;

        if (reset_drv_i) begin
            state         <= ST_IDLE;
            reg_err       <= ERR_DIAG_OK;
            reg_sc        <= any_present ? 8'h01 : 8'h00;
            reg_sn        <= any_present ? 8'h01 : 8'h00;
            reg_cl        <= 8'h00;
            reg_ch        <= 8'h00;
            reg_dh        <= any_present ? 8'ha0 : 8'h00;
            reg_cmd       <= 8'h00;
            reg_status    <= hd_present_i[0] ? (STS_DRDY | STS_DSC) : 8'h00;
            ctl           <= 8'h00;
            irq_pending   <= 1'b0;
            write_next_irq <= 1'b0;
            drv_param_set <= 2'b00;
            drv_heads[0]  <= 5'd0;
            drv_heads[1]  <= 5'd0;
            drv_spt[0]    <= 8'd0;
            drv_spt[1]    <= 8'd0;
            pio_idx       <= 8'd0;
            byte_idx      <= 9'd0;
            rem_sec       <= 9'd0;
            fmt_sec       <= 8'd0;
            delay_cnt     <= 16'd0;
            lba_cyl_h     <= 24'd0;
            cur_lba       <= 24'd0;
        end else begin
            // Reading 1F7h clears pending IRQ 14 (per AT Technical Reference).
            if (ior_fall && sel_tf && a_i[2:0] == 3'd7) begin
                irq_pending <= 1'b0;
            end

            // Control register 3F6h write.
            if (iow_fall && sel_ctl) begin
                ctl <= d_i;
                if (d_i[2]) begin
                    irq_pending <= 1'b0;
                    if (any_present) begin
                        reg_status <= STS_BSY;
                        state      <= ST_SRST;
                    end
                end
            end

            // Task-file writes (allowed when not busy and no drive, or when idle).
            if (iow_fall && sel_tf) begin
                if (!any_present) begin
                    case (a_i[2:0])
                        3'd2: reg_sc <= d_i;
                        3'd3: reg_sn <= d_i;
                        3'd4: reg_cl <= d_i;
                        3'd5: reg_ch <= d_i;
                        3'd6: reg_dh <= d_i;
                        default: ;
                    endcase
                end else if (!reg_status[7]) begin
                    case (a_i[2:0])
                        3'd2: reg_sc <= d_i;
                        3'd3: reg_sn <= d_i;
                        3'd4: reg_cl <= d_i;
                        3'd5: reg_ch <= d_i;
                        3'd6: begin
                            reg_dh <= d_i;
                            if (state == ST_IDLE) begin
                                reg_status <= (hd_present_i[d_i[4]] ? (STS_DRDY | STS_DSC) : 8'h00);
                            end
                        end
                        3'd7: begin
                            if (state == ST_IDLE && !ctl_srst) begin
                                reg_cmd        <= d_i;
                                reg_err        <= 8'h00;
                                irq_pending    <= 1'b0;
                                write_next_irq <= 1'b0;
                                reg_status     <= STS_BSY;
                                pio_idx        <= 8'd0;
                                byte_idx       <= 9'd0;
                                delay_cnt      <= 16'(CMD_DELAY_CLKS);
                                casez (d_i)
                                    8'h1?: state <= ST_DELAY;
                                    8'h20, 8'h21, 8'h30, 8'h31, 8'h40, 8'h41: begin
                                        rem_sec <= (reg_sc == 8'd0) ? 9'd256 : {1'b0, reg_sc};
                                        state   <= ST_CALC1;
                                    end
                                    8'h50: begin
                                        fmt_sec <= 8'd1;
                                        state   <= ST_FMT_PREP;
                                    end
                                    8'h7?: state <= ST_DELAY;
                                    8'h90, 8'h91: state <= ST_DELAY;
                                    8'he4, 8'he8: begin
                                        delay_cnt <= 16'd1;
                                        state     <= ST_DELAY;
                                    end
                                    default: state <= ST_DELAY;
                                endcase
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // Command/transfer state machine (active when any drive is attached).
            if (any_present) begin
                case (state)
                    ST_SRST: begin
                        if (!ctl_srst) begin
                            reg_err       <= ERR_DIAG_OK;
                            reg_sc        <= 8'h01;
                            reg_sn        <= 8'h01;
                            reg_cl        <= 8'h00;
                            reg_ch        <= 8'h00;
                            reg_dh        <= 8'ha0;
                            reg_status    <= hd_present_i[0] ? (STS_DRDY | STS_DSC) : 8'h00;
                            irq_pending   <= 1'b0;
                            drv_param_set <= 2'b00;
                            state         <= ST_IDLE;
                        end
                    end

                    ST_DELAY: begin
                        if (delay_cnt != 16'd0) begin
                            delay_cnt <= delay_cnt - 16'd1;
                        end else begin
                            casez (reg_cmd)
                                8'h1?: begin
                                    if (!cur_present) fail_cmd(ERR_ABRT);
                                    else begin
                                        reg_cl      <= 8'h00;
                                        reg_ch      <= 8'h00;
                                        reg_status  <= STS_DRDY | STS_DSC;
                                        irq_pending <= 1'b1;
                                        state       <= ST_IDLE;
                                    end
                                end
                                8'h7?: begin
                                    if (!cur_present) fail_cmd(ERR_ABRT);
                                    else if (!cyl_valid) fail_cmd(ERR_IDNF);
                                    else begin
                                        reg_status  <= STS_DRDY | STS_DSC;
                                        irq_pending <= 1'b1;
                                        state       <= ST_IDLE;
                                    end
                                end
                                8'h90: begin
                                    reg_err     <= ERR_DIAG_OK;
                                    reg_sc      <= 8'h01;
                                    reg_sn      <= 8'h01;
                                    reg_cl      <= 8'h00;
                                    reg_ch      <= 8'h00;
                                    reg_dh      <= 8'ha0;
                                    reg_status  <= hd_present_i[0] ? (STS_DRDY | STS_DSC) : 8'h00;
                                    irq_pending <= 1'b1;
                                    state       <= ST_IDLE;
                                end
                                8'h91: begin
                                    if (reg_sc == 8'd0) fail_cmd(ERR_ABRT);
                                    else begin
                                        drv_heads[cur_drive]     <= {1'b0, reg_dh[3:0]} + 5'd1;
                                        drv_spt[cur_drive]       <= reg_sc;
                                        drv_param_set[cur_drive] <= 1'b1;
                                        reg_status  <= cur_present ? (STS_DRDY | STS_DSC) : 8'h00;
                                        irq_pending <= 1'b1;
                                        state       <= ST_IDLE;
                                    end
                                end
                                8'he4: begin
                                    if (!cur_present) fail_cmd(ERR_ABRT);
                                    else begin
                                        reg_status  <= STS_DRDY | STS_DSC | STS_DRQ;
                                        irq_pending <= 1'b1;
                                        state       <= ST_PIO_RBUF;
                                    end
                                end
                                8'he8: begin
                                    if (!cur_present) fail_cmd(ERR_ABRT);
                                    else begin
                                        reg_status <= STS_DRDY | STS_DSC | STS_DRQ;
                                        state      <= ST_PIO_WBUF;
                                    end
                                end
                                default: fail_cmd(ERR_ABRT);
                            endcase
                        end
                    end

                    ST_CALC1: begin
                        if (!cur_present) begin
                            fail_cmd(ERR_ABRT);
                        end else if (((reg_cmd & 8'hfe) == 8'h30) && cur_ro) begin
                            fail_cmd(ERR_ABRT);
                        end else if (!chs_valid) begin
                            fail_cmd(ERR_IDNF);
                        end else begin
                            lba_cyl_h <= 24'(cyl) * 24'(phys_heads) + 24'(eff_head);
                            state     <= ST_CALC2;
                        end
                    end

                    ST_CALC2: begin
                        cur_lba  <= lba_cyl_h * 24'(phys_spt) + 24'(reg_sn - 8'd1);
                        byte_idx <= 9'd0;
                        pio_idx  <= 8'd0;
                        if ((reg_cmd & 8'hfe) == 8'h20) begin
                            state <= ST_MEDIA_RD;
                        end else if ((reg_cmd & 8'hfe) == 8'h30) begin
                            reg_status <= STS_DRDY | STS_DSC | STS_DRQ;
                            if (write_next_irq) irq_pending <= 1'b1;
                            state <= ST_PIO_WR;
                        end else begin
                            state <= ST_VERIFY;
                        end
                    end

                    ST_MEDIA_RD: begin
                        if (hd_media_err_i) begin
                            fail_cmd(ERR_UNC);
                        end else begin
                            if (!byte_idx[0]) buf_lo[byte_idx[8:1]] <= hd_media_rdata_i;
                            else              buf_hi[byte_idx[8:1]] <= hd_media_rdata_i;
                            if (byte_idx == 9'd511) begin
                                pio_idx     <= 8'd0;
                                reg_status  <= STS_DRDY | STS_DSC | STS_DRQ;
                                irq_pending <= 1'b1;
                                state       <= ST_PIO_RD;
                            end else begin
                                byte_idx <= byte_idx + 9'd1;
                            end
                        end
                    end

                    ST_PIO_RD: begin
                        if (ior_rise && sel_data) begin
                            if (pio_idx == 8'd255) begin
                                reg_sc  <= rem_sec_next[7:0];
                                rem_sec <= rem_sec_next;
                                if (rem_sec_next != 9'd0) begin
                                    reg_sn      <= next_sn;
                                    reg_dh[3:0] <= next_hd;
                                    {reg_ch, reg_cl} <= next_cyl;
                                    reg_status  <= STS_BSY;
                                    state       <= ST_CALC1;
                                end else begin
                                    reg_status <= STS_DRDY | STS_DSC;
                                    state      <= ST_IDLE;
                                end
                            end else begin
                                pio_idx <= pio_idx + 8'd1;
                            end
                        end
                    end

                    ST_PIO_WR: begin
                        if (iow_fall && sel_data) begin
                            buf_lo[pio_idx] <= d16_i[7:0];
                            buf_hi[pio_idx] <= d16_i[15:8];
                            if (pio_idx == 8'd255) begin
                                byte_idx   <= 9'd0;
                                reg_status <= STS_BSY;
                                state      <= ST_MEDIA_WR;
                            end else begin
                                pio_idx <= pio_idx + 8'd1;
                            end
                        end
                    end

                    ST_MEDIA_WR: begin
                        if (hd_media_err_i) begin
                            fail_cmd(ERR_ABRT);
                        end else if (byte_idx == 9'd511) begin
                            reg_sc  <= rem_sec_next[7:0];
                            rem_sec <= rem_sec_next;
                            if (rem_sec_next != 9'd0) begin
                                reg_sn         <= next_sn;
                                reg_dh[3:0]    <= next_hd;
                                {reg_ch, reg_cl} <= next_cyl;
                                write_next_irq <= 1'b1;
                                reg_status     <= STS_BSY;
                                state          <= ST_CALC1;
                            end else begin
                                irq_pending <= 1'b1;
                                reg_status  <= STS_DRDY | STS_DSC;
                                state       <= ST_IDLE;
                            end
                        end else begin
                            byte_idx <= byte_idx + 9'd1;
                        end
                    end

                    ST_VERIFY: begin
                        reg_sc  <= rem_sec_next[7:0];
                        rem_sec <= rem_sec_next;
                        if (rem_sec_next != 9'd0) begin
                            reg_sn      <= next_sn;
                            reg_dh[3:0] <= next_hd;
                            {reg_ch, reg_cl} <= next_cyl;
                            state       <= ST_CALC1;
                        end else begin
                            irq_pending <= 1'b1;
                            reg_status  <= STS_DRDY | STS_DSC;
                            state       <= ST_IDLE;
                        end
                    end

                    ST_FMT_PREP: begin
                        if (!cur_present || cur_ro) begin
                            fail_cmd(ERR_ABRT);
                        end else if (!cyl_valid || ({1'b0, eff_head} >= phys_heads)) begin
                            fail_cmd(ERR_IDNF);
                        end else begin
                            reg_status <= STS_DRDY | STS_DSC | STS_DRQ;
                            state      <= ST_PIO_FMT;
                        end
                    end

                    ST_PIO_FMT: begin
                        if (iow_fall && sel_data) begin
                            buf_lo[pio_idx] <= d16_i[7:0];
                            buf_hi[pio_idx] <= d16_i[15:8];
                            if (pio_idx == 8'd255) begin
                                reg_status <= STS_BSY;
                                state      <= ST_FMT_CALC1;
                            end else begin
                                pio_idx <= pio_idx + 8'd1;
                            end
                        end
                    end

                    ST_FMT_CALC1: begin
                        lba_cyl_h <= 24'(cyl) * 24'(phys_heads) + 24'(eff_head);
                        state     <= ST_FMT_CALC2;
                    end

                    ST_FMT_CALC2: begin
                        cur_lba  <= lba_cyl_h * 24'(phys_spt) + 24'(fmt_sec - 8'd1);
                        byte_idx <= 9'd0;
                        state    <= ST_FMT_WR;
                    end

                    ST_FMT_WR: begin
                        if (hd_media_err_i) begin
                            fail_cmd(ERR_ABRT);
                        end else if (byte_idx == 9'd511) begin
                            if (fmt_sec >= phys_spt) begin
                                irq_pending <= 1'b1;
                                reg_status  <= STS_DRDY | STS_DSC;
                                state       <= ST_IDLE;
                            end else begin
                                fmt_sec <= fmt_sec + 8'd1;
                                state   <= ST_FMT_CALC1;
                            end
                        end else begin
                            byte_idx <= byte_idx + 9'd1;
                        end
                    end

                    ST_PIO_RBUF: begin
                        if (ior_rise && sel_data) begin
                            if (pio_idx == 8'd255) begin
                                reg_status <= STS_DRDY | STS_DSC;
                                state      <= ST_IDLE;
                            end else begin
                                pio_idx <= pio_idx + 8'd1;
                            end
                        end
                    end

                    ST_PIO_WBUF: begin
                        if (iow_fall && sel_data) begin
                            buf_lo[pio_idx] <= d16_i[7:0];
                            buf_hi[pio_idx] <= d16_i[15:8];
                            if (pio_idx == 8'd255) begin
                                reg_status  <= STS_DRDY | STS_DSC;
                                irq_pending <= 1'b1;
                                state       <= ST_IDLE;
                            end else begin
                                pio_idx <= pio_idx + 8'd1;
                            end
                        end
                    end

                    default: ;
                endcase
            end
        end
    end
    /* verilator lint_on MULTIDRIVEN */

    logic unused;
    assign unused = ^{a_i[19:10], ctl[7:4], ctl[0], pio_read_active, pio_write_active};

`ifdef FORMAL
    logic past_valid = 1'b0;
    always_ff @(posedge clk_i) begin
        past_valid <= 1'b1;
        if (!past_valid) assume (reset_drv_i);
        if (past_valid && !reset_drv_i) begin
            assert (!(d_oe_o && d16_oe_o));
            assert (!irq14_o || (!ctl_nien && !ctl_srst));
            assert (!(hd_media_rd_o && hd_media_wr_o));
            assert (!(reg_status[7] && reg_status[3]));
        end
    end
`endif
endmodule
