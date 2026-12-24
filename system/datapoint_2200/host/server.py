#!/usr/bin/env python3
"""Web panel for the Datapoint 2200 (convention: system/HOST.md).

    sh system/datapoint_2200/scripts/run_system.sh

All machine state, the picture's dots included, comes from the RTL. This
process forwards keys and cassettes and paces the simulation.
"""
from __future__ import annotations

import argparse
import os
import shlex
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent / '_shared'))
from sim_host import (Runner, Simulator, int_field, make_server,  # noqa: E402
                      port_from_env, serve_forever)

TITLE = 'Datapoint 2200'
PORT_ENV, DEFAULT_PORT = 'DATAPOINT_2200_PORT', 8220
SIMULATOR = ROOT / 'work/obj/Vdatapoint_2200_top'      # built by scripts/build.sh
WAVEFORM = ROOT / 'work' / f'waveform-{os.environ.get(PORT_ENV, DEFAULT_PORT)}.fst'
REAL_RATE = 4_920_000                                  # PHASE CLOCK, per second
MAX_TAPE = 2_000_000                                   # bytes; a real cassette holds about 130,000
KEYS = {'RUN_KEY': 'RUNKEY', 'STOP_KEY': 'STOPKEY', 'RESTART': 'RESTART', 'POWER': 'POWER'}


def flag(value) -> int:
    if value not in ('0', '1', True, False):
        raise ValueError('expected 0 or 1')
    return int(value in ('1', True))


class Panel:
    """Validates requests; holds the names of the mounted cassettes."""

    def __init__(self, runner: Runner):
        self.runner, self.sim = runner, runner.sim
        self.names = ['', '']
        self.speed = 1.0
        self.hit = False                   # did the last UNTIL reach its address

    def control(self, body: dict):
        action = body['action']
        if action in KEYS:
            return KEYS[action]
        if action == 'KEY':
            keys = body.get('keys')
            if not isinstance(keys, list) or not 0 < len(keys) <= 16:
                raise ValueError('expected 1..16 keys')
            return [f'KEY {int_field({"k": k}, "k", 0, 127)}' for k in keys]
        if action == 'HOLD':
            return f'HOLD {flag(body.get("keyboard"))} {flag(body.get("display"))}'
        if action == 'SPEED':              # percent of the real machine; 0 is as fast as possible
            percent = int_field(body, 'percent', 0, 1000)
            self.speed = percent / 100
            self.runner.real_rate = REAL_RATE * self.speed or None
            self.runner._origin = (time.perf_counter(), self.runner.latest.get('cycles', 0))
            return 'STATE'
        if action == 'STEP':
            return f'STEP {int_field(body, "count", 1, 10000, 1)}'
        if action == 'WORD':
            return f'WORD {int_field(body, "count", 1, 10000, 1)}'
        if action == 'UNTIL':
            return f'UNTIL {int_field(body, "address", 0, 8191)} {REAL_RATE * 5}'
        if action == 'POKE':
            return f'POKE {int_field(body, "address", 0, 8191)} {int_field(body, "value", 0, 255)}'
        if action == 'EJECT':
            deck = int_field(body, 'deck', 1, 2)
            self.names[deck - 1] = ''
            return f'EJECT {deck}'
        if action == 'BLANK':
            deck = int_field(body, 'deck', 1, 2)
            self.names[deck - 1] = 'blank cassette'
            return f'BLANK {deck} 0 0'
        if action == 'CAPTURE':
            return f'CAPTURE {int_field(body, "cycles", 1, 200000, 8000)}'
        return None

    def decorate(self, _sim, state: dict) -> None:
        # The runner asks for the state again before it answers, so keep `hit`.
        self.hit = state.setdefault('hit', self.hit)
        state['names'], state['speed'] = list(self.names), self.speed

    def screen(self, _body, _query):
        return 200, {'dots': self.sim.command('FRAME')['dots']}

    def memory(self, _body, query):
        address, count = int(query.get('address', '0')), int(query.get('count', '128'))
        if not (0 <= address <= 8191 and 1 <= count <= 1024):
            raise ValueError('address 0..8191, count 1..1024')
        with self.sim.turn():
            return 200, {'address': address, 'mem': self.sim.command(f'MEM {address} {count}')['mem'],
                         'stack': self.sim.command('STACK')['stack']}

    def mount(self, body, query):
        deck = int_field({'deck': int(query.get('deck', '0'))}, 'deck', 1, 2)
        protect, auto = flag(query.get('protect', '0')), flag(query.get('auto', '0'))
        with tempfile.NamedTemporaryFile(suffix='.tap', dir=ROOT / 'work') as file:
            file.write(body)
            file.flush()
            try:
                state = self.sim.command(f'TAPE {deck} {protect} {auto} {file.name}')
            except RuntimeError as error:
                raise ValueError(str(error)) from error
        self.names[deck - 1] = query.get('name', 'cassette')[:60]
        self.decorate(None, state)
        self.runner.record(state)
        return 200, self.runner.snapshot()

    def download(self, _body, query):
        deck = int_field({'deck': int(query.get('deck', '0'))}, 'deck', 1, 2)
        with tempfile.NamedTemporaryFile(suffix='.tap', dir=ROOT / 'work') as file:
            try:
                self.sim.command(f'SAVE {deck} {file.name}')
            except RuntimeError as error:
                raise ValueError(str(error)) from error
            return 200, Path(file.name).read_bytes(), 'application/octet-stream'


def main() -> None:
    parser = argparse.ArgumentParser(description=TITLE)
    parser.add_argument('--port', type=int, default=None, help=f'default: ${PORT_ENV} or {DEFAULT_PORT}')
    parser.add_argument('--bind', default=os.environ.get('PANEL_BIND', '0.0.0.0'))
    parser.add_argument('--tape', help='cassette image for deck 1; the machine restarts from it')
    args = parser.parse_args()
    override = os.environ.get('PANEL_SIMULATOR')
    argv = shlex.split(override) if override else [SIMULATOR]
    if not override and not SIMULATOR.exists():
        raise SystemExit(f'simulator not built: {SIMULATOR} (run scripts/build.sh)')
    (ROOT / 'work').mkdir(exist_ok=True)
    sim = Simulator(argv, cwd=ROOT, log_path=ROOT / 'work/panel_simulator.log', env={'FST_PATH': str(WAVEFORM)})
    runner = Runner(sim, lambda units: f'RUN {units}', progress='cycles', real_rate=REAL_RATE, drains=('beeps',))
    panel = Panel(runner)
    runner.collect = panel.decorate
    runner.start()
    if args.tape:
        panel.mount(Path(args.tape).read_bytes(), {'deck': '1', 'name': Path(args.tape).name})
        runner.act('RESTART')
    runner.set_running(True)
    server = make_server(web_root=ROOT / 'host/web', runner=runner, control=panel.control,
                         port=args.port or port_from_env(PORT_ENV, DEFAULT_PORT), bind=args.bind, waveform=WAVEFORM,
                         get_routes={'/api/screen': panel.screen, '/api/memory': panel.memory,
                                     '/api/cassette': panel.download},
                         post_routes={'/api/tape': (panel.mount, MAX_TAPE)})
    serve_forever(server, runner, TITLE)


if __name__ == '__main__':
    main()
