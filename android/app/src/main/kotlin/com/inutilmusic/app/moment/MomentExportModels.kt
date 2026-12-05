package com.inutilmusic.app.moment

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import kotlin.math.roundToInt

enum class MomentMode {
    LYRICS,
    PLAYER;

    companion object {
        fun parse(raw: String?): MomentMode = when (raw?.trim()?.lowercase()) {
            "player" -> PLAYER
            else -> LYRICS
        }
    }
}

enum class MomentVisualStyle {
    CANVAS,
    ANIMATED_COVER,
    HD_COVER,
    CUSTOM_PHOTO;

    companion object {
        fun parse(raw: String?): MomentVisualStyle = when (raw?.trim()?.lowercase()) {
            "animatedcover", "animated_cover" -> ANIMATED_COVER
            "hdcover", "hd_cover" -> HD_COVER
            "customphoto", "custom_photo" -> CUSTOM_PHOTO
            else -> CANVAS
        }
    }
}

enum class MomentPhotoPreset {
    GYM_MOODY,
    NOIR_GYM,
    CINE_WARM,
    NIGHT_PULSE,
    NATURAL_PLUS;

    val vignetteStrength: Float
        get() = when (this) {
            GYM_MOODY -> 0.56f
            NOIR_GYM -> 0.62f
            CINE_WARM -> 0.48f
            NIGHT_PULSE -> 0.58f
            NATURAL_PLUS -> 0.34f
        }

    val accentAuraStrength: Float
        get() = when (this) {
            NIGHT_PULSE -> 0.22f
            else -> 0f
        }

    /**
     * Exact 1:1 mirror of `MomentPhotoPreset.colorMatrix` in Dart (`moment_clip_models.dart`).
     */
    fun colorMatrix(intensity: Float, accentColorArgb: Int): FloatArray {
        val t = intensity.coerceIn(0f, 1f)
        val accentR = ((accentColorArgb ushr 16) and 0xFF) / 255f
        val accentG = ((accentColorArgb ushr 8) and 0xFF) / 255f
        val accentB = (accentColorArgb and 0xFF) / 255f

        val target = when (this) {
            GYM_MOODY -> composeMatrix(
                contrast = 1.24f,
                saturation = 0.78f,
                rGain = 0.99f,
                gGain = 1.00f,
                bGain = 1.04f,
                rOffset = -10f,
                gOffset = -8f,
                bOffset = -3f,
            )
            NOIR_GYM -> composeMatrix(
                contrast = 1.36f,
                saturation = 0f,
                rGain = 1.02f,
                gGain = 1.00f,
                bGain = 0.98f,
                rOffset = -12f,
                gOffset = -12f,
                bOffset = -10f,
            )
            CINE_WARM -> composeMatrix(
                contrast = 1.18f,
                saturation = 0.92f,
                rGain = 1.06f,
                gGain = 1.01f,
                bGain = 0.91f,
                rOffset = -4f,
                gOffset = -6f,
                bOffset = -10f,
            )
            NIGHT_PULSE -> composeMatrix(
                contrast = 1.26f,
                saturation = 0.80f,
                rGain = 0.96f + 0.10f * accentR,
                gGain = 0.96f + 0.10f * accentG,
                bGain = 0.96f + 0.10f * accentB,
                rOffset = -14f + 10f * accentR,
                gOffset = -14f + 10f * accentG,
                bOffset = -12f + 10f * accentB,
            )
            NATURAL_PLUS -> composeMatrix(
                contrast = 1.11f,
                saturation = 1.06f,
                rGain = 1.01f,
                gGain = 1.00f,
                bGain = 0.99f,
                rOffset = -3f,
                gOffset = -3f,
                bOffset = -2f,
            )
        }

        val identity = floatArrayOf(
            1f, 0f, 0f, 0f, 0f,
            0f, 1f, 0f, 0f, 0f,
            0f, 0f, 1f, 0f, 0f,
            0f, 0f, 0f, 1f, 0f,
        )
        return FloatArray(20) { i ->
            identity[i] + (target[i] - identity[i]) * t
        }
    }

