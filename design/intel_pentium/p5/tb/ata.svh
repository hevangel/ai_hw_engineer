// Read-only primary master with track-bounded CHS transfers.
string disk_path;
int ata_remaining, ata_lba, disk_fd, ata_index, identifies, reads, pio_words;
logic [7:0] ata_regs [8];
logic [7:0] sector [512];
logic [7:0] ata_command;
logic ata_busy;

task automatic ata_reset;
    disk_fd = $fopen(disk_path,"rb");
    if (disk_fd == 0) $fatal(1,"cannot open disk");
    ata_regs = '{0,0,1,1,0,0,0,0};
    ata_busy = 0;
    ata_command = 0;
    ata_index = 0;
    ata_remaining = 0;
    ata_lba = 0;
    identifies = 0;
    reads = 0;
    pio_words = 0;
endtask

function automatic logic [15:0] ata_input(input logic [15:0] p);
    if (ata_regs[6][4]) return p == 16'h1f2 || p == 16'h1f3 ? 255 : 0;
    if (p == 16'h1f7 || p == 16'h3f6)
        return ata_busy ? 128 : ata_command != 0 ? 88 : 80;
    if (p != 16'h1f0) return {8'b0,ata_regs[p[2:0]]};
    if (ata_command == 8'h20)
        return {sector[2*ata_index+1],sector[2*ata_index]};
    case (ata_index)
        0: return 64;
        1: return 615;
        3: return 4;
        5,49: return 512;
        6: return 17;
        27: return "P5";
        60: return 41820;
        80: return 8;
        default: return ata_index >= 28 && ata_index <= 46 ? 16'h2020 : 0;
    endcase
endfunction

task automatic load_sector;
    if ($fseek(disk_fd,ata_lba*512,0) != 0 || $fread(sector,disk_fd) != 512)
        $fatal(1,"short sector %d",ata_lba);
endtask

task automatic finish_word;
    ata_index++;
    pio_words++;
    if (ata_index == 256) begin
        ata_index = 0;
        ata_remaining--;
        if (ata_remaining == 0) ata_command = 0;
        else begin
            ata_lba++;
            load_sector();
        end
    end
endtask

task automatic compare_disk(input int lba, input int address, input int count, input int skip = 0);
    logic [7:0] expected [512];
    if ($fseek(disk_fd,lba*512,0) != 0) $fatal(1,"disk seek failed");
    for (int i=0;i<count;i++) begin
        if ($fread(expected,disk_fd) != 512) $fatal(1,"disk read failed");
        for (int j=(i == 0 ? skip : 0);j<512;j++)
            if (ram[address+512*i+j-skip] != expected[j]) $fatal(1,"LBA %d byte %d",lba+i,j);
    end
endtask

task automatic ata_output(input logic [15:0] p, input logic [7:0] v);
    if (p == 16'h3f6) begin
        ata_busy = v[2];
        if (ata_busy) begin
            ata_regs[2] = 1;
            ata_regs[3] = 1;
            ata_regs[4] = 0;
            ata_regs[5] = 0;
            ata_command = 0;
        end
    end else if (p == 16'h1f7) begin
        if (ata_busy || ata_regs[6][4] || ata_command != 0) $fatal(1,"invalid ATA command state");
        ata_index = 0;
        ata_command = v;
        case (v)
            8'hec: begin identifies++; ata_remaining = 1; end
            8'h20: begin
                int cylinder, head, number;
                cylinder = int'({ata_regs[5],ata_regs[4]});
                head = int'(ata_regs[6][3:0]);
                number = int'(ata_regs[3]);
                ata_remaining = int'(ata_regs[2]);
                if (ata_regs[6][6] || cylinder >= 615 || head >= 4 || number < 1 ||
                    ata_remaining == 0 || number > 17)
                    $fatal(1,"invalid CHS request");
                ata_lba = (cylinder*4 + head)*17 + number - 1;
                if (ata_lba + ata_remaining > 41820) $fatal(1,"ATA read past disk end");
                load_sector();
                reads++;
            end
            default: $fatal(1,"unsupported command %h",v);
        endcase
    end else ata_regs[p[2:0]] = v;
endtask
