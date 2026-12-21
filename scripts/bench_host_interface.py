#!/usr/bin/env python3
"""Measure where a system web panel's time goes (see system/HOST.md).

Runs inside the project image after the system's simulator is built. It
times the simulator's line protocol directly over pipes, then the same work
through the system's own ``host/server.py`` under its shipped polling style,
chained polling and back-to-back polling, then through
``system/_shared/sim_host.py``'s background runner, and prints one JSON
report.

    python3 scripts/bench_host_interface.py altair_8800 --duration 10
    python3 scripts/bench_host_interface.py nes --duration 10

Supported systems are the two profiled in the HOST.md audit; add a profile
below to measure another one.
"""
from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]

# progress: state field that counts emulated work; rate: real-hardware rate
# of that field per second; run: the command one running poll issues.
PROFILES = {
    'altair_8800': {
        'binary': 'work/obj/Valtair_8800', 'port_env': 'ALTAIR_PORT',
        'env': {'ALTAIR_FST_PATH': '/tmp/bench-altair.fst'},
        'progress': 'cycles', 'rate': 2_000_000, 'unit': 'CPU clocks',
        'run': 'RUN 40000', 'poll_extra': [],
        'run_on': {'action': 'RUNSW', 'value': True},
        'run_off': {'action': 'RUNSW', 'value': False},
        'browser_interval': 0.120, 'browser_style': 'interval',
        'sizes': [1000, 10000, 40000, 160000],
        'prepare': ['TAPE {repo}/system/altair_8800/work/4kbas32.tap', 'RUNSW 1'],
    },
    'nes': {
        'binary': 'work/obj/Vnes', 'port_env': 'NES_PORT',
        'env': {'NES_FST_PATH': '/tmp/bench-nes.fst'},
        'progress': 'frames', 'rate': 60.0988, 'unit': 'video frames',
        'run': 'FRAMES 1', 'poll_extra': ['SCREEN', 'AUDIO', 'MEM 24576 256'],
        'run_on': {'action': 'RUNSW'}, 'run_off': {'action': 'RUNSW'},
        'browser_interval': 0.060, 'browser_style': 'chained',
        'sizes': [1, 4, 16],
        'prepare': [],
        'starts_running': True,   # server.py loads the ROM with RUN on
    },
}


def percentiles(samples):
    samples = sorted(samples)
    if not samples:
        return {}
    pick = lambda q: samples[min(len(samples) - 1, int(q * len(samples)))]
    return {'n': len(samples), 'median_ms': round(statistics.median(samples) * 1e3, 3),
            'p95_ms': round(pick(0.95) * 1e3, 3), 'max_ms': round(samples[-1] * 1e3, 3)}


class Pipe:
    """The simulator, driven the way every host/server.py drives it."""

    def __init__(self, system, profile, args):
        env = {**os.environ, **profile['env']}
        self.proc = subprocess.Popen(
            [str(REPO / 'system' / system / profile['binary']), *args],
            cwd=REPO / 'system' / system, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL, text=True, bufsize=1, env=env)

    def ask(self, line):
        self.proc.stdin.write(line + '\n')
        self.proc.stdin.flush()
        reply = self.proc.stdout.readline()
        if not reply:
            raise RuntimeError(f'simulator exited after {line!r}')
        return reply

    def timed(self, line):
        start = time.perf_counter()
        reply = self.ask(line)
        return time.perf_counter() - start, reply

    def close(self):
        try:
            self.ask('QUIT')
        except (RuntimeError, OSError):
            pass
        self.proc.wait(timeout=10)


