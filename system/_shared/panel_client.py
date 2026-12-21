#!/usr/bin/env python3
"""Terminal-side access to a system panel (convention: system/HOST.md).

``open_panel`` returns one interface over two transports:

* ``HttpPanel``: a running ``host/server.py``, through the standard HTTP API.
* ``DirectPanel``: the system's own ``host/server.py`` module loaded in this
  process. It starts the simulator with the module's ``open_runner()`` and
  applies controls with the same ``control()`` validation the web server
  uses, so no server is needed.

Only the Python standard library is used.
"""
from __future__ import annotations

import importlib.util
import json
import os
import sys
import http.client
import urllib.parse
from pathlib import Path
from types import ModuleType

HERE = Path(__file__).resolve().parent
SYSTEMS = HERE.parent
sys.path.insert(0, str(HERE))
from sim_host import SimulatorError, apply_control  # noqa: E402


class PanelError(RuntimeError):
    """The panel refused a request or could not be reached."""


def load_system(name: str) -> ModuleType:
    """Import system/<name>/host/server.py without running its main()."""
    path = SYSTEMS / name / 'host' / 'server.py'
    if not path.is_file():
        raise PanelError(f'no host/server.py for system {name!r}')
    spec = importlib.util.spec_from_file_location(f'panel_{name.replace("-", "_")}', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def console_text(state: dict, key: str = 'tx', seven_bit: bool = False) -> str:
    """Decode a console drain: a list of byte values or a string.

    ``seven_bit`` clears bit 7, for teletype-era software that sends mark
    parity or flags string ends with it (MITS BASIC does both).
    """
    value = state.get(key) or ''
    mask = 0x7f if seven_bit else 0xff
    if isinstance(value, list):
        return bytes(b & mask for b in value).decode('latin-1')
    return ''.join(chr(ord(ch) & mask) for ch in str(value)) if seven_bit else str(value)


def text_to_keys(text: str) -> list[int]:
    """Console text as byte values; newlines become CR as on a teletype."""
    return list(text.replace('\r\n', '\r').replace('\n', '\r').encode('latin-1', 'replace'))


class Panel:
    """What every transport offers. ``module`` is the system's server module, if known."""

    title = 'system panel'
    module: ModuleType | None = None
    seven_bit: bool = False       # set from the module's CONSOLE_7BIT or --7bit

    def console(self, state: dict) -> str:
        return console_text(state, seven_bit=self.seven_bit)

    def state(self) -> dict:
        raise NotImplementedError

    def control(self, body: dict) -> dict:
        raise NotImplementedError

    def health(self) -> dict:
        raise NotImplementedError

    def waveform(self) -> tuple[bytes, int] | None:
        raise NotImplementedError

    def where(self) -> str:
        raise NotImplementedError

    def panel_lines(self, state: dict) -> list[str]:
        hook = getattr(self.module, 'panel_lines', None)
        if hook:
            return list(hook(state))
        return [f'{key} {value}' for key, value in sorted(state.items())
                if isinstance(value, (int, float, str, bool)) and key not in ('running', 'tx')]

    def run(self, on: bool) -> dict:
        return self.control({'action': 'RUN', 'value': on})

    def type_text(self, text: str) -> dict:
        """Send console text with the standard KEY action, 128 bytes per request."""
        keys, state = text_to_keys(text), None
        for start in range(0, len(keys), 128):
            state = self.control({'action': 'KEY', 'keys': keys[start:start + 128]})
        return state if state is not None else self.state()

    def close(self) -> None:
        pass


class HttpPanel(Panel):
    def __init__(self, url: str, timeout: float = 30.0, module: ModuleType | None = None):
        self.url, self.timeout, self.module = url.rstrip('/'), timeout, module
        parts = urllib.parse.urlsplit(self.url)
        if parts.scheme != 'http' or not parts.hostname:
            raise PanelError(f'panel URLs are http://host:port, not {url!r}')
        self.host, self.port, self.prefix = parts.hostname, parts.port or 80, parts.path.rstrip('/')
        self.title = getattr(module, 'TITLE', 'system panel')

    def where(self) -> str:
        return self.url

    def _request(self, path: str, body: dict | None = None) -> tuple[bytes, dict]:
        # http.client, not urllib: panels are plain local HTTP, and urllib builds a
        # TLS context on every request (it crashes Windows Python when
        # SSLKEYLOGFILE is set).
        data = None if body is None else json.dumps(body).encode()
        try:
            connection = http.client.HTTPConnection(self.host, self.port, timeout=self.timeout)
            try:
                connection.request('GET' if data is None else 'POST', self.prefix + path, body=data,
                                   headers={'Content-Type': 'application/json'})
                response = connection.getresponse()
                payload, headers = response.read(), dict(response.getheaders())
            finally:
                connection.close()
        except (OSError, http.client.HTTPException) as error:
            raise PanelError(f'cannot reach {self.url}: {error}') from None
        if response.status >= 400:
            try:
                message = json.loads(payload).get('error', response.reason)
            except (ValueError, AttributeError):
                message = response.reason
            raise PanelError(f'{response.status}: {message}')
        return payload, headers

    def _json(self, path: str, body: dict | None = None) -> dict:
        return json.loads(self._request(path, body)[0])

    def state(self) -> dict:
        return self._json('/api/state')

    def control(self, body: dict) -> dict:
        return self._json('/api/control', body)

    def health(self) -> dict:
        return self._json('/api/health')

    def waveform(self) -> tuple[bytes, int] | None:
        try:
            data, headers = self._request('/waveform.fst')
        except PanelError as error:
            if str(error).startswith('404'):
                return None
            raise
        return data, int(headers.get('X-Waveform-Version', 0))


class DirectPanel(Panel):
    """The system's runner in this process; the simulator lives as long as the panel."""

    def __init__(self, module: ModuleType):
        if not hasattr(module, 'open_runner') or not hasattr(module, 'control'):
            raise PanelError('this server.py predates system/HOST.md: no open_runner()/control()')
        self.module = module
        self.title = getattr(module, 'TITLE', 'system panel')
        self.runner = module.open_runner()

    def where(self) -> str:
        return 'in-process simulator'

    def _guard(self, action):
        try:
            return action()
        except (SimulatorError, ValueError, OSError) as error:
            raise PanelError(str(error)) from None

    def state(self) -> dict:
        return self._guard(self.runner.snapshot)

    def control(self, body: dict) -> dict:
        return self._guard(lambda: apply_control(self.runner, self.module.control, body))

    def health(self) -> dict:
        return {'ok': self.runner.sim.alive(), 'running': self.runner.running, 'error': self.runner.error}

    def waveform(self) -> tuple[bytes, int] | None:
        path = getattr(self.module, 'WAVEFORM', None)
        with self.runner.sim.turn():
            version = self.runner.latest.get('captureVersion', 0)
            if not path or not version or not Path(path).exists():
                return None
            return Path(path).read_bytes(), version

    def close(self) -> None:
        self.runner.close()
        self.runner.sim.close()


def default_url(module: ModuleType | None) -> str:
    if os.environ.get('PANEL_URL'):
        return os.environ['PANEL_URL']
    port = 8080
    if module is not None and hasattr(module, 'PORT_ENV'):
        port = int(os.environ.get(module.PORT_ENV, getattr(module, 'DEFAULT_PORT', 8080)))
    return f'http://127.0.0.1:{port}'


def open_panel(system: str | None = None, url: str | None = None, direct: bool = False,
               timeout: float = 30.0, seven_bit: bool | None = None) -> Panel:
    """Connect by HTTP (default) or, with ``direct``, run the system in-process."""
    module = load_system(system) if system else None
    if direct:
        if module is None:
            raise PanelError('--direct needs --system NAME')
        panel = DirectPanel(module)
    else:
        panel = HttpPanel(url or default_url(module), timeout, module)
    panel.seven_bit = bool(getattr(module, 'CONSOLE_7BIT', False)) if seven_bit is None else seven_bit
    return panel
