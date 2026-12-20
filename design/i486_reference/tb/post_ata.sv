// Primary ATA master for the boot fixture. The firmware uses polled PIO16.
module post_ata #(
    parameter int CYLINDERS = 65, HEADS = 16, SECTORS_PER_TRACK = 63,
    parameter int DISK_SECTORS = 65536,
    parameter bit WRITABLE = 0
) (
    input logic clk, rst_n, enabled,
    input string image_path,
    input logic valid, write_cycle,
    input logic [15:0] address,
    input logic [3:0] be,
    input logic [31:0] wdata,
    output logic selected,
    output logic [31:0] rdata,
    output int identifies, sectors_read,
    output logic read_mbr, irq
);
    localparam int SECTOR_BYTES = 512;
    logic [7:0] disk [DISK_SECTORS * SECTOR_BYTES];
    typedef enum logic [1:0] {Idle, Identify, ReadSectors, WriteSectors} command_t;
    command_t transfer;
    logic reset_busy, irq_pending, irq_disabled;
    logic [7:0] count_reg, sector_reg, cyl_lo, cyl_hi, head_reg;
    logic [7:0] status;
    int lba, remaining, word_index;

    assign irq = enabled && irq_pending && !irq_disabled;
    assign selected = address == 16'h1f0 || address == 16'h1f4 || address == 16'h3f4;
    assign status = head_reg[4] ? 8'h00 : reset_busy ? 8'h80 :
                    transfer == Idle ? 8'h50 : 8'h58;

    function automatic logic [15:0] identify_word(input int index);
        case (index)
            0: return 16'h0040;
            1: return 16'(CYLINDERS);
            3: return 16'(HEADS);
            5: return 16'(SECTOR_BYTES);
            6: return 16'(SECTORS_PER_TRACK);
            27: return "i4";
            28: return "86";
            29: return " P";
            30: return "OS";
            31: return "T ";
            32: return "di";
            33: return "sk";
            34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46: return "  ";
            49: return 16'h0200;
            60: return 16'(DISK_SECTORS);
            61: return 16'(DISK_SECTORS >> 16);
            80: return 16'h0008;
            default: return 0;
        endcase
    endfunction

    always_comb begin
        rdata = '1;
        if (enabled) begin
            case (address)
                16'h1f0: begin
                    if (!head_reg[4]) begin
                        rdata[31:16] = {sector_reg, count_reg};
                        // The low two byte lanes belong to the data register on INSW.
                        if (valid && !write_cycle && be == 4'b0011) begin
                            case (transfer)
                                Identify: rdata[15:0] = identify_word(word_index);
                                ReadSectors: rdata[15:0] =
                                    {disk[lba*SECTOR_BYTES + 2*word_index + 1],
                                     disk[lba*SECTOR_BYTES + 2*word_index]};
                                default: ;
                            endcase
                        end
                    end
                end
                16'h1f4: rdata = {status, head_reg, cyl_hi, cyl_lo};
                16'h3f4: rdata[23:16] = status;
                default: ;
            endcase
        end
    end

    task automatic advance_sector;
        if (remaining == 1)
            transfer <= Idle;
        else begin
            lba <= lba + 1;
            remaining <= remaining - 1;
        end
        irq_pending <= 1;
    endtask

    always @(posedge clk) begin
        if (!rst_n) begin
            if (enabled) begin
                int fd;
                fd = $fopen(image_path, "rb");
                assert (fd != 0) else $fatal(1, "cannot open ATA disk image");
                assert ($fread(disk, fd) == $size(disk) && $fgetc(fd) == -1)
                    else $fatal(1, "wrong ATA disk image size");
                $fclose(fd);
            end
            transfer <= Idle;
            reset_busy <= 0;
            irq_pending <= 0;
            irq_disabled <= 1;
            count_reg <= 1;
            sector_reg <= 1;
            cyl_lo <= 0;
            cyl_hi <= 0;
            head_reg <= 0;
            identifies <= 0;
            sectors_read <= 0;
            read_mbr <= 0;
            lba <= 0;
            remaining <= 0;
            word_index <= 0;
        end else if (enabled && valid && selected) begin
            if (write_cycle && address == 16'h1f0 && be == 4'b0011) begin
                assert (WRITABLE && transfer == WriteSectors && !head_reg[4])
                    else $fatal(1, "unexpected ATA data write");
                disk[lba*SECTOR_BYTES + 2*word_index] <= wdata[7:0];
                disk[lba*SECTOR_BYTES + 2*word_index + 1] <= wdata[15:8];
                if (word_index == SECTOR_BYTES/2 - 1) begin
                    word_index <= 0;
                    advance_sector();
                end else begin
                    word_index <= word_index + 1;
                end
            end else if (write_cycle) begin
                assert ($onehot(be) && !(address == 16'h1f0 && be[0]))
                    else $fatal(1, "unsupported ATA write at %04x with byte enables %b", address, be);
                case (address)
                    16'h3f4: if (be[2]) begin
                        reset_busy <= wdata[18];
                        irq_disabled <= wdata[17];
                        if (wdata[18]) begin
                            count_reg <= 1;
                            sector_reg <= 1;
                            cyl_lo <= 0;
                            cyl_hi <= 0;
                            transfer <= Idle;
                            irq_pending <= 0;
                        end
                    end
                    // Task-file parameter writes reach both device positions.
                    16'h1f0: begin
                        if (be[2]) count_reg <= wdata[23:16];
                        if (be[3]) sector_reg <= wdata[31:24];
                    end
                    16'h1f4: begin
                        if (be[2]) head_reg <= wdata[23:16];
                        if (be[0]) cyl_lo <= wdata[7:0];
                        if (be[1]) cyl_hi <= wdata[15:8];
                        if (be[3] && !head_reg[4]) begin
                            assert (transfer == Idle && !reset_busy)
                                else $fatal(1, "ATA command while busy");
                            word_index <= 0;
                            case (wdata[31:24])
                                8'hec: begin transfer <= Identify; irq_pending <= 1; end
                                8'h10, 8'h91: irq_pending <= 1; // Recalibrate and initialize parameters.
                                8'h20, 8'h30: begin
                                    int start_lba, count;
                                    assert (WRITABLE || wdata[31:24] == 8'h20)
                                        else $fatal(1, "ATA write command on a read-only disk");
                                    count = count_reg == 0 ? 256 : int'(count_reg);
                                    if (head_reg[6]) begin
                                        start_lba = int'({head_reg[3:0], cyl_hi, cyl_lo, sector_reg});
                                    end else begin
                                        assert (sector_reg > 0 && int'(sector_reg) <= SECTORS_PER_TRACK)
                                            else $fatal(1, "invalid ATA CHS sector %0d (device/head %02x)", sector_reg, head_reg);
                                        start_lba = (int'({cyl_hi, cyl_lo}) * HEADS + int'(head_reg[3:0])) *
                                                    SECTORS_PER_TRACK + int'(sector_reg) - 1;
                                    end
                                    assert (start_lba + count <= DISK_SECTORS)
                                        else $fatal(1, "ATA read beyond disk: LBA %0d count %0d", start_lba, count);
                                    lba <= start_lba;
                                    remaining <= count;
                                    transfer <= wdata[31:24] == 8'h20 ? ReadSectors : WriteSectors;
                                    irq_pending <= wdata[31:24] == 8'h20;
                                end
                                default: $fatal(1, "unsupported ATA command %02x", wdata[31:24]);
                            endcase
                        end
                    end
                    default: ;
                endcase
            end else if (address == 16'h1f4 && be[3]) begin
                irq_pending <= 0;
            end else if (address == 16'h1f0 && be[0]) begin
                assert (be == 4'b0011 && transfer != Idle && !head_reg[4])
                    else $fatal(1, "unexpected ATA data read");
                if (word_index == SECTOR_BYTES/2 - 1) begin
                    word_index <= 0;
                    if (transfer == Identify) begin
                        identifies <= identifies + 1;
                        transfer <= Idle;
                    end else begin
                        sectors_read <= sectors_read + 1;
                        if (lba == 0) read_mbr <= 1;
                        if (remaining == 1) transfer <= Idle;
                        else begin
                            lba <= lba + 1;
                            remaining <= remaining - 1;
                            irq_pending <= 1;
                        end
                    end
                end else begin
                    word_index <= word_index + 1;
                end
            end
        end
    end
endmodule
