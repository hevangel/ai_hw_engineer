#!/usr/bin/env python3
"""Exercise the real Verilator process through the SCELBI 8H HTTP console.

Builds the shared board as the 4 KiB profile, boots the manual light
flasher image, checks the panel reports 4096 bytes, then loads the
manual memory diagnostic through /api/control POKEs (the same path the
browser LOAD DIAGNOSTIC button uses), resets, runs it to its pass halt.
"""
from pathlib import Path
import importlib.util
import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

TEST_PORT = int(os.environ.get("SCELBI_TEST_PORT", "8080"))

system = Path(__file__).resolve().parents[1]
root = system.parents[1]
build = system / "build"
build.mkdir(exist_ok=True)
logfile = build / "backend_test.log"

spec = importlib.util.spec_from_file_location("prep", system / "scripts/prepare_8h_image.py")
prep = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prep)

def _checked(url):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "http" or parsed.hostname not in ("localhost", "127.0.0.1", "::1"):
        raise ValueError("console URL must be loopback http: " + url)
    return url

def get():
    with urllib.request.urlopen(_checked(f"http://127.0.0.1:{TEST_PORT}/api/state"), timeout=10) as response:
        return json.load(response)

def post(path, payload):
    request = urllib.request.Request(_checked(f"http://127.0.0.1:{TEST_PORT}{path}"),
                                     json.dumps(payload).encode(),
                                     {"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)

def control(action, **extra):
    return post("/api/control", {"action": action, **extra})

verilator_build = ["verilator", "--cc", "--exe", "--build", "-j", "4", "-Wno-fatal",
                   "-GMEM_BYTES=4096",
                   "--top-module", "scelbi_8b", "--Mdir", str(build / "obj_dir"),
                   str(root / "design/intel_mcs8/intel_8008/src/intel_8008.sv"),
                   str(root / "design/intel_mcs8/intel_8008/src/intel_8008_native.sv"),
                   str(root / "design/intel_mcs8/intel_8008/board/intel_8008_bus.sv"),
                   str(root / "system/scelbi_8b/src/scelbi_8b.sv"),
                   str(root / "system/scelbi_8b/host/simulator.cpp")]
subprocess.run(verilator_build, check=True, stdout=logfile.open("w"))

subprocess.run([sys.executable, str(system / "scripts/prepare_8h_image.py"), "flash",
                str(build / "flash.hex")], check=True)

env = dict(os.environ,
           SCELBI_SIMULATOR=str(build / "obj_dir/Vscelbi_8b"),
           SCELBI_IMAGE=str(build / "flash.hex"),
           SCELBI_LABEL="SCELBI 8H",
           SCELBI_MEM_BYTES="4096",
           SCELBI_PORT=str(TEST_PORT))
process = subprocess.Popen([sys.executable, str(system / "host/server.py")],
                           stdout=logfile.open("a"), stderr=subprocess.STDOUT, env=env)
try:
    deadline = time.monotonic() + 30
    while True:
        if process.poll() is not None:
            raise RuntimeError(f"console process exited; see {logfile}")
        try:
            state = get()
            break
        except OSError:
            if time.monotonic() > deadline:
                raise RuntimeError(f"console startup timed out; see {logfile}")
            time.sleep(0.2)

    # Boot: the flasher image is preloaded and AUTO is set by the server;
    # the panel polls drive it. It must be running the 4 KiB profile.
    assert state["memoryBytes"] == 4096, f"expected 4096-byte profile, got {state['memoryBytes']}"
    for _ in range(200):
        state = get()
        if state["instructions"] > 10000 and state["running"]:
            break
    assert state["instructions"] > 10000, "flasher did not run after boot"
    assert not state["halted"], "flasher halted unexpectedly"

    # Load the diagnostic (page 01) exactly as the browser button does.
    control("PAUSE")
    mem = prep.compose_diag(0x01)
    for addr in range(0x57):
        control("POKE", address=addr, value=mem[addr])
    control("RESET")
    control("AUTO")

    # Poll until the diagnostic halts with success (STOPPED, not halted
    # on the failure path). Each /api/state poll runs 200k clocks while
    # running; the diagnostic retires ~393k instructions.
    halted = False
    for _ in range(3000):
        state = get()
        if state["halted"]:
            halted = True
            break
    assert halted, "diagnostic did not halt"
    assert state["memoryBytes"] == 4096
    assert state["instructions"] > 100000, f"diagnostic retired only {state['instructions']}"
    print(f"PASS: 8H HTTP backend (flasher ran, diagnostic halted after "
          f"{state['instructions']} instructions, memoryBytes=4096)")
finally:
    process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
