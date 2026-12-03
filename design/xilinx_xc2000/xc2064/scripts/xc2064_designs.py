#!/usr/bin/env python3
"""Pin-level test designs for the complete XC2064 (configuration + blocks + interconnect).

Each design is placed and routed here on the routing graph exported by export_graph.py,
encoded into a bitstream (CLB/IOB fields: xc2064_oracle.Encoder; interconnect: the bits of the
connections used), loaded through the pins by tb_top (+TEST=pinvec) and driven pin by pin.
A behavioral model of the *intended* logic (written here, not derived from the RTL or the
bits) predicts every observed output pad.

Designs:
  logic    6 CLBs, each a random 4-input function (Base F) of four input pads, X to an output pad
  counter  3-bit binary counter, clock P9 -> GCLK buffer -> K, outputs on pads, RESET pin clears
  shift    4-stage shift register, clock P43 -> ACLK buffer -> vertical long.2 -> K
  iob      tri-state output (O and TS from pads) and a latched pad input clocked by its edge clock

Usage: xc2064_designs.py NAME GRAPH.json DEF.txt SEED OUTDIR
       xc2064_designs.py check EXPECT OUT
Writes OUTDIR/NAME.bits, .frames, .stim, .expect, .txt (placement and routing summary).
"""
import collections
import json
import random
import sys

import xc2064_oracle as o

ALL_PINS = range(1, 69)
# User I/O avoided: DIN/DOUT/M2 (still driven or observed around configuration).
AVOID = {27, 58, 59}


class Router:
    def __init__(self, graph, raw):
        self.raw = raw
        self.adj = collections.defaultdict(list)
        for i, (a, b, bits, d) in enumerate(graph['edges']):
            self.adj[a].append((b, bits))
            if d == 'both':
                self.adj[b].append((a, bits))
        self.mux = {s: (bits, {src: c for c, src in srcs}) for s, bits, srcs in graph['muxes']}
        self.owner = {}
        self.log = []

    def set_code(self, sink, code):
        bits, _ = self.mux[sink]
        for n, b in enumerate(bits):
            self.raw[b] = (code >> n) & 1

    def route(self, net, driver, sinks):
        """Connect driver to every sink (multiplexer); returns False if a sink is unreachable."""
        tree = {driver}
        self.owner[driver] = net
        for sink in sinks:
            _, cand = self.mux[sink]
            hit = next((n for n in tree if n in cand), None)
            if hit is None:
                prev = {n: None for n in tree}
                queue = collections.deque(tree)
                while queue and hit is None:
                    n = queue.popleft()
                    for m, bits in self.adj.get(n, ()):
                        if m in prev or self.owner.get(m, net) != net:
                            continue
                        prev[m] = (n, bits)
                        if m in cand:
                            hit = m
                            break
                        queue.append(m)
                if hit is None:
                    return False
                n = hit
                while prev[n] is not None:
                    p, bits = prev[n]
                    for b in bits:
                        self.raw[b] = 0
                    self.owner[n] = net
                    tree.add(n)
                    n = p
            self.set_code(sink, cand[hit])
            self.log.append('%s: %s -> %s via %s' % (net, driver, sink, hit))
        return True


def off_clb():
    c = {k: 0 for k in o.CLB_KEYS}
    c['sep_fg'] = 1
    return c


def base(lab):
    enc = o.Encoder(lab)
    for t in o.CLB_NAMES:
        enc.clb(t, off_clb())
    for pin in o.IOB_PINS:
        enc.iob(pin, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 0})
    return enc


def free_pads(rng, n, used):
    pads = [p for p in o.IOB_PINS if p not in AVOID and p not in used]
    rng.shuffle(pads)
    sel = pads[:n]
    used.update(sel)
    return sel


def lut4(f):
    """Base F table halves: B selects; LF(A, C, D) for B = 1, LG(A, C, D) for B = 0."""
    lf = lg = 0
    for i in range(8):
        a, c, d = i & 1, (i >> 1) & 1, (i >> 2) & 1
        lf |= f(a, 1, c, d) << i
        lg |= f(a, 0, c, d) << i
    return lf, lg


