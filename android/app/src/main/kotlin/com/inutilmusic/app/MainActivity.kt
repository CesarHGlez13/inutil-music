package com.inutilmusic.app

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.support.v4.media.MediaBrowserCompat
import android.support.v4.media.session.MediaControllerCompat
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioService
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.ArrayDeque
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.zip.ZipFile
import kotlin.concurrent.thread
import kotlin.math.min
import kotlin.math.sqrt

class MainActivity : AudioServiceActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingFileExportResult: MethodChannel.Result? = null
    private var pendingFileExportSourcePath: String? = null
    private val externalAudioHandler by lazy { ExternalAudioIntentHandler(this) }
    private val externalAudioExecutor = Executors.newSingleThreadExecutor()
    // Artwork reads are independent from catalog/intent resolution. Two
    // workers keep visible rows responsive without creating unbounded metadata
    // concurrency on slower storage.
    private val localArtworkExecutor = Executors.newFixedThreadPool(2)
    private val widgetArtworkExecutor = Executors.newSingleThreadExecutor()
    private var externalAudioChannel: MethodChannel? = null
    private val pendingExternalAudioEvents = ArrayDeque<Map<String, Any?>>()
    private var appActivationChannel: MethodChannel? = null
    private var homeWidgetChannel: MethodChannel? = null
    private var remoteVolumeChannel: MethodChannel? = null
    private var mediaNotificationChannel: MethodChannel? = null
    private var pendingNotificationPromptRunnable: Runnable? = null
    private var lastKnownNotificationsEnabled: Boolean = false
    @Volatile
    private var remoteVolumeControlActive: Boolean = false
    private var mediaSessionBrowser: MediaBrowserCompat? = null
    private var mediaSessionController: MediaControllerCompat? = null
    private var homeWidgetActionHandlerReady = false
    private var pendingHomeWidgetAction: String? = null
    private var pendingAppActivation: Map<String, Any>? = null
    private var pendingExternalAudioPermissionRequest: ExternalAudioRequest? = null
    private var audioPermissionRequestInFlight = false
    private var pendingLocalAudioPermissionResult: MethodChannel.Result? = null
    private var localAudioPermissionRequestInFlight = false
    private var notificationPermissionRequestInFlight = false
    private var statusBarHidden = false
    private var previousSystemUiVisibility: Int? = null
    private var previousSystemBarsBehavior: Int? = null
    private var audioOutputPlugin: AudioOutputPlugin? = null
    private var localAudioQualityPlugin: LocalAudioQualityPlugin? = null
    private var smartCacheDevicePlugin: InutixSmartCacheDevicePlugin? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        InutixAppIntegrityPlugin.warmUp(this)
        // This app never stores or autofills account passwords.  Disable the
        // Android Autofill save prompt for the whole activity, including the
        // embedded Google sign-in WebView.  Session cookies are captured only
        // after the account flow succeeds and are kept in secure storage.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            window.decorView.importantForAutofill =
                View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
        enablePreferredHighRefreshRate()
        lastKnownNotificationsEnabled = areNotificationsEffectivelyEnabled()
        if (!IncomingCsvFileBridge.accept(this, intent) &&
            !handleHomeWidgetActionIntent(intent) && !handleExternalAudioIntent(intent)) {
            handleAppActivationIntent(intent)
        }
    }

    private fun connectAudioServiceMediaController() {
        if (mediaSessionBrowser != null) return
        val connectionCallback = object : MediaBrowserCompat.ConnectionCallback() {
            override fun onConnected() {
                val browser = mediaSessionBrowser ?: return
                if (!browser.isConnected) return
                try {
                    val controller = MediaControllerCompat(this@MainActivity, browser.sessionToken)
                    mediaSessionController = controller
                    MediaControllerCompat.setMediaController(this@MainActivity, controller)
                } catch (e: Exception) {
                    Log.w("InutilMain", "MediaController attach failed", e)
                }
            }

            override fun onConnectionSuspended() {
                mediaSessionController = null
                MediaControllerCompat.setMediaController(this@MainActivity, null)
            }

            override fun onConnectionFailed() {
                mediaSessionController = null
            }
        }
        try {
            val browser = MediaBrowserCompat(
                this,
                ComponentName(this, AudioService::class.java),
                connectionCallback,
                null,
            )
            mediaSessionBrowser = browser
            browser.connect()
        } catch (e: Exception) {
            Log.w("InutilMain", "MediaBrowser connect failed", e)
            mediaSessionBrowser = null
        }
    }

    private fun disconnectAudioServiceMediaController() {
        try {
            mediaSessionBrowser?.disconnect()
        } catch (_: Exception) {
        }
        mediaSessionBrowser = null
        mediaSessionController = null
        MediaControllerCompat.setMediaController(this, null)
    }

    override fun onStart() {
        super.onStart()
        connectAudioServiceMediaController()
    }

    override fun onStop() {
        disconnectAudioServiceMediaController()
        super.onStop()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (remoteVolumeControlActive &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
                event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            val controller =
                mediaSessionController ?: MediaControllerCompat.getMediaController(this)
            val isRemoteSession =
                controller?.playbackInfo?.playbackType ==
                    MediaControllerCompat.PlaybackInfo.PLAYBACK_TYPE_REMOTE
            if (controller != null && isRemoteSession) {
                if (event.action == KeyEvent.ACTION_DOWN) {
                    val direction =
                        if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
                            AudioManager.ADJUST_RAISE
                        } else {
                            AudioManager.ADJUST_LOWER
                        }
                    // Delegates directly to Android's native VolumeProviderCompat
                    // with FLAG_SHOW_UI so the phone displays its exact native
                    // OS volume bar and animation while controlling the PC.
                    controller.adjustVolume(direction, AudioManager.FLAG_SHOW_UI)
                }
                return true
            }
            // Fallback while MediaBrowser finishes connecting: still adjust PC
            // volume and show the native system volume UI instead of a custom HUD.
            if (event.action == KeyEvent.ACTION_DOWN) {
                val delta = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) 0.05 else -0.05
                mainHandler.post {
                    remoteVolumeChannel?.invokeMethod(
                        "volumeKeyStep",
                        mapOf("delta" to delta),
                    )
                }
                val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                audioManager?.adjustStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    AudioManager.ADJUST_SAME,
                    AudioManager.FLAG_SHOW_UI,
                )
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        IncomingCsvFileBridge.attach(flutterEngine.dartExecutor.binaryMessenger)

        audioOutputPlugin?.dispose()
        audioOutputPlugin = AudioOutputPlugin(this, flutterEngine.dartExecutor.binaryMessenger)
        localAudioQualityPlugin?.dispose()
        localAudioQualityPlugin = LocalAudioQualityPlugin(
            this, flutterEngine.dartExecutor.binaryMessenger,
        )
        smartCacheDevicePlugin?.dispose()
        smartCacheDevicePlugin = InutixSmartCacheDevicePlugin(
            this, flutterEngine.dartExecutor.binaryMessenger,
        )
        if (!flutterEngine.plugins.has(InutilCastEnginePlugin::class.java)) {
            flutterEngine.plugins.add(InutilCastEnginePlugin())
        }
        if (!flutterEngine.plugins.has(InutilCanvasEnginePlugin::class.java)) {
            flutterEngine.plugins.add(InutilCanvasEnginePlugin())
        }
        if (!flutterEngine.plugins.has(com.inutilmusic.app.moment.InutilMomentExporterPlugin::class.java)) {
            flutterEngine.plugins.add(com.inutilmusic.app.moment.InutilMomentExporterPlugin())
        }
        InutixAppIntegrityPlugin.register(flutterEngine.dartExecutor.binaryMessenger, this)

        remoteVolumeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.inutilmusic.app/remote_volume",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setRemoteControlActive" -> {
                        remoteVolumeControlActive = (call.arguments as? Boolean) == true
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        homeWidgetChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "inutil_music/home_widget",
        ).also { channel -> channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val data = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                    // Serialize metadata and covers, including bitmap rendering,
                    // without doing disk or image work on the Android UI thread.
                    widgetArtworkExecutor.execute { InutilMusicWidget.update(this, data) }
                    result.success(null)
                }
                "updateArtwork" -> {
                    val data = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                    widgetArtworkExecutor.execute { InutilMusicWidget.updateArtwork(this, data) }
                    result.success(null)
                }
                "updateArtworkBytes" -> {
                    val data = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                    widgetArtworkExecutor.execute { InutilMusicWidget.updateArtworkBytes(this, data) }
                    result.success(null)
                }
                "registerActionHandler" -> {
                    homeWidgetActionHandlerReady = true
                    result.success(null)
                }
                "consumePendingAction" -> {
                    val action = pendingHomeWidgetAction
                    pendingHomeWidgetAction = null
                    result.success(action)
                }
                else -> result.notImplemented()
            }
        } }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FILE_EXPORT_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveFile" -> saveFile(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SCREEN_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> setKeepScreenOn(call, result)
                "setStatusBarHidden" -> setStatusBarHidden(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SUPPORTED_LINKS_SETTINGS_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openSupportedLinksSettings" -> openSupportedLinksSettings(result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            LOCAL_AUDIO_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "permissionStatus" -> result.success(localAudioPermissionStatus())
                "requestPermission" -> requestLocalAudioPermission(result)
                "queryTracks" -> queryLocalAudioTracks(result)
                "loadArtwork" -> loadLocalAudioArtwork(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_UPDATE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "primaryAbi" -> result.success(primaryInstallAbi())
                "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "canRequestPackageInstalls" ->
                    result.success(canRequestPackageInstalls())
                "openInstallUnknownAppsSettings" ->
                    openInstallUnknownAppsSettings(result)
                "verifyPackage" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("invalid_path", "Falta la ruta del APK.", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists()) {
                        result.error("missing_file", "El archivo no existe.", null)
                        return@setMethodCallHandler
                    }
                    result.success(verifyPackageDetails(file))
                }
                "installPackage" -> installDownloadedPackage(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AUDIO_RECORDER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> startVoiceRecognition(result)
                "stopListeningAndGetQuery" -> stopVoiceRecognition(result)
                "peekVoicePartial" -> result.success(lastRecognizedSpeech ?: "")
                "startAudioCapture" -> startPcmAudioCapture(result)
                "peekAudioCapturePcm" -> peekPcmAudioCapture(result)
                "stopAudioCaptureAndGetPcm" -> stopPcmAudioCapture(result)
                "cancelAudioSearch" -> cancelAllAudioSearch(result)
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AUDIO_AMPLITUDE_CHANNEL,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                audioAmplitudeSink = events
            }

            override fun onCancel(arguments: Any?) {
                audioAmplitudeSink = null
            }
        })

        appActivationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_ACTIVATION_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingActivation" -> {
                        val activation = pendingAppActivation
                        pendingAppActivation = null
                        result.success(activation)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        externalAudioChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EXTERNAL_AUDIO_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingExternalAudioEvents" -> {
                        val pending = ArrayList(pendingExternalAudioEvents)
                        pendingExternalAudioEvents.clear()
                        result.success(pending)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        mediaNotificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_NOTIFICATION_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(areNotificationsEffectivelyEnabled())
                    "isMediaNotificationActive" -> result.success(isAudioServiceNotificationActive())
                    "requestPermissionIfNeeded" -> {
                        val onPlayback = (call.arguments as? Boolean) == true
                        requestNotificationPermissionIfNeeded(fromPlayback = onPlayback)
                        result.success(areNotificationsEffectivelyEnabled())
                    }
                    "openNotificationSettings" -> openNotificationSettings(result)
                    "getDiagnosticStatus" -> result.success(mediaNotificationDiagnosticStatus())
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (!IncomingCsvFileBridge.accept(this, intent) &&
            !handleHomeWidgetActionIntent(intent) && !handleExternalAudioIntent(intent)) {
            handleAppActivationIntent(intent)
        }
    }

    private fun handleHomeWidgetActionIntent(intent: Intent?): Boolean {
        if (intent?.action != ACTION_HOME_WIDGET_CONTROL) return false
        val action = intent.getStringExtra(EXTRA_HOME_WIDGET_ACTION)
            ?.takeIf(::isValidHomeWidgetAction)
            ?: return false
        val channel = homeWidgetChannel
        if (channel == null || !homeWidgetActionHandlerReady) {
            pendingHomeWidgetAction = action
        } else {
            pendingHomeWidgetAction = action
            channel.invokeMethod(
                "widgetAction",
                action,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (pendingHomeWidgetAction == action) {
                            pendingHomeWidgetAction = null
                        }
                    }

                    override fun error(code: String, message: String?, details: Any?) = Unit

                    override fun notImplemented() = Unit
                },
            )
        }
        return true
    }

    private fun isValidHomeWidgetAction(action: String): Boolean {
        if (action in HOME_WIDGET_ACTIONS) return true
        if (!action.startsWith(HOME_WIDGET_QUEUE_PREFIX)) return false
        val index = action.removePrefix(HOME_WIDGET_QUEUE_PREFIX).toIntOrNull() ?: return false
        return index >= 0
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            EXTERNAL_AUDIO_PERMISSION_REQUEST -> {
                audioPermissionRequestInFlight = false
                val request = pendingExternalAudioPermissionRequest
                pendingExternalAudioPermissionRequest = null
                val granted = hasAudioLibraryPermission()
                if (request != null) {
                    resolveExternalAudio(
                        request = request,
                        includeFolder = granted,
                        permissionPending = false,
                        permissionDenied = !granted,
                    )
                }
                completePendingLocalAudioPermission()
                requestNotificationPermissionIfNeeded()
            }
            LOCAL_AUDIO_PERMISSION_REQUEST -> {
                localAudioPermissionRequestInFlight = false
                completePendingLocalAudioPermission()
                requestExternalAudioPermissionIfNeeded()
                requestNotificationPermissionIfNeeded()
            }
            NOTIFICATION_PERMISSION_REQUEST -> {
                notificationPermissionRequestInFlight = false
                if (grantResults.isNotEmpty()) {
                    markNotificationPermissionPrompted()
                }
                val nowEnabled = areNotificationsEffectivelyEnabled()
                lastKnownNotificationsEnabled = nowEnabled
                if (nowEnabled) {
                    AudioService.ensureActiveNotificationPosted()
                    notifyDartNotificationsEnabled()
                }
                requestExternalAudioPermissionIfNeeded()
                requestLocalAudioPermissionIfNeeded()
            }
            AUDIO_SEARCH_PERMISSION_REQUEST -> {
                val granted =
                    checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED
                val pending = pendingMicPermissionAction
                pendingMicPermissionAction = null
                pending?.invoke(granted)
            }
        }
    }

    override fun onDestroy() {
        cancelPendingNotificationPrompt()
        mediaNotificationChannel?.setMethodCallHandler(null)
        mediaNotificationChannel = null
        stopPcmCaptureInternal()
        speechRecognizer?.destroy()
        speechRecognizer = null
        audioAmplitudeSink = null
        audioOutputPlugin?.dispose()
        localAudioQualityPlugin?.dispose()
        externalAudioExecutor.shutdownNow()
        localArtworkExecutor.shutdownNow()
        widgetArtworkExecutor.shutdownNow()
        pendingLocalAudioPermissionResult?.error(
            "activity_destroyed",
            "The Android activity was closed before audio permission completed.",
            null,
        )
        pendingLocalAudioPermissionResult = null
        super.onDestroy()
    }

    /**
     * ABI principal del dispositivo. El OTA la usa para elegir el APK dividido
     * publicado en Firestore (`arm64-v8a`, `armeabi-v7a`, `x86_64`, ...).
     */
    private fun primaryInstallAbi(): String = Build.SUPPORTED_ABIS.firstOrNull() ?: ""

    /**
     * Android 8+ exige el permiso de runtime `REQUEST_INSTALL_PACKAGES` para
     * abrir el instalador con un APK descargado fuera de la Play Store.
     */
    private fun canRequestPackageInstalls(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return packageManager.canRequestPackageInstalls()
    }

    private fun openInstallUnknownAppsSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(true)
            return
        }
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:$packageName"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            Log.w(TAG, "Unknown-sources settings unavailable", error)
            result.success(false)
        }
    }

    private fun getCertificateDigests(signatures: Array<android.content.pm.Signature>?): List<String> {
        if (signatures == null || signatures.isEmpty()) return emptyList()
        val md = MessageDigest.getInstance("SHA-256")
        return signatures.map { sig ->
            md.reset()
            val digest = md.digest(sig.toByteArray())
            digest.joinToString("") { "%02x".format(it) }
        }
    }

    private fun getInstalledSignatures(): List<String> {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val pi = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val signingInfo = pi.signingInfo
                if (signingInfo != null) {
                    val sigs = if (signingInfo.hasMultipleSigners()) {
                        signingInfo.apkContentsSigners
                    } else {
                        signingInfo.signingCertificateHistory
                    }
                    getCertificateDigests(sigs)
                } else emptyList()
            } else {
                @Suppress("DEPRECATION")
                val pi = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
                getCertificateDigests(pi.signatures)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error reading installed app signatures", e)
            emptyList()
        }
    }

    private fun getApkSignatures(file: File): List<String> {
        return try {
            val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageArchiveInfo(
                    file.absolutePath,
                    PackageManager.GET_SIGNING_CERTIFICATES,
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageArchiveInfo(file.absolutePath, PackageManager.GET_SIGNATURES)
            }
            if (pi == null) return emptyList()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val signingInfo = pi.signingInfo
                if (signingInfo != null) {
                    val sigs = if (signingInfo.hasMultipleSigners()) {
                        signingInfo.apkContentsSigners
                    } else {
                        signingInfo.signingCertificateHistory
                    }
                    getCertificateDigests(sigs)
                } else {
                    @Suppress("DEPRECATION")
                    getCertificateDigests(pi.signatures)
                }
            } else {
                @Suppress("DEPRECATION")
                getCertificateDigests(pi.signatures)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error reading APK signatures", e)
            emptyList()
        }
    }

    private fun getApkSupportedAbis(file: File): Set<String> {
        val abis = mutableSetOf<String>()
        try {
            ZipFile(file).use { zip ->
                val entries = zip.entries()
                while (entries.hasMoreElements()) {
                    val entry = entries.nextElement()
                    val name = entry.name
                    if (name.startsWith("lib/") && name.endsWith(".so")) {
                        val parts = name.split("/")
                        if (parts.size >= 2 && parts[1].isNotEmpty()) {
                            abis.add(parts[1])
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error reading APK zip entries for ABIs", e)
        }
        return abis
    }

    private fun verifyPackageDetails(file: File): Map<String, Any?> {
        val archiveInfo: PackageInfo? = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageArchiveInfo(
                    file.absolutePath,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageArchiveInfo(file.absolutePath, 0)
            }
        } catch (error: Exception) {
            Log.w(TAG, "Error pre-validating APK archive", error)
            null
        }

        if (archiveInfo == null) {
            return mapOf(
                "valid" to false,
                "errorCode" to "corrupt_apk",
                "errorMessage" to "El paquete descargado está dañado o incompleto. Pulsa Actualizar de nuevo para descargarlo limpio.",
            )
        }

        if (archiveInfo.packageName != packageName) {
            return mapOf(
                "valid" to false,
                "errorCode" to "wrong_package",
                "errorMessage" to "El paquete descargado no corresponde a esta aplicación (${archiveInfo.packageName}).",
            )
        }

        val apkAbis = getApkSupportedAbis(file)
        val deviceAbis = Build.SUPPORTED_ABIS.toList()
        val isAbiCompatible = apkAbis.isEmpty() || apkAbis.any { it in deviceAbis }

        if (!isAbiCompatible) {
            return mapOf(
                "valid" to false,
                "errorCode" to "incompatible_abi",
                "errorMessage" to "El paquete está compilado para (${apkAbis.joinToString()}) y no es compatible con este dispositivo (${deviceAbis.joinToString()}).",
                "apkAbis" to apkAbis.toList(),
                "deviceAbis" to deviceAbis,
            )
        }

        val installedSignatures = getInstalledSignatures()
        val apkSignatures = getApkSignatures(file)
        val signaturesMatch = installedSignatures.isEmpty() || apkSignatures.isEmpty() ||
            installedSignatures.any { it in apkSignatures }

        if (!signaturesMatch) {
            return mapOf(
                "valid" to false,
                "errorCode" to "signature_mismatch",
                "errorMessage" to "La firma del paquete no coincide con la versión instalada en este dispositivo. Esto causaría error de instalación incompatible.",
                "installedSignatures" to installedSignatures,
                "apkSignatures" to apkSignatures,
            )
        }

        val installedVersionCode = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageInfo(packageName, 0).longVersionCode
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, 0).versionCode.toLong()
            }
        } catch (_: Exception) {
            -1L
        }

        val apkVersionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archiveInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            archiveInfo.versionCode.toLong()
        }

        val isDowngrade = installedVersionCode > 0L && apkVersionCode < installedVersionCode
        val isSameVersion = installedVersionCode > 0L && apkVersionCode == installedVersionCode
        val isUpgrade = installedVersionCode > 0L && apkVersionCode > installedVersionCode

        if (isDowngrade) {
            return mapOf(
                "valid" to false,
                "errorCode" to "downgrade_rejected",
                "errorMessage" to "No se puede degradar la versión: el paquete (code $apkVersionCode) es inferior a la versión instalada ($installedVersionCode).",
                "apkVersionCode" to apkVersionCode,
                "installedVersionCode" to installedVersionCode,
            )
        }

        return mapOf(
            "valid" to true,
            "packageName" to archiveInfo.packageName,
            "versionName" to (archiveInfo.versionName ?: ""),
            "versionCode" to apkVersionCode,
            "installedVersionCode" to installedVersionCode,
            "isSameVersion" to isSameVersion,
            "isUpgrade" to isUpgrade,
            "isDowngrade" to isDowngrade,
            "apkAbis" to apkAbis.toList(),
            "deviceAbis" to deviceAbis,
            "isAbiCompatible" to true,
            "signaturesMatch" to true,
        )
    }

    /**
     * Abre el instalador de paquetes con el APK que el OTA descargó dentro de
     * `getExternalStorageDirectory()/updates`.
     *
     * Valida de antemano ABI, firmas y versión para impedir el fallo de Android
     * "El paquete no es válido" antes de delegar la instalación al sistema.
     */
    private fun installDownloadedPackage(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
            result.error("invalid_path", "Falta la ruta del APK.", null)
            return
        }
        val file = File(path)
        if (!file.exists() || file.length() <= 0L) {
            result.error(
                "missing_file",
                "El paquete descargado ya no existe en el almacenamiento.",
                null,
            )
            return
        }

        val verification = verifyPackageDetails(file)
        val isValid = verification["valid"] as? Boolean ?: false
        if (!isValid) {
            val code = verification["errorCode"] as? String ?: "invalid_package"
            val msg = verification["errorMessage"] as? String ?: "El paquete no es válido para este dispositivo."
            runCatching { file.delete() }
            result.error(code, msg, verification)
            return
        }

        val apkUri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (error: IllegalArgumentException) {
            result.error(
                "unshared_path",
                "El paquete descargado está fuera de las carpetas compartidas con el instalador.",
                null,
            )
            return
        }
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(apkUri, "application/vnd.android.package-archive")
            .apply {
                clipData = ClipData.newRawUri("", apkUri)
            }
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        try {
            startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            Log.w(TAG, "Package installer unavailable", error)
            result.error(
                "no_installer",
                "No hay ninguna aplicación que pueda instalar este paquete.",
                null,
            )
        }
    }

    private fun saveFile(call: MethodCall, result: MethodChannel.Result) {
        if (pendingFileExportResult != null) {
            result.error("export_busy", "Ya hay una exportación en curso.", null)
            return
        }

        val sourcePath = call.requiredString("sourcePath")
        val source = File(sourcePath)
        if (!source.exists() || !source.isFile) {
            result.error("export_missing", "No se encontró el archivo para exportar.", null)
            return
        }

        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = call.argument<String>("mimeType") ?: "application/zip"
            putExtra(Intent.EXTRA_TITLE, call.argument<String>("fileName") ?: source.name)
        }
        pendingFileExportResult = result
        pendingFileExportSourcePath = sourcePath
        try {
            startActivityForResult(intent, FILE_EXPORT_REQUEST)
        } catch (error: Throwable) {
            clearPendingFileExport()
            result.error("export_start_failed", error.message, error.stackTraceToString())
        }
    }

    private fun setKeepScreenOn(call: MethodCall, result: MethodChannel.Result) {
        val enabled = call.argument<Boolean>("enabled") ?: false
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        result.success(null)
    }

    private fun setStatusBarHidden(call: MethodCall, result: MethodChannel.Result) {
        statusBarHidden = call.argument<Boolean>("hidden") ?: false
        applyStatusBarVisibility()
        result.success(null)
    }

    @Suppress("DEPRECATION")
    private fun applyStatusBarVisibility() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val controller = window.insetsController ?: return
            if (statusBarHidden) {
                if (previousSystemBarsBehavior == null) {
                    previousSystemBarsBehavior = controller.systemBarsBehavior
                }
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsets.Type.statusBars())
            } else {
                controller.show(WindowInsets.Type.statusBars())
                previousSystemBarsBehavior?.let { controller.systemBarsBehavior = it }
                previousSystemBarsBehavior = null
            }
            return
        }

        val decorView = window.decorView
        if (statusBarHidden) {
            if (previousSystemUiVisibility == null) {
                previousSystemUiVisibility = decorView.systemUiVisibility
            }
            decorView.systemUiVisibility =
                previousSystemUiVisibility!! or
                View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        } else {
            previousSystemUiVisibility?.let { decorView.systemUiVisibility = it }
            previousSystemUiVisibility = null
        }
    }

    override fun onResume() {
        super.onResume()
        enablePreferredHighRefreshRate()
        val nowEnabled = areNotificationsEffectivelyEnabled()
        if (nowEnabled && !lastKnownNotificationsEnabled) {
            lastKnownNotificationsEnabled = true
            AudioService.ensureActiveNotificationPosted()
            notifyDartNotificationsEnabled()
        } else {
            lastKnownNotificationsEnabled = nowEnabled
        }
        scheduleNotificationPermissionPrompt()
    }

    override fun onPause() {
        cancelPendingNotificationPrompt()
        super.onPause()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        cancelPendingNotificationPrompt()
        // Runs while the activity is still foreground-eligible so AudioService
        // can synchronously promote/post its foreground media notification
        // before onStop() if the OS dropped it earlier.
        if (areNotificationsEffectivelyEnabled() && !isAudioServiceNotificationActive()) {
            AudioService.ensureActiveNotificationPosted()
            notifyDartEnsureMediaNotification()
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && statusBarHidden) {
            applyStatusBarVisibility()
        }
    }

    @Suppress("DEPRECATION")
    private fun enablePreferredHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                windowManager?.defaultDisplay
            } ?: return
            val currentMode = activeDisplay.mode ?: return
            val bestMode = activeDisplay.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: return
            if (bestMode.modeId != window.attributes.preferredDisplayModeId &&
                bestMode.refreshRate > currentMode.refreshRate + 0.5f
            ) {
                window.attributes = window.attributes.apply {
                    preferredDisplayModeId = bestMode.modeId
                }
            }
        } catch (_: Throwable) {
            // Keep platform default display mode when OEM restricts mode switching.
        }
    }

    @Deprecated("Deprecated in the Android framework, required by the document picker callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != FILE_EXPORT_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }

        val result = pendingFileExportResult ?: return
        val sourcePath = pendingFileExportSourcePath
        if (resultCode != Activity.RESULT_OK) {
            clearPendingFileExport()
            result.success(null)
            return
        }
        val destination = data?.data
        if (sourcePath == null || destination == null) {
            clearPendingFileExport()
            result.error("export_destination_missing", "No se obtuvo el destino del respaldo.", null)
            return
        }

        thread(name = "InutilBackupExport") {
            try {
                File(sourcePath).inputStream().buffered().use { input ->
                    val output = contentResolver.openOutputStream(destination, "w")
                        ?: throw IllegalStateException("No se pudo abrir el destino del respaldo.")
                    output.buffered().use { input.copyTo(it, DEFAULT_BUFFER_SIZE) }
                }
                mainHandler.post {
                    clearPendingFileExport()
                    result.success(destination.toString())
                }
            } catch (error: Throwable) {
                mainHandler.post {
                    clearPendingFileExport()
                    result.error("export_failed", error.message, error.stackTraceToString())
                }
            }
        }
    }

    private fun clearPendingFileExport() {
        pendingFileExportResult = null
        pendingFileExportSourcePath = null
    }

    private fun handleExternalAudioIntent(intent: Intent?): Boolean {
        if (!externalAudioHandler.accepts(intent)) {
            return false
        }
        val safeIntent = Intent(intent!!)
        retainExternalAudioPermission(safeIntent)
        val request = ExternalAudioRequest(
            UUID.randomUUID().toString(),
            safeIntent,
            appEntryGeneration.incrementAndGet(),
        )

        if (hasAudioLibraryPermission()) {
            resolveExternalAudio(
                request = request,
                includeFolder = true,
                permissionPending = false,
                permissionDenied = false,
            )
            requestNotificationPermissionIfNeeded()
            return true
        }

        // The URI grant from ACTION_VIEW is enough to begin the selected file.
        // The library permission is requested only to discover its siblings.
        resolveExternalAudio(
            request = request,
            includeFolder = false,
            permissionPending = true,
            permissionDenied = false,
        )
        pendingExternalAudioPermissionRequest = request
        requestExternalAudioPermissionIfNeeded()
        return true
    }

    private fun retainExternalAudioPermission(intent: Intent) {
        if (intent.flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION == 0) {
            return
        }
        val uri = intent.data ?: return
        val flags = intent.flags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        if (flags == 0) {
            return
        }
        runCatching { contentResolver.takePersistableUriPermission(uri, flags) }
    }

    private fun resolveExternalAudio(
        request: ExternalAudioRequest,
        includeFolder: Boolean,
        permissionPending: Boolean,
        permissionDenied: Boolean,
    ) {
        externalAudioExecutor.execute {
            try {
                val payload = externalAudioHandler.resolve(
                    requestId = request.id,
                    intent = request.intent,
                    includeFolder = includeFolder,
                    permissionPending = permissionPending,
                    permissionDenied = permissionDenied,
                )
                val eventPayload = payload.toMutableMap().apply {
                    put("entryGeneration", request.entryGeneration)
                    put(
                        "openPlayer",
                        request.entryGeneration == appEntryGeneration.get(),
                    )
                }
                Log.i(
                    EXTERNAL_AUDIO_TAG,
                    "Resolved external audio: tracks=" +
                        "${(eventPayload["tracks"] as? List<*>)?.size ?: 0}, " +
                        "selected=${eventPayload["selectedIndex"]}, " +
                        "folderComplete=${eventPayload["folderQueueComplete"]}, " +
                        "permissionPending=$permissionPending",
                )
                mainHandler.post { emitExternalAudio(eventPayload) }
            } catch (error: Throwable) {
                Log.e(TAG, "Could not resolve external audio", error)
            }
        }
    }

    private fun emitExternalAudio(payload: Map<String, Any?>) {
        while (pendingExternalAudioEvents.size >= MAX_PENDING_EXTERNAL_AUDIO_EVENTS) {
            pendingExternalAudioEvents.removeFirst()
        }
        pendingExternalAudioEvents.addLast(payload)
        val channel = externalAudioChannel ?: return
        channel.invokeMethod(
            "externalAudio",
            payload,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result == true) {
                        pendingExternalAudioEvents.removeFirstOccurrence(payload)
                    }
                }

                override fun error(code: String, message: String?, details: Any?) = Unit

                override fun notImplemented() = Unit
            },
        )
    }

    private fun openSupportedLinksSettings(result: MethodChannel.Result) {
        val packageUri = Uri.parse("package:$packageName")
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            candidates += Intent(
                "android.settings.APP_OPEN_BY_DEFAULT_SETTINGS",
                packageUri,
            )
        }
        candidates += Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)
        candidates += Intent(Settings.ACTION_SETTINGS)

        for (candidate in candidates) {
            try {
                startActivity(candidate)
                result.success(true)
                return
            } catch (error: Exception) {
                Log.w(TAG, "No se pudo abrir ${candidate.action}", error)
            }
        }
        result.success(false)
    }

    private fun requestExternalAudioPermissionIfNeeded() {
        val pendingRequest = pendingExternalAudioPermissionRequest ?: return
        if (hasAudioLibraryPermission()) {
            pendingExternalAudioPermissionRequest = null
            resolveExternalAudio(
                request = pendingRequest,
                includeFolder = true,
                permissionPending = false,
                permissionDenied = false,
            )
            requestNotificationPermissionIfNeeded()
            return
        }
        if (audioPermissionRequestInFlight ||
            localAudioPermissionRequestInFlight ||
            notificationPermissionRequestInFlight
        ) {
            return
        }
        audioPermissionRequestInFlight = true
        requestPermissions(
            arrayOf(audioLibraryPermission()),
            EXTERNAL_AUDIO_PERMISSION_REQUEST,
        )
    }

    private fun hasAudioLibraryPermission(): Boolean {
        return checkSelfPermission(audioLibraryPermission()) == PackageManager.PERMISSION_GRANTED
    }

    private fun audioLibraryPermission(): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
    }

    private fun handleAppActivationIntent(intent: Intent?) {
        val activation = when {
            intent?.action == ACTION_OPEN_HOME -> APP_ACTIVATION_HOME
            intent?.action == AUDIO_SERVICE_NOTIFICATION_CLICK_ACTION -> APP_ACTIVATION_PLAYER
            intent?.action == Intent.ACTION_MAIN &&
                intent.hasCategory(Intent.CATEGORY_LAUNCHER) -> APP_ACTIVATION_HOME
            else -> null
        } ?: return
        emitAppActivation(
            activation = activation,
            entryGeneration = appEntryGeneration.incrementAndGet(),
        )
    }

    private fun emitAppActivation(activation: String, entryGeneration: Long) {
        val payload = mapOf(
            "activation" to activation,
            "entryGeneration" to entryGeneration,
        )
        pendingAppActivation = payload
        val channel = appActivationChannel ?: return
        channel.invokeMethod(
            "activate",
            payload,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result == true && pendingAppActivation == payload) {
                        pendingAppActivation = null
                    }
                }

                override fun error(code: String, message: String?, details: Any?) = Unit

                override fun notImplemented() = Unit
            },
        )
    }

    private fun localAudioPermissionStatus(): String {
        return if (hasAudioLibraryPermission()) "granted" else "denied"
    }

    private fun requestLocalAudioPermission(result: MethodChannel.Result) {
        if (hasAudioLibraryPermission()) {
            result.success("granted")
            return
        }
        if (pendingLocalAudioPermissionResult != null) {
            result.error(
                "permission_request_busy",
                "An audio permission request is already pending.",
                null,
            )
            return
        }
        pendingLocalAudioPermissionResult = result
        requestLocalAudioPermissionIfNeeded()
    }

    private fun requestLocalAudioPermissionIfNeeded() {
        if (pendingLocalAudioPermissionResult == null) {
            return
        }
        if (hasAudioLibraryPermission()) {
            completePendingLocalAudioPermission()
            return
        }
        if (localAudioPermissionRequestInFlight ||
            audioPermissionRequestInFlight ||
            notificationPermissionRequestInFlight
        ) {
            return
        }
        localAudioPermissionRequestInFlight = true
        requestPermissions(
            arrayOf(audioLibraryPermission()),
            LOCAL_AUDIO_PERMISSION_REQUEST,
        )
    }

    private fun completePendingLocalAudioPermission() {
        val result = pendingLocalAudioPermissionResult ?: return
        pendingLocalAudioPermissionResult = null
        result.success(localAudioPermissionStatus())
    }

    private fun queryLocalAudioTracks(result: MethodChannel.Result) {
        if (!hasAudioLibraryPermission()) {
            result.error(
                "audio_permission_required",
                "Audio library permission is required.",
                null,
            )
            return
        }
        externalAudioExecutor.execute {
            try {
                val tracks = externalAudioHandler.queryLibrary()
                mainHandler.post { result.success(tracks) }
            } catch (error: Throwable) {
                Log.e(EXTERNAL_AUDIO_TAG, "Could not query the local audio catalog", error)
                mainHandler.post {
                    result.error(
                        "local_audio_query_failed",
                        error.message ?: "Could not query the local audio catalog.",
                        null,
                    )
                }
            }
        }
    }

    private fun loadLocalAudioArtwork(call: MethodCall, result: MethodChannel.Result) {
        if (!hasAudioLibraryPermission()) {
            result.error(
                "audio_permission_required",
                "Audio library permission is required.",
                null,
            )
            return
        }
        val audioUri = call.argument<String>("audioUri")?.trim()
        if (audioUri.isNullOrEmpty()) {
            result.error("invalid_audio_uri", "The audio URI is missing.", null)
            return
        }
        val targetWidth = (call.argument<Number>("targetWidth")?.toInt() ?: 256)
            .coerceIn(32, 1280)
        try {
            localArtworkExecutor.execute {
                try {
                    val bytes = externalAudioHandler.loadArtwork(audioUri, targetWidth)
                    mainHandler.post { result.success(bytes) }
                } catch (error: Throwable) {
                    Log.w(EXTERNAL_AUDIO_TAG, "Could not load local audio artwork", error)
                    mainHandler.post { result.success(null) }
                }
            }
        } catch (error: Throwable) {
            result.error(
                "local_artwork_unavailable",
                error.message ?: "Local artwork is unavailable.",
                null,
            )
        }
    }

    private fun isAudioNotificationChannelMuted(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        return runCatching {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return@runCatching false
            val channel = manager.getNotificationChannel(AUDIO_NOTIFICATION_CHANNEL_ID)
                ?: return@runCatching false
            channel.importance == NotificationManager.IMPORTANCE_NONE
        }.getOrDefault(false)
    }

    private fun areNotificationsEffectivelyEnabled(): Boolean {
        val managerEnabled = runCatching {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        }.getOrDefault(true)
        if (!managerEnabled) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
        }
        if (isAudioNotificationChannelMuted()) {
            return false
        }
        return true
    }

    private fun mediaNotificationDiagnosticStatus(): Map<String, Any> {
        val managerEnabled = runCatching {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        }.getOrDefault(true)
        val postGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val channelMuted = isAudioNotificationChannelMuted()
        return mapOf(
            "notificationsEnabled" to (managerEnabled && postGranted && !channelMuted),
            "managerEnabled" to managerEnabled,
            "postNotificationsGranted" to postGranted,
            "channelMuted" to channelMuted,
            "mediaNotificationActive" to isAudioServiceNotificationActive(),
            "audioServiceRunning" to AudioService.isServiceRunning(),
            "audioServicePlaying" to AudioService.isServicePlaying(),
        )
    }

    private fun openNotificationSettings(result: MethodChannel.Result) {
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isAudioNotificationChannelMuted()) {
            candidates += Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                putExtra(Settings.EXTRA_CHANNEL_ID, AUDIO_NOTIFICATION_CHANNEL_ID)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            candidates += Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            }
        }
        candidates += Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName"),
        )
        for (candidate in candidates) {
            try {
                startActivity(candidate)
                result.success(true)
                return
            } catch (error: Exception) {
                Log.w(TAG, "No se pudo abrir ${candidate.action}", error)
            }
        }
        result.success(false)
    }

    private fun isAudioServiceNotificationActive(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return true
        }
        return runCatching {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return@runCatching false
            manager.activeNotifications.any { it.id == AUDIO_SERVICE_NOTIFICATION_ID }
        }.getOrDefault(false)
    }

    private fun hasNotificationPermissionBeenPrompted(): Boolean {
        return getSharedPreferences(NOTIFICATION_PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_NOTIFICATION_PERMISSION_PROMPTED, false)
    }

    private fun markNotificationPermissionPrompted() {
        getSharedPreferences(NOTIFICATION_PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_NOTIFICATION_PERMISSION_PROMPTED, true)
            .apply()
    }

    private fun cancelPendingNotificationPrompt() {
        pendingNotificationPromptRunnable?.let { runnable ->
            mainHandler.removeCallbacks(runnable)
        }
        pendingNotificationPromptRunnable = null
    }

    private fun scheduleNotificationPermissionPrompt() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return
        }
        if (areNotificationsEffectivelyEnabled() || hasNotificationPermissionBeenPrompted()) {
            return
        }
        cancelPendingNotificationPrompt()
        val runnable = Runnable {
            pendingNotificationPromptRunnable = null
            if (!isFinishing && !isDestroyed) {
                requestNotificationPermissionIfNeeded(fromPlayback = false)
            }
        }
        pendingNotificationPromptRunnable = runnable
        // Wait for LauncherActivity's Theme.NoDisplay trampoline and the first
        // frame to settle so OEM PermissionControllers (HyperOS/MagicOS/OneUI)
        // do not drop or cancel the POST_NOTIFICATIONS prompt.
        mainHandler.postDelayed(runnable, 450L)
    }

    private fun notifyDartNotificationsEnabled() {
        mainHandler.post {
            try {
                mediaNotificationChannel?.invokeMethod("onNotificationsEnabled", null)
            } catch (_: Throwable) {
            }
        }
    }

    private fun notifyDartEnsureMediaNotification() {
        mainHandler.post {
            try {
                mediaNotificationChannel?.invokeMethod("ensureMediaNotification", null)
            } catch (_: Throwable) {
            }
        }
    }

    private fun requestNotificationPermissionIfNeeded(fromPlayback: Boolean = false) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return
        }
        if (isFinishing || isDestroyed) {
            return
        }
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        if (hasNotificationPermissionBeenPrompted()) {
            return
        }
        if (notificationPermissionRequestInFlight ||
            audioPermissionRequestInFlight ||
            localAudioPermissionRequestInFlight ||
            pendingLocalAudioPermissionResult != null ||
            pendingExternalAudioPermissionRequest != null
        ) {
            return
        }
        notificationPermissionRequestInFlight = true
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST,
        )
    }

    private var speechRecognizer: android.speech.SpeechRecognizer? = null
    private var lastRecognizedSpeech: String? = null
    private var finalRecognizedSpeech: String? = null
    private var voiceRecognitionInFlight = false
    private var pendingVoiceStopResult: MethodChannel.Result? = null
    private var pendingVoiceStopTimeout: Runnable? = null
    private var pendingMicPermissionAction: ((Boolean) -> Unit)? = null
    @Volatile
    private var audioAmplitudeSink: EventChannel.EventSink? = null

    private var pcmAudioRecord: AudioRecord? = null
    private val pcmRecordingActive = AtomicBoolean(false)
    private var pcmRecordThread: Thread? = null
    private var pcmBufferStream: ByteArrayOutputStream? = null

    private fun emitAudioAmplitude(level: Double) {
        val clamped = level.coerceIn(0.05, 1.0)
        mainHandler.post {
            try {
                audioAmplitudeSink?.success(clamped)
            } catch (_: Throwable) {
            }
        }
    }

    private fun ensureMicPermission(onResolved: (Boolean) -> Unit) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            onResolved(true)
            return
        }
        pendingMicPermissionAction?.invoke(false)
        pendingMicPermissionAction = onResolved
        requestPermissions(
            arrayOf(Manifest.permission.RECORD_AUDIO),
            AUDIO_SEARCH_PERMISSION_REQUEST,
        )
    }

    private fun startPcmAudioCapture(result: MethodChannel.Result) {
        mainHandler.post {
            ensureMicPermission { granted ->
                if (!granted) {
                    result.error("permission_denied", "Se requiere permiso de micrófono.", null)
                    return@ensureMicPermission
                }
                try {
                    stopPcmCaptureInternal()
                    val sampleRate = 16000
                    val minBuf = AudioRecord.getMinBufferSize(
                        sampleRate,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                    )
                    if (minBuf <= 0) {
                        result.error("mic_unavailable", "El micrófono no soporta 16 kHz PCM.", null)
                        return@ensureMicPermission
                    }
                    val bufBytes = maxOf(minBuf * 2, 4096)
                    // Prefer UNPROCESSED (API 24+) so Android voice noise-suppression
                    // does NOT erase background music before acoustic fingerprinting.
                    val preferredSources = buildList {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                            add(MediaRecorder.AudioSource.UNPROCESSED)
                        }
                        add(MediaRecorder.AudioSource.VOICE_RECOGNITION)
                        add(MediaRecorder.AudioSource.MIC)
                    }
                    var rec: AudioRecord? = null
                    for (src in preferredSources) {
                        val candidate = try {
                            AudioRecord(
                                src,
                                sampleRate,
                                AudioFormat.CHANNEL_IN_MONO,
                                AudioFormat.ENCODING_PCM_16BIT,
                                bufBytes,
                            )
                        } catch (_: Throwable) {
                            null
                        }
                        if (candidate != null && candidate.state == AudioRecord.STATE_INITIALIZED) {
                            rec = candidate
                            break
                        } else {
                            candidate?.release()
                        }
                    }
                    if (rec == null) {
                        result.error("mic_init_failed", "No se pudo inicializar el micrófono.", null)
                        return@ensureMicPermission
                    }
                    val baos = ByteArrayOutputStream(sampleRate * 2 * 18)
                    pcmAudioRecord = rec
                    pcmBufferStream = baos
                    pcmRecordingActive.set(true)
                    rec.startRecording()

                    pcmRecordThread = thread(start = true, name = "inutix-pcm-capture") {
                        val shortBuf = ShortArray(1024)
                        val byteBuf = ByteArray(shortBuf.size * 2)
                        val maxBytes = sampleRate * 2 * 18 // up to 18s continuous capture
                        try {
                            while (pcmRecordingActive.get()) {
                                val read = rec.read(shortBuf, 0, shortBuf.size)
                                if (read > 0) {
                                    var sumSq = 0.0
                                    for (i in 0 until read) {
                                        val s = shortBuf[i].toInt()
                                        sumSq += (s * s).toDouble()
                                        byteBuf[i * 2] = (s and 0xFF).toByte()
                                        byteBuf[i * 2 + 1] = ((s ushr 8) and 0xFF).toByte()
                                    }
                                    synchronized(baos) {
                                        if (baos.size() < maxBytes) {
                                            baos.write(byteBuf, 0, read * 2)
                                        }
                                    }
                                    val rms = sqrt(sumSq / read.toDouble()) / 7000.0
                                    emitAudioAmplitude(min(1.0, 0.10 + rms * 1.5))
                                } else if (read < 0) {
                                    break
                                }
                            }
                        } catch (e: Throwable) {
                            Log.w("AudioSearch", "PCM read stopped", e)
                        }
                    }
                    result.success(true)
                } catch (e: Throwable) {
                    Log.e("AudioSearch", "Could not start PCM capture", e)
                    stopPcmCaptureInternal()
                    result.error("mic_error", e.message ?: "Error al abrir micrófono.", null)
                }
            }
        }
    }

    private fun stopPcmCaptureInternal(): ByteArray {
        pcmRecordingActive.set(false)
        val rec = pcmAudioRecord
        pcmAudioRecord = null
        try {
            rec?.stop()
        } catch (_: Throwable) {
        }
        try {
            pcmRecordThread?.join(500)
        } catch (_: Throwable) {
        }
        pcmRecordThread = null
        try {
            rec?.release()
        } catch (_: Throwable) {
        }
        val baos = pcmBufferStream
        pcmBufferStream = null
        return if (baos != null) {
            synchronized(baos) { baos.toByteArray() }
        } else {
            ByteArray(0)
        }
    }

    private fun peekPcmAudioCapture(result: MethodChannel.Result) {
        thread(start = true, name = "inutix-pcm-peek") {
            val baos = pcmBufferStream
            val bytes = if (baos != null) {
                synchronized(baos) { baos.toByteArray() }
            } else {
                ByteArray(0)
            }
            mainHandler.post {
                result.success(bytes)
            }
        }
    }

    private fun stopPcmAudioCapture(result: MethodChannel.Result) {
        thread(start = true, name = "inutix-pcm-stop") {
            val bytes = stopPcmCaptureInternal()
            mainHandler.post {
                result.success(bytes)
            }
        }
    }

    private fun cancelAllAudioSearch(result: MethodChannel.Result) {
        mainHandler.post {
            stopPcmCaptureInternal()
            pendingVoiceStopTimeout?.let { mainHandler.removeCallbacks(it) }
            pendingVoiceStopTimeout = null
            pendingVoiceStopResult?.success("")
            pendingVoiceStopResult = null
            voiceRecognitionInFlight = false
            try {
                speechRecognizer?.cancel()
                speechRecognizer?.destroy()
            } catch (_: Throwable) {
            }
            speechRecognizer = null
            result.success(true)
        }
    }

    private fun deliverPendingVoiceStop(text: String) {
        pendingVoiceStopTimeout?.let { mainHandler.removeCallbacks(it) }
        pendingVoiceStopTimeout = null
        val pending = pendingVoiceStopResult
        pendingVoiceStopResult = null
        pending?.success(text)
    }

    private fun startVoiceRecognition(result: MethodChannel.Result) {
        mainHandler.post {
            ensureMicPermission { granted ->
                if (!granted) {
                    result.error("permission_denied", "Se requiere permiso de micrófono.", null)
                    return@ensureMicPermission
                }
                try {
                    stopPcmCaptureInternal()
                    lastRecognizedSpeech = null
                    finalRecognizedSpeech = null
                    pendingVoiceStopTimeout?.let { mainHandler.removeCallbacks(it) }
                    pendingVoiceStopTimeout = null
                    pendingVoiceStopResult = null
                    speechRecognizer?.destroy()
                    if (!android.speech.SpeechRecognizer.isRecognitionAvailable(this)) {
                        result.error(
                            "no_speech_service",
                            "El servicio de voz de Google no está disponible en este dispositivo.",
                            null,
                        )
                        return@ensureMicPermission
                    }
                    speechRecognizer = android.speech.SpeechRecognizer.createSpeechRecognizer(this)
                    val intent = Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(
                            android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                            android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                        )
                        putExtra(
                            android.speech.RecognizerIntent.EXTRA_LANGUAGE,
                            Locale.getDefault().toLanguageTag(),
                        )
                        putExtra(android.speech.RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                        putExtra(android.speech.RecognizerIntent.EXTRA_MAX_RESULTS, 5)
                        putExtra(
                            android.speech.RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS,
                            2600L,
                        )
                        putExtra(
                            android.speech.RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS,
                            2200L,
                        )
                    }
                    speechRecognizer?.setRecognitionListener(object : android.speech.RecognitionListener {
                        override fun onReadyForSpeech(params: Bundle?) {}
                        override fun onBeginningOfSpeech() {}
                        override fun onRmsChanged(rmsdB: Float) {
                            // rmsdB usually spans -2..12 dB
                            val norm = ((rmsdB + 2f) / 14f).toDouble().coerceIn(0.08, 1.0)
                            emitAudioAmplitude(norm)
                        }
                        override fun onBufferReceived(buffer: ByteArray?) {}
                        override fun onEndOfSpeech() {}
                        override fun onError(error: Int) {
                            Log.d("VoiceSearch", "Speech error code: $error")
                            voiceRecognitionInFlight = false
                            deliverPendingVoiceStop(finalRecognizedSpeech ?: lastRecognizedSpeech ?: "")
                        }
                        override fun onResults(results: Bundle?) {
                            voiceRecognitionInFlight = false
                            val matches = results?.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION)
                            if (!matches.isNullOrEmpty()) {
                                finalRecognizedSpeech = matches[0]
                                lastRecognizedSpeech = matches[0]
                            }
                            deliverPendingVoiceStop(finalRecognizedSpeech ?: lastRecognizedSpeech ?: "")
                        }
                        override fun onPartialResults(partialResults: Bundle?) {
                            val matches = partialResults?.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION)
                            if (!matches.isNullOrEmpty() && matches[0].isNotBlank()) {
                                lastRecognizedSpeech = matches[0]
                            }
                        }
                        override fun onEvent(eventType: Int, params: Bundle?) {}
                    })
                    speechRecognizer?.startListening(intent)
                    voiceRecognitionInFlight = true
                    result.success(true)
                } catch (e: Throwable) {
                    Log.e("VoiceSearch", "Could not start speech recognition", e)
                    result.error("voice_start_failed", e.message ?: "Error al iniciar voz.", null)
                }
            }
        }
    }

    private fun stopVoiceRecognition(result: MethodChannel.Result) {
        mainHandler.post {
            try {
                val alreadyFinal = finalRecognizedSpeech
                if (!alreadyFinal.isNullOrBlank()) {
                    voiceRecognitionInFlight = false
                    result.success(alreadyFinal)
                    return@post
                }
                if (voiceRecognitionInFlight && speechRecognizer != null) {
                    pendingVoiceStopResult = result
                    speechRecognizer?.stopListening()
                    val timeout = Runnable {
                        voiceRecognitionInFlight = false
                        deliverPendingVoiceStop(finalRecognizedSpeech ?: lastRecognizedSpeech ?: "")
                    }
                    pendingVoiceStopTimeout = timeout
                    mainHandler.postDelayed(timeout, 1600L)
                } else {
                    result.success(lastRecognizedSpeech ?: "")
                }
            } catch (_: Throwable) {
                result.success(lastRecognizedSpeech ?: "")
            }
        }
    }

    private fun MethodCall.requiredString(name: String): String {
        return argument<String>(name)
            ?: throw IllegalArgumentException("Falta el argumento $name")
    }

    companion object {
        const val ACTION_HOME_WIDGET_CONTROL = "com.inutilmusic.app.HOME_WIDGET_CONTROL"
        const val EXTRA_HOME_WIDGET_ACTION = "home_widget_action"
        const val HOME_WIDGET_QUEUE_PREFIX = "queue:"
        private val HOME_WIDGET_ACTIONS = setOf("repeat", "favorite")
        private const val FILE_EXPORT_CHANNEL = "inutil_music/file_export"
        private const val SCREEN_CHANNEL = "inutil_music/screen"
        private const val SUPPORTED_LINKS_SETTINGS_CHANNEL =
            "inutil_music/supported_links_settings"
        private const val EXTERNAL_AUDIO_CHANNEL = "inutil_music/external_audio"
        private const val APP_ACTIVATION_CHANNEL = "inutil_music/app_activation"
        private const val APP_UPDATE_CHANNEL = "inutil_music/app_update"
        private const val LOCAL_AUDIO_CHANNEL = "inutil_music/local_audio"
        private const val AUDIO_RECORDER_CHANNEL = "inutil_music/audio_recorder"
        private const val AUDIO_AMPLITUDE_CHANNEL = "inutil_music/audio_amplitude"
        private const val MEDIA_NOTIFICATION_CHANNEL = "inutil_music/media_notification"
        private const val NOTIFICATION_PREFS_NAME = "inutil_notification_prefs"
        private const val KEY_NOTIFICATION_PERMISSION_PROMPTED =
            "notification_permission_prompted_v1"
        private const val AUDIO_SERVICE_NOTIFICATION_ID = 1124
        private const val AUDIO_NOTIFICATION_CHANNEL_ID = "com.inutilmusic.app.audio"
        private const val AUDIO_SERVICE_NOTIFICATION_CLICK_ACTION =
            "com.ryanheise.audioservice.NOTIFICATION_CLICK"
        private const val APP_ACTIVATION_HOME = "home"
        private const val APP_ACTIVATION_PLAYER = "player"
        private val appEntryGeneration = AtomicLong(0)
        private const val NOTIFICATION_PERMISSION_REQUEST = 4010
        private const val FILE_EXPORT_REQUEST = 4011
        private const val EXTERNAL_AUDIO_PERMISSION_REQUEST = 4012
        private const val LOCAL_AUDIO_PERMISSION_REQUEST = 4013
        private const val AUDIO_SEARCH_PERMISSION_REQUEST = 4015
        private const val MAX_PENDING_EXTERNAL_AUDIO_EVENTS = 8
        private const val TAG = "InutilAndroid"
        private const val EXTERNAL_AUDIO_TAG = "InutilExternalAudio"
    }

    private data class ExternalAudioRequest(
        val id: String,
        val intent: Intent,
        val entryGeneration: Long,
    )
}
