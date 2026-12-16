from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path

from panellingo import __version__


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="panellingo", description="Panellingo translation server")
    parser.add_argument("--version", action="version", version=__version__)
    sub = parser.add_subparsers(dest="command", required=True)

    serve = sub.add_parser("serve", help="run the HTTP API")
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8000)
    serve.add_argument("--reload", action="store_true")

    translate = sub.add_parser("translate", help="translate one image file and print JSON")
    translate.add_argument("image", type=Path)
    translate.add_argument("--series", default="default")
    translate.add_argument("--chapter", type=int, default=None)
    translate.add_argument("--page", type=int, default=None)
    translate.add_argument(
        "--refresh", action="store_true", help="re-run OCR + post-edit past both caches"
    )

    stats = sub.add_parser("stats", help="print translation memory counters")
    stats.add_argument("--json", action="store_true")

    dataset = sub.add_parser("dataset", help="build (and optionally upload) a dataset package")
    dataset.add_argument("--out", type=Path, default=Path("dataset"))
    dataset.add_argument("--series", default=None)
    dataset.add_argument("--status", action="append", default=None, help="repeatable")
    dataset.add_argument("--test-split", type=float, default=0.1)
    dataset.add_argument("--upload", default=None, help="base URL that accepts PUT")
    dataset.add_argument("--token", default="")

    export = sub.add_parser("export", help="export the translation memory")
    export.add_argument("--format", choices=["jsonl", "coco"], default="jsonl")
    export.add_argument("--series", default=None)
    export.add_argument("--status", default=None)
    export.add_argument("-o", "--out", type=Path, default=None)

    return parser


async def _translate(args: argparse.Namespace) -> int:
    from panellingo.modules.translation.facade import build_engine, get_post_editor, get_store
    from panellingo.modules.translation.service.translation_service import TranslationService

    payload = args.image.read_bytes()
    service = TranslationService(build_engine(), get_store(), get_post_editor())
    result = await service.translate(
        payload, series_id=args.series, chapter=args.chapter, page=args.page, refresh=args.refresh
    )
    print(
        json.dumps(
            {
                "series_id": args.series,
                "engine": result.engine,
                "cached": result.cached,
                "image_size": result.image_size,
                "timings_ms": result.timings_ms,
                "regions": [
                    {
                        "source": region.source,
                        "translation": region.translation,
                        "box": region.box.as_dict(),
                        "status": region.status,
                        "cached": region.cached,
                    }
                    for region in result.regions
                ],
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


def _force_utf8_stdio() -> None:
    """A Windows console defaults to cp1252 and dies on the first Vietnamese character."""
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, OSError, ValueError):
            pass


def main(argv: list[str] | None = None) -> int:
    _force_utf8_stdio()
    args = _build_parser().parse_args(argv)

    if args.command == "serve":
        import uvicorn

        uvicorn.run(
            "panellingo.entrypoints.api:app",
            host=args.host,
            port=args.port,
            reload=args.reload,
        )
        return 0

    if args.command == "translate":
        return asyncio.run(_translate(args))

    if args.command == "stats":
        from panellingo.modules.translation.facade import get_store

        stats = get_store().stats()
        print(json.dumps(stats, ensure_ascii=False, indent=2) if args.json else stats)
        return 0

    if args.command == "dataset":
        from panellingo.modules.translation.dataset import (
            DEFAULT_STATUSES,
            build_dataset,
            upload_dir,
        )
        from panellingo.modules.translation.facade import get_store

        manifest = build_dataset(
            get_store(),
            args.out,
            series_id=args.series,
            statuses=tuple(args.status) if args.status else DEFAULT_STATUSES,
            test_split=args.test_split,
        )
        print(
            json.dumps(
                {key: manifest[key] for key in ("pairs", "duplicates_dropped", "splits", "terms")},
                ensure_ascii=False,
            )
        )
        if args.upload:
            for name, status in upload_dir(args.upload, args.out, args.token):
                print(f"PUT {name} -> {status}")
        return 0

    if args.command == "export":
        from panellingo.modules.translation.facade import get_store

        store = get_store()
        body = (
            store.export_coco(args.series, args.status)
            if args.format == "coco"
            else store.export_jsonl(args.series, args.status)
        )
        if args.out:
            args.out.write_text(
                body + ("\n" if body and args.format == "jsonl" else ""), encoding="utf-8"
            )
            print(args.out)
        else:
            print(body)
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(main())
