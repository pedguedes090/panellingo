import os
import subprocess
import sys
from pathlib import Path

import pytest

from panellingo.modules.translation.repository.store import TranslationStore

SERVER = Path(__file__).resolve().parents[2]


def _seed(db: Path) -> None:
    store = TranslationStore(str(db))
    store.save_translation(
        "img",
        "verify",
        "stub",
        [
            {
                "source": "おはよう",
                "translation": "Chào buổi sáng, thế giới",
                "box": {"x": 0.1, "y": 0.1, "w": 0.2, "h": 0.1},
            }
        ],
        width=100,
        height=50,
    )
    store.close()


def _run(args: list[str], db: Path, console: str) -> subprocess.CompletedProcess[str]:
    env = {**os.environ, "PANELLINGO_DB_PATH": str(db), "PYTHONIOENCODING": console}
    return subprocess.run(
        [sys.executable, "-m", "panellingo.entrypoints.cli", *args],
        cwd=SERVER,
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=120,
    )


@pytest.mark.parametrize("console", ["utf-8", "cp1252"])
def test_export_survives_a_non_utf8_console(tmp_path, console: str) -> None:
    """Regression: printing Vietnamese to a cp1252 console used to raise UnicodeEncodeError."""
    db = tmp_path / "cli.db"
    _seed(db)
    for args in (["export"], ["export", "--format", "coco"], ["stats", "--json"]):
        completed = _run(args, db, console)
        assert completed.returncode == 0, f"{args} on {console}: {completed.stderr}"
        assert "Traceback" not in completed.stderr


def test_export_jsonl_keeps_the_translation(tmp_path) -> None:
    db = tmp_path / "cli.db"
    _seed(db)
    completed = _run(["export"], db, "cp1252")
    assert "Chào buổi sáng" in completed.stdout


def test_translate_accepts_refresh_flag() -> None:
    from panellingo.entrypoints.cli import _build_parser

    assert _build_parser().parse_args(["translate", "img.png"]).refresh is False
    assert _build_parser().parse_args(["translate", "img.png", "--refresh"]).refresh is True
