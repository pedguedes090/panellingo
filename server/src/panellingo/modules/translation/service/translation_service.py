from __future__ import annotations

import hashlib
from collections.abc import Iterable
from time import monotonic
from typing import Any

from panellingo.core.config import Settings, get_settings
from panellingo.core.events import EventBus, bus
from panellingo.core.exceptions import NotFoundError
from panellingo.infrastructure.overlay import render_overlay
from panellingo.modules.translation.domain.entities import (
    Box,
    EngineOutput,
    EngineRegion,
    TextRegion,
    TranslationResult,
)
from panellingo.modules.translation.domain.glossary import term_matches
from panellingo.modules.translation.domain.protocols import OcrEngine, PostEditor
from panellingo.modules.translation.repository.store import TranslationStore, normalize_source


def _drop_art_misdetections(
    regions: tuple[EngineRegion, ...], image_size: tuple[int, int]
) -> tuple[EngineRegion, ...]:
    """Two kinds of artwork come back dressed as text; both get dropped.

    A face pattern or a texture is reported as glyphs that are not even the
    page's script ("عال" on a Chinese page), and stylised lettering - a book
    spine, calligraphy - as two or three glyphs spread over a slab of the
    page. Real short bubbles are small; real lines that big carry a sentence.
    The phone's Lens renderer skips both the same way - painting them erases
    the character art underneath.
    """
    width, height = image_size
    if not width or not height:
        return regions
    kept = []
    for region in regions:
        source = (region.source or "").strip()
        area = region.box.w * region.box.h
        if area < 0.012:
            kept.append(region)
            continue
        chars = len(source)
        if chars <= 3 and area >= 0.03:
            continue
        cjk = sum(
            1
            for ch in source
            if "\u2e80" <= ch <= "\u9fff"
            or "\u3040" <= ch <= "\u30ff"
            or "\uac00" <= ch <= "\ud7af"
        )
        if cjk * 2 < chars:
            continue
        kept.append(region)
    return tuple(kept)


def _segment_to_region(segment: dict[str, Any], cached: bool) -> TextRegion:
    return TextRegion(
        id=segment.get("id"),
        source=segment.get("source_raw", ""),
        translation=segment.get("translation", ""),
        box=Box.from_dict(segment.get("box") or {}),
        writing_direction=segment.get("writing_direction", "horizontal"),
        alignment=segment.get("alignment", "left"),
        text_color=segment.get("text_color"),
        background_color=segment.get("background_color"),
        status=segment.get("status", "draft"),
        version=int(segment.get("version", 1)),
        cached=cached,
        refined=segment.get("status") == "refined",
    )


