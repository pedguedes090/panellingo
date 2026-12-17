import pytest

from panellingo.modules.translation.repository.store import TranslationStore


@pytest.fixture
def store(tmp_path) -> TranslationStore:
    return TranslationStore(str(tmp_path / "test.db"))


def test_schema_version(store: TranslationStore) -> None:
    assert store.schema_version() == 3


def test_wal_enabled(store: TranslationStore) -> None:
    mode = store._conn.execute("PRAGMA journal_mode").fetchone()[0]
    assert mode.lower() == "wal"


def test_save_and_read_regions(store: TranslationStore) -> None:
    store.save_translation(
        image_hash="abc",
        series_id="onepiece",
        engine="stub",
        regions=[
            {
                "source": "おはよう",
                "translation": "Chào buổi sáng",
                "box": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.1},
            },
            {
                "source": "海賊",
                "translation": "Hải tặc",
                "box": {"x": 0.5, "y": 0.6, "w": 0.2, "h": 0.1},
            },
        ],
        chapter=3,
        page=7,
        width=800,
        height=1200,
    )
    image = store.get_image("abc")
    assert image is not None and image["width"] == 800 and image["chapter"] == 3
    segments = store.image_segments("abc")
    assert [segment["ord"] for segment in segments] == [0, 1]
    assert segments[0]["box"]["w"] == 0.3
    assert store.list_segments(series_id="onepiece", chapter=3)[1]["translation"] == "Hải tặc"


def test_save_translation_twice_keeps_one_row_per_region(store: TranslationStore) -> None:
    regions = [
        {"source": "おはよう", "translation": "Chào buổi sáng", "box": {"x": 0.1, "y": 0.2}},
        {"source": "海賊", "translation": "Hải tặc", "box": {"x": 0.5, "y": 0.6}},
    ]
    first = store.save_translation("img", "op", "stub", [dict(region) for region in regions])
    second = store.save_translation("img", "op", "stub", [dict(region) for region in regions])
    assert len(first) == 2 and len(second) == 2
    assert [segment["ord"] for segment in second] == [0, 1]
    assert store.stats()["segments"] == 2


def test_save_translation_keeps_edited_segments(store: TranslationStore) -> None:
    store.save_translation("img", "s", "stub", [{"source": "a", "translation": "A", "box": {}}])
    segment = store.image_segments("img")[0]
    store.update_translation(segment["id"], "sửa tay", segment["version"])
    store.save_translation("img", "s", "stub", [{"source": "a", "translation": "A2", "box": {}}])
    kept = store.get_segment(segment["id"])
    assert kept["translation"] == "sửa tay" and kept["status"] == "confirmed"
    assert store.stats()["segments"] == 1


def test_cache_lookup_prefers_same_series(store: TranslationStore) -> None:
    store.save_translation(
        "img1", "alpha", "stub", [{"source": "Line", "translation": "A", "box": {}}]
    )
    store.save_translation(
        "img2", "beta", "stub", [{"source": "line ", "translation": "B", "box": {}}]
    )
    hit = store.find_cached_translation("line", "alpha")
    assert hit is not None and hit["translation"] == "A"
    hit_beta = store.find_cached_translation("line", "beta")
    assert hit_beta is not None and hit_beta["translation"] == "B"


def test_update_translation_writes_history_and_bumps_version(store: TranslationStore) -> None:
    store.save_translation("img", "s", "stub", [{"source": "a", "translation": "A", "box": {}}])
    segment = store.image_segments("img")[0]
    updated = store.update_translation(segment["id"], "A2", segment["version"], edited_by="yg")
    assert updated["version"] == 2
    assert updated["status"] == "confirmed"
    history = store.segment_history(segment["id"])
    assert history[0]["translation"] == "A" and history[0]["edited_by"] == "yg"


def test_update_translation_rejects_stale_version(store: TranslationStore) -> None:
    from panellingo.core.exceptions import ConflictError

    store.save_translation("img", "s", "stub", [{"source": "a", "translation": "A", "box": {}}])
    segment = store.image_segments("img")[0]
    with pytest.raises(ConflictError):
        store.update_translation(segment["id"], "A2", 99)


def test_mark_refined_does_not_touch_confirmed(store: TranslationStore) -> None:
    store.save_translation("img", "s", "stub", [{"source": "a", "translation": "A", "box": {}}])
    segment = store.image_segments("img")[0]
    store.update_translation(segment["id"], "hand", 1)
    store.mark_refined(segment["id"], "model")
    assert store.get_segment(segment["id"])["translation"] == "hand"
    other = store.save_translation(
        "img2", "s", "stub", [{"source": "b", "translation": "B", "box": {}}]
    )[0]
    store.mark_refined(other["id"], "model")
    assert store.get_segment(other["id"])["status"] == "refined"


