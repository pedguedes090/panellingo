package com.pedguedes.panellingo.data.db

import androidx.room.TypeConverter
import com.pedguedes.panellingo.core.model.Alignment
import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.WritingDirection
import com.pedguedes.panellingo.core.sync.WireJson

/**
 * Stores boxes as the server's `box_json` string and enums as their wire values, so a database dump
 * of the phone and of the server read the same way.
 */
class Converters {
    @TypeConverter
    fun boxToString(box: Box): String = WireJson.boxToJson(box).toString()

    @TypeConverter
    fun stringToBox(value: String): Box = WireJson.boxFromJsonString(value)

    @TypeConverter
    fun writingDirectionToString(value: WritingDirection): String = value.wire

    @TypeConverter
    fun stringToWritingDirection(value: String): WritingDirection = WritingDirection.fromWire(value)

    @TypeConverter
    fun alignmentToString(value: Alignment): String = value.wire

    @TypeConverter
    fun stringToAlignment(value: String): Alignment = Alignment.fromWire(value)

    @TypeConverter
    fun statusToString(value: SegmentStatus): String = value.wire

    @TypeConverter
    fun stringToStatus(value: String): SegmentStatus = SegmentStatus.fromWire(value)
}