def pipe_report(system, profile, rom_args, duration):
    pipe = Pipe(system, profile, rom_args)
    out = {}
    try:
        for line in profile['prepare']:
            pipe.ask(line.format(repo=REPO))
        times, reply = [], ''
        for _ in range(300):
            spent, reply = pipe.timed('STATE')
            times.append(spent)
        out['state_round_trip'] = percentiles(times)
        out['state_bytes'] = len(reply)
        for extra in profile['poll_extra']:
            times = []
            for _ in range(30):
                spent, reply = pipe.timed(extra)
                times.append(spent)
            out[f'{extra.split()[0].lower()}_round_trip'] = percentiles(times)
            out[f'{extra.split()[0].lower()}_bytes'] = len(reply)
        verb = profile['run'].split()[0]
        runs = {}
        for size in profile['sizes']:
            times = []
            for _ in range(5):
                spent, _ = pipe.timed(f'{verb} {size}')
                times.append(spent)
            runs[str(size)] = percentiles(times)
        out[f'{verb.lower()}_by_size'] = runs
        # Free-running ceiling: the same command back to back with no HTTP.
        first = json.loads(pipe.ask('STATE'))[profile['progress']]
        start = time.perf_counter()
        while time.perf_counter() - start < duration:
            pipe.ask(profile['run'])
        spent = time.perf_counter() - start
        done = json.loads(pipe.ask('STATE'))[profile['progress']] - first
        out['free_run'] = {'progress_per_s': round(done / spent, 2),
                           'fraction_of_real_hw': round(done / spent / profile['rate'], 4)}
    finally:
        pipe.close()
    return out


def http(url, body=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data=data, headers={'Content-Type': 'application/json'})
    start = time.perf_counter()
    with urllib.request.urlopen(request, timeout=120) as response:
        payload = response.read()
    return time.perf_counter() - start, payload


def poll_run(base, profile, style, duration, interval):
    """Drive /api/state like a browser and measure emulated progress."""
    lat, sizes, lock = [], [], threading.Lock()
    stop = time.perf_counter() + duration
    in_flight = [0]
    peak = [0]

    def one():
        with lock:
            in_flight[0] += 1
            peak[0] = max(peak[0], in_flight[0])
        try:
            spent, payload = http(base + '/api/state')
            with lock:
                lat.append(spent)
                sizes.append(len(payload))
        finally:
            with lock:
                in_flight[0] -= 1

    first = json.loads(http(base + '/api/state')[1])[profile['progress']]
    start = time.perf_counter()
    if style == 'interval':      # setInterval(poll, N): fires whether or not the last returned
        threads, due = [], start
        while due < stop:
            time.sleep(max(0.0, due - time.perf_counter()))
            thread = threading.Thread(target=one)
            thread.start()
            threads.append(thread)
            due += interval
        for thread in threads:
            thread.join()
    else:                        # chained setTimeout (interval) or back-to-back (0)
        while time.perf_counter() < stop:
            one()
            if interval:
                time.sleep(interval)
    spent = time.perf_counter() - start
    done = json.loads(http(base + '/api/state')[1])[profile['progress']] - first
    return {'style': style, 'interval_ms': round(interval * 1e3), 'latency': percentiles(lat),
            'payload_bytes_median': int(statistics.median(sizes)) if sizes else 0,
            'peak_requests_in_flight': peak[0],
            'progress_per_s': round(done / spent, 2),
            'fraction_of_real_hw': round(done / spent / profile['rate'], 4)}


