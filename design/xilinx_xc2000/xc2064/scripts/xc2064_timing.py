#!/usr/bin/env python3
"""Interconnect delay model of the XC2064 (spec section 10).

The routed net of each driver is the tree of switched-on connections in the configuration
(routing graph src/xc2064_graph.json). Its delay is an Elmore RC delay, as the data book
describes the interconnect ("Interconnect Performance": metal segments joined by pass
transistors form RC networks; repowering buffers at the section boundaries restore the
signal):

  t(child) = t(parent) + R_conn * Cdown(child)
  a repowering buffer on a piece splits it: the near half loads the stage before, the buffer
  adds T_buf, and R_buf drives the far half and everything behind it (a new stage)
  sink delay = t(selected source node) + T_mux

Node capacitance: C_local, C_fifth or C_long by line type, plus C_load for every multiplexer
input that selects the node. Connection resistance: R_out (CLB X/Y onto a line), R_pad (pad
input onto a line), R_sw (switch matrix, PIP, junction). Repowering buffers sit on the
single-length pieces that cross the section boundaries (pieces "@C" and "@F", G positions
52/109 and 65/125 per prjfreeman's bit map analysis).

The free parameters are fitted to the net delays that XACT itself reports in TEST1.LCA
("Netdelay"); the fit, its residuals and a leave-one-net-out cross-validation are printed.

Usage:
  xc2064_timing.py fit GRAPH FRAMES LCA IOBJS OUT_PARAMS.json
  xc2064_timing.py check-paths DELAYS INDEX.json SUMMARY.txt STIM OUT
      timing simulation of the "paths" design: every output change happens after the sum of
      the two interconnect delays of its path (pad -> CLB A, CLB X -> pad)
  xc2064_timing.py report GRAPH FRAMES PARAMS.json [INDEX.json OUT_DELAYS]
      per-sink interconnect delays; with INDEX/OUT_DELAYS writes one line per interconnect
      sink in index order: delay in picoseconds (0 for undriven sinks) for timing simulation
"""
import collections
import json
import math
import re
import sys

import numpy as np

PARAMS = ['R_out', 'R_pad', 'R_sw', 'C_long', 'C_load', 'T_buf', 'T_mux']
# Normalization and ties (the Elmore delay depends only on R x C products): a single-length
# segment is the unit of capacitance, the fifth line is a single-length segment, and a
# repowering buffer drives like a CLB output.
FIXED = {'C_local': 1.0, 'C_fifth': 1.0}
TIED = {'R_buf': 'R_out'}


def full(p):
    q = dict(FIXED)
    q.update(p)
    for k, v in TIED.items():
        q[k] = q[v]
    return q


def read_frames(path):
    return [[int(c) for c in l.strip()] for l in open(path) if l.strip()]


def ntype(n):
    if '.long.' in n:
        return 'long'
    if n.startswith('col.') and '.local.5@' in n:
        return 'fifth'
    if '@' in n:
        return 'local'
    return 'pin'


def buffered(n):
    return ntype(n) in ('local', 'fifth') and n.endswith(('@C', '@F'))


class Routed:
    """Switched-on connections and multiplexer selections of one configuration."""

    def __init__(self, graph, frames):
        raw = [b for f in frames for b in f]
        self.adj = collections.defaultdict(list)
        for a, b, bits, d in graph['edges']:
            if all(raw[x] == 0 for x in bits):
                self.adj[a].append(b)
                if d == 'both':
                    self.adj[b].append(a)
        self.sel = {}
        self.mux_sources = {}
        for s, bits, srcs in graph['muxes']:
            code = sum(raw[b] << n for n, b in enumerate(bits))
            self.mux_sources[s] = [src for _, src in srcs]
            for c, src in srcs:
                if c == code:
                    self.sel[s] = src
        self.loads = collections.Counter(self.sel.values())

    def tree(self, driver):
        prev = {driver: None}
        order = [driver]
        q = collections.deque([driver])
        while q:
            n = q.popleft()
            for m in self.adj.get(n, ()):
                if m not in prev:
                    prev[m] = n
                    order.append(m)
                    q.append(m)
        return prev, order


def elmore(routed, driver, p):
    """Arrival time (ns) at every node of the driver's net."""
    prev, order = routed.tree(driver)
    children = collections.defaultdict(list)
    for n in order[1:]:
        children[prev[n]].append(n)

    def cap(n):
        c = {'local': p['C_local'], 'fifth': p['C_fifth'], 'long': p['C_long']}.get(ntype(n), 0.0)
        return c + p['C_load'] * routed.loads.get(n, 0)

    cdown, cdown_out = {}, {}
    for n in reversed(order):
        sub = sum(cap(c) / 2 if buffered(c) else cdown[c] for c in children[n])
        if buffered(n) and n != driver:
            cdown_out[n] = cap(n) / 2 + sub
        cdown[n] = cap(n) + sub
    t = {driver: 0.0}
    for n in order[1:]:
        par = prev[n]
        r = p['R_sw']
        if ntype(par) == 'pin':
            r = p['R_pad'] if par.endswith('.I') else p['R_out']
        if buffered(n):
            t[n] = t[par] + r * cap(n) / 2 + p['T_buf'] + p['R_buf'] * cdown_out[n]
        else:
            t[n] = t[par] + r * cdown[n]
    return t