class TranslationService:
    def __init__(
        self,
        engine: OcrEngine,
        store: TranslationStore,
        post_editor: PostEditor | None = None,
        events: EventBus | None = None,
        settings: Settings | None = None,
    ) -> None:
        self._engine = engine
        self._store = store
        self._post_editor = post_editor
        self._events = events or bus
        self._settings = settings

    @property
    def settings(self) -> Settings:
        if self._settings is None:
            self._settings = get_settings()
        return self._settings

    @property
    def engine_name(self) -> str:
        return self._engine.name

    @property
    def post_edit_enabled(self) -> bool:
        return bool(self._post_editor is not None and getattr(self._post_editor, "enabled", False))

    async def translate(
        self,
        image_bytes: bytes,
        series_id: str = "default",
        chapter: int | None = None,
        page: int | None = None,
        pad: float | None = None,
        refresh: bool = False,
    ) -> TranslationResult:
        started = monotonic()
        image_hash = hashlib.sha256(image_bytes).hexdigest()
        metrics: dict[str, int] = {"translate_total": 1}

        # refresh re-runs everything: no image cache, no translation memory.
        known = None if refresh else self._store.get_image(image_hash)
        if known is not None:
            segments = self._store.image_segments(image_hash)
            if segments:
                metrics["image_hit"] = 1
                regions = tuple(_segment_to_region(segment, cached=True) for segment in segments)
                overlay_started = monotonic()
                overlay_image = render_overlay(image_bytes, regions)
                overlay_ms = (monotonic() - overlay_started) * 1000
                if overlay_image:
                    metrics["overlay_render"] = 1
                self._store.bump_many(metrics)
                return self._result(
                    regions,
                    known.get("engine") or self.engine_name,
                    True,
                    started,
                    overlay_image=overlay_image,
                    extra={"overlay": overlay_ms},
                )

        output: EngineOutput = await self._engine.translate(image_bytes)
        output = EngineOutput(
            regions=_drop_art_misdetections(output.regions, output.image_size),
            image_size=output.image_size,
        )
        engine_ms = (monotonic() - started) * 1000

        padding = pad if pad is not None else self.settings.region_padding
        glossary = self._store.list_terms(series_id)
        needles = [
            needle
            for term in glossary
            for needle in [
                str(term.get("source_term") or ""),
                *(str(alias) for alias in term.get("aliases", [])),
            ]
            if needle
        ]
        originals = [region for region in output.regions if region.translation.strip()]

        drafts: list[dict[str, Any]] = []
        pending: list[dict[str, str | int]] = []
        cached_hits = 0
        glossary_hits = 0
        for region in originals:
            source_norm = normalize_source(region.source)
            hit = (
                self._store.find_cached_translation(source_norm, series_id)
                if source_norm and not refresh
                else None
            )
            if source_norm and any(term_matches(needle, source_norm) for needle in needles):
                glossary_hits += 1
            if hit is not None:
                cached_hits += 1
                metrics["region_hit"] = metrics.get("region_hit", 0) + 1
                drafts.append(
                    {
                        "source": region.source,
                        "source_norm": source_norm,
                        "translation": hit["translation"],
                        "status": hit["status"],
                        "box": self._pad(region.box, padding),
                        "writing_direction": hit.get("writing_direction")
                        or region.writing_direction,
                        "alignment": hit.get("alignment") or region.alignment,
                        "text_color": region.text_color,
                        "background_color": region.background_color,
                        "line_boxes": list(region.line_boxes),
                        "engine": hit.get("engine") or self.engine_name,
                        "cached": True,
                    }
                )
                continue
            metrics["region_miss"] = metrics.get("region_miss", 0) + 1
            drafts.append(
                {
                    "source": region.source,
                    "source_norm": source_norm,
                    "translation": region.translation,
                    "status": "draft",
                    "box": self._pad(region.box, padding),
                    "writing_direction": region.writing_direction,
                    "alignment": region.alignment,
                    "text_color": region.text_color,
                    "background_color": region.background_color,
                    "line_boxes": list(region.line_boxes),
                    "engine": self.engine_name,
                    "cached": False,
                }
            )
            if self._post_editor is not None:
                pending.append(
                    {
                        "index": len(drafts) - 1,
                        "source": region.source,
                        "translation": region.translation,
                    }
                )

        refine_ms = 0.0
        if pending and self._post_editor is not None:
            refine_started = monotonic()
            refined = await self._post_editor.refine(
                pending, glossary, self._store.effective_settings(series_id=series_id)
            )
            refine_ms = (monotonic() - refine_started) * 1000
            for index, text in refined.items():
                if 0 <= index < len(drafts) and text.strip():
                    drafts[index]["translation"] = text.strip()
                    drafts[index]["status"] = "refined"
                    metrics["refine_ok"] = metrics.get("refine_ok", 0) + 1

        if glossary_hits:
            metrics["glossary_hit"] = metrics.get("glossary_hit", 0) + glossary_hits

        # The overlay is composited after the post-edit so the picture carries
        # the refined text; a failure leaves it None and the client keeps its
        # own box rendering.
        overlay_started = monotonic()
        overlay_image = render_overlay(image_bytes, drafts)
        overlay_ms = (monotonic() - overlay_started) * 1000
        if overlay_image:
            metrics["overlay_render"] = 1

        stored = self._store.save_translation(
            image_hash=image_hash,
            series_id=series_id,
            engine=self.engine_name,
            regions=drafts,
            chapter=chapter,
            page=page,
            width=output.image_size[0],
            height=output.image_size[1],
            refresh=refresh,
        )
        cached_flags = [bool(draft.get("cached")) for draft in drafts]
        regions = tuple(
            _segment_to_region(
                segment,
                cached=cached_flags[segment["ord"]]
                if segment["ord"] < len(cached_flags)
                else False,
            )
            for segment in stored
        )
        result = self._result(
            regions,
            self.engine_name,
            False,
            started,
            image_size=output.image_size,
            overlay_image=overlay_image,
            extra={
                "ocr": engine_ms,
                "refine": refine_ms,
                "overlay": overlay_ms,
                "cached_regions": cached_hits,
            },
        )
        self._store.bump_many(metrics)
        self._events.publish(
            "translated",
            {"series_id": series_id, "image_hash": image_hash, "segments": len(regions)},
        )
        return result

    async def refine_series(
        self, series_id: str, chapter: int | None = None, force: bool = False
    ) -> dict[str, Any]:
        """Re-run the post-edit over stored drafts, e.g. after the glossary or tone changed."""
        if self._post_editor is None:
            raise NotFoundError("post-edit is not configured (no LLM credentials)")
        segments = [
            segment
            for segment in self._store.list_segments(series_id=series_id, chapter=chapter)
            if force or segment["status"] != "confirmed"
        ]
        if not segments:
            return {"updated": 0, "candidates": 0}
        glossary = self._store.list_terms(series_id)
        settings = self._store.effective_settings(series_id=series_id)
        items = [
            {
                "index": position,
                "source": segment["source_raw"],
                "translation": segment["translation"],
            }
            for position, segment in enumerate(segments)
        ]
        refined = await self._post_editor.refine(items, glossary, settings)
        for position, text in refined.items():
            if 0 <= position < len(segments) and text.strip():
                segment_id = segments[position]["id"]
                self._store.mark_refined(segment_id, text.strip())
                self._events.publish(
                    "segment",
                    {
                        "segment_id": segment_id,
                        "translation": text.strip(),
                        "version": segments[position]["version"],
                    },
                )
        return {"updated": len(refined), "candidates": len(segments)}

    def _pad(self, box: Box, factor: float) -> dict[str, float]:
        if factor <= 1.0:
            return box.as_dict()
        return box.padded(factor).as_dict()

    def _result(
        self,
        regions: Iterable[TextRegion],
        engine: str,
        cached: bool,
        started: float,
        image_size: tuple[int, int] = (0, 0),
        extra: dict[str, float] | None = None,
        overlay_image: str | None = None,
    ) -> TranslationResult:
        regions = tuple(regions)
        timings = {"total": round((monotonic() - started) * 1000, 2), **(extra or {})}
        return TranslationResult(
            source="\n".join(region.source for region in regions if region.source.strip()),
            translation="\n".join(
                region.translation for region in regions if region.translation.strip()
            ),
            regions=regions,
            image_size=image_size,
            engine=engine,
            cached=cached,
            timings_ms=timings,
            overlay_image=overlay_image,
        )
