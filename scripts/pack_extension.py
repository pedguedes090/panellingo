#!/usr/bin/env python3
"""Package the extension for download: site/panellingo-extension.zip.

Files land at the archive root, so unpacking gives a folder Chrome can load unpacked.
Test fixtures (extension/tests) are excluded.

``--check`` rebuilds into a temp file and compares a content manifest
(file name, size, CRC) against the committed zip: byte-level differences
(compression library, timestamps) do not matter, missing or stale files do.
"""
from __future__ import annotations

import sys
import tempfile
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


def build(target: Path) -> int:
    target.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path, relative in iter_files(SOURCE):
            archive.writestr(
                zipfile.ZipInfo(relative.as_posix()),
                pack_bytes(path.read_bytes()),
                compress_type=zipfile.ZIP_DEFLATED,
            )
    names = zipfile.ZipFile(target).namelist()
    try:
        label = target.relative_to(ROOT)
    except ValueError:
        label = target
    print(f"{label}  ({len(names)} files, {target.stat().st_size} bytes)")
    for name in names:
        print(f"  {name}")
    return 0


def manifest(path: Path) -> dict[str, tuple[int, int]]:
    with zipfile.ZipFile(path) as archive:
        return {info.filename: (info.file_size, info.CRC) for info in archive.infolist()}


def check(target: Path) -> int:
    with tempfile.TemporaryDirectory() as tmp:
        staged = Path(tmp) / target.name
        build(staged)
        committed, current = manifest(target), manifest(staged)
    if committed == current:
        print(f"{target.relative_to(ROOT)} is current ({len(current)} files)")
        return 0
    print(f"{target.relative_to(ROOT)} is out of date — run python scripts/pack_extension.py")
    for name in sorted(set(committed) | set(current)):
        if committed.get(name) != current.get(name):
            print(f"  {name}: committed={committed.get(name)} current={current.get(name)}")
    return 1


def main() -> int:
    if "--check" in sys.argv:
        return check(TARGET)
    return build(TARGET)


if __name__ == "__main__":
    raise SystemExit(main())
