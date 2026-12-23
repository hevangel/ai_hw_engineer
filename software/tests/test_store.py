"""Offline unit tests for software.store, software.media.fat, and software.suites.dos_console."""
from __future__ import annotations

import hashlib
import io
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile

from software import store
from software.media.fat import read_fat12_bpb_file, read_fat12_pc160k_file
from software.suites.dos_console import is_dos_prompt, keystrokes, screen_text, type_text


class _FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()
        return False


def _make_zip(member: str, content: bytes) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr(member, content)
    return buf.getvalue()


class StoreTests(unittest.TestCase):
    def test_catalog_loads_and_has_ibm_pc_artifacts(self):
        catalog = store.load_catalog()
        for key in (
            "ibm_5150_bios_rev1",
            "ibm_cga_rom",
            "ibm_5160_bios_rev1",
            "ibm_5170_bios_rev1",
            "ibm_pcdos_100",
            "ibm_pcdos_200_disk1",
            "ibm_pcdos_300_disk1",
            "ibm_pcdos_330_720k_disk1",
            "ibm_ps2_m30_bios",
        ):
            self.assertIn(key, catalog)

    def test_validate_url_enforces_https_and_allowlist(self):
        store.validate_url("https://raw.githubusercontent.com/a/b", {"raw.githubusercontent.com"})
        with self.assertRaises(ValueError):
            store.validate_url("http://raw.githubusercontent.com/a/b", {"raw.githubusercontent.com"})
        with self.assertRaises(ValueError):
            store.validate_url("https://evil.example/a/b", {"raw.githubusercontent.com"})

    def test_decode_pcjs_json5(self):
        raw = b"""// comment
        {
          "width": 8,
          "values": [0x01, 0x02, 0xff,],
        }
        """
        self.assertEqual(store.decode_pcjs_json5(raw), bytes([0x01, 0x02, 0xFF]))
        with self.assertRaises(ValueError):
            store.decode_pcjs_json5(b'{"width": 16, "values": [1]}')

    def test_decode_pcjs_disk_json_expands_short_sectors_and_checks_md5(self):
        sector0 = struct.pack("<128I", 0x11223344, *([0x55667788] * 127))
        sector1 = struct.pack("<128I", *([0] * 128))
        expected_bytes = sector0 + sector1
        payload = json.dumps({
            "imageInfo": {"hash": hashlib.md5(expected_bytes).hexdigest()},
            "diskData": [[
                [
                    {"s": 2, "l": 512, "d": [0]},
                    {"s": 1, "l": 512, "d": [0x11223344, 0x55667788]},
                ]
            ]],
        }).encode()
        self.assertEqual(store.decode_pcjs_disk_json(payload, expected_sizes=[1024]), expected_bytes)

        bad_payload = json.loads(payload)
        bad_payload["imageInfo"]["hash"] = "0" * 32
        with self.assertRaises(ValueError):
            store.decode_pcjs_disk_json(json.dumps(bad_payload).encode())

    def test_ensure_and_materialize_with_fake_opener(self):
        even_bin = bytes([0x10, 0x20, 0x30, 0x40])
        odd_bin = bytes([0x11, 0x21, 0x31, 0x41])
        even_zip = _make_zip("even.bin", even_bin)
        odd_zip = _make_zip("odd.bin", odd_bin)
        interleaved = bytes([0x10, 0x11, 0x20, 0x21, 0x30, 0x31, 0x40, 0x41])

        catalog = {
            "even": {
                "id": "even",
                "url": "https://raw.githubusercontent.com/example/even.zip",
                "hash_type": "sha256",
                "hash": hashlib.sha256(even_zip).hexdigest(),
                "converter": "zip_member",
                "member": "even.bin",
                "output": "even.bin",
                "size": 4,
            },
            "odd": {
                "id": "odd",
                "url": "https://raw.githubusercontent.com/example/odd.zip",
                "hash_type": "git_blob",
                "hash": store.git_blob_sha1(odd_zip),
                "converter": "zip_member",
                "member": "odd.bin",
                "output": "odd.bin",
                "size": 4,
            },
            "pair": {
                "id": "pair",
                "converter": "interleave_artifacts",
                "inputs": ["even", "odd"],
                "output": "bios.bin",
                "size": 8,
                "sha256": hashlib.sha256(interleaved).hexdigest(),
            },
        }
        blobs = {
            "https://raw.githubusercontent.com/example/even.zip": even_zip,
            "https://raw.githubusercontent.com/example/odd.zip": odd_zip,
        }
        calls = []

        def fake_opener(url):
            calls.append(url)
            return _FakeResponse(blobs[url])

        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "cache"
            out = store.ensure("pair", cache_dir=cache, catalog=catalog, opener=fake_opener)
            self.assertEqual(out.read_bytes(), interleaved)
            self.assertEqual(len(calls), 2)

            # Second call reuses cached raw archives without hitting opener.
            dest = Path(tmp) / "out" / "bios.bin"
            copied = store.materialize("pair", dest, cache_dir=cache, catalog=catalog, opener=fake_opener)
            self.assertEqual(copied.read_bytes(), interleaved)
            self.assertEqual(len(calls), 2)


