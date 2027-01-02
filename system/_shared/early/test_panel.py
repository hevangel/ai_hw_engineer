"""Run from the repository root. Optional --capture uses Playwright and Chromium."""

import argparse
import json
import shutil
import signal
import subprocess
import sys
from pathlib import Path

from panel import Panel, HERE

# Independent expected results after each tutorial edit, in raw memory units.
EXPERIMENTS = {
    "manchester_transistor": ({8: 31}, 50),
    "tradic": ({33: 0x30B}, 11),
    "tx_0": ({11: 0x1008}, 97),
    "tx_2": ({66: 0xA07FFFC}, 0xA07FFFC),
    "ibm_1401": ({100: 0x33}, 83),
    "ibm_7090": ({100: 0x1FC008003}, 897),
    "cdc_1604": ({10: 32}, 47),
    "ferranti_atlas": ({0: 0x144180000006}, 21),
    "zuse_z3": ({5: 0x200000}, 0x204000),
    "colossus": ({6: 32}, 6),
    "harvard_mark_i": ({65: 0x200}, 0x575),
    "eniac": ({22: 2}, 2),
    "manchester_baby": ({23: -24, 24: 23}, 12),
    "edsac": ({82: "P10S"}, 200),
    "manchester_mark_1": ({12: 41}, 41),
    "ias_machine": ({0: 0x0100A0C00B}, 12),
    "edvac": ({10: 15}, 15),
    "whirlwind_i": ({5: 1024}, 31745),
    "univac_i": ({10: 0x1000}, 0x1875),
    "leo_i": ({12: 16}, 68),
    "ibm_701": ({10: 32}, 47),
    "ibm_650": ({0: 0x6500010007, 1: 0x27}, 0x42),
    "ibm_704": ({9: 1}, 30),
}


