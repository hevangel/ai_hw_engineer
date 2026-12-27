#!/usr/bin/env python3
"""A stand-in simulator speaking the system/HOST.md line protocol.

Used by the sim_host tests and by the system template before a system has
RTL. It models a machine whose only state is a cycle counter and a console:

    STATE            reply with the state
    RUN <n>          advance n cycles (STUB_NS_PER_CYCLE of real work each)
    KEY <byte>       echo the byte to the console output drain "tx"
    CAPTURE <n>      run n cycles and write a waveform file (FST_PATH)
    QUIT             exit without replying

Any other command replies {"error": ...}. "tx" is emptied by every reply.
"""
import json
import os
import sys
import time

NS_PER_CYCLE = float(os.environ.get('STUB_NS_PER_CYCLE', '50'))
FST_PATH = os.environ.get('FST_PATH', 'stub-waveform.fst')


def main():
    cycles, capture_version, tx = 0, 0, []

    def run(count):
        nonlocal cycles
        deadline = time.perf_counter() + count * NS_PER_CYCLE * 1e-9
        while time.perf_counter() < deadline:
            pass
        cycles += count

    for line in sys.stdin:
        words = line.split()
        verb, args = (words[0], words[1:]) if words else ('', [])
        try:
            if verb == 'QUIT':
                return
            if verb == 'STATE':
                pass
            elif verb == 'RUN':
                run(min(int(args[0]), 100_000_000))
            elif verb == 'KEY':
                tx.append(int(args[0]) & 0xff)
            elif verb == 'CAPTURE':
                run(int(args[0]))
                with open(FST_PATH + '.tmp', 'wb') as file:
                    file.write(b'STUBFST' + cycles.to_bytes(8, 'little'))
                os.replace(FST_PATH + '.tmp', FST_PATH)
                capture_version += 1
            else:
                raise ValueError(f'unknown command {verb!r}')
            reply = {'cycles': cycles, 'captureVersion': capture_version, 'tx': tx}
            tx = []
        except (ValueError, IndexError) as error:
            reply = {'error': str(error)}
        sys.stdout.write(json.dumps(reply) + '\n')
        sys.stdout.flush()


if __name__ == '__main__':
    main()
