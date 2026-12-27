// The second bus master, shared by all benches. It owns the bus by HOLD (or RQ/GT), AHOLD or
// BOFF#, inquires the lines it needs, and then does one atomic operation on memory.
// The including bench defines `MEM (byte array), `BO (BOFF#), `LB (line address bits), `WB (write-back processor), `ANS (clocks from
// EADS# to HITM#) and the pins hold, hlda, ahold, eads_n, inv, a_in, hitm_n, lock_n.
localparam int C1='h5000, C2='h5021, C3='h5101, C4='h515e, DES='ha01d, PTE='hc080, C5='h5190, L='h5040, SV='h5061,
               X='h5080, Y='h50c0, PX='h5201, PY='h5240, T='h5281, ERR_ORD='h5300, ERR_TORN='h5302, CC='h5304, L1='h5031;
int unsigned mr = 32'h1badcafe; int n_op=0, m1=0, m2=0, m3=0, m4=0, m5=0, ms=0, seq_x=0, seq_y=0, bad_m=0, n_wb=0, n_lockskip=0, bad_des=0, bad_pte=0, n_des=0, n_pte=0;
int modes = 1, gapmax = 60, ops = 'h3ff;     // modes: bit0 HOLD, bit1 AHOLD, bit2 BOFF#
int lk = 0, rdst = 0, l1st = 0; logic [1:0] dpl = 0; logic [2:0] avl = 0; logic go10 = 0, go11 = 0; logic [15:0] py, tv = 0;
typedef enum int {M_GAP, M_REQ, M_SNP, M_ANS, M_ACT, M_WB, M_REL} mst_t;
mst_t mst = M_GAP; int gap = 20, op = 0, mode = 0, ln = 0, nl = 1, wt_n = 0; logic [31:0] la [2]; logic minv; logic mstop = 0, aim = 1, tssmode = 0; logic ads1 = 1, ads2 = 1;
function automatic int rnd(input int n); mr = mr * 32'd1664525 + 32'd1013904223; return int'(mr >> 8) % n; endfunction
function automatic logic [15:0] r16(input int a); return {`MEM[a+1], `MEM[a]}; endfunction
function automatic logic [31:0] r32(input int a); return {`MEM[a+3], `MEM[a+2], `MEM[a+1], `MEM[a]}; endfunction
task automatic w16(input int a, input logic [15:0] d); `MEM[a] = d[7:0]; `MEM[a+1] = d[15:8]; endtask
task automatic w32(input int a, input logic [31:0] d); for (int i=0;i<4;i++) `MEM[a+i] = d[8*i +: 8]; endtask
task automatic m_pick();
    int addr;
    do op = rnd(ops >= 'h400 ? 12 : 10); while (!ops[op]);
    minv = 1; nl = 1; addr = C1;
    case (op) 0: addr = l1st >= 0 ? (l1st == 1 ? C1 : L1) : C1; 1: addr = C2; 2: addr = C3; 3: begin addr = C4; nl = 2; end
        4: addr = seq_x == seq_y ? X : Y; 5: begin addr = rdst == 0 ? PY : PX; minv = 0; end
        6: addr = lk == 1 ? SV : L; 7: addr = C5; 8: addr = T; 10: addr = DES; 11: addr = PTE; default: addr = X + 'h1000 * (1 + rnd(4)); endcase
    la[0] = addr; la[1] = addr + 2;          // C4: bytes 0-1 in one line, 2-3 in the next
endtask
task automatic m_act();
    n_op++;
    if ((op == 10 && !`MEM[DES][7]) || (op == 11 && !`MEM[PTE][0])) return;      // the program is still building its tables
    case (op)
        0: if (l1st < 0) begin w16(C1, r16(C1)+1); m1++; end
           else if (l1st == 0) begin if (`MEM[L1] == 0) begin `MEM[L1] = 1; l1st = 1; end end
           else if (l1st == 1) begin w16(C1, r16(C1)+1); m1++; l1st = 2; end
           else begin `MEM[L1] = 0; l1st = 0; end
        1: begin w16(C2, r16(C2)+1); m2++; end
        2: begin w32(C3, r32(C3)+1); m3++; end
        3: begin w32(C4, r32(C4)+1); m4++; end
        4: if (seq_x == seq_y) begin seq_x++; w16(X, 16'(seq_x)); end else begin seq_y++; w16(Y, 16'(seq_y)); end
        5: if (rdst == 0) begin py = r16(PY); rdst = 1; end
           else begin rdst = 0; if (py != 0 && r16(PX) > py) begin bad_m++; if (bad_m < 4) $display("%0t master sees PY=%h but older PX=%h", $time, py, r16(PX)); end end
        6: if (lk == 0) begin if (`MEM[L] == 0) begin `MEM[L] = 1; lk = 1; end end
           else if (lk == 1) begin w16(SV, r16(SV)+1); ms++; lk = 2; end else begin `MEM[L] = 0; lk = 0; end
        7: begin w16(C5, r16(C5)+1); m5++; end
        8: begin tv = {2{tv[7:0] + 8'd1}}; w16(T, tv); end
        // A and D cleared, a count in the bits next to them. The CPU's update must be one locked read-modify-write.
        10: begin if (go10 && `MEM[DES][6:5] != dpl) begin bad_des++; if (bad_des < 3) $display("%0t descriptor access byte %h: the CPU undid an update, DPL should be %0d", $time, `MEM[DES], dpl); end
              go10 = 1; n_des += int'(tssmode ? `MEM[DES][1] : `MEM[DES][0]); dpl++; `MEM[DES] = {1'b1, dpl, tssmode ? `MEM[DES][4:0] : 5'h12}; end   // +tss: keep Busy
        11: begin if (go11 && `MEM[PTE+1][3:1] != avl) begin bad_pte++; if (bad_pte < 3) $display("%0t PTE %h: the CPU undid an update, AVL should be %0d", $time, r32(PTE), avl); end
              go11 = 1; n_pte += int'(`MEM[PTE][5]); avl++; w32(PTE, 32'h20007 | (32'(avl) << 9)); end
        default: ;
    endcase
