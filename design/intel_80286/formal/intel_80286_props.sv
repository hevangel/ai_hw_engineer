// Included inside intel_80286. Only initial reset constrains the environment.
`ifdef FORMAL
// Outcome of a protection fault found while invoking a protected handler,
// one cycle after the check (Intel 210498-005 9.6.2 and App. B B-49/B-50):
// a fault while delivering #DF shuts down; while delivering #DE/#TS/#NP/
// #SS/#GP it becomes #DF with a null error code; otherwise fault V is
// delivered, restartable, with EXT copied from the event being delivered
// and, for INT n, the INT instruction as its saved address.
`define I286P_DELIVERY_OUTCOME(V) \
    (state==EVENT_START && !event_delivery_active && !event_stack_active && \
     !retire_o && ip==$past(event_packet.saved_ip) && \
     ($past(event_packet.restartable && event_packet.vector==8) ? shutdown_pending : \
      $past(event_packet.restartable && (event_packet.vector==0 || \
            event_packet.vector==10 || event_packet.vector==11 || \
            event_packet.vector==12 || event_packet.vector==13)) ? \
        (event_packet.vector==8 && event_packet.error_present && \
         event_packet.error_code==0 && event_packet.restartable) : \
        (event_packet.vector==(V) && event_packet.restartable && \
         event_packet.error_present && \
         event_packet.error_code[0]==$past(event_packet.external) && \
         event_packet.saved_ip==$past(event_packet.instruction_retired ? \
                                      instruction_ip : event_packet.saved_ip))))
    logic past_valid = 0;
    // Request each code-load target expects back (mirrors CODE_LOAD_WAIT).
    wire [15:0] f_code_expected_selector =
        code_load_target==1 ? event_pointer[31:16] :
        code_load_target==2 ? iret_saved_cs :
        code_load_target==3 ? protected_call_target_selector :
        code_load_target==6 ? {protected_call_target_selector[15:2],2'b00} :
        code_load_target==4 ? ret_saved_cs :
        code_load_target==5 ? task_state_image[11] :
        opcode==8'hea ? immediate[31:16] : memory_result[31:16];
    wire [15:0] f_code_expected_offset =
        code_load_target==1 ? 16'd0 :
        code_load_target==2 ? (iret_outer_active ? 16'd0 : iret_saved_ip) :
        code_load_target==3 ? 16'd0 :
        code_load_target==6 ? protected_call_target_offset :
        code_load_target==4 ? (ret_outer_active ? 16'd0 : ret_saved_ip) :
        code_load_target==5 ? 16'd0 :
        opcode==8'hea ? immediate[15:0] : memory_result[15:0];
    // Ghost: set once a LOADALL commits, cleared by reset.
    logic f_loadall_caches = 0;
    // States inside a table lock, and states that a locked access returns to and
    // that end the lock.
    function automatic logic f_table_step(input logic [6:0] value);
        f_table_step=value==SYSTEM_DESC_MORE || value==SYSTEM_DESC_VALIDATE ||
            value==SYSTEM_QUERY_VALIDATE || value==CALL_DESC_TAIL || value==CALL_DESC_FINAL ||
            value==CALL_DESC_CHECK || value==EVENT_GATE_TAIL || value==EVENT_GATE_VALIDATE ||
            value==TASK_GATE_TSS_TAIL || value==TASK_GATE_TSS_CHECK || value==TASK_RETURN_TSS_TAIL ||
            value==TASK_SWITCH_DIRECT_CURRENT_START || value==TASK_CLEAR_BUSY_WRITE;
    endfunction
    function automatic logic f_table_end(input logic [6:0] value);
        f_table_end=value==SYSTEM_DESC_COMMIT || value==EVENT_GATE_CHECK ||
            value==TASK_SWITCH_BACKLINK || value==TASK_SWITCH_DIRECT_CURRENT_CHECK ||
            value==TASK_SWITCH_LOAD || value==TASK_RETURN_TSS_CHECK || value==TASK_LDT_VALIDATE;
    endfunction
    always_ff @(posedge clk)
        if (!rst_n) f_loadall_caches<=0;
        else if (state==LOADALL_COMMIT) f_loadall_caches<=1;
    // A37: real-mode POP m whose destination check fails keeps SP+2.
    wire i286p_ins_real_fault = state==MEMORY_CHECK && !msw[0] && !data_reference_allow &&
        ins_precheck_active && !event_delivery_active && !protected_iret_active && !task_switch_active;
    wire i286p_pop_memory_fault = state==MEMORY_CHECK && !msw[0] && !data_reference_allow &&
        opcode==8'h8f && memory_return==COMMIT_MEMORY &&
        !event_delivery_active && !protected_iret_active && !task_switch_active;
    logic protected_event_path_state;
    logic protected_call_path_state;
    logic protected_call_path_return;
    logic event_delivery_path_state;
    logic nested_df_idt_limit_escalation;
    logic witnessed_async, witnessed_halt, witnessed_rep, rep_progress;
    logic witnessed_debug, witnessed_vector_limit;
    always_comb begin
        protected_event_path_state =
            state==EVENT_GATE_TAIL || state==EVENT_GATE_VALIDATE ||
            state==EVENT_GATE_CHECK || state==EVENT_CODE_START ||
            state==EVENT_TSS_PAIR || state==EVENT_STACK_SELECT ||
            state==EVENT_FRAME_CHECK || state==EVENT_FRAME_READY ||
            state==EVENT_FRAME_FLAGS || state==EVENT_FRAME_CS || state==EVENT_FRAME_IP ||
            state==EVENT_FRAME_ERROR || state==EVENT_FRAME_OLD_SP ||
            state==EVENT_FRAME_OLD_SS;
        protected_call_path_state =
            state==CALL_DESC_TAIL || state==CALL_DESC_CHECK ||
            state==CALL_CODE_START || state==CALL_FRAME_READY ||
            state==CALL_TSS_PAIR || state==CALL_STACK_SELECT ||
            state==CALL_STACK_WRITE_OLD_SP || state==CALL_STACK_WRITE_OLD_CS ||
            state==CALL_STACK_WRITE_RETURN || state==CALL_PARAM_READ ||
            state==CALL_PARAM_WRITE || state==CALL_PARAM_NEXT ||
            state==CALL_GATE_COMMIT || state==CALL_DESC_FINAL;
        protected_call_path_return = (state==BUS || state==MEMORY_CHECK) &&
            (memory_return==CALL_DESC_TAIL || memory_return==CALL_DESC_CHECK ||
             memory_return==CALL_FRAME_READY || memory_return==CALL_TSS_PAIR ||
             memory_return==CALL_STACK_WRITE_OLD_SP || memory_return==CALL_STACK_WRITE_OLD_CS ||
             memory_return==CALL_STACK_WRITE_RETURN || memory_return==CALL_PARAM_READ ||
             memory_return==CALL_PARAM_WRITE || memory_return==CALL_PARAM_NEXT ||
             memory_return==CALL_GATE_COMMIT || memory_return==CALL_DESC_FINAL);
        // Event delivery through a task gate stays active until
        // TASK_ENTRY_COMMIT, so the task-switch path is part of it.
        event_delivery_path_state = protected_event_path_state ||
            state==EVENT_PROTECTED_COMMIT ||
            state==TASK_GATE_TSS_TAIL || state==TASK_GATE_TSS_CHECK ||
            state==TASK_SWITCH_BACKLINK || state==TASK_SWITCH_SAVE ||
            state==TASK_SWITCH_SAVE_NEXT || state==TASK_SWITCH_LOAD ||
            state==TASK_SWITCH_LOAD_NEXT || state==TASK_SWITCH_COMMIT ||
            state==TASK_LDT_VALIDATE || state==TASK_CODE_START ||
            state==TASK_SEGMENT_START || state==TASK_ERROR_PUSH ||
            state==TASK_ENTRY_COMMIT ||
            (state==CODE_LOAD_WAIT && (code_load_target==1 || code_load_target==5)) ||
            (state==SEGMENT_LOAD_WAIT && (segment_load_target==3 || task_switch_active)) ||
            ((state==BUS || state==MEMORY_CHECK) &&
             (memory_return==TASK_GATE_TSS_TAIL || memory_return==TASK_GATE_TSS_CHECK ||
              memory_return==TASK_SWITCH_BACKLINK || memory_return==TASK_SWITCH_SAVE ||
              memory_return==TASK_SWITCH_SAVE_NEXT || memory_return==TASK_SWITCH_LOAD ||
              memory_return==TASK_SWITCH_LOAD_NEXT || memory_return==TASK_LDT_VALIDATE ||
              memory_return==TASK_ENTRY_COMMIT)) ||
            ((state==BUS || state==MEMORY_CHECK) &&
             (memory_return==EVENT_GATE_TAIL || memory_return==EVENT_GATE_VALIDATE ||
              memory_return==EVENT_TSS_PAIR || memory_return==EVENT_FRAME_READY ||
              memory_return==EVENT_FRAME_FLAGS || memory_return==EVENT_FRAME_CS ||
              memory_return==EVENT_FRAME_IP || memory_return==EVENT_FRAME_ERROR ||
              memory_return==EVENT_FRAME_OLD_SP || memory_return==EVENT_FRAME_OLD_SS));
        nested_df_idt_limit_escalation = state==EVENT_START &&
            event_packet.valid && event_packet.protected_mode &&
            event_packet.restartable &&
            (event_packet.vector==0 || event_packet.vector==10 ||
             event_packet.vector==11 || event_packet.vector==12 ||
             event_packet.vector==13) &&
            ({6'h0,event_packet.vector,3'b000}+17'd7)>{1'b0,idt_limit};
    end
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (!past_valid) assume(!rst_n);
        if (!rst_n) begin
            witnessed_async<=0; witnessed_halt<=0; witnessed_rep<=0; rep_progress<=0;
            witnessed_debug<=0; witnessed_vector_limit<=0;
        end else begin
            if (state==EVENT_START && event_vector_o!=8 &&
                ({7'h0,event_vector_o,2'b00}+17'd3)>{1'b0,idt_limit})
                witnessed_vector_limit<=1;
            else if (event_o) witnessed_vector_limit<=0;

            if (async_boundary && async_step && !ss_shadow &&
                !((state==STRING_BOUNDARY || state==WAIT_BUSY) && instruction_ss_shadow)) witnessed_debug<=1;
            if (event_o) witnessed_debug<=0;
            if (state==FETCH && !prefix_active && core_bus_ready) rep_progress<=0;
            if (element_o && !retire_o) rep_progress<=1;
            if (async_poll && async_valid) begin
                witnessed_async<=1; witnessed_halt<=halt_latch;
                witnessed_rep<=state==STRING_POLL && rep_progress;
            end else if (event_o) begin witnessed_async<=0; witnessed_halt<=0; witnessed_rep<=0; end
        end
        if (past_valid) begin
            if (!$past(rst_n)) begin
                assert(ip == 16'hfff0 && cs == 16'hf000);
                assert(cs_base == 24'hff0000 && flags == 16'h0002);
                assert(msw==16'hfff0 && idt_base==0 && idt_limit==16'h03ff);
                assert(gdt_base==0 && gdt_limit==0); // A12 project reset policy.
                assert(seg_bases_o=={24'h0,24'h0,24'hff0000,24'h0});
                assert(!retire_o && !halted_o && !shutdown_o && !fault_o && !element_o);
            end
            assert((msw_o & 16'hfff0)==16'hfff0);
            if (rst_n && $past(rst_n && msw[0])) assert(msw[0]);
            // A protected event snapshot can only be created while PE is set;
            // PE is sticky until reset, even after the packet is consumed.
            if (rst_n) assert(!event_packet.protected_mode || msw[0]);
            // The protected-mode relation of subordinate descriptor engines
            // depends on protected-state provenance. It is not asserted until
            // that relation is inductive across arbitrary BUS continuations.
            // Protected transfer latches must stay clear while PE is clear.
            // Raw state exclusion depends on memory_return provenance and is
            // not inductive from arbitrary BUS states; track that separately.
            if (rst_n && !msw[0]) begin
                assert(!protected_far_call_active && !protected_call_through_gate &&
                       !protected_call_stack_active && !protected_iret_active &&
                       !iret_outer_active && !protected_ret_active && !ret_outer_active);
                assert(!protected_call_path_state);
            end
            // A denied memory check abandons any in-flight outer RETF. Check
            // the cleanup transition directly instead of constraining the
            // opcode in arbitrary induction states carrying stale owners.
            // RETF's outer-stack helpers exist only inside a live protected RETF.
            if (rst_n && (ret_outer_preflight_done || ret_outer_ss_ready))
                assert(protected_ret_active && ret_outer_active);
            if (rst_n && $past(rst_n && state==MEMORY_CHECK && !data_reference_allow))
                assert(!protected_ret_active && !ret_outer_active &&
                       !ret_outer_preflight_done && !ret_outer_ss_ready);
            if (rst_n && !msw[0] && !f_loadall_caches) begin
                // ASSUMPTION A14 applies to the inherited real-mode cache only, after reset.
                // LOADALL may load any real-mode caches (Intel LOADALL memo),
                // so the canonical form holds only until the first LOADALL.
                assert(seg_limits_o==64'hffffffffffffffff && seg_access_o==32'h93939393 && seg_valid_o==4'hf);
                assert(es_base=={4'h0,es,4'h0} && ss_base=={4'h0,ss,4'h0} && ds_base=={4'h0,ds,4'h0});
                assert(cs_base=={4'h0,cs,4'h0} || (cs==16'hf000 && cs_base==24'hff0000));
            end
            // Intel 210498-005 9.6.4: once the incoming TSS is accepted, a
            // fault is handled in the new task, so the task-entry fault path
            // publishes the validated incoming caches before delivery.
            if (rst_n && $past(rst_n) && !retire_o && !event_o &&
                !(state==EVENT_START && $past(task_switch_active))) begin
                assert($stable(seg_bases_o) && $stable(seg_limits_o));
                assert($stable(seg_access_o) && $stable(seg_valid_o));
            end
            assert(!(halted_o && fault_o));
            if (shutdown_o) begin
                assert(halted_o && !fault_o && !retire_o && !bus_req_o);
                assert(!core_bus_req && !descriptor_bus_req && !event_bus_req);
            end
            // Shutdown is sticky except for the NMI exit (Intel 210498-005
            // 9.6.2, 11.6): recovery may begin only on a selected NMI while
            // NMI wakeups are still enabled.
            if (rst_n && $past(rst_n && shutdown_o) && !shutdown_recovery_active)
                assert(shutdown_o);
            if (rst_n && $past(rst_n && shutdown_o) && shutdown_recovery_active)
                assert($past(async_valid && async_vector==8'd2 && !shutdown_nmi_failed));
            // A halted CPU still serves extension operand requests (PRM App. A).
            if ((halted_o && !pedc_transfer) || fault_o)
                assert(!core_bus_req && !(descriptor_claim && descriptor_bus_req) && !event_bus_req);
            if (halted_o && pedc_transfer) assert(!fault_o && !shutdown_o && !event_bus_req);
            assert(!(cpu_bus_ready && event_bus_ready));
            // The core ties the PEDC claim/request inputs of the bus owner to
            // zero, so the PEDC never owns the bus.
            assert(bus_owner!=3 && !owner_pedc_grant);
            assert(core_bus_ready==(cpu_bus_ready || owner_descriptor_ready || event_bus_ready));
            assert(owner_cpu_grant==(bus_owner==0));
            assert(owner_descriptor_grant==(bus_owner==1));
            assert(owner_event_grant==(bus_owner==2));
            // The owner may finish a previously held physical beat after the
            // engine drops its request; validate the routed handshake itself.
            if (owner_descriptor_ready)
                assert(owner_descriptor_grant && owner_bus_req && bus_ready_i);
            // EVENT ownership can remain during an in-flight beat or a quiet
            // release cycle after its request path deasserts. The bus-owner
            // component proves held-beat stability and release ordering.
            // The core starts a descriptor engine from a *_START state and
            // waits in CODE_LOAD_WAIT/SEGMENT_LOAD_WAIT until it is done, so a
            // busy engine implies the core is in its wait state.
            if (rst_n && code_load_busy)
                assert(state==CODE_LOAD_WAIT && !segment_load_busy);
            if (rst_n && segment_load_busy)
                assert(state==SEGMENT_LOAD_WAIT && !code_load_busy);
            if (rst_n && bus_owner==1)
                assert(descriptor_bus_path_active || state==STOPPED || descriptor_bus_req ||
                       code_load_busy || segment_load_busy || descriptor_release);
            if (event_bus_ready) assert(bus_owner==2);
            // CPU beats start only in the fetch/BUS states, which leave only on
            // the ready handshake, so a held CPU beat implies one of them.
            if (rst_n && owner_cpu_grant && owner_bus_req)
                assert(state==FETCH || state==EXT_FETCH || state==IMMEDIATE ||
                       state==MODRM_FETCH || state==DISPLACEMENT || state==BUS ||
                       state==STOPPED);
            // The core waits in BUS until an event beat completes, so an event
            // beat still in flight means the core is in BUS (or has stopped).
            // That BUS wait belongs to the event path: memory_return does not
            // change while the beat is held, so a non-event return cannot own it.
            if (rst_n && bus_owner==2 && owner_bus_req)
                assert((state==BUS && event_bus_path_active) || state==STOPPED);
            // A stopped event may finish a previously stalled physical beat;
            // validate the event request when each new physical beat starts.
            if (bus_owner==2 && bus_req_o &&
                !$past(rst_n && bus_req_o && !bus_ready_i))
                assert(event_bus_req);
            // Check descriptor context when each physical request starts;
            // the bus-owner properties preserve it if that request stalls.
            if (owner_descriptor_grant && bus_req_o &&
                !$past(rst_n && bus_req_o && !bus_ready_i))
                assert(!bus_fetch_o && !bus_io_o && !bus_segmented_o && bus_kind_o==3);
            if (rst_n && $past(rst_n && bus_req_o && !bus_ready_i)) begin
                assert(bus_req_o);
                assert($stable(bus_addr_o));
                assert($stable(bus_fetch_o));
                assert($stable(bus_write_o));
                assert($stable(bus_io_o));
                if (bus_write_o) assert($stable(bus_wdata_o));
            end
            if (rst_n && $past(rst_n && owner_cpu_grant && core_bus_req && !core_bus_ready)) begin
                assert($stable(regs_o));
                assert($stable(flags_o));
                assert(!retire_o);
            end
            if (rst_n && $past(rst_n && (halted_o || fault_o))) begin
                assert($stable(ip_o));
                assert($stable(regs_o));
                assert(!retire_o);
            end
            if (rst_n && retire_o) assert($past(rst_n && (state == EXECUTE || (state == SHIFT && shift_remaining == 1) ||
                state == COMMIT_MEMORY || state == IO_DONE || state == PUSH_DONE || state == POP_DONE ||
                state == MULDIV_WAIT || state == FAR_CALL_DONE || state == FAR_RETURN_DONE || state == EVENT_COMMIT ||
                state == EVENT_PROTECTED_COMMIT ||
                state == IRET_COMMIT || state == CALL_GATE_COMMIT || state == RET_COMMIT ||
                state == ALL_COMMIT || state == ENTER_COMMIT || state == LEAVE_DONE ||
                state == STRING_START || state == STRING_COMMIT || state==SYSTEM_DONE ||
                state==SYSTEM_DESC_VALIDATE || state==SYSTEM_DESC_COMMIT ||
                state==SYSTEM_QUERY_VALIDATE ||
                state==CODE_LOAD_WAIT || state==SEGMENT_LOAD_WAIT || state==WAIT_BUSY ||
                // ESC register save and task entry retire after this list
                // was first written.
                state==ESC_REG_DONE || state==TASK_ENTRY_COMMIT || state==LOADALL_COMMIT)));
            if (state == SHIFT) assert(shift_remaining != 0);
            if (state == SHIFT) assert(shift_op);
            if (rst_n && $past(rst_n &&
                (state==DECODE || state==MODRM_DECODE || state==AFTER_DISP) && undefined_encoding)) begin
                assert(state==EVENT_START && event_vector_o==6 && !event_packet.instruction_retired);
                assert(event_packet.saved_ip==$past(instruction_ip) && !retire_o);
                assert($stable(regs_o) && $stable(flags_o));
            end
            // Later states include WAIT_BUSY, direct task-switch paths and
            // the ESC command phase, the extension data channel and the real-mode
            // wrapped far-return frame and LOADALL; LOADALL_COMMIT is the
            // highest encoding.
            assert(state <= LOADALL_COMMIT);
            // Defensive development stops proven unreachable: a completed
            // segment load (invalid SS cache, unknown target or task segment
            // index) and a protected IRET with NT reaching the ordinary far-return
            // completion. The code-load request-mismatch stop still needs
            // request/target invariants before it can be proven unreachable.
            // A protected IRET with NT takes the task-return path at EXECUTE
            // and never reads an ordinary return frame.
            if (rst_n && msw[0] && opcode==8'hcf &&
                (state==FAR_RETURN_DONE ||
                 ((state==BUS || state==MEMORY_CHECK) && memory_return==FAR_RETURN_DONE)))
                assert(!flags[14]);
            // A JMP reaches the call-descriptor path only for a system
            // (special, S=0) descriptor, so its CS reload is always the
            // call-gate target 6, never the descriptor-direct target 0.
            if (rst_n && code_load_done && code_load_special)
                assert(!code_load_special_descriptor[44]);
            if (rst_n && state==CALL_DESC_CHECK && protected_call_direct_jump)
                assert(!protected_call_descriptor_header[7]);
            if (rst_n && state==CALL_CODE_START && protected_call_direct_jump)
                assert(protected_call_through_gate);
            if (rst_n && protected_call_direct_jump &&
                (state==CALL_DESC_TAIL || state==CALL_DESC_FINAL ||
                 ((state==BUS || state==MEMORY_CHECK) &&
                  (memory_return==CALL_DESC_TAIL || memory_return==CALL_DESC_FINAL))))
                assert(0);
            // The code-load unit echoes the request its caller made; the
            // caller's target registers stay put while it runs.
            if (rst_n && state==CODE_LOAD_WAIT) begin
                assert(code_load_target<=3'd6);
                if (code_load_busy)
                    assert(code_load_pending_selector==f_code_expected_selector &&
                           code_load_pending_offset==f_code_expected_offset);
                else assert(code_load_done);
                if (code_load_done && !code_load_busy) begin
                    assert(code_load_request_selector==f_code_expected_selector);
                    assert(code_load_request_offset==f_code_expected_offset);
                    if (code_load_special_descriptor!=48'd0)
                        assert(code_load_special || code_load_fault);
                    if (!code_load_fault && !code_load_special) assert(code_load_cache_valid);
                end
            end
            if (rst_n && $past(rst_n) && state==STOPPED) begin
                assert(!$past(state==MEMORY_CHECK));
                assert(!$past(state==CODE_LOAD_WAIT));
                assert(!$past(state==SEGMENT_LOAD_WAIT));
                assert(!$past(state==FAR_RETURN_DONE));
            end
            // Development stops 2 (deleted in f1b8e4a8) and 3 (every entry path
            // excluded above) are unreachable; only fault_code_o==1 (0F 04h stop
            // boundary) remains reachable.
            if (rst_n) assert(fault_code_o <= 2'd1);
            // LOADALL reads its 102-byte physical image in 17 chunks of six
            // bytes from 000800h, only for 0F 05h outside CPL>0 (Intel note).
            if (rst_n && (state==LOADALL_READ || state==LOADALL_COMMIT ||
                          ((state==BUS || state==MEMORY_CHECK) && memory_return==LOADALL_READ))) begin
                assert(opcode==8'h0f && system_opcode==8'h05 && (!msw[0] || cpl==0));
                assert(!event_delivery_active && !task_switch_active && !retire_o);
                assert(loadall_index<=5'd16);
            end
            // A35: decode already rejected 0F 05h at protected CPL>0, and CPL
            // cannot change before it executes.
            if (rst_n && opcode==8'h0f && system_opcode==8'h05 &&
                (state==IMMEDIATE || state==PREPARE || state==EXECUTE))
                assert(!msw[0] || cpl==0);
            // LOADALL has no ModRM operand, so no operand read returns to EXECUTE.
            if (rst_n && opcode==8'h0f && system_opcode==8'h05 &&
                (state==BUS || state==MEMORY_CHECK))
                assert(memory_return!=EXECUTE && memory_return!=COMMIT_MEMORY);
            if (rst_n && (state==BUS || state==MEMORY_CHECK) && memory_return==LOADALL_READ)
                assert(state==BUS && !memory_segmented && !memory_write && !memory_io &&
                       memory_size==6 &&
                       memory_address-({21'd0,memory_size}-{21'd0,memory_remaining})==
                           24'h000800+24'd6*{19'd0,loadall_index});
            if (rst_n && state==LOADALL_COMMIT) assert(loadall_index==5'd16);
            // The wrapped frame path serves only real-mode IRET/RETF.
            if (rst_n && (state==RM_FRAME_1 || state==RM_FRAME_2 || state==RM_FRAME_3 ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==RM_FRAME_1 || memory_return==RM_FRAME_2 ||
                            memory_return==RM_FRAME_3))))
                assert(!msw[0] && (opcode==8'hcf || opcode==8'hca || opcode==8'hcb) &&
                       !event_delivery_active && !task_switch_active);
            if (rst_n && (state==RM_FRAME_3 || ((state==BUS || state==MEMORY_CHECK) &&
                                               memory_return==RM_FRAME_3)))
                assert(opcode==8'hcf);
            // CS is untrusted only after a task-entry fault rejected the incoming
            // CS cache (Intel 210498-005 9.6.4); the fault's own delivery then
            // reloads CS. Real mode never clears it.
            if (rst_n && !msw[0]) assert(cs_trusted);
            if (rst_n && !cs_trusted)
                assert(state==EVENT_START || state==STOPPED || state==SHUTDOWN ||
                       event_delivery_active || task_switch_active || shutdown_pending);
            if (state==MEMORY_CHECK || state==BUS) begin
                assert(memory_size>=1 && memory_size<=6);
                assert(memory_remaining+memory_index==memory_size);
                assert(memory_write ? memory_kind==1 : (memory_kind==0 || memory_kind==3));
            end
            if (rst_n && state==CODE_LOAD_WAIT && code_load_done && !code_load_fault && !code_load_special) begin
                assert(code_load_cache_valid);
            end
            if (rst_n && (state==SEGMENT_LOAD_WAIT || state==CODE_LOAD_WAIT)) assert(msw[0]);
            // PE is sticky (LMSW cannot clear it) and the protected delivery
            // states are reached only from a protected event packet.
            if (rst_n && (protected_event_path_state || state==EVENT_PROTECTED_COMMIT))
                assert(msw[0] && event_packet.protected_mode);
            if (rst_n && event_packet.valid && event_packet.protected_mode) assert(msw[0]);
            // Task switches exist only in protected mode.
            if (rst_n && (task_switch_active || task_return_active)) assert(msw[0]);
            if (rst_n && $past(rst_n && code_load_start && !code_load_busy)) begin
                // The request outputs publish only when the transaction completes;
                // the engine properties check that its private request capture is exact.
                assert(state==CODE_LOAD_WAIT);
                assert(code_load_busy);
            end
            if (rst_n && $past(rst_n && state==CODE_LOAD_WAIT && code_load_done && code_load_target==0 &&
                      code_load_cache_valid && !code_load_fault && !code_load_special &&
                      code_load_special_descriptor==48'd0 &&
                      code_load_request_selector==(opcode==8'hea ? immediate[31:16] : memory_result[31:16]) &&
                      code_load_request_offset==(opcode==8'hea ? immediate[15:0] : memory_result[15:0]))) begin
                assert(cs==$past(code_load_selector) && cs_base==$past(code_load_base));
                assert(ip==$past(code_load_request_offset) && cache_valid[1]);
            end
            if (rst_n && $past(rst_n && state==CODE_LOAD_WAIT && code_load_done &&
                      code_load_cache_valid && !code_load_fault && !code_load_special &&
                      code_load_special_descriptor==48'd0 && code_load_target==1 &&
                      code_load_request_selector==event_pointer[31:16] &&
                      code_load_request_offset==16'd0)) begin
                if ($past(code_load_selector[1:0]<cpl)) begin
                    if ($past(!tr_valid || code_load_selector[1:0]>2 ||
                        ({1'b0,(16'd2+{12'd0,code_load_selector[1:0],2'b00})}+17'd3)>
                            {1'b0,tr_limit}))
                        assert(`I286P_DELIVERY_OUTCOME(8'd10));
                    else
                        assert(state==BUS && memory_return==EVENT_TSS_PAIR &&
                               event_delivery_active && event_stack_active);
                end else begin
                    assert(state==EVENT_FRAME_CHECK && !event_stack_active);
                end
                assert(event_target_selector==$past(code_load_selector));
                assert(event_target_base==$past(code_load_base));
                assert(event_target_limit==$past(code_load_limit));
                assert(event_target_access==$past(code_load_access));
                assert(cs==$past(cs) && cs_base==$past(cs_base));
            end
            if (rst_n && $past(rst_n && state==CODE_LOAD_WAIT && code_load_done &&
                      code_load_cache_valid && !code_load_fault && !code_load_special &&
                      code_load_special_descriptor==48'd0 && code_load_target==2 &&
                      code_load_request_selector==iret_saved_cs &&
                      code_load_request_offset==(iret_outer_active ? 16'd0 : iret_saved_ip))) begin
                // An outer-level IRET must fetch the restored SS:SP frame
                // before it can commit the restored code selector.
                assert($past(iret_outer_active) ? state==MEMORY_CHECK :
                                                   state==IRET_COMMIT);
                assert(iret_target_base==$past(code_load_base));
                assert(iret_target_limit==$past(code_load_limit));
                assert(iret_target_access==$past(code_load_access));
                assert(cs==$past(cs) && cs_base==$past(cs_base));
                assert(gpr[4]==$past(gpr[4]) && flags==$past(flags));
            end
            // A task switch stages incoming segments in task_segment_* and
            // publishes them only at TASK_ENTRY_COMMIT.
            if (rst_n && $past(rst_n && state==SEGMENT_LOAD_WAIT && segment_load_done &&
                               !segment_load_fault && task_switch_active))
                // ...unless an invalid incoming SS/DS/ES enters the task-entry
                // fault path, which loads the incoming context (9.6.4).
                assert(state==EVENT_START ||
                       (es==$past(es) && ss==$past(ss) && ds==$past(ds) &&
                        es_base==$past(es_base) && ss_base==$past(ss_base) &&
                        ds_base==$past(ds_base)));
            if (rst_n && $past(rst_n && state==SEGMENT_LOAD_WAIT && segment_load_done &&
                               !segment_load_fault && !task_switch_active)) begin
                case ($past(segment_load_target))
                    0: assert(es==$past(segment_load_selector) && es_base==$past(segment_load_base) &&
                              cache_valid[0]==$past(segment_load_cache_valid));
                    2: if ($past(segment_load_cache_valid)) begin
                        if ($past(protected_call_stack_active)) begin
                            assert((state==EVENT_START && !protected_call_stack_active) ||
                                   (protected_call_new_ss_selector==$past(segment_load_selector) &&
                                    protected_call_new_ss_base==$past(segment_load_base) &&
                                    protected_call_new_ss_limit==$past(segment_load_limit) &&
                                    protected_call_new_ss_access==$past(segment_load_access) &&
                                    memory_return==CALL_STACK_WRITE_OLD_SP));
                            assert(ss==$past(ss) && ss_base==$past(ss_base) &&
                                   cache_valid[2]==$past(cache_valid[2]));
                        end else if ($past(protected_ret_active && ret_outer_active)) begin
                            assert(state==RET_COMMIT);
                            assert(ret_target_ss_selector==$past(segment_load_selector));
                            assert(ret_target_ss_base==$past(segment_load_base));
                            assert(ret_target_ss_limit==$past(segment_load_limit));
                            assert(ret_target_ss_access==$past(segment_load_access));
                            assert(ss==$past(ss) && ss_base==$past(ss_base) &&
                                   cache_valid[2]==$past(cache_valid[2]));
                        end else if ($past(iret_outer_active)) begin
                            assert(state==IRET_COMMIT);
                            assert(iret_target_ss_selector==$past(segment_load_selector));
                            assert(iret_target_ss_base==$past(segment_load_base));
                            assert(iret_target_ss_limit==$past(segment_load_limit));
                            assert(iret_target_ss_access==$past(segment_load_access));
                            assert(ss==$past(ss) && ss_base==$past(ss_base) &&
                                   cache_valid[2]==$past(cache_valid[2]));
                        end else begin
                            assert(ss==$past(segment_load_selector) &&
                                   ss_base==$past(segment_load_base) && cache_valid[2]);
                        end
                    end
                    3: if ($past(event_stack_active)) begin
                        assert((state==EVENT_FRAME_READY && event_stack_active &&
                                event_new_ss_selector==$past(segment_load_selector) &&
                                event_new_ss_base==$past(segment_load_base) &&
                                event_new_ss_limit==$past(segment_load_limit) &&
                                event_new_ss_access==$past(segment_load_access) &&
                                pending_sp==event_tss_stack_sp-
                                    (event_packet.error_present ? 16'd12 : 16'd10)) ||
                               `I286P_DELIVERY_OUTCOME($past(segment_load_cache_valid) ?
                                                       8'd12 : 8'd10));
                        assert(ds==$past(ds) && ds_base==$past(ds_base) &&
                               cache_valid[3]==$past(cache_valid[3]));
                    end else begin
                        assert(ds==$past(segment_load_selector) &&
                               ds_base==$past(segment_load_base) &&
                               cache_valid[3]==$past(segment_load_cache_valid));
                    end
                    // MOV to CS is rejected by the core after descriptor lookup.
                    default: assert(state==STOPPED && fault_code_o==3 &&
                                    ip==$past(instruction_ip) && !retire_o);
                endcase
            end
            if (rst_n && state==MEMORY_CHECK) begin
                // A previously stalled descriptor beat may still own the
                // physical bus while this core state validates the operand.
                assert(memory_segmented && !memory_io && !core_bus_req && !retire_o && !event_o);
                assert(memory_index==0);
            end
            if (rst_n && state==MEMORY_CHECK && memory_precheck_only) begin
                assert(!core_bus_req && !retire_o && !event_o);
                case (memory_return)
                    EVENT_FRAME_READY: begin
                        if (event_delivery_active) begin
                            assert(!event_stack_active);
                            assert(memory_role==2 && memory_kind==1 && memory_write && memory_size==1);
                            assert(memory_offset==event_packet.saved_sp-
                                   (event_packet.error_present ? 16'd8 : 16'd6));
                            assert(memory_span_delta==
                                   (event_packet.error_present ? 16'd7 : 16'd5));
                        end
                    end
                    CALL_FRAME_READY: begin
                        assert(protected_far_call_active);
                        assert(memory_role==2 && memory_kind==0 && !memory_write && memory_size==1);
                        assert(memory_offset==pending_sp && memory_span_delta==16'd3);
                    end
                    IRET_OUTER_NEXT: begin
                        assert(protected_iret_active && iret_outer_active);
                        assert(memory_role==2 && memory_kind==0 && !memory_write && memory_size==1);
                        assert(memory_offset==gpr[4]+16'd6 && memory_span_delta==16'd3);
                    end
                    RET_OUTER_NEXT: begin
                        assert(protected_ret_active && ret_outer_active);
                        assert(memory_role==2 && memory_kind==0 && !memory_write && memory_size==1);
                        assert(memory_offset==gpr[4]+16'd4+ret_stack_adjust &&
                               memory_span_delta==16'd3);
                    end
                    // Protected PUSHA checks its whole 16-byte frame for
                    // writing before the first word is stored.
                    ALL_NEXT: begin
                        assert(all_precheck && opcode==8'h60 && msw[0]);
                        assert(memory_role==2 && memory_kind==1 && memory_write && memory_size==1);
                        assert(memory_offset==stack_origin-16'd16 && memory_span_delta==16'd15);
                    end
                    // A47: a protected near CALL to an IP beyond the CS limit
                    // checks only the return-address push room before #GP(0).
                    PUSH_DONE: begin
                        assert(near_call && pending_call && msw[0] && pending_ip > cache_limits[31:16] &&
                               memory_role==2 && memory_kind==1 && memory_write && memory_size==2 &&
                               memory_offset==pending_sp && memory_span_delta==16'd1);
                    end
                    default: assert(1'b0);
                endcase
            end
            // Event-only continuations must retain an owner established before
            // entry. A raw event state can be an arbitrary BUS continuation
            // during induction, so check the reverse relation after a live
            // event owner was already present.
            if (rst_n && protected_event_path_state && $past(event_delivery_active))
                assert(event_delivery_active && event_packet.valid &&
                       event_packet.protected_mode);
            if (rst_n && event_delivery_active)
                assert(event_delivery_path_state && event_packet.valid &&
                       event_packet.protected_mode);
            if (rst_n && event_stack_active)
                assert((state==STOPPED || event_delivery_path_state) &&
                       event_packet.valid && event_packet.protected_mode);
            // Task-switch states after the target TSS is accepted are entered
            // only once task_switch_active is set (event, direct CALL/JMP and
            // task-return paths alike).
            if (rst_n && (state==TASK_SWITCH_BACKLINK || state==TASK_SWITCH_SAVE ||
                          state==TASK_SWITCH_SAVE_NEXT || state==TASK_SWITCH_LOAD ||
                          state==TASK_SWITCH_LOAD_NEXT || state==TASK_SWITCH_COMMIT ||
                          state==TASK_LDT_VALIDATE || state==TASK_CODE_START ||
                          state==TASK_SEGMENT_START || state==TASK_ERROR_PUSH ||
                          state==TASK_ENTRY_COMMIT ||
                          (state==CODE_LOAD_WAIT && code_load_target==5) ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==TASK_SWITCH_BACKLINK || memory_return==TASK_SWITCH_SAVE ||
                            memory_return==TASK_SWITCH_SAVE_NEXT || memory_return==TASK_SWITCH_LOAD ||
                            memory_return==TASK_SWITCH_LOAD_NEXT || memory_return==TASK_LDT_VALIDATE ||
                            memory_return==TASK_ENTRY_COMMIT))))
                assert(task_switch_active);
            // Clearing the outgoing busy bit serves an NT IRET or a task JMP.
            if (rst_n && (state==TASK_RETURN_CLEAR_BUSY || state==TASK_CLEAR_BUSY_WRITE ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==TASK_RETURN_CLEAR_BUSY || memory_return==TASK_CLEAR_BUSY_WRITE))))
                assert(task_switch_active && !event_delivery_active &&
                       (task_return_active ? opcode==8'hcf : task_switch_jump));
            // Each descriptor update is locked (210498-005 8.4 and 11.1): the accessed
            // bit, both writes that set Busy, and the write that clears it.
            if (rst_n && ((code_load_busy && code_load_write) || (segment_load_busy && segment_load_write) ||
                          state==TASK_CLEAR_BUSY_WRITE || state==TASK_SWITCH_DIRECT_CURRENT_START ||
                          (state==BUS && memory_write &&
                           (memory_return==SYSTEM_DESC_COMMIT || memory_return==TASK_SWITCH_BACKLINK ||
                            memory_return==TASK_SWITCH_DIRECT_CURRENT_CHECK)) ||
                          (state==BUS && memory_return==TASK_CLEAR_BUSY_WRITE)))
                assert(bus_lock_o);
            // The table lock covers these reads and writes from start to end, and
            // nothing else.
            if (rst_n && (f_table_step(state) ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (f_table_step(memory_return) || f_table_end(memory_return)))))
                assert(table_lock);
            if (rst_n && table_lock)
                assert(f_table_step(state) || f_table_end(state) || state==BOUNDARY ||
                       state==EVENT_START || state==SHUTDOWN || state==STOPPED ||
                       ((state==BUS || state==MEMORY_CHECK) &&
                        (f_table_step(memory_return) || f_table_end(memory_return))));
            // No opcode is fetched under a table or extension lock.
            if (rst_n && bus_req_o && bus_fetch_o) assert(!table_lock && !pedc_lock);
            // Once an extension transfer has started, HOLD waits for its second half.
            if (rst_n && (state==PEDC_MEM_DONE || state==PEDC_IO_DONE ||
                          (state==BUS && memory_return==PEDC_DONE)))
                assert(bus_lock_o && !bus_lock_yield_o);
            // A task-gate event switch is always nested, never a JMP or CALL.
            if (rst_n && task_switch_from_event && state!=STOPPED && state!=EVENT_START &&
                !(shutdown_pending && !shutdown_recovery_active))
                assert(!task_switch_jump && !task_switch_instruction && task_switch_nested &&
                       !task_return_active);
            // The far-transfer kind recorded for a CALL/JMP matches its opcode.
            if (rst_n && (protected_call_path_state || protected_call_path_return ||
                          (protected_call_stack_active && state!=STOPPED) ||
                          (state==CODE_LOAD_WAIT && code_load_target==3)))
                assert(protected_call_direct_jump==far_jump);
            // A gate JMP reloads CS through target 0, so target 3 and the
            // inner-stack switch belong to CALL only.
            if (rst_n && ((state==CODE_LOAD_WAIT && code_load_target==3) ||
                          state==CALL_TSS_PAIR || state==CALL_STACK_SELECT ||
                          ((state==BUS || state==MEMORY_CHECK) && memory_return==CALL_TSS_PAIR) ||
                          (protected_call_stack_active && state!=STOPPED)))
                assert(!protected_call_direct_jump);
            // A task JMP is a far JMP (EA or FF /5).
            if (rst_n && task_switch_active && task_switch_jump && state!=STOPPED)
                assert(opcode==8'hea ||
                       (opcode==8'hff && modrm[5:3]==3'd5 && modrm[7:6]!=2'b11));
            // The task-return (IRET with NT) checks run only inside a live task
            // return, started by IRET.
            if (rst_n && (state==TASK_RETURN_LINK || state==TASK_RETURN_LINK_CHECK ||
                          state==TASK_RETURN_TSS_TAIL || state==TASK_RETURN_TSS_CHECK ||
                          state==TASK_RETURN_CURRENT_ACCESS || state==TASK_RETURN_CURRENT_CHECK ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==TASK_RETURN_LINK_CHECK || memory_return==TASK_RETURN_TSS_TAIL ||
                            memory_return==TASK_RETURN_TSS_CHECK ||
                            memory_return==TASK_RETURN_CURRENT_ACCESS))))
                assert(task_switch_active && task_return_active && opcode==8'hcf &&
                       !event_delivery_active);
            // The current-TSS checks of a direct CALL/JMP task switch run only            // The current-TSS checks of a direct CALL/JMP task switch run only
            // inside that switch.
            if (rst_n && (state==TASK_SWITCH_DIRECT_CURRENT_START ||
                          state==TASK_SWITCH_DIRECT_CURRENT_CHECK ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           memory_return==TASK_SWITCH_DIRECT_CURRENT_CHECK)))
                assert(task_switch_active && task_switch_instruction && !event_delivery_active);
            // The TSS stack-pair read is launched only after a privilege
            // change has marked this delivery as using the new stack.
            if (rst_n && (state==EVENT_TSS_PAIR || state==EVENT_STACK_SELECT ||
                          (state==SEGMENT_LOAD_WAIT && event_delivery_active &&
                           !task_switch_active && segment_load_target==3) ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           memory_return==EVENT_TSS_PAIR)))
                assert(event_stack_active);
            if (rst_n && state==EVENT_PROTECTED_COMMIT)
                assert(event_delivery_active && event_packet.valid &&
                       event_packet.protected_mode);
            // An IDT-limit fault while invoking a 286 contributory handler
            // selects null-error-code #DF without changing saved context.
            if (rst_n && $past(rst_n && nested_df_idt_limit_escalation &&
                               !(shutdown_pending && (!shutdown_recovery_active ||
                                                      event_packet.vector!=8'd2))))
                assert(state==EVENT_START && event_packet.valid &&
                       event_packet.protected_mode && event_packet.vector==8 &&
                       event_packet.restartable && event_packet.error_present &&
                       event_packet.error_code==0 &&
                       !event_packet.instruction_retired && !event_delivery_active &&
                       !event_stack_active && !retire_o &&
                       ip==event_packet.saved_ip &&
                       event_packet.saved_cs==$past(event_packet.saved_cs) &&
                       event_packet.saved_ip==$past(event_packet.saved_ip) &&
                       event_packet.saved_flags==$past(event_packet.saved_flags) &&
                       event_packet.saved_sp==$past(event_packet.saved_sp) &&
                       event_packet.saved_ss==$past(event_packet.saved_ss));
            if (rst_n && state==EVENT_FRAME_CHECK)
                assert(!event_stack_active);
            // The TSS stack belongs to one protected event delivery: it is set
            // only after the handler CS loads and cleared with the delivery.
            if (rst_n && event_stack_active && state!=STOPPED)
                assert(event_delivery_active && !task_switch_active);
            // ...and lives only on the inner-stack frame path.
            if (rst_n && event_stack_active && state!=STOPPED)
                assert(state==EVENT_TSS_PAIR || state==EVENT_STACK_SELECT ||
                       (state==SEGMENT_LOAD_WAIT && segment_load_target==3) ||
                       state==EVENT_FRAME_READY || state==EVENT_FRAME_FLAGS ||
                       state==EVENT_FRAME_CS || state==EVENT_FRAME_IP ||
                       state==EVENT_FRAME_ERROR || state==EVENT_FRAME_OLD_SP ||
                       state==EVENT_FRAME_OLD_SS || state==EVENT_PROTECTED_COMMIT ||
                       ((state==BUS || state==MEMORY_CHECK) &&
                        (memory_return==EVENT_TSS_PAIR || memory_return==EVENT_FRAME_READY ||
                         memory_return==EVENT_FRAME_FLAGS || memory_return==EVENT_FRAME_CS ||
                         memory_return==EVENT_FRAME_IP || memory_return==EVENT_FRAME_ERROR ||
                         memory_return==EVENT_FRAME_OLD_SP || memory_return==EVENT_FRAME_OLD_SS ||
                         memory_return==EVENT_PROTECTED_COMMIT)));
            // Interrupt/trap-gate delivery (gate fetch through frame writes,
            // including the handler CS load) never runs inside a task switch;
            // enter_event ends any switch and a task gate starts its own later.
            if (rst_n && (protected_event_path_state ||
                          (state==CODE_LOAD_WAIT && code_load_target==1) ||
                          ((state==MEMORY_CHECK || state==BUS) &&
                           (memory_return==EVENT_GATE_TAIL || memory_return==EVENT_GATE_VALIDATE ||
                            memory_return==EVENT_TSS_PAIR ||
                            memory_return==EVENT_FRAME_READY || memory_return==EVENT_FRAME_FLAGS ||
                            memory_return==EVENT_FRAME_CS || memory_return==EVENT_FRAME_IP ||
                            memory_return==EVENT_FRAME_ERROR || memory_return==EVENT_FRAME_OLD_SP ||
                            memory_return==EVENT_FRAME_OLD_SS ||
                            memory_return==EVENT_PROTECTED_COMMIT)) ||
                          state==EVENT_PROTECTED_COMMIT))
                // ...and only within its protected delivery, which EVENT_START
                // opens and every delivery fault or commit closes.
                assert(!task_switch_active && event_delivery_active &&
                       event_packet.valid && event_packet.protected_mode);
            // An event delivery cannot overlap a protected CALL-gate stack
            // switch or an IRET; entering the event abandons those transfers.
            if (rst_n && event_delivery_active)
                assert(!protected_call_stack_active && !protected_iret_active &&
                       !iret_outer_active && !protected_ret_active && !ret_outer_active);
            // The handler CS load (target 1) belongs to a protected event delivery.
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==1)
                assert(event_delivery_active && event_packet.valid && event_packet.protected_mode);
            // A task switch during event delivery is the event's own task gate;
            // CALL/JMP and IRET task switches run outside event delivery.
            if (rst_n && event_delivery_active && task_switch_active)
                assert(task_switch_from_event && !task_return_active);
            // A CALL/JMP task switch is marked with task_switch_instruction only
            // while that switch is live; it never overlaps event delivery.
            // task_switch_from_event marks only a live task-gate switch; a stale
            // value would set EXT on an unrelated instruction fault.
            if (rst_n && task_switch_from_event)
                assert(task_switch_active && event_delivery_active);
            // The task-gate TSS descriptor read and check belong either to an
            // event delivery or to a CALL/JMP task switch, never to neither.
            if (rst_n && (state==TASK_GATE_TSS_TAIL || state==TASK_GATE_TSS_CHECK ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==TASK_GATE_TSS_TAIL ||
                            memory_return==TASK_GATE_TSS_CHECK))))
                // The event's own switch starts only when the check passes.
                assert(event_delivery_active != task_switch_instruction &&
                       task_switch_active == task_switch_instruction &&
                       !task_switch_from_event);
            if (rst_n && task_switch_instruction && state!=STOPPED && state!=EVENT_START)
                assert(task_switch_active && !event_delivery_active && !task_switch_from_event);
            if (rst_n && state==BUS &&
                (memory_return==EVENT_FRAME_READY || memory_return==EVENT_FRAME_FLAGS ||
                 memory_return==EVENT_FRAME_CS || memory_return==EVENT_FRAME_IP ||
                 memory_return==EVENT_FRAME_ERROR || memory_return==EVENT_FRAME_OLD_SP ||
                 memory_return==EVENT_FRAME_OLD_SS || memory_return==EVENT_TSS_PAIR))
                assert(event_delivery_active && event_packet.valid &&
                       event_packet.protected_mode);
            if (ins_precheck_active) begin
                assert(opcode==8'h6c || opcode==8'h6d);
                assert((state==MEMORY_CHECK && memory_return==STRING_FIRST &&
                        memory_segmented && !memory_io && memory_write && memory_role==0 &&
                        memory_kind==1 && memory_offset==gpr[7] &&
                        memory_size==(wide ? 2 : 1)) ||
                       (state==BUS && memory_return==STRING_FIRST &&
                        !memory_segmented && memory_io && !memory_write));
            end
            if (rst_n && $past(rst_n && state==MEMORY_CHECK)) begin
                assert($stable(segs_o) && $stable(flags_o));
                for (integer r=0;r<8;r=r+1)
                    if (r!=1 && r!=6 && r!=7 && !(r==4 && $past(i286p_pop_memory_fault)))
                        assert(gpr[r]==$past(gpr[r]));
                if ($past(i286p_pop_memory_fault)) assert(gpr[4]==$past(pending_sp));
                if ($past(msw[0] && !data_reference_allow &&
                          !event_delivery_active && !protected_iret_active)) begin
                    if ($past(ins_precheck_active)) begin
                        assert(gpr[6]==$past(gpr[6]));
                        assert(gpr[7]==$past(gpr[7])+$past(string_delta));
                        assert(gpr[1]==($past(repeat_valid) ? $past(gpr[1])-16'd2 : $past(gpr[1])));
                    end else if ($past((opcode==8'ha4 || opcode==8'ha5) &&
                        (memory_return==STRING_FIRST || memory_return==STRING_COMMIT))) begin
                        assert(gpr[6]==$past(gpr[6])+$past(string_delta));
                        assert(gpr[7]==($past(memory_return)==STRING_COMMIT ?
                            $past(gpr[7])+$past(string_delta) : $past(gpr[7])));
                        assert(gpr[1]==($past(repeat_valid) ? $past(gpr[1])-
                            ($past(memory_return)==STRING_COMMIT ? 16'd2 : 16'd1) : $past(gpr[1])));
                    end else if ($past((opcode==8'ha6 || opcode==8'ha7) &&
                        (memory_return==STRING_FIRST || memory_return==STRING_COMMIT))) begin
                        assert(gpr[7]==$past(gpr[7])+$past(string_delta));
                        assert(gpr[6]==($past(memory_return)==STRING_COMMIT ?
                            $past(gpr[6])+$past(string_delta) : $past(gpr[6])));
                        assert(gpr[1]==($past(repeat_valid) ? $past(gpr[1])-
                            ($past(memory_return)==STRING_COMMIT ? 16'd2 : 16'd1) : $past(gpr[1])));
                    end else if ($past((opcode==8'haa || opcode==8'hab) && memory_return==STRING_COMMIT)) begin
                        assert(gpr[6]==$past(gpr[6]));
                        assert(gpr[7]==$past(gpr[7])+$past(string_delta));
                        assert(gpr[1]==($past(repeat_valid) ? $past(gpr[1])-16'd2 : $past(gpr[1])));
                    end else if ($past((opcode==8'h6e || opcode==8'h6f) && memory_return==STRING_FIRST)) begin
                        assert(gpr[6]==$past(gpr[6])+$past(string_delta));
                        assert(gpr[7]==$past(gpr[7]));
                        assert(gpr[1]==($past(repeat_valid) ? $past(gpr[1])-16'd2 : $past(gpr[1])));
                    end else assert($stable(regs_o));
                end else if ($past(i286p_ins_real_fault)) begin
                    // A36: real-mode INS keeps the protected-mode DI/CX repair state.
                    assert(gpr[6]==$past(gpr[6]));
                    assert(gpr[7]==$past(gpr[7])+$past(string_delta));
                    assert(gpr[1]==($past(repeat_valid) ? $past(gpr[1])-16'd2 : $past(gpr[1])));
                end else if (!$past(i286p_pop_memory_fault)) assert($stable(regs_o));
                if ($past(data_reference_allow)) begin
                    if ($past(memory_precheck_only)) begin
                        assert(state==$past(memory_return) && !memory_precheck_only);
                    end else if ($past(ins_precheck_active)) begin
                        assert(state==BUS && memory_io && !memory_segmented && !memory_write);
                        assert(memory_address=={8'h0,$past(gpr[2])} &&
                               memory_size==$past(memory_size));
                        assert(ins_precheck_active);
                    end else begin
                        assert(state==BUS && memory_address==$past(data_reference_address));
                        assert($stable(memory_role) && $stable(memory_offset) && $stable(memory_size));
                        assert($stable(memory_kind) && $stable(memory_write) && $stable(memory_data));
                    end
                end else begin
                    if ($past(event_delivery_active && !task_switch_active &&
                              !protected_iret_active && data_reference_fault && msw[0])) begin
                        assert(`I286P_DELIVERY_OUTCOME($past(data_reference_vector)) &&
                               !core_bus_req);
                    end else if ($past(!(protected_iret_active && msw[0] && data_reference_fault) &&
                              (event_delivery_active || task_switch_active || protected_iret_active))) begin
                        // Table 7-4: a protected IRET source-stack fault is a
                        // restartable #SS(0), not a stop.
                        assert(state==STOPPED && fault_code_o==3 && !core_bus_req);
                    end else begin
                        assert(state==EVENT_START && !event_packet.instruction_retired && !core_bus_req);
                        assert(event_vector_o==($past(data_reference_fault && msw[0]) ?
                                               $past(data_reference_vector) : 8'd13));
                        assert(event_packet.saved_ip==$past(instruction_ip) && !retire_o);
                    end
                end
            end
            if (rst_n && $past(rst_n && state==MEMORY_CHECK && data_reference_fault)) begin
                if ($past(event_delivery_active && !task_switch_active &&
                          !protected_iret_active && msw[0])) begin
                    assert(`I286P_DELIVERY_OUTCOME($past(data_reference_vector)));
                end else if ($past(!(protected_iret_active && msw[0] && data_reference_fault) &&
                          (event_delivery_active || task_switch_active || protected_iret_active))) begin
                    assert(state==STOPPED && fault_code_o==3);
                end else begin
                    assert(event_packet.valid);
                    if ($past(msw[0])) begin
                        assert(event_packet.vector==$past(data_reference_vector));
                        assert(event_packet.error_present);
                        assert(event_packet.error_code==$past(data_reference_error));
                    end else begin
                        assert(event_packet.vector==13 && !event_packet.error_present);
                    end
                    assert(event_packet.saved_cs==$past(cs));
                    assert(event_packet.saved_ip==$past(instruction_ip));
                    assert(event_packet.saved_flags==$past(flags));
                    assert(event_packet.saved_sp==$past(i286p_pop_memory_fault ? pending_sp : gpr[4]));
                    assert(event_packet.deferred_valid==!$past(ins_precheck_active &&
                        (opcode==8'h6c || opcode==8'h6d) && memory_return==STRING_FIRST));
                    assert(event_packet.deferred_flags==$past(pending_flags));
                    assert(event_packet.deferred_register_value==$past(pending_register_value));
                end
            end
            // Check reference construction before bus-owner holding. Its
            // separate properties cover external request retention/stability.
            if (core_bus_req && core_bus_segmented && !event_bus_path_active) begin
                if (core_bus_fetch) begin
                    assert(core_bus_segment==1 && core_bus_kind==2 && core_bus_size==1);
                    assert(fetch_reference_allow && core_bus_offset==ip);
                    case (core_bus_segment)
                        0: assert(core_bus_addr==seg_bases_o[23:0]+{8'h0,core_bus_offset});
                        1: assert(core_bus_addr==seg_bases_o[47:24]+{8'h0,core_bus_offset});
                        2: assert(core_bus_addr==seg_bases_o[71:48]+{8'h0,core_bus_offset});
                        3: assert(core_bus_addr==seg_bases_o[95:72]+{8'h0,core_bus_offset});
                        default: assert(0);
                    endcase
                end else begin
                    if (rst_n && $past(rst_n && state==MEMORY_CHECK &&
                                       data_reference_allow && !memory_io)) begin
                        assert(!core_bus_io && core_bus_size>=1 && core_bus_size<=6);
                        assert(data_reference_allow);
                        assert(core_bus_kind==memory_kind && core_bus_size==memory_size);
                        case (core_bus_segment)
                            0: assert(core_bus_addr==seg_bases_o[23:0]+{8'h0,core_bus_offset});
                            1: assert(core_bus_addr==seg_bases_o[47:24]+{8'h0,core_bus_offset});
                            2: assert(core_bus_addr==seg_bases_o[71:48]+{8'h0,core_bus_offset});
                            3: assert(core_bus_addr==seg_bases_o[95:72]+{8'h0,core_bus_offset});
                            default: assert(0);
                        endcase
                    end
                    if (rst_n && $past(rst_n && state==BUS && core_bus_ready &&
                        memory_remaining>1 && data_reference_allow && !memory_io)) begin
                        assert(!core_bus_io && core_bus_size>=1 && core_bus_size<=6);
                        assert(data_reference_allow);
                        assert(core_bus_kind==memory_kind && core_bus_size==memory_size);
                        assert(core_bus_segment==$past(core_bus_segment));
                        assert(core_bus_offset==$past(core_bus_offset)+16'd1);
                        // A40: a real-mode access that steps past offset FFFF
                        // continues at offset 0000 of the same segment.
                        if (!msw[0] && core_bus_offset==16'd0)
                            assert(core_bus_addr==$past(core_bus_addr)+24'd1-24'h010000);
                        else assert(core_bus_addr==$past(core_bus_addr)+24'd1);
                    end
                end
            end
            if (rst_n && state==MEMORY_CHECK &&
                (opcode==8'h6c || opcode==8'h6d) && memory_return==STRING_FIRST)
                assert(ins_precheck_active);
            if (rst_n && $past(rst_n && bus_req_o && !bus_ready_i)) begin
                assert($stable(bus_segmented_o) && $stable(bus_segment_o));
                assert($stable(bus_offset_o) && $stable(bus_size_o) && $stable(bus_kind_o));
            end
            // Halt persists through idle recognition/acknowledgement, but
            // cannot own an instruction execution state or memory transfer.
            // An extension transfer served during HLT is not a halt cycle.
            assert(bus_halt_cycle_o==(halt_latch && !shutdown_o && !pedc_transfer));
            assert(bus_shutdown_cycle_o==shutdown_o);
            assert(!(bus_halt_cycle_o && bus_shutdown_cycle_o));
            if (bus_halt_cycle_o) assert(!bus_req_o);
            if (halt_latch && !shutdown_o)
                assert(state==HALTED || state==BOUNDARY || state==EVENT_POLL || pedc_transfer);
            if (state==HALTED) assert(halt_latch);
            if (rst_n && $past(rst_n && state==FETCH && !prefix_active &&
                owner_cpu_grant && cpu_bus_ready && !fetch_reference_fault))
                assert(instruction_tf==$past(flags[8]));
            if (rst_n && $past(rst_n && async_boundary && async_step && !ss_shadow &&
                !((state==STRING_BOUNDARY || state==WAIT_BUSY) && instruction_ss_shadow)))
                assert(async_poll && async_valid && async_vector==1);
            if (async_boundary || async_poll) assert(!core_bus_req);
            // WAIT can select an event on the same clock that BUSY drops.
            // Its retirement enters BOUNDARY before the event controller's
            // held valid/acknowledge is consumed in EVENT_POLL.
            if (inta_req_o) begin
                assert(async_poll || (state==WAIT_BUSY && !escape_op) ||
                       (state==BOUNDARY && $past(state==WAIT_BUSY && !escape_op)));
                assert(!core_bus_req);
            end
            // A selected event also waits while an extension operand transfer,
            // which has higher bus priority than EU data (PRM App. A), runs.
            if (async_valid)
                assert(async_poll || (state==BOUNDARY && $past(state==WAIT_BUSY && !escape_op)) ||
                       (pedc_transfer && (pedc_resume==EVENT_POLL || pedc_resume==STRING_POLL ||
                                          pedc_resume==WAIT_BUSY)));
            if (state==STRING_BOUNDARY || state==STRING_POLL) begin
                assert(string_op && repeat_valid && gpr[1]!=0);
            end
            cov_deep_nmi_event: cover(event_o && event_vector_o==2);
            cov_shallow_inta_stall: cover(inta_req_o && !inta_ready_i);
            cov_deep_intr_vec20: cover(event_o && event_vector_o==8'h20);
            cov_deep_async_nmi: cover(event_o && witnessed_async && event_vector_o==2);
            cov_deep_async_halt: cover(event_o && witnessed_async && witnessed_halt);
            cov_deep_async_rep: cover(event_o && witnessed_async && witnessed_rep);
            cov_deep_async_debug_tf: cover(event_o && witnessed_async && witnessed_debug && event_vector_o==1);
            // Strengthen induction with the real continuation invariant rather
            // than assuming arbitrary memory-return encodings are reachable.
            assert(memory_return == FETCH || memory_return == EXECUTE || memory_return == COMMIT_MEMORY ||
                   memory_return == IO_DONE || memory_return == PUSH_DONE || memory_return == POP_DONE ||
                   memory_return == FAR_CS_DONE || memory_return == FAR_CALL_DONE || memory_return == FAR_RETURN_DONE ||
                   memory_return == EVENT_VECTOR || memory_return == EVENT_FLAGS || memory_return == EVENT_CS || memory_return == EVENT_COMMIT ||
                   memory_return == EVENT_GATE_TAIL || memory_return == EVENT_GATE_VALIDATE ||
                   memory_return == EVENT_FRAME_READY || memory_return == EVENT_FRAME_FLAGS ||
                   memory_return == EVENT_FRAME_CS || memory_return == EVENT_FRAME_IP ||
                   memory_return == EVENT_FRAME_ERROR || memory_return == EVENT_FRAME_OLD_SP ||
                   memory_return == EVENT_FRAME_OLD_SS || memory_return == EVENT_TSS_PAIR ||
                   memory_return == EVENT_PROTECTED_COMMIT ||
                    memory_return == SYSTEM_DESC_MORE || memory_return == SYSTEM_DESC_VALIDATE ||
                    memory_return == SYSTEM_DESC_COMMIT || memory_return == SYSTEM_QUERY_VALIDATE ||
                   memory_return == ALL_NEXT || memory_return == ENTER_FIRST || memory_return == ENTER_READ ||
                   memory_return == ENTER_COPY || memory_return == ENTER_COMMIT || memory_return == LEAVE_DONE ||
                    memory_return == IRET_OUTER_SS || memory_return == IRET_OUTER_NEXT ||
                    memory_return == RET_OUTER_SS || memory_return == RET_OUTER_NEXT ||
                    // CALL_DESC_CHECK is entered directly, never as a
                    // memory continuation.
                    memory_return == CALL_DESC_TAIL ||
                    memory_return == CALL_FRAME_READY || memory_return == CALL_TSS_PAIR ||
                    memory_return == CALL_STACK_WRITE_OLD_SP || memory_return == CALL_STACK_WRITE_OLD_CS ||
                    memory_return == CALL_STACK_WRITE_RETURN || memory_return == CALL_GATE_COMMIT ||
                    memory_return == CALL_PARAM_READ || memory_return == CALL_PARAM_WRITE ||
                    memory_return == CALL_PARAM_NEXT ||
                   memory_return == SYSTEM_DONE ||
                   memory_return == STRING_FIRST || memory_return == STRING_COMMIT ||
                   // Task-switch, ESC register-save and final call-gate
                   // continuations added after this list was written.
                   memory_return == CALL_DESC_FINAL ||
                   memory_return == ESC_REG_IP || memory_return == ESC_REG_CS ||
                   memory_return == ESC_REG_DONE ||
                   memory_return == ESC_MEM_OFFSET || memory_return == ESC_MEM_SEGMENT ||
                   memory_return == PEDC_MEM_DONE || memory_return == PEDC_IO_DONE ||
                   memory_return == PEDC_DONE ||
                   memory_return == RM_FRAME_1 || memory_return == RM_FRAME_2 ||
                   memory_return == RM_FRAME_3 || memory_return == LOADALL_READ ||
                   memory_return == TASK_GATE_TSS_TAIL || memory_return == TASK_GATE_TSS_CHECK ||
                   memory_return == TASK_LDT_VALIDATE || memory_return == TASK_ENTRY_COMMIT ||
                   memory_return == TASK_RETURN_LINK_CHECK ||
                   memory_return == TASK_RETURN_TSS_TAIL || memory_return == TASK_RETURN_TSS_CHECK ||
                   memory_return == TASK_RETURN_CURRENT_ACCESS ||
                   memory_return == TASK_SWITCH_BACKLINK ||
                   memory_return == TASK_SWITCH_DIRECT_CURRENT_CHECK ||
                   memory_return == TASK_CLEAR_BUSY_WRITE ||
                   memory_return == TASK_SWITCH_SAVE || memory_return == TASK_SWITCH_SAVE_NEXT ||
                   memory_return == TASK_SWITCH_LOAD || memory_return == TASK_SWITCH_LOAD_NEXT);
            // Only a protected inter-level CALL gate reads a TSS stack pair.
            // Keep this continuation tied to its architectural owner so an
            // arbitrary BUS return code cannot fabricate a protected transfer.
            if (rst_n && state==BUS && memory_return==CALL_TSS_PAIR)
                assert(msw[0] && protected_call_through_gate);
            if (rst_n && state==BUS &&
                (memory_return==CALL_DESC_TAIL || memory_return==CALL_DESC_CHECK ||
                 memory_return==CALL_FRAME_READY || memory_return==CALL_STACK_WRITE_OLD_SP ||
                 memory_return==CALL_STACK_WRITE_OLD_CS || memory_return==CALL_STACK_WRITE_RETURN ||
                 memory_return==CALL_GATE_COMMIT || memory_return==CALL_PARAM_READ ||
                 memory_return==CALL_PARAM_WRITE || memory_return==CALL_PARAM_NEXT ||
                 memory_return==CALL_DESC_FINAL))
                assert(msw[0]);
            // Outer stack returns are likewise owned by a live protected
            // IRET/RET, not by an arbitrary real-mode BUS return code.
            if (rst_n && state==BUS &&
                (memory_return==IRET_OUTER_SS || memory_return==IRET_OUTER_NEXT))
                assert(msw[0] && protected_iret_active && iret_outer_active);
            if (rst_n && state==BUS &&
                (memory_return==RET_OUTER_SS || memory_return==RET_OUTER_NEXT))
                assert(msw[0] && protected_ret_active && ret_outer_active);
            // Protected IRET's descriptor-load continuation is reachable only
            // from a live protected return packet. Bind both entry states so
            // induction cannot begin inside the code-load wait with PE clear.
            if (rst_n && state==IRET_OUTER_NEXT)
                assert(msw[0] && protected_iret_active && iret_outer_active);
            if (rst_n && state==IRET_CODE_START)
                assert(msw[0] && protected_iret_active);
            // The ring-transition stack selector is entered only after the
            // protected TSS stack-pair read has completed successfully.
            if (rst_n && state==CALL_TSS_PAIR)
                assert(msw[0] && protected_call_through_gate);
            if (rst_n && state==CALL_STACK_SELECT)
                assert(msw[0] && protected_call_stack_active &&
                       protected_call_through_gate);
            if (rst_n && (state==MEMORY_CHECK || state==BUS) &&
                memory_return==FAR_RETURN_DONE)
                assert(opcode==8'hca || opcode==8'hcb || opcode==8'hcf);
            if (rst_n && state==RET_CODE_START)
                assert(msw[0] && protected_ret_active);
            if (state == BUS) begin
                assert(memory_remaining >= 1 && memory_remaining <= 6);
                assert(({1'b0,memory_index}+{1'b0,memory_remaining})<=6);
                if (opcode==8'h0f)
                    assert(memory_return==EXECUTE || memory_return==COMMIT_MEMORY ||
                            memory_return==SYSTEM_DONE || memory_return==LOADALL_READ ||
                            // Extension-channel words are served at a boundary
                            // with the previous instruction's opcode still held.
                            memory_return==PEDC_MEM_DONE || memory_return==PEDC_IO_DONE ||
                            memory_return==PEDC_DONE ||
                            memory_return==SYSTEM_DESC_MORE || memory_return==SYSTEM_DESC_VALIDATE ||
                            memory_return==SYSTEM_DESC_COMMIT || memory_return==SYSTEM_QUERY_VALIDATE ||
                           memory_return==EVENT_VECTOR || memory_return==EVENT_FLAGS ||
                           memory_return==EVENT_CS || memory_return==EVENT_COMMIT ||
                           memory_return==EVENT_GATE_TAIL || memory_return==EVENT_GATE_VALIDATE ||
                           memory_return==EVENT_FRAME_READY || memory_return==EVENT_FRAME_FLAGS ||
                           memory_return==EVENT_FRAME_CS || memory_return==EVENT_FRAME_IP ||
                           memory_return==EVENT_FRAME_ERROR || memory_return==EVENT_FRAME_OLD_SP ||
                           memory_return==EVENT_FRAME_OLD_SS || memory_return==EVENT_TSS_PAIR ||
                           // An event after an 0F instruction may switch tasks
                           // through an IDT task gate with the opcode still 0F.
                           memory_return==TASK_GATE_TSS_TAIL || memory_return==TASK_GATE_TSS_CHECK ||
                           memory_return==TASK_SWITCH_BACKLINK || memory_return==TASK_SWITCH_SAVE ||
                           memory_return==TASK_SWITCH_SAVE_NEXT || memory_return==TASK_SWITCH_LOAD ||
                           memory_return==TASK_SWITCH_LOAD_NEXT || memory_return==TASK_LDT_VALIDATE ||
                           memory_return==TASK_ENTRY_COMMIT);
                // Far CALL continuations belong to CALL far (9A) or CALL m32 (FF /3).
                if (memory_return==CALL_DESC_TAIL || memory_return==CALL_DESC_CHECK ||
                    memory_return==CALL_DESC_FINAL || memory_return==CALL_FRAME_READY ||
                    memory_return==CALL_TSS_PAIR || memory_return==CALL_STACK_WRITE_OLD_SP ||
                    memory_return==CALL_STACK_WRITE_OLD_CS || memory_return==CALL_STACK_WRITE_RETURN ||
                    memory_return==CALL_GATE_COMMIT || memory_return==CALL_PARAM_READ ||
                    memory_return==CALL_PARAM_WRITE || memory_return==CALL_PARAM_NEXT)
                    assert(opcode==8'h9a || opcode==8'hea || opcode==8'hff);
                // Outer-level RETF and IRET stack reads belong to their opcodes.
                if (memory_return==RET_OUTER_SS || memory_return==RET_OUTER_NEXT)
                    assert(opcode==8'hca || opcode==8'hcb);
                if (memory_return==IRET_OUTER_SS || memory_return==IRET_OUTER_NEXT)
                    assert(opcode==8'hcf);
            end
            // The same opcode ownership holds in the transfer states themselves,
            // so induction cannot start a far transfer under a foreign opcode.
            if (rst_n && (protected_call_path_state || protected_call_path_return))
                assert(opcode==8'h9a || opcode==8'hea ||
                       (opcode==8'hff && (modrm[5:3]==3'd3 || modrm[5:3]==3'd5) &&
                        modrm[7:6]!=2'b11));
            // CS loads for far transfers carry their instruction's opcode:
            // target 2 is IRET, 3 a far CALL/JMP gate target, 4 a far RET.
            // Target 0 is the direct far JMP/CALL CS load from EXECUTE.
            // RETF/IRET only start a segment load for the outer-level SS, from
            // RET_OUTER_NEXT/IRET_OUTER_NEXT after the SS word is ready.
            if (rst_n && state==SEGMENT_LOAD_WAIT && (protected_ret_active || ret_outer_active))
                assert(protected_ret_active && ret_outer_active && ret_outer_ss_ready &&
                       segment_load_target==2);
            if (rst_n && state==SEGMENT_LOAD_WAIT && (protected_iret_active || iret_outer_active))
                assert(protected_iret_active && iret_outer_active && iret_outer_ss_ready &&
                       segment_load_target==2);
            // Protected POP Sreg commits SP only with a validated segment; a
            // selector fault leaves SP for the restart (App. B POP).
            if (rst_n && $past(rst_n && state==SEGMENT_LOAD_WAIT && segment_load_done &&
                               pop_segment_protected && !task_switch_active &&
                               !event_stack_active && !protected_call_stack_active &&
                               !protected_ret_active && !iret_outer_active)) begin
                if ($past(!segment_load_fault && (segment_load_target!=2 || segment_load_cache_valid)))
                    assert(gpr[4]==$past(gpr[4])+16'd2 && state==BOUNDARY && retire_o);
                if ($past(segment_load_fault))
                    assert(gpr[4]==$past(gpr[4]) && !retire_o);
            end
            // The ESC command phase runs only for an ESC opcode, outside every
            // far-transfer, task and event path.
            if (rst_n && (state==ESC_REG_IP || state==ESC_REG_CS || state==ESC_REG_DONE ||
                          state==ESC_MEM_OFFSET || state==ESC_MEM_SEGMENT ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==ESC_REG_IP || memory_return==ESC_REG_CS ||
                            memory_return==ESC_REG_DONE || memory_return==ESC_MEM_OFFSET ||
                            memory_return==ESC_MEM_SEGMENT))))
                assert(escape_op && !protected_ret_active && !ret_outer_active &&
                       !protected_iret_active && !iret_outer_active &&
                       !protected_call_stack_active && !task_switch_active &&
                       // Protected memory forms now run once their first operand
                       // word checks pass (A32).
                       !event_delivery_active && (modrm[7:6]==2'b11 || !msw[0] || esc_operand_ok));
            // Any ModRM encoding decode rejects never reaches a later stage.
            if (rst_n && opcode_modrm &&
                (state==DISPLACEMENT || state==AFTER_DISP || state==IMMEDIATE ||
                 state==PREPARE || state==EXECUTE ||
                 ((state==BUS || state==MEMORY_CHECK) && memory_return==EXECUTE)))
                assert(modrm_valid);
            // Decode rejects MOV Sreg to CS and reg fields 4-7 before any later stage.
            if (rst_n && opcode==8'h8e &&
                (state==DISPLACEMENT || state==AFTER_DISP || state==IMMEDIATE ||
                 state==PREPARE || state==EXECUTE ||
                 ((state==BUS || state==MEMORY_CHECK) && memory_return==EXECUTE)))
                assert(modrm[5:3]==3'd0 || modrm[5:3]==3'd2 || modrm[5:3]==3'd3);
            // CS is never a segment-load target (MOV CS is rejected at decode),
            // and the CALL-gate stack switch belongs to its CALL instruction.
            if (rst_n && state==SEGMENT_LOAD_WAIT) assert(segment_load_target!=2'd1);
            if (rst_n && protected_call_stack_active && state!=STOPPED)
                assert(opcode==8'h9a ||
                       (opcode==8'hff && modrm[5:3]==3'd3 && modrm[7:6]!=2'b11));
            // The stack-switch flag lives from the TSS SS:SP read to the gate
            // commit (or a fault through enter_event).
            if (rst_n && protected_call_stack_active)
                assert(!task_switch_active && !event_delivery_active && !event_stack_active);
            if (rst_n && protected_call_stack_active)
                assert(state==STOPPED || state==CALL_STACK_SELECT ||
                       (state==SEGMENT_LOAD_WAIT && segment_load_target==2) ||
                       state==CALL_STACK_WRITE_OLD_SP || state==CALL_STACK_WRITE_OLD_CS ||
                       state==CALL_STACK_WRITE_RETURN || state==CALL_PARAM_READ ||
                       state==CALL_PARAM_WRITE || state==CALL_PARAM_NEXT ||
                       state==CALL_GATE_COMMIT ||
                       ((state==BUS || state==MEMORY_CHECK) &&
                        (memory_return==CALL_STACK_WRITE_OLD_SP ||
                         memory_return==CALL_STACK_WRITE_OLD_CS ||
                         memory_return==CALL_STACK_WRITE_RETURN ||
                         memory_return==CALL_PARAM_READ || memory_return==CALL_PARAM_WRITE ||
                         memory_return==CALL_PARAM_NEXT || memory_return==CALL_GATE_COMMIT)));
            // Outside the stack-switch and task paths, the segment-load target
            // is the one the instruction named.
            if (rst_n && state==SEGMENT_LOAD_WAIT && !task_switch_active &&
                !event_stack_active && !protected_call_stack_active &&
                !protected_ret_active && !iret_outer_active) begin
                if (load_far_pointer_protected)
                    assert(segment_load_target==(opcode==8'hc4 ? 2'd0 : 2'd3));
                if (pop_segment_protected)
                    assert(segment_load_target==(opcode==8'h07 ? 2'd0 :
                                                 opcode==8'h17 ? 2'd2 : 2'd3));
                if (opcode==8'h8e) assert(segment_load_target==modrm[4:3]);
            end
            // LES/LDS write the offset register only with the loaded segment.
            if (rst_n && $past(rst_n && state==SEGMENT_LOAD_WAIT && segment_load_done &&
                               load_far_pointer_protected && !task_switch_active &&
                               !event_stack_active && !segment_load_fault))
                assert(gpr[$past(modrm[5:3])]==$past(memory_result[15:0]) && retire_o);
            // Only WAIT and ESC stall on BUSY.
            if (rst_n && state==WAIT_BUSY) assert(opcode==8'h9b || escape_op);
            // An extension-channel transfer resumes the boundary, string poll or
            // BUSY wait it interrupted, and is a plain word transfer.
            if (rst_n && (state==PEDC_START || state==PEDC_MEM_DONE || state==PEDC_IO_DONE ||
                          state==PEDC_DONE ||
                          ((state==BUS || state==MEMORY_CHECK) &&
                           (memory_return==PEDC_MEM_DONE || memory_return==PEDC_IO_DONE ||
                            memory_return==PEDC_DONE)))) begin
                assert(pedc_resume==EVENT_POLL || pedc_resume==STRING_POLL ||
                       pedc_resume==WAIT_BUSY);
                if (state==BUS) assert(memory_size==2 && !memory_segmented);
                // A string poll resumes only a live repeated string.
                if (pedc_resume==STRING_POLL) assert(string_op && repeat_valid && gpr[1]!=0);
                if (pedc_resume==WAIT_BUSY) assert(opcode==8'h9b || escape_op);
                // While halted, a request is served only from the halt boundary.
                if (halt_latch) assert(pedc_resume==EVENT_POLL);
                // An ESC held on BUSY accepts no interrupt, before or after a transfer.
                if (pedc_resume==WAIT_BUSY && escape_op) assert(!async_valid && !inta_req_o);
                assert(!event_delivery_active && !task_switch_active);
            end
            // Reset clears code_load_target and the core only assigns 0..6.
            if (rst_n) assert(code_load_target<=6);
            // Target 6 is the CS reload of a JMP through a call gate (B-54).
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==6)
                assert(protected_call_direct_jump && protected_call_through_gate &&
                       (opcode==8'hea ||
                        (opcode==8'hff && modrm[5:3]==3'd5 && modrm[7:6]!=2'b11)));
            if (rst_n && $past(rst_n && state==CODE_LOAD_WAIT && code_load_target==6 &&
                               code_load_done && code_load_cache_valid && !code_load_fault &&
                               !code_load_special && code_load_special_descriptor==48'd0 &&
                               code_load_request_selector=={protected_call_target_selector[15:2],2'b00} &&
                               code_load_request_offset==protected_call_target_offset))
                assert(state==BOUNDARY && retire_o && cs==$past(code_load_selector) &&
                       ip==$past(protected_call_target_offset) &&
                       gpr[4]==$past(gpr[4]) && ss==$past(ss));
            // (Only a far JMP starts it; protected far CALL validates its target
            // descriptor through CALL_DESC_* instead.)
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==0)
                assert(opcode==8'hea ||
                       (opcode==8'hff && modrm[5:3]==3'd5 && modrm[7:6]!=2'b11));
            // Far RETF/IRET and CALL-gate transfers run from an instruction the
            // CPU fetched, so the event engine never owns the bus there.
            if (rst_n && (state==RET_CODE_START || state==RET_OUTER_NEXT ||
                          state==RET_OUTER_SS || state==RET_COMMIT ||
                          state==IRET_CODE_START || state==IRET_OUTER_NEXT ||
                          state==IRET_OUTER_SS || state==IRET_COMMIT ||
                          protected_call_path_state))
                assert(bus_owner!=2);
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==2) assert(opcode==8'hcf);
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==3)
                assert(opcode==8'h9a || opcode==8'hea ||
                       (opcode==8'hff && (modrm[5:3]==3'd3 || modrm[5:3]==3'd5) &&
                        modrm[7:6]!=2'b11));
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==4)
                assert(opcode==8'hca || opcode==8'hcb);
            if (rst_n && (state==RET_CODE_START || state==RET_OUTER_NEXT ||
                          state==RET_OUTER_SS || state==RET_COMMIT))
                assert(opcode==8'hca || opcode==8'hcb);
            // The transfer flags themselves carry opcode ownership: they are set
            // by their instruction and cleared by commit or by enter_event.
            if (rst_n && (protected_iret_active || iret_outer_active) && state!=STOPPED)
                assert(opcode==8'hcf);
            if (rst_n && (protected_ret_active || ret_outer_active) && state!=STOPPED)
                assert(opcode==8'hca || opcode==8'hcb);
            // A protected IRET/RETF flag lives only along its own return path,
            // from the frame read to commit (or a fault through enter_event).
            if (rst_n && protected_iret_active && state!=STOPPED)
                assert(state==FAR_RETURN_DONE || state==IRET_OUTER_NEXT || state==IRET_OUTER_SS ||
                       state==IRET_CODE_START || state==IRET_COMMIT ||
                       (state==CODE_LOAD_WAIT && code_load_target==2) ||
                       (state==SEGMENT_LOAD_WAIT && segment_load_target==2) ||
                       ((state==BUS || state==MEMORY_CHECK) &&
                        (memory_return==FAR_RETURN_DONE || memory_return==IRET_OUTER_NEXT ||
                         memory_return==IRET_OUTER_SS)));
            if (rst_n && protected_ret_active && state!=STOPPED)
                assert(state==RET_OUTER_NEXT || state==RET_OUTER_SS ||
                       state==RET_CODE_START || state==RET_COMMIT ||
                       (state==CODE_LOAD_WAIT && code_load_target==4) ||
                       (state==SEGMENT_LOAD_WAIT && segment_load_target==2) ||
                       ((state==BUS || state==MEMORY_CHECK) &&
                        (memory_return==RET_OUTER_NEXT || memory_return==RET_OUTER_SS)));
            // A task switch ends at TASK_ENTRY_COMMIT or a fault; no
            // instruction-stream state runs while one is active.
            if (rst_n && (task_switch_active || task_return_active || task_switch_from_event))
                assert((state>=TASK_GATE_TSS_TAIL && state<=TASK_LDT_VALIDATE) ||
                       (state>=TASK_SWITCH_DIRECT_CURRENT_START &&
                        state<=TASK_SWITCH_DIRECT_CURRENT_CHECK) ||
                       (state==CODE_LOAD_WAIT && code_load_target==5) ||
                       state==SEGMENT_LOAD_WAIT ||
                       state==STOPPED || state==SHUTDOWN || state==EVENT_START ||
                       ((state==BUS || state==MEMORY_CHECK) &&
                        ((memory_return>=TASK_GATE_TSS_TAIL && memory_return<=TASK_LDT_VALIDATE) ||
                         (memory_return>=TASK_SWITCH_DIRECT_CURRENT_START &&
                          memory_return<=TASK_SWITCH_DIRECT_CURRENT_CHECK))));
            // Any other task switch is a CALL/JMP through a task gate or TSS.
            if (rst_n && task_switch_active && !task_switch_from_event && !task_return_active &&
                state!=STOPPED)
                assert(opcode==8'h9a || opcode==8'hea || opcode==8'hff);
            // A task return is the NT IRET's own switch from start to commit.
            if (rst_n && task_return_active && state!=STOPPED)
                assert(opcode==8'hcf && task_switch_active && !task_switch_from_event);
            // The outer-level flag is set only together with its transfer flag,
            // and a far RETF/IRET never runs inside a task switch (an NT IRET
            // uses task_return_active instead).
            if (rst_n && iret_outer_active && state!=STOPPED) assert(protected_iret_active);
            if (rst_n && ret_outer_active && state!=STOPPED) assert(protected_ret_active);
            if (rst_n && (protected_iret_active || protected_ret_active) && state!=STOPPED)
                assert(!task_switch_active);
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==2)
                assert(protected_iret_active);
            if (rst_n && state==CODE_LOAD_WAIT && code_load_target==4)
                assert(protected_ret_active);
            // The outer SS word is read only after the frame preflight.
            if (rst_n && iret_outer_ss_ready && state!=STOPPED) assert(iret_outer_preflight_done && iret_outer_active);
            if (rst_n && ret_outer_ss_ready && state!=STOPPED) assert(ret_outer_preflight_done && ret_outer_active);
            // The return CS is validated after the outer frame preflight and
            // before the outer SS word is read.
            if (rst_n && (state==IRET_CODE_START || (state==CODE_LOAD_WAIT && code_load_target==2)))
                assert(!iret_outer_ss_ready && (!iret_outer_active || iret_outer_preflight_done));
            if (rst_n && (state==RET_CODE_START || (state==CODE_LOAD_WAIT && code_load_target==4)))
                assert(!ret_outer_ss_ready && (!ret_outer_active || ret_outer_preflight_done));
            if (rst_n && (state==IRET_CODE_START || state==IRET_OUTER_NEXT ||
                          state==IRET_OUTER_SS || state==IRET_COMMIT))
                assert(opcode==8'hcf);
            if (rst_n && (state==MEMORY_CHECK || state==BUS) &&
                memory_return==EVENT_FRAME_ERROR) begin
                assert(event_delivery_active && event_packet.protected_mode &&
                       event_packet.error_present);
            end
            // An accepted divider operation owns the CPU until its result is ready.
            assert(!md_busy || state==MULDIV_WAIT);
            if (state==MULDIV_WAIT) assert(muldiv_op);
            if (state==SYSTEM_DONE || (state==BUS && memory_return==SYSTEM_DONE)) begin
                assert(opcode==8'h0f && system_opcode==1);
                assert(modrm[5:3]<2 || modrm[5:3]==4);
            end
            if (state==EVENT_START || state==EVENT_VECTOR || state==EVENT_FLAGS ||
                state==EVENT_CS || state==EVENT_COMMIT || state==EVENT_GATE_TAIL ||
                state==EVENT_GATE_VALIDATE || state==EVENT_GATE_CHECK || state==EVENT_CODE_START ||
                state==EVENT_FRAME_CHECK || state==EVENT_FRAME_READY || state==EVENT_FRAME_FLAGS ||
                state==EVENT_FRAME_CS || state==EVENT_FRAME_IP || state==EVENT_FRAME_ERROR ||
                state==EVENT_FRAME_OLD_SP || state==EVENT_FRAME_OLD_SS ||
                state==EVENT_TSS_PAIR || state==EVENT_STACK_SELECT ||
                state==EVENT_PROTECTED_COMMIT || (state==BUS &&
                (memory_return==EVENT_VECTOR || memory_return==EVENT_FLAGS ||
                 memory_return==EVENT_CS || memory_return==EVENT_COMMIT ||
                 memory_return==EVENT_GATE_TAIL || memory_return==EVENT_GATE_VALIDATE ||
                 memory_return==EVENT_FRAME_READY || memory_return==EVENT_FRAME_FLAGS ||
                 memory_return==EVENT_FRAME_CS || memory_return==EVENT_FRAME_IP ||
                 memory_return==EVENT_FRAME_ERROR || memory_return==EVENT_FRAME_OLD_SP ||
                 memory_return==EVENT_FRAME_OLD_SS || memory_return==EVENT_TSS_PAIR ||
                 memory_return==EVENT_PROTECTED_COMMIT))) begin
            end
            // Stated for every delivery state (code/segment loads and task
            // switches included): the INT opcode is held until delivery ends.
            if (rst_n && event_delivery_active && event_packet.valid &&
                event_packet.software_interrupt && event_packet.instruction_retired)
                assert(opcode==8'hcc || opcode==8'hcd || opcode==8'hce);
            if (state==MULDIV_WAIT && aam_op) assert(md_flags==flags);
            if (state==STRING_START || state==STRING_FIRST || state==STRING_COMMIT ||
                (state==BUS && (memory_return==STRING_FIRST || memory_return==STRING_COMMIT))) begin
                assert(string_op);
                if (state!=STRING_START && repeat_valid) assert(gpr[1]!=0);
            end
            // The task-entry fault path loads the incoming task's registers,
            // segments, flags, TR/LDTR and MSW.TS before delivering its fault
            // (Intel 210498-005 9.6.4: handled in the new task).
            if (rst_n && $past(rst_n) && !retire_o && !event_o && !element_o &&
                !(state==EVENT_START && $past(task_switch_active))) begin
                if (!$past(state==MEMORY_CHECK && msw[0] && !data_reference_allow &&
                           !event_delivery_active && !protected_iret_active &&
                           (ins_precheck_active ||
                            ((opcode==8'ha4 || opcode==8'ha5 || opcode==8'ha6 || opcode==8'ha7) &&
                             (memory_return==STRING_FIRST || memory_return==STRING_COMMIT)) ||
                            ((opcode==8'haa || opcode==8'hab) && memory_return==STRING_COMMIT) ||
                            ((opcode==8'h6e || opcode==8'h6f) && memory_return==STRING_FIRST))) &&
                    !(state==EVENT_START && $past(state==STRING_START)) &&
                    !(state==EVENT_START && $past(i286p_ins_real_fault)) &&
                    !(state==EVENT_START && $past(state==MEMORY_CHECK && !msw[0] &&
                                                  opcode==8'h8f && memory_return==COMMIT_MEMORY)))
                    assert($stable(regs_o));
                // A36: a word-FFFF string #13 changes only CX, SI and DI.
                if (state==EVENT_START && $past(state==STRING_START))
                    assert(gpr[0]==$past(gpr[0]) && gpr[2]==$past(gpr[2]) &&
                           gpr[3]==$past(gpr[3]) && gpr[4]==$past(gpr[4]) &&
                           gpr[5]==$past(gpr[5]));
                // A37: a real-mode POP m destination #13 keeps only the SP increment.
                if (state==EVENT_START && $past(state==MEMORY_CHECK && !msw[0] &&
                                                opcode==8'h8f && memory_return==COMMIT_MEMORY))
                    assert(gpr[4]==$past(pending_sp) && gpr[0]==$past(gpr[0]) &&
                           gpr[6]==$past(gpr[6]) && gpr[7]==$past(gpr[7]));
                assert($stable(segs_o));
                // A38: AAM with a zero divisor rewrites the arithmetic flags.
                if (!(state==EVENT_START && $past(state==MULDIV_WAIT && aam_op)))
                    assert($stable(flags_o));
                else assert(flags_o==$past(aam_zero_flags));
                assert($stable(msw) && $stable(gdt_base) && $stable(gdt_limit));
                assert($stable(idt_base) && $stable(idt_limit));
            end
            if (event_o) begin
                assert($past(rst_n && (state==EVENT_COMMIT || state==EVENT_PROTECTED_COMMIT ||
                                       state==TASK_ENTRY_COMMIT)));
                if ($past(state==EVENT_PROTECTED_COMMIT && event_delivery_active &&
                    event_packet.protected_mode)) begin
                    assert(event_packet.valid && event_packet.protected_mode);
                    assert(cs==$past(event_target_selector) && cs_base==$past(event_target_base));
                    // A same-level handler starts below the saved SP by the frame
                    // size (FLAGS, CS, IP and any error code); an inner-level
                    // handler starts below the TSS stack pointer (pending_sp).
                    assert(gpr[4]==$past(event_stack_active ? pending_sp :
                        event_packet.saved_sp-(event_packet.error_present ? 16'd8 : 16'd6)));
                    assert(!(flags[8]));
                    if ($past(event_gate[43:40]==4'h6)) begin
                        assert(!(flags[9]));
                        assert(flags==(event_packet.saved_flags&16'hbcff));
                    end else begin
                        assert(flags[9]==event_packet.saved_flags[9]);
                        assert(flags==(event_packet.saved_flags&16'hbeff));
                    end
                    if ($past(event_stack_active)) begin
                        assert(ss==$past(event_new_ss_selector) &&
                               ss_base==$past(event_new_ss_base) && cache_valid[2]);
                    end else assert(ss==$past(ss) && ss_base==$past(ss_base));
                end else if (!$past(state==TASK_ENTRY_COMMIT))
                    // A task-gate entry loads the incoming task's FLAGS.
                    assert((flags_o & 16'h0300)==0);
            end
            if (retire_o && $past(rst_n && state==IRET_COMMIT)) begin
                assert(cs==$past(code_load_selector) && cs_base==$past(iret_target_base));
                assert(ip==$past(iret_saved_ip) &&
                       gpr[4]==($past(iret_outer_active) ? $past(iret_outer_sp) :
                                                           $past(iret_saved_sp)));
                assert(flags==(($past(msw[0]) ? ($past(iret_saved_flags)&16'h4000) : ($past(flags)&16'h4000)) |
                    ($past(msw[0] && cpl==0) ? ($past(iret_saved_flags)&16'h3000) :
                                                    ($past(flags)&16'h3000)) |
                    ($past(iret_saved_flags)&16'h0dd5) |
                    ((!$past(msw[0]) || $past(cpl)<=$past(flags[13:12])) ?
                        ($past(iret_saved_flags)&16'h0200) : ($past(flags)&16'h0200)) |
                    16'h0002));
                assert(es==($past(iret_outer_active && iret_es_invalid) ? 16'h0000 : $past(es)));
                assert(ds==($past(iret_outer_active && iret_ds_invalid) ? 16'h0000 : $past(ds)));
                assert(es_base==$past(es_base) && ds_base==$past(ds_base));
                assert(cache_valid[0]==($past(iret_outer_active && iret_es_invalid) ? 1'b0 : $past(cache_valid[0])));
                assert(cache_valid[3]==($past(iret_outer_active && iret_ds_invalid) ? 1'b0 : $past(cache_valid[3])));
            end
            if (element_o) begin
                assert($past(rst_n && state==STRING_COMMIT && string_op));
                assert(gpr[1]==($past(gpr[1])-($past(repeat_valid) ? 16'd1 : 16'd0)));
                assert(gpr[6]==($past(gpr[6])+($past(string_source) ? $past(string_delta) : 16'd0)));
                assert(gpr[7]==($past(gpr[7])+($past(string_destination) ? $past(string_delta) : 16'd0)));
                if (!$past(string_compare)) assert(flags==$past(flags));
                assert(segs_o==$past(segs_o));
            end
            if (retire_o && $past(rst_n && state==MULDIV_WAIT && aam_op)) begin
                assert(gpr[2]==$past(gpr[2]));
                assert(flags[7]==gpr[0][7] && flags[6]==(gpr[0][7:0]==0) && flags[2]==~^gpr[0][7:0]);
                assert(((flags^$past(flags)) & 16'hff3b)==0);
            end
            // Intel system-instruction effects, independently pinned in the
            // system-register contract; no environment data assumptions.
            if (retire_o && $past(rst_n && state==EXECUTE && opcode==8'h0f)) begin
                assert(retire_opcode_o==8'h0f);
                if ($past((system_opcode==8'h00 &&
                           (modrm[5:3]==4 || modrm[5:3]==5)) ||
                          system_opcode==8'h02 || system_opcode==8'h03))
                    assert((flags_o & 16'hffbf)==($past(flags_o) & 16'hffbf));
                else assert(flags_o==$past(flags_o));
                assert(segs_o==$past(segs_o));
                if ($past(system_opcode==6)) assert(msw==($past(msw)&16'hfff7));
                if ($past(system_opcode==1 && modrm[5:3]==6))
                    assert(msw==(16'hfff0|($past(rm_value)&16'h000e)|
                                 {15'd0,$past(msw[0] | rm_value[0])}));
                if ($past(system_opcode==1 && modrm[5:3]==2)) begin
                    assert(gdt_limit==$past(memory_result[15:0]));
                    assert(gdt_base==$past(memory_result[39:16]));
                end
                if ($past(system_opcode==1 && modrm[5:3]==3)) begin
                    assert(idt_limit==$past(memory_result[15:0]));
                    assert(idt_base==$past(memory_result[39:16]));
                end
            end
            if (rst_n && $past(rst_n) && (!$stable(gdt_base) || !$stable(gdt_limit)))
                assert(retire_o && ($past(state==EXECUTE && opcode==8'h0f && system_opcode==1 && modrm[5:3]==2) ||
                                    $past(state==LOADALL_COMMIT)));
            if (rst_n && $past(rst_n) && (!$stable(idt_base) || !$stable(idt_limit)))
                assert(retire_o && ($past(state==EXECUTE && opcode==8'h0f && system_opcode==1 && modrm[5:3]==3) ||
                                    $past(state==LOADALL_COMMIT)));
            // LOADALL loads GDTR/IDTR from 84Eh/85Ah of its image (Intel table).
            if (rst_n && $past(rst_n && state==LOADALL_COMMIT)) begin
                assert(gdt_base==$past(loadall_image[624 +: 24]) && gdt_limit==$past(loadall_image[656 +: 16]));
                assert(idt_base==$past(loadall_image[720 +: 24]) && idt_limit==$past(loadall_image[752 +: 16]));
                assert(msw[0]==$past(msw[0] | loadall_image[48]));
            end
            if (retire_o && $past(state == EXECUTE && opcode == 8'h9e)) begin
                assert((flags_o & 16'h00d5) == ($past(gpr[0]) >> 8 & 16'h00d5));
                assert((flags_o & 16'hff2a) == ($past(flags_o) & 16'hff2a));
            end
            if (retire_o && $past(state == EXECUTE && opcode >= 8'h70 && opcode <= 8'h7f))
                assert(ip_o == ($past(ip_o) + ($past(jump_taken) ? {{8{$past(immediate[7])}},$past(immediate[7:0])} : 16'h0000)));
            cov_shallow_reset_fetch: cover(rst_n && bus_req_o && bus_addr_o == 24'hfffff0);
            cov_shallow_real_far_jmp: cover(retire_o && retire_opcode_o == 8'hea && cs_base_o == 24'h0f0000);
            cov_shallow_mov_ax_1234: cover(retire_o && retire_opcode_o == 8'hb8 && regs_o[15:0] == 16'h1234);
            cov_shallow_halted: cover(halted_o);
            if (rst_n && shutdown_pending && !shutdown_recovery_active) begin
                assert(shutdown_o && halted_o && !bus_req_o);
                assert(!fault_o);
            end
            if (rst_n && shutdown_recovery_active) begin
                assert(shutdown_pending && !shutdown_o && !halted_o && !fault_o);
            end
            // The recovering NMI is delivered in the current mode; no LMSW can
            // run before it commits.
            if (rst_n && shutdown_recovery_active && state!=EVENT_START)
                assert(event_packet.protected_mode==msw[0]);
            // NMI recovery lasts only while that NMI is being delivered.
            if (rst_n && shutdown_recovery_active)
                // A task-gate NMI keeps event_delivery_active through the switch;
                // a real-mode NMI runs the IVT/frame path.
                assert(state==EVENT_START || state==STOPPED || event_delivery_active ||
                       (!event_packet.protected_mode && event_bus_path_active));
            // Real-mode delivery with odd SP below 6 cannot push its frame and
            // shuts down (1985 PRM App. A "Shutdown"; B-47 INT).
            if (rst_n && $past(rst_n && state==EVENT_VECTOR &&
                               event_packet.saved_sp[0] && event_packet.saved_sp<6))
                assert(shutdown_pending && !shutdown_recovery_active && state==SHUTDOWN);
            // Real-mode PUSH with SP=1 wraps the stack with odd SP: shutdown.
            if (rst_n && $past(rst_n && state==EXECUTE && !msw[0] &&
                               opcode>=8'h50 && opcode<=8'h57 && gpr[4]==16'd1))
                assert(shutdown_pending && state==SHUTDOWN && gpr[4]==16'd1);
            // During recovery only the NMI itself can switch tasks (through an
            // IDT task gate); no instruction executes until it commits.
            if (rst_n && shutdown_recovery_active && task_switch_active)
                assert(task_switch_from_event && !task_return_active);
            cov_deep_shutdown_nmi_prot: cover(shutdown_recovery_active && event_packet.valid &&
                  event_packet.protected_mode && event_packet.vector==2);
            cov_deep_shutdown_nmi_failed: cover(shutdown_nmi_failed && shutdown_pending && !shutdown_recovery_active);
            cov_shallow_stop_code1: cover(fault_o && fault_code_o == 1);
            cov_shallow_shift_cl: cover(retire_o && retire_opcode_o == 8'hd2);
            cov_shallow_alu_imm8: cover(retire_o && retire_opcode_o == 8'h83);
            cov_shallow_mem_write: cover(bus_req_o && bus_write_o && !bus_io_o);
            cov_shallow_io_write: cover(bus_req_o && bus_write_o && bus_io_o);
            cov_deep_near_call: cover(retire_o && retire_opcode_o == 8'he8);
            cov_deep_div16: cover(retire_o && retire_opcode_o == 8'hf7 && modrm[5:3]==6);
            cov_deep_div_zero_vec0: cover(event_o && event_vector_o==0);
            cov_deep_pusha: cover(retire_o && retire_opcode_o == 8'h60);
            cov_deep_enter: cover(retire_o && retire_opcode_o == 8'hc8);
            cov_deep_real_far_call: cover(retire_o && retire_opcode_o == 8'h9a);
            cov_deep_bound_retire: cover(retire_o && retire_opcode_o == 8'h62);
            cov_deep_bound_vec5: cover(event_o && event_vector_o==5);
            cov_deep_ud_64h_vec6: cover(event_o && event_vector_o==6 && !retire_o && opcode==8'h64);
            // Real mode: exception 8, or exception 13 (a fault), outside the
            // IDT limit shuts down (1985 PRM App. A "Shutdown").
            if (rst_n && $past(rst_n && state==EVENT_START && !event_packet.protected_mode &&
                !(shutdown_pending && (!shutdown_recovery_active || event_packet.vector!=8'd2)) &&
                (event_vector_o==8 || (event_vector_o==13 && event_packet.restartable)) &&
                ({7'h0,event_vector_o,2'b00}+17'd3)>{1'b0,idt_limit}))
                assert(state==SHUTDOWN && shutdown_pending && !shutdown_recovery_active &&
                       !retire_o && $stable(regs_o) && $stable(flags_o));
            if (rst_n && $past(rst_n && state==EVENT_START && !event_packet.protected_mode &&
                !(shutdown_pending && (!shutdown_recovery_active || event_packet.vector!=8'd2)) &&
                event_vector_o!=8 && !(event_vector_o==13 && event_packet.restartable) &&
                ({7'h0,event_vector_o,2'b00}+17'd3)>{1'b0,idt_limit})) begin
                assert(state==EVENT_START && event_vector_o==8 && !event_packet.instruction_retired);
                assert(!retire_o && !event_bus_req);
                assert(event_packet.saved_ip==($past(event_packet.instruction_retired) ?
                       $past(instruction_ip) : $past(event_packet.saved_ip)));
                assert($stable(regs_o) && $stable(flags_o));
            end
            if (state==EVENT_START && event_packet.protected_mode) assert(!event_bus_req);
            // A protected contributory exception whose IDT gate exceeds the
            // limit first escalates to #DF; the dedicated invariant above
            // checks that transition. The stop assertion below covers the
            // #DF-gate failure and other non-escalating delivery failures.
            // Shutdown handling precedes EVENT_START: a pending shutdown, or a
            // failed NMI recovery that faulted into another vector, returns
            // the core to SHUTDOWN instead of fetching the gate.
            if (rst_n && $past(rst_n && state==EVENT_START &&
                               event_packet.protected_mode &&
                               !(shutdown_pending && (!shutdown_recovery_active ||
                                                      event_packet.vector!=8'd2)) &&
                               !nested_df_idt_limit_escalation)) begin
                if ($past(({6'h0,event_vector_o,3'b000}+17'd7)<={1'b0,idt_limit})) begin
                    assert(state==BUS && event_delivery_active && memory_return==EVENT_GATE_TAIL);
                    assert(memory_address==$past(idt_base)+{13'h0,$past(event_vector_o),3'b000});
                    assert(!memory_write && !memory_io && !memory_segmented);
                    assert(memory_kind==0 && memory_size==6 && memory_remaining==6 && memory_index==0);
                end else begin
                    // App. B page B-49: an IDT entry beyond the limit is
                    // #GP(vector*8+2+EXT).
                    assert(`I286P_DELIVERY_OUTCOME(8'd13) && !event_o);
                    if ($past(!event_packet.restartable))
                        assert(event_packet.error_code==
                               ({5'd0,$past(event_vector_o),3'b010} |
                                {15'd0,$past(event_packet.external)}));
                end
            end
            if (rst_n && state==BUS && event_packet.protected_mode && event_delivery_active) begin
                if (memory_return==EVENT_GATE_TAIL) begin
                    assert(!memory_write && !memory_io && !memory_segmented);
                    assert(memory_kind==0 && memory_size==6);
                end
                if (memory_return==EVENT_GATE_VALIDATE) begin
                    assert(!memory_write && !memory_io && !memory_segmented);
                    assert(memory_kind==0 && memory_size==2);
                end
            end
            if (rst_n && state==BUS && core_bus_req &&
                event_packet.protected_mode && event_delivery_active) begin
                if (memory_return==EVENT_GATE_TAIL)
                    assert(memory_address==idt_base+{13'h0,event_vector_o,3'b000}+{21'h0,memory_index});
                if (memory_return==EVENT_GATE_VALIDATE)
                    assert(memory_address==idt_base+{13'h0,event_vector_o,3'b000}+24'd6+{21'h0,memory_index});
            end
            if (rst_n && $past(rst_n && state==EVENT_GATE_TAIL &&
                event_delivery_active && event_packet.protected_mode)) begin
                assert(state==BUS && event_delivery_active && memory_return==EVENT_GATE_VALIDATE);
                assert(memory_address==$past(idt_base)+{13'h0,$past(event_vector_o),3'b000}+24'd6);
                assert(!memory_write && !memory_io && !memory_segmented);
                assert(memory_kind==0 && memory_size==2 && memory_remaining==2 && memory_index==0);
            end
            if (rst_n && $past(rst_n && state==EVENT_GATE_VALIDATE &&
                event_delivery_active && event_packet.protected_mode)) begin
                assert(state==EVENT_GATE_CHECK);
                assert(event_gate[63:48]==$past(memory_result[15:0]));
                assert(event_gate[47:0]==$past(event_gate[47:0]));
            end
            if (rst_n && $past(rst_n && state==EVENT_GATE_CHECK &&
                event_delivery_active && event_packet.protected_mode)) begin
                if ($past(!event_gate[44] &&
                          (event_gate[43:40]==4'h6 || event_gate[43:40]==4'h7) &&
                          event_gate[47] &&
                          (!event_packet.software_interrupt ||
                           cpl<=event_gate[46:45]))) begin
                    assert(state==EVENT_CODE_START);
                    assert(event_pointer=={event_gate[31:16],event_gate[15:0]});
                end else if ($past(!event_gate[44] &&
                                   (event_gate[43:40]==4'h6 || event_gate[43:40]==4'h7) &&
                                   event_gate[47] && event_packet.software_interrupt &&
                                   cpl>event_gate[46:45])) begin
                    assert(state==EVENT_START && event_packet.vector==13 &&
                           event_packet.error_present &&
                           event_packet.error_code=={5'd0,$past(event_packet.vector),3'b010} &&
                           event_packet.saved_ip==$past(instruction_ip));
                end else if (!$past(!event_gate[44] &&
                                    event_gate[43:40]==4'h5 && event_gate[47] &&
                                    (!event_packet.software_interrupt ||
                                     cpl<=event_gate[46:45]))) begin
                    // Not a usable task gate either: App. B page B-49 gives
                    // #GP for type or INT-DPL faults, #NP for a not-present
                    // gate, each with error vector*8+2(+EXT).
                    assert(`I286P_DELIVERY_OUTCOME(
                        $past(!event_gate[44] &&
                              event_gate[43:40]>=4'h5 && event_gate[43:40]<=4'h7 &&
                              (!event_packet.software_interrupt ||
                               cpl<=event_gate[46:45])) ? 8'd11 : 8'd13));
                end
            end
            if (state==EVENT_CODE_START && owner_event_grant) assert(code_load_start);
            if (state==EVENT_FRAME_ERROR) assert(event_packet.error_present);
            if (state==IRET_CODE_START && owner_cpu_grant) assert(code_load_start);
            if (event_packet.valid) assert(event_packet.vector==event_vector_o);
            // INT n/INT3/INTO are traps after their instruction: retired, not
            // restartable, internal, and vectored by their own opcode.
            if (rst_n && event_packet.valid && event_packet.software_interrupt && event_delivery_active)
                assert(event_packet.instruction_retired && !event_packet.restartable &&
                       !event_packet.external &&
                       event_packet.vector==(opcode==8'hcc ? 8'd3 : opcode==8'hce ? 8'd4 : immediate[7:0]));
            cov_deep_vec13_fault: cover(event_o && event_vector_o==13 && !retire_o);
            cov_deep_prot_event_gate_tail: cover(bus_owner==2 && bus_req_o && event_packet.protected_mode &&
                  memory_return==EVENT_GATE_TAIL && bus_addr_o==idt_base+{13'h0,event_vector_o,3'b000});
            cov_deep_prot_event_frame_error: cover(state==EVENT_FRAME_ERROR && event_delivery_active && memory_write);
            cov_deep_prot_iret_commit: cover(state==IRET_COMMIT && protected_iret_active && code_load_target==2);
            cov_deep_prot_far_jmp: cover(retire_o && retire_opcode_o==8'hea && msw[0] && cs_base_o==24'h010000);
            cov_deep_prot_mov_ds: cover(retire_o && retire_opcode_o==8'h8e && msw[0] && segment_load_target==3 && ds_base!=0);
            cov_deep_prot_mov_es: cover(retire_o && retire_opcode_o==8'h8e && msw[0] && segment_load_target==0 && es_base!=0);
            cov_deep_prot_mov_ss: cover(retire_o && retire_opcode_o==8'h8e && msw[0] && segment_load_target==2 && ss_base!=0);
            cov_deep_prot_pop_ds: cover(retire_o && retire_opcode_o==8'h1f && msw[0] && ds_base!=0);
            cov_deep_prot_lds: cover(retire_o && retire_opcode_o==8'hc5 && msw[0] && ds_base!=0);
            cov_shallow_event_bus: cover(bus_owner==2 && event_bus_req && bus_ready_i);
            cov_deep_real_idt_limit_df: cover(event_o && event_vector_o==8 && !retire_o && witnessed_vector_limit);
            cov_deep_prot_nested_df: cover(rst_n && state==EVENT_START && event_packet.valid &&
                  event_packet.vector==8 && event_packet.error_present &&
                  event_packet.error_code==0 &&
                  $past(rst_n && nested_df_idt_limit_escalation));
            cov_shallow_xlat: cover(retire_o && retire_opcode_o == 8'hd7);
            cov_deep_rep_element: cover(element_o && !retire_o && repeat_valid);
            cov_shallow_rep_movsb_retire: cover(retire_o && retire_opcode_o==8'ha4 && repeat_valid);
            cov_deep_repe_cmpsb_early: cover(retire_o && retire_opcode_o==8'ha6 && repeat_valid && gpr[1]!=0);
            cov_deep_insb_element: cover(element_o && opcode==8'h6c);
            cov_deep_aaa_0100: cover(retire_o && retire_opcode_o==8'h37 && gpr[0]==16'h0100);
            cov_deep_aam: cover(retire_o && retire_opcode_o==8'hd4);
            cov_deep_sgdt: cover(retire_o && opcode==8'h0f && system_opcode==1 && modrm[5:3]==0);
            cov_deep_lgdt_nonzero: cover(retire_o && opcode==8'h0f && system_opcode==1 && modrm[5:3]==2 && gdt_base!=0);
            cov_deep_msw_ts_0f: cover(msw[3] && retire_o && opcode==8'h0f);
            cov_shallow_real_mov_ss: cover(retire_o && opcode==8'h8e && modrm[4:3]==2 && ss_base!=0);
            cov_deep_real_lds: cover(retire_o && opcode==8'hc5 && ds_base!=0);
        end
    end
`undef I286P_DELIVERY_OUTCOME
`endif