    companion object {
        fun parse(raw: String?): MomentPhotoPreset = when (raw?.trim()?.lowercase()) {
            "noirgym", "noir_gym" -> NOIR_GYM
            "cinewarm", "cine_warm" -> CINE_WARM
            "nightpulse", "night_pulse" -> NIGHT_PULSE
            "naturalplus", "natural_plus" -> NATURAL_PLUS
            else -> GYM_MOODY
        }

        private fun composeMatrix(
            contrast: Float,
            saturation: Float,
            rGain: Float,
            gGain: Float,
            bGain: Float,
            rOffset: Float,
            gOffset: Float,
            bOffset: Float,
        ): FloatArray {
            val lr = 0.2126f
            val lg = 0.7152f
            val lb = 0.0722f
            val invSat = 1f - saturation
            val sr = invSat * lr
            val sg = invSat * lg
            val sb = invSat * lb
            val cOff = 128f * (1f - contrast)

            return floatArrayOf(
                (sr + saturation) * contrast * rGain,
                sg * contrast * rGain,
                sb * contrast * rGain,
                0f,
                cOff * rGain + rOffset,
                sr * contrast * gGain,
                (sg + saturation) * contrast * gGain,
                sb * contrast * gGain,
                0f,
                cOff * gGain + gOffset,
                sr * contrast * bGain,
                sg * contrast * bGain,
                (sb + saturation) * contrast * bGain,
                0f,
                cOff * bGain + bOffset,
                0f,
                0f,
                0f,
                1f,
                0f,
            )
        }
    }
}

data class MomentLyricWord(
    val text: String,
    val startMs: Long,
    val endMs: Long,
    val startOffset: Int,
    val endOffset: Int,
)

data class MomentLyricLine(
    val timestampMs: Long,
    val text: String,
    val words: List<MomentLyricWord> = emptyList(),
)

