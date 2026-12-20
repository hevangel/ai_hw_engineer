#!/usr/bin/env python3
"""Independent checks and stimulus for the XC2064 RTL.

The reference behavior here is written from the Xilinx documents and the XACT design
files, not from the RTL:
  * bitstream framing: 1986 Design Handbook Fig. 13 / 1988 Data Book Fig. 19-20;
  * TEST1.RBT + TEST1.LCA: an XACT 5.1.0 bitstream and the XACT design that produced it
    (github.com/shirriff/xc2064, obsolete/test, commit 4d35c218);
  * CLB/IOB behavior: 1986 Design Handbook pp. 1-11..1-13 plus the ASSUMPTION ledger in
    spec/spec.md section 7 (A1-A7).

Sub-commands (all paths explicit):
  rbt2bits RBT OUT                 serial bit file (one line of 0/1) from an .RBT file
  bit2bits BIT OUT FRAMES_OUT      the same from an XACT .BIT file (header and frames as XACT wrote them)
  check-route ROUTE EXPECT         every interconnect sink label equals the reference label
  set-readback DEF MODE FRAMES OUT_BITS OUT_FRAMES   readback option command/once/never
  check-readback FRAMES OUT MODE   M1/RDATA sequences recorded by tb_top +TEST=readback
  stream DEF SEED OUT FRAMES_OUT [--drop-frame] [--devices N]
                                   synthetic random-frame bitstream(s) for protocol tests
  check-mem DUMP FRAMES            configuration memory dump equals the expected frames
  check-lca DUMP LCA DEF           RTL-decoded configuration vs the XACT .LCA design
  gen-vec DEF SEED DIR             random CLB/IOB configuration bitstream + stimulus + expect
  check-vec EXPECT ACTUAL          compare simulated outputs with the reference model
  check-nets ROUTE INDEX LCA DUMP  interconnect: every XACT net's sinks resolve to its driver
"""
import json
import random
import re
import sys

FRAMES, FB = 160, 71
NCFG = FRAMES * FB
IOB_PINS = ([*range(2, 10)] + [*range(11, 18)] + [*range(19, 25)] + [*range(27, 35)] +
            [*range(36, 44)] + [*range(46, 52)] + [*range(53, 60)] + [*range(61, 69)])
LEFT_PINS = set(range(11, 25))
# D7..D0/DIN, peripheral CS0/CS1/CS2/WRT and DOUT (PLCC-68).
CONFIG_INPUT_PINS = {41, 42, 48, 50, 51, 54, 56, 58, 59}
# Output-buffer ON bit stored inverted (spec ASSUMPTION A10).
ON_INV_PINS = {2, 4, 6, 8, 61, 63, 65, 67, *range(46, 60), 28, 30, 32, 34, 37, 39, 41, 43}


def iob_edge(pin):
    if 46 <= pin <= 59:
        return 1
    if 27 <= pin <= 43:
        return 2
    if 11 <= pin <= 24:
        return 3
    return 0


CLB_NAMES = [r + c for r in 'ABCDEFGH' for c in 'ABCDEFGH']

# ------------------------------------------------------------------ bitstream framing

def header(length):
    """8 dummy 1s, preamble code 0010, 24-bit length count MSB first, 4 dummy 1s."""
    return [1] * 8 + [0, 0, 1, 0] + [(length >> (23 - i)) & 1 for i in range(24)] + [1] * 4


def program(frames):
    """160 frames of start bit 0, 71 data bits, three stop bits, then a 4-bit postamble."""
    bits = []
    for f in frames:
        assert len(f) == FB
        bits += [0] + list(f) + [1, 1, 1]
    return bits + [1, 1, 1, 1]