def pad_names(iobjs_path):
    """XACT PADn -> package pin Pnn, from Shirriff's iob.js table (data only)."""
    m = {}
    for pin, pad in re.findall(r'\["(P\d+)",\s*"[A-I]{2}",\s*"\w+",\s*"PAD(\d+)"\]', open(iobjs_path).read()):
        m['PAD' + pad] = pin
    return m


def xact_points(routed, lca_path, iobjs_path):
    """(net, driver, sink, source node, XACT delay). T pins whose buffer mode is always on or
    off are not selected by their multiplexer: their node is the T source XACT names."""
    pads = pad_names(iobjs_path)
    nets, nprog, pts = {}, collections.defaultdict(list), []
    for line in open(lca_path, encoding='ascii', errors='replace'):
        p = line.split()
        if p and p[0] == 'Addnet':
            nets[p[1]] = p[2:]
        if p and p[0] == 'NProgram':
            nprog[p[1]] += p[2:]
    for line in open(lca_path, encoding='ascii', errors='replace'):
        p = line.split()
        if not p or p[0] != 'Netdelay':
            continue
        net, vals = p[1], p[2:]
        drv = [x for x in nets[net] if re.fullmatch(r'[A-H][A-H]\.[XY]|P\d+\.I', x)][0]
        for i in range(0, len(vals), 2):
            sink, d = vals[i], float(vals[i + 1])
            src = routed.sel.get(sink)
            if sink.endswith('.T'):
                names = [e.split(':')[0] for e in nprog[net]
                         if ':' in e and pads.get(e.split(':')[1].split('.')[0]) == sink[:-2]]
                cands = [s for s in routed.mux_sources.get(sink, [])
                         if any(s == nm or s.startswith(nm + '@') for nm in names)]
                src = cands[0] if cands else None
            pts.append((net, drv, sink, src, d))
    return pts


def predict(routed, pts, p):
    cache, out = {}, []
    for net, drv, sink, src, d in pts:
        if drv not in cache:
            cache[drv] = elmore(routed, drv, p)
        out.append(cache[drv].get(src, float('nan')) + p['T_mux'])
    return np.array(out)


