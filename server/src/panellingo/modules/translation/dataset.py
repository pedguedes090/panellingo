"""Dataset build: turn the translation memory into a small, versioned package.

Layout of a built dataset (all files are plain UTF-8):

    pairs.jsonl      {"source","translation","series_id","chapter","status"}
    coco.json        bounding boxes, one annotation per segment
    terms.jsonl      the glossary, so a reviewer can see the canon
    manifest.json    counts, split sizes, per-file sha256, filter arguments
    README.md        what this is and what it must not be used for

``upload`` pushes a built directory to any HTTP endpoint that accepts PUT — a presigned
S3/R2 URL, a MinIO bucket, or your own collector. No SDK, no credentials in the repo.
"""

from __future__ import annotations

import hashlib
import json
import random
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from panellingo.modules.translation.repository.store import TranslationStore, normalize_source

DEFAULT_STATUSES = ("confirmed", "refined")
BUILDABLE = {*DEFAULT_STATUSES, "draft"}


def _sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _pairs(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    seen: dict[str, dict[str, Any]] = {}
    for row in rows:
        key = normalize_source(row["source_raw"])
        if not key or not row["translation"].strip():
            continue
        # A hand-confirmed line wins over a machine draft of the same source.
        if key in seen and seen[key]["status"] == "confirmed":
            continue
        seen[key] = {
            "source": row["source_raw"],
            "translation": row["translation"],
            "series_id": row["series_id"],
            "chapter": row["chapter"],
            "status": row["status"],
        }
    return sorted(seen.values(), key=lambda pair: (pair["series_id"], pair["source"]))


def build_dataset(
    store: TranslationStore,
    out_dir: Path,
    series_id: str | None = None,
    statuses: tuple[str, ...] = DEFAULT_STATUSES,
    test_split: float = 0.1,
    seed: int = 13,
) -> dict[str, Any]:
    """Write the package and return its manifest."""
    unknown = set(statuses) - BUILDABLE
    if unknown:
        raise ValueError(f"unknown status: {', '.join(sorted(unknown))}")
    if not 0.0 <= test_split < 1.0:
        raise ValueError("test_split must be in [0, 1)")

    rows = [
        row
        for row in store.list_segments(series_id=series_id, limit=1_000_000)
        if row["status"] in statuses
    ]
    pairs = _pairs(rows)

    out_dir.mkdir(parents=True, exist_ok=True)
    shuffled = list(pairs)
    random.Random(seed).shuffle(shuffled)
    cut = int(round(len(shuffled) * test_split))
    splits = {"test": shuffled[:cut], "train": shuffled[cut:]}

    (out_dir / "pairs.jsonl").write_text(
        "\n".join(json.dumps(pair, ensure_ascii=False) for pair in pairs) + ("\n" if pairs else ""),
        encoding="utf-8",
    )
    (out_dir / "coco.json").write_text(store.export_coco(series_id=series_id), encoding="utf-8")
    terms = store.list_terms(series_id)
    (out_dir / "terms.jsonl").write_text(
        "\n".join(json.dumps(term, ensure_ascii=False) for term in terms) + ("\n" if terms else ""),
        encoding="utf-8",
    )

    manifest: dict[str, Any] = {
        "format_version": 1,
        "rows_in_memory": len(rows),
        "pairs": len(pairs),
        "duplicates_dropped": len(rows) - len(pairs),
        "terms": len(terms),
        "splits": {name: len(items) for name, items in splits.items()},
        "filters": {
            "series_id": series_id,
            "statuses": list(statuses),
            "test_split": test_split,
            "seed": seed,
        },
        "files": {},
    }
    (out_dir / "README.md").write_text(
        "# Panellingo dataset\n\n"
        "Machine translations of comic text regions, with their normalised boxes and the\n"
        "series glossary that was in force when they were produced.\n\n"
        "Statuses: `draft` is untouched engine output, `refined` went through the LLM post-edit,\n"
        "`confirmed` was corrected by a human.\n\n"
        "This is training/evaluation material for translation quality. It is **not** a\n"
        "redistribution of any chapter: no page images are included, only the text you already\n"
        "had access to read. Check the terms of the site each line came from before sharing.\n",
        encoding="utf-8",
    )
    for name in ("pairs.jsonl", "coco.json", "terms.jsonl", "README.md"):
        manifest["files"][name] = _sha256(out_dir / name)
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    return manifest


def upload_dir(
    base_url: str,
    directory: Path,
    token: str = "",
    timeout: float = 60.0,
) -> list[tuple[str, int]]:
    """PUT every file in ``directory`` under ``base_url`` (S3/R2 presign, MinIO, collector)."""
    results: list[tuple[str, int]] = []
    base = base_url.rstrip("/")
    for path in sorted(directory.rglob("*")):
        if not path.is_file():
            continue
        relative = path.relative_to(directory).as_posix()
        request = urllib.request.Request(
            f"{base}/{relative}",
            data=path.read_bytes(),
            method="PUT",
            headers={
                "Content-Type": "application/x-ndjson"
                if path.suffix in {".jsonl"}
                else "application/json"
                if path.suffix in {".json"}
                else "text/markdown",
                **({"Authorization": f"Bearer {token}"} if token else {}),
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                results.append((relative, response.status))
        except urllib.error.HTTPError as error:
            results.append((relative, error.code))
    return results
