package com.example.bharatlytics_mobile

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/**
 * Installs app updates downloaded from the Bharatlytics server (channel bharatlytics/app_update).
 *
 *  - version:        this build's versionName / versionCode
 *  - updateDir:      where Dart saves the downloaded APK
 *  - canInstall:     whether Android lets this app install packages ("Install unknown apps")
 *  - openInstallSettings: opens that setting for this app
 *  - install(path, sha256): verifies the file, then hands it to PackageInstaller
 *
 * PackageInstaller asks the person at the device to confirm, unless Android allows a silent
 * update: when the app is the device owner, or (Android 12+) when it installed the current
 * version itself. Results come back to Dart as "installStatus".
 */
class AppUpdater(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var receiver: BroadcastReceiver? = null
    private val action = "${activity.packageName}.APP_UPDATE_STATUS"

    fun attach(engine: FlutterEngine) {
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, "bharatlytics/app_update")
        channel = ch
        registerReceiver()
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "version" -> result.success(version())
                "updateDir" -> {
                    val dir = File(activity.cacheDir, "updates").apply { mkdirs() }
                    result.success(dir.absolutePath)
                }
                "canInstall" -> result.success(canInstall())
                "openInstallSettings" -> {
                    openInstallSettings()
                    result.success(true)
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    val sha = call.argument<String>("sha256")
                    if (path.isNullOrBlank() || sha.isNullOrBlank()) result.success(mapOf("ok" to false, "error" to "bad_args"))
                    else Thread { val r = install(path, sha); activity.runOnUiThread { result.success(r) } }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        receiver?.let { runCatching { activity.unregisterReceiver(it) } }
        receiver = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun version(): Map<String, Any?> {
        val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
        return mapOf("versionName" to info.versionName, "versionCode" to code, "packageName" to activity.packageName)
    }

    private fun canInstall(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) return activity.packageManager.canRequestPackageInstalls()
        return true
    }

    private fun openInstallSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        }
    }

    private fun sha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun install(path: String, expectedSha: String): Map<String, Any?> {
        val file = File(path)
        if (!file.exists()) return mapOf("ok" to false, "error" to "missing_file")
        // Never install a file that is not exactly what the server published.
        if (!sha256(file).equals(expectedSha, ignoreCase = true)) {
            file.delete()
            return mapOf("ok" to false, "error" to "checksum_mismatch")
        }
        if (!canInstall()) {
            activity.runOnUiThread { openInstallSettings() }
            return mapOf("ok" to false, "error" to "needs_permission")
        }
        return try {
            val installer = activity.packageManager.packageInstaller
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) params.setAppPackageName(activity.packageName)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            val sessionId = installer.createSession(params)
            installer.openSession(sessionId).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("base.apk", 0, file.length()).use { out ->
                        input.copyTo(out)
                        session.fsync(out)
                    }
                }
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                val pi = PendingIntent.getBroadcast(activity, sessionId, Intent(action).setPackage(activity.packageName), flags)
                session.commit(pi.intentSender)
            }
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "install_failed"))
        }
    }

    private fun registerReceiver() {
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    // Android needs the person at the device to tap Install.
                    val confirm: Intent? = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_INTENT)
                    }
                    confirm?.let { activity.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                }
                channel?.invokeMethod(
                    "installStatus",
                    mapOf(
                        "status" to status,
                        "message" to intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE),
                    )
                )
            }
        }
        receiver = r
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) activity.registerReceiver(r, filter, Context.RECEIVER_NOT_EXPORTED)
        else @Suppress("UnspecifiedRegisterReceiverFlag") activity.registerReceiver(r, filter)
    }
}
