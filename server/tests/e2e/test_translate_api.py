import base64

import pytest
from fastapi.testclient import TestClient

from panellingo.entrypoints.api import create_app
from panellingo.modules.translation.facade import get_store, get_translation_service
from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService


class StubEngine:
    name = "stub"

    async def translate(self, image_bytes: bytes) -> tuple[str, str]:
        return "おはよう", "Chào buổi sáng"


@pytest.fixture
def client(tmp_path) -> TestClient:
    store = TranslationStore(str(tmp_path / "e2e.db"))
    app = create_app()
    app.dependency_overrides[get_translation_service] = lambda: TranslationService(StubEngine(), store)
    app.dependency_overrides[get_store] = lambda: store
    return TestClient(app)


def test_ping() -> None:
    response = TestClient(create_app()).get("/v1/ping")
    assert response.status_code == 200
    assert response.json() == {"ok": True}


def test_translate_ok(client: TestClient) -> None:
    response = client.post(
        "/v1/translate", json={"image": base64.b64encode(b"png-bytes").decode()}
    )
    assert response.status_code == 200
    data = response.json()
    assert data["source"] == "おはよう"
    assert data["translation"] == "Chào buổi sáng"
    assert data["cached"] is False


def test_translate_invalid_base64(client: TestClient) -> None:
    response = client.post("/v1/translate", json={"image": "!!!"})
    assert response.status_code == 422


def test_translate_empty_image(client: TestClient) -> None:
    response = client.post("/v1/translate", json={"image": ""})
    assert response.status_code == 422


def test_segments_and_terms_flow(client: TestClient) -> None:
    client.post("/v1/translate", json={"image": base64.b64encode(b"png").decode()})
    segments = client.get("/v1/segments").json()["segments"]
    assert len(segments) == 1
    client.post("/v1/terms", json={"source_term": "Luffy", "target_term": "Lùfy"})
    terms = client.get("/v1/terms").json()["terms"]
    assert terms[0]["target_term"] == "Lùfy"
    stats = client.get("/v1/stats").json()
    assert stats["segments"] == 1
    assert stats["terms"] == 1


def test_export_jsonl(client: TestClient) -> None:
    client.post("/v1/translate", json={"image": base64.b64encode(b"png").decode()})
    response = client.get("/v1/export")
    assert response.status_code == 200
    assert "Chào buổi sáng" in response.text


def test_update_segment_conflict(client: TestClient) -> None:
    client.post("/v1/translate", json={"image": base64.b64encode(b"png").decode()})
    segments = client.get("/v1/segments").json()["segments"]
    segment_id = segments[0]["id"]
    response = client.patch(
        f"/v1/segments/{segment_id}", json={"translation": "sửa tay", "version": 99}
    )
    assert response.status_code == 409
    response = client.patch(
        f"/v1/segments/{segment_id}", json={"translation": "sửa tay", "version": 1}
    )
    assert response.status_code == 200
    updated = client.get("/v1/segments").json()["segments"][0]
    assert updated["translation"] == "sửa tay"
    assert updated["status"] == "confirmed"
    assert updated["version"] == 2
