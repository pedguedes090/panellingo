from __future__ import annotations

import json
import sqlite3
import threading
from pathlib import Path
from typing import Any

from panellingo.core.exceptions import ConflictError, NotFoundError

SCHEMA_VERSION = 3

_SCHEMA = """
CREATE TABLE IF NOT EXISTS meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS series (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL DEFAULT '',
    site TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS images (
    hash TEXT PRIMARY KEY,
    series_id TEXT NOT NULL DEFAULT 'default',
    chapter INTEGER,
    page INTEGER,
    width INTEGER NOT NULL DEFAULT 0,
    height INTEGER NOT NULL DEFAULT 0,
    engine TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS segments (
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
CREATE INDEX IF NOT EXISTS idx_segments_norm ON segments(source_norm);
CREATE UNIQUE INDEX IF NOT EXISTS idx_segments_hash ON segments(image_hash, ord);
CREATE INDEX IF NOT EXISTS idx_segments_series ON segments(series_id, chapter, page);

CREATE TABLE IF NOT EXISTS segment_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    segment_id INTEGER NOT NULL,
    version INTEGER NOT NULL,
    translation TEXT NOT NULL,
    status TEXT NOT NULL,
    edited_by TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_history_segment ON segment_history(segment_id, version);

CREATE TABLE IF NOT EXISTS terms (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    series_id TEXT NOT NULL DEFAULT '',
    source_term TEXT NOT NULL,
    target_term TEXT NOT NULL,
    pos TEXT NOT NULL DEFAULT '',
    notes TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE(series_id, source_term)
);

CREATE TABLE IF NOT EXISTS term_aliases (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    term_id INTEGER NOT NULL REFERENCES terms(id) ON DELETE CASCADE,
    alias TEXT NOT NULL,
    lang TEXT NOT NULL DEFAULT '',
    UNIQUE(term_id, alias)
);

CREATE TABLE IF NOT EXISTS settings (
    user_id TEXT NOT NULL DEFAULT '',
    series_id TEXT NOT NULL DEFAULT '',
    key TEXT NOT NULL,
    value TEXT NOT NULL,
    PRIMARY KEY (user_id, series_id, key)
);

CREATE TABLE IF NOT EXISTS metrics (
    key TEXT PRIMARY KEY,
    value INTEGER NOT NULL DEFAULT 0
);
"""

_SEGMENT_FIELDS = (
    "id, image_hash, series_id, chapter, page, ord, box_json, source_raw, translation, engine, "
    "writing_direction, alignment, text_color, background_color, status, version, "
    "created_at, updated_at"
)


