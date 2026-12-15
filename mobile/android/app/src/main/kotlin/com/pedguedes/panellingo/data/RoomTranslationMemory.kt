package com.pedguedes.panellingo.data

import com.pedguedes.panellingo.core.export.CocoImage
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.tm.TmKey
import com.pedguedes.panellingo.data.db.ImageEntity
import com.pedguedes.panellingo.data.db.PanellingoDatabase
import com.pedguedes.panellingo.data.db.SegmentEntity
import com.pedguedes.panellingo.data.db.SegmentHistoryEntity
import com.pedguedes.panellingo.data.db.SeriesEntity
import com.pedguedes.panellingo.data.db.TermAliasEntity
import com.pedguedes.panellingo.data.db.toDomain
import com.pedguedes.panellingo.data.db.toEntity
import com.pedguedes.panellingo.data.db.toImageEntity
import com.pedguedes.panellingo.data.db.withTranslation
import com.pedguedes.panellingo.domain.StoredPage
import com.pedguedes.panellingo.domain.TranslationMemoryRepository
import com.pedguedes.panellingo.domain.UpdateOutcome
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/**
 * Room-backed translation memory. Conflict handling follows the server: a manual edit bumps
 * `version` and moves the row to `confirmed`; a push rejected with 409 keeps the local text and
 * flags it with `needsReview` instead of overwriting anything.
 */
