// Simulation wrapper: the K5 with its split pins and a view of the retired
// state for comparison with the reference emulator.
module tb_k5 (
    input  logic        clk, cclk,
    input  logic        reset, init, flush_n, smi_n, nmi, intr, stpclk_n, rs_n, ignne_n, a20m_n,
    output logic        ads_n, a_oe, c_oe, ap_o,
    output logic [31:0] a_o,
    output logic [7:0]  be_n,
    output logic        cache_n, dc, mio, wr, lock_n, pcd, pwt, scyc,
    output logic [63:0] d_o,
    output logic [7:0]  dp_o,
    output logic        d_oe, breq, hlda, hit_n, hitm_n, apchk_n, pchk_n, ferr_n, smiact_n, prdy,
    input  logic [63:0] d_i,
    input  logic [7:0]  dp_i,
    input  logic [31:0] a_i,
    input  logic        ap_i,
    input  logic        brdy_n, ken_n, na_n, wbwt, boff_n, ahold, hold, eads_n, inv, ewbe_n, pen_n, buschk_n,
    output logic        halted, stopped,
    // Retired state
    output logic [2:0]  t_n,
    output logic [11:0] t_fl [4],          // arithmetic flags after each instruction
    output logic        t_ev,
    output logic        t_ucode,           // events wait for the end of their microcode
    output logic [31:0] eip, efl, cr0, cr2, cr3, cr4,
    output logic [31:0] gpr [8],
    output logic [15:0] sel [6],
    output logic [31:0] base [6],
    output logic [15:0] fcw, fsw, ftw,
    output logic [63:0] fpm [8],           // x87 registers by stack position: significand
    output logic [17:0] fpe [8],           // ... sign and exponent
    output logic [31:0] scr,
    output logic [7:0]  vec
);
`ifndef K5_MODEL
`define K5_MODEL 1
`endif
    logic [31:0] te;
    logic [8:0] bistres;
    logic [3:0][5:0] t_f;
    always_comb for (int i = 0; i < 4; i++) t_fl[i] = {t_f[i][5], 3'b0, t_f[i][4], t_f[i][3], 1'b0, t_f[i][2], 1'b0, t_f[i][1], 1'b0, t_f[i][0]};
    assign a_o[2:0] = 0;
    k5_chip #(.MODEL(`K5_MODEL)) dut (.*, .a_o(a_o[31:3]), .a_i(a_i[31:5]), .t_eip(te), .bistres);
    assign eip = te;
    assign t_ucode = !dut.core.reorder.bnd;
    assign cr0 = dut.core.cr0; assign cr2 = dut.core.sreg.cr2; assign cr3 = dut.core.cr3; assign cr4 = dut.core.cr4;
    assign vec = dut.core.ovec;
    logic [5:0] af;
    assign af = dut.core.reorder.af;
    assign efl = dut.core.efl | {20'b0, af[5], 3'b0, af[4], af[3], 1'b0, af[2], 1'b0, af[1], 1'b0, af[0]};
    always_comb for (int i = 0; i < 8; i++) gpr[i] = dut.core.reorder.rf[i][31:0];
    always_comb for (int i = 0; i < 6; i++) begin sel[i] = dut.core.seg[i].sel; base[i] = dut.core.seg[i].base; end
    assign fcw = dut.core.fcw; assign fsw = dut.core.sreg.fsw; assign ftw = dut.core.sreg.ftw;
    always_comb for (int i = 0; i < 8; i++) begin
        logic [2:0] k;
        k = dut.core.afst.map[dut.core.afst.top + 3'(i)];
        {fpe[i], fpm[i]} = {dut.core.reorder.rf[{2'b10, k, 1'b1}], dut.core.reorder.rf[{2'b10, k, 1'b0}]};
    end
    assign scr = dut.core.reorder.rf[8][31:0];
`ifdef K5_DEBUG
    // One line per processor clock
    int cyc = 0, dfrom = 34, dto = 1 << 30;
    initial begin void'($value$plusargs("from=%d", dfrom)); void'($value$plusargs("to=%d", dto)); end
    always_ff @(posedge cclk) begin
        cyc <= cyc + 1;
        if (cyc >= dfrom && cyc < dto && $test$plusargs("dbg")) begin
            $display("%6d eip %08x rc %2d hd %2d ret %0d q %0d pop %0d uc %0d.%0d pc %0d bq %2d f_n %2d st %0d dq %b ds %b%b%b cq %b%b iq %b %s%s%s%s kill %04x",
                cyc, te, dut.core.reorder.rc, dut.core.reorder.hd, dut.core.reorder.ret, dut.core.q_n, dut.core.q_pop, dut.core.dec.useq.act, dut.core.dec.useq.pend, dut.core.dec.useq.pc,
                dut.core.dec.cnt, dut.core.f_n, dut.core.mem.st, dut.core.dq.v, dut.core.ds.v, dut.core.ds.nack, dut.core.ds.fault, dut.core.cq.v, dut.core.cack, dut.core.iq.v,
                dut.core.flush ? "F" : ".", dut.core.ev ? "E" : ".", dut.core.bad ? "B" : ".", dut.core.ubr_bad ? "U" : ".", dut.core.kill);
            if ($test$plusargs("seg")) $display("         ss %x base %x lim %x attr %x nul %b cs %x efl %x cpl %0d ev %b%b we %b wa %x wd %x", dut.core.seg[2].sel, dut.core.seg[2].base, dut.core.seg[2].limit, dut.core.seg[2].attr, dut.core.seg[2].nul,
                dut.core.seg[1].sel, dut.core.efl, dut.core.cpl, dut.core.ev, dut.core.sreg.evload, dut.core.sreg.we, dut.core.sreg.wa, dut.core.sreg.wd);
            if ($test$plusargs("mem")) $display("         mem st %0d sn %b %x inv %b hit %b hitm %b cq %b pa %x n %0d d %x ch %b%b st %b cack %b dwe %b set %x way %0d dbe %x wbv %b wba %x dq %b la %x dv %b dd %x f %b n %b pa %x",
                dut.core.mem.st, dut.core.mem.sn.v, {dut.core.mem.sn.pa, 5'b0}, dut.core.mem.sn.inv, dut.core.mem.sr.hit, dut.core.mem.sr.hitm, dut.core.mem.cq.v, dut.core.mem.cq.pa, dut.core.mem.cq.n, dut.core.mem.cq.data[31:0],
                dut.core.mem.ch.hit, dut.core.mem.ch.way, dut.core.mem.ch.st, dut.core.mem.cack, dut.core.mem.dwe, dut.core.mem.mset, dut.core.mem.mway, dut.core.mem.dbe, dut.core.mem.wbv, {dut.core.mem.wba, 5'b0},
                dut.core.mem.dq.v, dut.core.mem.dq.la, dut.core.mem.ds.v, dut.core.mem.ds.data, dut.core.mem.ds.fault, dut.core.mem.ds.nack, dut.core.mem.pa);
            if ($test$plusargs("fet")) begin
                $display("         fet la %x lis %x run %b pp %x bnd %b pc0 %b:%x q%b pc1 %b:%x q%b take %0d want %b %x busy %b", dut.core.fetch.la, dut.core.fetch.lis, dut.core.fetch.run, dut.core.fetch.pp, dut.core.fetch.bound,
                    dut.core.fetch.pc[0].v, {dut.core.fetch.pc[0].la, 5'b0}, dut.core.fetch.pc[0].qv, dut.core.fetch.pc[1].v, {dut.core.fetch.pc[1].la, 5'b0}, dut.core.fetch.pc[1].qv, dut.core.fetch.f_take, dut.core.fetch.want, {dut.core.fetch.want_la, 3'b0}, dut.core.fetch.busy);
                $display("         f_n %0d b %x p %x pw %x plen %0d map %0d acc %b av %0d", dut.core.f_n, dut.core.fetch.f_b, dut.core.fetch.f_p, dut.core.fetch.pw, dut.core.fetch.plen, dut.core.fetch.pmap, dut.core.fetch.accept, dut.core.fetch.av);
            end
            if ($test$plusargs("rob")) for (int k = 0; k < 16; k++) begin
                logic [3:0] g;
                g = dut.core.reorder.hd + 4'(k);
                if (5'(k) < dut.core.reorder.rc) $display("         rob %0d unit %0d op %0d dst %b:%0d done %b fault %b nk %b first %b last %b atom %b ser %b eip %x", g, dut.core.reorder.rob[g].r.unit, dut.core.reorder.rob[g].r.op,
                    dut.core.reorder.rob[g].r.dv, dut.core.reorder.rob[g].r.dst, dut.core.reorder.rob[g].done, dut.core.reorder.rob[g].fault, dut.core.reorder.rob[g].nk, dut.core.reorder.rob[g].r.first,
                    dut.core.reorder.rob[g].r.last, dut.core.reorder.rob[g].r.atom, dut.core.reorder.rob[g].r.ser, dut.core.reorder.rob[g].r.eip);
            end
            if ($test$plusargs("rs")) begin
                if (dut.core.h_alu0.v) $display("         alu0 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.h_alu0.tag, dut.core.h_alu0.r.op, dut.core.h_alu0.ar, dut.core.h_alu0.at, dut.core.h_alu0.a, dut.core.h_alu0.br, dut.core.h_alu0.bt, dut.core.h_alu0.b, dut.core.h_alu0.fr, dut.core.h_alu0.ft);
                if (dut.core.h_alu1.v) $display("         alu1 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.h_alu1.tag, dut.core.h_alu1.r.op, dut.core.h_alu1.ar, dut.core.h_alu1.at, dut.core.h_alu1.a, dut.core.h_alu1.br, dut.core.h_alu1.bt, dut.core.h_alu1.b, dut.core.h_alu1.fr, dut.core.h_alu1.ft);
                if (dut.core.h_bru.v) $display("         bru tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.h_bru.tag, dut.core.h_bru.r.op, dut.core.h_bru.ar, dut.core.h_bru.at, dut.core.h_bru.a, dut.core.h_bru.br, dut.core.h_bru.bt, dut.core.h_bru.b, dut.core.h_bru.fr, dut.core.h_bru.ft);
                if (dut.core.h_fpu[0].v) $display("         fpu.lo tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.h_fpu[0].tag, dut.core.h_fpu[0].r.op, dut.core.h_fpu[0].ar, dut.core.h_fpu[0].at, dut.core.h_fpu[0].a, dut.core.h_fpu[0].br, dut.core.h_fpu[0].bt, dut.core.h_fpu[0].b, dut.core.h_fpu[0].fr, dut.core.h_fpu[0].ft);
                if (dut.core.h_fpu[1].v) $display("         fpu.hi tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.h_fpu[1].tag, dut.core.h_fpu[1].r.op, dut.core.h_fpu[1].ar, dut.core.h_fpu[1].at, dut.core.h_fpu[1].a, dut.core.h_fpu[1].br, dut.core.h_fpu[1].bt, dut.core.h_fpu[1].b, dut.core.h_fpu[1].fr, dut.core.h_fpu[1].ft);
                if (dut.core.lsu.h[0].v) $display("         ls0 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.lsu.h[0].tag, dut.core.lsu.h[0].r.op, dut.core.lsu.h[0].ar, dut.core.lsu.h[0].at, dut.core.lsu.h[0].a, dut.core.lsu.h[0].br, dut.core.lsu.h[0].bt, dut.core.lsu.h[0].b, dut.core.lsu.h[0].fr, dut.core.lsu.h[0].ft);
                if (dut.core.lsu.h[1].v) $display("         ls1 tag %0d op %0d a %b:%0d=%x b %b:%0d=%x f %b:%0d", dut.core.lsu.h[1].tag, dut.core.lsu.h[1].r.op, dut.core.lsu.h[1].ar, dut.core.lsu.h[1].at, dut.core.lsu.h[1].a, dut.core.lsu.h[1].br, dut.core.lsu.h[1].bt, dut.core.lsu.h[1].b, dut.core.lsu.h[1].fr, dut.core.lsu.h[1].ft);
            end
            if ($test$plusargs("biu")) $display("         act %0d op %0d xq %b.%0d xd %b sbe %b ew %b sbv %b biu %0d ads %b brdy %b rt %b rs %b btb %0d btc %0d dtb %b dtc %b act %b boffq %b hlda %b rst %b", dut.core.act.st, dut.core.act.op, dut.core.act.xq.v, dut.core.act.xq.op, dut.core.act.xdone, dut.core.act.sbempty, dut.core.act.ewbe_ok, {dut.core.lsu.sb[0].v, dut.core.lsu.sb[1].v}, dut.biu.st, ads_n, brdy_n, dut.biu.rt, dut.biu.rs, dut.biu.btb, dut.biu.btc, dut.biu.dtb, dut.biu.dtc, dut.biu.act, dut.biu.boffq, hlda, dut.biu.rst);
            for (int k = 0; k < 5; k++) if (dut.core.res[k].v)
                $display("         res%0d tag %0d d %011x f %02x fault %b vec %0d", k, dut.core.res[k].tag, dut.core.res[k].d, dut.core.res[k].f, dut.core.res[k].fault, dut.core.res[k].vec);
            for (int k = 0; k < 4; k++) if (k < dut.core.q_pop)
                $display("         disp unit %0d op %0d sz %0d dst %b:%0d a %b:%0d b %b:%0d imm %b %x eip %x %s%s", dut.core.q[k].unit, dut.core.q[k].op, dut.core.q[k].sz, dut.core.q[k].dv, dut.core.q[k].dst,
                    dut.core.q[k].av, dut.core.q[k].a, dut.core.q[k].bv, dut.core.q[k].b, dut.core.q[k].bimm, dut.core.q[k].imm, dut.core.q[k].eip, dut.core.q[k].last ? "L" : "", dut.core.q[k].flush ? "F" : "");
        end
    end
`endif
endmodule
