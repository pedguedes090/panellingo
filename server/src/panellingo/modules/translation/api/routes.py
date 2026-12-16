from __future__ import annotations

from dataclasses import asdict
from typing import Any

from fastapi import APIRouter, Depends, Query
from fastapi.responses import PlainTextResponse, StreamingResponse

from panellingo import __version__
from panellingo.core.events import bus
from panellingo.core.exceptions import NotFoundError
from panellingo.modules.translation.api.schemas import (
    AckResponse,
    RefineRequest,
    RegionModel,
    SegmentUpdateRequest,
    SeriesRequest,
    SettingsRequest,
    TermRequest,
    TranslateRequest,
    TranslateResponse,
)
from panellingo.modules.translation.facade import get_store, get_translation_service
from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService

router = APIRouter()


@router.get("/v1/ping")
async def ping(service: TranslationService = Depends(get_translation_service)) -> dict[str, Any]:
    return {
        "ok": True,
        "version": __version__,
        "engine": service.engine_name,
        "post_edit": service.post_edit_enabled,
        "subscribers": bus.subscribers,
    }


@router.post("/v1/translate")
async def translate(
    body: TranslateRequest,
    service: TranslationService = Depends(get_translation_service),
) -> TranslateResponse:
    result = await service.translate(
        body.image_bytes(),
        series_id=body.series_id,
        chapter=body.chapter,
        page=body.page,
        pad=body.pad,
        refresh=body.refresh,
    )
    return TranslateResponse(
        source=result.source,
        translation=result.translation,
        engine=result.engine,
        cached=result.cached,
        image_width=result.image_size[0],
        image_height=result.image_size[1],
        regions=[RegionModel(**asdict(region)) for region in result.regions],
        overlay_image=result.overlay_image,
        timings_ms=result.timings_ms,
    )


@router.get("/v1/segments")
async def list_segments(
    series_id: str | None = None,
    chapter: int | None = None,
    since: str | None = None,
    limit: int = Query(default=1000, ge=1, le=5000),
    store: TranslationStore = Depends(get_store),
) -> dict[str, Any]:
    return {
        "segments": store.list_segments(
            series_id=series_id, chapter=chapter, since=since, limit=limit
        )
    }


@router.get("/v1/segments/{segment_id}")
async def get_segment(
    segment_id: int, store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    segment = store.get_segment(segment_id)
    if segment is None:
        raise NotFoundError(f"segment {segment_id} not found")
    return {"segment": segment}


@router.get("/v1/segments/{segment_id}/history")
async def segment_history(
    segment_id: int, store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    return {"history": store.segment_history(segment_id)}


@router.patch("/v1/segments/{segment_id}")
async def update_segment(
    segment_id: int, body: SegmentUpdateRequest, store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    segment = store.update_translation(
        segment_id, body.translation, body.version, edited_by=body.edited_by
    )
    bus.publish(
        "segment",
        {
            "segment_id": segment_id,
            "translation": segment["translation"],
            "version": segment["version"],
        },
    )
    return {"segment": segment}


@router.post("/v1/refine")
async def refine(
    body: RefineRequest, service: TranslationService = Depends(get_translation_service)
) -> dict[str, Any]:
    return await service.refine_series(body.series_id, body.chapter, body.force)


@router.get("/v1/terms")
async def list_terms(
    series_id: str | None = None, store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    return {"terms": store.list_terms(series_id)}


@router.post("/v1/terms")
async def add_term(
    body: TermRequest, store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    term_id = store.save_term(
        body.series_id, body.source_term, body.target_term, body.pos, body.notes, body.aliases
    )
    return {"ok": True, "id": term_id}


@router.delete("/v1/terms/{term_id}")
async def delete_term(
    term_id: int, store: TranslationStore = Depends(get_store)
) -> dict[str, bool]:
    return {"ok": store.delete_term(term_id)}


@router.get("/v1/settings")
async def get_settings_route(
    user_id: str = "", series_id: str = "", store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    return {
        "settings": store.list_settings(user_id, series_id),
        "effective": store.effective_settings(user_id, series_id),
    }


@router.post("/v1/settings")
async def set_settings_route(
    body: SettingsRequest, store: TranslationStore = Depends(get_store)
) -> AckResponse:
    store.set_settings(body.values, body.user_id, body.series_id)
    return AckResponse(detail={"effective": store.effective_settings(body.user_id, body.series_id)})


@router.get("/v1/series")
async def list_series(store: TranslationStore = Depends(get_store)) -> dict[str, Any]:
    return {"series": store.list_series()}


@router.post("/v1/series")
async def upsert_series(
    body: SeriesRequest, store: TranslationStore = Depends(get_store)
) -> dict[str, Any]:
    return {"series": store.upsert_series(body.id, body.title, body.site)}


@router.get("/v1/stats")
async def stats(store: TranslationStore = Depends(get_store)) -> dict[str, Any]:
    return store.stats()


@router.get("/v1/export")
async def export(
    series_id: str | None = None,
    format: str = Query(default="jsonl", pattern="^(jsonl|coco)$"),
    status: str | None = None,
    store: TranslationStore = Depends(get_store),
) -> PlainTextResponse:
    if format == "coco":
        return PlainTextResponse(
            store.export_coco(series_id, status), media_type="application/json"
        )
    body = store.export_jsonl(series_id, status)
    return PlainTextResponse(body + ("\n" if body else ""), media_type="application/x-ndjson")


@router.get("/v1/events")
async def events() -> StreamingResponse:
    async def stream():
        async for message in bus.stream():
            yield bus.format(message)

    return StreamingResponse(
        stream(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )
