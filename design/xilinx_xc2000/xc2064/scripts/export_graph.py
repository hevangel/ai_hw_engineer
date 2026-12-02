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
       export_graph.py PRJFREEMAN_DIR --expect BITSTREAM INDEX.json OUT_PREFIX
PRJFREEMAN_DIR must contain xc2064db/ and its external/ data (Shirriff @ 4d35c218, openxc2064).

--expect reads an XACT .BIT/.RBT file with xc2064db and writes OUT_PREFIX.frames (the 160
configuration frames) and OUT_PREFIX.expect: for every interconnect sink of INDEX.json the
driver label that a union-find over the switched-on connections gives (255 none). This is an
algorithmically independent reference for the label-propagation hardware of gen_routing.py.
"""
import collections
import json
import sys

DIRECTED = {'out', 'clkout', 'iobi'}
BIDIR = {'pip', 'switch', 'junction'}
MUXES = {'mux', 'iobo', 'iobt', 'iobk', 'clkbuf'}


def expect(graph_mod, bitstream_mod, bit_path, index_path, prefix):
    raw = list(bitstream_mod.read(bit_path).raw)
    with open(prefix + '.frames', 'w') as fh:
        for f in range(160):
            fh.write(''.join(str(b) for b in raw[f * 71:(f + 1) * 71]) + '\n')
    g = graph_mod.Graph()
    index = json.load(open(index_path))
    drv = index['drivers']
    parent = {}

    def find(n):
        parent.setdefault(n, n)
        while parent[n] != n:
            parent[n] = parent[parent[n]]
            n = parent[n]
        return n
    sel = {}
    for cn in g.conns:
        if not graph_mod.conn_on(cn, raw):
            continue
        if cn.kind in BIDIR or cn.kind in DIRECTED:
            parent[find(cn.a)] = find(cn.b)
        elif cn.kind in MUXES:
            if cn.b in sel:
                sys.exit('two sources selected for %s' % cn.b)
            sel[cn.b] = cn.a
    comp_drv = collections.defaultdict(set)
    for d in drv:
        comp_drv[find(d)].add(d)
    contention = 0
    with open(prefix + '.expect', 'w') as fh:
        for n, sink in enumerate(index['sinks']):
            src = sel.get(sink)
            label = 255
            if src is not None:
                ds = comp_drv.get(find(src), set())
                if len(ds) > 1:
                    contention += 1
                if ds:
                    label = min(drv[d] for d in ds)
            fh.write('SINK %d %d\n' % (n, label))
    print('expect: %s, %d sinks selected, %d with more than one driver' % (bit_path, len(sel), contention))


def main():
    if len(sys.argv) not in (3, 6):
        sys.exit(__doc__)
    sys.path.insert(0, sys.argv[1])
    from xc2064db import bitstream, graph  # noqa: E402  (third-party package, read-only use)
    if len(sys.argv) == 6:
        if sys.argv[2] != '--expect':
            sys.exit(__doc__)
        expect(graph, bitstream, sys.argv[3], sys.argv[4], sys.argv[5])
        return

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
