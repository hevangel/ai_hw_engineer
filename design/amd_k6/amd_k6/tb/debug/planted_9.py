# Planted faults of step 9. Usage: see README.md in this folder
import os, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor, as_completed
S = os.environ.get('S', os.path.abspath('work/planted'))
T, K, C, H, V, Y, E = 'src/k6_bist.sv', 'src/k6.sv', 'src/k6_chip.sv', 'src/k6_tap.sv', 'src/k6_events.sv', 'src/k6_sys.sv', 'ucode/events.py'
U, G, R = 'ucode/k6.py', 'src/k6_clkgate.sv', 'src/k6_core.sv'
L = [
    ('unchanged', T, 'module k6_bist', 'module k6_bist'),
    # self-test
    ('t_short', T, "return 10'd511;", "return 10'd255;"),
    ('t_array', T, "if (array == 3'd6)", "if (array == 3'd5)"),
    ('t_bit', T, "result[array] <= 1'b1;", "result[array ^ 3'd1] <= 1'b1;"),
    ('t_early', T, "done = off || (!marching && n >= 19'(CLOCKS - 1));", "done = off || !marching;"),
    ('t_running', C, "core_rst_n = rst_n && bist_done;", "core_rst_n = rst_n;"),
    ('t_eax', Y, "inited ? 32'd0 : {25'd0, bist_bad}", "32'd0"),
    ('t_init', Y, "if (init) inited <= 1'b1;", "if (1'b0) inited <= 1'b1;"),
    # Model 7
    ('m_always', Y, "4'd9: data = {31'd0, model7};", "4'd9: data = 32'd1;"),
    ('m_sig', U, "r.k(T10, 0x570)", "r.k(T10, 0x562)"),
    ('m_init', Y, "if (init) inited <= 1'b1;", "if (init) begin inited <= 1'b1; sce <= 1'b0; end"),
    ('m_sce', E, "bit(T8, 0, \"invalid\", on=False)", "pass"),
    ('m_priv', E, "        if ret:\n            privileged()\n", ""),
    ('m_if', E, "r.li(T5, 1 << 9)\n", "r.li(T5, 0)\n"),
    ('m_vm', E, "~(1 << 9 | 1 << 17)", "~(1 << 9)"),
    ('m_rpl', E, "r.or_(T10, T10, const(3), 4)", "r.or_(T10, T10, const(0), 4)"),
    # clock control
    ('c_never', C, "assign core_stopped = still_n[4] &&", "assign core_stopped = 1'b0 && still_n[4] &&"),
    ('c_inquiry', C, "&& !wake && !sn.v && rst_n;", "&& !wake && rst_n;"),
    ('c_busy', V, "assign resting = waits && quiet;", "assign resting = waits;"),
    ('c_left', V, "if (retired || cmd) waits <= 1'b0;", "if (1'b0) waits <= 1'b0;"),
    ('c_wake', V, "assign wake    = granted ? !stpclk_q :", "assign wake    = granted ? 1'b0 :"),
    ('c_tsc', R, ".tsc_clk, .tsc_rst_n", ".tsc_clk(clk), .tsc_rst_n"),
    # test access port and boundary scan
    ('j_reset', H, "if (st == RESET) ir <= I_IDCODE;", "if (1'b0) ir <= I_IDCODE;"),
    ('j_trst', K, ".arst_n(TRST_n && rst_n)", ".arst_n(rst_n)"),
    ('j_reset_pin', K, ".arst_n(TRST_n && rst_n)", ".arst_n(TRST_n)"),
    ('j_irs', H, "irs <= 5'b00001;", "irs <= 5'b00010;"),
    ('j_bypass', H, "bypass <= 1'b0;\n", "bypass <= 1'b1;\n"),
    ('j_highz', H, "assign highz  = ir == I_HIGHZ;", "assign highz  = 1'b0;"),
    ('j_extest', H, "assign extest = ir == I_EXTEST;", "assign extest = on_bsr;"),
    ('j_update', H, "if (st == UPD_DR && on_bsr) update <= bsr;", "if (on_bsr) update <= bsr;"),
    ('j_edge', H, "always_ff @(negedge tck)\n        tdo", "always_ff @(posedge tck)\n        tdo"),
    ('j_oe', H, "tdo_oe <= st == SH_DR || st == SH_IR;", "tdo_oe <= st == SH_DR || st == SH_IR || st == PAU_DR;"),
    ('j_id', K, "32'h0057_0003 : 32'h2056_0003", "32'h0056_0003 : 32'h2056_0003"),
    ('j_float', K, "assign on = !float_all;", "assign on = 1'b1;"),
    ('j_vcc', K, "VCC2HL_n = MODEL == 7 ? 1'b0 : 1'bz;", "VCC2HL_n = 1'b0;"),
]
names = sys.argv[1:]
bad = [m[0] for m in L if open(m[1]).read().count(m[2]) != 1]
if bad:
    print('not applicable', bad)
