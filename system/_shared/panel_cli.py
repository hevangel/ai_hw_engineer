#!/usr/bin/env python3
"""Command-line front panel for any system that follows system/HOST.md.

Talks to a running host/server.py over HTTP, or with --direct runs the
system's simulator in this process (no server). Examples:

    panel_cli.py --system altair_8800 status
    panel_cli.py --system altair_8800 run
    panel_cli.py --system altair_8800 type "PRINT 2+2" --cr
    panel_cli.py --system altair_8800 wait --for "OK" --timeout 30
    panel_cli.py --system altair_8800 control '{"action": "RESET"}'
    panel_cli.py --system altair_8800 capture --cycles 4096 -o capture.fst
    panel_cli.py --system altair_8800 --direct repl      # one simulator for many commands
    panel_cli.py --system altair_8800 --direct tui

In --direct mode each invocation starts a new simulator, so use repl (or
pipe commands into it) for a sequence of commands. --json prints raw replies
for scripts and agents. Exit status: 0 success, 1 request refused or
timed out, 2 usage error.
"""
from __future__ import annotations

import argparse
import json
import shlex
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from panel_client import Panel, PanelError, open_panel  # noqa: E402


class Output:
    """Human or JSON output; console bytes always go to stdout as they arrive."""

    def __init__(self, as_json: bool):
        self.as_json = as_json

    def state(self, panel: Panel, state: dict) -> None:
        if self.as_json:
            print(json.dumps(state), flush=True)
            return
        text = panel.console(state)
        if text:
            sys.stdout.write(text if text.endswith(('\n', '\r')) else text + '\n')
        status = 'running' if state.get('running') else 'stopped'
        if state.get('runnerError'):
            status += f' (error: {state["runnerError"]})'
        print(f'[{status}]', '  '.join(panel.panel_lines(state)), flush=True)

    def value(self, payload) -> None:
        print(json.dumps(payload) if self.as_json else payload, flush=True)


def build_commands(parser: argparse.ArgumentParser | None = None) -> argparse.ArgumentParser:
    parser = parser or argparse.ArgumentParser(prog='', add_help=False, exit_on_error=False)
    commands = parser.add_subparsers(dest='command', metavar='COMMAND')
    commands.add_parser('status', help='show the machine state and new console output')
    commands.add_parser('health', help='simulator process and runner status')
    commands.add_parser('run', help='start the simulation (RUN true)')
    commands.add_parser('stop', help='stop the simulation (RUN false)')
    control = commands.add_parser('control', help='send one /api/control JSON object')
    control.add_argument('body', help='for example \'{"action": "RESET"}\'')
    typed = commands.add_parser('type', help='send text to the console (KEY action)')
    typed.add_argument('text')
    typed.add_argument('--cr', action='store_true', help='append a carriage return')
    wait = commands.add_parser('wait', help='poll until console text appears or progress reaches a count')
    wait.add_argument('--for', dest='text', help='console text to wait for')
    wait.add_argument('--until', type=int, help='wait until FIELD >= this value')
    wait.add_argument('--field', default='cycles', help='progress field for --until (default: cycles)')
    wait.add_argument('--timeout', type=float, default=60.0, help='seconds (default: 60)')
    capture = commands.add_parser('capture', help='record a waveform and optionally save the FST')
    capture.add_argument('--cycles', type=int, default=4096)
    capture.add_argument('-o', '--output', help='write the FST here')
    commands.add_parser('repl', help='read commands from the terminal or stdin')
    commands.add_parser('tui', help='full-screen terminal panel')
    return parser


def parse_line(parser: argparse.ArgumentParser, line: str) -> argparse.Namespace:
    """Parse one REPL/TUI line. JSON after "control" (or a bare {...} line) is kept verbatim."""
    stripped = line.strip()
    if stripped.startswith('{'):
        return argparse.Namespace(command='control', body=stripped)
    verb, _, rest = stripped.partition(' ')
    if verb == 'control':
        if not rest.strip():
            raise PanelError('control needs a JSON object')
        return argparse.Namespace(command='control', body=rest.strip())
    return parser.parse_args(shlex.split(stripped))


