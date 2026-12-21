#!/usr/bin/env python3
"""Full-screen terminal panel for any system that follows system/HOST.md.

Start it through the CLI, which picks the transport:

    panel_cli.py --system NAME tui              # a running host/server.py
    panel_cli.py --system NAME --direct tui     # the simulator in this process

Keys: r run/stop, i type to the console (Enter sends a line ending in CR,
Esc leaves), : run a CLI command (control {...}, type TEXT, capture -o F.fst,
status), c capture a 4096-cycle waveform, ? help, q quit.

Rendering and key handling are pure functions (``render``, ``handle_key``)
so they can be tested without a terminal. A worker thread does all panel
I/O, so the screen stays responsive while a control waits for a batch.
Uses the standard ``curses`` module (Linux, macOS, WSL and the project
image; on native Windows install ``windows-curses``).
"""
from __future__ import annotations

import queue
import sys
import threading
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from panel_client import Panel, PanelError  # noqa: E402

POLL_SECONDS = 0.1
MAX_CONSOLE_LINES = 2000
HELP = [
    'r      run / stop the simulation',
    'i      type to the console; Enter sends the line with CR, Esc returns',
    ':      CLI command: control {"action": ...} (or just {...}) | type TEXT [--cr] | run | stop',
    '       | capture [--cycles N] [-o FILE] | status',
    'c      capture a 4096-cycle waveform',
    '?      show or hide this help        q   quit',
]


@dataclass
class Model:
    title: str
    where: str
    state: dict = field(default_factory=dict)
    console: list[str] = field(default_factory=list)
    partial: str = ''
    mode: str = 'normal'          # normal | type | command
    entry: str = ''
    message: str = ''
    error: str = ''
    connected: bool = False
    show_help: bool = False
    quit: bool = False


def feed_console(model: Model, text: str) -> None:
    """Append console output; CR, LF and CRLF all end a line, BS erases."""
    if not text:
        return
    text = text.replace('\r\n', '\n').replace('\r', '\n')
    for char in text:
        if char == '\n':
            model.console.append(model.partial)
            model.partial = ''
        elif char in '\b\x7f':
            model.partial = model.partial[:-1]
        elif char == '\t' or char >= ' ':
            model.partial += char
    del model.console[:-MAX_CONSOLE_LINES]


def handle_key(model: Model, key: str):
    """Update the model for one key; return an action tuple for the worker, or None.

    Keys are one-character strings, or 'ENTER', 'ESC', 'BACKSPACE'.
    """
    if model.mode in ('type', 'command'):
        if key == 'ESC':
            model.mode, model.entry = 'normal', ''
        elif key == 'BACKSPACE':
            model.entry = model.entry[:-1]
        elif key == 'ENTER':
            line, model.entry = model.entry, ''
            if model.mode == 'type':
                return ('type', line + '\r')
            model.mode = 'normal'
            return ('command', line) if line.strip() else None
        elif len(key) == 1 and key >= ' ':
            model.entry += key
        return None
    if key == 'q':
        model.quit = True
    elif key == 'r':
        return ('run', not model.state.get('running', False))
    elif key == 'i':
        model.mode, model.entry = 'type', ''
    elif key == ':':
        model.mode, model.entry = 'command', ''
    elif key == 'c':
        return ('command', 'capture --cycles 4096')
    elif key == '?':
        model.show_help = not model.show_help
    return None


def render(model: Model, panel_lines: list[str], width: int, height: int) -> list[tuple[str, str]]:
    """The whole screen as (text, style) rows; style is header|accent|dim|error|normal."""
    width, rows = max(width, 20), []

    def add(text, style='normal'):
        rows.append((text[:width - 1].ljust(width - 1), style))

    state = model.state
    status = ('OFFLINE' if not model.connected else
              'ERROR' if state.get('runnerError') else
              'RUN' if state.get('running') else 'STOP')
    add(f' {model.title} [{status}]  {model.where}', 'header')
    for line in panel_lines:
        add(' ' + line, 'accent')
    add(' ' + '─' * (width - 3), 'dim')
    footer = 3
    body = max(1, height - len(rows) - footer)
    if model.show_help:
        lines = HELP[:body]
        for line in lines:
            add(' ' + line)
    else:
        lines = (model.console + [model.partial])[-body:]
        for line in lines:
            add(' ' + line)
    for _ in range(body - len(lines)):
        add('')
    add(' ' + '─' * (width - 3), 'dim')
    note = model.error or state.get('runnerError') or model.message
    add(' ' + str(note or ''), 'error' if model.error or state.get('runnerError') else 'dim')
    if model.mode == 'type':
        add(f' type> {model.entry}_')
    elif model.mode == 'command':
        add(f' :{model.entry}_')
    else:
        add(' r run/stop  i type  : command  c capture  ? help  q quit', 'dim')
    return rows[:height]