if 'CHECK' in os.environ:
    sys.exit()
if names:
    L = [m for m in L if m[0] in names]
SNAP = S + '/snap9'
shutil.rmtree(SNAP, ignore_errors=True)
for x in ('src', 'ucode', 'tb', 'spec'):
    shutil.copytree(x, SNAP + '/' + x)
W = int(os.environ.get('W', '4'))


def run(m):
    n, f, a, b = m
    d = f'{S}/mut9/{n}'
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(SNAP, d)
    p = f'{d}/{f}'
    s = open(p).read()
    if s.count(a) != 1:
        return n, 'NOT APPLICABLE %d' % s.count(a)
    open(p, 'w').write(s.replace(a, b))
    os.makedirs(d + '/work', exist_ok=True)

    def sh(c, t=900):
        return subprocess.run(c, shell=True, cwd=d, capture_output=True, text=True, timeout=t)

    def build(bench, out, more=''):
        return sh('OBJCACHE=ccache verilator --cc --exe --build -j 2 -O3 -Wno-fatal -Wno-lint -Wno-style %s -MAKEFLAGS "OPT_FAST=-O1 OBJCACHE=ccache" '
                  '-y src --Mdir work/%s --top-module tb_%s src/k6_pkg.sv tb/tb_%s.sv tb/%s.cpp > work/b.log 2>&1' % (more, out, bench, bench, bench)).returncode

    if f == U or f == E:
        r = sh('python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv')
        if r.returncode:
            return n, 'ASSEMBLER ' + r.stderr[-100:]
    res = ''
    tests = [('bist', 'bist', '--public-flat-rw', './work/bist/Vtb_bist 1 6')] if f == T or n == 'unchanged' else []
    tests += [('core', 'core', '', 'python3 tb/test_pins.py work/core/Vtb_core "model*" "clock.*" "init*" "smm*"')]
    tests += [('k6', 'k6_%d' % i, '--public-flat-rw -GMODEL=%d -o Vtb_k6' % i, './work/k6_%d/Vtb_k6 %d' % (i, i)) for i in (6, 7)]
    for bench, out, more, cmd in tests:
        if build(bench, out, more):
            res = 'BUILD'
            break
        try:
            r = sh(cmd)
        except subprocess.TimeoutExpired:
            res = out + ' timeout'
            break
        if r.returncode:
            o = [x for x in r.stdout.split('\n') if x.startswith(('wrong', 'rule ')) or 'expected' in x or '>' in x]
            res = '%s: %s' % (out, (o[0] if o else r.stderr[-100:] or r.stdout[-100:])[:120])
            break
    if n != 'unchanged':
        shutil.rmtree(d, ignore_errors=True)
    return n, res or 'MISSED'


with ThreadPoolExecutor(W) as ex:
    if not names or 'unchanged' in names:
        print(*run(L[0]), flush=True)
        L = L[1:]
    for r in as_completed([ex.submit(run, m) for m in L]):
        print(*r.result(), flush=True)
print('END')
