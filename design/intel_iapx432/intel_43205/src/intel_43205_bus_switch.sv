// Next bus state after a bus event, for a BIU or an MCU.
// Source: 172487-001 Figures F-2, 6-1, 6-2, as resolved by ledger items J1 to J3 of
// the 43204 specification. The state is BEB BEN EB EN, as in the State register.
module intel_43205_bus_switch (
    input  logic [3:0] state_i,
    input  logic       four_way_i,
    input  logic       redundant_i,
    input  logic       spare_i,            // bus ID bit 1 on a BIU, 0 on an MCU (p.6-17)
    input  logic       up_normal_i,        // one event at a time
    input  logic       up_backup_i,
    input  logic       down_normal_i,
    input  logic       down_backup_i,
    input  logic       interchange_i,
    output logic [3:0] state_o
);

    localparam logic [3:0] Null       = 4'b0000;
    localparam logic [3:0] NormalUp   = 4'b0001;
    localparam logic [3:0] BackupUp   = 4'b0100;
    localparam logic [3:0] FourWay    = 4'b0101;
    localparam logic [3:0] Swapped    = 4'b1010;
    localparam logic [3:0] NormalDown = 4'b1100;
    localparam logic [3:0] BackupDown = 4'b0011;

    logic paired;                          // a partner bus can take over
    logic only_red;                        // redundant bus without four-way
    assign paired   = four_way_i || redundant_i;
    assign only_red = redundant_i && !four_way_i;

    always_comb begin
        state_o = state_i;
        unique case (state_i)
            Null: begin
                if (up_normal_i) state_o = NormalUp;
                if (up_backup_i && paired) state_o = BackupUp;
            end
            NormalUp: begin
                if (up_backup_i && four_way_i) state_o = FourWay;
                if (down_normal_i) state_o = only_red ? NormalDown : Null;
                if (down_backup_i && only_red) state_o = BackupDown;
                if (interchange_i && only_red) state_o = BackupUp;
            end
            BackupUp: begin
                if (up_normal_i && four_way_i) state_o = FourWay;
                if (down_normal_i && !four_way_i) state_o = NormalDown;
                if (down_backup_i) state_o = four_way_i ? Null : BackupDown;
                if (interchange_i && !four_way_i) state_o = NormalUp;
            end
            FourWay, Swapped: begin
                if (down_normal_i) state_o = NormalDown;
                if (down_backup_i) state_o = BackupDown;
                if (interchange_i) state_o = ~state_i;
            end
            NormalDown: begin
                if (up_normal_i) state_o = four_way_i ? FourWay : spare_i ? BackupUp : NormalUp;
                if (down_backup_i) state_o = Null;
            end
            BackupDown: begin
                if (up_backup_i) state_o = four_way_i ? FourWay : spare_i ? BackupUp : NormalUp;
                if (down_normal_i) state_o = Null;
            end
            default: ;
        endcase
    end

endmodule
