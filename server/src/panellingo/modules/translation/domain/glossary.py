"""Glossary matching: word boundaries for Latin terms, substring for script without spaces.

The service used plain containment (``term in text``), so "AI" matched "said"
and "art" matched "apart" - glossary hit counts included lines that were never
about the term. Terms made of Latin letters and digits are matched with a
boundary check; Japanese/Chinese/Korean has no word separators, so those stay
substring matches.
"""

from __future__ import annotations

import re
from typing import Any

# A term that behaves like a Western word: Latin letters/digits, with spaces
# and light punctuation allowed inside ("Monkey D. Luffy"). Everything else
# (kana, kanji, hangul, mixed script) falls back to containment.
_WORD_LIKE = re.compile(r"^[a-z0-9][a-z0-9 '\-,.!?]*$", re.IGNORECASE)


def term_matches(term: str, text: str) -> bool:
    """True when ``term`` occurs in ``text``: bounded for Latin words, contained otherwise."""
    needle = term.strip().lower()
    if not needle:
        return False
    if not _WORD_LIKE.match(needle):
        return needle in text
    pattern = rf"(?<!\w){re.escape(needle)}(?!\w)"
    return re.search(pattern, text, re.IGNORECASE) is not None


def relevant_terms(texts: list[str], glossary: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The glossary entries whose term - or an alias - occurs in at least one text."""
    matched: list[dict[str, Any]] = []
    for entry in glossary:
        needles = [str(entry.get("source_term") or "")]
        needles.extend(str(alias) for alias in entry.get("aliases", []))
        if any(term_matches(needle, text) for text in texts for needle in needles if needle):
            matched.append(entry)
    return matched
