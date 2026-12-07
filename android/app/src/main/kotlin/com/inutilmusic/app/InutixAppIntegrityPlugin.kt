package com.inutilmusic.app

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.Debug
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/**
 * Runtime Android APK integrity and anti-tamper engine for Inutix Music.
 *
 * Verifies:
 *  - Official package identity (`com.inutilmusic.app`) and signing certificate
 *    SHA-256 against obfuscated release constants using constant-time equality.
 *  - Repackaged debuggable release manifests (`!BuildConfig.DEBUG && FLAG_DEBUGGABLE`).
 *  - Active debuggers (`Debug.isDebuggerConnected` / `/proc/self/status` TracerPid).
 *  - Runtime hooking frameworks (`Frida`, `Xposed`, `LSPosed`, `Substrate`).
 *  - Salted SHA-256 challenge-response proof bound to a caller-provided nonce so
 *    naive MethodChannel hooks cannot spoof a valid attestation.
 */
class InutixAppIntegrityPlugin(
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "inutil_music/app_integrity"

        // XOR-obfuscated official release signing cert SHA-256 (inutilmusic.keystore).
        private val EXPECTED_CERT_OBF = intArrayOf(
            108, 85, 90, 88, 79, 24, 103, 111, 34, 46, 66, 21, 23, 83, 15, 123,
            126, 99, 97, 57, 86, 12, 64, 66, 96, 56, 113, 34, 44, 20, 78, 10,
            91, 37, 127, 41, 98, 107, 81, 8, 75, 75, 98, 98, 56, 33, 40, 66,
            31, 9, 93, 11, 115, 127, 97, 105, 84, 92, 18, 70, 77, 51, 59, 37,
        )

        // XOR-obfuscated official package name.
        private val EXPECTED_PKG_OBF = intArrayOf(
            95, 44, 39, 127, 49, 49, 19, 25, 29, 23, 111, 124, 99, 126, 125, 11,
            77, 67, 74,
        )

        // XOR-obfuscated challenge-response attestation salt shared with Dart.
        private val ATTEST_SALT_OBF = intArrayOf(
            39, 45, 17, 66, 88, 71, 91, 12, 65, 52, 98, 80, 22, 105, 64, 123,
            9, 63, 29, 97,
        )

        private val HOOK_MAP_MARKERS = arrayOf(
            "frida-agent",
            "frida-gadget",
            "libfrida",
            "xposedbridge",
            "lsposed",
            "edxposed",
            "libsubstrate",
            "zygisk_lsposed",
        )

        @Volatile
        private var cachedPackageName: String = ""

        @Volatile
        private var cachedCertSha256: String = ""

        /**
         * Preloads package name and signing cert early in Activity.onCreate so
         * Dart never hits an empty certificate during AudioService cold-start.
         */
        fun warmUp(context: Context) {
            val appCtx = context.applicationContext ?: context
            try {
                val pkg = appCtx.packageName
                if (pkg.isNotEmpty()) {
                    cachedPackageName = pkg
                    val cert = readSigningCertSha256Static(appCtx, pkg)
                    if (cert.length == 64) {
                        cachedCertSha256 = cert
                    }
                }
            } catch (_: Throwable) {
            }
        }

        fun register(messenger: BinaryMessenger, context: Context): MethodChannel {
            val appCtx = context.applicationContext ?: context
            warmUp(appCtx)
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            channel.setMethodCallHandler(InutixAppIntegrityPlugin(appCtx))
            return channel
        }

        private fun decodeObf(data: IntArray, mask: Int): String {
            val chars = CharArray(data.size)
            for (i in data.indices) {
                chars[i] = (data[i] xor ((mask + i * 7) and 0x7F)).toChar()
            }
            return String(chars)
        }

        private fun constantTimeEquals(a: String, b: String): Boolean {
            if (a.length != b.length || a.isEmpty()) return false
            var diff = 0
            for (i in a.indices) {
                diff = diff or (a[i].code xor b[i].code)
            }
            return diff == 0
        }

        private fun sha256Hex(input: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(input)
            return digest.joinToString("") { byte -> "%02x".format(byte) }
        }

        @Suppress("DEPRECATION")
        private fun readSigningCertSha256Static(context: Context, packageName: String): String {
            val pm = context.packageManager
            val certBytes: ByteArray? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val info = pm.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val signingInfo = info.signingInfo
                val signatures =
                    signingInfo?.apkContentsSigners?.takeIf { it.isNotEmpty() }
                        ?: signingInfo?.signingCertificateHistory?.takeIf { it.isNotEmpty() }
                signatures?.firstOrNull()?.toByteArray()
                    ?: pm.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
                        .signatures?.firstOrNull()?.toByteArray()
            } else {
                val info = pm.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
                info.signatures?.firstOrNull()?.toByteArray()
            }

            if (certBytes == null || certBytes.isEmpty()) {
                return ""
            }
            return sha256Hex(certBytes)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getIntegrityInfo" -> {
                try {
                    val nonce = (call.arguments as? Map<*, *>)?.get("nonce") as? String
                    result.success(readIntegrityInfo(nonce))
                } catch (t: Throwable) {
                    result.error("INTEGRITY_ERROR", t.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun readIntegrityInfo(nonce: String?): Map<String, Any?> {
        val pkgName = context.packageName.ifEmpty { cachedPackageName }
        val certSha256 = readSigningCertSha256Static(context, pkgName)
            .ifEmpty { cachedCertSha256 }
            .lowercase()
        if (pkgName.isNotEmpty()) cachedPackageName = pkgName
        if (certSha256.length == 64) cachedCertSha256 = certSha256

        val expectedPkg = decodeObf(EXPECTED_PKG_OBF, 0x3C)
        val expectedCert = decodeObf(EXPECTED_CERT_OBF, 0x5A)

        val isDebugBuild = BuildConfig.DEBUG
        val isDebuggable =
            (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val debuggerAttached =
            Debug.isDebuggerConnected() || Debug.waitingForDebugger() || isTracerPidAttached()
        val hookDetected = detectHookingFramework()
        val packageValid = constantTimeEquals(pkgName, expectedPkg)
        val signatureValid = constantTimeEquals(certSha256, expectedCert)

        val tamperReasons = mutableListOf<String>()
        if (!isDebugBuild) {
            if (!packageValid) tamperReasons.add("PACKAGE_MISMATCH")
            if (!signatureValid) tamperReasons.add("SIGNATURE_MISMATCH")
            if (isDebuggable) tamperReasons.add("DEBUGGABLE_RELEASE")
            if (debuggerAttached) tamperReasons.add("DEBUGGER_ATTACHED")
            if (hookDetected) tamperReasons.add("HOOK_FRAMEWORK")
        }
        val isTampered = tamperReasons.isNotEmpty()

        val cleanNonce = nonce?.trim().orEmpty()
        val challengeProof = if (cleanNonce.isNotEmpty()) {
            val salt = decodeObf(ATTEST_SALT_OBF, 0x4E)
            val payload = "$cleanNonce|$pkgName|$certSha256|${if (isTampered) "1" else "0"}|$salt"
            sha256Hex(payload.toByteArray(Charsets.UTF_8))
        } else {
            ""
        }

        return mapOf(
            "packageName" to pkgName,
            "apkCertSha256" to certSha256,
            "isDebugBuild" to isDebugBuild,
            "isDebuggable" to isDebuggable,
            "debuggerAttached" to debuggerAttached,
            "hookDetected" to hookDetected,
            "packageValid" to packageValid,
            "signatureValid" to signatureValid,
            "isTampered" to isTampered,
            "tamperReasons" to tamperReasons,
            "challengeProof" to challengeProof,
        )
    }

    private fun isTracerPidAttached(): Boolean {
        return try {
            val statusFile = File("/proc/self/status")
            if (!statusFile.canRead()) return false
            statusFile.useLines { lines ->
                for (line in lines) {
                    if (line.startsWith("TracerPid:")) {
                        val pid = line.substringAfter(':').trim().toIntOrNull() ?: 0
                        return@useLines pid > 0
                    }
                }
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun detectHookingFramework(): Boolean {
        try {
            Class.forName("de.robv.android.xposed.XposedBridge")
            return true
        } catch (_: Throwable) {
        }
        return try {
            val mapsFile = File("/proc/self/maps")
            if (!mapsFile.canRead()) return false
            mapsFile.useLines { lines ->
                lines.any { rawLine ->
                    val lower = rawLine.lowercase()
                    HOOK_MAP_MARKERS.any { marker -> lower.contains(marker) }
                }
            }
        } catch (_: Throwable) {
            false
        }
    }
}
