#!/usr/bin/env python3
"""Shared pinned software artifact store and container decoders.

Downloads are restricted to explicit per-artifact HTTPS host allowlists,
resolved up front with non-global addresses refused (DNS-rebinding guard),
with HTTP redirects rejected and every archive hash-verified before use.

Decoded artifacts are stored in a single gitignored cache directory
(``$AI_HW_SOFTWARE_CACHE`` or ``<repo>/work/software_cache``) so designs and
systems share pinned ROMs and disk images without duplicating downloads.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import socket
import struct
import sys
import urllib.parse
import urllib.request
import zipfile

REPO_ROOT = Path(__file__).resolve().parents[1]
CATALOG_DIR = Path(__file__).resolve().parent / "catalog"
DEFAULT_CACHE_DIR = REPO_ROOT / "work" / "software_cache"
DEFAULT_ALLOWED_HOSTS = frozenset({"raw.githubusercontent.com"})


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError(f"redirect refused: {newurl}")


_OPENER = urllib.request.build_opener(_NoRedirect)


def cache_root(override: str | os.PathLike[str] | None = None) -> Path:
    """Return the shared software cache directory."""
    if override is not None:
        return Path(override)
    env = os.environ.get("AI_HW_SOFTWARE_CACHE")
    if env:
        return Path(env)
    return DEFAULT_CACHE_DIR


def validate_url(url: str, allowed_hosts: set[str] | frozenset[str] = DEFAULT_ALLOWED_HOSTS) -> urllib.parse.SplitResult:
    """Validate that ``url`` uses HTTPS and targets an allowlisted host."""
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or parsed.hostname not in allowed_hosts:
        raise ValueError(f"download host not allowed: {url}")
    return parsed


def open_pinned(
    url: str,
    allowed_hosts: set[str] | frozenset[str] = DEFAULT_ALLOWED_HOSTS,
    timeout: int = 90,
):
    """Open an allowlisted HTTPS URL without redirects and with global-IP DNS check."""
    parsed = validate_url(url, allowed_hosts)
    for info in socket.getaddrinfo(parsed.hostname, 443):
        address = ipaddress.ip_address(info[4][0])
        if not address.is_global:
            raise ValueError(f"resolved address is not global: {address}")
    return _OPENER.open(url, timeout=timeout)


def git_blob_sha1(data: bytes) -> str:
    """Return the Git blob SHA-1 hex digest for ``data``."""
    return hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()


def verify_hash(data: bytes, hash_type: str, expected: str, label: str = "artifact") -> None:
    """Verify ``data`` matches ``expected`` under ``hash_type`` (sha256, sha1, or git_blob)."""
    if hash_type == "sha256":
        actual = hashlib.sha256(data).hexdigest()
    elif hash_type == "sha1":
        actual = hashlib.sha1(data).hexdigest()
    elif hash_type == "git_blob":
        actual = git_blob_sha1(data)
    else:
        raise ValueError(f"unsupported hash_type {hash_type!r} for {label}")
    if actual != expected:
        raise ValueError(f"{label} {hash_type} mismatch: {actual} != {expected}")


def decode_pcjs_json5(raw: bytes) -> bytes:
    """Decode a PCjs byte-width JSON5 ROM image without patching."""
    text = re.sub(r"//[^\n]*", "", raw.decode())
    text = re.sub(r"0x[0-9a-fA-F]+", lambda m: str(int(m[0], 16)), text)
    text = re.sub(r",\s*([\]}])", r"\1", text)
    image = json.loads(text)
    if image.get("width") != 8:
        raise ValueError(f"expected 8-bit PCjs ROM archive, got width={image.get('width')!r}")
    return bytes(image["values"])


def decode_pcjs_disk_json(raw: bytes, expected_sizes: list[int] | tuple[int, ...] | None = None) -> bytes:
    """Decode a PCjs JSON diskette image and verify its embedded MD5 digest."""
    image = json.loads(raw)
    sectors: list[bytes] = []
    for cylinder in image["diskData"]:
        for head in cylinder:
            for sector in sorted(head, key=lambda s: s["s"]):
                words = sector.get("d", [0])
                count = sector["l"] // 4
                if len(words) < count:
                    # PCjs short arrays repeat their last dword to sector end.
                    words = words + [words[-1]] * (count - len(words))
                sectors.append(b"".join(struct.pack("<I", w & 0xFFFFFFFF) for w in words))
    data = b"".join(sectors)
    if expected_sizes and len(data) not in expected_sizes:
        raise ValueError(f"decoded disk size {len(data)} not in expected {list(expected_sizes)}")
    expected_md5 = image.get("imageInfo", {}).get("hash")
    if expected_md5 and hashlib.md5(data).hexdigest() != expected_md5:
        raise ValueError("decoded PCjs disk image MD5 mismatch")
    return data


def decode_zip_member(raw: bytes, member: str) -> bytes:
    """Extract a single named member from an in-memory ZIP archive."""
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        return archive.read(member)


def interleave_even_odd(even: bytes, odd: bytes) -> bytes:
    """Interleave equal-length even and odd socket ROM images into a byte stream."""
    if len(even) != len(odd):
        raise ValueError(f"socket ROM size mismatch: even={len(even)}, odd={len(odd)}")
    out = bytearray(len(even) * 2)
    out[::2] = even
    out[1::2] = odd
    return bytes(out)


def _validate_output(data: bytes, spec: dict, label: str) -> None:
    if "size" in spec and len(data) != spec["size"]:
        raise ValueError(f"{label} size mismatch: {len(data)} != {spec['size']}")
    if "allowed_sizes" in spec and len(data) not in spec["allowed_sizes"]:
        raise ValueError(f"{label} size {len(data)} not in {spec['allowed_sizes']}")
    if spec.get("checksum_zero") and (sum(data) & 0xFF):
        raise ValueError(f"{label} 8-bit checksum is non-zero")
    if "sha256" in spec:
        verify_hash(data, "sha256", spec["sha256"], label)
    if "sha1" in spec:
        verify_hash(data, "sha1", spec["sha1"], label)
    for check in spec.get("bytes_at", []):
        offset = check["offset"]
        if offset < 0:
            offset = len(data) + offset
        expected = bytes.fromhex(check["hex"]) if "hex" in check else check["ascii"].encode("ascii")
        actual = data[offset : offset + len(expected)]
        if actual != expected:
            raise ValueError(f"{label} bytes mismatch at {offset}: {actual!r} != {expected!r}")


def load_catalog(catalog_dir: Path | None = None) -> dict[str, dict]:
    """Load all catalog JSON files into a mapping of ``artifact_id -> entry``."""
    directory = catalog_dir or CATALOG_DIR
    entries: dict[str, dict] = {}
    for path in sorted(directory.glob("*.json")):
        payload = json.loads(path.read_text(encoding="utf-8"))
        for item in payload.get("artifacts", []):
            artifact_id = item["id"]
            if artifact_id in entries:
                raise ValueError(f"duplicate catalog artifact id: {artifact_id}")
            entries[artifact_id] = item
    return entries


def _fetch_raw(entry: dict, raw_dir: Path, opener=None) -> bytes:
    """Fetch (or read cached) raw source bytes for a single-source or mirrored artifact."""
    urls = list(entry["urls"]) if "urls" in entry else [entry["url"]]
    filename = entry.get("archive_name") or Path(urllib.parse.urlsplit(urls[0]).path).name
    cached = raw_dir / filename
    entry_hosts = entry.get("allowed_hosts")
    if not cached.exists():
        raw_dir.mkdir(parents=True, exist_ok=True)
        errors: list[str] = []
        data: bytes | None = None
        for url in urls:
            allowed_hosts = frozenset(entry_hosts or [urllib.parse.urlsplit(url).hostname])
            open_fn = opener or (lambda u, _h=allowed_hosts: open_pinned(u, allowed_hosts=_h))
            try:
                with open_fn(url) as response:
                    candidate = response.read()
                verify_hash(candidate, entry["hash_type"], entry["hash"], entry["id"])
                data = candidate
                break
            except (OSError, ValueError) as exc:
                errors.append(f"{url}: {exc}")
        if data is None:
            raise ValueError(f"failed to fetch {entry['id']}: " + "; ".join(errors))
        tmp = cached.with_suffix(cached.suffix + ".tmp")
        tmp.write_bytes(data)
        tmp.replace(cached)
        return data
    data = cached.read_bytes()
    verify_hash(data, entry["hash_type"], entry["hash"], entry["id"])
    return data


def _decode_single(entry: dict, raw: bytes) -> bytes:
    converter = entry.get("converter", "raw")
    if converter == "raw":
        return raw
    if converter == "pcjs_json5":
        return decode_pcjs_json5(raw)
    if converter == "pcjs_disk_json":
        return decode_pcjs_disk_json(raw, expected_sizes=entry.get("allowed_sizes"))
    if converter == "zip_member":
        return decode_zip_member(raw, entry["member"])
    raise ValueError(f"unsupported converter {converter!r} for {entry['id']}")


def ensure(
    artifact_id: str,
    *,
    cache_dir: str | os.PathLike[str] | None = None,
    catalog: dict[str, dict] | None = None,
    opener=None,
) -> Path:
    """Ensure ``artifact_id`` is present and verified in the shared cache.

    Returns the path to the decoded output file.
    """
    entries = catalog if catalog is not None else load_catalog()
    if artifact_id not in entries:
        raise KeyError(f"unknown software artifact: {artifact_id}")
    entry = entries[artifact_id]
    root = cache_root(cache_dir)
    art_dir = root / artifact_id
    out_path = art_dir / entry["output"]

    if entry.get("converter") == "interleave_artifacts":
        even_id, odd_id = entry["inputs"]
        even_path = ensure(even_id, cache_dir=root, catalog=entries, opener=opener)
        odd_path = ensure(odd_id, cache_dir=root, catalog=entries, opener=opener)
        data = interleave_even_odd(even_path.read_bytes(), odd_path.read_bytes())
        _validate_output(data, entry, artifact_id)
        art_dir.mkdir(parents=True, exist_ok=True)
        tmp = out_path.with_suffix(out_path.suffix + ".tmp")
        tmp.write_bytes(data)
        tmp.replace(out_path)
        return out_path

    raw_dir = art_dir / "raw"
    raw = _fetch_raw(entry, raw_dir, opener=opener)
    if out_path.exists():
        data = out_path.read_bytes()
        try:
            _validate_output(data, entry, artifact_id)
            return out_path
        except ValueError:
            pass
    data = _decode_single(entry, raw)
    _validate_output(data, entry, artifact_id)
    art_dir.mkdir(parents=True, exist_ok=True)
    tmp = out_path.with_suffix(out_path.suffix + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(out_path)
    return out_path


def materialize(
    artifact_id: str,
    dest: str | os.PathLike[str],
    *,
    cache_dir: str | os.PathLike[str] | None = None,
    catalog: dict[str, dict] | None = None,
    opener=None,
) -> Path:
    """Ensure ``artifact_id`` is cached and copy its decoded bytes to ``dest``."""
    src = ensure(artifact_id, cache_dir=cache_dir, catalog=catalog, opener=opener)
    target = Path(dest)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, target)
    return target


def manifest_entry(artifact_id: str, path: Path, catalog: dict[str, dict] | None = None) -> dict:
    """Build a provenance manifest record for a materialized artifact."""
    entries = catalog if catalog is not None else load_catalog()
    entry = entries[artifact_id]
    data = path.read_bytes()
    record: dict = {
        "id": artifact_id,
        "output": path.name,
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }
    if "url" in entry:
        record["url"] = entry["url"]
    if entry.get("hash_type") == "git_blob":
        record["git_blob"] = entry["hash"]
    elif entry.get("hash_type") == "sha256":
        record["archive_sha256"] = entry["hash"]
    return record


def _cmd_list(args: argparse.Namespace) -> int:
    catalog = load_catalog()
    for artifact_id in sorted(catalog):
        entry = catalog[artifact_id]
        if args.kind and entry.get("kind") != args.kind:
            continue
        print(f"{artifact_id:30s} {entry.get('kind', '-'):10s} {entry['output']}")
    return 0


def _cmd_info(args: argparse.Namespace) -> int:
    catalog = load_catalog()
    entry = catalog[args.id]
    print(json.dumps(entry, indent=2))
    return 0


def _cmd_ensure(args: argparse.Namespace) -> int:
    catalog = load_catalog()
    for artifact_id in args.ids:
        path = ensure(artifact_id, cache_dir=args.cache_dir, catalog=catalog)
        print(path)
    return 0


def _cmd_verify(args: argparse.Namespace) -> int:
    catalog = load_catalog()
    root = cache_root(args.cache_dir)
    ids = args.ids or sorted(catalog)
    checked = 0
    for artifact_id in ids:
        entry = catalog[artifact_id]
        out_path = root / artifact_id / entry["output"]
        if not out_path.exists():
            continue
        _validate_output(out_path.read_bytes(), entry, artifact_id)
        print(f"OK {artifact_id}: {out_path}")
        checked += 1
    if checked == 0:
        print("No cached artifacts found to verify.")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Shared pinned software artifact store")
    sub = parser.add_subparsers(dest="command", required=True)

    p_list = sub.add_parser("list", help="List cataloged artifacts")
    p_list.add_argument("--kind", help="Filter by artifact kind")
    p_list.set_defaults(func=_cmd_list)

    p_info = sub.add_parser("info", help="Show catalog metadata for an artifact")
    p_info.add_argument("id")
    p_info.set_defaults(func=_cmd_info)

    p_ensure = sub.add_parser("ensure", help="Download (if needed), verify, and cache artifacts")
    p_ensure.add_argument("ids", nargs="+")
    p_ensure.add_argument("--cache-dir")
    p_ensure.set_defaults(func=_cmd_ensure)

    p_verify = sub.add_parser("verify", help="Verify cached decoded artifacts")
    p_verify.add_argument("ids", nargs="*")
    p_verify.add_argument("--cache-dir")
    p_verify.set_defaults(func=_cmd_verify)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
