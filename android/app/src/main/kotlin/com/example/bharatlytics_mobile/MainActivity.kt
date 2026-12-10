package com.example.bharatlytics_mobile

import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Native bridge for terminal-grade device features that have no Flutter plugin
 * in this app:
 *  - keepScreenOn: terminal screens must never sleep.
 *  - connectHotspot / releaseHotspot: join a door controller's offline Wi-Fi
 *    (BL-AC-<deviceId>) with WifiNetworkSpecifier and bind the app's traffic to
 *    it, because Android otherwise routes requests for 192.168.4.1 over mobile
 *    data when the hotspot has no internet.
 *  - requestNearbyWifi: runtime permission required on Android 13+ to manage
 *    Wi-Fi connections (and, on Android 16+, to reach local-network hosts).
 */
class MainActivity : FlutterActivity() {
    private val channelName = "bharatlytics/device_network"
    private var channel: MethodChannel? = null
    private var appUpdater: AppUpdater? = null
    private var hotspotCallback: ConnectivityManager.NetworkCallback? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val permissionRequestCode = 4711

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        appUpdater = AppUpdater(this).also { it.attach(flutterEngine) }
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "keepScreenOn" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    runOnUiThread {
                        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(true)
                }
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "hasNearbyWifiPermission" -> result.success(hasWifiPermissions())
                "requestNearbyWifi" -> requestWifiPermissions(result)
                "connectHotspot" -> {
                    val ssid = call.argument<String>("ssid")
                    val password = call.argument<String>("password")
                    val timeoutMs = call.argument<Int>("timeoutMs") ?: 45000
                    if (ssid.isNullOrBlank() || password.isNullOrBlank()) {
                        result.success(mapOf("ok" to false, "error" to "missing_credentials"))
                    } else {
                        connectHotspot(ssid, password, timeoutMs, result)
                    }
                }
                "bindToCurrentWifi" -> result.success(bindToCurrentWifi())
                "releaseHotspot" -> {
                    releaseHotspot()
                    result.success(true)
                }
                "openWifiSettings" -> {
                    startActivity(Intent(Settings.ACTION_WIFI_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    // ── Permissions ──────────────────────────────────────────────────────────

    private fun requiredWifiPermissions(): Array<String> {
        val perms = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 33) perms.add("android.permission.NEARBY_WIFI_DEVICES")
        // Android 17+: reaching hosts on the local network is a runtime permission.
        if (Build.VERSION.SDK_INT >= 37) perms.add("android.permission.ACCESS_LOCAL_NETWORK")
        return perms.toTypedArray()
    }

    private fun hasWifiPermissions(): Boolean =
        requiredWifiPermissions().all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    private fun requestWifiPermissions(result: MethodChannel.Result) {
        val missing = requiredWifiPermissions().filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        requestPermissions(missing.toTypedArray(), permissionRequestCode)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequestCode) {
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    // ── Hotspot join ─────────────────────────────────────────────────────────

    private fun connectivity(): ConnectivityManager =
        getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager

    private fun connectHotspot(ssid: String, password: String, timeoutMs: Int, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29) {
            // Pre-Android 10 has no app-scoped join; the operator joins in Settings
            // and the app then binds to whatever Wi-Fi is up (bindToCurrentWifi).
            result.success(mapOf("ok" to false, "error" to "unsupported_os"))
            return
        }
        releaseHotspot()
        val cm = connectivity()
        var replied = false
        fun reply(payload: Map<String, Any?>) {
            if (replied) return
            replied = true
            mainHandler.post { result.success(payload) }
        }
        try {
            val specifier = WifiNetworkSpecifier.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(password)
                .build()
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifier)
                .build()
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    // Route this app's traffic through the hotspot (192.168.4.1).
                    cm.bindProcessToNetwork(network)
                    reply(mapOf("ok" to true))
                }

                override fun onUnavailable() {
                    hotspotCallback = null
                    reply(mapOf("ok" to false, "error" to "unavailable"))
                }

                override fun onLost(network: Network) {
                    cm.bindProcessToNetwork(null)
                    mainHandler.post { channel?.invokeMethod("hotspotLost", null) }
                }
            }
            hotspotCallback = callback
            cm.requestNetwork(request, callback, timeoutMs)
        } catch (e: SecurityException) {
            reply(mapOf("ok" to false, "error" to "permission_denied"))
        } catch (e: Exception) {
            reply(mapOf("ok" to false, "error" to (e.message ?: "failed")))
        }
    }

    /** Fallback for pre-Android-10: bind to the Wi-Fi the operator joined manually. */
    private fun bindToCurrentWifi(): Boolean {
        val cm = connectivity()
        @Suppress("DEPRECATION")
        val wifi = cm.allNetworks.firstOrNull { n ->
            cm.getNetworkCapabilities(n)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        } ?: return false
        return cm.bindProcessToNetwork(wifi)
    }

    private fun releaseHotspot() {
        val cm = connectivity()
        cm.bindProcessToNetwork(null)
        hotspotCallback?.let {
            try { cm.unregisterNetworkCallback(it) } catch (_: Exception) {}
        }
        hotspotCallback = null
    }

    override fun onDestroy() {
        appUpdater?.detach()
        appUpdater = null
        releaseHotspot()
        super.onDestroy()
    }
}
