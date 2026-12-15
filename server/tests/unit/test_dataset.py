import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from panellingo.modules.translation.dataset import build_dataset, upload_dir
from panellingo.modules.translation.repository.store import TranslationStore

BOX = {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.1}


@pytest.fixture
def store(tmp_path) -> TranslationStore:
    """Two images: one refined + one confirmed line, plus a draft of the same text elsewhere."""
    store = TranslationStore(str(tmp_path / "ds.db"))
    store.save_term("op", "ルフィ", "Luffy", "character", aliases=["Monkey D. Luffy"])
    store.save_translation(
        "img1",
        "op",
        "lens",
        [
            {
                "source": "おはよう",
                "translation": "Chào buổi sáng",
                "status": "refined",
                "box": BOX,
            },
            {"source": "海賊", "translation": "Hải tặc", "status": "confirmed", "box": BOX},
        ],
        chapter=1,
        page=2,
        width=100,
        height=200,
    )
    store.save_translation(
        "img2",
        "op",
        "lens",
        [{"source": "海賊 ", "translation": "Bản nháp", "status": "draft", "box": BOX}],
    )
    return store


def test_write_package(store, tmp_path) -> None:
    out = tmp_path / "dataset"
    manifest = build_dataset(store, out, test_split=0.0)

    assert manifest["rows_in_memory"] == 2  # the draft is filtered out first
    assert manifest["pairs"] == 2
    assert manifest["duplicates_dropped"] == 0
    assert manifest["terms"] == 1
    assert manifest["splits"] == {"test": 0, "train": 2}

    for name in ("pairs.jsonl", "coco.json", "terms.jsonl", "README.md", "manifest.json"):
        assert (out / name).is_file(), name
    assert len(manifest["files"]) == 4  # manifest.json cannot hash itself
    assert all(len(digest) == 64 for digest in manifest["files"].values())

    pairs = [json.loads(line) for line in (out / "pairs.jsonl").read_text("utf-8").splitlines()]
    assert {pair["translation"] for pair in pairs} == {"Chào buổi sáng", "Hải tặc"}
    assert {pair["status"] for pair in pairs} == {"refined", "confirmed"}
    assert pairs[0]["chapter"] == 1

    coco = json.loads((out / "coco.json").read_text("utf-8"))
    assert coco["categories"][0]["name"] == "text"
    assert coco["images"][0]["width"] == 100
    assert coco["annotations"][0]["attributes"]["status"] in {"refined", "confirmed"}

    terms = [json.loads(line) for line in (out / "terms.jsonl").read_text("utf-8").splitlines()]
    assert terms[0]["target_term"] == "Luffy"
    assert terms[0]["aliases"] == ["Monkey D. Luffy"]


def test_draft_collapses_into_confirmed(store, tmp_path) -> None:
    manifest = build_dataset(
        store, tmp_path / "w", statuses=("refined", "confirmed", "draft"), test_split=0.0
    )
    assert manifest["rows_in_memory"] == 3
    assert manifest["pairs"] == 2
    assert manifest["duplicates_dropped"] == 1
    pairs = (tmp_path / "w" / "pairs.jsonl").read_text("utf-8")
    assert "Hải tặc" in pairs and "Bản nháp" not in pairs  # confirmed wins


def test_status_filter(store, tmp_path) -> None:
    only_confirmed = build_dataset(store, tmp_path / "c", statuses=("confirmed",))
    assert only_confirmed["pairs"] == 1
    with pytest.raises(ValueError):
        build_dataset(store, tmp_path / "x", statuses=("bogus",))
    with pytest.raises(ValueError):
        build_dataset(store, tmp_path / "y", test_split=1.0)


def test_split_is_deterministic(store, tmp_path) -> None:
    first = build_dataset(store, tmp_path / "a", test_split=0.5)
    second = build_dataset(store, tmp_path / "b", test_split=0.5)
    assert first["splits"] == second["splits"] == {"test": 1, "train": 1}
    assert first["files"] == second["files"]  # same seed, same bytes


def test_upload_puts_every_file(store, tmp_path) -> None:
    received: dict[str, bytes] = {}

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_PUT(self):  # noqa: N802
            length = int(self.headers.get("Content-Length") or 0)
            received[self.path.lstrip("/")] = self.rfile.read(length)
            self.send_response(201)
            self.send_header("Content-Length", "0")
            self.end_headers()

        def log_message(self, *args):  # silence the test output
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        out = tmp_path / "dataset"
        build_dataset(store, out, test_split=0.0)
        results = upload_dir(f"http://127.0.0.1:{server.server_port}/bucket", out, token="t")
    finally:
        server.shutdown()

    assert {name for name, _ in results} == {path.split("/", 1)[1] for path in received}
    assert {status for _, status in results} == {201}
    assert set(received) == {
        "bucket/pairs.jsonl",
        "bucket/coco.json",
        "bucket/terms.jsonl",
        "bucket/README.md",
        "bucket/manifest.json",
    }
    assert "Chào" in received["bucket/pairs.jsonl"].decode("utf-8")


def test_upload_reports_http_failures(store, tmp_path) -> None:
    class Deny(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_PUT(self):  # noqa: N802
            length = int(self.headers.get("Content-Length") or 0)
            self.rfile.read(length)
            self.send_response(403)
            self.send_header("Content-Length", "0")
            self.end_headers()

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Deny)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        out = tmp_path / "dataset"
        build_dataset(store, out, test_split=0.0)
        results = upload_dir(f"http://127.0.0.1:{server.server_port}/bucket", out)
    finally:
        server.shutdown()

    assert {status for _, status in results} == {403}
