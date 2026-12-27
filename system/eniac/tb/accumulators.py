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
