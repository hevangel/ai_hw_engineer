#!/usr/bin/env python3
"""Plants faults in the bus unit and in what the caches do for it as planted_2.py does. usage: planted_6.py [NUMBER ...]"""
import planted_2

BUS = "bus-flat bus-share bus-types bus-small"
planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", BUS + " bus-order bus-paging"),     # unchanged
    # The first ones were mistakes of this step
    ("k7_biu", " || (c_rvb && c_id[3] && c_id[1:0] == o_id[1:0])", "", "prove ^biu-2[|]"),
    ("k7_biu", " || (c_rvb && c_id[3] && c_id[1:0] == o_id[1:0])", "", "bus-types"),
    ("k7_miss", "rq_alone ? '0 : ", "", "bus-small"),
    ("k7_btx", "sdataoutclk_n <= ~sdataoutclk_n;", "sdataoutclk_n <= sdataoutclk_n;", "prove ^btx[|]"),
    # Packets and answers
    ("k7_btx", "pk[1] = {9'd0, r.ms, r.maf};", "pk[1] = {10'd0, r.maf};", "bus-share"),
    ("k7_btx", "if (r_v) begin pk[0][14] = 1'b1; r_take = first; end", "if (r_v && !k_v) begin pk[0][14] = 1'b1; r_take = first; end", "bus-small"),
    ("k7_pkg", "packet[1] = {a[27:22], a[12:6]};", "packet[1] = {a[27:22], a[12:7], 1'b0};", "bus-flat"),
    ("k7_pkg", "packet[3] = {1'b1, a[21:13], a[5:3]};", "packet[3] = {1'b1, a[21:13], 3'd0};", "bus-types"),
    # Receiver
    ("k7_brx", "f_v = b.n != 3'd1 || good;", "f_v = 1'b1;", "bus-flat"),
    ("k7_brx", "p_v   = pw && pi != di && 5'(di - pi) < 5'd16;", "p_v   = pw;", "bus-share"),
    ("k7_brx", "if (locked || a.w != '0) begin", "if (1'b1) begin", "bus-flat"),
    ("k7_brx", "o_q    = {os[oi].c.op[1:0], 1'b0} ^ os[oi].n;", "o_q    = os[oi].n;", "bus-flat"),
    # Connection
    ("k7_conn", "say   <= !first && (woken || wake);", "say   <= woken || wake;", "prove ^conn[|]"),
    ("k7_conn", "else if (idle) st <= S_DIS;", "else st <= S_DIS;", "bus-flat"),
    ("k7_conn", "if (n == 5'd26) st <= S_READY;", "if (n == 5'd25) st <= S_READY;", "bus-flat"),
    # Bus unit
    ("k7_biu", "credit < 5'(CREDITS);\n        unique", "credit <= 5'(CREDITS);\n        unique", "bus-flat"),
    ("k7_biu", "if (s_start && (sw_probe ? v_one : v_two)) begin", "if (s_start && v_one) begin", "prove ^biu-0[|]"),
    ("k7_biu", "sr_ready = m_one && !leaving(sr_line) &&", "sr_ready = m_one &&", "bus-small"),
    ("k7_biu", "if (vdb[i].p && vdb[i].line == pl) p_busy = 1'b1;", "", "bus-share"),
    ("k7_biu", "(maf[i].begun || maf[i].won || maf[i].lost) && maf[i].a[35:6] == pl) p_busy = 1'b1;", "1'b0) p_busy = 1'b1;", "bus-share"),
    ("k7_biu", "vic_sent = !vdb[vic_i].need;", "vic_sent = 1'b1;", "bus-small"),
    ("k7_biu", "2'd2:    f_st = L_S;", "2'd2:    f_st = L_E;", "bus-share"),
    ("k7_biu", "sa_all = !a_v && fm.up;", "sa_all = 1'b0;", "bus-share"),
    ("k7_biu", "sa_d   = unwrap ? '1 :", "sa_d   =", "bus-flat"),
    ("k7_biu", "bh_strict = 1'b1;", "bh_strict = 1'b0;", "bus-types"),
    ("k7_biu", "qn = double ? {fm.a[5], f_n[2:1]} : f_n;", "", "bus-flat"),
    ("k7_biu", "f_st inside {L_M, L_O} && !unwrap;", "1'b0;", "bus-types"),
    # Probes
    ("k7_bprb", "an != '0;", "n != '0;", "prove ^bprb[|]"),
    ("k7_bprb", "x.status = status(st); x.dm = data;", "x.status = status(st); x.dm = 1'b0;", "bus-share"),
    ("k7_bprb", "gone      = done && (o.next == 3'd5 || (o.next == 3'd3 && dirty));", "gone      = 1'b0;", "bus-share"),
    ("k7_bprb", "vic_drop  = vic_use && !vic_sent &&", "vic_drop  = vic_use && vic_sent &&", "bus-small"),
    # Order of loads
    ("k7_ls2", "older = older || (6'(i) < count && e.v && e.a.ld && !e.loaded);", "", "bus-order"),
]
if __name__ == "__main__":
    planted_2.main()
