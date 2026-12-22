import io
import tempfile
import unittest
from email.message import Message
from pathlib import Path
from unittest.mock import patch

import mirror_dosdays as dos


class DOSDaysMirrorTests(unittest.TestCase):
    def test_robots_combines_the_sites_two_wildcard_groups(self):
        rules = dos.RobotsRules()
        rules.parse(["User-agent: *", "Allow: /", "", "User-agent: *",
                     "Disallow: /searchindexer.php", "Crawl-delay: 60"])
        self.assertTrue(rules.can_fetch(dos.site.USER_AGENT, dos.START))
        self.assertFalse(rules.can_fetch(
            dos.site.USER_AGENT, "https://dosdays.co.uk/searchindexer.php?start=1"))
        self.assertEqual(rules.crawl_delay(dos.site.USER_AGENT), 60)

    def test_redirect_checks_target_policy_before_downloading(self):
        rules = dos.RobotsRules()
        rules.parse(["User-agent: *", "Disallow: /searchindexer.php"])
        with tempfile.TemporaryDirectory() as tmp, patch.object(dos.shutil, "which", return_value="ssh"):
            mirror = dos.DOSDaysMirror(Path(tmp), 0, False)
            mirror.robots_cache["dosdays.co.uk"] = rules
            headers = Message()
            headers["Location"] = "/searchindexer.php"
            with patch.object(mirror.downloads, "request", return_value=(302, headers)) as request:
                self.assertEqual(mirror.fetch(dos.START)[0], "robots-disallowed")
                request.assert_called_once_with(dos.START)

    def test_shared_interval_and_rate_limit_stop_worker_rotation(self):
        class Worker:
            def __init__(self, wire):
                self.stdout = io.BytesIO(wire)

            def __enter__(self):
                return self

            def __exit__(self, *_):
                self.stdout.close()

            def wait(self):
                return 0

        with tempfile.TemporaryDirectory() as tmp, patch.object(dos.shutil, "which", return_value="ssh"):
            downloads = dos.SSHDownloads(Path(tmp))
            with (patch.object(dos.time, "monotonic", return_value=100),
                  patch.object(dos.time, "time", return_value=100),
                  patch.object(dos.time, "sleep") as sleep,
                  patch.object(dos.subprocess, "Popen", side_effect=[
                      Worker(b"HTTP/2 200\r\nContent-Type: text/html\r\n\r\npage"),
                      Worker(b"HTTP/2 429\r\nRetry-After: 1800\r\n\r\n"),
                  ]) as ssh):
                downloads.request(dos.START)
                self.assertEqual(downloads.part.read_bytes(), b"page")
                with self.assertRaises(dos.CrawlPaused):
                    downloads.request(dos.START)
                sleep.assert_called_with(30)
                self.assertEqual(float(downloads.deadline.read_text()), 1900)
                self.assertEqual([call.args[0][-2] for call in ssh.call_args_list],
                                 list(dos.WORKERS[:2]))


if __name__ == "__main__":
    unittest.main()
