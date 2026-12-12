module tb_scalar;
    logic clk = 0, rst_n = 0;
    logic ads_n, cache_n, brdy_n = 1, ken_n = 0;
    logic [31:3] addr;
    logic [7:0] be_n, port, io_out, io_in, op;
    logic [63:0] data_in;
    logic io_valid, io_write, io_ready = 0, retire, unsupported;
    logic [31:0] pc, next_pc;
    logic [15:0] cs, ip, flags;
    logic [127:0] gpr;
    logic [7:0] rom [65536];
    p5_scalar dut (.*);

    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
    endtask

    task automatic run(input string name, input logic [7:0] response);
        integer fd, count, cycles, stalled;
        logic [31:0] expected_pc, expected_next, stop;
        logic [15:0] expected_cs, expected_ip, expected_flags;
        logic [127:0] expected_gpr;
        logic [7:0] opcode, stop_op, out_port, out_value;
        logic write_expected;
        $readmemh({"work/",name,".hex"}, rom);
        fd = $fopen({"work/",name,".trace"}, "r");
        if (fd == 0 || $fscanf(fd,"%d %h %h",count,stop,stop_op) != 3)
            $fatal(1, "missing trace %s", name);
        rst_n = 0;
        tick();
        rst_n = 1;
        io_in = response;
        cycles = 0;
        stalled = 0;
        for (int n=0; n<=count; n++) begin
            while (!retire && !unsupported) begin
                cycles++;
                if (cycles > 2000) $fatal(1, "timeout %s %d", name,n);
                if (!ads_n && (!cache_n || be_n != 0 ||
                    (addr[31:16] != 16'hffff && addr[31:16] != 16'h000f)))
                    $fatal(1, "bad ROM read %h", addr);
                for (int i=0; i<8; i++)
                    data_in[8*i +: 8] = rom[{addr[15:3],i[2:0]}];
                brdy_n = cycles % 3 == 0;
                if (io_valid) begin
                    stalled++;
                    if (stalled == 3) io_ready = 1;
                end
                #1;
                if (!retire) tick();
            end
            if (n == count) begin
                if (!unsupported || retire || pc != stop || op != stop_op)
                    $fatal(1, "%s incorrect stop at %h op=%h", name,pc,op);
                repeat (3) tick();
                if (!unsupported || retire || pc != stop) $fatal(1,"stop not sticky");
                break;
            end
            if ($fscanf(fd,"%h %h %h %h %h %h %h %h %h %h",expected_pc,opcode,
                expected_next,expected_cs,expected_ip,expected_gpr,expected_flags,
                write_expected,out_port,out_value) != 10) $fatal(1,"short trace");
            if (!retire || unsupported || pc != expected_pc || next_pc != expected_next ||
                op != opcode) $fatal(1,"%s step %d PC %h opcode %h next %h",name,n,pc,op,next_pc);
            if ((io_valid && io_write) != write_expected ||
                (write_expected && (port != out_port || io_out != out_value)) ||
                (opcode == 8'he4 && (!io_valid || io_write || port != 8'h71)) ||
                (io_valid && stalled != 3)) $fatal(1,"I/O mismatch %h",pc);
            tick();
            io_ready = 0;
            stalled = 0;
            if (cs != expected_cs || ip != expected_ip || gpr != expected_gpr ||
                ((flags ^ expected_flags) & (opcode == 8'h31 ? 16'hffef : 16'hffff)) != 0)
                $fatal(1,"%s step %d CS:IP %h:%h GPR %h FLAGS %h",name,n,cs,ip,gpr,flags);
        end
        $fclose(fd);
        $display("PASS %s: %0d retirements, stopped at %h opcode %h",name,count,stop,stop_op);
    endtask
    initial begin
        run("cold", 0);
        run("warm", 13);
        run("directed", 0);
        $finish;
    end
endmodule
