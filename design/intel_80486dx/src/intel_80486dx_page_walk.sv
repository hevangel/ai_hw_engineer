// i486 two-level, 4 KiB protected-mode translation.
module intel_80486dx_page_walk (
    input  logic         clk, rst_n,
    input  logic         paging, write_protect, invalidate,
    input  logic [31:12] directory,

    input  logic         req_valid, req_data, req_write, req_probe, req_user,
    input  logic [31:2]  req_addr,
    input  logic [3:0]   req_be,
    input  logic [31:0]  req_wdata,
    output logic         rsp_ready, rsp_data, rsp_fault, rsp_fault_present,
    output logic [31:0]  rsp_rdata,

    output logic         physical_valid, physical_data, physical_write,
    output logic [31:2]  physical_addr,
    output logic [3:0]   physical_be,
    output logic [31:0]  physical_wdata,
    input  logic         physical_ready, physical_owner,
    input  logic [31:0]  physical_rdata
);
    typedef enum logic [2:0] {
        IDLE, DIRECTORY_READ, DIRECTORY_ACCESSED, TABLE_READ, TABLE_UPDATE, ACCESS, FAULT
    } state_t;
    state_t state;

    logic [31:2] linear, table_addr;
    logic [31:0] table_entry, value;
    logic [31:12] frame, last_page, last_frame;
    logic data_port, writing, probing, writable, translated, last_dirty, last_writable;
    logic user_access, user_page, last_user;
    logic [3:0] enable_bytes;
    logic permitted, hit, fault_present;

    assign table_addr = {table_entry[31:12], linear[21:12]};
    assign permitted = (!user_access || (user_page && physical_rdata[2])) &&
                       ((!write_protect && !user_access) || !writing || (writable && physical_rdata[1]));
    assign hit = translated && !invalidate && req_addr[31:12] == last_page &&
                 (!req_user || last_user) && (!req_write || ((req_probe || last_dirty) &&
                 ((!write_protect && !req_user) || last_writable)));

    always_comb begin
        physical_valid = req_valid;
        physical_data = req_data;
        physical_write = req_write;
        physical_addr = req_addr;
        physical_be = req_be;
        physical_wdata = req_wdata;
        rsp_ready = physical_ready;
        rsp_data = physical_owner;
        rsp_fault = 1'b0;
        rsp_fault_present = 1'b0;
        rsp_rdata = physical_rdata;
        if (paging) begin
            physical_valid = state != IDLE && state != FAULT && !(state == ACCESS && probing);
            physical_data = state == ACCESS ? data_port : 1'b1;
            physical_write = 1'b0;
            physical_addr = {directory, linear[31:22]};
            physical_be = 4'b1111;
            physical_wdata = '0;
            rsp_ready = (state == ACCESS && (physical_ready || probing)) || state == FAULT;
            rsp_data = data_port;
            rsp_fault = state == FAULT;
            rsp_fault_present = state == FAULT && fault_present;
            case (state)
                DIRECTORY_ACCESSED: begin
                    physical_write = 1'b1;
                    physical_wdata = table_entry | 32'h20;
                end
                TABLE_READ, TABLE_UPDATE: begin
                    physical_addr = table_addr;
                    if (state == TABLE_UPDATE) begin
                        physical_write = 1'b1;
                        physical_wdata = {frame, 12'b0} | value;
                    end
                end
                ACCESS: begin
                    physical_write = writing;
                    physical_addr = {frame, linear[11:2]};
                    physical_be = enable_bytes;
                    physical_wdata = value;
                end
                default: ;
            endcase
        end
    end

    // Hold the captured bus request until the translated access completes.
    logic [31:0] original_value;
    always_ff @(posedge clk) begin
        if (!rst_n || !paging) begin
            state <= IDLE;
            translated <= 0;
            linear <= '0;
            data_port <= 0;
            writing <= 0;
            probing <= 0;
            fault_present <= 0;
            enable_bytes <= '0;
            original_value <= '0;
            value <= '0;
            frame <= '0;
            table_entry <= '0;
            writable <= 0;
            last_page <= '0;
            last_frame <= '0;
            last_dirty <= 0;
            last_writable <= 0;
            user_access <= 0;
            user_page <= 0;
            last_user <= 0;
        end else begin
            case (state)
                IDLE: if (req_valid && !invalidate) begin
                    linear <= req_addr;
                    data_port <= req_data;
                    writing <= req_write;
                    probing <= req_probe;
                    user_access <= req_user;
                    enable_bytes <= req_be;
                    original_value <= req_wdata;
                    value <= req_wdata;
                    frame <= last_frame;
                    state <= hit ? ACCESS : DIRECTORY_READ;
                end
                DIRECTORY_READ: if (physical_ready) begin
                    table_entry <= physical_rdata;
                    fault_present <= physical_rdata[0];
                    writable <= physical_rdata[1];
                    user_page <= physical_rdata[2];
                    if (!physical_rdata[0] || physical_rdata[7]) state <= FAULT;
                    else state <= physical_rdata[5] ? TABLE_READ : DIRECTORY_ACCESSED;
                end
                DIRECTORY_ACCESSED: if (physical_ready) state <= TABLE_READ;
                TABLE_READ: if (physical_ready) begin
                    fault_present <= physical_rdata[0];
                    if (!physical_rdata[0] || !permitted) state <= FAULT;
                    else begin
                        frame <= physical_rdata[31:12];
                        last_frame <= physical_rdata[31:12];
                        last_page <= linear[31:12];
                        last_writable <= writable && physical_rdata[1];
                        last_user <= user_page && physical_rdata[2];
                        last_dirty <= physical_rdata[6] || (writing && !probing);
                        translated <= 1'b1;
                        if (!physical_rdata[5] || (writing && !probing && !physical_rdata[6])) begin
                            value <= {20'b0, physical_rdata[11:0]} | (writing && !probing ? 32'h60 : 32'h20);
                            state <= TABLE_UPDATE;
                        end else state <= ACCESS;
                    end
                end
                TABLE_UPDATE: if (physical_ready) begin
                    value <= original_value;
                    state <= ACCESS;
                end
                ACCESS: if (physical_ready || probing) state <= IDLE;
                FAULT: state <= IDLE;
                default: state <= IDLE;
            endcase
            if (invalidate) translated <= 0;
        end
    end
endmodule