def design_logic(rng, enc, rt):
    used, steps, outs, ins = set(), [], [], []
    clbs = rng.sample(o.CLB_NAMES, 6)
    funcs = {}
    for t in clbs:
        table = rng.randrange(1 << 16)
        f = (lambda tb: lambda a, b, c, d: (tb >> (a | b << 1 | c << 2 | d << 3)) & 1)(table)
        lf, lg = lut4(f)
        c = off_clb()
        c.update(lut_f=lf, lut_g=lg, f_in1_a=1, f_in2_b=0, f_in3_d=1, g_in1_a=1, g_in2_b=0, g_in3_d=1,
                 sep_fg=0, x_sel_f=1)
        enc.clb(t, c)
        funcs[t] = f
    pads_in = free_pads(rng, 10, used)
    wiring = {t: [rng.choice(pads_in) for _ in 'ABCD'] for t in clbs}
    for p in pads_in:
        sinks = ['%s.%s' % (t, pin) for t in clbs for pin, q in zip('ABCD', wiring[t]) if q == p]
        if sinks and not rt.route('in%d' % p, 'P%d.I' % p, sinks):
            return None
    out_pad = dict(zip(clbs, free_pads(rng, 6, used)))
    for t in clbs:
        p = out_pad[t]
        enc.iob(p, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 1})
        if not rt.route('x' + t, t + '.X', ['P%d.O' % p]):
            return None
    ins = pads_in
    for _ in range(300):
        v = {p: rng.randint(0, 1) for p in ins}
        exp = {out_pad[t]: funcs[t](*(v[q] for q in wiring[t])) for t in clbs}
        steps.append((v, exp))
    return ins, steps, 'clbs %s inputs %s outputs %s' % (clbs, ins, out_pad)


def counter_clb(enc, t, kind):
    """kind 0: Q' = ~Q; 1: Q ^ A; 2: Q ^ (A & C). FF on rising K, X = Q."""
    lf = 0
    for i in range(8):
        a, c, q = i & 1, (i >> 1) & 1, (i >> 2) & 1
        nxt = (1 - q) if kind == 0 else (q ^ a if kind == 1 else q ^ (a & c))
        lf |= nxt << i
    c = off_clb()
    c.update(lut_f=lf, f_in1_a=1, f_in2_b=0, sep_fg=1, clk_en=1, x_sel_f=0, x_sel_g=0)
    return c


def design_counter(rng, enc, rt, clock='GCLK'):
    used = {9 if clock == 'GCLK' else 43}
    clbs = rng.sample([t for t in o.CLB_NAMES], 3)
    for k, t in enumerate(clbs):
        c = counter_clb(enc, t, k)
        enc.clb(t, c)
    clk_pad = 9 if clock == 'GCLK' else 43
    if not rt.route('clkin', 'P%d.I' % clk_pad, [clock]):
        return None
    if not rt.route('clk', clock, ['%s.K' % t for t in clbs]):
        return None
    # K multiplexer now has a source: keep the CLB clock field consistent (code != 3 -> K)
    for t in clbs:
        bits, _ = rt.mux['%s.K' % t]
        raw_code = sum(rt.raw[b] << n for n, b in enumerate(bits))
        assert raw_code != 3
    q0, q1, q2 = clbs
    if not rt.route('q0', q0 + '.X', ['%s.A' % q1, '%s.A' % q2]):
        return None
    if not rt.route('q1', q1 + '.X', ['%s.C' % q2]):
        return None
    outs = free_pads(rng, 3, used)
    for t, p in zip(clbs, outs):
        enc.iob(p, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 1})
        if not rt.route('o' + t, t + '.X', ['P%d.O' % p]):
            return None
    ins = [clk_pad, 44]
    # The clock pad floats High until the first vector: start with the clock Low (no edge).
    steps, n = [({clk_pad: 0, 44: 1}, {p: 0 for p in outs})], 0
    for s in range(80):
        if s in (37, 38):                       # RESET pulse clears the counter
            steps.append(({clk_pad: 0, 44: 0}, {p: 0 for p in outs}))
            n = 0
            continue
        for level in (1, 0):
            if level == 1:
                n = (n + 1) % 8
            steps.append(({clk_pad: level, 44: 1}, {p: (n >> k) & 1 for k, p in enumerate(outs)}))
    return ins, steps, 'counter %s clock %s via P%d outputs %s' % (clbs, clock, clk_pad, outs)