class Worker(threading.Thread):
    """Polls the panel and performs actions off the UI thread."""

    def __init__(self, panel: Panel, model: Model):
        super().__init__(name='panel-tui', daemon=True)
        self.panel, self.model = panel, model
        self.lock = threading.Lock()
        self.actions: queue.Queue = queue.Queue()
        self.stopped = threading.Event()

    def apply(self, state: dict, message: str | None = None) -> None:
        with self.lock:
            self.model.state = state
            self.model.connected = True
            self.model.error = ''
            feed_console(self.model, self.panel.console(state))
            if message is not None:
                self.model.message = message

    def perform(self, action) -> None:
        kind, value = action
        if kind == 'run':
            self.apply(self.panel.run(value), 'running' if value else 'stopped')
        elif kind == 'type':
            self.apply(self.panel.type_text(value))
        elif kind == 'command':
            self.command(value)

    def command(self, line: str) -> None:
        from panel_cli import build_commands, parse_line
        import argparse
        import json
        try:
            args = parse_line(build_commands(), line)
        except (argparse.ArgumentError, ValueError, SystemExit) as error:
            raise PanelError(f'bad command: {line} ({error})') from None
        if args.command in ('run', 'stop'):
            self.perform(('run', args.command == 'run'))
        elif args.command == 'status':
            self.apply(self.panel.state(), 'refreshed')
        elif args.command == 'control':
            try:
                body = json.loads(args.body)
            except json.JSONDecodeError as error:
                raise PanelError(f'control body is not JSON: {error}') from None
            self.apply(self.panel.control(body), f'sent {body.get("action")}')
        elif args.command == 'type':
            self.apply(self.panel.type_text(args.text + ('\r' if args.cr else '')))
        elif args.command == 'capture':
            state = self.panel.control({'action': 'CAPTURE', 'cycles': args.cycles})
            note = f'captured {args.cycles} cycles (version {state.get("captureVersion")})'
            if args.output:
                capture = self.panel.waveform()
                if capture is None:
                    raise PanelError('no waveform after CAPTURE')
                Path(args.output).write_bytes(capture[0])
                note += f' -> {args.output}'
            elif self.panel.where().startswith('http'):
                note += f'; Surfer: {self.panel.where()}/ or {self.panel.where()}/waveform.fst'
            self.apply(state, note)
        else:
            raise PanelError(f'{args.command} is not available in the TUI')

    def run(self) -> None:
        while not self.stopped.is_set():
            try:
                while True:
                    self.perform(self.actions.get_nowait())
            except queue.Empty:
                pass
            except PanelError as error:
                with self.lock:
                    self.model.error = str(error)
            try:
                self.apply(self.panel.state())
            except PanelError as error:
                with self.lock:
                    self.model.connected = False
                    self.model.error = str(error)
            self.stopped.wait(POLL_SECONDS)


def _key_name(key) -> str | None:
    import curses
    if isinstance(key, str):
        return {'\n': 'ENTER', '\r': 'ENTER', '\x1b': 'ESC', '\x7f': 'BACKSPACE', '\b': 'BACKSPACE'}.get(key, key)
    return {curses.KEY_ENTER: 'ENTER', curses.KEY_BACKSPACE: 'BACKSPACE'}.get(key)


def run_tui(panel: Panel) -> int:
    try:
        import curses
    except ImportError:
        print('error: the TUI needs the curses module (use the project image or WSL, '
              'or install windows-curses)', file=sys.stderr)
        return 2
    model = Model(panel.title, panel.where())
    worker = Worker(panel, model)
    worker.start()

    def loop(screen) -> None:
        curses.curs_set(0)
        screen.timeout(50)
        styles = {'header': curses.A_REVERSE | curses.A_BOLD, 'accent': curses.A_BOLD,
                  'dim': curses.A_DIM, 'error': curses.A_BOLD, 'normal': curses.A_NORMAL}
        if curses.has_colors():
            curses.start_color()
            curses.use_default_colors()
            curses.init_pair(1, curses.COLOR_RED, -1)
            styles['error'] |= curses.color_pair(1)
        while not model.quit:
            height, width = screen.getmaxyx()
            with worker.lock:
                rows = render(model, panel.panel_lines(model.state) if model.state else [],
                              width, height)
            screen.erase()
            for y, (text, style) in enumerate(rows):
                try:
                    screen.addstr(y, 0, text, styles[style])
                except curses.error:
                    pass
            screen.refresh()
            try:
                key = screen.get_wch()
            except curses.error:
                continue
            name = _key_name(key)
            if name is None:
                continue
            with worker.lock:
                action = handle_key(model, name)
            if action:
                worker.actions.put(action)

    try:
        curses.wrapper(loop)
    finally:
        worker.stopped.set()
        worker.join(timeout=5)
    return 0


if __name__ == '__main__':
    print('Start the TUI through panel_cli.py: panel_cli.py --system NAME [--direct] tui', file=sys.stderr)
    sys.exit(2)
