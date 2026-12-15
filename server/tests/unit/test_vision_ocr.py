import base64
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from panellingo.core.config import Settings
from panellingo.core.exceptions import EngineError
from panellingo.infrastructure.ocr.vision import VisionOcr, image_size, parse_regions

PNG = (
    b"\x89PNG\r\n\x1a\n"
    + b"\x00\x00\x00\rIHDR"
    + (800).to_bytes(4, "big")
    + (1200).to_bytes(4, "big")
    + b"\x08\x06\x00\x00\x00"
)
JPEG = (
    b"\xff\xd8"
    + b"\xff\xe0"
    + (16).to_bytes(2, "big")
    + b"JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    + b"\xff\xc0"
    + (17).to_bytes(2, "big")
    + b"\x08"
    + (480).to_bytes(2, "big")
    + (640).to_bytes(2, "big")
    + b"\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01"
    + b"\xff\xd9"
)

REPLY = {
    "regions": [
        {
            "s": "おはよう",
            "t": "Chào buổi sáng",
            "box": {"x": 0.1, "y": 0.2, "w": 0.4, "h": 0.15, "angle": 6},
            "dir": "h",
            "bg": "#101010",
        },
        {
            "s": "海賊",
            "t": "Hải tặc",
            "box": {"x": 480, "y": 120, "w": 160, "h": 60, "angle": 0},
            "dir": "v",
        },
        {"s": "junk", "t": "", "box": {"x": 0.5, "y": 0.5, "w": 0.1, "h": 0.1}},
        {"s": "junk", "t": "no box"},
    ]
}


def test_image_size_reads_png_and_jpeg_headers() -> None:
    assert image_size(PNG) == (800, 1200)
    assert image_size(JPEG) == (640, 480)
    assert image_size(b"not an image") == (0, 0)
    assert image_size(b"") == (0, 0)


def test_parse_regions_normalises_and_filters() -> None:
    regions = parse_regions(json.dumps(REPLY), (640, 480))
    assert len(regions) == 2  # empty translation and missing box are dropped

    first, second = regions
    assert first.source == "おはよう"
    assert first.translation == "Chào buổi sáng"
    assert first.box.angle == 6.0
    assert first.writing_direction == "horizontal"
    assert first.background_color == "#101010"

    # pixel box divided by the image size
    assert second.box.x == pytest.approx(0.75)
    assert second.box.y == pytest.approx(0.25)
    assert second.box.w == pytest.approx(0.25)
    assert second.box.h == pytest.approx(0.125)
    assert second.writing_direction == "vertical"
    assert second.background_color is None


def test_parse_regions_tolerates_prose_and_junk() -> None:
    assert parse_regions("không có gì") == ()
    assert parse_regions('```json\n{"regions": "nope"}\n```') == ()
    assert (
        parse_regions('{"regions": [{"t": "ok", "box": {"x": -1, "y": 0, "w": 0, "h": 0}}]}') == ()
    )
    # a pixel box needs the image size to normalise; without it the entry is unusable
    assert len(parse_regions(json.dumps(REPLY))) == 1
    assert len(parse_regions(json.dumps(REPLY), (640, 480))) == 2


def test_parse_regions_bare_list() -> None:
    payload = {"regions": [{"t": "x", "box": {"x": 0.5, "y": 0.5, "w": 0.2, "h": 0.1}}]}
    assert len(parse_regions(json.dumps(payload))) == 1


