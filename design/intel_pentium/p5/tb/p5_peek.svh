// Coherent view of memory for benches: modified data cache lines first.
// Requires instances `dut` (p5_cpu) and `bus` (p5_bus_model).
function automatic logic [7:0] peek(input logic [31:0] x);
    if (dut.dcache.st0[x[11:5]] == 2'd3 && dut.dcache.tag0[x[11:5]] == x[31:12])
        peek = dut.dcache.data0[x[11:5]][{x[4:0], 3'b000} +: 8];
    else if (dut.dcache.st1[x[11:5]] == 2'd3 && dut.dcache.tag1[x[11:5]] == x[31:12])
        peek = dut.dcache.data1[x[11:5]][{x[4:0], 3'b000} +: 8];
    else peek = bus.ram[x[23:0]];
endfunction