def test_terms_with_aliases_and_index(store: TranslationStore) -> None:
    store.save_term("op", "Luffy", "Luffy", "character", "", aliases=["Monkey D. Luffy", "ルフィ"])
    terms = store.list_terms("op")
    assert terms[0]["aliases"] == ["Monkey D. Luffy", "ルフィ"]
    index = store.alias_index("op")
    assert index["monkey d. luffy"] == "Luffy"
    assert store.delete_term(terms[0]["id"]) is True
    assert store.list_terms("op") == []


def test_settings_precedence(store: TranslationStore) -> None:
    store.set_settings({"tone": "neutral"})
    store.set_settings({"tone": "casual"}, series_id="op")
    store.set_settings({"tone": "formal"}, user_id="u1")
    assert store.effective_settings()["tone"] == "neutral"
    assert store.effective_settings(series_id="op")["tone"] == "casual"
    assert store.effective_settings(user_id="u1")["tone"] == "formal"
    # the reader's own preference outranks a series default
    assert store.effective_settings(user_id="u1", series_id="op")["tone"] == "formal"


def test_bump_many_writes_all_counters_in_one_transaction(store: TranslationStore) -> None:
    store.bump_many({"region_hit": 3, "region_miss": 1, "empty": 0})
    assert store.metrics() == {"region_hit": 3, "region_miss": 1}
    store.bump_many({"region_hit": 2})
    assert store.metrics()["region_hit"] == 5


def test_stats_and_metrics(store: TranslationStore) -> None:
    store.bump("region_hit", 3)
    store.bump("region_miss", 1)
    store.bump("translate_total", 2)
    store.bump("image_hit", 1)
    store.save_translation("img", "s", "stub", [{"source": "a", "translation": "A", "box": {}}])
    stats = store.stats()
    assert stats["segments"] == 1
    assert stats["cache_hit_rate"] == 0.75
    assert stats["image_cache_hit_rate"] == 0.5


def test_export_jsonl_and_coco(store: TranslationStore) -> None:
    import json

    store.save_translation(
        "img",
        "op",
        "stub",
        [{"source": "a", "translation": "A", "box": {"x": 0.5, "y": 0.25, "w": 0.1, "h": 0.1}}],
        width=1000,
        height=2000,
    )
    jsonl = store.export_jsonl()
    assert json.loads(jsonl)["translation"] == "A"
    coco = json.loads(store.export_coco())
    assert coco["images"][0]["width"] == 1000
    assert coco["annotations"][0]["bbox"] == [500.0, 500.0, 100.0, 200.0]
    assert coco["categories"][0]["name"] == "text"


def test_migrates_v1_schema(tmp_path) -> None:
    import sqlite3

    path = tmp_path / "old.db"
    conn = sqlite3.connect(path)
    conn.executescript(
        """
        CREATE TABLE segments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            series_id TEXT NOT NULL DEFAULT 'default',
            chapter INTEGER NOT NULL DEFAULT 0,
            page INTEGER,
            image_hash TEXT NOT NULL DEFAULT '',
            source_norm TEXT NOT NULL,
            source_raw TEXT NOT NULL,
            translation TEXT NOT NULL,
            engine TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'draft',
            version INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL DEFAULT (datetime('now')),
            updated_at TEXT NOT NULL DEFAULT (datetime('now'))
        );
        INSERT INTO segments (source_norm, source_raw, translation, engine) VALUES ('a', 'A', 'AA', 'lens');
        """
    )
    conn.commit()
    conn.close()

    store = TranslationStore(str(path))
    assert store.schema_version() == 3
    legacy = store._conn.execute("SELECT COUNT(*) FROM segments_legacy").fetchone()[0]
    assert legacy == 1
    assert store.image_segments("nope") == []


def test_migrates_duplicate_segment_rows_and_enforces_uniqueness(tmp_path) -> None:
    import sqlite3

    path = tmp_path / "dup.db"
    conn = sqlite3.connect(path)
    conn.executescript(
        """
        CREATE TABLE segments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            image_hash TEXT NOT NULL DEFAULT '',
            series_id TEXT NOT NULL DEFAULT 'default',
            chapter INTEGER,
            page INTEGER,
            ord INTEGER NOT NULL DEFAULT 0,
            box_json TEXT NOT NULL DEFAULT '{}',
            source_norm TEXT NOT NULL,
            source_raw TEXT NOT NULL,
            translation TEXT NOT NULL,
            engine TEXT NOT NULL DEFAULT '',
            writing_direction TEXT NOT NULL DEFAULT 'horizontal',
            alignment TEXT NOT NULL DEFAULT 'left',
            text_color TEXT,
            background_color TEXT,
            status TEXT NOT NULL DEFAULT 'draft',
            version INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL DEFAULT (datetime('now')),
            updated_at TEXT NOT NULL DEFAULT (datetime('now'))
        );
        CREATE INDEX idx_segments_hash ON segments(image_hash, ord);
        INSERT INTO segments (image_hash, series_id, ord, source_norm, source_raw, translation)
            VALUES ('img', 'op', 0, 'a', 'A', 'AA'),
                   ('img', 'op', 0, 'a', 'A', 'AA twin'),
                   ('img', 'op', 1, 'b', 'B', 'BB');
        """
    )
    conn.commit()
    conn.close()

    store = TranslationStore(str(path))
    # the oldest row of each (image_hash, ord) pair survives the dedupe
    assert [segment["translation"] for segment in store.image_segments("img")] == ["AA", "BB"]
    index = store._conn.execute(
        "SELECT sql FROM sqlite_master WHERE name='idx_segments_hash'"
    ).fetchone()[0]
    assert "UNIQUE" in index.upper()
    store.save_translation(
        "img",
        "op",
        "stub",
        [
            {"source": "a", "translation": "AA2", "box": {}},
            {"source": "b", "translation": "BB2", "box": {}},
        ],
    )
    assert [segment["translation"] for segment in store.image_segments("img")] == ["AA", "BB"]


