// Am486DX/DX2 Hardware Reference Manual §§8.5.2–8.5.6.
module amd_am486dx_tap #(
    parameter int BOUNDARY_BITS = 104
) (
    input  logic                     tck,
    input  logic                     por_n,
    input  logic                     tms,
    input  logic                     tdi,
    output logic                     tdo,
    output logic                     tdo_oe,

    input  logic [BOUNDARY_BITS-1:0] capture_pins,
    output logic [BOUNDARY_BITS-1:0] drive_pins,
    output logic                     extest_active
);
    typedef enum logic [3:0] {
        TEST_RESET, RUN_IDLE, SELECT_DR, CAPTURE_DR, SHIFT_DR, EXIT1_DR,
        PAUSE_DR, EXIT2_DR, UPDATE_DR, SELECT_IR, CAPTURE_IR, SHIFT_IR,
        EXIT1_IR, PAUSE_IR, EXIT2_IR, UPDATE_IR
    } tap_state_t;

    localparam logic [3:0] EXTEST = 4'h0, SAMPLE = 4'h1, IDCODE = 4'h2,
                           RUNBIST = 4'h8, BYPASS = 4'hf;
    localparam logic [31:0] Bx_IDCODE = {4'h0, 16'h0411, 11'h009, 1'b1};

    tap_state_t state, next_state;
    logic [3:0] instruction, ir_shift;
    logic [31:0] id_shift;
    logic [BOUNDARY_BITS-1:0] boundary_shift;
    logic bypass_shift;
    logic boundary_selected;

    assign extest_active = instruction == EXTEST;
    assign boundary_selected = extest_active || instruction == SAMPLE;

    always_comb begin
        case (state)
            TEST_RESET: next_state = tms ? TEST_RESET : RUN_IDLE;
            RUN_IDLE:   next_state = tms ? SELECT_DR : RUN_IDLE;
            SELECT_DR:  next_state = tms ? SELECT_IR : CAPTURE_DR;
            CAPTURE_DR: next_state = tms ? EXIT1_DR : SHIFT_DR;
            SHIFT_DR:   next_state = tms ? EXIT1_DR : SHIFT_DR;
            EXIT1_DR:   next_state = tms ? UPDATE_DR : PAUSE_DR;
            PAUSE_DR:   next_state = tms ? EXIT2_DR : PAUSE_DR;
            EXIT2_DR:   next_state = tms ? UPDATE_DR : SHIFT_DR;
            UPDATE_DR:  next_state = tms ? SELECT_DR : RUN_IDLE;
            SELECT_IR:  next_state = tms ? TEST_RESET : CAPTURE_IR;
            CAPTURE_IR: next_state = tms ? EXIT1_IR : SHIFT_IR;
            SHIFT_IR:   next_state = tms ? EXIT1_IR : SHIFT_IR;
            EXIT1_IR:   next_state = tms ? UPDATE_IR : PAUSE_IR;
            PAUSE_IR:   next_state = tms ? EXIT2_IR : PAUSE_IR;
            EXIT2_IR:   next_state = tms ? UPDATE_IR : SHIFT_IR;
            UPDATE_IR:  next_state = tms ? SELECT_DR : RUN_IDLE;
            default:    next_state = TEST_RESET;
        endcase
    end

    always_ff @(posedge tck or negedge por_n) begin
        if (!por_n) begin
            state <= TEST_RESET;
            ir_shift <= '0;
            id_shift <= '0;
            boundary_shift <= '0;
            bypass_shift <= 1'b0;
        end else begin
            state <= next_state;
            case (state)
                CAPTURE_IR: ir_shift <= 4'b0001;
                SHIFT_IR: ir_shift <= {tdi, ir_shift[3:1]};
                CAPTURE_DR: begin
                    case (instruction)
                        EXTEST, SAMPLE: boundary_shift <= capture_pins;
                        IDCODE: id_shift <= Bx_IDCODE;
                        BYPASS: bypass_shift <= 1'b0;
                        default: ;
                    endcase
                end
                SHIFT_DR: begin
                    case (instruction)
                        EXTEST, SAMPLE: boundary_shift <= {tdi, boundary_shift[BOUNDARY_BITS-1:1]};
                        IDCODE: id_shift <= {tdi, id_shift[31:1]};
                        BYPASS: bypass_shift <= tdi;
                        default: ;
                    endcase
                end
                default: ;
            endcase
        end
    end

    always_ff @(negedge tck or negedge por_n) begin
        if (!por_n) begin
            instruction <= IDCODE;
            drive_pins <= '1;
            tdo <= 1'b0;
            tdo_oe <= 1'b0;
        end else begin
            if (state == TEST_RESET) instruction <= IDCODE;
            else if (state == UPDATE_IR) instruction <= ir_shift;
            if (state == UPDATE_DR && boundary_selected) drive_pins <= boundary_shift;

            tdo_oe <= state == SHIFT_IR || state == SHIFT_DR;
            tdo <= 1'b0;
            if (state == SHIFT_IR) tdo <= ir_shift[0];
            else if (state == SHIFT_DR) begin
                case (instruction)
                    EXTEST, SAMPLE: tdo <= boundary_shift[0];
                    IDCODE: tdo <= id_shift[0];
                    BYPASS: tdo <= bypass_shift;
                    // BIST is unqualified. Report failure rather than a fabricated pass.
                    RUNBIST: tdo <= 1'b1;
                    default: ;
                endcase
            end
        end
    end
endmodule