data class MomentExportRequest(
    val jobId: String,
    val mode: MomentMode,
    val visualStyle: MomentVisualStyle = MomentVisualStyle.CANVAS,
    val customPhotoPath: String? = null,
    val photoPreset: MomentPhotoPreset = MomentPhotoPreset.GYM_MOODY,
    val photoFilterIntensity: Float = 0.85f,
    val photoDimAmount: Float = 0.36f,
    val photoScale: Float = 1.0f,
    val photoOffsetX: Float = 0f,
    val photoOffsetY: Float = 0f,
    val title: String,
    val artist: String,
    val album: String?,
    val audioUri: String,
    val audioHeaders: Map<String, String>,
    val videoUri: String?,
    val videoStartOffsetMs: Long,
    val artworkSource: String?,
    val accentColorArgb: Int,
    val startMs: Long,
    val endMs: Long,
    val trackDurationMs: Long,
    val lyricsOffsetMs: Long,
    val lyricsCentered: Boolean,
    val lyricsProviderLabel: String?,
    val lyrics: List<MomentLyricLine>,
    val outputPath: String,
) {
    val clipDurationMs: Long
        get() = (endMs - startMs).coerceIn(MIN_DURATION_MS, MAX_DURATION_MS)

    companion object {
        const val MIN_DURATION_MS = 5_000L
        const val MAX_DURATION_MS = 30_000L

        @Suppress("UNCHECKED_CAST")
        fun fromMap(map: Map<*, *>): MomentExportRequest {
            val jobId = (map["jobId"] as? String)?.trim().orEmpty().ifEmpty {
                "moment-${System.currentTimeMillis()}"
            }
            val mode = MomentMode.parse(map["mode"] as? String)
            val visualStyle = MomentVisualStyle.parse(map["visualStyle"] as? String)
            val customPhotoPath = (map["customPhotoPath"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
            val photoPreset = MomentPhotoPreset.parse(map["photoPreset"] as? String)
            val photoFilterIntensity = ((map["photoFilterIntensity"] as? Number)?.toFloat() ?: 0.85f)
                .coerceIn(0f, 1f)
            val photoDimAmount = ((map["photoDimAmount"] as? Number)?.toFloat() ?: 0.36f)
                .coerceIn(0f, 1f)
            val photoScale = ((map["photoScale"] as? Number)?.toFloat() ?: 1.0f)
                .coerceIn(1.0f, 2.8f)
            val photoOffsetX = ((map["photoOffsetX"] as? Number)?.toFloat() ?: 0f)
                .coerceIn(-1.5f, 1.5f)
            val photoOffsetY = ((map["photoOffsetY"] as? Number)?.toFloat() ?: 0f)
                .coerceIn(-1.5f, 1.5f)
            val title = (map["title"] as? String)?.trim().orEmpty().ifEmpty { "Inutix Music" }
            val artist = (map["artist"] as? String)?.trim().orEmpty().ifEmpty { "Inutix Music" }
            val album = (map["album"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
            val audioUri = (map["audioUri"] as? String)?.trim().orEmpty()
            require(audioUri.isNotEmpty()) { "audioUri is required" }

            val rawHeaders = map["audioHeaders"] as? Map<*, *>
            val audioHeaders = buildMap<String, String> {
                rawHeaders?.forEach { (k, v) ->
                    val key = k?.toString()?.trim().orEmpty()
                    val value = v?.toString()?.trim().orEmpty()
                    if (key.isNotEmpty() && value.isNotEmpty()) {
                        put(key, value)
                    }
                }
            }

            val videoUri = (map["videoUri"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
            val videoStartOffsetMs = ((map["videoStartOffsetMs"] as? Number)?.toLong() ?: 0L)
                .coerceAtLeast(0L)
            val artworkSource = (map["artworkSource"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
            val accentColorArgb = (map["accentColorArgb"] as? Number)?.toInt()
                ?: 0xFF6C8CFF.toInt()
            val startMs = ((map["startMs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
            val rawEndMs = (map["endMs"] as? Number)?.toLong() ?: (startMs + 15_000L)
            val endMs = rawEndMs.coerceIn(startMs + MIN_DURATION_MS, startMs + MAX_DURATION_MS)
            val trackDurationMs = ((map["trackDurationMs"] as? Number)?.toLong() ?: endMs)
                .coerceAtLeast(endMs)
            val lyricsOffsetMs = (map["lyricsOffsetMs"] as? Number)?.toLong() ?: 0L
            val lyricsCentered = map["lyricsCentered"] as? Boolean ?: false
            val lyricsProviderLabel = (map["lyricsProviderLabel"] as? String)
                ?.trim()
                ?.takeIf { it.isNotEmpty() }

            val rawLyrics = map["lyrics"] as? List<*> ?: emptyList<Any>()
            val lyrics = rawLyrics.mapNotNull { item ->
                val lineMap = item as? Map<*, *> ?: return@mapNotNull null
                val text = (lineMap["text"] as? String)?.trim().orEmpty()
                if (text.isEmpty()) return@mapNotNull null
                val timestampMs = (lineMap["timestampMs"] as? Number)?.toLong() ?: 0L
                val rawWords = lineMap["words"] as? List<*> ?: emptyList<Any>()
                val words = rawWords.mapNotNull { wItem ->
                    val wMap = wItem as? Map<*, *> ?: return@mapNotNull null
                    val wText = (wMap["text"] as? String).orEmpty()
                    val wStart = (wMap["startMs"] as? Number)?.toLong() ?: return@mapNotNull null
                    val wEnd = (wMap["endMs"] as? Number)?.toLong() ?: return@mapNotNull null
                    val startOffset = (wMap["startOffset"] as? Number)?.toInt() ?: return@mapNotNull null
                    val endOffset = (wMap["endOffset"] as? Number)?.toInt() ?: return@mapNotNull null
                    if (wEnd <= wStart || endOffset <= startOffset || endOffset > text.length) {
                        return@mapNotNull null
                    }
                    MomentLyricWord(
                        text = wText,
                        startMs = wStart,
                        endMs = wEnd,
                        startOffset = startOffset,
                        endOffset = endOffset,
                    )
                }
                MomentLyricLine(
                    timestampMs = timestampMs,
                    text = text,
                    words = words,
                )
            }.sortedBy { it.timestampMs }

            val outputPath = (map["outputPath"] as? String)?.trim().orEmpty()
            require(outputPath.isNotEmpty()) { "outputPath is required" }

            return MomentExportRequest(
                jobId = jobId,
                mode = mode,
                visualStyle = visualStyle,
                customPhotoPath = customPhotoPath,
                photoPreset = photoPreset,
                photoFilterIntensity = photoFilterIntensity,
                photoDimAmount = photoDimAmount,
                photoScale = photoScale,
                photoOffsetX = photoOffsetX,
                photoOffsetY = photoOffsetY,
                title = title,
                artist = artist,
                album = album,
                audioUri = audioUri,
                audioHeaders = audioHeaders,
                videoUri = videoUri,
                videoStartOffsetMs = videoStartOffsetMs,
                artworkSource = artworkSource,
                accentColorArgb = accentColorArgb,
                startMs = startMs,
                endMs = endMs,
                trackDurationMs = trackDurationMs,
                lyricsOffsetMs = lyricsOffsetMs,
                lyricsCentered = lyricsCentered,
                lyricsProviderLabel = lyricsProviderLabel,
                lyrics = lyrics,
                outputPath = outputPath,
            )
        }
    }
}

data class MomentEncodingProfile(
    val width: Int,
    val height: Int,
    val fps: Int,
    val videoBitrateBps: Int,
    val iFrameIntervalSeconds: Int = 1,
    val preferHighProfile: Boolean = true,
) {
    companion object {
        /**
         * Selects the sharpest social-media-safe profile supported by this device's
         * hardware H.264 encoder:
         *  - 1080x1920 @ 60fps High Profile when supported (flagship iPhone parity)
         *  - 1080x1920 @ 30fps otherwise
         *  - 720x1280 @ 30fps fallback for legacy devices
         */
        fun selectForDevice(durationMs: Long): MomentEncodingProfile {
            val durationSec = (durationMs / 1000.0).coerceIn(5.0, 30.0)
            val fullHdBitrate = when {
                durationSec <= 15.5 -> 9_500_000
                durationSec <= 22.5 -> 8_000_000
                else -> 6_800_000
            }
            val hdBitrate = when {
                durationSec <= 15.5 -> 5_500_000
                else -> 4_600_000
            }

            if (supportsAvcEncoder(1080, 1920, 60.0)) {
                return MomentEncodingProfile(
                    width = 1080,
                    height = 1920,
                    fps = 60,
                    videoBitrateBps = fullHdBitrate,
                )
            }
            if (supportsAvcEncoder(1080, 1920, 30.0)) {
                return MomentEncodingProfile(
                    width = 1080,
                    height = 1920,
                    fps = 30,
                    videoBitrateBps = (fullHdBitrate * 0.85).roundToInt(),
                )
            }
            return MomentEncodingProfile(
                width = 720,
                height = 1280,
                fps = 30,
                videoBitrateBps = hdBitrate,
                preferHighProfile = false,
            )
        }

        private fun supportsAvcEncoder(width: Int, height: Int, fps: Double): Boolean {
            return try {
                val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                codecs.any { info ->
                    if (!info.isEncoder) return@any false
                    if (!info.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, true) }) {
                        return@any false
                    }
                    // Skip software encoders when probing for 60fps flagship capability.
                    val nameLower = info.name.lowercase()
                    if (fps >= 59.0 && (nameLower.startsWith("omx.google.") || nameLower.startsWith("c2.android."))) {
                        return@any false
                    }
                    val caps = info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    val videoCaps = caps.videoCapabilities ?: return@any false
                    videoCaps.areSizeAndRateSupported(width, height, fps)
                }
            } catch (_: Throwable) {
                false
            }
        }
    }
}
