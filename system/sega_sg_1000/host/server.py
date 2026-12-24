#!/usr/bin/env python3
"""Web front panel for the SG-1000 RTL (convention: system/HOST.md).

All machine state comes from the RTL simulator; this process forwards
joypads, PAUSE, RESET and cartridge images, and hands the sampled video and
audio to the browser.
"""
from __future__ import annotations

import argparse
import os
import shlex
import sys
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent / '_shared'))
from sim_host import (Runner, Simulator, int_field, make_server,  # noqa: E402
                      port_from_env, serve_forever)

TITLE = 'Sega SG-1000'
PORT_ENV, DEFAULT_PORT = 'SG1000_PORT', 8103
SIMULATOR = ROOT / 'work/obj/Vsega_sg_1000'          # built by scripts/build.sh
ROMS = ROOT / 'work/roms'
UPLOAD = ROOT / 'work/uploads/upload.sg'
WAVEFORM = ROOT / 'work' / f'waveform-{os.environ.get(PORT_ENV, DEFAULT_PORT)}.fst'
MAX_CART = 49152
FRAME_RATE = 10_738_635 / (342 * 262 * 2)            # 59.92 Hz
AUDIO_RATE = 10_738_635 // 240
AUDIO_KEEP = AUDIO_RATE // 2                         # newest half second


def cartridges() -> list[str]:
    return sorted(path.name for path in ROMS.glob('*.sg'))


class Media:
    """Collects the screen and a bounded audio buffer after each batch."""

    def __init__(self):
        self.audio = bytearray()
        self.lock = threading.Lock()

    def collect(self, sim, state):
        state['screen'] = sim.command('SCREEN')['screen']
        samples = bytes.fromhex(sim.command('AUDIO')['audio'])
        with self.lock:
            self.audio += samples
            del self.audio[:-AUDIO_KEEP]

    def take_audio(self, body, query):
        with self.lock:
            samples, self.audio = bytes(self.audio), bytearray()
        return 200, {'rate': AUDIO_RATE, 'samples': samples.hex()}


def control(body: dict):
    """Validate one POST /api/control object and return its command line(s)."""
    action = body['action']
    if action == 'RESET':
        return 'RESET'
    if action == 'FRAMES':
        return f'FRAMES {int_field(body, "frames", 1, 600, 1)}'
    if action == 'PAD':
        return f'PAD {int_field(body, "p1", 0, 63, 0)} {int_field(body, "p2", 0, 63, 0)}'
    if action == 'PAUSE':
        if not isinstance(body.get('value'), bool):
            raise ValueError('PAUSE needs "value": true or false')
        return f'PAUSE {int(body["value"])}'
    if action == 'CART':
        name = body.get('name')
        if name not in cartridges():
            raise ValueError('unknown cartridge name')
        return f'CART {ROMS / name}'
    if action == 'CAPTURE':
        return f'CAPTURE {int_field(body, "cycles", 1, 200000, 20000)}'
    return None


def main() -> None:
    parser = argparse.ArgumentParser(description=TITLE)
    parser.add_argument('--port', type=int, default=None, help=f'default: ${PORT_ENV} or {DEFAULT_PORT}')
    parser.add_argument('--bind', default=os.environ.get('PANEL_BIND', '0.0.0.0'))
    parser.add_argument('--cart', default='diagnostic.sg', help='file name in work/roms/')
    args = parser.parse_args()
    override = os.environ.get('PANEL_SIMULATOR')
    argv = shlex.split(override) if override else [SIMULATOR]
    if not override and not SIMULATOR.exists():
        raise SystemExit(f'simulator not built: {SIMULATOR} (run scripts/build.sh)')
    UPLOAD.parent.mkdir(parents=True, exist_ok=True)
    sim = Simulator(argv, cwd=ROOT, log_path=ROOT / 'work/panel_simulator.log',
                    env={'FST_PATH': str(WAVEFORM)})
    media = Media()
    runner = Runner(sim, lambda units: f'FRAMES {units}', progress='frames',
                    real_rate=FRAME_RATE, max_batch=4, collect=media.collect)
    if args.cart in cartridges():
        runner.act(f'CART {ROMS / args.cart}')
    runner.start()

    def upload(body, query):
        if len(body) > MAX_CART:
            raise ValueError(f'cartridge images are at most {MAX_CART} bytes')
        with sim.turn():
            UPLOAD.write_bytes(body)
            return 200, runner.act(f'CART {UPLOAD}')

    server = make_server(
        web_root=ROOT / 'host/web', runner=runner, control=control,
        port=args.port or port_from_env(PORT_ENV, DEFAULT_PORT), bind=args.bind,
        waveform=WAVEFORM,
        get_routes={'/api/roms': lambda body, query: (200, {'roms': cartridges()}),
                    '/api/audio': media.take_audio},
        post_routes={'/api/cart': (upload, MAX_CART)})
    serve_forever(server, runner, TITLE)


if __name__ == '__main__':
    main()
