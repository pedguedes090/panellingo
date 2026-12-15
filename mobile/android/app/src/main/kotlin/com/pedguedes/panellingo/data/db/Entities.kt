package com.pedguedes.panellingo.data.db

import androidx.room.Dao
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Update
import androidx.room.Upsert
import com.pedguedes.panellingo.core.model.Alignment
import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.DEFAULT_SERIES
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.WritingDirection

/**
 * Room mirror of the server schema (`series` → `images` → `segments`, plus `terms` with aliases and
 * `segment_history`). Version 1 only: the database is created fresh on a device, no migrations.
 */
@Entity(tableName = "series")
data class SeriesEntity(
    @PrimaryKey val id: String,
    val title: String = "",
    val site: String = "",
    val createdAt: String = "",
)

@Entity(
    tableName = "images",
    indices = [Index("seriesId", "chapter", "page")],
)
data class ImageEntity(
    @PrimaryKey val hash: String,
    val seriesId: String = DEFAULT_SERIES,
    val chapter: Int? = null,
    val page: Int? = null,
    val width: Int = 0,
    val height: Int = 0,
    val engine: String = "",
    val createdAt: String = "",
)

@Entity(
    tableName = "segments",
    indices = [
        Index("imageHash", "ord"),
        Index("sourceNorm"),
        Index("seriesId", "chapter", "page"),
        Index(value = ["remoteId"], unique = true),
    ],
)
data class SegmentEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val remoteId: Long? = null,
    val imageHash: String = "",
    val seriesId: String = DEFAULT_SERIES,
    val chapter: Int? = null,
    val page: Int? = null,
    val ord: Int = 0,
    val box: Box,
    val sourceNorm: String,
    val sourceRaw: String,
    val translation: String = "",
    val engine: String = "",
    val writingDirection: WritingDirection = WritingDirection.HORIZONTAL,
    val alignment: Alignment = Alignment.LEFT,
    val textColor: String? = null,
    val backgroundColor: String? = null,
    val status: SegmentStatus = SegmentStatus.DRAFT,
    val version: Int = 1,
    val createdAt: String = "",
    val updatedAt: String = "",
    /** Edited locally and not pushed yet. */
    val dirty: Boolean = false,
    /** A push was rejected with 409: the local text is kept and flagged for review. */
    val needsReview: Boolean = false,
)

@Entity(
    tableName = "segment_history",
    indices = [Index("segmentId", "version")],
)
data class SegmentHistoryEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val segmentId: Long,
    val version: Int,
    val translation: String,
    val status: SegmentStatus,
    val editedBy: String = "",
    val createdAt: String = "",
)

@Entity(
    tableName = "terms",
    indices = [Index(value = ["seriesId", "sourceTerm"], unique = true)],
)
data class TermEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val remoteId: Long? = null,
    val seriesId: String = "",
    val sourceTerm: String,
    val targetTerm: String,
    val pos: String = "",
    val notes: String = "",
    val createdAt: String = "",
)

@Entity(
    tableName = "term_aliases",
    indices = [Index(value = ["termId", "alias"], unique = true)],
)
data class TermAliasEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val termId: Long,
    val alias: String,
    val lang: String = "",
)

@Dao
interface SeriesDao {
    @Upsert
    suspend fun upsert(series: SeriesEntity)

    @Query("SELECT * FROM series ORDER BY id")
    suspend fun all(): List<SeriesEntity>

    @Query("SELECT * FROM series WHERE id = :id")
    suspend fun find(id: String): SeriesEntity?
}

@Dao
interface ImageDao {
    @Upsert
    suspend fun upsert(image: ImageEntity)

    @Query("SELECT * FROM images WHERE hash = :hash")
    suspend fun find(hash: String): ImageEntity?

    @Query("SELECT * FROM images WHERE (:seriesId IS NULL OR seriesId = :seriesId)")
    suspend fun list(seriesId: String?): List<ImageEntity>
}