class RoomTranslationMemory(
    private val database: PanellingoDatabase,
    private val clock: () -> String = { sqliteTimestamp() },
) : TranslationMemoryRepository {

    override suspend fun cached(seriesId: String, sourceNorm: String): Segment? =
        database.segments().cached(seriesId, sourceNorm)?.toDomain()

    override suspend fun savePage(page: StoredPage): List<Segment> {
        val now = clock()
        database.series().upsert(SeriesEntity(id = page.seriesId, createdAt = now))
        val image: ImageEntity = page.toImageEntity(now)
        database.images().upsert(image)

        val existing = database.segments().byImage(page.imageHash).associateBy { it.ord }
        val stored = ArrayList<Segment>(page.regions.size)
        page.regions.forEachIndexed { ord, region ->
            val current = existing[ord]
            val row = when {
                current == null -> SegmentEntity(
                    imageHash = page.imageHash,
                    seriesId = page.seriesId,
                    chapter = page.chapter,
                    page = page.page,
                    ord = ord,
                    box = region.box,
                    sourceNorm = TmKey.normalize(region.source),
                    sourceRaw = region.source,
                    translation = region.translation,
                    engine = page.engine,
                    writingDirection = region.writingDirection,
                    alignment = region.alignment,
                    textColor = region.textColor,
                    backgroundColor = region.backgroundColor,
                    status = region.status,
                    version = region.version,
                    createdAt = now,
                    updatedAt = now,
                )

                // A human already corrected this line: re-running OCR must not overwrite it.
                current.status == SegmentStatus.CONFIRMED -> current

                else -> current.copy(
                    box = region.box,
                    sourceNorm = TmKey.normalize(region.source),
                    sourceRaw = region.source,
                    translation = region.translation.ifBlank { current.translation },
                    engine = page.engine,
                    writingDirection = region.writingDirection,
                    alignment = region.alignment,
                    textColor = region.textColor,
                    backgroundColor = region.backgroundColor,
                    status = region.status,
                    updatedAt = now,
                )
            }
            if (current == null) {
                val newId = database.segments().insert(row)
                stored.add(row.copy(id = newId).toDomain())
            } else {
                database.segments().update(row)
                stored.add(row.toDomain())
            }
        }
        return stored
    }

    override suspend fun segment(id: Long): Segment? = database.segments().byId(id)?.toDomain()

    override suspend fun updateTranslation(
        id: Long,
        translation: String,
        version: Int,
        editedBy: String,
    ): UpdateOutcome {
        val current = database.segments().byId(id) ?: return UpdateOutcome.Missing
        if (current.version != version) return UpdateOutcome.Conflict(current.toDomain())

        database.history().insert(
            SegmentHistoryEntity(
                segmentId = current.id,
                version = current.version,
                translation = current.translation,
                status = current.status,
                editedBy = editedBy,
                createdAt = clock(),
            ),
        )
        val updated = current.withTranslation(translation, clock())
        database.segments().update(updated)
        return UpdateOutcome.Updated(updated.toDomain())
    }

    override suspend fun listSegments(seriesId: String?, status: SegmentStatus?, limit: Int): List<Segment> =
        database.segments().list(seriesId, status?.wire, limit).map { it.toDomain() }

    override suspend fun imageSizes(seriesId: String?): Map<String, CocoImage> =
        database.images().list(seriesId).associate { image ->
            image.hash to CocoImage(image.hash, image.width, image.height)
        }

    override suspend fun terms(seriesId: String?): List<Term> {
        val entities = database.terms().list(seriesId)
        if (entities.isEmpty()) return emptyList()
        val aliases = database.terms().aliasesFor(entities.map { it.id }).groupBy { it.termId }
        return entities.map { term -> term.toDomain(aliases[term.id]?.map { it.alias } ?: emptyList()) }
    }

    override suspend fun pendingPush(limit: Int): List<Segment> =
        database.segments().dirty(limit).map { it.toDomain() }

    override suspend fun markPushed(id: Long, remoteId: Long, version: Int, status: SegmentStatus) {
        database.segments().markPushed(id, remoteId, version, status.wire)
    }

    override suspend fun markConflict(id: Long) {
        database.segments().markConflict(id)
    }

    override suspend fun mergeRemote(segments: List<Segment>) {
        val now = clock()
        segments.forEach { remote ->
            val remoteId = remote.remoteId ?: remote.id
            val existing = database.segments().byRemoteId(remoteId)
            val row = if (existing == null) {
                remote.toEntity(dirty = false)
            } else {
                // Local edits and local-only rows win until they are pushed.
                if (existing.dirty) return@forEach
                remote.toEntity(id = existing.id, dirty = false, needsReview = existing.needsReview)
            }
            if (existing == null) database.segments().insert(row) else database.segments().update(row)
        }
        for (seriesId in segments.map { it.seriesId }.distinct()) {
            database.series().upsert(SeriesEntity(id = seriesId, createdAt = now))
        }
    }

    override suspend fun mergeTerms(terms: List<Term>) {
        val now = clock()
        terms.forEach { term ->
            // A term is identified by (series_id, source_term) on the server, so match that unique
            // key first and fall back to the server id: inserting a duplicate would fail the index.
            val existing = database.terms().byRemoteId(term.id ?: -1)
                ?: database.terms().findBySource(term.seriesId, term.sourceTerm)
            database.terms().upsertAll(
                listOf(term.toEntity(localId = existing?.id ?: 0, createdAt = existing?.createdAt ?: now)),
            )
            val rowId = database.terms().findBySource(term.seriesId, term.sourceTerm)?.id ?: return@forEach
            if (term.aliases.isNotEmpty()) {
                database.terms().insertAliases(
                    term.aliases.map { alias -> TermAliasEntity(termId = rowId, alias = alias) },
                )
            }
        }
    }

    override suspend fun applyRemoteTranslation(remoteId: Long, translation: String, version: Int): Boolean {
        val existing = database.segments().byRemoteId(remoteId) ?: return false
        if (existing.dirty) return false
        database.segments().applyRemote(
            id = existing.id,
            remoteId = remoteId,
            translation = translation,
            version = version,
            status = SegmentStatus.CONFIRMED.wire,
            updatedAt = clock(),
        )
        return true
    }

    companion object {
        private val TIMESTAMP = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")

        /** Same shape as SQLite's `datetime('now')` on the server, in UTC. */
        fun sqliteTimestamp(instant: Instant = Instant.now()): String =
            TIMESTAMP.format(instant.atZone(ZoneOffset.UTC))
    }
}