class _Stub:
    """Local chat-completions server: records the request, replays a canned reply."""

    def __init__(self, status: int = 200, content: str | None = None) -> None:
        self.status = status
        self.content = content if content is not None else json.dumps(REPLY)
        self.requests: list[dict] = []
        stub = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_POST(self) -> None:  # noqa: N802
                length = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(length) or b"{}")
                stub.requests.append(
                    {"path": self.path, "headers": dict(self.headers), "body": body}
                )
                if stub.status != 200:
                    payload = b'{"error":"nope"}'
                    self.send_response(stub.status)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(payload)))
                    self.end_headers()
                    self.wfile.write(payload)
                    return
                payload = json.dumps({"choices": [{"message": {"content": stub.content}}]}).encode(
                    "utf-8"
                )
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)

            def log_message(self, *args) -> None:  # silence the test log
                return

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.base_url = f"http://127.0.0.1:{self._server.server_address[1]}/v1"
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def close(self) -> None:
        self._server.shutdown()
        self._server.server_close()


@pytest.fixture
def stub():
    server = _Stub()
    yield server
    server.close()


def _settings(**extra) -> Settings:
    base = {
        "llm_api_key": "test-key",
        "llm_base_url": "http://127.0.0.1:1/v1",
        "llm_model": "text-model",
        "vision_model": "vision-model",
        "target_language": "vi",
    }
    base.update(extra)
    return Settings(**base)


@pytest.mark.anyio
async def test_translate_sends_the_image_and_parses_regions(stub) -> None:
    engine = VisionOcr(_settings(llm_base_url=stub.base_url))
    output = await engine.translate(PNG)

    assert engine.name == "vision"
    assert output.image_size == (800, 1200)
    assert len(output.regions) == 2
    assert output.source_text == "おはよう\n海賊"

    request = stub.requests[0]
    assert request["path"] == "/v1/chat/completions"
    assert request["headers"]["Authorization"] == "Bearer test-key"
    assert request["body"]["model"] == "vision-model"
    content = request["body"]["messages"][1]["content"]
    data_url = content[1]["image_url"]["url"]
    assert data_url.startswith("data:image/png;base64,")
    assert data_url.split(",", 1)[1] == base64.b64encode(PNG).decode("ascii")
    assert "Dịch sang vi" in content[0]["text"]


@pytest.mark.anyio
async def test_translate_falls_back_to_the_text_model() -> None:
    stub = _Stub()
    try:
        engine = VisionOcr(_settings(llm_base_url=stub.base_url, vision_model=""))
        await engine.translate(PNG)
        assert stub.requests[0]["body"]["model"] == "text-model"
    finally:
        stub.close()


@pytest.mark.anyio
async def test_translate_maps_failures_to_engine_error() -> None:
    with pytest.raises(EngineError):
        await VisionOcr(_settings()).translate(b"")  # empty image
    with pytest.raises(EngineError):
        await VisionOcr(_settings(llm_api_key="")).translate(PNG)  # no credentials

    broken = _Stub(status=500)
    try:
        engine = VisionOcr(_settings(llm_base_url=broken.base_url))
        with pytest.raises(EngineError):
            await engine.translate(PNG)
    finally:
        broken.close()

    empty = _Stub(content="xin lỗi, tôi không thấy chữ nào")
    try:
        engine = VisionOcr(_settings(llm_base_url=empty.base_url))
        with pytest.raises(EngineError):
            await engine.translate(PNG)
    finally:
        empty.close()


@pytest.mark.anyio
async def test_translate_reports_unreachable_provider() -> None:
    engine = VisionOcr(_settings(llm_base_url="http://127.0.0.1:1/v1", llm_timeout=2))
    with pytest.raises(EngineError):
        await engine.translate(PNG)


def test_build_engine_selects_by_name_and_rejects_junk(monkeypatch) -> None:
    from panellingo.modules.translation import facade
    from panellingo.modules.translation.domain.protocols import OcrEngine

    assert isinstance(facade.build_engine("lens"), OcrEngine)
    assert facade.build_engine("vision").name == "vision"

    monkeypatch.setenv("PANELLINGO_OCR_ENGINE", "vision")
    from panellingo.core.config import get_settings

    get_settings.cache_clear()
    try:
        assert facade.build_engine().name == "vision"
    finally:
        get_settings.cache_clear()

    with pytest.raises(ValueError):
        facade.build_engine("tesseract")
