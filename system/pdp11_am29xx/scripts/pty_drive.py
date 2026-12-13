#!/usr/bin/env python3
"""Drive SIMH's console, and terminals on its DC11 lines, with scripts.

Usage: pty_drive.py [--quit] SCRIPT OUT [--line PORT SCRIPT OUT]... -- SIMH_COMMAND...

The console runs through a pseudo-terminal. Each --line connects a socket
to PORT, where SIMH's DC11 listens without telnet negotiation (SIMH
"attach dci PORT;notelnet"); SIMH gives the first connection line 0, the
next line 1, and so on, so --line options are taken in line order. A line
connects when the console script reaches "connect N" (a dial-in once the
system is up; lines connect in order).

Scripts have the bench's format (tb/sim_main.cpp --script): "expect TEXT"
waits for TEXT in that terminal's output after its previous match, "send
TEXT" types TEXT (escapes \\r, \\n, \\t, \\\\, \\^X for control-X), one
character every 20 ms; other lines are ignored. The scripts run side by
side. Everything each terminal prints goes to its OUT. Exits 1 if an expect times out
(PTY_TIMEOUT seconds, default 300). With --quit, once the scripts are
done SIMH is stopped (^E) and told to quit, so it writes attached files
back (a DECtape image is flushed only on detach); what it prints from the
^E on is left out of OUT.
"""
import os
import pty
import select
import socket
import sys
import time


def unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == '\\' and i + 2 < len(s) and s[i + 1] == '^':
            i += 2
            c = chr(ord(s[i]) & 0o37)         # \^D: control character
        elif c == '\\' and i + 1 < len(s):
            i += 1
            c = {'n': '\n', 'r': '\r', 't': '\t'}.get(s[i], s[i])
        out.append(c)
        i += 1
    return ''.join(out).encode()


def read_script(path):
    steps = []
    for line in open(path).read().splitlines():
        if line.startswith('expect '):
            steps.append(('expect', unescape(line[7:])))
        elif line.startswith('send '):
            steps.append(('send', unescape(line[5:])))
        elif line.startswith('connect '):
            steps.append(('connect', int(line[8:])))
    return steps


class Term:
    def __init__(self, name, script, outp):
        self.name, self.steps, self.fo = name, read_script(script), open(outp, 'wb')
        self.buf, self.pos, self.pending, self.next_send = b'', 0, b'', 0.0
        self.t0 = time.time()

    def feed(self, d):
        self.buf += d
        self.fo.write(d)
        self.fo.flush()

    def advance(self, now):
        """Run the script as far as it can go; True when finished."""
        while True:
            if self.pending:
                if now >= self.next_send:
                    self.write(self.pending[:1])
                    self.pending = self.pending[1:]
                    self.next_send = now + 0.02
                return False
            if not self.steps:
                return True
            op, arg = self.steps[0]
            if op == 'connect':
                self.lines[arg].wanted = True
                self.steps.pop(0)
                continue
            if op == 'send':
                self.pending = arg
                self.steps.pop(0)
                continue
            k = self.buf.find(arg, self.pos)
            if k < 0:
                return False
            self.pos = k + len(arg)
            self.steps.pop(0)
            self.t0 = now


class Console(Term):
    def __init__(self, script, outp, fd):
        super().__init__('console', script, outp)
        self.fd = fd

    def write(self, b):
        os.write(self.fd, b)


class Line(Term):
    def __init__(self, n, port, script, outp):
        super().__init__(f'line {n}', script, outp)
        self.port, self.sock, self.wanted = port, None, False

    def fd(self):
        return self.sock.fileno()

    def write(self, b):
        self.sock.sendall(b)

    def connect(self):
        try:
            self.sock = socket.create_connection(('127.0.0.1', self.port))
            return True
        except OSError:
            return False


def main():
    k = sys.argv.index('--')
    args, cmd = sys.argv[1:k], sys.argv[k + 1:]
    quit_simh = bool(args) and args[0] == '--quit'
    if quit_simh:
        args = args[1:]
    timeout = float(os.environ.get('PTY_TIMEOUT', '300'))
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp(cmd[0], cmd)
    con = Console(args[0], args[1], fd)
    lines, i = [], 2
    while i < len(args):
        assert args[i] == '--line'
        lines.append(Line(len(lines), int(args[i + 1]), args[i + 2], args[i + 3]))
        i += 4
    con.lines = lines
    terms = [con] + lines
    status, alive = 0, True
    while alive:
        now = time.time()
        for ln in lines:
            if ln.sock is None and not (ln.wanted and ln.connect()):
                break                    # connect in line order
        fds = {con.fd: con}
        for ln in lines:
            if ln.sock is not None:
                fds[ln.fd()] = ln
        r, _, _ = select.select(list(fds), [], [], 0.02)
        for f in r:
            try:
                d = os.read(f, 4096) if f == fd else fds[f].sock.recv(4096)
            except OSError:
                d = b''
            if not d:
                if f == fd:
                    alive = False
                continue
            fds[f].feed(d)
        now = time.time()
        done = True
        for t in terms:
            if isinstance(t, Line) and t.sock is None:
                done = False
                t.t0 = now
                continue
            if not t.advance(now):
                done = False
                if now - t.t0 > timeout:
                    sys.stderr.write('pty_drive: %s timed out waiting for %r\n'
                                     % (t.name, t.steps[0][1] if t.steps else t.pending))
                    status, alive = 1, False
        if done:
            break
    end = time.time() + 1
    while time.time() < end:
        r, _, _ = select.select([con.fd] + [ln.fd() for ln in lines if ln.sock], [], [], 0.2)
        for f in r:
            try:
                d = os.read(f, 4096) if f == fd else next(ln for ln in lines if ln.sock and ln.fd() == f).sock.recv(4096)
            except OSError:
                d = b''
            if d:
                (con if f == fd else next(ln for ln in lines if ln.sock and ln.fd() == f)).feed(d)
    if quit_simh and status == 0:
        con.fo.close()
        os.write(fd, b'\x05')
        buf, end, sent = b'', time.time() + 30, False
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.2)
            if not r:
                continue
            try:
                d = os.read(fd, 4096)
            except OSError:
                d = b''
            if not d:
                break                    # SIMH has exited
            buf += d
            if not sent and b'sim>' in buf:
                os.write(fd, b'quit\r')
                sent = True
        exited, end = False, time.time() + 5
        while not exited and time.time() < end:
            exited = os.waitpid(pid, os.WNOHANG) != (0, 0)
            if not exited:
                time.sleep(0.1)
        if not exited:
            sys.stderr.write('pty_drive: SIMH did not quit\n')
            status = 1
            os.kill(pid, 9)
            os.waitpid(pid, 0)
    else:
        os.kill(pid, 9)
        os.waitpid(pid, 0)
    for t in terms:
        t.fo.close()
    sys.exit(status)


if __name__ == '__main__':
    main()
