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
        assert s["cards"] == [[bank, x, switches[x + 2][bank == "B"]] for x in order]
    switches[0] = [-999999, 999999]
    s = panel.runner.act(table("TABLE A -2 1\n2 A 3 1\nTABLE B -2 1") + ["RUN 5"])
    assert s["memory"][3] == "19999000001" and s["cards"] == [
        ["A", -2, -999999],
        ["B", -1, 0],
    ]
    for off in range(-2, 3):
        s = panel.runner.act(table(f"TABLE B {off} 1") + ["RUN 1"])
        assert s["cards"] == [["B", off, switches[off + 2][1]]]
    print("ENIAC §2.4 checked both banks, signed switches, offsets and scan order")