def test_refresh_upsert_replaces_draft_and_refined_never_confirmed(
    store: TranslationStore,
) -> None:
    store.save_translation(
        "img",
        "op",
        "stub",
        [
            {
                "source": "a",
                "translation": "draft A",
                "box": {"x": 0.1, "y": 0.1, "w": 0.2, "h": 0.1},
            },
            {
                "source": "b",
                "translation": "draft B",
                "box": {"x": 0.5, "y": 0.5, "w": 0.2, "h": 0.1},
            },
            {
                "source": "c",
                "translation": "draft C",
                "box": {"x": 0.7, "y": 0.7, "w": 0.2, "h": 0.1},
            },
        ],
    )
    segments = store.image_segments("img")
    store.update_translation(segments[1]["id"], "hand B", segments[1]["version"])
    store.mark_refined(segments[2]["id"], "refined C")

    store.save_translation(
        "img",
        "op",
        "lens",
        [
            {"source": "a", "translation": "new A", "box": {}},
            {"source": "b", "translation": "new B", "box": {}},
            {"source": "c", "translation": "new C", "box": {}},
        ],
        refresh=True,
    )
    rows = {segment["source_raw"]: segment for segment in store.image_segments("img")}
    assert len(rows) == 3  # refreshed in place, no duplicates
    assert rows["a"]["translation"] == "new A"  # draft overwritten
    assert rows["a"]["version"] == segments[0]["version"] + 1
    assert rows["b"]["translation"] == "hand B"  # the hand edit survives a refresh
    assert rows["b"]["status"] == "confirmed"
    assert rows["c"]["translation"] == "new C"  # refined is machine output, refresh may move it


def test_mark_refined_updates_draft_and_refined_but_not_confirmed(
    store: TranslationStore,
) -> None:
    store.save_translation(
        "img",
        "op",
        "stub",
        [
            {"source": "a", "translation": "draft one", "box": {}},
            {"source": "b", "translation": "draft two", "box": {}},
            {"source": "c", "translation": "draft three", "box": {}},
        ],
    )
    segments = store.image_segments("img")
    store.mark_refined(segments[0]["id"], "refined one")
    store.update_translation(segments[1]["id"], "hand two", segments[1]["version"])
    store.mark_refined(segments[2]["id"], "refined three")

    # a refined segment may be re-refined (POST /v1/refine skips confirmed only)
    store.mark_refined(segments[0]["id"], "refined again")
    translations = {
        segment["source_raw"]: segment["translation"] for segment in store.image_segments("img")
    }
    assert translations["a"] == "refined again"
    assert translations["b"] == "hand two"
    assert translations["c"] == "refined three"


def test_refresh_shrinking_the_region_list_drops_the_stale_drafts(tmp_path) -> None:
    store = TranslationStore(tmp_path / "db.sqlite3")

    def region(source: str) -> dict:
        return {
            "source": source,
            "source_norm": source,
            "translation": f"dịch {source}",
            "box": {"x": 0.1, "y": 0.1, "w": 0.2, "h": 0.05},
            "status": "draft",
        }

    store.save_translation(
        image_hash="h1",
        series_id="s",
        engine="lens",
        regions=[region("a"), region("b"), region("c")],
        refresh=True,
    )
    # the next scan sees two fewer regions (a filter dropped the art)
    stored = store.save_translation(
        image_hash="h1",
        series_id="s",
        engine="lens",
        regions=[region("a")],
        refresh=True,
    )
    assert [row["source_raw"] for row in stored] == ["a"]
    assert len(store.image_segments("h1")) == 1

    # and a hand-confirmed row never disappears, whatever its slot
    segments = store.list_segments()
    store.update_translation(segments[0]["id"], "của tôi", segments[0]["version"])
    stored = store.save_translation(
        image_hash="h1",
        series_id="s",
        engine="lens",
        regions=[region("z"), region("y")],
        refresh=True,
    )
    assert any(row["translation"] == "của tôi" for row in stored)
