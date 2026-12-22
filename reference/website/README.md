# Reference website mirrors

The DOS Days mirror starts at [the DOS Days homepage](https://dosdays.co.uk/index.php)
and follows public pages, assets, and downloads linked on the site. Run it from the
repository root with `uv` and OpenSSH installed. Configure trusted host keys and
batch SSH access through `oc1.hevangel.com` to `oc2.hevangel.com`,
`oc3.hevangel.com`, and `oc4.hevangel.com`. Each worker needs `curl`.

The software, games, and hardware catalogs are explicit starting points because
the homepage builds their menu in JavaScript. The crawler also follows literal
catalog and download links in inline scripts. It prioritizes archives, disk
images, executables, and catalog pages ahead of most images and other assets.
All linked files hosted by DOS Days are eligible regardless of extension. Games
and software that DOS Days links to on other sites remain external links.

```sh
uv run --no-project python scripts/mirror_dosdays.py
```

One coordinator rotates the workers and waits at least 30 seconds after each
DOS Days response, including redirects and robots checks. A longer robots
interval takes precedence. A rate limit or access block stops the whole crawl.
The coordinator records the cooldown and honors `Retry-After` on restart.

Files and crawl state live in `reference/website/dosdays/`. Run the same command
to resume. Use `--max-pages 3` for a bounded run or `--retry-failed` to retry URLs
listed in `.mirror_failed.txt`. The progress log is `.mirror_log.txt`.

To browse the mirror locally, serve its directory and open
`http://localhost:8080/index.php.html`.

```sh
uv run --no-project python -m http.server 8080 --bind 127.0.0.1 --directory reference/website/dosdays
```
