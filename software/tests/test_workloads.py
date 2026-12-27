"""Offline tests for mirrored store fetches and reusable DOS workload runners."""
from __future__ import annotations

import hashlib
import io
from pathlib import Path
import tempfile
import unittest

from software import store
from software.suites.dos_workloads import (
    basic_ready,
    prime_oracle,
    run_basic_expression,
    run_dir_check,
    run_edlin_edit_and_backup,
)


class _FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()
        return False


class _FakeDosAdapter:
    def __init__(self, screens: list[str]):
        self.screens = list(screens)
        self.typed: list[str] = []
        self.keys: list[int] = []
        self.idx = 0

    def type_text(self, text: str) -> None:
        self.typed.append(text)

    def send_key(self, scan_code: int) -> None:
        self.keys.append(scan_code)

    def wait(self, predicate, label: str, limit: int = 120_000_000) -> str:
        while self.idx < len(self.screens):
            text = self.screens[self.idx]
            self.idx += 1
            if predicate({"keysQueued": 0}, text, text):
                return text
        raise AssertionError(f"fake adapter exhausted waiting for {label}")


class MirrorAndWorkloadTests(unittest.TestCase):
    def test_all_catalogs_load(self):
        catalog = store.load_catalog()
        for key in (
            "c64_basic_901226_01",
            "c64_kernal_901227_03",
            "c64_chargen_901225_01",
            "altair_4k_basic_32",
            "msdos_125_debug_com",
        ):
            self.assertIn(key, catalog)

    def test_ensure_falls_back_to_second_mirror_and_checks_sha1(self):
        payload = b"C64ROMDATA"
        catalog = {
            "mirror_rom": {
                "id": "mirror_rom",
                "urls": [
                    "https://primary.example/rom.bin",
                    "https://backup.example/rom.bin",
                ],
                "allowed_hosts": ["primary.example", "backup.example"],
                "hash_type": "sha256",
                "hash": hashlib.sha256(payload).hexdigest(),
                "sha1": hashlib.sha1(payload).hexdigest(),
                "converter": "raw",
                "output": "rom.bin",
                "size": len(payload),
            }
        }
        tried = []

        def fake_opener(url):
            tried.append(url)
            if "primary" in url:
                raise OSError("primary offline")
            return _FakeResponse(payload)

        with tempfile.TemporaryDirectory() as tmp:
            out = store.ensure("mirror_rom", cache_dir=Path(tmp) / "cache", catalog=catalog, opener=fake_opener)
            self.assertEqual(out.read_bytes(), payload)
            self.assertEqual(tried, ["https://primary.example/rom.bin", "https://backup.example/rom.bin"])

    def test_basic_ready_ignores_function_key_legend(self):
        self.assertTrue(basic_ready("42\nOk\n1LIST   2RUN\n"))
        self.assertFalse(basic_ready("Syntax error\n1LIST   2RUN\n"))

    def test_run_dir_and_basic_expression(self):
        adapter = _FakeDosAdapter([
            "COMMAND  COM\nA>",
            "IBM Personal Computer BASIC\nOk\n",
            " 42 \nOk\n",
            "A>",
        ])
        run_dir_check(adapter, drive="A")
        run_basic_expression(adapter, expr="6*7", expected="42", command="basic", drive="A")
        self.assertEqual(adapter.typed, ["dir\r", "basic\r", "print 6*7\r", "system\r"])

    def test_run_edlin_edit_and_backup(self):
        states = [
            {b"REAL86  TXT": b"8086 REAL SOFTWARE\r\nSECOND LINE\r\n\x1a"},
            {
                b"REAL86  TXT": b"8086 REAL SOFTWARE\r\nREPLACED LINE\r\n\x1a",
                b"REAL86  BAK": b"8086 REAL SOFTWARE\r\nSECOND LINE\r\n\x1a",
            },
        ]
        adapter = _FakeDosAdapter(["*", "*", "C>", "*", "*", "C>"])
        run_edlin_edit_and_backup(
            adapter,
            edlin_cmd="a:edlin",
            target_path="c:real86.txt",
            disk_files=lambda: states.pop(0),
            key_name=b"REAL86  TXT",
            bak_name=b"REAL86  BAK",
            drive="C",
        )
        self.assertEqual(adapter.keys, [29, 44, 172, 157, 29, 44, 172, 157])

    def test_prime_oracle(self):
        self.assertEqual(prime_oracle(1000), (168, 76127))


if __name__ == "__main__":
    unittest.main()
