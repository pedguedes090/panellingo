#!/usr/bin/env python3
"""Package the extension for download: site/panellingo-extension.zip.

Files land at the archive root, so unpacking gives a folder Chrome can load unpacked.
Test fixtures (extension/tests) are excluded.
"""
from __future__ import annotations

import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "extension"
TARGET = ROOT / "site" / "panellingo-extension.zip"
EXCLUDE_DIRS = {"tests", "out"}
EXCLUDE_SUFFIXES = {".md", ".pyc"}


def pack_bytes(data: bytes) -> bytes:
    """LF-normalise so the zip is byte-identical from a Windows CRLF checkout and CI."""
    return data.replace(b"\r\n", b"\n")


def iter_files(base: Path):
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        relative = path.relative_to(base)
        if set(relative.parts) & EXCLUDE_DIRS:
            continue
        if path.suffix in EXCLUDE_SUFFIXES:
            continue
        yield path, relative


def main() -> int:
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(TARGET, "w", zipfile.ZIP_DEFLATED) as archive:
        for path, relative in iter_files(SOURCE):
            archive.writestr(
                zipfile.ZipInfo(relative.as_posix()),
                pack_bytes(path.read_bytes()),
                compress_type=zipfile.ZIP_DEFLATED,
            )
    names = zipfile.ZipFile(TARGET).namelist()
    print(f"{TARGET.relative_to(ROOT)}  ({len(names)} files, {TARGET.stat().st_size} bytes)")
    for name in names:
        print(f"  {name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
