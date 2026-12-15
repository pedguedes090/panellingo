package com.pedguedes.panellingo.data.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.TypeConverters

/**
 * Local translation memory. `version = 1` is the whole history: the database is created on first
 * launch and never migrated, which is why `exportSchema` stays off.
 */
@Database(
    entities = [
        SeriesEntity::class,
        ImageEntity::class,
        SegmentEntity::class,
        SegmentHistoryEntity::class,
        TermEntity::class,
        TermAliasEntity::class,
    ],
    version = 1,
    exportSchema = false,
)
@TypeConverters(Converters::class)
abstract class PanellingoDatabase : RoomDatabase() {
    abstract fun series(): SeriesDao

    abstract fun images(): ImageDao

    abstract fun segments(): SegmentDao

    abstract fun history(): SegmentHistoryDao

    abstract fun terms(): TermDao

    companion object {
        const val NAME = "panellingo.db"

        fun create(context: Context): PanellingoDatabase =
            Room.databaseBuilder(context.applicationContext, PanellingoDatabase::class.java, NAME)
                .fallbackToDestructiveMigration()
                .build()
    }
}
