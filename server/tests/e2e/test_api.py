import base64

import pytest
from fastapi.testclient import TestClient

from panellingo.core.config import get_settings
from panellingo.modules.translation.domain.entities import Box, EngineOutput, EngineRegion
from panellingo.modules.translation.facade import get_store, get_translation_service
from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService


class StubEngine:
    name = "stub"

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        return EngineOutput(
            regions=(
                EngineRegion(
                    source="おはよう", translation="Chào buổi sáng", box=Box(0.1, 0.1, 0.2, 0.1)
                ),
                EngineRegion(source="海賊", translation="Hải tặc", box=Box(0.5, 0.5, 0.2, 0.1)),
            ),
            image_size=(400, 120),
        )


class StubEditor:
    enabled = True

    async def refine(self, items, glossary, settings):
        return {item["index"]: item["translation"].upper() for item in items}


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("PANELLINGO_DB_PATH", str(tmp_path / "e2e.db"))
    get_settings.cache_clear()
    from panellingo.entrypoints.api import create_app

    store = TranslationStore(str(tmp_path / "api.db"))
    service = TranslationService(StubEngine(), store)
    app = create_app()
    app.dependency_overrides[get_translation_service] = lambda: service
    app.dependency_overrides[get_store] = lambda: store
    with TestClient(app) as test_client:
        yield test_client
    get_settings.cache_clear()


def _payload(data: bytes = b"png-bytes", **extra) -> dict:
    return {"image": base64.b64encode(data).decode(), **extra}


def test_ping(client: TestClient) -> None:
    body = client.get("/v1/ping").json()
    assert body["ok"] is True
    assert body["engine"] == "stub"
    assert body["post_edit"] is False
    assert body["version"]
    assert body["subscribers"] == 0  # nothing is listening to /v1/events yet


def test_translate_returns_regions(client: TestClient) -> None:
    response = client.post("/v1/translate", json=_payload())
    assert response.status_code == 200
    body = response.json()
    assert body["cached"] is False
    assert body["image_width"] == 400
    assert body["engine"] == "stub"
    assert len(body["regions"]) == 2
    region = body["regions"][0]
    assert region["translation"] == "Chào buổi sáng"
    assert region["box"]["w"] == 0.2
    assert region["version"] == 1
    assert region["status"] == "draft"


def test_translate_second_call_is_cached(client: TestClient) -> None:
    client.post("/v1/translate", json=_payload())
    body = client.post("/v1/translate", json=_payload()).json()
    assert body["cached"] is True
    assert all(region["cached"] for region in body["regions"])


def test_translate_refresh_bypasses_the_caches(client: TestClient) -> None:
    client.post("/v1/translate", json=_payload())
    body = client.post("/v1/translate", json=_payload(refresh=True)).json()
    assert body["cached"] is False
    assert all(region["cached"] is False for region in body["regions"])
    segments = client.get("/v1/segments").json()["segments"]
    assert len(segments) == 2  # still one row per region: refreshed in place


def test_translate_accepts_data_url_and_chapter(client: TestClient) -> None:
    encoded = base64.b64encode(b"png").decode()
    body = client.post(
        "/v1/translate",
        json={
            "image": f"data:image/png;base64,{encoded}",
            "series_id": "op",
            "chapter": 4,
            "page": 2,
        },
    ).json()
    assert body["regions"]
    segments = client.get("/v1/segments", params={"series_id": "op", "chapter": 4}).json()[
        "segments"
    ]
    assert segments[0]["page"] == 2


def test_translate_rejects_bad_payloads(client: TestClient) -> None:
    assert client.post("/v1/translate", json={"image": "!!!"}).status_code == 422
    assert client.post("/v1/translate", json={"image": ""}).status_code == 422
    assert client.post("/v1/translate", json={"image": "abc", "pad": 9}).status_code == 422


def test_segments_flow_and_history(client: TestClient) -> None:
    client.post("/v1/translate", json=_payload())
    segments = client.get("/v1/segments").json()["segments"]
    segment_id = segments[0]["id"]

    single = client.get(f"/v1/segments/{segment_id}").json()["segment"]
    assert single["source_raw"] == "おはよう"

    assert (
        client.patch(
            f"/v1/segments/{segment_id}", json={"translation": "x", "version": 99}
        ).status_code
        == 409
    )
    patched = client.patch(
        f"/v1/segments/{segment_id}",
        json={"translation": "sửa tay", "version": 1, "edited_by": "yg"},
    )
    assert patched.status_code == 200
    assert patched.json()["segment"]["version"] == 2
    assert patched.json()["segment"]["status"] == "confirmed"

    history = client.get(f"/v1/segments/{segment_id}/history").json()["history"]
    assert history[0]["translation"] == "Chào buổi sáng"

    assert client.get("/v1/segments/999999").status_code == 404


def test_terms_crud(client: TestClient) -> None:
    created = client.post(
        "/v1/terms",
        json={
            "source_term": "Luffy",
            "target_term": "Luffy",
            "pos": "character",
            "aliases": ["ルフィ"],
        },
    ).json()
    assert created["ok"] is True
    terms = client.get("/v1/terms").json()["terms"]
    assert terms[0]["aliases"] == ["ルフィ"]
    assert client.delete(f"/v1/terms/{terms[0]['id']}").json()["ok"] is True
    assert client.get("/v1/terms").json()["terms"] == []


def test_settings_precedence_over_http(client: TestClient) -> None:
    client.post("/v1/settings", json={"values": {"tone": "neutral"}})
    client.post("/v1/settings", json={"values": {"tone": "casual"}, "series_id": "op"})
    body = client.get("/v1/settings", params={"series_id": "op"}).json()
    assert body["effective"]["tone"] == "casual"
    assert client.get("/v1/settings").json()["effective"]["tone"] == "neutral"


def test_series_endpoints(client: TestClient) -> None:
    client.post("/v1/series", json={"id": "op", "title": "One Piece", "site": "example"})
    client.post("/v1/translate", json=_payload(series_id="op"))
    series = client.get("/v1/series").json()["series"]
    assert series[0]["id"] == "op"
    assert series[0]["segments"] >= 2


def test_stats_and_exports(client: TestClient) -> None:
    client.post("/v1/translate", json=_payload())
    stats = client.get("/v1/stats").json()
    assert stats["segments"] == 2
    assert stats["images"] == 1

    jsonl = client.get("/v1/export").text.strip().splitlines()
    assert len(jsonl) == 2
    assert "Chào buổi sáng" in jsonl[0]

    coco = client.get("/v1/export", params={"format": "coco"}).json()
    assert coco["images"][0]["width"] == 400
    assert len(coco["annotations"]) == 2


def test_refine_without_editor_returns_404(client: TestClient) -> None:
    assert client.post("/v1/refine", json={"series_id": "default"}).status_code == 404


def test_refine_updates_drafts(client: TestClient) -> None:
    client.post("/v1/translate", json=_payload())
    service = client.app.dependency_overrides[get_translation_service]()
    service._post_editor = StubEditor()
    outcome = client.post("/v1/refine", json={"series_id": "default"}).json()
    assert outcome["updated"] == 2
    segments = client.get("/v1/segments").json()["segments"]
    assert segments[0]["translation"] == "CHÀO BUỔI SÁNG"
    assert segments[0]["status"] == "refined"