endtask
task automatic m_release(); hold = 0; ahold = 0; `BO = 1; mst = M_REL; endtask
// One step per clock, away from the sampling edge.
task automatic m_step();
    eads_n = 1; wt_n++; ads2 = ads1; ads1 = ads_n;   // EADS# is ignored in the clock after ADS# (AMD 19751C sec. 3, Intel 241428 sec. 6.4.2)
    if (wt_n > 5000) begin $display("DEADLOCK: master waits in state %0d mode %0d op %0d", mst, mode, op); $finish; end
    case (mst)
        M_GAP: begin wt_n = 0; if (mstop && lk == 0 && l1st <= 0 && seq_x == seq_y) ; else if (gap > 0) gap--; else if (!aim && seq_x == seq_y) ; else begin
            m_pick(); do mode = rnd(3); while (!modes[mode]);
            if (mode == 0) begin hold = 1; mst = M_REQ; end
            else if (mode == 1) begin ahold = 1; ln = 0; mst = M_SNP; end
            else if (lock_n) begin `BO = 0; ln = 0; mst = M_SNP; end end end
        M_REQ: if (hlda) begin ln = 0; mst = M_SNP; end
        M_SNP: if (mode == 1 && !lock_n) begin n_lockskip++; gap = rnd(6); m_release(); end   // a locked sequence is open: come back later
            else if (`WB && !ads2) ;
            else begin
                eads_n = 0; a_in = $bits(a_in)'(la[ln] >> `LB); inv = minv; wt_n = 0;
                if (!`WB) begin if (ln == 0) m_act(); ln++; if (ln == nl) mst = M_ACT; end
                else mst = M_ANS; end
        M_ANS: if (wt_n == `ANS) begin
                if (!hitm_n) begin n_wb++; hold = 0; `BO = 1; mst = M_WB; end
                else begin ln++; if (ln < nl) mst = M_SNP; else begin m_act(); if (mode == 1) begin ln = 0; eads_n = 0; a_in = $bits(a_in)'(la[0] >> `LB); wt_n = 0; mst = M_ACT; end else begin m_release(); gap = rnd(gapmax); end end end end
        M_WB: if (hitm_n) begin m_release(); gap = 0; end      // written back: start over
        M_ACT: if (!`WB) begin gap = rnd(gapmax); m_release(); end
            else if (wt_n == `ANS) begin if (!hitm_n) begin bad_m++; $display("%0t second inquiry of %h hit a modified line", $time, la[ln]); end
                ln++; wt_n = 0; if (ln == nl) begin gap = rnd(gapmax); m_release(); end else begin eads_n = 0; a_in = $bits(a_in)'(la[ln] >> `LB); end end
        M_REL: if (!hlda) mst = M_GAP;
    endcase
endtask
int errs = 0;
task automatic chk(input string n, input int got, exp); if (got != exp) begin errs++; $display("  WRONG %-34s memory %0d, expected %0d (%0d)", n, got, exp, got-exp); end endtask
task automatic m_report(input string name, input int gen, n0, smc, input longint clocks);
    int n; n = r16(CC);
    if (ops >= 'h400) begin
        chk("descriptor updates undone", bad_des, 0); chk("PTE updates undone", bad_pte, 0);
        $display("%s %-10s loops %0d, master ops %0d, saw A set in descriptor %0d, in PTE %0d", errs == 0 ? "PASS" : "FAIL", name, n, n_op, n_des, n_pte); return; end if (n != n0) $display("  note: CPU did %0d of %0d loops", n, n0);
    if (gen != 286) chk("LOCK INC [C1] + master", r16(C1), (n*(1+20*smc) + m1) & 'hffff); else chk("XCHG-locked INC [C1] + master", r16(C1), (n + m1) & 'hffff);
    if (gen != 286) chk("LOCK ADD [C2], odd + master", r16(C2), n + m2);
    if (gen >= 386) begin chk("LOCK INC dword [C3], odd", r32(C3), n + m3); chk("LOCK INC dword [C4], two lines", r32(C4), n + m4); end
    chk("word under the XCHG spin lock", r16(SV), n + ms);
    chk("CPU saw Y newer than X", r16(ERR_ORD), 0); chk("master saw PY newer than PX", bad_m, 0);
    if (gen < 386) chk("torn odd word", r16(ERR_TORN), 0);
    $display("%s %-10s master ops %0d, write-backs %0d, clocks %0d, torn odd words %0d, unlocked INC lost %0d", errs == 0 ? "PASS" : "FAIL", name, n_op, n_wb, clocks, r16(ERR_TORN), n + m5 - r16(C5));
endtask
