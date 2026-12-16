import pytest

from panellingo.modules.translation.domain.glossary import relevant_terms, term_matches


def test_latin_terms_need_word_boundaries() -> None:
    assert term_matches("AI", "an AI appears") is True
    assert term_matches("AI", "said") is False
    assert term_matches("art", "apart from that") is False
    assert term_matches("art", "an art piece") is True


def test_cjk_terms_stay_substring() -> None:
    assert term_matches("海賊王", "俺は海賊王になる") is True
    assert term_matches("ルフィ", "ルフィ見た") is True
    assert term_matches("ゾロ", "ルフィ見た") is False


def test_relevant_terms_matches_aliases_and_skips_blanks() -> None:
    glossary = [
        {"source_term": "ルフィ", "target_term": "Luffy", "aliases": ["Luffy", "Monkey D. Luffy"]},
        {"source_term": "ゾロ", "target_term": "Zoro"},
        {"source_term": "", "target_term": "blank"},
    ]
    assert relevant_terms(["luffy đi tìm"], glossary) == [glossary[0]]  # via the Latin alias
    assert relevant_terms(["ルフィとゾロ"], glossary) == [glossary[0], glossary[1]]
    assert relevant_terms(["không gì cả"], glossary) == []


@pytest.mark.parametrize(
    "text",
    ["", "   ", "。。。"],
)
def test_no_match_without_text(text: str) -> None:
    assert term_matches("AI", text) is False