@Dao
interface SegmentDao {
    @Insert
    suspend fun insert(segment: SegmentEntity): Long

    @Update
    suspend fun update(segment: SegmentEntity)

    @Upsert
    suspend fun upsertAll(segments: List<SegmentEntity>)

    @Query("SELECT * FROM segments WHERE id = :id")
    suspend fun byId(id: Long): SegmentEntity?

    @Query("SELECT * FROM segments WHERE remoteId = :remoteId LIMIT 1")
    suspend fun byRemoteId(remoteId: Long): SegmentEntity?

    @Query(
        "SELECT * FROM segments WHERE sourceNorm = :sourceNorm AND translation != '' " +
            "ORDER BY (seriesId = :seriesId) DESC, (status = 'confirmed') DESC, updatedAt DESC LIMIT 1",
    )
    suspend fun cached(seriesId: String, sourceNorm: String): SegmentEntity?

    @Query(
        "SELECT * FROM segments WHERE (:seriesId IS NULL OR seriesId = :seriesId) " +
            "AND (:status IS NULL OR status = :status) ORDER BY updatedAt, id LIMIT :limit",
    )
    suspend fun list(seriesId: String?, status: String?, limit: Int): List<SegmentEntity>

    @Query("SELECT * FROM segments WHERE imageHash = :imageHash ORDER BY ord")
    suspend fun byImage(imageHash: String): List<SegmentEntity>

    @Query("SELECT * FROM segments WHERE dirty = 1 ORDER BY updatedAt LIMIT :limit")
    suspend fun dirty(limit: Int): List<SegmentEntity>

    @Query(
        "UPDATE segments SET remoteId = :remoteId, version = :version, status = :status, " +
            "dirty = 0, needsReview = 0 WHERE id = :id",
    )
    suspend fun markPushed(id: Long, remoteId: Long, version: Int, status: String)

    @Query("UPDATE segments SET needsReview = 1, dirty = 0 WHERE id = :id")
    suspend fun markConflict(id: Long)

    @Query(
        "UPDATE segments SET remoteId = :remoteId, translation = :translation, version = :version, " +
            "status = :status, dirty = 0, needsReview = 0, updatedAt = :updatedAt WHERE id = :id",
    )
    suspend fun applyRemote(
        id: Long,
        remoteId: Long,
        translation: String,
        version: Int,
        status: String,
        updatedAt: String,
    )

    @Query("SELECT COUNT(*) FROM segments")
    suspend fun count(): Int
}

@Dao
interface SegmentHistoryDao {
    @Insert
    suspend fun insert(history: SegmentHistoryEntity)

    @Query("SELECT * FROM segment_history WHERE segmentId = :segmentId ORDER BY version")
    suspend fun forSegment(segmentId: Long): List<SegmentHistoryEntity>
}

@Dao
interface TermDao {
    @Upsert
    suspend fun upsertAll(terms: List<TermEntity>)

    @Query("SELECT * FROM terms WHERE (:seriesId IS NULL OR seriesId = :seriesId) ORDER BY id")
    suspend fun list(seriesId: String?): List<TermEntity>

    @Query("SELECT * FROM terms WHERE remoteId = :remoteId LIMIT 1")
    suspend fun byRemoteId(remoteId: Long): TermEntity?

    @Query("SELECT * FROM terms WHERE seriesId = :seriesId AND sourceTerm = :sourceTerm LIMIT 1")
    suspend fun findBySource(seriesId: String, sourceTerm: String): TermEntity?

    /** `IGNORE`: the (termId, alias) unique index makes a repeated alias a no-op, not an error. */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertAliases(aliases: List<TermAliasEntity>)

    @Query("SELECT * FROM term_aliases WHERE termId = :termId ORDER BY id")
    suspend fun aliases(termId: Long): List<TermAliasEntity>

    @Query("SELECT * FROM term_aliases WHERE termId IN (:termIds) ORDER BY id")
    suspend fun aliasesFor(termIds: List<Long>): List<TermAliasEntity>
}