def chain_stream(programs):
    """Length count = 40-bit header + program data + 1 per device; padded to at least LC+3 on a byte boundary."""
    body = [b for p in programs for b in program(p)]
    length = 40 + len(body) + len(programs)
    total = -(-(length + 3) // 8) * 8
    bits = header(length) + body
    return bits + [1] * (total - len(bits)), length


def rbt_serial(path):
    lines = [l.strip() for l in open(path, encoding='ascii', errors='replace')]
    data = [l for l in lines if l and set(l) <= {'0', '1'}]
    bits = [int(c) for l in data for c in l]
    frames = [[int(c) for c in l[1:72]] for l in data if len(l) == 75]
    assert len(frames) == FRAMES, len(frames)
    return bits, frames


def write_bits(path, bits):
    open(path, 'w').write(''.join(map(str, bits)) + '\n')


def write_frames(path, frames):
    open(path, 'w').write('\n'.join(''.join(map(str, f)) for f in frames) + '\n')


def read_frames(path):
    return [[int(c) for c in l.strip()] for l in open(path) if l.strip()]

# ------------------------------------------------------------------ RTL dump parsing

def read_dump(path):
    """TB dump: 'MEM <frame> <71 bits>', 'CLB <i> k=v ...', 'IOB <i> k=v ...', 'GLB k=v ...'."""
    mem, clb, iob, glb, meta = {}, {}, {}, {}, {}
    for line in open(path):
        p = line.split()
        if not p:
            continue
        if p[0] == 'MEM':
            mem[int(p[1])] = [int(c) for c in p[2]]
        elif p[0] in ('CLB', 'IOB'):
            kv = {k: int(v, 16) for k, v in (x.split('=') for x in p[2:])}
            (clb if p[0] == 'CLB' else iob)[int(p[1])] = kv
        elif p[0] == 'GLB':
            glb = {k: int(v, 16) for k, v in (x.split('=') for x in p[1:])}
        elif p[0] == 'META':
            meta.update({k: int(v) for k, v in (x.split('=') for x in p[1:])})
    return mem, clb, iob, glb, meta

# ------------------------------------------------------------------ CLB reference model

def clb_funcs(c, a, b, cc, d, q):
    """F, G (after Base FG / merge) and the raw table outputs, per spec section 6/7."""
    def var3(in1a, in2b, in3c, in3d):
        i1 = a if in1a else b
        i2 = b if in2b else cc
        i3 = cc if in3c else (d if in3d else q)
        return i1 | (i2 << 1) | (i3 << 2)
    lf = (c['lut_f'] >> var3(c['f_in1_a'], c['f_in2_b'], c['f_in3_c'], c['f_in3_d'])) & 1
    lg = (c['lut_g'] >> var3(c['g_in1_a'], c['g_in2_b'], c['g_in3_c'], c['g_in3_d'])) & 1
    m = lf if b else lg                            # A2: B = 1 selects F
    if c['sep_fg']:
        return lf, lg, lf, lg
    return m, m, lf, lg


def clb_eff(c, cc, k, g):
    if not c['clk_en']:
        return c['latch']                          # A5
    is_g = (not c['clk_sel_c']) and c['k_mux'] == 0
    src = cc if c['clk_sel_c'] else (g if is_g else k)
    return src ^ c['clk_inv'] ^ int(is_g)          # A3


def clb_step(c, inp, old_inp, q, prev_eff):
    """Settle one CLB after an input change. Returns (q, eff, x, y, race) where race marks a
    step whose result would depend on unspecified timing (clock and data change together,
    or a loop that does not settle)."""
    a, b, cc, d, k = inp
    f_old, _, _, _ = clb_funcs(c, *old_inp[:4], q)
    race = False
    captured = False
    effs = []
    for _ in range(8):
        f, g, _, _ = clb_funcs(c, a, b, cc, d, q)
        eff = clb_eff(c, cc, k, g)
        effs.append(eff)
        s = c['set_en'] and (f if c['set_sel_f'] else a)
        r = c['res_en'] and (g if c['res_sel_g'] else d)
        if r:
            qn = 0
        elif s:
            qn = 1
        elif c['latch']:
            qn = f if eff == 0 else q
        elif eff == 1 and prev_eff == 0 and not captured:
            captured = True
            if f != f_old:
                race = True
            qn = f_old
        else:
            qn = q
        if qn == q:
            break
        q = qn
    else:
        race = True
    f, g, _, _ = clb_funcs(c, a, b, cc, d, q)
    if len(set(effs)) > 1 or clb_eff(c, cc, k, g) != eff:
        race = True                                # clock glitches through the new Q
    x = g if c['x_sel_g'] else (f if c['x_sel_f'] else q)
    y = g if c['y_sel_g'] else (f if c['y_sel_f'] else q)
    return q, clb_eff(c, cc, k, g), x, y, race

# ------------------------------------------------------------------ def-file encoder

def load_def(path):
    by = {}
    for line in open(path, encoding='ascii', errors='replace'):
        m = re.match(r'Bit:\s+([0-9A-Fa-f]+)\s+(.*?)\s*$', line)
        if m:
            by.setdefault(m.group(2), []).append(int(m.group(1), 16))
    return {k: v[0] for k, v in by.items() if len(v) == 1}


class Encoder:
    """Writes field values at def-file positions with the spec section 6 polarities.
    Unlisted bits stay 1 (interconnect off)."""
    def __init__(self, lab):
        self.lab = lab
        self.raw = [1] * NCFG

    def put(self, label, value, active_low_in_raw=True):
        self.raw[self.lab[label]] = (1 - value) if active_low_in_raw else value

    def clb(self, t, c):
        p = f'CLB {t} '
        for k in range(8):
            self.put(p + f'Logic Table: 1 Bit: {k}', (c['lut_f'] >> k) & 1)
            self.put(p + f'Logic Table: 2 Bit: {k}', (c['lut_g'] >> k) & 1)
        self.put(p + 'Logic Table: 1 Mux A/B', c['f_in1_a'])
        self.put(p + 'Logic Table: 1 Mux B/C', c['f_in2_b'])
        self.put(p + 'Logic Table: 1 Mux C/D/Q Bit: 0', c['f_in3_c'])
        self.put(p + 'Logic Table: 1 Mux C/D/Q Bit: 1', c['f_in3_d'])
        self.put(p + 'Logic Table: 2 Mux A/B', c['g_in1_a'])
        self.put(p + 'Logic Table: 2 Mux B/C', c['g_in2_b'])
        self.put(p + 'Logic Table: 2 Mux C/D/Q Bit: 0', c['g_in3_c'])
        self.put(p + 'Logic Table: 2 Mux C/D/Q Bit: 1', c['g_in3_d'])
        self.put(p + 'BASE FG', c['sep_fg'])
        self.put(p + 'Select Latch/FF', c['latch'])
        self.put(p + 'CLK enable', c['clk_en'])
        self.put(f'CLB {t}', c['clk_sel_c'])
        self.put(p + 'CLK Invert', c['clk_inv'])
        self.put(f'CLB {t}.K MuxBit: 0', c['k_mux'] & 1)
        self.put(f'CLB {t}.K MuxBit: 1', (c['k_mux'] >> 1) & 1)
        self.put(p + 'Set-Enable', c['set_en'], active_low_in_raw=False)
        self.put(p + 'Set A/F', c['set_sel_f'])
        self.put(p + 'Reset-Enable', c['res_en'])
        self.put(p + 'Reset D/G', c['res_sel_g'])
        self.put(f'CLB {t}.X G', c['x_sel_g'])
        self.put(f'CLB {t}.X F/M or Q', c['x_sel_f'])
        self.put(f'CLB {t}.Y G', c['y_sel_g'])
        self.put(f'CLB {t}.Y F/M or Q', c['y_sel_f'])

    def iob(self, pin, c):
        p = f'IOB P{pin}'
        b0 = self.lab[f'{p}.T MuxBit: 0'] if f'{p}.T MuxBit: 0' in self.lab else self.lab[p]
        tri_raw = c['tri_ctl'] if pin not in LEFT_PINS else 1 - c['tri_ctl']
        self.raw[b0] = tri_raw
        on_raw = c['buf_on'] ^ int(pin in ON_INV_PINS)
        self.raw[self.lab[f'{p}.T MuxBit: 1']] = on_raw if not c['tri_ctl'] else 1
        self.raw[self.lab[f'{p}.T MuxBit: 2']] = 1
        self.raw[self.lab[f'{p}.I PAD/Latched']] = c['in_reg']

    def frames(self):
        return [self.raw[f * FB:(f + 1) * FB] for f in range(FRAMES)]

# ------------------------------------------------------------------ LCA parsing / check

def parse_lca(path):
    blocks, cur = {}, None
    for line in open(path, encoding='ascii', errors='replace'):
        line = line.strip()
        m = re.match(r'Editblk (\S+)', line)
        if m:
            cur = {'name': m.group(1), 'base': None, 'cfg': {}, 'eq': {}}
            blocks[cur['name']] = cur
            continue
        if cur is None:
            continue
        if line.startswith('Base '):
            cur['base'] = line.split()[1]
        elif line.startswith('Config'):
            for item in line.split()[1:]:
                key, _, val = item.partition(':')
                cur['cfg'][key] = val
        elif line.startswith('Equate'):
            lhs, rhs = line[len('Equate'):].split('=', 1)
            cur['eq'][lhs.strip()] = rhs.strip()
        elif line == 'Endblk':
            cur = None
    return blocks


def eval_eq(expr, env):
    """XACT equation: ~ not, * and, @ xor, + or (binding tightest to loosest)."""
    toks = re.findall(r'[A-Z]|[~*@+()]', expr)
    pos = [0]

    def peek():
        return toks[pos[0]] if pos[0] < len(toks) else None

    def take():
        pos[0] += 1
        return toks[pos[0] - 1]

    def atom():
        t = take()
        if t == '~':
            return 1 - atom()
        if t == '(':
            v = orx()
            assert take() == ')'
            return v
        return env[t]

    def andx():
        v = atom()
        while peek() == '*':
            take()
            v &= atom()
        return v

    def xorx():
        v = andx()
        while peek() == '@':
            take()
            v ^= andx()
        return v

    def orx():
        v = xorx()
        while peek() == '+':
            take()
            v |= xorx()
        return v

    v = orx()
    assert pos[0] == len(toks), expr
    return v


def check_lca(dump, lca_path, def_path):
    _, clb, iob, glb, _ = read_dump(dump)
    blocks = parse_lca(lca_path)
    errors, checks = [], 0
    combos = [(a, b, c, d, q) for a in (0, 1) for b in (0, 1) for c in (0, 1)
              for d in (0, 1) for q in (0, 1)]

    def expect(cond, msg):
        nonlocal checks
        checks += 1
        if not cond:
            errors.append(msg)

    for idx, t in enumerate(CLB_NAMES):
        c = clb[idx]
        blk = blocks.get(t)
        if blk is None:
            expect(c['clk_en'] == 0 and c['set_en'] == 0 and c['res_en'] == 0,
                   f'{t}: unused CLB has storage controls enabled')
            continue
        cfg, base = blk['cfg'], blk['base']
        expect(c['sep_fg'] == (base == 'FG'), f'{t}: Base {base} vs sep_fg={c["sep_fg"]}')
        for fn in ('F', 'G'):
            if fn not in blk['eq']:
                continue
            for a, b, cc, d, q in combos:
                env = dict(A=a, B=b, C=cc, D=d, Q=q)
                want = eval_eq(blk['eq'][fn], env)
                fo, go, lf, lg = clb_funcs(c, a, b, cc, d, q)
                if base == 'FGM':
                    got = lf if fn == 'F' else lg
                else:
                    got = fo if fn == 'F' else go
                expect(got == want, f'{t}: {fn}={blk["eq"][fn]} differs at A{a}B{b}C{cc}D{d}Q{q}')
        q_mode, clk = cfg.get('Q', ''), cfg.get('CLK', '')
        if q_mode == '' and clk == '':
            expect(c['clk_en'] == 0, f'{t}: unused storage clock enabled')
        else:
            expect(c['clk_en'] == 1, f'{t}: clock not enabled')
            expect(c['latch'] == (q_mode == 'LATCH'), f'{t}: Q:{q_mode} vs latch={c["latch"]}')
            is_g = (not c['clk_sel_c']) and c['k_mux'] == 0
            src = 'C' if c['clk_sel_c'] else ('G' if is_g else 'K')
            inv = c['clk_inv'] ^ int(is_g)
            neg = inv == 1 if q_mode == 'FF' else inv == 0
            got = src + (':NOT' if neg else '')
            expect(got == clk, f'{t}: CLK:{clk} decoded as {got}')
        sset = cfg.get('SET', '')
        got = '' if not c['set_en'] else ('F' if c['set_sel_f'] else 'A')
        expect(got == sset, f'{t}: SET:{sset} decoded as {got}')
        rres = cfg.get('RES', '')
        got = '' if not c['res_en'] else ('G' if c['res_sel_g'] else 'D')
        expect(got == rres, f'{t}: RES:{rres} decoded as {got}')
        for out in ('X', 'Y'):
            want = cfg.get(out, '') or 'Q'
            sg, sf = c[out.lower() + '_sel_g'], c[out.lower() + '_sel_f']
            got = 'G' if sg else ('F' if sf else 'Q')
            # In Base F the merged output is called F, in Base FGM it is called M; both the
            # F and G output selections then carry it.
            merged_name = {'F': 'F', 'FGM': 'M'}.get(base)
            ok = got in ('F', 'G') if want == merged_name else got == want
            expect(ok, f'{t}: {out}:{want} decoded as {got}')
    for idx, pin in enumerate(IOB_PINS):
        c = iob[idx]
        blk = blocks.get(f'P{pin}')
        i_mode = blk['cfg'].get('I', '') if blk else ''
        buf = blk['cfg'].get('BUF', '') if blk else ''
        if i_mode:
            expect(c['in_reg'] == (i_mode == 'Q'), f'P{pin}: I:{i_mode} vs in_reg={c["in_reg"]}')
        got = 'TRI' if c['tri_ctl'] else ('ON' if c['buf_on'] else '')
        expect(got == buf, f'P{pin}: BUF:{buf} decoded as {got}')
    return checks, errors

# ------------------------------------------------------------------ random vectors

CLB_KEYS = ['lut_f', 'lut_g', 'f_in1_a', 'f_in2_b', 'f_in3_c', 'f_in3_d', 'g_in1_a', 'g_in2_b',
            'g_in3_c', 'g_in3_d', 'sep_fg', 'latch', 'clk_en', 'clk_sel_c', 'clk_inv', 'k_mux',
            'set_en', 'set_sel_f', 'res_en', 'res_sel_g', 'x_sel_g', 'x_sel_f', 'y_sel_g',
            'y_sel_f']


def random_clb(rng):
    c = {k: rng.randint(0, 1) for k in CLB_KEYS}
    c['lut_f'] = rng.randrange(256)
    c['lut_g'] = rng.randrange(256)
    c['k_mux'] = rng.choice([0, 0, 1, 2, 3])
    # Only encodings that XACT produces: no C-and-D third variable, no G-and-F/Q output.
    if c['f_in3_c']:
        c['f_in3_d'] = 0
    if c['g_in3_c']:
        c['g_in3_d'] = 0
    if c['x_sel_g']:
        c['x_sel_f'] = 0
    if c['y_sel_g']:
        c['y_sel_f'] = 0
    # Keep set/reset rarer so that storage behavior stays observable.
    c['set_en'] &= rng.random() < 0.4
    c['res_en'] &= rng.random() < 0.4
    c['set_en'], c['res_en'] = int(c['set_en']), int(c['res_en'])
    # Exclude configurations that can form a ring oscillator through Q (real silicon would
    # oscillate as well; a zero-delay simulation cannot settle): a transparent latch, a
    # clock derived from G, or both set and reset driven while F or G reads Q.
    g_clock = c['clk_en'] and not c['clk_sel_c'] and c['k_mux'] == 0
    if c['latch'] or g_clock or (c['set_en'] and c['res_en']):
        if not (c['f_in3_c'] or c['f_in3_d']):
            c['f_in3_d'] = 1
        if not (c['g_in3_c'] or c['g_in3_d']):
            c['g_in3_d'] = 1
    return c


def gen_vec(def_path, seed, outdir, steps=600):
    rng = random.Random(seed)
    lab = load_def(def_path)
    enc = Encoder(lab)
    clbs = [random_clb(rng) for _ in range(64)]
    iobs = [{'in_reg': rng.randint(0, 1), 'tri_ctl': rng.randint(0, 1), 'buf_on': rng.randint(0, 1)}
            for _ in IOB_PINS]
    for t, c in zip(CLB_NAMES, clbs):
        enc.clb(t, c)
    for pin, c in zip(IOB_PINS, iobs):
        enc.iob(pin, c)
    frames = enc.frames()
    bits, _ = chain_stream([frames])
    write_bits(f'{outdir}/vec.bits', bits)
    write_frames(f'{outdir}/vec.frames', frames)
    json.dump({'clb': clbs, 'iob': iobs}, open(f'{outdir}/vec_cfg.json', 'w'))

    # State after configuration: storage released from reset with all inputs 0 and the I/O
    # clocks 0; a transparent latch or an active set then settles immediately.
    inp = [[0, 0, 0, 0, 0] for _ in range(64)]
    q = [0] * 64
    eff = [clb_eff(c, 0, 0, clb_funcs(c, 0, 0, 0, 0, 0)[1]) for c in clbs]
    for n, c in enumerate(clbs):
        q[n], eff[n] = clb_step(c, inp[n], inp[n], 0, eff[n])[:2]
    ext = [0] * 58
    o = [0] * 58
    ts = [0] * 58
    ioclk = [0] * 4
    iq = [0] * 58
    stim, expect = [], []
    tainted = set()
    for step in range(steps):
        new_inp = [list(v) for v in inp]
        results = []
        for n, c in enumerate(clbs):
            # Flip one input; prefer a flip whose outcome does not hinge on a clock/data race.
            for _ in range(8):
                cand = list(inp[n])
                cand[rng.randrange(5)] ^= 1
                r = clb_step(c, cand, inp[n], q[n], eff[n])
                if not r[4]:
                    break
            else:
                cand, r = list(inp[n]), clb_step(c, inp[n], inp[n], q[n], eff[n])
            new_inp[n] = cand
            results.append(r)
        inp = new_inp
        valid = 0
        xs = ys = qs = 0
        for n, (qq, ee, x, y, race) in enumerate(results):
            q[n], eff[n] = qq, ee
            if race:
                tainted.add(n)                     # state no longer predictable
            if n not in tainted:
                valid |= 1 << n
            xs |= x << n
            ys |= y << n
            qs |= qq << n
        # IOBs: either one edge clock toggles, or pads/O/TS change.
        if rng.random() < 0.3:
            e = rng.randrange(4)
            ioclk[e] ^= 1
            if ioclk[e]:
                for n, pin in enumerate(IOB_PINS):
                    if iob_edge(pin) == e:
                        iq[n] = pad_level(iobs[n], ext[n], o[n], ts[n])
        else:
            for n in range(58):
                if rng.random() < 0.3:
                    ext[n] ^= 1
                if rng.random() < 0.3:
                    o[n] ^= 1
                if rng.random() < 0.2:
                    ts[n] ^= 1
        ii = oe = po = 0
        for n in range(58):
            lvl = pad_level(iobs[n], ext[n], o[n], ts[n])
            i_val = iq[n] if iobs[n]['in_reg'] else lvl
            drv = ts[n] == 0 if iobs[n]['tri_ctl'] else iobs[n]['buf_on']
            ii |= i_val << n
            oe |= int(drv) << n
            po |= (o[n] & int(drv)) << n
        pack = lambda col: sum(inp[n][col] << n for n in range(64))
        stim.append([pack(0), pack(1), pack(2), pack(3), pack(4),
                     sum(ext[n] << n for n in range(58)), sum(o[n] << n for n in range(58)),
                     sum(ts[n] << n for n in range(58)), sum(ioclk[e] << e for e in range(4))])
        expect.append([valid, xs, ys, qs, ii, oe, po])
    with open(f'{outdir}/vec.stim', 'w') as fh:
        for s in stim:
            fh.write(' '.join(f'{v:x}' for v in s) + '\n')
    with open(f'{outdir}/vec.expect', 'w') as fh:
        for e in expect:
            fh.write(' '.join(f'{v:x}' for v in e) + '\n')
    print(f'gen-vec: seed {seed}, {steps} steps')


def pad_level(c, ext, o, ts):
    drv = (ts == 0) if c['tri_ctl'] else c['buf_on']
    return o if drv else ext


def check_vec(expect_path, actual_path):
    exp = [list(map(lambda v: int(v, 16), l.split())) for l in open(expect_path) if l.strip()]
    act = [list(map(lambda v: int(v, 16), l.split())) for l in open(actual_path) if l.strip()]
    if len(exp) != len(act):
        return 0, 0, [f'step count {len(act)} != {len(exp)}']
    errors, compared, skipped = [], 0, 0
    names = ['x', 'y', 'q', 'iob_i', 'pad_oe', 'pad_out']
    q_toggles = sum(bin(exp[i][3] ^ exp[i - 1][3]).count('1') for i in range(1, len(exp)))
    i_toggles = sum(bin(exp[i][4] ^ exp[i - 1][4]).count('1') for i in range(1, len(exp)))
    print(f'check-vec: expected activity: {q_toggles} CLB storage transitions, '
          f'{i_toggles} IOB input transitions')
    for step, (e, a) in enumerate(zip(exp, act)):
        valid = e[0]
        skipped += 64 - bin(valid).count('1')
        for k in range(3):
            diff = (e[1 + k] ^ a[k]) & valid
            compared += bin(valid).count('1')
            if diff:
                errors.append(f'step {step}: CLB {names[k]} mismatch mask {diff:016x}')
        for k in range(3, 6):
            compared += 58
            if e[1 + k] != a[k]:
                errors.append(f'step {step}: {names[k]} {a[k]:015x} != {e[1 + k]:015x}')
    return compared, skipped, errors


def bit_serial(path):
    """XACT .BIT: bytes MSB first, 40-bit header, 160 frames of 75 bits, then fill. The header
    and frames are used as XACT wrote them; the fill is replaced by 1s up to the length count
    plus three clocks."""
    bits = [int(c) for byte in open(path, 'rb').read() for c in format(byte, '08b')]
    if bits[:12] != [1] * 8 + [0, 0, 1, 0] or bits[36:40] != [1] * 4:
        raise ValueError('%s: not an XC2064 bitstream header' % path)
    length = int(''.join(map(str, bits[12:36])), 2)
    body = bits[40:40 + FRAMES * 75]
    frames = []
    for f in range(FRAMES):
        fr = body[f * 75:(f + 1) * 75]
        if fr[0] != 0 or fr[72:] != [1, 1, 1]:
            raise ValueError('%s: frame %d framing' % (path, f))
        frames.append(fr[1:72])
    serial = bits[:40] + body
    serial += [1] * max(8, length + 3 - len(serial))
    return serial, frames


def check_route(route_path, expect_path):
    def load(p):
        return {int(x[1]): int(x[2]) for x in (l.split() for l in open(p)) if x and x[0] == 'SINK'}
    got, want = load(route_path), load(expect_path)
    bad = [k for k in want if got.get(k) != want[k]]
    driven = sum(1 for v in want.values() if v != 255)
    return len(want), driven, bad, got, want

def readback_stream(frames):
    """Expected M1/RDATA after each rising CCLK edge following the trigger (spec A16): the
    dummy clock (pin unchanged, 1), two dummy bits (1), then per frame 71 stored bits (the
    complement of the programming bits), a 0 stop bit and, except after the last frame, a 1
    start bit; afterwards the pin is not driven (z)."""
    seq = ['1', '1', '1']
    for f, fr in enumerate(frames):
        seq += ['1' if b == 0 else '0' for b in fr]
        seq.append('0')
        if f != len(frames) - 1:
            seq.append('1')
    return ''.join(seq)


def set_readback(def_path, mode, frames):
    lab = load_def(def_path)
    raw = [b for fr in frames for b in fr]
    su = lab['Other Single/Unlimited FPGA readback if readback enabled']
    ed = lab['Other FPGA readback Enabled/Disable']
    # ASSUMPTION A20 (spec section 7): encoding assumed from def-file labels; shared with gen_cfg_map.py.
    raw[su], raw[ed] = {'command': (0, 0), 'once': (1, 0), 'never': (1, 1)}[mode]
    return [raw[f * FB:(f + 1) * FB] for f in range(FRAMES)]

# ------------------------------------------------------------------ interconnect vs XACT nets

def check_nets(route_path, index_path, lca_path, dump_path):
    """Every Addnet of the XACT design names one driver pin (CLB X/Y or pad input I) and sink pins
    (CLB A-D/K, pad O/T). The interconnect resolved by the RTL must give each sink the label of
    the net's driver, and no sink outside the net may carry that label. Pad T pins whose output
    buffer is always on or off are not routed by the T multiplexer (XACT lists them anyway) and
    are reported separately; nets without a driver pin are skipped."""
    index = json.load(open(index_path))
    drv = index['drivers']
    sink_no = {n: i for i, n in enumerate(index['sinks'])}
    label = {}
    for line in open(route_path):
        p = line.split()
        if p and p[0] == 'SINK':
            label[int(p[1])] = int(p[2])
    nets, routed = {}, set()
    for line in open(lca_path, encoding='ascii', errors='replace'):
        p = line.split()
        if p and p[0] == 'Addnet':
            nets[p[1]] = p[2:]
        if p and p[0] == 'NProgram':
            routed.update((p[1], e) for e in p[2:])
    iob_cfg = read_dump(dump_path)[2]
    not_tri = {'P%d.T' % pin for n, pin in enumerate(IOB_PINS) if not iob_cfg[n]['tri_ctl']}
    checks, errors, notes = 0, [], []
    owned = {}
    for net, pins in nets.items():
        drivers = [x for x in pins if x in drv]
        sinks = [x for x in pins if x not in drv]
        if len(drivers) != 1:
            notes.append('net %s: %d driver pins, skipped' % (net, len(drivers)))
            continue
        # XACT routed a net only if its programmed elements reach the driver pin.
        if sinks and not any(n == net and drivers[0] in e for n, e in routed):
            notes.append('net %s: driver %s not reached by XACT routing (unrouted), skipped'
                         % (net, drivers[0]))
            continue
        d = drv[drivers[0]]
        owned[d] = net
        for x in sinks:
            name = x if not re.fullmatch(r'P\d+\.K', x) else None
            if name not in sink_no:
                notes.append('net %s: pin %s is not an interconnect sink' % (net, x))
                continue
            if name in not_tri:
                notes.append('net %s: %s ignored, output buffer always on/off' % (net, x))
                continue
            checks += 1
            got = label.get(sink_no[name])
            if got != d:
                errors.append('net %s: sink %s resolves to label %s, driver %s is %d' %
                              (net, x, got, drivers[0], d))
    # Nets kept separate: a sink the design uses (listed in some net) must not carry the driver
    # of another net (checked above). Unused sinks keep the multiplexer code XACT leaves in them,
    # which may load a routed line; they are counted, not judged.
    used = {x for pins in nets.values() for x in pins}
    loads = sorted(name for name, i in sink_no.items()
                   if label.get(i) in owned and name not in used)
    notes.append('%d unused sinks load a routed net through their default code' % len(loads))
    return checks, errors, notes


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == 'rbt2bits':
        bits, frames = rbt_serial(args[0])
        write_bits(args[1], bits)
        if len(args) > 2:
            write_frames(args[2], frames)
        print(f'rbt2bits: {len(bits)} bits')
    elif cmd == 'stream':
        def_path, seed, out, frames_out = args[0], int(args[1]), args[2], args[3]
        devices = int(args[args.index('--devices') + 1]) if '--devices' in args else 1
        rng = random.Random(seed)
        lab = load_def(def_path)
        progs = []
        for _ in range(devices):
            # Random interconnect bits; CLB/IOB fields from the constrained generator.
            enc = Encoder(lab)
            enc.raw = [rng.randint(0, 1) for _ in range(NCFG)]
            for t in CLB_NAMES:
                enc.clb(t, random_clb(rng))
            for pin in IOB_PINS:
                c = {k: rng.randint(0, 1) for k in ('in_reg', 'tri_ctl', 'buf_on')}
                if pin in CONFIG_INPUT_PINS:
                    # The I/O becomes active one clock before DONE; a design must not drive
                    # pins that still carry configuration inputs (1986 Handbook p. 1-20).
                    c['tri_ctl'] = c['buf_on'] = 0
                enc.iob(pin, c)
            progs.append(enc.frames())
        bits, length = chain_stream(progs)
        if '--drop-frame' in args:                  # remove the last frame of device 0
            cut = 40 + (FRAMES - 1) * 75
            bits = bits[:cut] + bits[cut + 75:] + [1] * 75
        write_bits(out, bits)
        for d, p in enumerate(progs):
            write_frames(frames_out if d == 0 else f'{frames_out}.{d}', p)
        print(f'stream: {devices} device(s), length count {length}, {len(bits)} bits')
    elif cmd == 'check-mem':
        mem = read_dump(args[0])[0]
        want = read_frames(args[1])
        bad = [f for f in range(FRAMES) if mem.get(f) != want[f]]
        print(f'check-mem: {FRAMES - len(bad)}/{FRAMES} frames match')
        if bad:
            sys.exit(f'FAIL check-mem: frames {bad[:10]} differ')
    elif cmd == 'check-lca':
        checks, errors = check_lca(args[0], args[1], args[2])
        for e in errors:
            print('  ' + e)
        print(f'check-lca: {checks - len(errors)}/{checks} checks agree with the XACT LCA')
        if errors:
            sys.exit('FAIL check-lca')
    elif cmd == 'gen-vec':
        gen_vec(args[0], int(args[1]), args[2])
    elif cmd == 'check-vec':
        compared, skipped, errors = check_vec(args[0], args[1])
        for e in errors[:20]:
            print('  ' + e)
        print(f'check-vec: {compared} signal comparisons, {skipped} CLB-steps excluded as races, '
              f'{len(errors)} mismatching steps')
        if errors or compared == 0:
            sys.exit('FAIL check-vec')
    elif cmd == 'bit2bits':
        bits, frames = bit_serial(args[0])
        write_bits(args[1], bits)
        write_frames(args[2], frames)
        print(f'bit2bits: {len(bits)} bits, length count {int("".join(map(str, bits[12:36])), 2)}')
    elif cmd == 'check-route':
        n, driven, bad, got, want = check_route(args[0], args[1])
        for k in bad[:20]:
            print(f'  sink {k}: label {got.get(k)} expected {want[k]}')
        print(f'check-route: {n - len(bad)}/{n} sinks agree ({driven} driven in the reference)')
        if bad or n == 0:
            sys.exit('FAIL check-route')
    elif cmd == 'set-readback':
        frames = set_readback(args[0], args[1], read_frames(args[2]))
        bits, _ = chain_stream([frames])
        write_bits(args[3], bits)
        write_frames(args[4], frames)
    elif cmd == 'check-readback':
        frames, mode = read_frames(args[0]), args[2]
        got = [l.strip() for l in open(args[1]) if l.strip()]
        want = readback_stream(frames)
        errors = []
        for r, line in enumerate(got):
            if mode == 'never' or (mode == 'once' and r > 0):
                exp = 'z' * len(line)              # request ignored: RDATA never driven
            else:
                exp = (want + 'z' * len(line))[:len(line)]
            if line != exp:
                k = next(i for i in range(len(exp)) if line[i] != exp[i])
                errors.append(f'request {r}: first difference at CCLK {k + 1}: got {line[k:k + 12]} expected {exp[k:k + 12]}')
        for e in errors:
            print('  ' + e)
        n = sum(len(l) for l in got)
        print(f'check-readback ({mode}): {len(got)} requests, {n} RDATA samples, '
              f'{len(want)}-bit readback sequence, {len(errors)} mismatching requests')
        if errors or not got:
            sys.exit('FAIL check-readback')
    elif cmd == 'check-nets':
        checks, errors, notes = check_nets(args[0], args[1], args[2], args[3])
        for n in notes:
            print('  note: ' + n)
        for e in errors:
            print('  ' + e)
        print(f'check-nets: {checks - len(errors)}/{checks} sink checks agree with the XACT nets')
        if errors or checks == 0:
            sys.exit('FAIL check-nets')
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main()
