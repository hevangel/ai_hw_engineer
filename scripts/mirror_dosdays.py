#!/usr/bin/env python3
"""Mirror the public DOS Days site through a single, paced SSH coordinator."""

import argparse
import itertools
import re
import shlex
import shutil
import subprocess
import sys
import time
import urllib.robotparser
from email.parser import BytesHeaderParser
from email.utils import parsedate_to_datetime
from pathlib import Path, PurePosixPath
from urllib.parse import urljoin, urlsplit

import scrape_site as site


START = "https://dosdays.co.uk/index.php"
JUMP = "oc1.hevangel.com"
WORKERS = tuple(f"oc{number}.hevangel.com" for number in (2, 3, 4))
HOSTS = {"dosdays.co.uk", "www.dosdays.co.uk"}
INTERVAL = 30
REDIRECTS = {301, 302, 303, 307, 308}
CATALOGS = ("/dos_software_index.php", "/topics/dos_games.php",
            "/dos_hardware_index.php")
DOWNLOAD_EXTENSIONS = {
    ".7z", ".arc", ".arj", ".bin", ".bz2", ".cab", ".com", ".cue", ".dsk",
    ".exe", ".gz", ".ima", ".img", ".iso", ".lha", ".lzh", ".msi", ".rar",
    ".rom", ".tar", ".td0", ".tgz", ".vhd", ".xz", ".z", ".zip",
}
PAGE_EXTENSIONS = {"", ".htm", ".html", ".php", ".xhtml"}
SCRIPT_STRING = re.compile(r"([\"'])([^\"'<>\r\n]+)\1")


class CrawlPaused(RuntimeError):
    """The current URL stays queued for the next run."""


class RobotsRules(urllib.robotparser.RobotFileParser):
    def _add_entry(self, entry):
        # DOS Days publishes both Allow: / and a separate wildcard group
        # for /searchindexer.php. The narrower rule must win.
        if "*" in entry.useragents and self.default_entry is not None:
            existing = self.default_entry
            existing.rulelines.extend(entry.rulelines)
            existing.delay = max(existing.delay or 0, entry.delay or 0)
            rates = [rate for rate in (existing.req_rate, entry.req_rate)
                     if rate and rate.requests]
            if rates:
                existing.req_rate = max(rates, key=lambda rate: rate.seconds / rate.requests)
            entry = existing
        else:
            super()._add_entry(entry)
        entry.rulelines.sort(key=lambda rule: (-len(rule.path), not rule.allowance))


