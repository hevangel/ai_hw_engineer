#!/usr/bin/env python3
"""Drive SIMH's console through a pseudo-terminal with a console script.

Usage: pty_drive.py SCRIPT OUT -- SIMH_COMMAND...

SCRIPT has the bench's format (tb/sim_main.cpp --script): "expect TEXT"
waits for TEXT in the output after the previous match, "send TEXT" types
TEXT (escapes \\r, \\n, \\t, \\\\), one character every 20 ms; other lines are
ignored. Everything SIMH prints goes to OUT. Exits 1 if an expect times out
(PTY_TIMEOUT seconds, default 300).
"""
import os
import pty
import select
import sys
import time


def unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == '\\' and i + 1 < len(s):
            i += 1
            c = {'n': '\n', 'r': '\r', 't': '\t'}.get(s[i], s[i])
        out.append(c)
        i += 1
    return ''.join(out).encode()


def main():
    k = sys.argv.index('--')
    script, outp, cmd = sys.argv[1], sys.argv[2], sys.argv[k + 1:]
    timeout = float(os.environ.get('PTY_TIMEOUT', '300'))
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp(cmd[0], cmd)
    buf, pos = b'', 0
    fo = open(outp, 'wb')

    def pump(t):
        nonlocal buf
        r, _, _ = select.select([fd], [], [], t)
        if not r:
            return True
        try:
            d = os.read(fd, 4096)
        except OSError:
            return False
        if not d:
            return False
        buf += d
        fo.write(d)
        fo.flush()
        return True

    status = 0
    for line in open(script).read().splitlines():
        if line.startswith('expect '):
            want = unescape(line[7:])
            t0 = time.time()
            while buf.find(want, pos) < 0:
                if not pump(0.2) or time.time() - t0 > timeout:
                    sys.stderr.write('pty_drive: timeout waiting for %r\n' % want)
                    status = 1
                    break
            if status:
                break
            pos = buf.find(want, pos) + len(want)
        elif line.startswith('send '):
            for c in unescape(line[5:]):
                os.write(fd, bytes([c]))
                time.sleep(0.02)
                pump(0)
    t0 = time.time()
    while time.time() - t0 < 1 and pump(0.2):
        pass
    os.kill(pid, 9)
    os.waitpid(pid, 0)
    fo.close()
    sys.exit(status)


if __name__ == '__main__':
    main()
