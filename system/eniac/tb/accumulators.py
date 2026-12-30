"""Independent integer checks for the ENIAC ten-decade ring."""


def check(panel):
    def patch(stages, passes=1, card1=1, card2=1):
        return panel.control(
            dict(
                action="PATCH", stages=stages, passes=passes, card21=card1, card22=card2
            )
        )

    panel.runner.act(panel.control({"action": "RESET"}))
    for n in range(1, 21):
        s = panel.runner.act("RUN 1")
        expected = (min(n, 18) * 1111111111 + max(0, n - 18)) % 20000000000
        assert s["memory"][1:21] == [str(expected)] * 20
        assert not s["fault"] and bool(s["halted"]) == (n == 20)
        if n == 18:
            assert s["memory"][2] == "19999999998" and s["pc"] == 1
    assert s["memory"][2] == "0"
    s = panel.runner.act(patch("1 A 2 1\nC1 A 1 1", 5) + ["PUT 1 2", "RUN 20"])
    assert s["halted"] and s["cycles"] == 10 and s["memory"][1:3] == ["7", "20"]
    s = panel.runner.act(patch("C1 S 2,20 2\nC2 A 20 1", card1=9, card2=-5) + ["RUN 5"])
    assert s["memory"][2] == "19999999982" and s["memory"][20] == "19999999977"
    assert s["memory"][1] == "0" and s["memory"][3:20] == ["0"] * 17
    s = panel.runner.act(patch("C1 S 1 1", card1=-17) + ["RUN 2"])
    assert s["memory"][1] == "17"
    for command in ["PUT 1 a", "PUT 24 0", "PUT 24 204100001"]:
        assert panel.runner.act(["RESET", "PUT 23 1", command, "RUN 1"])["fault"]
    for stages in ("1 A 1 1", "C1 A 21 1", "C1 A 1 100", "1 A 2 1\n" * 9):
        try:
            patch(stages)
        except ValueError:
            continue
        raise AssertionError(stages)
    print("ENIAC §2.2, selectable receivers, signed transfers and stepping passed")

    def product(state):
        assert state["halted"] and not state["fault"]
        high, low, r1, r2 = map(int, state["memory"][11:15])
        assert low < 10**10 and r1 == r2 == 0
        return (high - (2 * 10**10 if high >= 10**10 else 0)) * 10**10 + low

    one = 1111111111
    minus = one - 10**10
    cards = [(0, one)] + [
        (one * i, one * j) for i in range(1, 10) for j in range(1, 10)
    ]
    cards += [(one, minus), (minus, one), (minus, minus)]
    for index, (a, b) in enumerate(cards, 1):
        s = panel.runner.act(
            panel.control(dict(action="MULTIPLIER", card=index)) + ["RUN 11"]
        )
        assert s["cycles"] == 11 and product(s) == a * b, (index, a, b, s)
    deck = panel.control(dict(action="MULTIPLIER_DECK"))
    s = panel.runner.act(deck + ["RUN 94"])
    assert not s["products"] and not s["fault"]
    s = panel.runner.act("RUN 1")
    assert s["products"] == ["0"] and s["reader"]["done"] == 1
    for _ in range(8):
        s = panel.runner.act("RUN 1024")
    assert s["halted"] and not s["fault"] and s["cycles"] == 85 * 95
    assert s["products"] == [str(a * b) for a, b in cards]
    assert product(s) == minus**2
    assert not panel.runner.act(["RESET"])["products"]
    for cmd in ("PUT 24 10600000000", "PUT 24 8208100001", "PUT 12 10000000000"):
        assert panel.runner.act(patch("PUNCH") + [cmd, "RUN 2"])["fault"]
    print("ENIAC §2.3 continuous deck matched all 85 paired output cards")
    # After the first nine of card 82, each 9 × 9 yields 8 tens and 1 unit.
    s = panel.runner.act(panel.control(dict(action="MULTIPLIER", card=82)) + ["RUN 1"])
    assert s["memory"][11:15] == ["8", "8888888880", "0", "1111111111"]
    import random

    rng = random.Random(503)
    for a, b in [(0, -1), (-one, one), (-one, -one)] + [
        (rng.randint(-9999999999, 9999999999), rng.randint(-9999999999, 9999999999))
        for _ in range(100)
    ]:
        s = panel.runner.act(
            patch("C1 A 9 1\nC2 A 10 1\nMUL\nMUL\n12 A 2 1", card1=a, card2=b)
            + ["RUN 30"]
        )
        assert (
            s["cycles"] == 25
            and product(s) == a * b
            and s["memory"][2] == s["memory"][12]
        )
    s = panel.runner.act(
        patch("MUL") + ["PUT 9 10000000000", "PUT 10 10000000000", "RUN 1"]
    )
    assert s["fault"]
    print("ENIAC §2.3 all 85 cards, partial products and chained multiplication passed")

    switches = [[i * i, i * (i + 1) // 2] for i in range(-2, 102)]

    def table(stages):
        return panel.control(
            dict(
                action="PATCH",
                stages=stages,
                passes=1,
                card21=0,
                card22=0,
                switches=switches,
            )
        )

    order = list(range(-2, 94)) + [94, 98, 95, 99, 96, 100, 97, 101]
    for bank in "AB":
        commands = table(f"TABLE {bank} -2 96\nTABLE {bank} PAIR 8")
        s = panel.runner.act(commands + ["RUN 104"])
        assert s["halted"] and not s["fault"] and s["memory"][1] == "100"
        assert s["cards"] == [
            ["1" + bank, x, switches[x + 2][bank == "B"]] for x in order
        ]
    switches[0] = [-999999, 999999]
    s = panel.runner.act(table("TABLE A -2 1\n2 A 3 1\nTABLE B -2 1") + ["RUN 5"])
    assert s["memory"][3] == "19999000001" and s["cards"] == [
        ["1A", -2, -999999],
        ["1B", -1, 0],
    ]
    for off in range(-2, 3):
        s = panel.runner.act(table(f"TABLE B {off} 1") + ["RUN 1"])
        assert s["cards"] == [["1B", off, switches[off + 2][1]]]
    import base64
    import json

    # Distinguish all 624 fields, including both high-address banks.
    def setting(unit, bank, x):
        return (1 if bank == "A" else -1) * (unit * 10000 + x + 2)

    raw = b"".join(
        setting(unit, bank, x).to_bytes(3, "big", signed=True)
        for unit in (1, 2, 3)
        for x in range(-2, 102)
        for bank in "AB"
    )

    def multi(stages, image=raw):
        body = dict(
            action="PATCH",
            stages=stages,
            passes=1,
            card21=0,
            card22=0,
            switchImage=base64.b64encode(image).decode(),
        )
        assert len(json.dumps(body)) < 4096
        return panel.control(body)

    for unit in (1, 2, 3):
        for bank in "AB":
            read = f"TABLE {unit} {bank}"
            s = panel.runner.act(multi(f"{read} -2 96\n{read} PAIR 8") + ["RUN 104"])
            assert s["halted"] and not s["fault"]
            assert s["cards"] == [
                [f"{unit}{bank}", x, setting(unit, bank, x)] for x in order
            ]
    # The program counter has already moved on when each card is sampled.
    s = panel.runner.act(
        multi("TABLE 3 B 0 1\nTABLE A -1 1\nTABLE 2 B -2 1\nTABLE 3 A 0 1") + ["RUN 4"]
    )
    assert s["cards"] == [
        ["3B", 0, -30002],
        ["1A", 0, 10002],
        ["2B", 0, -20002],
        ["3A", 3, 30005],
    ]
    for stages, data in [
        ("TABLE 4 A 0 1", raw),
        ("TABLE 1 A 0 1", raw[:-3]),
        ("TABLE A 0 1", b"\x7f\xff\xff" + raw[3:]),
    ]:
        try:
            multi(stages, data)
        except ValueError:
            continue
        raise AssertionError(stages)
    for bad in ["PUT 24 a04000060", "PUT 656 0"]:
        assert panel.runner.act(["RESET", "PUT 23 1", bad, "RUN 1"])["fault"]
    print("ENIAC §2.4 checked 624 settings, offsets, isolation and scan order")

    # §2.5 prescribes test problems. These operands are our own.
    from math import isqrt

    def load(op, n, d=0, places=10, mode="RO"):
        return panel.control(
            dict(
                action="DIVIDER",
                operation=op,
                numerator=n,
                denominator=d,
                places=places,
                rounding=mode,
            )
        )

    def signed(s, addr):
        x = int(s["memory"][addr])
        return x if x < 10**10 else x - 2 * 10**10

    for places in (4, 7, 8, 9, 10):
        scale = 10 ** (places - 1)
        pad = 10 ** (10 - places)
        for mode in ("RO", "NRO"):
            pairs = [
                (0, 1),
                (1, 3),
                (-2, 3),
                (1, -2000),
                (-1, -2),
                (999999998, 999999999),
            ]
            for _ in range(10):
                d = rng.randint(1, 999999999)
                pairs.append((rng.randrange(-d + 1, d), d))
            for n, d in pairs:
                s = panel.runner.act(load("DIV", n, d, places, mode) + ["RUN 100"])
                q, rem = divmod(abs(n) * scale, abs(d))
                digits = sum(map(int, str(q)))
                q += mode == "RO" and 2 * rem >= abs(d)
                expected = q * pad * (-1 if n * d < 0 else 1)
                assert s["halted"] and not s["fault"] and signed(s, 2) == expected, (
                    n,
                    d,
                    places,
                    mode,
                    s,
                )
                assert signed(s, 3) == rem and s["cycles"] == places + digits
            for n in [0, 1, 249, 250, 251, 250000000, 500000000, 999999999] + [
                rng.randrange(10**9) for _ in range(10)
            ]:
                s = panel.runner.act(load("ROOT", n, 0, places, mode) + ["RUN 100"])
                rad = n * scale * scale // 10**9
                root = isqrt(rad)
                digits = sum(map(int, str(root)))
                rem = rad - root**2
                root += mode == "RO" and 4 * n * scale**2 >= (2 * root + 1) ** 2 * 10**9
                assert (
                    s["halted"] and not s["fault"] and signed(s, 5) == 2 * root * pad
                ), (n, places, mode, s)
                assert signed(s, 3) == rem and s["cycles"] == places + digits
    for op, n, d in [("ROOT", -1, 0), ("DIV", 1, 0), ("DIV", 5, -5), ("DIV", 42, 7)]:
        s = panel.runner.act(load(op, n, d) + ["RUN 2"])
        assert s["fault"] and not s["halted"]
    s = panel.runner.act(
        patch("C1 A 3 1\nC2 A 5 1\nDIV 10 RO\n2 A 20 1", card1=1, card2=8) + ["RUN 100"]
    )
    assert s["halted"] and signed(s, 20) == 125000000
    print("ENIAC §2.5 division, roots, residuals, rounding, faults and chaining passed")

    def reader(deck, stages="READ\nUNLOAD", passes=1):
        return panel.control(
            dict(
                action="PATCH",
                stages=stages,
                hopper=deck,
                passes=passes,
                card21=-17,
                card22=25,
            )
        )

    cards = []
    for n in range(8):
        fields = ["-"] * 8
        fields[2 * (n % 4) : 2 * (n % 4) + 2] = [
            "-9999999999" if n >= 4 else "9999999999"
        ] * 2
        cards.append(" ".join(fields))
    panel.runner.act(reader("\n".join(cards), passes=8))
    for n in range(8):
        expected = ["0"] * 8
        k = 2 * (n % 4)
        expected[k : k + 2] = ["10000000001" if n >= 4 else "9999999999"] * 2
        s = panel.runner.act("RUN 80")
        assert s["reader"]["groups"] == expected and s["reader"]["done"] == n + 1
        s = panel.runner.act("RUN 8")
        assert s["memory"][1:9] == expected and not s["fault"]
    assert s["cycles"] == 704 and s["halted"]
    card = "1234567890 -1 0 3 4 5 6 -9876543210"
    s = panel.runner.act(
        reader(card, "READ\nA A 2,3 1\nB S 2 1\nH A 20 1\nJ A 1 1\nK A 1 1")
        + ["RUN 100"]
    )
    assert (
        s["memory"][1:4] == ["8", "1234567891", "1234567890"]
        and s["memory"][20] == "10123456790"
    )
    for bad in ["PUT 672 3", "PUT 673 401", "PUT 672 800", "PUT 7472 0", "PUT 663 56"]:
        assert panel.runner.act(reader(card) + [bad, "RUN 90"])["fault"]
    for stages in ("READ\nREAD", "UNLOAD", "A A 1 1"):
        assert panel.runner.act(reader(card, stages) + ["RUN 180"])["fault"]
    for invalid in ("", "1 2", "0 " * 7 + "10000000000", (card + "\n") * 9):
        try:
            reader(invalid)
        except ValueError:
            continue
        raise AssertionError(invalid)
    print("ENIAC §2.6 eight cards, signed groups, J/K and reader faults passed")

    def printer(mask=65535, links=0x552A, passes=1):
        return panel.control(
            dict(
                action="PATCH",
                stages="PRINT",
                passes=passes,
                card21=0,
                card22=0,
                printMask=mask,
                coupling=links,
            )
        )

    def punched_field(n, width):
        holes = [1 << int(d) for d in str(abs(n)).zfill(width)]
        if n < 0:
            holes[0] |= 1024
        return holes

    fields = [-1234500000, 987654321, -1, 54321, 9999999999, -987654321, 0, -9999999999]
    presets = [f"PUT {i} {int(v<0)}{v%10**10:010d}" for i, v in enumerate(fields, 13)]
    expected = sum(
        (punched_field(v, 5 if i == 16 else 10) for i, v in enumerate(fields, 13)), []
    )
    s = panel.runner.act(printer(passes=12) + presets + ["RUN 79"])
    assert (
        not s["printed"]
        and s["partialCard"] == [0] + punched_field(1, 5)[1:] + expected
    )
    s = panel.runner.act("RUN 881")
    assert s["halted"] and not s["fault"] and s["cycles"] == 960
    assert s["printed"] == [punched_field(i, 5) + expected for i in range(1, 13)]
    s = panel.runner.act(printer(mask=2) + presets + ["RUN 80"])
    assert s["printed"] == [[0] * 5 + punched_field(-12345, 5) + [0] * 70]
    s = panel.runner.act(printer(mask=6, links=0) + ["PUT 13 19999999999", "RUN 80"])
    assert s["printed"] == [[0] * 5 + punched_field(-1, 5) * 2 + [0] * 65]
    # Coupling three groups carries the correction through ten trailing zeroes.
    s = panel.runner.act(
        printer(mask=14, links=6) + ["PUT 13 19999900000", "PUT 14 0", "RUN 80"]
    )
    assert s["printed"] == [[0] * 5 + punched_field(-(10**10), 15) + [0] * 60]
    assert not panel.runner.act("RESET")["printed"]
    for cmd in ("PUT 24 10380000000", "PUT 24 10700000000"):
        assert panel.runner.act(printer() + [cmd, "RUN 1"])["fault"]
    print(
        "ENIAC PX-12 printer groups, coupling, minus punches and 12 consecutive cards passed"
    )