def atomic_text(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(value, encoding="utf-8")
    temporary.replace(path)


def retry_delay(headers, default):
    try:
        value = headers["Retry-After"]
        if value is None:
            return default
        if value.isdecimal():
            return int(value)
        return parsedate_to_datetime(value).timestamp() - time.time()
    except (ValueError, OverflowError):
        return default


def crawl_priority(url):
    path = urlsplit(url).path.lower()
    if path in CATALOGS or url == START:
        return 0
    extension = PurePosixPath(path).suffix
    if extension in DOWNLOAD_EXTENSIONS:
        return 1
    if path.startswith(("/topics/games/", "/topics/software/", "/topics/manufacturers/")):
        if extension in PAGE_EXTENSIONS:
            return 2
    return 3 if extension in PAGE_EXTENSIONS else 4


def script_links(text):
    """Find literal catalog and download URLs in DOS Days' inline scripts."""
    for block in site.SCRIPT_BLOCK_RE.finditer(text):
        code = block.group(2)
        for match in site.ATTR_VALUE_RE.finditer(code):
            yield site.html_mod.unescape(match.group("value"))
        for _, literal in SCRIPT_STRING.findall(code):
            literal = literal.replace(r"\/", "/")
            try:
                path = urlsplit(literal).path
            except ValueError:
                continue
            suffix = PurePosixPath(path).suffix.lower()
            if suffix in DOWNLOAD_EXTENSIONS or suffix in PAGE_EXTENSIONS - {""}:
                if not any(char in literal for char in "\t(){}"):
                    yield literal


class SSHDownloads:
    def __init__(self, out_dir):
        self.workers = itertools.cycle(WORKERS)
        self.deadline = site.contained_path(out_dir, ".mirror_cooldown")
        self.part = site.contained_path(out_dir, ".mirror_download.part")
        self.interval = INTERVAL
        self.ssh = shutil.which("ssh")
        if self.ssh is None:
            raise CrawlPaused("OpenSSH client not found")
        self.next_request = time.monotonic()

    def defer(self, seconds):
        delay = max(self.interval, seconds)
        self.next_request = time.monotonic() + delay
        atomic_text(self.deadline, str(time.time() + delay))

    def request(self, url):
        target = urlsplit(url)
        if target.scheme != "https" or target.netloc not in HOSTS:
            raise ValueError(f"URL outside DOS Days: {url}")
        disk_deadline = float(self.deadline.read_text(encoding="utf-8")) if self.deadline.exists() else 0
        time.sleep(max(0, disk_deadline - time.time(), self.next_request - time.monotonic()))
        self.defer(INTERVAL)
        worker = next(self.workers)
        remote = shlex.join([
            "curl", "-q", "--silent", "--show-error", "--include", "--globoff",
            "--suppress-connect-headers", "--proto", "=https", "--connect-timeout", "20",
            "--speed-limit", "1", "--speed-time", "60", "--user-agent", site.USER_AGENT,
            "--header", "Accept-Encoding: identity", "--", site.safe_request_url(url),
        ])
        site.log(f"GET {url} via {worker}")
        try:
            with self.part.open("wb") as body, subprocess.Popen([
                self.ssh, "-n", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
                "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15",
                "-o", "ServerAliveCountMax=3", "-J", JUMP, worker, remote,
            ], stdout=subprocess.PIPE) as process:
                try:
                    code, headers = self.read_response(process.stdout)
                    if 200 <= code < 300:
                        shutil.copyfileobj(process.stdout, body, length=1024 * 1024)
                    else:
                        while process.stdout.read(64 * 1024):
                            pass
                    if process.wait():
                        raise CrawlPaused(f"SSH or curl failed on {worker}")
                except BaseException:
                    process.kill()
                    raise
        finally:
            self.defer(INTERVAL)
        if code in (401, 403, 429, 503):
            default = 3600 if code in (429, 503) else 0
            self.defer(retry_delay(headers, default))
            raise CrawlPaused(f"HTTP {code} from {url}; crawl stopped across all workers")
        return code, headers

    @staticmethod
    def read_response(stream):
        while True:
            status = stream.readline(8192).split()
            if len(status) < 2 or not status[0].startswith(b"HTTP/") or not status[1].isdigit():
                raise CrawlPaused("SSH worker did not return an HTTP response")
            code = int(status[1])
            lines = bytearray()
            while (line := stream.readline(8192)) not in (b"\r\n", b"\n"):
                if not line or len(lines) + len(line) > 65536:
                    raise CrawlPaused("Invalid HTTP headers from SSH worker")
                lines.extend(line)
            if not 100 <= code < 200:
                return code, BytesHeaderParser().parsebytes(lines)


class DOSDaysMirror(site.SiteMirror):
    def __init__(self, out_dir, limit, retry_failed):
        super().__init__(START, out_dir, delay=INTERVAL, jitter=0, max_pages=0,
                         max_bytes=sys.maxsize - 1, timeout=60, retries=0,
                         retry_failed=retry_failed)
        self.downloads = SSHDownloads(out_dir)
        self.limit = limit

    def host_blocked(self, host):
        return host not in HOSTS

    def local_path(self, url):
        rel = super().local_path(url)
        return f"{rel}.html" if rel.lower().endswith(".php") else rel

    def save_html(self, url, page_url, rel, ctype, body):
        super().save_html(url, page_url, rel, ctype, body)
        text, _ = site.decode_text(body, site.sniff_charset(ctype, body))
        if text is not None:
            for link in script_links(text):
                try:
                    self.enqueue(urljoin(page_url, link))
                except ValueError:
                    continue

    def fetch(self, url, *, robots=False):
        for _ in range(10):
            url = site.canonical_url(url)
            target = urlsplit(url)
            if target.scheme != "https" or target.netloc not in HOSTS:
                return "redirected-external", None, url
            if not robots and not self.robots_for(url).can_fetch(site.USER_AGENT, url):
                return "robots-disallowed", None, url
            code, headers = self.downloads.request(url)
            if code not in REDIRECTS or not headers.get("Location"):
                return code, headers, url
            url = urljoin(url, headers["Location"])
        return "redirect-limit", None, url

    def robots_for(self, url):
        host = urlsplit(url).netloc
        if host not in self.robots_cache:
            code, _, source = self.fetch(f"https://{host}/robots.txt", robots=True)
            parser = RobotsRules(source)
            if code == 200:
                with self.downloads.part.open("rb") as response:
                    raw = response.read(500 * 1024)
                parser.parse(raw.decode("utf-8-sig", errors="replace").splitlines())
            elif code in (404, 410):
                parser.allow_all = True
            else:
                raise CrawlPaused(f"robots.txt unavailable for {host} ({code})")
            interval = parser.crawl_delay(site.USER_AGENT) or 0
            rate = parser.request_rate(site.USER_AGENT)
            if rate and rate.requests:
                interval = max(interval, rate.seconds / rate.requests)
            self.downloads.interval = max(self.downloads.interval, interval)
            self.downloads.defer(interval)
            self.robots_cache[host] = parser
            site.log(f"Robots policy loaded for {host}; interval {self.downloads.interval:g}s")
        return self.robots_cache[host]

    def crawl(self):
        self.seed()
        for catalog in CATALOGS:
            self.enqueue(urljoin(self.start_url, catalog))
        processed = 0
        try:
            while self.queue and (not self.limit or processed < self.limit):
                url = min(self.queue, key=crawl_priority)
                code, headers, final = self.fetch(url)
                if isinstance(code, int) and 500 <= code:
                    self.downloads.defer(300)
                    raise CrawlPaused(f"HTTP {code} from {final}; retry later")
                status = self.store(url, final, headers) if code == 200 else str(code)
                self.seen[url] = status
                self.queue.remove(url)
                self.counts[status] += 1
                self.save_state()
                processed += 1
                site.log(f"{status}: {url} ({len(self.queue)} queued)")
        finally:
            self.save_state()
            self.write_failed_report()
            self.downloads.part.unlink(missing_ok=True)
            site.log(f"{self.counts['done']} saved, {len(self.queue)} queued")
        return 1 if not self.queue and any(
            status not in ("done", "robots-disallowed") for status in self.seen.values()) else 0

    def store(self, url, final, headers):
        ctype = headers.get("Content-Type", "")
        content_type = ctype.split(";", 1)[0].lower()
        rel = self.local_path(url)
        if content_type in (*site.PAGE_TYPES, "text/css"):
            self.handle_body(url, final, ctype, self.downloads.part.read_bytes(), rel=rel)
        else:
            path = site.contained_path(self.out_dir, rel)
            path.parent.mkdir(parents=True, exist_ok=True)
            self.downloads.part.replace(path)
            self.urlmap[url] = rel
        return "done"


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path,
                        default=Path("reference/website/dosdays"))
    parser.add_argument("--max-pages", type=int, default=0,
                        help="stop after this many queued URLs in this run (0 is unlimited)")
    parser.add_argument("--retry-failed", action="store_true")
    args = parser.parse_args()
    if args.max_pages < 0:
        parser.error("--max-pages must be nonnegative")
    args.output.mkdir(parents=True, exist_ok=True)
    lock_path = site.contained_path(args.output, ".mirror_lock")
    with lock_path.open("a+b") as lock:
        try:
            if sys.platform == "win32":
                import msvcrt
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            parser.exit(1, "A DOS Days mirror is already using this output directory.\n")
        with site.contained_path(args.output, site.LOG_NAME).open("a", encoding="utf-8") as log:
            site.LOG_FILE = log
            try:
                return DOSDaysMirror(args.output, args.max_pages, args.retry_failed).crawl()
            except (CrawlPaused, OSError, ValueError) as exc:
                site.log(f"Stopped: {exc}")
                return 1
            except KeyboardInterrupt:
                return 130
            finally:
                site.LOG_FILE = None


if __name__ == "__main__":
    sys.exit(main())
