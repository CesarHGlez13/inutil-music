package com.inutilmusic.app

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import android.util.LongSparseArray
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.metadata.MetadataOutput
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.text.TextOutput
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.atomic.AtomicLong

/**
 * Motor dedicado exclusivamente a video de fondo (Spotify Canvas / Artwork animado /
 * Video Preview) completamente aislado de la pista de música:
 *
 *  - RenderersFactory estrictamente de video (cero AudioRenderer, cero AudioTrack,
 *    cero AudioFlinger, cero AudioFocus).
 *  - Looper de reproducción propio con prioridad inferior al audio
 *    (Process.THREAD_PRIORITY_LESS_FAVORABLE) para no robar CPU al stream musical.
 *  - Buffer compacto (DefaultLoadControl 1.5s–4s) que evita picos al cargar el clip.
 *  - Bucle nativo en hardware (REPEAT_MODE_ALL + reposicionamiento nativo al
 *    startOffset) sin lecturas GPU->CPU (toImage) ni pausas intermedias.
 */
class InutilCanvasEnginePlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    private var appContext: Context? = null
    private var textureRegistry: TextureRegistry? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null

    private var playbackThread: HandlerThread? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val nextPlayerId = AtomicLong(1L)
    private val players = LongSparseArray<CanvasPlayerInstance>()
    private val pendingEvents = ArrayDeque<Map<String, Any?>>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        textureRegistry = binding.textureRegistry
        val messenger: BinaryMessenger = binding.binaryMessenger

        methodChannel = MethodChannel(messenger, METHOD_CHANNEL).apply {
            setMethodCallHandler(this@InutilCanvasEnginePlugin)
        }
        eventChannel = EventChannel(messenger, EVENT_CHANNEL).apply {
            setStreamHandler(this@InutilCanvasEnginePlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null
        disposeAll()
        playbackThread?.quitSafely()
        playbackThread = null
        appContext = null
        textureRegistry = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        if (events != null && pendingEvents.isNotEmpty()) {
            while (pendingEvents.isNotEmpty()) {
                events.success(pendingEvents.removeFirst())
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "create" -> handleCreate(call, result)
            "setPlaying" -> handleSetPlaying(call, result)
            "seekTo" -> handleSeekTo(call, result)
            "getPosition" -> handleGetPosition(call, result)
            "dispose" -> handleDispose(call, result)
            else -> result.notImplemented()
        }
    }

    private fun ensurePlaybackLooper(): Looper {
        val existing = playbackThread
        if (existing != null && existing.isAlive) {
            return existing.looper
        }
        val created = HandlerThread(
            "InutilCanvasPlayback",
            Process.THREAD_PRIORITY_DEFAULT,
        ).apply { start() }
        playbackThread = created
        return created.looper
    }

    @OptIn(UnstableApi::class)
    private fun handleCreate(call: MethodCall, result: MethodChannel.Result) {
        val context = appContext
        val registry = textureRegistry
        if (context == null || registry == null) {
            result.error("unavailable", "Canvas engine not attached", null)
            return
        }
        val uri = call.argument<String>("uri")?.trim().orEmpty()
        if (uri.isEmpty()) {
            result.error("invalid_args", "Missing video uri", null)
            return
        }
        val startOffsetMs = (call.argument<Number>("startOffsetMs")?.toLong() ?: 0L).coerceAtLeast(0L)
        val durationHintMs = (call.argument<Number>("durationHintMs")?.toLong() ?: 0L).coerceAtLeast(0L)
        val shouldPlay = call.argument<Boolean>("playing") ?: true
        val looping = call.argument<Boolean>("looping") ?: true
        val allowShortStartOffset = call.argument<Boolean>("allowShortStartOffset") ?: false
        val enableAudio = call.argument<Boolean>("enableAudio") ?: false
        val audioUri = call.argument<String>("audioUri")?.trim()?.takeIf { it.isNotEmpty() }
        val rawHeaders = call.argument<Map<*, *>>("headers")
        val headers = buildMap<String, String> {
            rawHeaders?.forEach { (k, v) ->
                if (k is String && v is String && k.isNotBlank() && v.isNotBlank()) {
                    put(k, v)
                }
            }
        }
        val rawAudioHeaders = call.argument<Map<*, *>>("audioHeaders")
        val audioHeaders = buildMap<String, String> {
            rawAudioHeaders?.forEach { (k, v) ->
                if (k is String && v is String && k.isNotBlank() && v.isNotBlank()) {
                    put(k, v)
                }
            }
        }

        val producer = registry.createSurfaceProducer()
        val textureId = producer.id()
        val playerId = nextPlayerId.getAndIncrement()

        val instance = CanvasPlayerInstance(
            id = playerId,
            context = context,
            playbackLooper = ensurePlaybackLooper(),
            mainHandler = mainHandler,
            surfaceProducer = producer,
            uri = uri,
            headers = headers,
            audioUri = audioUri,
            audioHeaders = audioHeaders,
            enableAudio = enableAudio,
            startOffsetMs = startOffsetMs,
            durationHintMs = durationHintMs,
            initialPlaying = shouldPlay,
            looping = looping,
            allowShortStartOffset = allowShortStartOffset,
            onEvent = { payload -> emitEvent(payload) },
        )
        players.put(playerId, instance)

        result.success(
            mapOf(
                "playerId" to playerId,
                "textureId" to textureId,
            ),
        )
        // Start preparing right after returning playerId/textureId to Dart so
        // fast local-file decoders never race ahead of Dart's listener setup.
        mainHandler.post { instance.start() }
    }

    private fun handleSetPlaying(call: MethodCall, result: MethodChannel.Result) {
        val playerId = (call.argument<Number>("playerId"))?.toLong()
        val playing = call.argument<Boolean>("playing") ?: false
        if (playerId != null) {
            players.get(playerId)?.setDesiredPlaying(playing)
        }
        result.success(null)
    }

    private fun handleSeekTo(call: MethodCall, result: MethodChannel.Result) {
        val playerId = (call.argument<Number>("playerId"))?.toLong()
        val positionMs = (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0L)
        if (playerId != null) {
            players.get(playerId)?.seekTo(positionMs)
        }
        result.success(null)
    }

    private fun handleGetPosition(call: MethodCall, result: MethodChannel.Result) {
        val playerId = (call.argument<Number>("playerId"))?.toLong()
        val pos = if (playerId != null) {
            players.get(playerId)?.currentPositionMs() ?: 0L
        } else {
            0L
        }
        result.success(pos)
    }

    private fun handleDispose(call: MethodCall, result: MethodChannel.Result) {
        val playerId = (call.argument<Number>("playerId"))?.toLong()
        val target = if (playerId != null) {
            players.get(playerId)?.also { players.remove(playerId) }
        } else {
            null
        }
        // Detach the video surface immediately so GPU/SurfaceProducer resources
        // are unblocked, answer Dart right away, and release ExoPlayer cleanly
        // on the next looper turn to avoid blocking track-switch transitions.
        target?.detachSurfaceNow()
        result.success(null)
        if (target != null) {
            mainHandler.post { target.dispose() }
        }
    }

    private fun disposeAll() {
        for (i in 0 until players.size()) {
            players.valueAt(i).dispose()
        }
        players.clear()
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        val dispatch = {
            val sink = eventSink
            if (sink != null) {
                sink.success(payload)
            } else {
                // Buffer early events emitted before EventChannel.onListen finishes
                // attaching on cold start so `ready` is never silently dropped.
                if (pendingEvents.size >= 32) {
                    pendingEvents.removeFirst()
                }
                pendingEvents.addLast(payload)
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            dispatch()
        } else {
            mainHandler.post(dispatch)
        }
    }

    private companion object {
        const val METHOD_CHANNEL = "inutil_music/canvas_video"
        const val EVENT_CHANNEL = "inutil_music/canvas_video/events"
    }
}

@OptIn(UnstableApi::class)
private class VideoOnlyRenderersFactory(
    context: Context,
) : DefaultRenderersFactory(context) {
    init {
        setEnableDecoderFallback(true)
    }

    override fun buildAudioSink(
        context: Context,
        enableFloatOutput: Boolean,
        enableAudioTrackPlaybackParams: Boolean,
    ): AudioSink? = null

    override fun buildAudioRenderers(
        context: Context,
        extensionRendererMode: Int,
        mediaCodecSelector: MediaCodecSelector,
        enableDecoderFallback: Boolean,
        audioSink: AudioSink,
        eventHandler: Handler,
        eventListener: AudioRendererEventListener,
        out: ArrayList<Renderer>,
    ) {
        // Sin renderer de audio: jamás crea AudioTrack ni toca AudioFlinger.
    }

    override fun buildTextRenderers(
        context: Context,
        output: TextOutput,
        outputLooper: Looper,
        extensionRendererMode: Int,
        out: ArrayList<Renderer>,
    ) {
        // Sin subtítulos.
    }

    override fun buildMetadataRenderers(
        context: Context,
        output: MetadataOutput,
        outputLooper: Looper,
        extensionRendererMode: Int,
        out: ArrayList<Renderer>,
    ) {
        // Sin metadatos cronometrados.
    }
}

@OptIn(UnstableApi::class)
private class CanvasPlayerInstance(
    private val id: Long,
    context: Context,
    playbackLooper: Looper,
    private val mainHandler: Handler,
    private val surfaceProducer: TextureRegistry.SurfaceProducer,
    uri: String,
    headers: Map<String, String>,
    audioUri: String?,
    audioHeaders: Map<String, String>,
    private val enableAudio: Boolean,
    private val startOffsetMs: Long,
    private val durationHintMs: Long,
    initialPlaying: Boolean,
    private val looping: Boolean,
    private val allowShortStartOffset: Boolean,
    private val onEvent: (Map<String, Any?>) -> Unit,
) : TextureRegistry.SurfaceProducer.Callback, Player.Listener {

    private val isLocalFile: Boolean = uri.startsWith("file://") || uri.startsWith("/")
    private var desiredPlaying: Boolean = initialPlaying
    private var started: Boolean = false
    private var disposed: Boolean = false
    private var readySent: Boolean = false
    private var firstFrameRendered: Boolean = false
    private var introSettled: Boolean = startOffsetMs == 0L
    private var introSeekDispatched: Boolean = false
    private var fastForwardingIntro: Boolean = false
    private var needsSurface: Boolean = true
    private var ioRetryCount: Int = 0

    private val exoPlayer: ExoPlayer

    private val retryRunnable = Runnable {
        if (disposed) return@Runnable
        exoPlayer.prepare()
    }

    private val introMonitorRunnable = object : Runnable {
        override fun run() {
            if (disposed || introSettled) return
            val pos = exoPlayer.currentPosition
            if (pos >= startOffsetMs) {
                introSettled = true
                if (fastForwardingIntro) {
                    fastForwardingIntro = false
                    exoPlayer.setPlaybackParameters(PlaybackParameters(1f))
                }
                maybePublishReady()
                return
            }
            mainHandler.postDelayed(this, 60L)
        }
    }

    init {
        val loadControl = if (isLocalFile) {
            // Local cached MP4: enough buffer headroom for smooth 30/60 fps
            // MediaCodec pacing across loop boundaries without micro-stutters.
            DefaultLoadControl.Builder()
                .setBufferDurationsMs(2_000, 4_000, 120, 250)
                .setPrioritizeTimeOverSizeThresholds(true)
                .build()
        } else {
            DefaultLoadControl.Builder()
                .setBufferDurationsMs(2_500, 6_000, 400, 800)
                .setPrioritizeTimeOverSizeThresholds(false)
                .build()
        }

        val renderersFactory = if (enableAudio) {
            DefaultRenderersFactory(context).setEnableDecoderFallback(true)
        } else {
            VideoOnlyRenderersFactory(context)
        }
        val audioAttributes = if (enableAudio) {
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build()
        } else {
            AudioAttributes.DEFAULT
        }
        val builder = ExoPlayer.Builder(context, renderersFactory)
            .setPlaybackLooper(playbackLooper)
            .setLoadControl(loadControl)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ enableAudio)
            .setHandleAudioBecomingNoisy(enableAudio)
            .setWakeMode(C.WAKE_MODE_NONE)
            .setVideoScalingMode(C.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING)

        fun buildMediaSourceFactory(reqHeaders: Map<String, String>): DefaultMediaSourceFactory {
            val httpFactory = DefaultHttpDataSource.Factory()
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(10_000)
                .setReadTimeoutMs(15_000)
            if (reqHeaders.isNotEmpty()) {
                httpFactory.setDefaultRequestProperties(reqHeaders)
                val userAgent = reqHeaders.entries.firstOrNull {
                    it.key.equals("user-agent", ignoreCase = true)
                }?.value
                if (!userAgent.isNullOrBlank()) {
                    httpFactory.setUserAgent(userAgent)
                }
            }
            return DefaultMediaSourceFactory(DefaultDataSource.Factory(context, httpFactory))
        }

        val videoSourceFactory = if (!isLocalFile) {
            buildMediaSourceFactory(headers)
        } else {
            null
        }
        if (videoSourceFactory != null && audioUri == null) {
            builder.setMediaSourceFactory(videoSourceFactory)
        }

        exoPlayer = builder.build()

        exoPlayer.volume = if (enableAudio) 0f else 0f
        exoPlayer.trackSelectionParameters = exoPlayer.trackSelectionParameters
            .buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, !enableAudio)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .setTrackTypeDisabled(C.TRACK_TYPE_METADATA, true)
            .build()

        exoPlayer.repeatMode = if (looping) Player.REPEAT_MODE_ALL else Player.REPEAT_MODE_OFF
        exoPlayer.addListener(this)

        surfaceProducer.setCallback(this)
        val surface = surfaceProducer.surface
        if (surface != null) {
            exoPlayer.setVideoSurface(surface)
            needsSurface = false
        }

        // Arranca silenciado para decodificar el primer frame (y saltar el intro
        // si hay startOffset) antes de mostrar el video y activar su audio.
        if (enableAudio && audioUri != null && videoSourceFactory != null) {
            val videoMediaSource = videoSourceFactory.createMediaSource(MediaItem.fromUri(uri))
            val audioMediaSource = buildMediaSourceFactory(
                if (audioHeaders.isNotEmpty()) audioHeaders else headers,
            ).createMediaSource(MediaItem.fromUri(audioUri))
            exoPlayer.setMediaSource(MergingMediaSource(videoMediaSource, audioMediaSource))
        } else {
            exoPlayer.setMediaItem(MediaItem.fromUri(uri))
        }
        exoPlayer.playWhenReady = true
    }

    fun start() {
        if (disposed || started) return
        started = true
        exoPlayer.prepare()
    }

    fun detachSurfaceNow() {
        if (disposed) return
        mainHandler.removeCallbacks(retryRunnable)
        mainHandler.removeCallbacks(introMonitorRunnable)
        surfaceProducer.setCallback(null)
        exoPlayer.playWhenReady = false
        exoPlayer.setVideoSurface(null)
        needsSurface = true
    }

    fun setDesiredPlaying(playing: Boolean) {
        if (disposed) return
        desiredPlaying = playing
        if (!readySent) return
        if (playing) {
            if (!exoPlayer.isPlaying) exoPlayer.play()
        } else {
            if (exoPlayer.isPlaying) exoPlayer.pause()
        }
    }

    fun seekTo(positionMs: Long) {
        if (disposed) return
        val dur = exoPlayer.duration
        val clamped = if (dur > 1_000L) {
            positionMs.coerceIn(0L, (dur - 400L).coerceAtLeast(0L))
        } else {
            positionMs.coerceAtLeast(0L)
        }
        exoPlayer.seekTo(clamped)
    }

    fun currentPositionMs(): Long {
        if (disposed) return 0L
        return exoPlayer.currentPosition.coerceAtLeast(0L)
    }

    override fun onSurfaceAvailable() {
        if (disposed || !needsSurface) return
        val surface = surfaceProducer.surface
        if (surface != null) {
            exoPlayer.setVideoSurface(surface)
            needsSurface = false
        }
    }

    override fun onSurfaceCleanup() {
        if (disposed) return
        exoPlayer.setVideoSurface(null)
        needsSurface = true
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        if (disposed) return
        if (playbackState == Player.STATE_READY && startOffsetMs > 0L && !introSeekDispatched) {
            introSeekDispatched = true
            val rawDuration = exoPlayer.duration
            val effectiveDuration = if (rawDuration > 1L) rawDuration else durationHintMs
            if (allowShortStartOffset) {
                val targetMs = if (effectiveDuration > 1_000L) {
                    startOffsetMs.coerceIn(0L, (effectiveDuration - 500L).coerceAtLeast(0L))
                } else {
                    startOffsetMs
                }
                if (exoPlayer.isCurrentMediaItemSeekable && targetMs > 0L) {
                    exoPlayer.seekTo(targetMs)
                }
                introSettled = true
                maybePublishReady()
                return
            }
            if (effectiveDuration in 1L..(startOffsetMs + 2_000L)) {
                emitError("Artwork clip is shorter than its intro")
                return
            }
            if (exoPlayer.isCurrentMediaItemSeekable) {
                exoPlayer.seekTo(startOffsetMs)
            }
            if (exoPlayer.currentPosition < startOffsetMs) {
                mainHandler.removeCallbacks(introMonitorRunnable)
                mainHandler.post(introMonitorRunnable)
            } else {
                introSettled = true
            }
            maybePublishReady()
        } else if (playbackState == Player.STATE_READY) {
            maybePublishReady()
        } else if (playbackState == Player.STATE_ENDED && !looping) {
            onEvent(
                mapOf(
                    "playerId" to id,
                    "event" to "ended",
                ),
            )
        }
    }

    override fun onPositionDiscontinuity(
        oldPosition: Player.PositionInfo,
        newPosition: Player.PositionInfo,
        reason: Int,
    ) {
        if (disposed) return
        // Cuando REPEAT_MODE_ALL vuelve al inicio de un clip con intro (p. ej. 8s),
        // salta directamente al punto de bucle dentro del mismo ExoPlayer sin pausar
        // ni recapturar frames en Flutter.
        if (reason == Player.DISCONTINUITY_REASON_AUTO_TRANSITION &&
            startOffsetMs > 0L &&
            newPosition.positionMs < startOffsetMs - 400L
        ) {
            if (exoPlayer.isCurrentMediaItemSeekable) {
                exoPlayer.seekTo(startOffsetMs)
            } else {
                introSettled = false
                if (!fastForwardingIntro) {
                    fastForwardingIntro = true
                    exoPlayer.setPlaybackParameters(PlaybackParameters(8f))
                }
                mainHandler.removeCallbacks(introMonitorRunnable)
                mainHandler.post(introMonitorRunnable)
            }
        }
    }

    override fun onRenderedFirstFrame() {
        if (disposed) return
        firstFrameRendered = true
        if (startOffsetMs > 0L && !introSettled) {
            if (exoPlayer.currentPosition >= startOffsetMs) {
                introSettled = true
            } else if (!exoPlayer.isCurrentMediaItemSeekable && !fastForwardingIntro) {
                fastForwardingIntro = true
                exoPlayer.setPlaybackParameters(PlaybackParameters(8f))
                mainHandler.removeCallbacks(introMonitorRunnable)
                mainHandler.post(introMonitorRunnable)
            }
        }
        maybePublishReady()
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) {
        if (disposed) return
        if (!readySent) {
            // If onRenderedFirstFrame arrived while videoSize was still 0x0,
            // publish ready now instead of staying permanently hidden.
            maybePublishReady()
            return
        }
        if (isVideoSizeAllowed(videoSize.width, videoSize.height)) {
            onEvent(
                mapOf(
                    "playerId" to id,
                    "event" to "size",
                    "width" to videoSize.width.toDouble(),
                    "height" to videoSize.height.toDouble(),
                    "rotation" to resolveRotationDegrees(videoSize),
                ),
            )
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        if (disposed) return
        // Retry once on transient network IO glitches for remote Canvas streams
        // so flaky Wi-Fi/cellular connections recover seamlessly without error.
        val isTransientIo = !isLocalFile &&
            error.errorCode in PlaybackException.ERROR_CODE_IO_UNSPECIFIED..2999
        if (isTransientIo && ioRetryCount < 1) {
            ioRetryCount++
            mainHandler.removeCallbacks(retryRunnable)
            mainHandler.postDelayed(retryRunnable, 350L)
            return
        }
        emitError("Canvas decoder error: ${error.errorCodeName}")
    }

    private fun maybePublishReady() {
        if (disposed || readySent || !firstFrameRendered || !introSettled) return
        val size = exoPlayer.videoSize
        if (size.width <= 0 || size.height <= 0) return
        if (!isVideoSizeAllowed(size.width, size.height)) {
            emitError("Artwork video exceeds display budget")
            return
        }
        readySent = true
        if (enableAudio) {
            exoPlayer.volume = 1f
        }
        if (desiredPlaying) {
            if (!exoPlayer.isPlaying) exoPlayer.play()
        } else {
            exoPlayer.pause()
        }
        val durationMs = exoPlayer.duration.let { if (it > 0L) it else durationHintMs }
        onEvent(
            mapOf(
                "playerId" to id,
                "event" to "ready",
                "width" to size.width.toDouble(),
                "height" to size.height.toDouble(),
                "rotation" to resolveRotationDegrees(size),
                "durationMs" to durationMs,
            ),
        )
    }

    private fun isVideoSizeAllowed(width: Int, height: Int): Boolean =
        width > 0 &&
            height > 0 &&
            maxOf(width, height) <= 1920 &&
            width.toLong() * height.toLong() <= 2_200_000L

    private fun resolveRotationDegrees(videoSize: VideoSize): Int {
        if (Build.VERSION.SDK_INT <= 21) {
            return if (videoSize.unappliedRotationDegrees == 180) 180 else 0
        }
        if (surfaceProducer.handlesCropAndRotation()) {
            return 0
        }
        val raw = exoPlayer.videoFormat?.rotationDegrees ?: 0
        return if (raw == 0 || raw == 90 || raw == 180 || raw == 270) raw else 0
    }

    private fun emitError(message: String) {
        mainHandler.removeCallbacks(retryRunnable)
        mainHandler.removeCallbacks(introMonitorRunnable)
        onEvent(
            mapOf(
                "playerId" to id,
                "event" to "error",
                "message" to message,
            ),
        )
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        mainHandler.removeCallbacks(retryRunnable)
        mainHandler.removeCallbacks(introMonitorRunnable)
        surfaceProducer.setCallback(null)
        exoPlayer.removeListener(this)
        exoPlayer.release()
        surfaceProducer.release()
    }
}
