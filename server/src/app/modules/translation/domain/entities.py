from dataclasses import dataclass


@dataclass(frozen=True)
class TranslationResult:
    source: str
    translation: str
    cached: bool = False
