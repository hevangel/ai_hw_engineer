#!/usr/bin/env python3
"""Web front panel for [SYSTEM_NAME] (convention: system/HOST.md).

Serves host/web/ and drives the persistent RTL simulator through
system/_shared/sim_host.py. All machine state comes from the RTL; this process
only forwards panel controls, keys and media, and paces the simulation.

Until the RTL exists, run the panel against the protocol stub (the simulator
runs in the system folder, so the path is relative to it):

    PANEL_SIMULATOR="python3 ../_shared/stub_simulator.py" python3 system/[SYSTEM_NAME]/host/server.py

Terminal front ends use the same module (see system/HOST.md):

    python3 system/_shared/panel_cli.py --system [SYSTEM_NAME] status          # HTTP to a running server
    python3 system/_shared/panel_cli.py --system [SYSTEM_NAME] --direct tui    # no server
"""
from __future__ import annotations

import argparse
import os
import shlex
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent / '_shared'))
from sim_host import (Runner, Simulator, int_field, make_server,  # noqa: E402
                      port_from_env, serve_forever)

TITLE = '[SYSTEM_NAME] front panel'
PORT_ENV, DEFAULT_PORT = '[SYSTEM_ENV]_PORT', 8080   # register the default in system/HOST.md
SIMULATOR = ROOT / 'work/obj/Vsystem_top'             # built by scripts/build.sh
WAVEFORM = ROOT / 'work' / f'waveform-{os.environ.get(PORT_ENV, DEFAULT_PORT)}.fst'
REAL_RATE = None      # progress units per second on the real machine; None runs flat out
PANEL_ACTIONS = ('RESET',)   # argument-free commands the panel may send as-is
CONSOLE_7BIT = False  # True if the console sends parity or bit-7 marks; terminal UIs clear bit 7


def control(body: dict):
    """Validate one POST /api/control object and return its command line(s)."""
    action = body['action']
    if action in PANEL_ACTIONS:
        return action
    if action == 'KEY':
        keys = body.get('keys')
        if not isinstance(keys, list) or not 0 < len(keys) <= 128:
            raise ValueError('expected 1..128 keys')
        return [f'KEY {int_field({"k": key}, "k", 0, 255)}' for key in keys]
    if action == 'CAPTURE':
        return f'CAPTURE {int_field(body, "cycles", 1, 65536, 4096)}'
    return None


def open_runner() -> Runner:
    """Start the simulator and its runner; shared by the web server and the
    in-process terminal front ends (system/_shared/panel_cli.py --direct)."""
    override = os.environ.get('PANEL_SIMULATOR')
    argv = shlex.split(override) if override else [SIMULATOR]
    if not override and not SIMULATOR.exists():
        raise SystemExit(f'simulator not built: {SIMULATOR} (or set PANEL_SIMULATOR)')
    (ROOT / 'work').mkdir(exist_ok=True)
    sim = Simulator(argv, cwd=ROOT, log_path=ROOT / 'work/panel_simulator.log',
                    env={'FST_PATH': str(WAVEFORM)})
    return Runner(sim, lambda units: f'RUN {units}', progress='cycles',
                  real_rate=REAL_RATE, drains=('tx',)).start()


def panel_lines(state: dict) -> list[str]:
    """Rows the terminal UI shows for this machine (registers, lamps, switches)."""
    return [f'cycles {state.get("cycles", 0):>14,}']


def main() -> None:
    parser = argparse.ArgumentParser(description=TITLE)
    parser.add_argument('--port', type=int, default=None, help=f'default: ${PORT_ENV} or {DEFAULT_PORT}')
    parser.add_argument('--bind', default=os.environ.get('PANEL_BIND', '0.0.0.0'))
    args = parser.parse_args()
    runner = open_runner()
    server = make_server(web_root=ROOT / 'host/web', runner=runner, control=control,
                         port=args.port or port_from_env(PORT_ENV, DEFAULT_PORT),
                         bind=args.bind, waveform=WAVEFORM)
    serve_forever(server, runner, TITLE)


if __name__ == '__main__':
    main()
