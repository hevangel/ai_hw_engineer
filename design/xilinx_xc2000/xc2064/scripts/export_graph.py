#!/usr/bin/env python3
"""Export the XC2064 routing graph of prjfreeman's xc2064db package as JSON for gen_routing.py.

xc2064db (github.com/swittlich/prjfreeman, ISC license, Copyright (C) 2026 Sebastian Wittlich)
builds the routing graph from Ken Shirriff's bit map and decoder tables; its author verified the
resulting bitstreams on a real XC2064-70 and bit-for-bit against XACT MAKEBITS. Only its
`graph.Graph()` result is read here; the connection semantics are mapped as follows:

  pip, switch, junction       bidirectional edge, on when its bit is 0
  out, clkout, iobi           directed edge (CLB output / ACLK / pad input onto a line)
  mux, iobo, iobt, iobk,      multiplexer of the sink b: source a when the code matches
  clkbuf
  iobkin                      fixed I/O-clock distribution (implemented by IOB_EDGE in RTL)
  bidi                        not present (repowering buffers do not split a segment)

Usage: export_graph.py PRJFREEMAN_DIR OUT.json
PRJFREEMAN_DIR must contain xc2064db/ and its external/ data (Shirriff @ 4d35c218, openxc2064).
"""
import collections
import json
import sys

DIRECTED = {'out', 'clkout', 'iobi'}
BIDIR = {'pip', 'switch', 'junction'}
MUXES = {'mux', 'iobo', 'iobt', 'iobk', 'clkbuf'}


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    sys.path.insert(0, sys.argv[1])
    from xc2064db import graph  # noqa: E402  (third-party package, read-only use)

    g = graph.Graph()
    edges, muxes, kinds = [], collections.defaultdict(lambda: [None, []]), collections.Counter()
    for cn in g.conns:
        kinds[cn.kind] += 1
        if cn.kind in BIDIR:
            edges.append([cn.a, cn.b, list(cn.bits), 'both'])
        elif cn.kind in DIRECTED:
            edges.append([cn.a, cn.b, list(cn.bits), 'fwd'])
        elif cn.kind in MUXES:
            m = muxes[cn.b]
            if m[0] is not None and m[0] != list(cn.bits):
                sys.exit('inconsistent multiplexer bits for %s' % cn.b)
            m[0] = list(cn.bits)
            m[1].append([cn.code, cn.a])
        elif cn.kind != 'iobkin':
            sys.exit('unexpected connection kind %s' % cn.kind)
    drivers = {n for n in g.nodes() if n.endswith(('.X', '.Y', '.I')) or n in ('GCLK', 'ACLK')
               or n.startswith('IOCLK.')}
    sinks = set(muxes)
    nodes = sorted({x for e in edges for x in e[:2]} | {s for m in muxes.values() for _, s in m[1]})
    nodes = [n for n in nodes if n not in drivers and n not in sinks]
    out = {
        'source': 'prjfreeman xc2064db graph (ISC), Shirriff xc2064 @ 4d35c218',
        'nodes': nodes,
        'edges': edges,
        'muxes': [[s, m[0], sorted(m[1])] for s, m in sorted(muxes.items())],
        'kinds': dict(kinds),
        'unmodelled': [list(map(str, u)) for u in g.unmodelled],
    }
    json.dump(out, open(sys.argv[2], 'w'))
    print('exported %d nodes, %d edges, %d multiplexers (%s)' % (
        len(nodes), len(edges), len(muxes), ', '.join('%s %d' % kv for kv in sorted(kinds.items()))))


if __name__ == '__main__':
    main()
