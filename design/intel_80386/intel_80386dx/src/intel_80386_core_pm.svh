// Protected-mode sequencer states of intel_80386_core, included inside the
// main state case. References are to the Intel 80386 Programmer's
// Reference Manual 230985-001 ("PRM").

        // ---------------------------------------------- interrupt delivery
        // istep 0-33: protected mode and virtual-8086 mode through the IDT
        // (PRM 9.6): gate checks, code-segment checks, an inner-level stack
        // from the TSS, the frame (with GS FS DS ES first when leaving V86
        // mode), then CS:EIP, CPL and flags. istep 40-44: real-address mode
        // through the interrupt vector table (PRM 14.3).
        S_INT: begin
          case (istep)
            6'd0: begin
              // Delivery discards pending debug traps (they resume on return).
              db_b <= 4'b0; db_hit <= 1'b0; db_bs <= 1'b0;
              from_vm <= vm;
              n_inner <= 1'b0;
              if (!pe) istep <= 6'd40;
              else if ({21'b0, int_vec, 3'b111} > {16'b0, idt_limit}) `C_FAULTE(13, {5'b0, int_vec, 3'b010})
              else `C_SMEM(idt_base + {21'b0, int_vec, 3'b000}, 3'd4, 1'b0, 32'b0, 1)
            end
            6'd1: begin
              g_lo <= mdata;
              `C_SMEM(idt_base + {21'b0, int_vec, 3'b100}, 3'd4, 1'b0, 32'b0, 2)
            end
            6'd2: begin
              g_hi <= mdata;
              xv = {g_lo[31:16], 16'b0};
              if (!(mdata[11:8] == 4'h6 || mdata[11:8] == 4'h7 || mdata[11:8] == 4'hE ||
                    mdata[11:8] == 4'hF || mdata[11:8] == 4'h5) || mdata[12])
                `C_FAULTE(13, {5'b0, int_vec, 3'b010})
              else if (int_kind == K_SOFT && mdata[14:13] < cpl) `C_FAULTE(13, {5'b0, int_vec, 3'b010})
              else if (!mdata[15]) `C_FAULTE(11, {5'b0, int_vec, 3'b010})
              else if (mdata[11:8] == 4'h5) begin
                // Task gate: switch to the TSS it names (PRM 9.6.2).
                if (g_lo[18] || sel_oob(g_lo[31:16])) `C_FAULTE(13, {g_lo[31:18], 2'b00})
                else begin
                  t_sel <= g_lo[31:16]; t_kind <= 2'd3; t_eip <= int_eip;
                  state <= S_TASK; tstep <= 6'd1;
                end
              end
              else if (g_lo[31:18] == 14'b0) `C_FAULT(13)
              else if (sel_oob(g_lo[31:16])) `C_FAULTE(13, {g_lo[31:18], 2'b00})
              else `C_DESC(g_lo[31:16], 3)
            end
            6'd3: begin
              n_cs <= g_lo[31:16];
              n_eip <= g_hi[11] ? {g_hi[31:16], g_lo[15:0]} : {16'b0, g_lo[15:0]};
              sbase[7] <= desc_base(dlo, dhi);
              slimit[7] <= desc_limit(dlo, dhi);
              sattr[7] <= desc_attr(dhi) | 17'h1;
              cs_daddr <= d_addr;
              cs_touch <= !dhi[8];
              if (!dhi[12] || !dhi[11] || dhi[14:13] > cpl) `C_FAULTE(13, {g_lo[31:18], 2'b00})
              else if (!dhi[15]) `C_FAULTE(11, {g_lo[31:18], 2'b00})
              else if (!dhi[10] && dhi[14:13] < cpl) begin
                if (vm && dhi[14:13] != 2'd0) `C_FAULTE(13, {g_lo[31:18], 2'b00})
                else begin n_dpl <= dhi[14:13]; istep <= 6'd4; end
              end else if (vm) `C_FAULTE(13, {g_lo[31:18], 2'b00})
              else begin
                n_dpl <= cpl;
                tsp <= gpr[4];
                f_count <= 5'd6;
                istep <= 6'd20;
              end
            end
            // Inner level: SS:ESP for the new privilege level from the TSS.
            6'd4: begin
              if (tss_bad(n_dpl)) `C_FAULTE(10, {tr_sel[15:2], 2'b00})
              else `C_SMEM(tr_base + tss_esp_off(n_dpl), tr_attr[3] ? 3'd4 : 3'd2, 1'b0, 32'b0, 5)
            end
            6'd5: begin
              n_esp <= tr_attr[3] ? mdata : {16'b0, mdata[15:0]};
              `C_SMEM(tr_base + tss_esp_off(n_dpl) + (tr_attr[3] ? 32'd4 : 32'd2), 3'd2, 1'b0, 32'b0, 6)
            end
            6'd6: begin
              n_ss <= mdata[15:0];
              if (mdata[15:2] == 14'b0) `C_FAULT(10)
              else if (mdata[1:0] != n_dpl) `C_FAULTE(10, {mdata[15:2], 2'b00})
              else if (sel_oob(mdata[15:0])) `C_FAULTE(10, {mdata[15:2], 2'b00})
              else `C_DESC(mdata[15:0], 7)
            end
            6'd7: begin
              if (!dhi[12] || dhi[11] || !dhi[9] || dhi[14:13] != n_dpl) `C_FAULTE(10, {n_ss[15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(12, {n_ss[15:2], 2'b00})
              else begin
                sel[6] <= n_ss;
                sbase[6] <= desc_base(dlo, dhi);
                slimit[6] <= desc_limit(dlo, dhi);
                sattr[6] <= desc_attr(dhi) | 17'h1;
                ss_daddr <= d_addr;
                ss_touch <= !dhi[8];
                tsp <= n_esp;
                n_inner <= 1'b1;
                f_count <= from_vm ? 5'd0 : 5'd4;
                istep <= 6'd20;
              end
            end
            // Frame pushes: GS FS DS ES (from V86), SS ESP (inner), EFLAGS
            // CS EIP, error code. Width follows the gate type.
            6'd20: begin
              if (f_count == (int_has_err ? 5'd10 : 5'd9)) istep <= 6'd30;
              else begin
                xs = n_inner ? 3'd6 : 3'd2;
                xb = g_hi[11] ? 32'd4 : 32'd2;
                xa = sattr[xs][14] ? (tsp - xb) : {tsp[31:16], tsp[15:0] - xb[15:0]};
                case (f_count)
                  5'd0: xv = {16'b0, sel[5]};
                  5'd1: xv = {16'b0, sel[4]};
                  5'd2: xv = {16'b0, sel[3]};
                  5'd3: xv = {16'b0, sel[0]};
                  5'd4: xv = {16'b0, sel[2]};
                  5'd5: xv = gpr[4];
                  5'd6: xv = eflags;
                  5'd7: xv = {16'b0, sel[1]};
                  5'd8: xv = int_eip;
                  default: xv = {16'b0, int_err};
                endcase
                if (!g_hi[11]) xv = {16'b0, xv[15:0]};
                tsp <= xa;
                f_count <= f_count + 5'd1;
                `C_DMEM(xs, sattr[xs][14] ? xa : {16'b0, xa[15:0]}, g_hi[11] ? 3'd4 : 3'd2,
                        1'b1, xv, 20)
              end
            end
            6'd30: begin
              if (n_eip > slimit[7]) `C_FAULT(13)
              else begin
                if (n_inner) begin
                  sel[2] <= sel[6]; sbase[2] <= sbase[6]; slimit[2] <= slimit[6]; sattr[2] <= sattr[6];
                end
                gpr[4] <= tsp;
                sel[1] <= {n_cs[15:2], n_dpl};
                sbase[1] <= sbase[7]; slimit[1] <= slimit[7]; sattr[1] <= sattr[7];
                cpl <= n_dpl;
                if (from_vm) begin
                  // Leaving V86 mode: ES DS FS GS become null selectors; the
                  // rest of the cache is not reloaded (as the trace oracle).
                  for (lk = 0; lk < 6; lk = lk + 1)
                    if (lk != 1 && lk != 2) begin sel[lk] <= 16'b0; sattr[lk][16] <= 1'b0; end
                end
                eflags[intel_80386_pkg::FLAG_TF] <= 1'b0;
                eflags[14] <= 1'b0;   // NT
                eflags[16] <= 1'b0;   // RF
                eflags[17] <= 1'b0;   // VM
                if (!g_hi[8]) eflags[intel_80386_pkg::FLAG_IF] <= 1'b0;
                istep <= 6'd31;
              end
            end
            // Accessed bits of the new CS and SS descriptors.
            6'd31: begin
              if (cs_touch) begin
                cs_touch <= 1'b0;
                `C_SMEM(cs_daddr + 32'd5, 3'd1, 1'b1, {24'b0, sattr[7][7:0]}, 31)
              end else if (n_inner && ss_touch) begin
                ss_touch <= 1'b0;
                `C_SMEM(ss_daddr + 32'd5, 3'd1, 1'b1, {24'b0, sattr[6][7:0]}, 31)
              end else `C_DONE(n_eip)
            end

            // Real-address mode. The vector is read before the frame is
            // pushed (pinned captures 62 #1752, F6.6 #1403, F7.6 #701: a
            // frame overlapping the IVT entry does not change the handler).
            6'd40: begin
              tsp <= gpr[4];
              t2 <= eflags;
              if ({12'b0, int_vec, 2'b11} > {6'b0, idt_limit}) `C_FAULT(13)
              else `C_MEM(idt_base + {22'b0, int_vec, 2'b00}, 3'd4, 1'b0, 32'b0, 1'b0, 41)
            end
            6'd41: begin
              t1 <= mdata;
              `C_DMEM(3'd2, stack_off(stack_merge(tsp - 32'd2)), 3'd2, 1'b1, {16'b0, t2[15:0]}, 42)
              tsp <= stack_merge(tsp - 32'd2);
            end
            6'd42: begin
              `C_DMEM(3'd2, stack_off(stack_merge(tsp - 32'd2)), 3'd2, 1'b1, {16'b0, sel[1]}, 43)
              tsp <= stack_merge(tsp - 32'd2);
            end
            6'd43: begin
              `C_DMEM(3'd2, stack_off(stack_merge(tsp - 32'd2)), 3'd2, 1'b1, {16'b0, int_eip[15:0]}, 44)
              tsp <= stack_merge(tsp - 32'd2);
            end
            6'd44: begin
              gpr[4] <= tsp;
              `C_LOADSEG(1, t1[31:16])
              eflags[intel_80386_pkg::FLAG_IF] <= 1'b0;
              eflags[intel_80386_pkg::FLAG_TF] <= 1'b0;
              eflags[16] <= 1'b0;
              `C_DONE({16'b0, t1[15:0]})
            end
            // Vector from the interrupt-acknowledge cycle.
            6'd50: begin int_vec <= mdata[7:0]; istep <= 6'd0; end
            default: state <= S_SHUTDOWN;
          endcase
        end

        // ------------------------------------------------ descriptor read
        // Reads the 8-byte descriptor of d_sel from the GDT or LDT. The
        // caller has checked the selector against the table limit.
        S_DESC: begin
          case (dstep)
            6'd0: begin
              d_addr <= sel_addr(d_sel);
              `C_SMEM(sel_addr(d_sel), 3'd4, 1'b0, 32'b0, 1)
            end
            6'd1: begin
              dlo <= mdata;
              `C_SMEM(d_addr + 32'd4, 3'd4, 1'b0, 32'b0, 2)
            end
            default: begin
              dhi <= mdata;
              state <= d_ret_state;
              case (d_ret_state)
                S_INT: istep <= d_ret_step;
                S_SEG: sgstep <= d_ret_step;
                S_FAR: fstep <= d_ret_step;
                S_TASK: tstep <= d_ret_step;
                default: step <= d_ret_step[4:0];
              endcase
            end
          endcase
        end

        // ---------------------------------------- data/stack segment load
        // MOV Sreg, POP Sreg and LDS-family loads in protected mode
        // (PRM 6.3.1, 6.3.4, MOV pseudo-code in chapter 17).
        S_SEG: begin
          case (sgstep)
            6'd0: begin
              if (sg_sel[15:2] == 14'b0) begin
                if (sg_reg == 3'd2) `C_FAULT(sg_ts ? 10 : 13)
                else begin
                  // ASSUMPTION: A15. A null load clears the cache to base 0,
                  // limit 0 and an invalid data attribute (as the Bochs
                  // oracle represents it; not architecturally visible).
                  sel[sg_reg] <= sg_sel;
                  // In a task switch only the valid bit is cleared.
                  if (sg_task) sattr[sg_reg][16] <= 1'b0;
                  else begin
                    sbase[sg_reg] <= 32'b0; slimit[sg_reg] <= 32'b0; sattr[sg_reg] <= 17'h00010;
                  end
                  if (sg_task) begin state <= S_TASK; tstep <= 6'd36; end
                  else begin state <= S_EXEC; step <= sg_ret_step; end
                end
              end else if (sel_oob(sg_sel)) `C_FAULTE(sg_ts ? 10 : 13, {sg_sel[15:2], 2'b00})
              else `C_DESC(sg_sel, 1)
            end
            6'd1: begin
              if (sg_reg == 3'd2) begin
                if (sg_sel[1:0] != cpl || !dhi[12] || dhi[11] || !dhi[9] || dhi[14:13] != cpl)
                  `C_FAULTE(sg_ts ? 10 : 13, {sg_sel[15:2], 2'b00})
                else if (!dhi[15]) `C_FAULTE(12, {sg_sel[15:2], 2'b00})
                else sgstep <= 6'd2;
              end else begin
                if (!dhi[12] || (dhi[11] && !dhi[9])) `C_FAULTE(sg_ts ? 10 : 13, {sg_sel[15:2], 2'b00})
                else if ((!dhi[11] || !dhi[10]) && (sg_sel[1:0] > dhi[14:13] || cpl > dhi[14:13]))
                  `C_FAULTE(sg_ts ? 10 : 13, {sg_sel[15:2], 2'b00})
                else if (!dhi[15]) `C_FAULTE(11, {sg_sel[15:2], 2'b00})
                else sgstep <= 6'd2;
              end
            end
            6'd2: begin
              if (!dhi[8]) begin
                dhi[8] <= 1'b1;
                `C_SMEM(d_addr + 32'd5, 3'd1, 1'b1, {24'b0, dhi[15:9], 1'b1}, 3)
              end else sgstep <= 6'd3;
            end
            default: begin
              sel[sg_reg] <= sg_sel;
              sbase[sg_reg] <= desc_base(dlo, dhi);
              slimit[sg_reg] <= desc_limit(dlo, dhi);
              sattr[sg_reg] <= desc_attr(dhi) | 17'h1;
              if (sg_task) begin state <= S_TASK; tstep <= 6'd36; end
              else begin state <= S_EXEC; step <= sg_ret_step; end
            end
          endcase
        end

        // ------------------------------------------- I/O permission check
        // PRM 8.3: the I/O permission bitmap of the current 386 TSS.
        S_IOCHK: begin
          case (step)
            5'd0: begin
              if (!tr_attr[16] || !tr_attr[3] || tr_limit < 32'd103) `C_FAULT(13)
              else `C_SMEM(tr_base + 32'd102, 3'd2, 1'b0, 32'b0, 1)
            end
            5'd1: begin
              xv = {16'b0, mdata[15:0]} + {19'b0, io_port[15:3]};
              t2 <= xv;
              if (xv >= tr_limit) `C_FAULT(13)
              else `C_SMEM(tr_base + xv, 3'd2, 1'b0, 32'b0, 2)
            end
            default: begin
              xv = {16'b0, mdata[15:0]} >> io_port[2:0];
              if ((xv[3:0] & ((4'd1 << io_len) - 4'd1)) != 4'b0) `C_FAULT(13)
              else begin state <= S_EXEC; step <= io_ret_step; end
            end
          endcase
        end

        // --------------------------------------- far control transfers
        // fstep 0-9: far JMP/CALL to a code segment or through a call gate
        // (PRM 6.3.4, 6.3.4.1); 10-19: RETF; 20-29: IRET; 40-59 shared
        // inner-level stack and frame sequences; 60-63 outer-level return.
        S_FAR: begin
          case (fstep)
            6'd0: begin
              if (n_cs[15:2] == 14'b0) `C_FAULT(13)
              else if (sel_oob(n_cs)) `C_FAULTE(13, {n_cs[15:2], 2'b00})
              else `C_DESC(n_cs, 1)
            end
            6'd1: begin
              cs_daddr <= d_addr;
              cs_touch <= !dhi[8];
              if (dhi[12]) begin
                // Code segment.
                if (!dhi[11]) `C_FAULTE(13, {n_cs[15:2], 2'b00})
                else if (dhi[10] ? (dhi[14:13] > cpl) : (n_cs[1:0] > cpl || dhi[14:13] != cpl))
                  `C_FAULTE(13, {n_cs[15:2], 2'b00})
                else if (!dhi[15]) `C_FAULTE(11, {n_cs[15:2], 2'b00})
                else if (n_eip > desc_limit(dlo, dhi)) `C_FAULT(13)
                else begin
                  sbase[7] <= desc_base(dlo, dhi);
                  slimit[7] <= desc_limit(dlo, dhi);
                  sattr[7] <= desc_attr(dhi) | 17'h1;
                  n_dpl <= cpl;
                  g_hi <= {20'b0, f_o32, 11'b0};     // frame width for CALL
                  f_count <= 5'd7;
                  fstep <= f_call ? 6'd50 : 6'd55;
                end
              end else if (dhi[11:8] == 4'h4 || dhi[11:8] == 4'hC) begin
                // Call gate.
                if (dhi[14:13] < cpl || dhi[14:13] < n_cs[1:0]) `C_FAULTE(13, {n_cs[15:2], 2'b00})
                else if (!dhi[15]) `C_FAULTE(11, {n_cs[15:2], 2'b00})
                else if (dlo[31:18] == 14'b0) `C_FAULT(13)
                else if (sel_oob(dlo[31:16])) `C_FAULTE(13, {dlo[31:18], 2'b00})
                else begin
                  g_lo <= dlo; g_hi <= dhi;
                  n_cs <= dlo[31:16];
                  n_eip <= dhi[11] ? {dhi[31:16], dlo[15:0]} : {16'b0, dlo[15:0]};
                  `C_DESC(dlo[31:16], 2)
                end
              end
              else if (dhi[10:8] == 3'b001 || dhi[11:8] == 4'h5) begin
                // TSS or task gate: task switch (PRM 7.5).
                if (dhi[14:13] < cpl || dhi[14:13] < n_cs[1:0]) `C_FAULTE(13, {n_cs[15:2], 2'b00})
                else if (dhi[11:8] != 4'h5 && n_cs[2]) `C_FAULTE(13, {n_cs[15:2], 2'b00})
                else if (dhi[11:8] == 4'h5 && !dhi[15]) `C_FAULTE(11, {n_cs[15:2], 2'b00})
                else if (dhi[11:8] == 4'h5 && (dlo[18] || sel_oob(dlo[31:16])))
                  `C_FAULTE(13, {dlo[31:18], 2'b00})
                else begin
                  t_kind <= f_call ? 2'd1 : 2'd0;
                  t_eip <= next_eip;
                  state <= S_TASK;
                  if (dhi[11:8] == 4'h5) begin t_sel <= dlo[31:16]; tstep <= 6'd1; end
                  else begin t_sel <= n_cs; tstep <= 6'd2; end
                end
              end
              else `C_FAULTE(13, {n_cs[15:2], 2'b00})
            end
            6'd2: begin
              // Target of a call gate.
              cs_daddr <= d_addr;
              cs_touch <= !dhi[8];
              sbase[7] <= desc_base(dlo, dhi);
              slimit[7] <= desc_limit(dlo, dhi);
              sattr[7] <= desc_attr(dhi) | 17'h1;
              if (!dhi[12] || !dhi[11] || dhi[14:13] > cpl) `C_FAULTE(13, {n_cs[15:2], 2'b00})
              else if (!f_call && !dhi[10] && dhi[14:13] != cpl) `C_FAULTE(13, {n_cs[15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(11, {n_cs[15:2], 2'b00})
              else if (n_eip > desc_limit(dlo, dhi)) `C_FAULT(13)
              else if (f_call && !dhi[10] && dhi[14:13] < cpl) begin
                n_dpl <= dhi[14:13];
                fstep <= 6'd40;
              end else begin
                n_dpl <= cpl;
                f_count <= 5'd7;
                fstep <= f_call ? 6'd50 : 6'd55;
              end
            end

            // Inner-level call through a gate: new stack from the TSS.
            6'd40: begin
              if (tss_bad(n_dpl)) `C_FAULTE(10, {tr_sel[15:2], 2'b00})
              else `C_SMEM(tr_base + tss_esp_off(n_dpl), tr_attr[3] ? 3'd4 : 3'd2, 1'b0, 32'b0, 41)
            end
            6'd41: begin
              n_esp <= tr_attr[3] ? mdata : {16'b0, mdata[15:0]};
              `C_SMEM(tr_base + tss_esp_off(n_dpl) + (tr_attr[3] ? 32'd4 : 32'd2), 3'd2, 1'b0, 32'b0, 42)
            end
            6'd42: begin
              n_ss <= mdata[15:0];
              if (mdata[15:2] == 14'b0) `C_FAULT(10)
              else if (mdata[1:0] != n_dpl) `C_FAULTE(10, {mdata[15:2], 2'b00})
              else if (sel_oob(mdata[15:0])) `C_FAULTE(10, {mdata[15:2], 2'b00})
              else `C_DESC(mdata[15:0], 43)
            end
            6'd43: begin
              if (!dhi[12] || dhi[11] || !dhi[9] || dhi[14:13] != n_dpl) `C_FAULTE(10, {n_ss[15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(12, {n_ss[15:2], 2'b00})
              else begin
                sel[6] <= n_ss;
                sbase[6] <= desc_base(dlo, dhi);
                slimit[6] <= desc_limit(dlo, dhi);
                sattr[6] <= desc_attr(dhi) | 17'h1;
                ss_daddr <= d_addr;
                ss_touch <= !dhi[8];
                f_esp0 <= gpr[4];
                tsp <= n_esp;
                n_inner <= 1'b1;
                f_count <= 5'd0;
                fstep <= 6'd44;
              end
            end
            // Push old SS and ESP onto the new stack.
            6'd44: begin
              xb = g_hi[11] ? 32'd4 : 32'd2;
              xa = sattr[6][14] ? (tsp - xb) : {tsp[31:16], tsp[15:0] - xb[15:0]};
              xv = (f_count == 5'd0) ? {16'b0, sel[2]} : gpr[4];
              if (!g_hi[11]) xv = {16'b0, xv[15:0]};
              tsp <= xa;
              f_count <= f_count + 5'd1;
              `C_DMEM(3'd6, sattr[6][14] ? xa : {16'b0, xa[15:0]}, g_hi[11] ? 3'd4 : 3'd2, 1'b1, xv,
                      (f_count == 5'd1) ? 6'd45 : 6'd44)
            end
            // Copy the gate's parameter count from the old stack, highest
            // address first, so they keep their order.
            6'd45: begin
              if (f_count - 5'd2 == g_hi[4:0]) begin f_count <= 5'd7; fstep <= 6'd50; end
              else begin
                xb = g_hi[11] ? 32'd4 : 32'd2;
                xa = f_esp0 + xb * {27'b0, 5'(g_hi[4:0] - (f_count - 5'd2) - 5'd1)};
                `C_DMEM(3'd2, sattr[2][14] ? xa : {16'b0, xa[15:0]}, g_hi[11] ? 3'd4 : 3'd2,
                        1'b0, 32'b0, 46)
              end
            end
            6'd46: begin
              xb = g_hi[11] ? 32'd4 : 32'd2;
              xa = sattr[6][14] ? (tsp - xb) : {tsp[31:16], tsp[15:0] - xb[15:0]};
              tsp <= xa;
              f_count <= f_count + 5'd1;
              `C_DMEM(3'd6, sattr[6][14] ? xa : {16'b0, xa[15:0]}, g_hi[11] ? 3'd4 : 3'd2, 1'b1, mdata, 45)
            end
            // Push the return CS and EIP (f_count 7, 8) and commit.
            6'd50: begin
              if (f_count == 5'd7 && !n_inner) tsp <= gpr[4];
              fstep <= 6'd51;
            end
            6'd51: begin
              if (f_count == 5'd9) fstep <= 6'd55;
              else begin
                xs = n_inner ? 3'd6 : 3'd2;
                xb = g_hi[11] ? 32'd4 : 32'd2;
                xa = sattr[xs][14] ? (tsp - xb) : {tsp[31:16], tsp[15:0] - xb[15:0]};
                xv = (f_count == 5'd7) ? {16'b0, sel[1]} : next_eip;
                if (!g_hi[11]) xv = {16'b0, xv[15:0]};
                tsp <= xa;
                f_count <= f_count + 5'd1;
                `C_DMEM(xs, sattr[xs][14] ? xa : {16'b0, xa[15:0]}, g_hi[11] ? 3'd4 : 3'd2, 1'b1, xv, 51)
              end
            end
            6'd55: begin
              if (n_inner) begin
                sel[2] <= sel[6]; sbase[2] <= sbase[6]; slimit[2] <= slimit[6]; sattr[2] <= sattr[6];
              end
              if (f_call) gpr[4] <= tsp;
              sel[1] <= {n_cs[15:2], n_dpl};
              sbase[1] <= sbase[7]; slimit[1] <= slimit[7]; sattr[1] <= sattr[7];
              cpl <= n_dpl;
              fstep <= 6'd56;
            end
            6'd56: begin
              if (cs_touch) begin
                cs_touch <= 1'b0;
                `C_SMEM(cs_daddr + 32'd5, 3'd1, 1'b1, {24'b0, sattr[1][7:0]}, 56)
              end else if (n_inner && ss_touch) begin
                ss_touch <= 1'b0;
                `C_SMEM(ss_daddr + 32'd5, 3'd1, 1'b1, {24'b0, sattr[2][7:0]}, 56)
              end else `C_DONE(n_eip)
            end

            // RETF and IRET to protected mode: return CS checks (PRM 6.3.4.2).
            6'd10: begin
              if (n_cs[15:2] == 14'b0) `C_FAULT(13)
              else if (sel_oob(n_cs)) `C_FAULTE(13, {n_cs[15:2], 2'b00})
              else `C_DESC(n_cs, 11)
            end
            6'd11: begin
              cs_daddr <= d_addr;
              cs_touch <= !dhi[8];
              sbase[7] <= desc_base(dlo, dhi);
              slimit[7] <= desc_limit(dlo, dhi);
              sattr[7] <= desc_attr(dhi) | 17'h1;
              n_dpl <= n_cs[1:0];
              if (n_cs[1:0] < cpl || !dhi[12] || !dhi[11]) `C_FAULTE(13, {n_cs[15:2], 2'b00})
              else if (dhi[10] ? (dhi[14:13] > n_cs[1:0]) : (dhi[14:13] != n_cs[1:0]))
                `C_FAULTE(13, {n_cs[15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(11, {n_cs[15:2], 2'b00})
              else if (n_cs[1:0] == cpl) begin
                if (n_eip > desc_limit(dlo, dhi)) `C_FAULT(13)
                else begin
                  // Same level: CS:EIP, flags (IRET), ESP past the frame.
                  if (f_iret) eflags <= iret_flags(t2, f_o32, cpl);
                  if (f_iret) nmi_block <= 1'b0;
                  gpr[4] <= stack_merge(tsp + (f_iret ? 32'b0 : {16'b0, imm1[15:0]}));
                  n_inner <= 1'b0;
                  fstep <= 6'd55;
                  f_iret <= 1'b0;
                end
              end else begin
                // Outer level: pop ESP and SS from the current stack.
                tsp <= stack_merge(tsp + (f_iret ? 32'b0 : {16'b0, imm1[15:0]}));
                fstep <= 6'd12;
              end
            end
            6'd12: `C_POP((f_o32 ? 3'd4 : 3'd2), 13)
            6'd13: begin n_esp <= f_o32 ? mdata : {16'b0, mdata[15:0]}; `C_POP((f_o32 ? 3'd4 : 3'd2), 14) end
            6'd14: begin
              n_ss <= mdata[15:0];
              if (mdata[15:2] == 14'b0) `C_FAULT(13)
              else if (mdata[1:0] != n_cs[1:0]) `C_FAULTE(13, {mdata[15:2], 2'b00})
              else if (sel_oob(mdata[15:0])) `C_FAULTE(13, {mdata[15:2], 2'b00})
              else `C_DESC(mdata[15:0], 15)
            end
            6'd15: begin
              if (!dhi[12] || dhi[11] || !dhi[9] || dhi[14:13] != n_cs[1:0]) `C_FAULTE(13, {n_ss[15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(12, {n_ss[15:2], 2'b00})
              else if (n_eip > slimit[7]) `C_FAULT(13)
              else begin
                ss_daddr <= d_addr;
                ss_touch <= !dhi[8];
                sel[2] <= n_ss;
                sbase[2] <= desc_base(dlo, dhi);
                slimit[2] <= desc_limit(dlo, dhi);
                sattr[2] <= desc_attr(dhi) | 17'h1;
                xa = dhi[22] ? n_esp : {gpr[4][31:16], n_esp[15:0]};
                gpr[4] <= f_iret ? xa : (dhi[22] ? xa + {16'b0, imm1[15:0]} :
                                         {xa[31:16], xa[15:0] + imm1[15:0]});
                if (f_iret) begin eflags <= iret_flags(t2, f_o32, cpl); nmi_block <= 1'b0; end
                sel[1] <= n_cs;
                sbase[1] <= sbase[7]; slimit[1] <= slimit[7]; sattr[1] <= sattr[7];
                cpl <= n_cs[1:0];
                // Data segment registers not usable at the outer level
                // become null (PRM 6.3.4.2).
                for (lk = 0; lk < 6; lk = lk + 1)
                  if (lk != 1 && lk != 2 && sattr[lk][6:5] < n_cs[1:0] &&
                      (!sattr[lk][16] || !sattr[lk][4] || !sattr[lk][3] || !sattr[lk][2])) begin
                    sel[lk] <= 16'b0; sattr[lk][16] <= 1'b0;
                  end
                n_inner <= 1'b1;
                f_iret <= 1'b0;
                fstep <= 6'd16;
              end
            end
            6'd16: begin
              if (cs_touch) begin
                cs_touch <= 1'b0;
                `C_SMEM(cs_daddr + 32'd5, 3'd1, 1'b1, {24'b0, sattr[1][7:0]}, 16)
              end else if (ss_touch) begin
                ss_touch <= 1'b0;
                `C_SMEM(ss_daddr + 32'd5, 3'd1, 1'b1, {24'b0, sattr[2][7:0]}, 16)
              end else `C_DONE(n_eip)
            end

            // IRET from CPL 0 with VM set in the popped image: return to
            // virtual-8086 mode (PRM 15.3.3). Pops ESP SS ES DS FS GS.
            6'd20: if (n_eip[31:16] != 16'b0) `C_FAULT(13) else `C_POP(3'd4, 21)
            6'd21: begin n_esp <= mdata; `C_POP(3'd4, 22) end
            6'd22: begin n_ss <= mdata[15:0]; `C_POP(3'd4, 23) end
            6'd23: begin g_lo <= mdata; `C_POP(3'd4, 24) end
            6'd24: begin g_hi <= mdata; `C_POP(3'd4, 25) end
            6'd25: begin f_esp0 <= mdata; `C_POP(3'd4, 26) end
            6'd26: begin
              eflags <= (t2 & (I486_ENHANCED ? 32'h0027_7FD5 : I486_PROFILE ? 32'h0007_7FD5 : 32'h0003_7FD5)) | 32'h2;
              nmi_block <= 1'b0;
              cpl <= 2'd3;
              xv = {16'b0, mdata[15:0]};
              sel[5] <= xv[15:0]; sel[4] <= f_esp0[15:0]; sel[3] <= g_hi[15:0];
              sel[0] <= g_lo[15:0]; sel[2] <= n_ss; sel[1] <= n_cs;
              sbase[5] <= {12'b0, xv[15:0], 4'b0}; sbase[4] <= {12'b0, f_esp0[15:0], 4'b0};
              sbase[3] <= {12'b0, g_hi[15:0], 4'b0}; sbase[0] <= {12'b0, g_lo[15:0], 4'b0};
              sbase[2] <= {12'b0, n_ss, 4'b0}; sbase[1] <= {12'b0, n_cs, 4'b0};
              for (lk = 0; lk < 6; lk = lk + 1) begin
                slimit[lk] <= 32'hFFFF; sattr[lk] <= 17'h100F3;
              end
              gpr[4] <= n_esp;
              `C_DONE({16'b0, n_eip[15:0]})
            end
            default: state <= S_SHUTDOWN;
          endcase
        end

        // ------------------------------------------------- task switch
        // PRM 7.5: JMP/CALL to a TSS or task gate, a task gate in the IDT,
        // and IRET with NT = 1 (back link). tstep 0 reads the back link for
        // IRET; 1-2 read and check the new TSS descriptor; 10-11 save the
        // outgoing state into the current TSS (386 or 286 layout); 12-14
        // update the busy bits and back link; 20-31 load the new state.
        // Faults from step 30 on are taken in the new task (#TS etc.).
        S_TASK: begin
          case (tstep)
            6'd0: `C_SMEM(tr_base, 3'd2, 1'b0, 32'b0, 60)
            6'd60: begin
              t_sel <= mdata[15:0];
              if (mdata[2] || mdata[15:2] == 14'b0 || sel_oob(mdata[15:0])) `C_FAULTE(10, {mdata[15:2], 2'b00})
              else `C_DESC(mdata[15:0], 2)
            end
            6'd1: `C_DESC(t_sel, 2)
            6'd2: begin
              db_bs <= 1'b0;   // a task switch discards a pending single step
              nt_base <= desc_base(dlo, dhi);
              nt_limit <= desc_limit(dlo, dhi);
              nt_attr <= desc_attr(dhi);
              nt_daddr <= d_addr;
              if (dhi[12] || dhi[10] || !dhi[8] ||
                  (t_kind == 2'd2 ? !dhi[9] : dhi[9]))
                `C_FAULTE(t_kind == 2'd2 ? 10 : 13, {t_sel[15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(11, {t_sel[15:2], 2'b00})
              else if (desc_limit(dlo, dhi) < (dhi[11] ? 32'h67 : 32'h2B))
                `C_FAULTE(10, {t_sel[15:2], 2'b00})
              else begin f_count <= 5'd0; tstep <= 6'd10; end
            end
            // Save the outgoing task.
            6'd10: begin
              if (f_count == (tr_attr[3] ? 5'd16 : 5'd14)) tstep <= 6'd12;
              else begin
                case (f_count)
                  5'd0: xv = t_eip;
                  5'd1: xv = (t_kind == 2'd2) ? (eflags & ~32'h4000) : eflags;
                  5'd2, 5'd3, 5'd4, 5'd5, 5'd6, 5'd7, 5'd8, 5'd9: xv = gpr[3'(f_count - 5'd2)];
                  default: xv = {16'b0, sel[3'(f_count - 5'd10)]};
                endcase
                xa = tr_attr[3] ? 32'h20 + {25'b0, f_count, 2'b00} : 32'h0E + {26'b0, f_count, 1'b0};
                f_count <= f_count + 5'd1;
                `C_SMEM(tr_base + xa, (tr_attr[3] && f_count < 5'd10) ? 3'd4 : 3'd2, 1'b1, xv, 10)
              end
            end
            // Busy bits and back link.
            6'd12: begin
              if (t_kind == 2'd0 || t_kind == 2'd2)
                `C_SMEM(gdt_base + {16'b0, tr_sel[15:3], 3'b101}, 3'd1, 1'b1, {24'b0, tr_attr[7:2], 1'b0, tr_attr[0]}, 13)
              else tstep <= 6'd13;
            end
            6'd13: begin
              if (t_kind == 2'd1 || t_kind == 2'd3) `C_SMEM(nt_base, 3'd2, 1'b1, {16'b0, tr_sel}, 14)
              else tstep <= 6'd14;
            end
            6'd14: begin
              if (t_kind != 2'd2)
                `C_SMEM(nt_daddr + 32'd5, 3'd1, 1'b1, {24'b0, nt_attr[7:2], 1'b1, nt_attr[0]}, 15)
              else tstep <= 6'd15;
            end
            6'd15: begin
              tr_sel <= t_sel; tr_base <= nt_base; tr_limit <= nt_limit;
              tr_attr <= nt_attr | 17'h2;
              cr0[3] <= 1'b1;
              if (t_kind == 2'd2) nmi_block <= 1'b0;
              f_count <= 5'd0;
              tstep <= 6'd20;
            end
            // Load the incoming task: (386) CR3, EIP, EFLAGS, GPRs, ES-GS,
            // LDT selector; (286) IP, FLAGS, GPRs (upper halves set to
            // FFFFh, as the trace oracle), ES CS SS DS, LDT selector.
            6'd20: begin
              if (f_count == (nt_attr[3] ? 5'd19 : 5'd16)) tstep <= 6'd30;
              else begin
                // 386: CR3 at 1Ch, then consecutive doublewords up to the
                // LDT selector at 60h. 286: IP at 0Eh, then consecutive
                // words up to the LDT selector at 2Ah (item 0 unused).
                if (nt_attr[3]) xa = 32'h1C + {25'b0, f_count, 2'b00};
                else xa = (f_count == 5'd0) ? 32'h0E : 32'h0C + {26'b0, f_count, 1'b0};
                `C_SMEM(nt_base + xa, (nt_attr[3] && f_count <= 5'd10) ? 3'd4 : 3'd2, 1'b0, 32'b0, 21)
              end
            end
            6'd21: begin
              if (nt_attr[3]) begin
                case (f_count)
                  5'd0: begin cr3 <= mdata; invalidate_all_tlb(); end
                  5'd1: n_eip <= mdata;
                  5'd2: t2 <= mdata;
                  5'd3, 5'd4, 5'd5, 5'd6, 5'd7, 5'd8, 5'd9, 5'd10: gpr[3'(f_count - 5'd3)] <= mdata;
                  5'd17: ldt_sel <= mdata[15:0];
                  // T bit of the 386 TSS: debug trap (BT) after the switch.
                  5'd18: db_bt <= mdata[0];
                  default: sel[3'(f_count - 5'd11)] <= mdata[15:0];
                endcase
              end else begin
                // 286 layout: item 0 is unused.
                case (f_count)
                  5'd0: ;
                  5'd1: n_eip <= {16'b0, mdata[15:0]};
                  5'd2: t2 <= {16'b0, mdata[15:0]};
                  5'd3, 5'd4, 5'd5, 5'd6, 5'd7, 5'd8, 5'd9, 5'd10:
                    gpr[3'(f_count - 5'd3)] <= {16'hFFFF, mdata[15:0]};
                  5'd15: ldt_sel <= mdata[15:0];
                  default: sel[3'(f_count - 5'd11)] <= mdata[15:0];
                endcase
              end
              f_count <= f_count + 5'd1;
              tstep <= 6'd20;
            end
            6'd30: begin
              // Commit point: a fault from here on is taken in the new task
              // and reports its first instruction (PRM 7.6).
              eip <= n_eip;
              dr7 <= dr7 & ~32'h55;   // local breakpoint enables (i486 PRM 11.2.2)
              eflags <= (t2 & (I486_ENHANCED && nt_attr[3] ? 32'h0027_7FD7 : I486_PROFILE && nt_attr[3] ? 32'h0007_7FD7 : 32'h0003_7FD7)) | 32'h2 | ((t_kind == 2'd1 || t_kind == 2'd3) ? 32'h4000 : 32'h0);
              if (!nt_attr[3]) begin sel[4] <= 16'b0; sel[5] <= 16'b0; end
              for (lk = 0; lk < 6; lk = lk + 1) sattr[lk][16] <= 1'b0;
              tstep <= 6'd31;
            end
            6'd31: begin
              if (vm) begin
                // V86 task: real-style segments, CPL 3.
                cpl <= 2'd3;
                for (lk = 0; lk < 6; lk = lk + 1) begin
                  sbase[lk] <= {12'b0, sel[lk], 4'b0}; slimit[lk] <= 32'hFFFF; sattr[lk] <= 17'h100F3;
                end
              end else cpl <= sel[1][1:0];
              // LDT of the new task, loaded for a V86 task as well (i486 PRM
              // 7.5, step 5). The old LDT is unusable from here on.
              ldt_attr[16] <= 1'b0;
              if (ldt_sel[15:2] == 14'b0) tstep <= 6'd33;
              else if (ldt_sel[2] || sel_oob({ldt_sel[15:2], 2'b00})) `C_FAULTE(10, {ldt_sel[15:2], 2'b00})
              else `C_DESC(ldt_sel, 32)
            end
            6'd32: begin
              if (dhi[12] || dhi[11:8] != 4'h2 || !dhi[15]) `C_FAULTE(10, {ldt_sel[15:2], 2'b00})
              else begin
                ldt_base <= desc_base(dlo, dhi); ldt_limit <= desc_limit(dlo, dhi);
                ldt_attr <= desc_attr(dhi);
                tstep <= 6'd33;
              end
            end
            // CS of the new task. A V86 task has no segment descriptors.
            6'd33: begin
              if (vm) tstep <= 6'd40;
              else if (sel[1][15:2] == 14'b0) `C_FAULT(10)
              else if (sel_oob(sel[1])) `C_FAULTE(10, {sel[1][15:2], 2'b00})
              else `C_DESC(sel[1], 34)
            end
            6'd34: begin
              if (!dhi[12] || !dhi[11] || (dhi[10] ? dhi[14:13] > sel[1][1:0] : dhi[14:13] != sel[1][1:0]))
                `C_FAULTE(10, {sel[1][15:2], 2'b00})
              else if (!dhi[15]) `C_FAULTE(11, {sel[1][15:2], 2'b00})
              else begin
                sbase[1] <= desc_base(dlo, dhi); slimit[1] <= desc_limit(dlo, dhi);
                sattr[1] <= desc_attr(dhi) | 17'h1;
                if (!dhi[8]) `C_SMEM(d_addr + 32'd5, 3'd1, 1'b1, {24'b0, dhi[15:9], 1'b1}, 35)
                else tstep <= 6'd35;
              end
            end
            // SS, then DS ES FS GS through the segment-load subroutine with
            // #TS reporting.
            6'd35: begin sg_ts <= 1'b1; sg_task <= 1'b1; f_count <= 5'd0; tstep <= 6'd36; end
            6'd36: begin
              case (f_count)
                5'd0: xs = 3'd2;
                5'd1: xs = 3'd3;
                5'd2: xs = 3'd0;
                5'd3: xs = 3'd4;
                default: xs = 3'd5;
              endcase
              if (f_count == 5'd5) begin sg_ts <= 1'b0; sg_task <= 1'b0; tstep <= 6'd40; end
              else begin
                f_count <= f_count + 5'd1;
                sg_reg <= xs; sg_sel <= sel[xs]; state <= S_SEG; sgstep <= 6'd0;
              end
            end
            // Error code for an exception delivered through a task gate.
            6'd40: begin
              if (n_eip > slimit[1]) `C_FAULT(13)
              else if (t_kind == 2'd3 && int_has_err) begin
                tsp <= gpr[4];
                tstep <= 6'd41;
              end else `C_DONE(n_eip)
            end
            6'd41: `C_PUSH({16'b0, int_err}, (nt_attr[3] ? 3'd4 : 3'd2), 42)
            6'd42: begin gpr[4] <= tsp; `C_DONE(n_eip) end
            default: state <= S_SHUTDOWN;
          endcase
        end