class TranslationStore:
    """SQLite translation memory: series, images, segments, glossary, settings, metrics."""

    def __init__(self, db_path: str) -> None:
        self._path = Path(db_path)
        if self._path.parent and str(self._path.parent):
            self._path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(str(self._path), check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._conn.execute("PRAGMA journal_mode=WAL")
        self._conn.execute("PRAGMA synchronous=NORMAL")
        self._conn.execute("PRAGMA busy_timeout=5000")
        self._conn.execute("PRAGMA foreign_keys=ON")
        self._migrate()
        self._conn.executescript(_SCHEMA)
        self._set_meta("schema_version", str(SCHEMA_VERSION))
        self._conn.commit()

    # -- schema ---------------------------------------------------------
    def _tables(self) -> set[str]:
        rows = self._conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
        return {row["name"] for row in rows}

    def _migrate(self) -> None:
        tables = self._tables()
        if "segments" not in tables:
            return
        columns = {row["name"] for row in self._conn.execute("PRAGMA table_info(segments)")}
        if "box_json" in columns:
            self._dedupe_segments()
            return
        # v1 kept one row per screenshot; v2 keeps one row per text region.
        self._conn.executescript(
            """
            ALTER TABLE segments RENAME TO segments_legacy;
            DROP INDEX IF EXISTS idx_segments_norm;
            DROP INDEX IF EXISTS idx_segments_hash;
            DROP INDEX IF EXISTS idx_segments_series;
            CREATE INDEX IF NOT EXISTS idx_segments_legacy_norm ON segments_legacy(source_norm);
            """
        )
        self._conn.commit()

    def _dedupe_segments(self) -> None:
        # two concurrent translates of one image could both miss the cache and store the
        # same (image_hash, ord) twice; keep the oldest row, then let the UNIQUE index
        # from _SCHEMA take over.
        row = self._conn.execute(
            "SELECT sql FROM sqlite_master WHERE type='index' AND name='idx_segments_hash'"
        ).fetchone()
        if row and "UNIQUE" in (row["sql"] or "").upper():
            return
        self._conn.execute(
            "DELETE FROM segments WHERE id NOT IN "
            "(SELECT MIN(id) FROM segments GROUP BY image_hash, ord)"
        )
        self._conn.execute("DROP INDEX IF EXISTS idx_segments_hash")
        self._conn.commit()

    def _set_meta(self, key: str, value: str) -> None:
        self._conn.execute(
            "INSERT INTO meta (key, value) VALUES (?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (key, value),
        )

    def schema_version(self) -> int:
        row = self._conn.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone()
        return int(row["value"]) if row else 0

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    # -- series ---------------------------------------------------------
    def upsert_series(self, series_id: str, title: str = "", site: str = "") -> dict[str, Any]:
        with self._lock:
            self._conn.execute(
                "INSERT INTO series (id, title, site) VALUES (?, ?, ?) "
                "ON CONFLICT(id) DO UPDATE SET title=excluded.title, site=excluded.site",
                (series_id, title or series_id, site),
            )
            self._conn.commit()
        return self.get_series(series_id) or {"id": series_id, "title": title or series_id}

    def get_series(self, series_id: str) -> dict[str, Any] | None:
        row = self._conn.execute("SELECT * FROM series WHERE id=?", (series_id,)).fetchone()
        return dict(row) if row else None

    def list_series(self) -> list[dict[str, Any]]:
        rows = self._conn.execute(
            "SELECT s.*, (SELECT COUNT(*) FROM segments g WHERE g.series_id=s.id) AS segments "
            "FROM series s ORDER BY s.created_at DESC"
        ).fetchall()
        return [dict(row) for row in rows]

    # -- images ---------------------------------------------------------
    def get_image(self, image_hash: str) -> dict[str, Any] | None:
        row = self._conn.execute("SELECT * FROM images WHERE hash=?", (image_hash,)).fetchone()
        return dict(row) if row else None

    def image_segments(self, image_hash: str) -> list[dict[str, Any]]:
        rows = self._conn.execute(
            f"SELECT {_SEGMENT_FIELDS} FROM segments WHERE image_hash=? ORDER BY ord", (image_hash,)
        ).fetchall()
        return [self._segment_row(row) for row in rows]

    # -- segments -------------------------------------------------------
    @staticmethod
    def _segment_row(row: sqlite3.Row) -> dict[str, Any]:
        data = dict(row)
        try:
            data["box"] = json.loads(data.pop("box_json") or "{}")
        except json.JSONDecodeError:
            data["box"] = {}
            data.pop("box_json", None)
        return data

    def save_translation(
        self,
        image_hash: str,
        series_id: str,
        engine: str,
        regions: list[dict[str, Any]],
        chapter: int | None = None,
        page: int | None = None,
        width: int = 0,
        height: int = 0,
        refresh: bool = False,
    ) -> list[dict[str, Any]]:
        with self._lock:
            self.upsert_series(series_id)
            self._conn.execute(
                "INSERT INTO images (hash, series_id, chapter, page, width, height, engine) "
                "VALUES (?, ?, ?, ?, ?, ?, ?) "
                "ON CONFLICT(hash) DO UPDATE SET series_id=excluded.series_id, "
                "chapter=excluded.chapter, page=excluded.page, width=excluded.width, "
                "height=excluded.height, engine=excluded.engine",
                (image_hash, series_id, chapter, page, width, height, engine),
            )
            if refresh:
                # A refresh whose region list shrank (a filter, a different
                # OCR pass) leaves the tail rows pointing at content the new
                # scan no longer has: they would be overwritten with shifted
                # text or resurface as ghosts. Machine-owned rows go; a
                # hand-confirmed row stays, whatever its slot.
                self._conn.execute(
                    "DELETE FROM segments WHERE image_hash = ? AND ord >= ? "
                    "AND status IN ('draft', 'refined')",
                    (image_hash, len(regions)),
                )
            for ordinal, region in enumerate(regions):
                self._insert_segment(
                    image_hash, series_id, chapter, page, ordinal, region, engine, refresh
                )
            self._conn.commit()
        return self.image_segments(image_hash)

    def _insert_segment(
        self,
        image_hash: str,
        series_id: str,
        chapter: int | None,
        page: int | None,
        ordinal: int,
        region: dict[str, Any],
        engine: str,
        refresh: bool = False,
    ) -> int:
        source = str(region.get("source", ""))
        columns = (
            "image_hash series_id chapter page ord box_json source_norm source_raw translation "
            "engine writing_direction alignment text_color background_color status"
        ).replace(" ", ", ")
        placeholders = ", ".join("?" * 15)
        # Plain save: a row that already exists for this image slot wins (the
        # concurrent-translate guard). Refresh: machine-owned rows move to the new
        # output and bump their version, a hand-confirmed row never does.
        if refresh:
            conflict = (
                "ON CONFLICT(image_hash, ord) DO UPDATE SET "
                "translation=excluded.translation, box_json=excluded.box_json, "
                "source_raw=excluded.source_raw, engine=excluded.engine, "
                "writing_direction=excluded.writing_direction, alignment=excluded.alignment, "
                "text_color=excluded.text_color, background_color=excluded.background_color, "
                "status=excluded.status, version=segments.version + 1, "
                "updated_at=datetime('now') WHERE segments.status != 'confirmed'"
            )
        else:
            conflict = "ON CONFLICT(image_hash, ord) DO NOTHING"
        cursor = self._conn.execute(
            f"INSERT INTO segments ({columns}) VALUES ({placeholders}) {conflict}",
            (
                image_hash,
                series_id,
                chapter,
                page,
                ordinal,
                json.dumps(region.get("box") or {}),
                region.get("source_norm") or normalize_source(source),
                source,
                str(region.get("translation", "")),
                region.get("engine") or engine,
                str(region.get("writing_direction", "horizontal")),
                str(region.get("alignment", "left")),
                region.get("text_color"),
                region.get("background_color"),
                str(region.get("status", "draft")),
            ),
        )
        return int(cursor.lastrowid or 0)

    def find_cached_translation(self, source_norm: str, series_id: str) -> dict[str, Any] | None:
        """Best cached translation for a line: same series first, then any other."""
        row = self._conn.execute(
            f"SELECT {_SEGMENT_FIELDS} FROM segments WHERE source_norm=? "
            "ORDER BY (series_id=?) DESC, (status='confirmed') DESC, updated_at DESC LIMIT 1",
            (source_norm, series_id),
        ).fetchone()
        return self._segment_row(row) if row else None

    def get_segment(self, segment_id: int) -> dict[str, Any] | None:
        row = self._conn.execute(
            f"SELECT {_SEGMENT_FIELDS} FROM segments WHERE id=?", (segment_id,)
        ).fetchone()
        return self._segment_row(row) if row else None

    def list_segments(
        self,
        series_id: str | None = None,
        chapter: int | None = None,
        since: str | None = None,
        limit: int = 1000,
    ) -> list[dict[str, Any]]:
        query = f"SELECT {_SEGMENT_FIELDS} FROM segments WHERE 1=1"
        params: list[Any] = []
        if series_id:
            query += " AND series_id=?"
            params.append(series_id)
        if chapter is not None:
            query += " AND chapter=?"
            params.append(chapter)
        if since:
            query += " AND updated_at > ?"
            params.append(since)
        query += " ORDER BY updated_at, id LIMIT ?"
        params.append(limit)
        rows = self._conn.execute(query, params).fetchall()
        return [self._segment_row(row) for row in rows]

    def update_translation(
        self, segment_id: int, translation: str, version: int, edited_by: str = ""
    ) -> dict[str, Any]:
        with self._lock:
            current = self.get_segment(segment_id)
            if current is None:
                raise NotFoundError(f"segment {segment_id} not found")
            if current["version"] != version:
                raise ConflictError(
                    f"segment {segment_id} is at version {current['version']}, not {version}"
                )
            self._conn.execute(
                "INSERT INTO segment_history (segment_id, version, translation, status, edited_by) "
                "VALUES (?, ?, ?, ?, ?)",
                (
                    segment_id,
                    current["version"],
                    current["translation"],
                    current["status"],
                    edited_by,
                ),
            )
            self._conn.execute(
                "UPDATE segments SET translation=?, version=version+1, status='confirmed', "
                "updated_at=datetime('now') WHERE id=? AND version=?",
                (translation, segment_id, version),
            )
            self._conn.commit()
        return self.get_segment(segment_id) or {}

    def mark_refined(self, segment_id: int, translation: str) -> None:
        with self._lock:
            self._conn.execute(
                "UPDATE segments SET translation=?, status='refined', updated_at=datetime('now') "
                "WHERE id=? AND status IN ('draft', 'refined')",
                (translation, segment_id),
            )
            self._conn.commit()

    def segment_history(self, segment_id: int) -> list[dict[str, Any]]:
        rows = self._conn.execute(
            "SELECT version, translation, status, edited_by, created_at FROM segment_history "
            "WHERE segment_id=? ORDER BY version DESC",
            (segment_id,),
        ).fetchall()
        return [dict(row) for row in rows]

    # -- glossary -------------------------------------------------------
    def save_term(
        self,
        series_id: str,
        source_term: str,
        target_term: str,
        pos: str = "",
        notes: str = "",
        aliases: list[str] | None = None,
    ) -> int:
        with self._lock:
            self._conn.execute(
                "INSERT INTO terms (series_id, source_term, target_term, pos, notes) "
                "VALUES (?, ?, ?, ?, ?) ON CONFLICT(series_id, source_term) DO UPDATE SET "
                "target_term=excluded.target_term, pos=excluded.pos, notes=excluded.notes",
                (series_id, source_term, target_term, pos, notes),
            )
            row = self._conn.execute(
                "SELECT id FROM terms WHERE series_id=? AND source_term=?", (series_id, source_term)
            ).fetchone()
            term_id = int(row["id"])
            for alias in aliases or []:
                self._conn.execute(
                    "INSERT OR IGNORE INTO term_aliases (term_id, alias) VALUES (?, ?)",
                    (term_id, alias),
                )
            self._conn.commit()
        return term_id

    def list_terms(self, series_id: str | None = None) -> list[dict[str, Any]]:
        if series_id:
            rows = self._conn.execute(
                "SELECT * FROM terms WHERE series_id=? OR series_id='' ORDER BY id", (series_id,)
            ).fetchall()
        else:
            rows = self._conn.execute("SELECT * FROM terms ORDER BY id").fetchall()
        terms = []
        for row in rows:
            data = dict(row)
            aliases = self._conn.execute(
                "SELECT alias FROM term_aliases WHERE term_id=?", (data["id"],)
            ).fetchall()
            data["aliases"] = [alias["alias"] for alias in aliases]
            terms.append(data)
        return terms

    def delete_term(self, term_id: int) -> bool:
        with self._lock:
            cursor = self._conn.execute("DELETE FROM terms WHERE id=?", (term_id,))
            self._conn.commit()
        return cursor.rowcount > 0

    def alias_index(self, series_id: str) -> dict[str, str]:
        """alias/source term -> canonical target term, for glossary matching."""
        index: dict[str, str] = {}
        for term in self.list_terms(series_id):
            index[term["source_term"].lower()] = term["target_term"]
            for alias in term.get("aliases", []):
                index[alias.lower()] = term["target_term"]
        return index

    # -- settings -------------------------------------------------------
    def set_settings(self, values: dict[str, str], user_id: str = "", series_id: str = "") -> None:
        with self._lock:
            for key, value in values.items():
                self._conn.execute(
                    "INSERT INTO settings (user_id, series_id, key, value) VALUES (?, ?, ?, ?) "
                    "ON CONFLICT(user_id, series_id, key) DO UPDATE SET value=excluded.value",
                    (user_id, series_id, key, str(value)),
                )
            self._conn.commit()

    def effective_settings(self, user_id: str = "", series_id: str = "") -> dict[str, str]:
        """System default < global < series < user+series, most specific last."""
        rows = self._conn.execute(
            "SELECT user_id, series_id, key, value FROM settings WHERE "
            "(user_id='' AND series_id='') OR (user_id='' AND series_id=?) OR "
            "(user_id=? AND series_id='') OR (user_id=? AND series_id=?) "
            "ORDER BY CASE WHEN user_id!='' AND series_id!='' THEN 3 "
            "WHEN user_id!='' THEN 2 WHEN series_id!='' THEN 1 ELSE 0 END",
            (series_id, user_id, user_id, series_id),
        ).fetchall()
        return {row["key"]: row["value"] for row in rows}

    def list_settings(self, user_id: str = "", series_id: str = "") -> list[dict[str, Any]]:
        rows = self._conn.execute(
            "SELECT * FROM settings WHERE user_id=? AND series_id=? ORDER BY key",
            (user_id, series_id),
        ).fetchall()
        return [dict(row) for row in rows]

    # -- metrics --------------------------------------------------------
    def bump(self, key: str, amount: int = 1) -> None:
        with self._lock:
            self._conn.execute(
                "INSERT INTO metrics (key, value) VALUES (?, ?) "
                "ON CONFLICT(key) DO UPDATE SET value=value+excluded.value",
                (key, amount),
            )
            self._conn.commit()

    def bump_many(self, counts: dict[str, int]) -> None:
        """Batched bump(): every counter of one request in a single transaction."""
        with self._lock:
            for key, amount in counts.items():
                if amount:
                    self._conn.execute(
                        "INSERT INTO metrics (key, value) VALUES (?, ?) "
                        "ON CONFLICT(key) DO UPDATE SET value=value+excluded.value",
                        (key, amount),
                    )
            self._conn.commit()

    def metrics(self) -> dict[str, int]:
        rows = self._conn.execute("SELECT key, value FROM metrics").fetchall()
        return {row["key"]: row["value"] for row in rows}

    def stats(self) -> dict[str, Any]:
        counts = {
            "segments": self._conn.execute("SELECT COUNT(*) FROM segments").fetchone()[0],
            "images": self._conn.execute("SELECT COUNT(*) FROM images").fetchone()[0],
            "series": self._conn.execute("SELECT COUNT(*) FROM series").fetchone()[0],
            "terms": self._conn.execute("SELECT COUNT(*) FROM terms").fetchone()[0],
            "confirmed": self._conn.execute(
                "SELECT COUNT(*) FROM segments WHERE status='confirmed'"
            ).fetchone()[0],
            "refined": self._conn.execute(
                "SELECT COUNT(*) FROM segments WHERE status='refined'"
            ).fetchone()[0],
            "draft": self._conn.execute(
                "SELECT COUNT(*) FROM segments WHERE status='draft'"
            ).fetchone()[0],
        }
        metrics = self.metrics()
        lookups = metrics.get("region_hit", 0) + metrics.get("region_miss", 0)
        counts["cache_hit_rate"] = (
            round(metrics.get("region_hit", 0) / lookups, 4) if lookups else 0.0
        )
        total = metrics.get("translate_total", 0)
        counts["image_cache_hit_rate"] = (
            round(metrics.get("image_hit", 0) / total, 4) if total else 0.0
        )
        counts["glossary_hits"] = metrics.get("glossary_hit", 0)
        counts["glossary_hit_rate"] = (
            round(metrics.get("glossary_hit", 0) / counts["segments"], 4)
            if counts["segments"]
            else 0.0
        )
        return counts

    # -- export ---------------------------------------------------------
    def _export_rows(self, series_id: str | None) -> list[dict[str, Any]]:
        return self.list_segments(series_id=series_id, limit=100_000)

    def export_jsonl(self, series_id: str | None = None, status: str | None = None) -> str:
        rows = self._export_rows(series_id)
        if status:
            rows = [row for row in rows if row["status"] == status]
        return "\n".join(json.dumps(row, ensure_ascii=False) for row in rows)

    def export_coco(self, series_id: str | None = None, status: str | None = None) -> str:
        rows = self._export_rows(series_id)
        if status:
            rows = [row for row in rows if row["status"] == status]
        images: dict[str, dict[str, Any]] = {}
        annotations: list[dict[str, Any]] = []
        for row in rows:
            image_hash = row["image_hash"] or f"segment-{row['id']}"
            image = images.get(image_hash) or self.get_image(image_hash) or {}
            width = image.get("width") or 0
            height = image.get("height") or 0
            images.setdefault(
                image_hash,
                {
                    "id": len(images) + 1,
                    "file_name": f"{image_hash}.png",
                    "width": width,
                    "height": height,
                    "series_id": row["series_id"],
                },
            )
            image_id = images[image_hash]["id"]
            box = row["box"]
            annotations.append(
                {
                    "id": len(annotations) + 1,
                    "image_id": image_id,
                    "category_id": 1,
                    "bbox": [
                        round(box.get("x", 0.0) * width, 2),
                        round(box.get("y", 0.0) * height, 2),
                        round(box.get("w", 0.0) * width, 2),
                        round(box.get("h", 0.0) * height, 2),
                    ],
                    "area": round(box.get("w", 0.0) * box.get("h", 0.0) * width * height, 2),
                    "iscrowd": 0,
                    "attributes": {
                        "source": row["source_raw"],
                        "translation": row["translation"],
                        "status": row["status"],
                        "writing_direction": row["writing_direction"],
                    },
                }
            )
        coco = {
            "info": {"description": "Panellingo translation memory", "version": "1.0"},
            "licenses": [],
            "images": list(images.values()),
            "annotations": annotations,
            "categories": [{"id": 1, "name": "text", "supercategory": "translation"}],
        }
        return json.dumps(coco, ensure_ascii=False, indent=2)


def normalize_source(text: str) -> str:
    import unicodedata

    return unicodedata.normalize("NFKC", text).strip().lower()