def server_report(system, profile, duration, port):
    env = {**os.environ, profile['port_env']: str(port)}
    server = subprocess.Popen([sys.executable, str(REPO / 'system' / system / 'host/server.py')],
                              cwd=REPO, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f'http://127.0.0.1:{port}'
    try:
        for _ in range(200):
            try:
                http(base + '/api/health')
                break
            except OSError:
                time.sleep(0.1)
        else:
            raise RuntimeError('server did not start')
        if profile.get('starts_running'):
            http(base + '/api/control', profile['run_off'])
        idle = [http(base + '/api/state')[0] for _ in range(200)]
        out = {'idle_poll': percentiles(idle)}
        if system == 'altair_8800':
            http(base + '/api/control', {'action': 'LOADBASIC'})
        http(base + '/api/control', profile['run_on'])
        browser = profile['browser_interval']
        out['as_shipped'] = poll_run(base, profile, profile['browser_style'], duration, browser)
        if profile['browser_style'] == 'interval':
            out['chained'] = poll_run(base, profile, 'chained', duration, browser)
        out['back_to_back'] = poll_run(base, profile, 'chained', duration, 0.0)
        http(base + '/api/control', profile['run_off'])
    finally:
        server.terminate()
        server.wait(timeout=10)
    return out


def runner_report(system, profile, rom_args, duration, port, real_rate):
    """The same simulator behind system/_shared/sim_host.py's background runner."""
    sys.path.insert(0, str(REPO / 'system/_shared'))
    from sim_host import Runner, Simulator, make_server
    root = REPO / 'system' / system
    sim = Simulator([root / profile['binary'], *rom_args], cwd=root, env=profile['env'])
    extras = profile['poll_extra']

    def collect(sim, state):          # the per-frame fields the shipped NES panel fetches
        for line in extras:
            state.update(sim.command(line))
    verb = profile['run'].split()[0]
    runner = Runner(sim, lambda units: f'{verb} {units}', progress=profile['progress'],
                    real_rate=real_rate, collect=collect if extras else None,
                    drains=('tx',)).start()
    web = root / 'host/web'
    # PING goes through the simulator, so it measures how long a control waits for a batch.
    server = make_server(web_root=web, runner=runner,
                         control=lambda body: 'STATE' if body['action'] == 'PING' else None,
                         port=port, bind='127.0.0.1')
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f'http://127.0.0.1:{port}'
    try:
        if profile['prepare']:
            runner.act([line.format(repo=REPO) for line in profile['prepare']])
        http(base + '/api/control', {'action': 'RUN', 'value': True})
        time.sleep(1.0)               # let the batch size settle
        out = poll_run(base, profile, 'chained', duration, profile['browser_interval'])
        control = [http(base + '/api/control', {'action': 'PING'})[0] for _ in range(20)]
        out['control_while_running'] = percentiles(control)
        out['real_rate_cap'] = real_rate
        return out
    finally:
        server.shutdown()
        server.server_close()
        runner.close()
        sim.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('system', choices=sorted(PROFILES))
    parser.add_argument('--duration', type=float, default=10.0, help='seconds per run phase')
    parser.add_argument('--port', type=int, default=18611)
    parser.add_argument('--rom', help='NES: ROM path under system/nes/work/roms')
    args = parser.parse_args()
    profile = PROFILES[args.system]
    binary = REPO / 'system' / args.system / profile['binary']
    if not binary.exists():
        sys.exit(f'build the simulator first: {binary} is missing')
    rom_args = []
    if args.system == 'nes':
        # Same cartridge preparation and default ROM as system/nes/host/server.py.
        sys.path.insert(0, str(REPO / 'system/nes/scripts'))
        from prepare_rom import prepare
        root = REPO / 'system/nes'
        rom_args = prepare(root / 'work/roms' / (args.rom or 'other/nestest.nes'),
                           root / 'work/bench/cart')['args']
    print(f'== {args.system}: pipe protocol', file=sys.stderr, flush=True)
    report = {'system': args.system, 'unit': profile['unit'], 'real_hw_rate': profile['rate'],
              'pipe': pipe_report(args.system, profile, rom_args, args.duration)}
    print(f'== {args.system}: HTTP server', file=sys.stderr, flush=True)
    report['http'] = server_report(args.system, profile, args.duration, args.port)
    print(f'== {args.system}: sim_host runner', file=sys.stderr, flush=True)
    report['sim_host'] = {
        'unpaced': runner_report(args.system, profile, rom_args, args.duration, args.port + 1, None)}
    if profile['rate'] * 0.9 < report['pipe']['free_run']['progress_per_s']:
        report['sim_host']['paced'] = runner_report(args.system, profile, rom_args, args.duration,
                                                    args.port + 2, profile['rate'])
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