def wait_for(panel: Panel, out: Output, text: str | None, until: int | None, field: str,
             timeout: float) -> int:
    if text is None and until is None:
        raise PanelError('wait needs --for TEXT or --until N')
    seen, deadline = '', time.monotonic() + timeout
    while True:
        state = panel.state()
        chunk = panel.console(state)
        seen += chunk
        if chunk and not out.as_json:
            sys.stdout.write(chunk)
            sys.stdout.flush()
        if text is not None and text in seen:
            break
        if until is not None and state.get(field, 0) >= until:
            break
        if time.monotonic() > deadline:
            raise PanelError(f'timed out after {timeout:g} s')
        time.sleep(0.1)
    if out.as_json:
        print(json.dumps({**state, 'tx': list(seen.encode('latin-1')), 'matched': True}), flush=True)
    elif seen and not seen.endswith(('\n', '\r')):
        print(flush=True)
    return 0


def execute(panel: Panel, out: Output, args: argparse.Namespace) -> int:
    command = args.command
    if command == 'status':
        out.state(panel, panel.state())
    elif command == 'health':
        out.value(panel.health())
    elif command in ('run', 'stop'):
        out.state(panel, panel.run(command == 'run'))
    elif command == 'control':
        try:
            body = json.loads(args.body)
        except json.JSONDecodeError as error:
            raise PanelError(f'control body is not JSON: {error}') from None
        out.state(panel, panel.control(body))
    elif command == 'type':
        out.state(panel, panel.type_text(args.text + ('\r' if args.cr else '')))
    elif command == 'wait':
        return wait_for(panel, out, args.text, args.until, args.field, args.timeout)
    elif command == 'capture':
        state = panel.control({'action': 'CAPTURE', 'cycles': args.cycles})
        version = state.get('captureVersion', 0)
        result = {'captureVersion': version}
        if args.output:
            capture = panel.waveform()
            if capture is None:
                raise PanelError('the panel reported no waveform after CAPTURE')
            Path(args.output).write_bytes(capture[0])
            result['file'] = args.output
            result['bytes'] = len(capture[0])
        out.value(result if out.as_json else '  '.join(f'{k}={v}' for k, v in result.items()))
    elif command == 'repl':
        return repl(panel, out)
    elif command == 'tui':
        from panel_tui import run_tui
        return run_tui(panel)
    else:
        raise PanelError('no command given')
    return 0


def repl(panel: Panel, out: Output) -> int:
    parser = build_commands()
    interactive = sys.stdin.isatty()
    if interactive:
        print(f'{panel.title} ({panel.where()}). Commands: status run stop control type wait '
              'capture health, or a {...} control object; "help"; "quit".', flush=True)
    failures = 0
    while True:
        if interactive:
            sys.stdout.write('panel> ')
            sys.stdout.flush()
        line = sys.stdin.readline()
        if not line:
            break
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if line in ('quit', 'exit'):
            break
        if line == 'help':
            parser.print_help()
            continue
        try:
            args = parse_line(parser, line)
            if args.command in ('repl', 'tui'):
                raise PanelError(f'{args.command} cannot run inside the REPL')
            execute(panel, out, args)
        except (PanelError, argparse.ArgumentError, ValueError) as error:
            failures += 1
            print(f'error: {error}', file=sys.stderr, flush=True)
        except SystemExit:          # argparse usage error in a REPL line
            failures += 1
    return 1 if failures and not interactive else 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0],
                                     epilog=__doc__.split('\n\n', 1)[1],
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--system', help='system folder name, for its port, panel rows and --direct')
    parser.add_argument('--url', help='panel URL (default: $PANEL_URL or the system\'s port)')
    parser.add_argument('--direct', action='store_true', help='run the simulator in this process')
    parser.add_argument('--json', action='store_true', help='print raw JSON replies')
    parser.add_argument('--timeout', type=float, default=30.0, help='HTTP timeout in seconds')
    parser.add_argument('--7bit', dest='seven_bit', action='store_true', default=None,
                        help='clear bit 7 of console output (default: the system\'s CONSOLE_7BIT)')
    build_commands(parser)
    args = parser.parse_args(argv)
    if not args.command:
        parser.print_help()
        return 2
    try:
        panel = open_panel(args.system, args.url, args.direct, args.timeout, args.seven_bit)
    except PanelError as error:
        print(f'error: {error}', file=sys.stderr)
        return 2
    try:
        return execute(panel, Output(args.json), args)
    except PanelError as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130
    finally:
        panel.close()


if __name__ == '__main__':
    sys.exit(main())