def fit(routed, pts, start=None, iters=6000):
    """Nelder-Mead on log-parameters, minimizing the RMS error to XACT's delays."""
    meas = np.array([d for *_, d in pts])
    x0 = np.log(np.array([start[k] for k in PARAMS] if start else [0.5, 0.5, 0.5, 4.0, 0.2, 2.0, 0.5]))

    def cost(x):
        p = full(dict(zip(PARAMS, np.exp(x))))
        e = predict(routed, pts, p) - meas
        return float(np.sqrt(np.mean(e * e)))

    n = len(x0)
    simplex = [x0] + [x0 + np.eye(n)[i] * 0.7 for i in range(n)]
    vals = [cost(s) for s in simplex]
    for _ in range(iters):
        order = np.argsort(vals)
        simplex = [simplex[i] for i in order]
        vals = [vals[i] for i in order]
        cen = np.mean(simplex[:-1], axis=0)
        xr = cen + (cen - simplex[-1])
        fr = cost(xr)
        if fr < vals[0]:
            xe = cen + 2 * (cen - simplex[-1])
            fe = cost(xe)
            simplex[-1], vals[-1] = (xe, fe) if fe < fr else (xr, fr)
        elif fr < vals[-2]:
            simplex[-1], vals[-1] = xr, fr
        else:
            xc = cen + 0.5 * (simplex[-1] - cen)
            fc = cost(xc)
            if fc < vals[-1]:
                simplex[-1], vals[-1] = xc, fc
            else:
                simplex = [simplex[0]] + [simplex[0] + 0.5 * (s - simplex[0]) for s in simplex[1:]]
                vals = [vals[0]] + [cost(s) for s in simplex[1:]]
        if max(vals) - min(vals) < 1e-6:
            break
    best = simplex[int(np.argmin(vals))]
    return full(dict(zip(PARAMS, np.exp(best)))), min(vals)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd, a = sys.argv[1], sys.argv[2:]
    if cmd == 'fit':
        graph, frames = json.load(open(a[0])), read_frames(a[1])
        routed = Routed(graph, frames)
        pts = xact_points(routed, a[2], a[3])
        usable = [x for x in pts if x[3] is not None and x[4] > 0]
        skipped = [x for x in pts if x not in usable]
        p, rms = fit(routed, usable)
        pred = predict(routed, usable, p)
        meas = np.array([x[4] for x in usable])
        err = pred - meas
        print('fit: %d XACT net delays used, %d skipped (%s)' % (
            len(usable), len(skipped), ', '.join('%s %s %.1f' % (x[0], x[2], x[4]) for x in skipped)))
        for (net, drv, sink, src, d), q in zip(usable, pred):
            print('  %-5s %-6s XACT %5.1f  model %5.1f  (%+.1f)' % (net, sink, d, q, q - d))
        print('fit: RMS %.2f ns, max |error| %.2f ns, mean |error| %.2f ns over %.1f-%.1f ns' % (
            rms, np.max(np.abs(err)), np.mean(np.abs(err)), meas.min(), meas.max()))
        # leave-one-net-out cross-validation
        cv = []
        for net in sorted({x[0] for x in usable}):
            train = [x for x in usable if x[0] != net]
            test = [x for x in usable if x[0] == net]
            q, _ = fit(routed, train, start=p, iters=2000)
            cv += list(predict(routed, test, q) - np.array([x[4] for x in test]))
        cv = np.array(cv)
        print('cross-validation (leave one net out): RMS %.2f ns, max |error| %.2f ns' % (
            np.sqrt(np.mean(cv * cv)), np.max(np.abs(cv))))
        json.dump({'params': p, 'units': 'R x C in ns, T in ns', 'fit_rms_ns': rms,
                   'cv_rms_ns': float(np.sqrt(np.mean(cv * cv))), 'points': len(usable),
                   'source': 'XACT 5.1 Netdelay of TEST1.LCA (Speed -10)'},
                  open(a[4], 'w'), indent=1)
        for k in sorted(p):
            print('  %-8s %.4f%s' % (k, p[k], ' (fixed)' if k in FIXED else (' (= %s)' % TIED[k] if k in TIED else '')))
    elif cmd == 'report':
        graph, frames = json.load(open(a[0])), read_frames(a[1])
        p = json.load(open(a[2]))['params']
        routed = Routed(graph, frames)
        delays = {}
        # arrival time at every node, per driver net
        drivers = sorted({n for n in routed.adj if re.fullmatch(r'[A-H][A-H]\.[XY]|P\d+\.I', n)})
        arrival = {}
        for d in drivers:
            for n, t in elmore(routed, d, p).items():
                arrival[n] = (d, t)
        for sink, src in sorted(routed.sel.items()):
            if src in arrival:
                d, t = arrival[src]
                delays[sink] = (d, t + p['T_mux'])
            elif re.fullmatch(r'[A-H][A-H]\.[XY]|P\d+\.I', src):
                delays[sink] = (src, p['T_mux'])
        for sink, (d, t) in sorted(delays.items(), key=lambda kv: -kv[1][1]):
            print('%-8s <- %-6s %6.2f ns' % (sink, d, t))
        if len(a) >= 5:
            index = json.load(open(a[3]))
            with open(a[4], 'w') as fh:
                for s in index['sinks']:
                    fh.write('%x\n' % int(round(delays[s][1] * 1000)) if s in delays else '0\n')
    elif cmd == 'check-paths':
        index = json.load(open(a[1]))
        dly = [int(l, 16) for l in open(a[0]) if l.strip()]
        ps = dict(zip(index['sinks'], dly))
        paths = json.loads(open(a[2]).readline().split(' ', 1)[1])
        stim = [int(l.split()[0], 16) for l in open(a[3]) if l.strip()]
        out = [l.split() for l in open(a[4]) if l.strip()]
        errors, n = [], 0
        for k in range(1, len(stim)):
            changed = stim[k] ^ stim[k - 1]
            for pi, t, po in paths:
                if (changed >> pi) & 1:
                    n += 1
                    want = ps['%s.A' % t] + ps['P%d.O' % po]
                    got = int(out[k][1])
                    level = (int(out[k][0], 16) >> po) & 1
                    if not 0 <= got - want < 10 or level != (stim[k] >> pi) & 1:
                        errors.append('step %d: P%d -> %s -> P%d: %d ps (level %d), expected %d ps' % (
                            k, pi, t, po, got, level, want))
        for e in errors[:20]:
            print('  ' + e)
        print('check-paths: %d/%d path delays equal the timing tool (pad->CLB + CLB->pad) within the 10 ps sampling step' % (n - len(errors), n))
        if errors or n == 0:
            sys.exit('FAIL check-paths')
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main()