class FatTests(unittest.TestCase):
    def _build_pc160k_with_file(self, name: bytes, content: bytes) -> bytes:
        img = bytearray(163840)
        # Cluster 2 -> cluster 3 -> EOF (0xfff) in FAT12 at offset 512.
        # Entry 2 (even): 0x003; Entry 3 (odd): 0xfff => bytes: 03 f0 ff
        img[512 + 3 : 512 + 6] = bytes([0x03, 0xF0, 0xFF])
        entry = bytearray(32)
        entry[0:11] = name
        entry[26:28] = (2).to_bytes(2, "little")
        entry[28:32] = len(content).to_bytes(4, "little")
        img[3 * 512 : 3 * 512 + 32] = entry
        img[7 * 512 : 7 * 512 + len(content)] = content
        return bytes(img)

    def test_read_fat12_pc160k_multi_cluster(self):
        content = b"A" * 600 + b"B" * 100
        img = self._build_pc160k_with_file(b"TEST    TXT", content)
        self.assertEqual(read_fat12_pc160k_file(img, b"TEST    TXT"), content)

    def test_read_fat12_bpb_multi_cluster(self):
        content = b"HELLO" * 140
        img = bytearray(self._build_pc160k_with_file(b"HELLO   TXT", content))
        # Write matching BPB fields: 512 B/sector, 1 sec/cluster, 1 reserved, 2 FATs, 64 root entries, 1 sec/FAT.
        img[11:13] = (512).to_bytes(2, "little")
        img[13] = 1
        img[14:16] = (1).to_bytes(2, "little")
        img[16] = 2
        img[17:19] = (64).to_bytes(2, "little")
        img[22:24] = (1).to_bytes(2, "little")
        self.assertEqual(read_fat12_bpb_file(bytes(img), b"HELLO   TXT"), content)


class DosConsoleTests(unittest.TestCase):
    def test_screen_text_and_prompt(self):
        vram = bytearray(16384)
        text = b"A>"
        for i, b in enumerate(text):
            vram[2 * i] = b
        state = {"vram": vram.hex(), "mode": 1, "crtc": [0] * 16}
        rendered = screen_text(state)
        self.assertTrue(is_dos_prompt(rendered.splitlines()[0], "A"))
        self.assertFalse(is_dos_prompt(rendered.splitlines()[0], "C"))

    def test_keystrokes_and_type_text(self):
        self.assertEqual(keystrokes("a"), [30, 30 | 128])
        self.assertEqual(keystrokes("A"), [42, 30, 30 | 128, 170])
        sent = []
        type_text(lambda cmd: sent.append(cmd) or {}, "A:")
        self.assertEqual(sent, ["KEY 42", "KEY 30", "KEY 158", "KEY 170", "KEY 42", "KEY 39", "KEY 167", "KEY 170"])


if __name__ == "__main__":
    unittest.main()