def execute(panel, inputs, expected):
    c = panel.config
    s = panel.runner.act(panel.control({"action": "RESET"}))
    assert s["cycles"] == 0 and s["pc"] == c["start"] and not s["halted"]
    if c["id"] == "edsac":
        source = " ".join(inputs.get(i, order) for i, order in enumerate(c["tape"], 31))
        s = panel.runner.act(panel.control({"action": "MOUNT", "source": source}))
        assert all(word == "0" for word in s["memory"][31:])
    for loc, value in inputs.items() if c["id"] != "edsac" else ():
        word = format(value % (1 << c["width"]), "x")
        s = panel.runner.act(
            panel.control({"action": "PUT", "address": loc, "word": word})
        )
        assert s["memory"][loc] == word
    s = panel.runner.act("RUN 1")
    assert s["cycles"] == 1 and s["history"][0][0] == c["start"]
    if c["id"] == "edsac" and not inputs:
        # The last G6S falls through to the first loaded order.
        s = panel.runner.act("RUN 3391")
        assert s["pc"] == 31 and s["frames"] == s["length"] == 348
        listing = json.loads((HERE.parents[1] / "edsac/tb/squares.json").read_text())
        assert len(listing) == 92
        assert all(s["memory"][int(a)] == v for a, v in listing.items())
    for _ in range(3000):
        s = panel.runner.act("RUN 1024")
        if s["halted"] or s["fault"]:
            break
    assert (
        s["halted"]
        and not s["fault"]
        and s["pc"] == (expected if c["id"] == "colossus" else c["end"])
    ), s["history"]
    assert (
        int(s["watched"] if "watched" in s else s["memory"][c["watch"]], 16) == expected
    ), s["history"]
    if c["id"] == "ibm_1401":
        first = "CLPHA" if inputs else "ALPHA"
        assert s["paper"] == first + "    00125\nBETA     00375\nTOTAL    00500\n"
        assert s["cycles"] == 1127
    if c["id"] == "tx_2":
        assert s["paper"] == "HELLO, WORLD\n" * (4 if inputs else 16)
        assert int(s["acc"], 16) >> 25 == 0
    if c["id"] == "tx_0":
        assert [int(v, 16) for v in s["memory"][:7]] == [
            0o740000,
            0o200012,
            0o622000,
            0o200013,
            0o400002,
            12,
            0o630000,
        ]
        step = 8 if inputs else 4
        assert s["points"] == [[416 + i, i] for i in range(0, 96, step)]
    if c["id"] == "ferranti_atlas":
        assert int(s["acc"], 16) >> 64 == 2 and s["cycles"] == (
            1053 if inputs else 1050
        )
        assert int(s["acc"], 16) & 0xFFFFFFFFFFFF == expected * (1 + (1 << 24))
    if c["id"] == "ibm_7090":
        path = [100, 101] + [102, 103] * (3 if inputs else 300) + [104, 105]
        assert s["cycles"] == len(path)
        assert [r[0] for r in s["history"]] == path[-16:]
        assert int(s["watched"], 16) == sum(range(298 if inputs else 1, 301))
    if c["id"] == "tradic":
        assert s["cycles"] == 65
    if c["id"] == "manchester_transistor":
        assert s["cycles"] == 26
    if c["id"] == "ibm_650":
        assert s["cycles"] == (72 if inputs else 122)
    if c["id"] == "edsac":
        rows = [
            tuple(map(int, line.split()))
            for line in s["paper"].splitlines()
            if line.strip()
        ]
        assert rows == [
            (i, i * i, 2 * i - 1) for i in range(1, (10 if inputs else 100) + 1)
        ]
    if c["id"] == "whirlwind_i":
        increment = inputs.get(5, 256)
        assert len(s["points"]) == 6 * (65536 // increment)
        for i, (hx, vy) in enumerate(s["points"]):
            x = -32767 + (i // 6) * increment
            assert hx == (x if x >= 0 else 65535 + x)
            coefficient = [32767, 16384, 8192][i % 6 // 2]
            value = ((coefficient * abs(x)) // 32768) * abs(x) // 32768
            assert vy == (value if i % 2 == 0 else 65535 - value)
    print(
        c["id"],
        inputs,
        s["cycles"],
        s["pc"],
        s["watched"] if "watched" in s else s["memory"][c["watch"]],
        flush=True,
    )


def verify(root, long_test):
    p = Panel(root)
    try:
        execute(p, {}, int(p.config["expected"], 16))
        execute(p, *EXPERIMENTS[root.name])
        if root.name == "eniac":
            import runpy

            runpy.run_path(str(root / "tb/accumulators.py"))["check"](p)
        if root.name == "zuse_z3":
            import runpy

            runpy.run_path(str(root / "tb/film.py"))["check"](p)
        if root.name == "ferranti_atlas":
            # Chilton, Index Instructions, including the original stop at 5.
            p.runner.act(p.control({"action": "RESET"}))
            s = p.runner.act(["PUT 5 93c000000000", "RUN 600"])
            assert s["halted"] and not s["fault"] and s["cycles"] == 531
            assert [r[0] for r in s["history"]] == [2, 3, 4] * 5 + [5]
            assert int(s["acc"], 16) & 0xFFFFFFFFFFFF == 15
            # Touch page 2 after writing page 1. Reload the evicted code
            # page, then read page 1 back from drum after its eviction.
            p.runner.act(p.control({"action": "RESET"}))
            s = p.runner.act(
                [
                    "PUT 6 104180002000",
                    "PUT 7 104180001050",
                    "PUT 8 12c180000060",
                    "PUT 9 93c000000000",
                    "RUN 3000",
                ]
            )
            assert s["halted"] and not s["fault"] and s["memory"][12] == "f"
            assert int(s["acc"], 16) >> 64 == 5
            p.runner.act(p.control({"action": "RESET"}))
            s = p.runner.act(["PUT 0 104180000001", "RUN 520"])
            assert s["fault"] and not s["halted"] and s["pc"] == 0
        if root.name == "tradic":
            # Subtract a toggle constant three times, branching on the sum.
            p.runner.act("RESET")
            s = p.runner.act(
                [
                    "PUT 18 1",
                    "PUT 19 3",
                    "PUT 32 113",
                    "PUT 33 312",
                    "PUT 34 501",
                    "PUT 35 40a",
                    "PUT 10 ffff",
                    "RUN 128",
                ]
            )
            assert s["halted"] and s["cycles"] == 84 and s["memory"][10] == "0"
            p.runner.act("RESET")
            s = p.runner.act(
                [
                    "PUT 18 ffff",
                    "PUT 19 1",
                    "PUT 32 112",
                    "PUT 33 213",
                    "PUT 34 412",
                    "RUN 31",
                ]
            )
            assert int(s["acc"], 16) & 65536
            s = p.runner.act("RUN 2")
            assert s["fault"] and s["memory"][18] == "ffff"
            assert int(s["acc"], 16) & 0x1FFFF == 0
        if root.name == "tx_0":
            p.runner.act(p.control({"action": "RESET"}))
            s = p.runner.act(["PUT 89 0", "RUN 256"])
            assert s["halted"] and s["pc"] == 0o177772 and not s["points"]
        if root.name == "ibm_650":
            for constant in [4, 5]:
                p.runner.act(p.control({"action": "DECK"}))
                p.runner.act(f"PUT 45 {constant}")
                for _ in range(70):
                    s = p.runner.act("RUN 1024")
                    if s["halted"] or s["fault"]:
                        break
                assert s["halted"] and s["pc"] == 1014 and not s["fault"]
                assert s["cards"] == [
                    [f"{x:010d}", f"{2*x*x+3*x+constant:010d}"] for x in range(1, 101)
                ]
                print("IBM 650 SOAP", constant, s["cycles"], len(s["cards"]))
        if root.name == "edsac":
            p.runner.act(p.control({"action": "MOUNT", "source": "T"}))
            s = p.runner.act("RUN 64")
            assert s["fault"] and s["pc"] == 11 and not s["halted"]
        if root.name == "manchester_baby":
            for n in [3, 7, 16, 25, 37] + ([2**18] if long_test else []):
                divisor = next(i for i in range(n - 1, 0, -1) if n % i == 0)
                execute(p, {23: -n, 24: n - 1}, divisor)
    finally:
        p.runner.close()
        p.sim.close()


def capture(root, browser):
    c = json.loads((root / "host/panel.json").read_text())
    proc = subprocess.Popen(
        [sys.executable, root / "host/server.py", "--port", "0"],
        stdout=subprocess.PIPE,
        text=True,
    )
    page = browser.new_page(viewport={"width": 1280, "height": 936})
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    try:
        url = proc.stdout.readline().strip().split()[-1]
        page.goto(url.replace("localhost", "127.0.0.1"))

        def wait(selector, text):
            page.wait_for_function(
                "([sel,t])=>document.querySelector(sel).textContent===t",
                arg=[selector, text],
                timeout=10000,
            )

        wait("#status", "Ready")
        page.click("#step")
        wait("#count", "1")
        page.click("#reset")
        wait("#count", "0")
        page.click("#run")
        wait("#status", "Stopped")
        wait("#pc", str(c["end"]))
        wait(
            "#answer",
            (
                "16"
                if c["id"] == "tx_2"
                else (
                    ("49" if c["id"] == "zuse_z3" else "3")
                    if c["id"] in ("zuse_z3", "ibm_1401")
                    else (
                        c["expected"]
                        if c["fmt"] in ("decimal", "patch", "drum")
                        else str(int(c["expected"], 16))
                    )
                )
            ),
        )
        if c["id"] == "eniac":
            page.click("#firstCard")
            wait("#count", "18")
            wait("#answer", "-2")
        page.mouse.move(0, 0)
        page.screenshot(
            path=root / "assets/web-interface-waveform.jpg", quality=92, full_page=True
        )
        if c["id"] == "eniac":
            page.click("#multiplierForm button")
            wait("#count", "0")
            page.click("#step")
            wait("#count", "1")
            wait("#answer", "8")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#product", "99999999980000000001")
            page.mouse.move(0, 0)
            page.screenshot(
                path=root / "assets/multiplier.jpg", quality=92, full_page=True
            )
            page.click("#fullDeck")
            wait("#kind", "Reader · 0 of 85 cards read")
            page.click("#run")
            wait("#comparison", "85 of 85 products verified")
            wait("#status", "Stopped")
            wait("#count", "8,075")
            wait("#product", str(8888888889**2))
            assert len(page.inner_text("#productList").splitlines()) == 85
            page.wait_for_function(
                "() => { const t = document.querySelector('#productList'); return t.scrollTop === 0 && t.textContent.startsWith('85  ') }",
                timeout=3000,
            )
            page.mouse.move(0, 0)
            page.screenshot(
                path=root / "assets/multiplier-deck.jpg", quality=92, full_page=True
            )
            page.click("#reset")
            wait("#count", "0")
            assert not page.locator("#productTray").is_visible()
            page.click("#switchPanel summary")
            page.click("#scanForm button:first-of-type")
            wait("#kind", "Operating manual · §2.4")
            page.click("#switchPanel summary")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "10201")
            page.mouse.move(0, 0)
            page.screenshot(
                path=root / "assets/function-table.jpg", quality=92, full_page=True
            )
            page.click("#switchPanel summary")
            page.click("#compareTables")
            wait("#kind", "Operator table program")
            page.click("#run")
            wait("#status", "Stopped")
            assert [
                line.split()[-1] for line in page.inner_text("#tableDeck").splitlines()
            ] == ["4", "5", "2"]
            page.mouse.move(0, 0)
            page.screenshot(
                path=root / "assets/three-tables.jpg", quality=92, full_page=True
            )
            page.click("#switchPanel summary")
            page.click("#dividePanel summary")
            page.click("#divideForm button")
            wait("#task", "Build the quotient")
            page.click("#step")
            wait("#count", "1")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#divResult", "0.666666667")
            page.mouse.move(0, 0)
            page.screenshot(
                path=root / "assets/divider.jpg", quality=92, full_page=True
            )
            page.click("#dividePanel summary")
            page.click("#readerPanel summary")
            page.click("#testDeck")
            assert not page.locator("#hopper").is_visible()
            wait("#kind", "Reader · 0 of 8 cards read")
            page.click("#step")
            wait("#count", "1")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#count", "704")
            wait("#answer", "-9999999999")
            page.mouse.move(0, 0)
            page.screenshot(path=root / "assets/reader.jpg", quality=92, full_page=True)
            page.click("#readerPanel summary")
            page.click("#printerPanel summary")
            page.click("#printerExample")
            wait("#count", "0")
            page.click("#step")
            wait("#count", "1")
            page.click("#step")
            wait("#task", "Read the punched result")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#count", "82")
            wait("#answer", "-1234500000")
            assert page.inner_text("#cardRows").split()[1:6] == [
                "00001",
                "−12345",
                "00000",
                "09876",
                "54321",
            ]
            page.mouse.move(0, 0)
            page.screenshot(
                path=root / "assets/printer.jpg", quality=92, full_page=True
            )
            page.click("#printerPanel summary")
        if c["id"] == "ibm_650":
            page.click("#deck")
            wait("#task", "Punch a table")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#cards", "100")
            wait("#answer", "20304")
            page.mouse.move(0, 0)
            page.screenshot(path=root / "assets/soap.jpg", quality=92, full_page=True)
        page.set_viewport_size({"width": 390, "height": 844})
        for tab in ["tutorial", "console"]:
            page.click("#" + tab + "Tab")
            assert page.locator("#" + tab).is_visible()
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
        page.click("#reset")
        wait("#count", "0")
        if c["id"] == "edsac":
            page.click("#tape summary")
            page.fill(
                "#source",
                page.input_value("#source").replace("P100S E95S", "P10S E95S"),
            )
            page.click("#mount")
            wait("#frames", "0 / 347")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "200")
            wait("#frames", "347 / 347")
            page.click("#reset")
            wait("#frames", "0 / 348")
        if c["id"] == "eniac":
            page.click("#printerPanel summary")
            page.click("#printerExample")
            wait("#answer", "0")
            page.uncheck("#Print2")
            page.click("#applyPrinter")
            wait("#count", "0")
            page.click("#run")
            wait("#status", "Stopped")
            assert page.inner_text("#cardRows").split()[2:4] == ["−12345", "·····"]
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.click("#printerPanel summary")
            page.click("#reset")
            wait("#count", "0")
            assert not page.locator("#cardTray").is_visible()
            page.click("#dividePanel summary")
            page.click("#readerPanel summary")
            page.fill("#eniacHopper", "12 -3 - - - - - -")
            page.click("#feedDeck")
            wait("#kind", "Reader · 0 of 1 cards read")
            page.click("#run")
            wait("#status", "Stopped")
            page.select_option("#inspectAcc", "2")
            wait("#answer", "-3")
            page.click("#wiring summary")
            page.fill("#stages", "READ\nA A 2 1\nB A 2 1")
            page.click("#wireForm button")
            wait("#count", "0")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "9")
            page.fill("#stages", "READ\nA R 9 1\nB R 10 1\nMUL\nPUNCH")
            page.click("#wireForm button")
            wait("#count", "0")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#product", "-36")
            assert page.inner_text("#productList").split() == ["01", "-36"]
            page.click("#wiring summary")
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.click("#readerPanel summary")
            page.select_option("#divideOp", "ROOT")
            page.fill("#divN", "0.5")
            page.click("#divideForm button")
            wait("#task", "Extract a square root")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#divResult", "0.707106781")
            wait("#answer", "1414213562")
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.click("#dividePanel summary")
            page.click("#reset")
            wait("#count", "0")
            page.fill("#multiplierCard", "83")
            page.click("#multiplierForm button")
            wait("#product", "In progress")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#product", str(1111111111 * -8888888889))
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.click("#reset")
            wait("#count", "0")
            page.click("#switchPanel summary")
            page.select_option("#switchRow", "101")
            page.fill("#bankA", "-25")
            page.click("#scanForm button:first-of-type")
            wait("#kind", "Operating manual · §2.4")
            page.click("#step")
            wait("#answer", "4")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "-25")
            assert len(page.inner_text("#tableDeck").splitlines()) == 104
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.select_option("#switchUnit", "2")
            page.select_option("#switchRow", "2")
            page.fill("#bankA", "-17")
            page.select_option("#switchUnit", "3")
            assert page.input_value("#bankA") == "2"
            page.click("#compareTables")
            wait("#kind", "Operator table program")
            page.click("#run")
            wait("#status", "Stopped")
            assert [
                line.split() for line in page.inner_text("#tableDeck").splitlines()
            ] == [["1", "1A", "2", "4"], ["2", "2A", "2", "-17"], ["3", "3A", "2", "2"]]
            page.select_option("#switchUnit", "2")
            assert page.input_value("#bankA") == "-17"
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.click("#reset")
            wait("#count", "0")
            page.click("#wiring summary")
            page.fill("#card21", "1")
            page.fill("#passes", "5")
            page.fill("#stages", "1 A 2 1\nC1 A 1 1")
            page.click("#wireForm button")
            wait("#kind", "Operator wiring")
            assert page.evaluate("document.documentElement.scrollWidth<=innerWidth")
            page.fill("#address", "1")
            page.fill("#word", "2")
            page.click("#edit button")
            page.wait_for_function(
                "document.querySelectorAll('#memory button')[1].textContent==='1 · 2'"
            )
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "20")
            page.select_option("#inspectAcc", "1")
            wait("#answer", "7")
            page.click("#reset")
            wait("#count", "0")
        if c["id"] == "zuse_z3":
            page.click("#film summary")
            page.fill("#rows", "70 58 78")
            page.click("#strip button")
            page.wait_for_function(
                "document.querySelectorAll('#memory button')[64].textContent==='64 · 70'"
            )
            page.click("#run")
            wait("#status", "Awaiting input")
            page.fill("#keyValue", "9")
            page.click("#keyboard button")
            wait("#pc", "1")
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "3")
            page.click("#reset")
            wait("#count", "0")
        if c["id"] == "ias_machine":
            page.click("#pairs summary")
            page.select_option("#right", "12")
            page.click("#pairForm button")
            page.wait_for_function(
                "document.querySelector('#memory button').textContent==='0 · 100A0C00B'"
            )
            page.click("#run")
            wait("#status", "Stopped")
            wait("#mq", "1")
            wait("#ac", "12")
            wait("#answer", "12")
            page.click("#reset")
            wait("#count", "0")
        if c["id"] == "ibm_1401":
            page.click("#hopper summary")
            page.fill("#records", "NORTH\nSOUTH\nWEST")
            page.click("#loadCards")
            page.wait_for_function(
                "document.querySelectorAll('#memory button')[100].textContent==='100 · 25'"
            )
            page.click("#run")
            wait("#status", "Stopped")
            wait("#roll", "NORTH\nSOUTH\nWEST\n")
            page.click("#reset")
            wait("#count", "0")
        if c["id"] == "tx_0":
            rect = page.locator("#face").bounding_box()
            page.mouse.click(
                rect["x"] + rect["width"] * 151 / 640,
                rect["y"] + rect["height"] * 105 / 295,
            )
            page.wait_for_function(
                "document.querySelectorAll('#memory button')[127].textContent==='127 · 1'"
            )
            page.click("#run")
            wait("#status", "Stopped")
            state = page.request.get(
                url.replace("localhost", "127.0.0.1") + "api/state"
            ).json()
            assert int(state["acc"], 16) >> 19 == 1
            page.click("#reset")
            wait("#count", "0")
        if c["id"] in ("tradic", "ferranti_atlas"):
            atlas = c["id"] == "ferranti_atlas"
            page.fill("#address", "5" if atlas else "33")
            page.fill("#word", "93c000000000" if atlas else "30B")
            page.click("#edit button")
            page.wait_for_function(
                "([i,t]) => document.querySelectorAll('#memory button')[i].textContent.endsWith(t)",
                arg=[5, "93C000000000"] if atlas else [33, "30B"],
            )
            page.click("#run")
            wait("#status", "Stopped")
            wait("#answer", "15" if atlas else "11")
            wait("#pc", "5" if atlas else "4")
            page.click("#reset")
            wait("#count", "0")
        page.fill("#address", "0")
        page.fill("#word", "1")
        page.click("#edit button")
        page.wait_for_function(
            "document.querySelector('#memory button').textContent==='0 · 1'"
        )
        assert not errors, errors
        print("Captured", root.name, flush=True)
    finally:
        page.close()
        proc.send_signal(signal.SIGINT)
        proc.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("machines", nargs="*", default=list(EXPERIMENTS))
    parser.add_argument("--capture", action="store_true")
    parser.add_argument("--long", action="store_true")
    args = parser.parse_args()
    roots = [HERE.parents[1] / name for name in args.machines]
    for root in roots:
        verify(root, args.long)
    if args.capture:
        from playwright.sync_api import sync_playwright

        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=shutil.which("chromium"))
            for root in roots:
                capture(root, browser)
            browser.close()
