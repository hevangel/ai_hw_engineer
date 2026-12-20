#!/usr/bin/env python3
"""HTTP front-panel backend test for the Mark-8 system.

Starts host/server.py on a free loopback port and drives the panel through
the public JSON API. Every hardware result is checked against the RTL
simulation, not against a JavaScript or Python model.
"""
from pathlib import Path
import json
import os
import socket
import subprocess
import sys
import time
import urllib.request

system = Path(__file__).resolve().parents[1]
simulator = system / "build/obj_panel/Vmark8"
if not simulator.is_file():
    sys.exit(f"missing simulator {simulator}; run scripts/run_system.sh once")


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


port = free_port()
env = dict(os.environ, MARK8_SIMULATOR=str(simulator), MARK8_PORT=str(port),
           MARK8_HOST="127.0.0.1")
server = subprocess.Popen([sys.executable, str(system / "host/server.py")],
                          env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True)
base = f"http://127.0.0.1:{port}"


def get(path):
    with urllib.request.urlopen(base + path, timeout=30) as response:
        return json.load(response)


def post(path, body):
    data = json.dumps(body).encode()
    request = urllib.request.Request(base + path, data=data,
                                     headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def wait_health():
    for _ in range(100):
        try:
            if get("/api/health")["ok"]:
                return
        except Exception:
            pass
        time.sleep(0.1)
    raise RuntimeError("server did not become healthy")


def check(condition, what):
    if not condition:
        raise AssertionError(what)


try:
    wait_health()
    state = get("/api/state")
    check(state["pc"] == 0, "reset PC is 0")

    # Manual address load and DEPOSIT/EXAMINE with auto-increment.
    # HI = 000, LO = 100 octal -> address 0100 octal (64 decimal).
    post("/api/control", {"action": "MODE", "jam": True, "run": False})
    post("/api/control", {"action": "SR", "value": 0o000})
    post("/api/control", {"action": "LAH"})
    post("/api/control", {"action": "SR", "value": 0o100})
    post("/api/control", {"action": "LAL"})
    post("/api/control", {"action": "SR", "value": 0o252})
    state = post("/api/control", {"action": "DEPOSIT"})
    check(state["address"] == 0o101, "DEPOSIT increments the address")
    memory = get("/api/memory?start=64&count=1")
    check(memory["memory"][0] == 0o252, "DEPOSIT wrote memory")
    post("/api/control", {"action": "EXAMINE"})
    memory = get("/api/memory?start=64&count=1")
    check(memory["memory"][0] == 0o252, "EXAMINE preserves memory")

    # Article I/O + HALT program: INP 0, OUT 8, HLT, JMP 0.
    post("/api/load", {"address": 0, "bytes": [0o101, 0o121, 0o000, 0o104, 0, 0]})
    post("/api/control", {"action": "INPORT", "port": 0, "value": 0o132})
    post("/api/control", {"action": "RESET"})
    post("/api/control", {"action": "MODE", "jam": False, "run": True})
    post("/api/control", {"action": "RUN"})
    for _ in range(50):
        state = get("/api/state")
        if state["halted"]:
            break
    check(state["halted"], "program halts")
    check(state["out0"] == 0o132, "OUT 8 latches INP 0")

    # Restart from HALT with RST 0 on the interrupt instruction port.
    post("/api/control", {"action": "INPORT", "port": 0, "value": 0o245})
    post("/api/control", {"action": "SR", "value": 0o005})
    post("/api/control", {"action": "INTERRUPT"})
    for _ in range(50):
        state = get("/api/state")
        if state["halted"] and state["out0"] == 0o245:
            break
    check(state["out0"] == 0o245, "interrupt restarted the program")

    print("MARK-8 BACKEND TESTS PASSED")
finally:
    server.terminate()
    try:
        server.wait(timeout=5)
    except subprocess.TimeoutExpired:
        server.kill()
