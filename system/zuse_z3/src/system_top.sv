// Zuse Z3. Eight-channel film codes from Rojas (1997), Table 1.
module system_top(
    `include "ports.svh"
);
    localparam logic [21:0] ZERO = 22'h100000, INF = 22'h0fc000;
    localparam logic [7:0] MUL = 'h48, DIV = 'h50, ROOT = 'h58,
        ADD = 'h60, SUB = 'h68, KEY = 'h70, SHOW = 'h78;
    logic [21:0] mem [0:63];
    logic [7:0] film [0:61];
    logic [21:0] r1, r2, keyboard, lamps;
    logic occupied, waiting;
    wire [7:0] op = pc < 62 ? film[pc[5:0]] : 0;
    assign observed = !address[6] ? 96'(mem[address[5:0]]) :
        address[5:0] == 62 ? 96'(keyboard) :
        address[5:0] == 63 ? 96'(lamps) : 96'(film[address[5:0]]);
    assign display = 96'({waiting,occupied,r2,r1});

    // Normalize an unsigned fixed-point magnitude with its binary point at 28.
    function automatic logic [21:0] pack_word(input logic sign_bit,
        input integer scale, input logic [29:0] mag);
        integer e;
        logic [29:0] norm;
        begin
            norm = mag;
            e = scale;
            if (mag[29]) begin
                norm = mag >> 1;
                e = scale + 1;
            end else begin
                for (int i=0; i<28; i++) begin
                    if (!norm[28]) begin
                        norm = norm << 1;
                        e = e-1;
                    end
                end
            end
            if (mag == 0 || e < -63) pack_word = ZERO;
            else if (e > 62) pack_word = {sign_bit,INF[20:0]};
            else pack_word = {sign_bit,e[6:0],norm[27:14]};
        end
    endfunction

    function automatic logic [14:0] isqrt(input logic [29:0] radicand);
        logic [14:0] trial;
        begin
            isqrt = 0;
            for (int i=14; i>=0; i--) begin
                trial = isqrt | (15'd1 << i);
                if (30'(trial) * trial <= radicand) isqrt = trial;
            end
        end
    endfunction

    wire signed [31:0] ea = 32'($signed(r1[20:14]));
    wire signed [31:0] eb = 32'($signed(r2[20:14]));
    wire za = ea == -64, zb = eb == -64;
    wire ia = ea == 63, ib = eb == 63;
    wire sa = r1[21], sb = r2[21] ^ (op == SUB);
    wire [14:0] ma = {1'b1,r1[13:0]}, mb = {1'b1,r2[13:0]};
    wire signed [31:0] common_e = ea > eb ? ea : eb;
    // Keep a sticky low bit so subtracting even a very small operand
    // truncates towards zero at the correct side of a precision boundary.
    function automatic logic [29:0] align_word(input logic [14:0] m, input integer distance);
        logic [29:0] full, shifted;
        begin
            full = {1'b0,m,14'b0};
            shifted = full >> distance;
            align_word = shifted | 30'((shifted << distance) != full);
        end
    endfunction
    wire [29:0] x = za ? 0 : align_word(ma,common_e-ea);
    wire [29:0] y = zb ? 0 : align_word(mb,common_e-eb);
    wire [29:0] magnitude = sa == sb ? x+y : x >= y ? x-y : y-x;
    wire [21:0] signed_inf = {sa ^ sb,INF[20:0]};
    wire [21:0] sum_word = pack_word(x >= y ? sa : sb,common_e,magnitude);
    wire [21:0] product_word = pack_word(sa ^ sb,ea+eb,ma*mb);
    wire [21:0] quotient_word = pack_word(sa ^ sb,ea-eb,30'({ma,28'b0} / 43'(mb)));
    wire [21:0] root_word = pack_word(0,ea >>> 1,
                    {1'b0,isqrt({1'b0,ma,14'b0} << ea[0]),14'b0});
    logic [21:0] result;
    logic invalid;
    always_comb begin
        invalid = 0;
        result = ZERO;
        case (op)
            ADD,SUB: begin
                if (ia && ib && sa != sb) invalid = 1;
                else if (ia || ib) result = {ia ? sa : sb,INF[20:0]};
                else result = sum_word;
            end
            MUL: begin
                if ((za && ib) || (zb && ia)) invalid = 1;
                else if (ia || ib) result = signed_inf;
                else if (!(za || zb)) result = product_word;
            end
            DIV: begin
                if ((za && zb) || (ia && ib)) invalid = 1;
                else if (ia || zb) result = signed_inf;
                else if (!(za || ib))
                    result = quotient_word;
            end
            ROOT: begin
                if (sa && !za) invalid = 1;
                else if (ia) result = INF;
                else if (!za) result = root_word;
            end
            default: invalid = 1;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            r1 <= ZERO;
            r2 <= ZERO;
            keyboard <= ZERO;
            lamps <= ZERO;
            occupied <= 0;
            waiting <= 0;
        end else if (deposit) begin
            if (!address[6]) mem[address[5:0]] <= data[21:0];
            else if (address[5:0] < 62) film[address[5:0]] <= data[7:0];
            else if (address[5:0] == 62) begin
                keyboard <= data[21:0];
                if (halted && waiting) begin
                    r1 <= data[21:0];
                    r2 <= ZERO;
                    occupied <= 1;
                    waiting <= 0;
                    halted <= 0;
                    pc <= pc+1;
                end
            end else if (halted && !waiting) begin
                halted <= 0;
                pc <= pc+1;
            end
        end else if (step && !halted && !fault) begin
            if (op[7]) begin
                if (!op[6]) begin
                    mem[op[5:0]] <= r1;
                    occupied <= 0;
                    r1 <= ZERO;
                end else if (occupied) r2 <= mem[op[5:0]];
                else begin
                    r1 <= mem[op[5:0]];
                    occupied <= 1;
                end
                pc <= pc+1;
            end else if (op == KEY) begin
                waiting <= 1;
                halted <= 1;
            end else if (op == SHOW) begin
                lamps <= r1;
                r1 <= ZERO;
                occupied <= 0;
                halted <= 1;
            end else if (invalid) fault <= 1;
            else begin
                r1 <= result;
                r2 <= ZERO;
                occupied <= 1;
                pc <= pc+1;
            end
        end
    end
endmodule
