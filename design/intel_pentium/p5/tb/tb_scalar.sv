module tb_scalar;
    logic clk = 0, rst_n = 0;
    logic ads_n, cache_n, brdy_n = 1, ken_n = 0;
    logic [31:3] addr;
    logic [15:0] port, out_port;
    logic [7:0] be_n, io_out, io_in, op;
    logic [63:0] data_in;
    logic io_valid, io_write, io_ready = 0, retire, unsupported;
    logic [31:0] pc, next_pc;
    logic [15:0] cs, ip, flags;
    logic [127:0] gpr, gpr_hi;
    logic [7:0] rom [65536];
    logic mem_valid, mem_write, mem_word, mem_dword, mem_ready = 0;
    logic [31:0] mem_addr, mem_out;
    logic [15:0] mem_in, ds, es, ss;
    logic [7:0] ram [0:1048575];
    p5_scalar dut (.*);

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    task automatic run(input string name, input logic [7:0] response);
        integer fd, count, cycles, stalled, mfd, transactions, expected_count;
        integer owner, size, waits;
        logic write_mem;
        logic [31:0] location;
        logic [31:0] value;
        logic [15:0] mask, expected_ds, expected_es, expected_ss;
        logic [31:0] expected_pc, expected_next, stop;
        logic [15:0] expected_cs, expected_ip, expected_flags;
        logic [127:0] expected_gpr, expected_high;
        logic [7:0] opcode, stop_op, out_value;
        logic write_expected;
        $readmemh({"work/",name,".hex"}, rom);
        for (int i=0; i<65536; i++) ram[983040+i] = rom[i];
        fd = $fopen({"work/",name,".trace"}, "r");
        if (fd == 0 || $fscanf(fd,"%d %h %h",count,stop,stop_op) != 3)
            $fatal(1, "missing trace %s", name);
        mfd = $fopen({"work/",name,".mem"}, "r");
        if (mfd == 0) $fatal(1, "missing memory trace");
        transactions = 0;
        waits = 0;
        mem_ready = 0;
        rst_n = 0;
        tick();
        rst_n = 1;
        io_in = response;
        cycles = 0;
        stalled = 0;
        for (int n=0; n<=count; n++) begin
            while (!retire && !unsupported) begin
                cycles++;
                if (cycles > 200000) $fatal(1, "timeout %s %d", name,n);
                if (!ads_n && (!cache_n || be_n != 0 ||
                    (addr[31:16] != 16'hffff && addr[31:16] != 16'h000f)))
                    $fatal(1, "bad ROM read %h", addr);
                for (int i=0; i<8; i++)
                    data_in[8*i +: 8] = rom[{addr[15:3],i[2:0]}];
                brdy_n = cycles % 3 == 0;
                if (mem_valid) begin
                    if (waits == 0 && $fscanf(mfd,"%h %h %h %h %h",owner,write_mem,
                        location,size,value) != 5) $fatal(1,"extra data request at %h",pc);
                    if (owner != n || mem_write != write_mem || location != mem_addr ||
                        size != (mem_dword ? 4 : mem_word ? 2 : 1) || (write_mem && value != mem_out))
                        $fatal(1,"%s step %d data %h expected %h at %h expected %h",
                               name,n,mem_out,value,mem_addr,location);
                    waits++;
                    if (waits == 3) begin
                        mem_ready = 1;
                        if (write_mem) begin
                            if (mem_dword) begin
                                ram[mem_addr[19:0]+2] = mem_out[23:16];
                                ram[mem_addr[19:0]+3] = mem_out[31:24];
                            end
                            ram[mem_addr[19:0]] = mem_out[7:0];
                            if (mem_word) ram[mem_addr[19:0]+1] = mem_out[15:8];
                        end else begin
                            mem_in = {mem_word ? ram[mem_addr[19:0]+1] : 8'b0,
                                      ram[mem_addr[19:0]]};
                            if ({16'b0,mem_in} != value) $fatal(1,"RAM read mismatch %h",mem_addr);
                        end
                        transactions++;
                        waits = 0;
                    end
                end else if (waits != 0) $fatal(1,"request dropped");
                if (io_valid) begin
                    stalled++;
                    if (stalled == 3) io_ready = 1;
                end
                #1;
                if (!retire) begin
                    tick();
                    mem_ready = 0;
                    #1;
                end
            end
            if (n == count) begin
                if (!unsupported || retire || pc != stop || op != stop_op)
                    $fatal(1, "%s incorrect stop at %h op=%h", name,pc,op);
                repeat (3) tick();
                if (!unsupported || retire || pc != stop) $fatal(1,"stop not sticky");
                break;
            end
            if ($fscanf(fd,"%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h",expected_pc,opcode,
                expected_next,expected_cs,expected_ip,expected_gpr,expected_flags,
                write_expected,out_port,out_value,expected_ds,expected_es,expected_ss,
                expected_count,expected_high,mask) != 16) $fatal(1,"short trace");
            if (!retire || unsupported || pc != expected_pc || next_pc != expected_next ||
                op != opcode) $fatal(1,"%s step %d PC %h opcode %h next %h",name,n,pc,op,next_pc);
            if ((io_valid && io_write) != write_expected ||
                (write_expected && (port != out_port || io_out != out_value)) ||
                (opcode == 8'he4 && (!io_valid || io_write || port != 16'h71)) ||
                (io_valid && stalled != 3)) $fatal(1,"I/O mismatch %h",pc);
            tick();
            mem_ready = 0;
            io_ready = 0;
            if (ds != expected_ds || es != expected_es || ss != expected_ss ||
                transactions != expected_count || waits != 0)
                $fatal(1,"%s step %d segments or data count mismatch", name,n);
            stalled = 0;
            if (cs != expected_cs || ip != expected_ip || gpr != expected_gpr ||
                gpr_hi != expected_high || ((flags ^ expected_flags) & mask) != 0)
                $fatal(1,"%s step %d CS:IP %h:%h GPR %h FLAGS %h",name,n,cs,ip,gpr,flags);
        end
        $fclose(fd);
        $fclose(mfd);
        $display("PASS %s: %0d retirements, stopped at %h opcode %h",name,count,stop,stop_op);
    endtask
    initial begin
        run("cold", 0);
        run("warm", 13);
        run("directed", 0);
        run("stack", 0);
        run("address", 0);
        run("conditions", 0);
        $finish;
    end
endmodule
