import json
import sqlite3
from pathlib import Path

_SCHEMA = """
CREATE TABLE IF NOT EXISTS segments (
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
CREATE INDEX IF NOT EXISTS idx_segments_norm ON segments(source_norm);
CREATE INDEX IF NOT EXISTS idx_segments_hash ON segments(image_hash);
CREATE INDEX IF NOT EXISTS idx_segments_series ON segments(series_id, chapter);

CREATE TABLE IF NOT EXISTS terms (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    series_id TEXT NOT NULL DEFAULT '',
    source_term TEXT NOT NULL,
    target_term TEXT NOT NULL,
    pos TEXT NOT NULL DEFAULT '',
    notes TEXT NOT NULL DEFAULT '',
    UNIQUE(series_id, source_term)
);

CREATE TABLE IF NOT EXISTS settings (
    user_id TEXT NOT NULL DEFAULT '',
    series_id TEXT NOT NULL DEFAULT '',
    key TEXT NOT NULL,
    value TEXT NOT NULL,
    PRIMARY KEY (user_id, series_id, key)
);
"""


class TranslationStore:
    def __init__(self, db_path: str) -> None:
        self._path = Path(db_path)
        self._path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(self._path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._conn.executescript(_SCHEMA)
        self._conn.commit()

    def find_segment_by_hash(self, image_hash: str) -> dict | None:
        row = self._conn.execute(
            "SELECT source_raw, translation FROM segments WHERE image_hash = ? ORDER BY updated_at DESC LIMIT 1",
            (image_hash,),
        ).fetchone()
        return dict(row) if row else None

    def find_translation(self, source_norm: str) -> str | None:
        row = self._conn.execute(
            "SELECT translation FROM segments WHERE source_norm = ? ORDER BY updated_at DESC LIMIT 1",
            (source_norm,),
        ).fetchone()
        return row["translation"] if row else None

    def save_segment(
        self,
        series_id: str,
        source_norm: str,
        source_raw: str,
        translation: str,
        engine: str,
        image_hash: str = "",
    ) -> int:
        cursor = self._conn.execute(
            "INSERT INTO segments (series_id, image_hash, source_norm, source_raw, translation, engine) VALUES (?, ?, ?, ?, ?, ?)",
            (series_id, image_hash, source_norm, source_raw, translation, engine),
        )
        self._conn.commit()
        return cursor.lastrowid

    def list_segments(self, series_id: str | None = None, since: str | None = None) -> list[dict]:
        query = "SELECT id, series_id, chapter, page, source_raw, translation, engine, status, version, created_at, updated_at FROM segments WHERE 1=1"
        params: list[str] = []
        if series_id:
            query += " AND series_id = ?"
            params.append(series_id)
        if since:
            query += " AND updated_at > ?"
            params.append(since)
        query += " ORDER BY updated_at"
        rows = self._conn.execute(query, params).fetchall()
        return [dict(row) for row in rows]

    def update_translation(self, segment_id: int, translation: str, version: int) -> bool:
        cursor = self._conn.execute(
            "UPDATE segments SET translation = ?, version = version + 1, status = 'confirmed', updated_at = datetime('now') WHERE id = ? AND version = ?",
            (translation, segment_id, version),
        )
        self._conn.commit()
        return cursor.rowcount > 0

    def save_term(self, series_id: str, source_term: str, target_term: str, pos: str, notes: str) -> None:
        self._conn.execute(
            "INSERT INTO terms (series_id, source_term, target_term, pos, notes) VALUES (?, ?, ?, ?, ?) "
            "ON CONFLICT(series_id, source_term) DO UPDATE SET target_term=excluded.target_term, pos=excluded.pos, notes=excluded.notes",
            (series_id, source_term, target_term, pos, notes),
        )
        self._conn.commit()

    def list_terms(self, series_id: str | None = None) -> list[dict]:
        if series_id:
            rows = self._conn.execute(
                "SELECT id, series_id, source_term, target_term, pos, notes FROM terms WHERE series_id = ? OR series_id = ''",
                (series_id,),
            ).fetchall()
        else:
            rows = self._conn.execute("SELECT id, series_id, source_term, target_term, pos, notes FROM terms").fetchall()
        return [dict(row) for row in rows]

    def stats(self) -> dict[str, int]:
        segments = self._conn.execute("SELECT COUNT(*) FROM segments").fetchone()[0]
        terms = self._conn.execute("SELECT COUNT(*) FROM terms").fetchone()[0]
        return {"segments": segments, "terms": terms}

    def export_jsonl(self) -> str:
        rows = self._conn.execute(
            "SELECT id, series_id, chapter, page, source_raw, translation, engine, status, created_at FROM segments"
        ).fetchall()
        return "\n".join(json.dumps(dict(row), ensure_ascii=False) for row in rows)
