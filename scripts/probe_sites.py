#!/usr/bin/env python3
"""Ping the test sites listed in docs/TESTING.md and characterise how each one renders.

Reads every https:// URL out of the note, fetches the page with a desktop browser user agent and
prints status, title, <img>/<canvas> counts and whether images are lazy loaded. Stdlib only.

    python scripts/probe_sites.py
    python scripts/probe_sites.py --urls https://www.mh03.com/ --timeout 10
"""
from __future__ import annotations

import argparse
import re
import ssl
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NOTE = ROOT / "docs" / "TESTING.md"
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
)
URL_PATTERN = re.compile(r"https?://[^\s|)>`]+")


def urls_from_note(path: Path = NOTE) -> list[str]:
    if not path.exists():
        return []
    seen: list[str] = []
    for match in URL_PATTERN.finditer(path.read_text(encoding="utf-8")):
        url = match.group(0).rstrip(".,;")
        if url not in seen:
            seen.append(url)
    return seen


def classify(error: Exception) -> str:
    text = str(error)
    if isinstance(error, urllib.error.URLError) and not isinstance(error, urllib.error.HTTPError):
        reason = getattr(error, "reason", error)
        text = str(reason)
        lowered = text.lower()
        if "reset" in lowered or "forcibly closed" in lowered or "10054" in lowered:
            return f"network: TLS/connection reset ({text}) — likely blocked, try a VPN"
        if "timed out" in lowered or "10060" in lowered:
            return f"network: timeout ({text})"
        if "name or service" in lowered or "getaddrinfo" in lowered or "11001" in lowered:
            return f"network: DNS failure ({text})"
        return f"network: {text}"
    if isinstance(error, ssl.SSLError):
        return f"tls: {text}"
    return f"error: {text}"


def probe(url: str, timeout: float) -> dict[str, str]:
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "text/html,application/xhtml+xml",
            "Accept-Language": "en-US,en;q=0.9,vi;q=0.8,zh;q=0.7",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            body = response.read(600_000).decode("utf-8", "ignore")
            title = re.search(r"<title[^>]*>([^<]{0,90})", body, re.I)
            return {
                "url": url,
                "status": str(response.status),
                "size": f"{len(body)} B",
                "title": (title.group(1).strip() if title else "-"),
                "img": str(len(re.findall(r"<img\b", body, re.I))),
                "canvas": str(len(re.findall(r"<canvas\b", body, re.I))),
                "lazy": str(len(re.findall(r'data-src|loading=["\']lazy', body, re.I))),
                "note": "",
            }
    except urllib.error.HTTPError as error:
        hint = "WAF/anti-bot: a real browser may still load it" if error.code in (401, 403, 429) else ""
        return {"url": url, "status": str(error.code), "note": hint}
    except Exception as error:  # noqa: BLE001 - report anything, this is a probe
        return {"url": url, "status": "000", "note": classify(error)}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--urls", nargs="*", default=None, help="override the URLs from TESTING.md")
    parser.add_argument("--timeout", type=float, default=15.0)
    args = parser.parse_args(argv)

    urls = args.urls if args.urls else urls_from_note()
    if not urls:
        print(f"no URLs found in {NOTE}", file=sys.stderr)
        return 2

    rows = [probe(url, args.timeout) for url in urls]
    width = max(len(row["url"]) for row in rows)
    for row in rows:
        line = f"{row['url']:<{width}}  {row['status']:>3}"
        if "title" in row:
            line += (
                f"  img={row['img']:>3} canvas={row['canvas']:>2} lazy={row['lazy']:>3}  {row['title']}"
            )
        if row["note"]:
            line += f"  — {row['note']}"
        print(line)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