def design_shift(rng, enc, rt):
    used = {43}
    # A chain in one column so that stage k feeds stage k+1 through the interconnect.
    col = rng.choice('BCDEFG')
    clbs = ['%s%s' % (r, col) for r in 'BCDE']
    for t in clbs:
        c = off_clb()
        c.update(lut_f=0xAA, f_in1_a=1, f_in2_b=0, sep_fg=1, clk_en=1)   # F = A, X = Q
        enc.clb(t, c)
    if not rt.route('clkin', 'P43.I', ['ACLK']):
        return None
    if not rt.route('clk', 'ACLK', ['%s.K' % t for t in clbs]):
        return None
    din = free_pads(rng, 1, used)[0]
    if not rt.route('din', 'P%d.I' % din, [clbs[0] + '.A']):
        return None
    for a, b in zip(clbs, clbs[1:]):
        if not rt.route('s' + a, a + '.X', [b + '.A']):
            return None
    outs = free_pads(rng, 4, used)
    for t, p in zip(clbs, outs):
        enc.iob(p, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 1})
        if not rt.route('o' + t, t + '.X', ['P%d.O' % p]):
            return None
    steps, sr = [({43: 0, din: 0}, {p: 0 for p in outs})], [0, 0, 0, 0]
    for s in range(60):
        d = rng.randint(0, 1)
        steps.append(({43: 0, din: d}, {p: sr[k] for k, p in enumerate(outs)}))
        sr = [d] + sr[:3]
        steps.append(({43: 1, din: d}, {p: sr[k] for k, p in enumerate(outs)}))
    return [43, din], steps, 'shift %s clock P43 via ACLK, data P%d, outputs %s' % (clbs, din, outs)


def design_iob(rng, enc, rt):
    used = set()
    # Tri-state output: data from pad a, enable (TS) from pad b.
    a, b, y = free_pads(rng, 3, used)
    enc.iob(y, {'in_reg': 0, 'tri_ctl': 1, 'buf_on': 0})
    if not rt.route('od', 'P%d.I' % a, ['P%d.O' % y]) or not rt.route('ts', 'P%d.I' % b, ['P%d.T' % y]):
        return None
    # Latched input: pad l on the top edge, clocked by IOCLK.T from pad k, through a CLB to pad z.
    side_pads = [p for p in o.IOB_PINS if o.iob_edge(p) == 0 and p not in used and p not in AVOID and p != 9]
    l = rng.choice(side_pads)
    used.add(l)
    enc.iob(l, {'in_reg': 1, 'tri_ctl': 0, 'buf_on': 0})
    k = free_pads(rng, 1, used)[0]
    if not rt.route('ioclk', 'P%d.I' % k, ['IOCLK.T']):
        return None
    t = rng.choice(o.CLB_NAMES)
    c = off_clb()
    c.update(lut_f=0xAA, lut_g=0xAA, f_in1_a=1, g_in1_a=1, sep_fg=1, x_sel_f=1)     # X = A
    enc.clb(t, c)
    z = free_pads(rng, 1, used)[0]
    enc.iob(z, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 1})
    if not rt.route('lat', 'P%d.I' % l, [t + '.A']) or not rt.route('z', t + '.X', ['P%d.O' % z]):
        return None
    steps, q, clk = [], 0, 0
    for s in range(200):
        v = {a: rng.randint(0, 1), b: rng.randint(0, 1), l: rng.randint(0, 1)}
        if s % 3 == 2 and steps:              # clock step: only the edge clock changes
            v.update({a: steps[-1][0][a], b: steps[-1][0][b], l: steps[-1][0][l]})
            clk ^= 1
            if clk:
                q = v[l]
        v[k] = clk
        exp = {z: q}
        if v[b] == 0:
            exp[y] = v[a]                     # driven; undriven (TS high) pads read the pull level
        else:
            exp[y] = 1
        steps.append((v, exp))
    return [a, b, l, k], steps, 'tristate P%d (O from P%d, TS from P%d); latched P%d clocked by P%d -> %s -> P%d' % (
        y, a, b, l, k, t, z)


def check(expect_path, out_path):
    exp = [dict(map(int, kv.split('=')) for kv in l.split()) for l in open(expect_path)]
    got = [int(l.split()[0], 16) for l in open(out_path) if l.strip()]
    if len(got) != len(exp):
        return 0, ['step count %d != %d' % (len(got), len(exp))]
    errors, n = [], 0
    for step, (e, g) in enumerate(zip(exp, got)):
        for pin, v in e.items():
            n += 1
            if (g >> pin) & 1 != v:
                errors.append('step %d: P%d = %d, expected %d' % (step, pin, (g >> pin) & 1, v))
    return n, errors


def design_osc(rng, enc, rt):
    """3-bit counter clocked by ACLK from the crystal oscillator (ACLK mux code 63). The
    testbench closes the loop XTL1 (P46) -> XTL2 (P43) with a delay; the expectation is
    produced by the testbench (count of XTL1 rising edges after start-up)."""
    used = {43, 46}
    clbs = rng.sample(o.CLB_NAMES, 3)
    for k, t in enumerate(clbs):
        enc.clb(t, counter_clb(enc, t, k))
    rt.set_code('ACLK', 63)
    rt.owner['ACLK'] = 'clk'
    if not rt.route('clk', 'ACLK', ['%s.K' % t for t in clbs]):
        return None
    q0, q1, q2 = clbs
    if not rt.route('q0', q0 + '.X', ['%s.A' % q1, '%s.A' % q2]) or \
            not rt.route('q1', q1 + '.X', ['%s.C' % q2]):
        return None
    outs = free_pads(rng, 3, used)
    for t, p in zip(clbs, outs):
        enc.iob(p, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 1})
        if not rt.route('o' + t, t + '.X', ['P%d.O' % p]):
            return None
    steps = [({}, {})]
    return [], steps, 'oscillator counter %s outputs %s' % (clbs, outs)


