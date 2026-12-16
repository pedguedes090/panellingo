from __future__ import annotations

from dataclasses import dataclass, field

HORIZONTAL = "horizontal"
VERTICAL = "vertical"


@dataclass(frozen=True)
class Box:
    """Normalised rectangle (0..1) inside the cropped image, y grows downwards."""

    x: float
    y: float
    w: float
    h: float
    angle: float = 0.0

    @classmethod
    def from_center(cls, cx: float, cy: float, w: float, h: float, angle: float = 0.0) -> Box:
        return cls(x=cx - w / 2, y=cy - h / 2, w=w, h=h, angle=angle)

    def union(self, other: Box) -> Box:
        x1 = min(self.x, other.x)
        y1 = min(self.y, other.y)
        x2 = max(self.x + self.w, other.x + other.w)
        y2 = max(self.y + self.h, other.y + other.h)
        return Box(x=x1, y=y1, w=x2 - x1, h=y2 - y1)

    def padded(self, factor: float, limit: tuple[float, float] = (1.0, 1.0)) -> Box:
        """Grow around the centre by ``factor``, clamped to the image bounds."""
        cx, cy = self.x + self.w / 2, self.y + self.h / 2
        w, h = self.w * factor, self.h * factor
        x = min(max(cx - w / 2, 0.0), max(limit[0] - w, 0.0))
        y = min(max(cy - h / 2, 0.0), max(limit[1] - h, 0.0))
        return Box(x=x, y=y, w=w, h=h, angle=self.angle)

    def clamped(self) -> Box:
        x = min(max(self.x, 0.0), 1.0)
        y = min(max(self.y, 0.0), 1.0)
        w = min(max(self.w, 0.0), 1.0 - x)
        h = min(max(self.h, 0.0), 1.0 - y)
        return Box(x=x, y=y, w=w, h=h, angle=self.angle)

    def as_dict(self) -> dict[str, float]:
        return {"x": self.x, "y": self.y, "w": self.w, "h": self.h, "angle": self.angle}

    @classmethod
    def from_dict(cls, data: dict[str, float]) -> Box:
        return cls(
            x=float(data.get("x", 0.0)),
            y=float(data.get("y", 0.0)),
            w=float(data.get("w", 0.0)),
            h=float(data.get("h", 0.0)),
            angle=float(data.get("angle", 0.0)),
        )


@dataclass(frozen=True)
class EngineRegion:
    """One text block as the OCR engine saw it: source text, translation, geometry."""

    source: str
    translation: str
    box: Box
    writing_direction: str = HORIZONTAL
    alignment: str = "left"
    text_color: str | None = None
    background_color: str | None = None
    # The engine's per-line boxes inside the block, when it reports them:
    # the hull of their corners is exactly what the original text covered.
    line_boxes: tuple[Box, ...] = ()


@dataclass(frozen=True)
class EngineOutput:
    regions: tuple[EngineRegion, ...] = ()
    image_size: tuple[int, int] = (0, 0)

    @property
    def source_text(self) -> str:
        return "\n".join(region.source for region in self.regions if region.source.strip())

    @property
    def translation_text(self) -> str:
        return "\n".join(
            region.translation for region in self.regions if region.translation.strip()
        )


@dataclass(frozen=True)
class TextRegion:
    """A region after cache/glossary/post-edit, carrying its identity in the DB."""

    id: int | None
    source: str
    translation: str
    box: Box
    writing_direction: str = HORIZONTAL
    alignment: str = "left"
    text_color: str | None = None
    background_color: str | None = None
    status: str = "draft"
    version: int = 1
    cached: bool = False
    refined: bool = False


@dataclass(frozen=True)
class TranslationResult:
    source: str
    translation: str
    regions: tuple[TextRegion, ...] = ()
    image_size: tuple[int, int] = (0, 0)
    engine: str = ""
    cached: bool = False
    detected_language: str = ""
    timings_ms: dict[str, float] = field(default_factory=dict)
    # The composited overlay picture (base64 PNG), when it could be rendered:
    # hull-erase of every block's line boxes with the refined text fitted in.
    overlay_image: str | None = None
