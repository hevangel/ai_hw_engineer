// Read-only primary master. Only IDENTIFY and single-sector CHS
// read are needed up to the MBR entry point.
string disk_path;
int disk_fd, ata_index, identifies, reads, pio_words;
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
            8'hec: identifies++;
            8'h20: begin
                if ({ata_regs[6],ata_regs[5],ata_regs[4],ata_regs[3],ata_regs[2]} !=
                    (reads == 0 ? 40'ha000000101 : 40'ha100000101))
                    $fatal(1,"unexpected CHS request");
                if ($fseek(disk_fd,reads == 0 ? 0 : 17*512,0) != 0 || $fread(sector,disk_fd) != 512)
                    $fatal(1,"short sector");
                reads++;
            end
            default: $fatal(1,"unsupported command %h",v);
        endcase
    end else ata_regs[p[2:0]] = v;
endtask
