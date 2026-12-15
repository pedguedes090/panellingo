from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import PlainTextResponse

from panellingo.modules.translation.api.schemas import SegmentUpdateRequest, TermRequest, TranslateRequest, TranslateResponse
from panellingo.modules.translation.facade import get_store, get_translation_service
from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService

router = APIRouter()


@router.get("/v1/ping")
async def ping() -> dict[str, bool]:
    return {"ok": True}


@router.post("/v1/translate")
async def translate(
    body: TranslateRequest, service: TranslationService = Depends(get_translation_service)
) -> TranslateResponse:
    result = await service.translate(body.image_bytes(), series_id=body.series_id)
    return TranslateResponse(
        source=result.source,
        translation=result.translation,
        engine=service.engine_name,
        cached=result.cached,
    )


@router.get("/v1/segments")
async def list_segments(
    series_id: str | None = None,
    since: str | None = None,
    store: TranslationStore = Depends(get_store),
) -> dict:
    return {"segments": store.list_segments(series_id=series_id, since=since)}


@router.get("/v1/terms")
async def list_terms(series_id: str | None = None, store: TranslationStore = Depends(get_store)) -> dict:
    return {"terms": store.list_terms(series_id)}


@router.post("/v1/terms")
async def add_term(body: TermRequest, store: TranslationStore = Depends(get_store)) -> dict[str, bool]:
    store.save_term(body.series_id, body.source_term, body.target_term, body.pos, body.notes)
    return {"ok": True}


@router.patch("/v1/segments/{segment_id}")
async def update_segment(
    segment_id: int, body: SegmentUpdateRequest, store: TranslationStore = Depends(get_store)
) -> dict[str, bool]:
    if not store.update_translation(segment_id, body.translation, body.version):
        raise HTTPException(status_code=409, detail="version conflict, reload segments")
    return {"ok": True}


@router.get("/v1/stats")
async def stats(store: TranslationStore = Depends(get_store)) -> dict[str, int]:
    return store.stats()


@router.get("/v1/export")
async def export(store: TranslationStore = Depends(get_store)) -> PlainTextResponse:
    return PlainTextResponse(store.export_jsonl(), media_type="application/x-ndjson")
