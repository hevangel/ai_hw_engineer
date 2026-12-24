// Built-in self-test (SDG 20007E, "Built-In Self-Test (BIST)"). A March C-
// test runs over every array through the array access port, a signature
// register over the microcode ROM and the entry-point PLA. The pipeline is
// held in reset meanwhile. Result bits follow SDG table 4-2.
//
// ASSUMPTION A6: the table has no bit for the TLBs, although they are tested;
// their failures are reported in bit 8, "data path".
module k5_bist
    import k5_pkg::*;
    import k5_uaddr_pkg::*;
#(parameter int MODEL = 1) (
    input  logic        clk, rst_n,
    input  logic        start,          // sampled when reset ends
    input  logic        keep,           // stay here after the test (RUNBIST)
    output logic        run,            // holds the pipeline
    output logic        fin,            // results are valid
    output logic [8:0]  res,
    // Array access port
    output areq_t       tq,
    input  logic        tdone,
    input  logic [31:0] tdata,
    // Microcode ROM and entry-point PLA
    output logic [11:0] ra,
    input  logic [3:0][107:0] rw,
    output logic [15:0] pk,
    input  logic [11:0] pa
);
    // Arrays: identifier, number of address bits, their position, valid bits, result bit
    typedef struct packed {logic [7:0] id; logic [3:0] n; logic [4:0] lsb; logic [31:0] mask; logic [3:0] bad;} arr_t;
    localparam int NA = 12;
    function automatic arr_t arr(input logic [3:0] k);
        case (k)                       // way bits 29:28 are the low address bits
            4'd0: arr = '{8'he0, 4'd9, 5'd10, 32'hffffffff, 4'd2};      // data cache: 64 sets of 8 dwords
            4'd1: arr = '{8'he1, 4'd6, 5'd13, 32'h0fbfffff, 4'd5};
            4'd2: arr = '{8'hec, 4'd6, 5'd13, 32'h007fffff, 4'd0};
            4'd3: arr = '{8'he4, 4'd11, 5'd9, 32'h03ffffff, 4'd7};      // instruction cache: 128 sets of 16 words
            4'd4: arr = '{8'he5, 4'd7, 5'd13, MODEL == 0 ? 32'h000fffff : 32'h007fffff, 4'd6};
            4'd5: arr = '{8'hed, 4'd7, 5'd13, 32'h001fffff, 4'd1};
            4'd6: arr = '{8'he6, MODEL == 0 ? 4'd8 : 4'd7, MODEL == 0 ? 5'd12 : 5'd13, MODEL == 0 ? 32'h0007ffff : 32'hffffffff, 4'd6};
            4'd7: arr = '{8'he7, 4'd8, 5'd12, 32'h0007ffff, 4'd6};
            4'd8: arr = '{8'he8, 4'd5, 5'd8, 32'h003fffff, 4'd8};       // TLBs
            4'd9: arr = '{8'he9, 4'd5, 5'd8, 32'h000fffff, 4'd8};
            4'd10: arr = '{8'hea, 4'd0, 5'd8, 32'h00000fff, 4'd8};
            default: arr = '{8'heb, 4'd0, 5'd8, 32'h00007fff, 4'd8};
        endcase
    endfunction

    typedef enum logic [2:0] {T_OFF, T_MARCH, T_ROM, T_PLA, T_END, T_HOLD} st_t;
    st_t st;
    logic [3:0] k;                      // array
    logic [2:0] e;                      // march element
    logic wph;                          // its write follows its read
    logic [12:0] a;
    logic [16:0] n;
    logic [31:0] sig;
    arr_t x;
    logic [12:0] top, eff;
    logic rdo, wro, rv, wv, down;
    always_comb begin
        x = arr(k);
        top = 13'((14'd1 << (x.n + 4'd2)) - 14'd1);
        // w0; r0 w1; r1 w0; down r0 w1; down r1 w0; r0
        rdo = e != 0; wro = e != 5; rv = e == 2 || e == 4; wv = e == 1 || e == 3; down = e == 3 || e == 4;
        eff = down ? top - a : a;
        tq.v = st == T_MARCH; tq.w = !rdo || wph;
        tq.ptr = {2'b0, eff[1:0], 28'b0} | (32'(eff[12:2]) << x.lsb) | {24'b0, x.id};
        tq.data = {32{wv}} & x.mask;
    end
    assign run = st != T_OFF;
    assign fin = st == T_HOLD;
    assign ra = n[11:0];
    assign pk = n[15:0];
    function automatic logic [31:0] misr(input logic [31:0] s, input logic [31:0] v);
        return {s[30:0], s[31] ^ s[21] ^ s[1] ^ s[0]} ^ v;
    endfunction
    logic [31:0] fold;
    always_comb begin
        logic [447:0] f;
        f = {16'b0, rw}; fold = 0;
        for (int i = 0; i < 14; i++) fold = fold ^ f[32*i +: 32];
    end
    always_ff @(posedge clk) begin
        case (st)
            T_MARCH: if (tdone) begin
                if (!tq.w && (tdata & x.mask) != ({32{rv}} & x.mask)) res[x.bad] <= 1;
                if (rdo && wro && !wph) wph <= 1;
                else begin
                    wph <= 0; a <= a + 13'd1;
                    if (a == top) begin
                        a <= 0; e <= e + 3'd1;
                        if (e == 5) begin
                            e <= 0; k <= k + 4'd1;
                            if (k == 4'(NA - 1)) begin st <= T_ROM; n <= 0; sig <= '1; end
                        end
                    end
                end
            end
            T_ROM: begin
                sig <= misr(sig, fold); n <= n + 17'd4;
                if (n >= 17'(UROM_N)) begin
                    n <= 0; sig <= '1; st <= T_PLA;
                    if (sig != UROM_SIG) res[3] <= 1;
                end
            end
            T_PLA: begin
                sig <= misr(sig, {20'b0, pa}); n <= n + 17'd1;
                if (n[16]) begin st <= T_END; if (sig != UPLA_SIG) res[4] <= 1; end
            end
            T_END: st <= keep ? T_HOLD : T_OFF;
            T_HOLD: if (!keep) st <= T_OFF;
            default: ;
        endcase
        if (!rst_n) begin
            st <= start ? T_MARCH : T_OFF; res <= 0; k <= 0; e <= 0; a <= 0; wph <= 0; n <= 0; sig <= '1;
        end
    end
endmodule
