# System host interface: web panel ↔ RTL simulator

How a system's browser front panel connects to its RTL simulation. New
systems follow this convention; existing systems move to it one at a time
(see [Existing systems](#existing-systems)). The reference implementation
is [`_shared/sim_host.py`](_shared/sim_host.py), and the
[system template](_template/host/) uses it.

```
 browser (host/web/)                host/server.py (Python stdlib)              RTL simulator
┌───────────────────┐  HTTP JSON   ┌──────────────────────────────────┐ stdin  ┌────────────────┐
│ panel, console,   │ ───────────▶ │ make_server: static files, API,  │ ─────▶ │ Verilator (or  │
│ screen, Surfer    │ ◀─────────── │ /waveform.fst, /surfer/          │ ◀───── │ xezim) binary, │
│ iframe            │  poll state  │ Runner thread: RUN batches, pace │ stdout │ one process    │
└───────────────────┘              └──────────────────────────────────┘ 1 line └────────────────┘
                                                                         each
```

## Rules

1. **One persistent simulator process** per panel, started by
   `host/server.py` and kept for the panel's lifetime. Machine state lives
   only in the RTL; the host forwards controls, keys and media and adds no
   emulation.
2. **Line protocol.** The host writes one command line to stdin and reads
   exactly one JSON object line from stdout. Diagnostics go to stderr, which
   the host sends to a log under `work/`.
3. **The host paces the simulation, not the browser.** A background `Runner`
   issues run commands in batches of about 20 ms of wall time and stops at
   real-machine speed when the RTL is faster. Browser polling only refreshes
   the view. This is the main finding of the [performance audit](#performance-audit).
4. **Standard HTTP API** (below), served by `ThreadingHTTPServer` from the
   standard library. No web framework, WebSocket or build step.
5. **Browser polls with a chained `setTimeout`**, never `setInterval`, so
   requests cannot pile up behind a slow simulator.
6. **Safety checks:** same-origin POSTs only, bounded body sizes, every
   control field validated before it becomes a command line, and Surfer
   paths confined to its webapp directory.

## Simulator line protocol

| Command | Meaning |
|---|---|
| `STATE` | Reply with the current state; no simulation. |
| `RUN <n>` | Advance `n` units and reply. The unit is the system's own: clock steps, instructions or video frames (the NES uses `FRAMES <n>`). |
| `CAPTURE <n>` | Run `n` units while tracing, write the FST atomically (`.tmp`, then rename) to `$FST_PATH`, increment `captureVersion`, reply. |
| `QUIT` | Exit without replying. |
| system-specific | Panel switches, `KEY <byte>`, media (`TAPE <path>`), screen or memory reads. Arguments are integers or host-validated paths. |

Every reply is one JSON object on one line:

- A counter of the run unit (for example `cycles` or `frames`). The runner
  uses it for pacing, so it must increase monotonically while running.
- `captureVersion` once waveform capture exists (0 before the first capture).
- **Drains**: output the simulator empties on every reply, such as console
  bytes (`tx`). The runner concatenates drains across batches and the HTTP
  layer delivers each byte exactly once, so the panel must *append* them,
  never replace.
- An error is `{"error": "<message>"}`. The simulator stays ready for the
  next command.

Keep replies small. Bulk data (a framebuffer, a memory window) is a separate
command, fetched in the runner's `collect` hook only when the panel shows it.

## Host server (`host/server.py`)

Build it from [`_shared/sim_host.py`](_shared/sim_host.py); start from
[`_template/host/server.py`](_template/host/server.py).

- `Simulator(argv, cwd=, env=, log_path=)` wraps the process and protocol.
  `command(line)` returns the reply dict and raises `SimulatorError` when the
  simulator reports an error or exits. Use `with sim.turn():` to keep several
  commands together.
- `Runner(sim, run_command, progress=, real_rate=, drains=, collect=)` runs
  batches in a background thread. Set `real_rate` to the real machine's
  units per second (for the Altair, 2 000 000 clock steps) to run at real
  speed; `None` runs as fast as the RTL allows. `act(lines)` runs control
  commands between batches; a control waits for at most one batch.
- `make_server(web_root=, runner=, control=, port=, waveform=, get_routes=,
  post_routes=)` builds the HTTP server. `control(body)` validates one
  `/api/control` object and returns a command line, a list of them, or
  `None` for an unknown action. `int_field()` checks bounded integers and
  rejects booleans.

## HTTP API

| Request | Reply |
|---|---|
| `GET /` and static files | `host/web/` |
| `GET /api/state` | Latest state, plus drains since the last reply and `running`; `runnerError` if the runner stopped on an error |
| `GET /api/health` | `{"ok", "running", "error"}`, for scripts and tests |
| `POST /api/control` | `{"action": ...}`. Standard actions are `RUN` (with `"value": true/false`) and `STATE`; the system defines the rest. Replies with the state after the action. |
| `GET`/`HEAD /waveform.fst` | Latest capture with an `X-Waveform-Version` header, or 404 before the first capture |
| `GET /surfer/...` | Surfer webapp from `/opt/surfer/webapp` (`$SURFER_WEBAPP`) |
| extra `/api/<name>` | System-specific uploads and reads (tape, disk, ROM list, font) through `get_routes`/`post_routes`, each POST route with its own byte limit |

Errors are JSON `{"error": ...}`: 400 for a bad request, 403 for a
cross-origin POST, 404 for an unknown endpoint, 413 for an oversized body,
and 500 when the simulator fails. API replies carry
`Cache-Control: no-store`.

## Browser panel (`host/web/`)

- Plain `index.html`, `app.js` and `style.css`, served as-is.
- Poll `/api/state` with a chained `setTimeout`; 60–120 ms is a display
  choice and does not change simulation speed.
- Apply the state returned by every `POST /api/control` too, and append
  drains from both.
- Waveform: after `CAPTURE`, load Surfer in an iframe at
  `/surfer/?load_url=<origin>/waveform.fst?capture=<captureVersion>`. Then
  wait for `contentWindow.inject_message`, and post
  `{command: 'InjectMessage', message: JSON.stringify({LoadCommandFromData: <bytes of "variable_add TOP.<top>.<signal>" lines>})}`
  to the same origin to add the signal preset. The template's `app.js` has
  the complete loader. Surfer's own image setup is in
  [docs/surfer/self-hosted-web.md](../docs/surfer/self-hosted-web.md).
- README screenshots follow [TEMPLATE.md](TEMPLATE.md).

## Ports and environment

| Variable | Meaning |
|---|---|
| `<SYSTEM>_PORT` | HTTP port, for example `ALTAIR_PORT`. `new_system.sh` writes the prefix (`[SYSTEM_ENV]`) into the template. |
| `PANEL_BIND` | Bind address; `0.0.0.0` by default so Docker port publishing works. Outside Docker, bind `127.0.0.1`. |
| `PANEL_SIMULATOR` | Replaces the simulator command line, for example with the protocol stub |
| `FST_PATH` | Where the simulator writes captures; set by the host |

The server listens without authentication. The Docker port mapping is the
trust boundary; publish it on `127.0.0.1` only.

Choose a default port not in this registry and add it here. Defaults in
use today:

| Port | Systems |
|---|---|
| 8080 | [Early computer studies](_shared/early/README.md), altair_8800, apple_ii, apple_iie, commodore_64, ibm_s360_model30, mark_8, micral_n, nes, pdp8_am29xx, scelbi_8b, scelbi_8h, snes, space_invaders — these clash if run together |
| 8082 | intel_sim8_01 |
| 8088 | ibm_pc, ibm_pc_xt_5160 (clash) |
| 8090, 8097, 8099, 8111 | pdp1_am29xx, pdp7_am29xx, pdp10_am29xx, pdp11_am29xx |
| 8103 | sega_sg_1000 |
| 8320–8399 | ibm_s360 models 20–195 (`8300 + model` where it fits; model 195 uses 8399) |
| 8220 | datapoint_2200 |
| 8286 | ibm_pc_at_5170 (`--port`) |
| 8530 | ibm_ps2_model30 |
| 18097 | busicom_141pf (test script default) |

## Existing systems

As of December 2026, 35 systems have a `host/server.py`. All of them predate
this convention, and none uses `sim_host.py` yet. They share its process
model, but differ in:

| Difference | Systems |
|---|---|
| Browser polling paces the simulation (`POLL` → one `RUN`/`FRAMES` batch per request) | all with a run mode; the cost is measured below |
| `setInterval` polling, which can overlap requests | altair_8800, apple_iie, busicom_141pf, commodore_64, ibm_pc, ibm_pc_at_5170, ibm_pc_xt_5160, ibm_ps2_model30, ibm_s360_model30, mark_8, micral_n, scelbi_8b, scelbi_8h, space_invaders |
| `/api/command` instead of `/api/control` | pdp1/7/10/11_am29xx |
| A single `/api` taking `{cmd}` passed straight to the simulator, with no validation; non-JSON replies | pdp8_am29xx |
| `/api/panel` + `/api/capture` | ibm_s360_model* |
| File transport (`work/front_panel.keys`, `.reset`, `.frame`) instead of pipes | apple_ii, apple_iie |
| C DPI bridge with CLI/TUI clients; no `server.py` | busicom_141pf |
| No waveform capture | apple_ii, apple_iie, intel_sim8_01, mark_8, pdp7/8/10/11_am29xx, scelbi_8b, scelbi_8h |
| Origin check on POSTs (the rest accept cross-origin POSTs) | apple_ii, apple_iie, ibm_s360_model* |

Move a system to `sim_host.py` in that system's own branch and run its
regressions and real-software checks there. The browser API can keep its
endpoint names through `get_routes`/`post_routes` where scripts depend on
them. The file-transport and DPI systems are reasonable exceptions while
their simulator cannot speak the line protocol; record the reason in the
system's spec.

## Performance audit

Question: is the current pattern (stdlib HTTP, JSON, polling, pipes) the
fastest practical way to run a panel? Measured on 2026-12-20 with
[`scripts/bench_host_interface.py`](../scripts/bench_host_interface.py)
against the systems' own simulators and `server.py`. The machine was a
32-thread Docker host shared with other containers, so absolute speeds
varied between runs: Altair free-run 2.1–3.3 M clocks/s, NES 11–14 frames/s
over three runs. Compare figures within a row group, which come from one run.

**Where the time goes (pipe and HTTP, no simulation):**

| Cost | Altair 8800 | NES |
|---|---|---|
| `STATE` pipe round trip | 0.11 ms (415 B) | 0.09 ms (159 B) |
| `GET /api/state`, machine stopped | 0.7–1.5 ms | 1.5–2.3 ms |
| Bulk read per poll | — | `SCREEN` 82 KB hex JSON, 0.4–0.7 ms; `AUDIO` + `MEM` 0.3 ms |
| One simulation batch | `RUN 40000`: 12–18 ms | `FRAMES 1`: 64–123 ms |

The transport costs 1–2 ms against 12–120 ms of simulation per batch.
Replacing it with WebSockets or binary frames could save at most those
1–2 ms (2–10% here). That is not worth a non-stdlib dependency.

**Emulated speed, relative to the real machine (Altair 2 MHz, NES 60.1 fps):**

| How the simulator is driven | Altair 8800 | NES |
|---|---|---|
| Free-running over the pipe (ceiling) | 1.64× | 0.24× (14.2 fps) |
| Shipped `server.py`, shipped browser polling | **0.17×** (`setInterval` 120 ms) | **0.13×** (7.7 fps; `setTimeout` 60 ms) |
| Shipped `server.py`, chained 120 ms polling | 0.15× | — |
| Shipped `server.py`, back-to-back polling | 1.48× | 0.23× |
| `sim_host` Runner, unpaced, 120/60 ms polling | **1.64×** | **0.24× (14.6 fps)** |
| `sim_host` Runner, paced to `real_rate` | **1.001×** | — (RTL slower than real) |
| `GET /api/state` while running: shipped → Runner | 13.9 ms → 1.3 ms | 70 ms → 1.5 ms |
| Control command while running (Runner) | 13–21 ms (one batch) | 68 ms (one frame) |

Findings:

1. **Polling-driven simulation is the bottleneck.** The shipped servers run
   the RTL only inside a poll, so the simulator sits idle between polls.
   The Altair panel ran at 17% of real speed although its RTL can reach
   164%. The NES panel reached about half of what its RTL can do.
2. **The transport is not the bottleneck.** Back-to-back polling through
   the same HTTP/JSON stack nearly reaches the ceiling (1.48× of 1.64×;
   0.23× of 0.24×).
3. **A background runner reaches the ceiling and decouples display from
   speed.** State polls return the latest snapshot in about 1.5 ms, and a
   control waits for at most one batch. Pacing holds real speed to within
   0.1%.
4. **`setInterval` polling can overlap.** It did not here (one request in
   flight) because each batch was shorter than the interval. A slower
   simulator queues requests on the lock.
5. The NES is limited by RTL speed (64–123 ms per frame). Making it faster
   is simulator work (Verilator options, threads, RTL structure), not host
   work.

Reproduce (in the project image; build each system first with its
`scripts/build.sh`; the Altair needs `work/4kbas32.tap` from its
`fetch_firmware.py`, the NES its `fetch_roms.py`):

```sh
python3 scripts/bench_host_interface.py altair_8800 --duration 10
python3 scripts/bench_host_interface.py nes --duration 10
```

## Testing

[`_shared/test_sim_host.py`](_shared/test_sim_host.py) covers the protocol,
runner pacing, exactly-once drains, control latency, the HTTP API and its
safety checks, and the template server. It uses the protocol stub
[`_shared/stub_simulator.py`](_shared/stub_simulator.py), so no RTL is
needed:

```sh
uv run --no-project system/_shared/test_sim_host.py     # host
python3 system/_shared/test_sim_host.py                 # in the project image (no uv)
```

A system's own `scripts/test_backend.py` (or equivalent) should start its
real `server.py` and check its custom controls against the RTL.