def design_paths(rng, enc, rt):
    """Six pad -> CLB (X = A) -> pad paths; one input toggles per step. The timing check
    (scripts/xc2064_timing.py check-paths) compares each output's delay with the tool."""
    used, paths = set(), []
    clbs = rng.sample(o.CLB_NAMES, 6)
    ins = free_pads(rng, 6, used)
    outs = free_pads(rng, 6, used)
    for t, pi, po in zip(clbs, ins, outs):
        c = off_clb()
        c.update(lut_f=0xAA, lut_g=0xAA, f_in1_a=1, g_in1_a=1, sep_fg=1, x_sel_f=1)   # X = A
        enc.clb(t, c)
        enc.iob(po, {'in_reg': 0, 'tri_ctl': 0, 'buf_on': 1})
        if not rt.route('in%d' % pi, 'P%d.I' % pi, [t + '.A']) or not rt.route('x' + t, t + '.X', ['P%d.O' % po]):
            return None
        paths.append((pi, t, po))
    steps, v = [], {p: 0 for p in ins}
    steps.append((dict(v), {po: 0 for po in outs}))
    for s in range(60):
        k = s % 6
        v[ins[k]] ^= 1
        steps.append((dict(v), {po: v[pi] for pi, _, po in paths}))
    return ins, steps, 'paths ' + json.dumps(paths)


DESIGNS = {'paths': design_paths, 'osc': design_osc, 'logic': design_logic, 'counter': design_counter, 'shift': design_shift, 'iob': design_iob}


def main():
    if len(sys.argv) == 4 and sys.argv[1] == 'check-osc':
        # the counter outputs equal the XTL1 rising edges seen after start-up, modulo 8
        outs = json.loads(open(sys.argv[2]).readline().split('outputs ', 1)[1])
        lines = open(sys.argv[3]).read().split()
        edges, pads = int(lines[1]), int(lines[2], 16)
        got = sum(((pads >> p) & 1) << k for k, p in enumerate(outs))
        print('check-osc: %d XTL1 rising edges, counter %d, expected %d' % (edges, got, edges % 8))
        sys.exit('FAIL check-osc' if got != edges % 8 or edges == 0 else 0)
    if len(sys.argv) == 4 and sys.argv[1] == 'check':
        n, errors = check(sys.argv[2], sys.argv[3])
        for e in errors[:20]:
            print('  ' + e)
        print('check-pins: %d/%d output pin samples as expected' % (n - len(errors), n))
        sys.exit('FAIL check-pins' if errors or n == 0 else 0)
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    name, graph_path, def_path, seed, outdir = sys.argv[1:]
    graph = json.load(open(graph_path))
    lab = o.load_def(def_path)
    for attempt in range(50):
        rng = random.Random(int(seed) * 1000 + attempt)
        enc = base(lab)
        rt = Router(graph, enc.raw)
        res = DESIGNS[name](rng, enc, rt)
        if res is not None:
            break
    else:
        sys.exit('%s: no routable placement found' % name)
    ins, steps, summary = res
    frames = enc.frames()
    bits, _ = o.chain_stream([frames])
    o.write_bits('%s/%s.bits' % (outdir, name), bits)
    o.write_frames('%s/%s.frames' % (outdir, name), frames)
    # Stimulus: per step the levels of the driven pads (others undriven); expect: outputs.
    with open('%s/%s.stim' % (outdir, name), 'w') as fs, open('%s/%s.expect' % (outdir, name), 'w') as fe:
        for v, exp in steps:
            en = val = 0
            for p, x in v.items():
                en |= 1 << p
                val |= x << p
            fs.write('%x %x\n' % (val, en))
            fe.write(' '.join('%d=%d' % kv for kv in sorted(exp.items())) + '\n')
    with open('%s/%s.txt' % (outdir, name), 'w') as ft:
        ft.write(summary + '\n' + '\n'.join(rt.log) + '\n')
    print('%s (attempt %d): %s; %d routed sinks, %d steps' % (name, attempt, summary, len(rt.log), len(steps)))


if __name__ == '__main__':
    main()
