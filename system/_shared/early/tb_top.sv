module tb_top;
    logic clk, rst_n, step, deposit;
    logic [15:0] address;
    logic [95:0] data, observed, display;
    logic [15:0] pc;
    logic halted, fault;
    system_top dut(.*);
    integer cycles, count, result, i;
    reg [127:0] command;
    localparam integer STDIN = 32'h80000000;

    task tick;
        #1 clk = 1;
        #1 clk = 0;
        #1;
    endtask

    initial begin
        clk = 0;
        address = 0;
        deposit = 0;
        step = 0;
        rst_n = 0;
        cycles = 0;
        tick();
        rst_n = 1;
        forever begin
            result = $fscanf(STDIN, "%s", command);
            if (result != 1 || command == "QUIT") $finish;
            $write("{\"trace\":[");
            case (command)
                "RESET": begin
                    deposit = 1;
                    data = 0;
                    for (i=0; i<`DEPTH; i=i+1) begin
                        address = i[15:0];
                        tick();
                    end
                    deposit = 0;
                    cycles = 0;
                    rst_n = 0;
                    tick();
                    rst_n = 1;
                end
                "PUT": begin
                    result = $fscanf(STDIN, "%d %h", address, data);
                    deposit = 1;
                    tick();
                    deposit = 0;
                end
                "WINDOW": begin
                    for (i=0; i<128 && i<`DEPTH; i=i+1) begin
                        address = i[15:0];
                        #1;
                        if (i != 0) $write(",");
                        $write("\"%0h\"",observed);
                    end
                end
                "GET": begin
                    result = $fscanf(STDIN, "%d", address);
                    #1;
                end
                "RUN": begin
                    result = $fscanf(STDIN, "%d", count);
                    step = 1;
                    for (i=0; i<count && !halted && !fault; i=i+1) begin
                        if (i != 0) $write(",");
                        $write("[%0d,",pc);
                        tick();
                        cycles = cycles + 1;
                        $write("\"%0h\",%0d]",display,halted);
                    end
                    step = 0;
                end
            endcase
            $display("],\"cycles\":%0d,\"pc\":%0d,\"acc\":\"%0h\",\"word\":\"%0h\",\"halted\":%0d,\"fault\":%0d}",cycles,pc,display,observed,halted,fault);
            $fflush();
        end
    end
endmodule
