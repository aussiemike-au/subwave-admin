package app.equinoxradio.admin.data

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import java.time.Instant
import java.time.OffsetDateTime

/** Sub Wave adds fields often and omits absent ones: never fail on either. */
val SubWaveJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    coerceInputValues = true
    isLenient = true
}

/**
 * A point in time that Sub Wave sends either as an ISO-8601 string
 * (`"2026-10-03T12:28:35.481Z"`) or as epoch milliseconds (`1791030515481`).
 */
@Serializable(with = TimestampSerializer::class)
data class Timestamp(val epochMs: Long) : Comparable<Timestamp> {
    val instant: Instant get() = Instant.ofEpochMilli(epochMs)
    override fun compareTo(other: Timestamp) = epochMs.compareTo(other.epochMs)

    companion object {
        fun parse(s: String): Timestamp? =
            runCatching { Timestamp(Instant.parse(s).toEpochMilli()) }.getOrNull()
                ?: runCatching { Timestamp(OffsetDateTime.parse(s).toInstant().toEpochMilli()) }.getOrNull()
                ?: s.toDoubleOrNull()?.let { Timestamp(it.toLong()) }
    }
}

object TimestampSerializer : KSerializer<Timestamp> {
    override val descriptor = PrimitiveSerialDescriptor("Timestamp", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): Timestamp {
        val el = (decoder as? JsonDecoder)?.decodeJsonElement()
            ?: return Timestamp.parse(decoder.decodeString()) ?: Timestamp(0)
        val p = el as? JsonPrimitive ?: return Timestamp(0)
        if (!p.isString) p.doubleOrNull?.let { return Timestamp(it.toLong()) }
        return Timestamp.parse(p.content) ?: Timestamp(0)
    }

    override fun serialize(encoder: Encoder, value: Timestamp) = encoder.encodeLong(value.epochMs)
}

// Peeking into free-form JSON (`meta` blobs and library rows).
operator fun JsonElement?.get(key: String): JsonElement? = (this as? JsonObject)?.get(key)
val JsonElement?.str: String? get() = (this as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
val JsonElement?.num: Double? get() = (this as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
val JsonElement?.isNullish: Boolean get() = this == null || this is JsonNull
